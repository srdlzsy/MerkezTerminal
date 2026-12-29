package com.furpa.furpa_merkez_terminal

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.storage.StorageManager
import android.provider.Settings
import android.system.ErrnoException
import android.system.OsConstants
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var pendingApkFile: File? = null
    private lateinit var updateChannel: MethodChannel

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        updateWorker.execute { runCatching { cleanUpdateCache() } }
        updateChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATE_CHANNEL,
        )
        updateChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "cleanUpdateCache" -> updateWorker.execute {
                    try {
                        val removed = cleanUpdateCache()
                        val free = cacheDir.usableSpace
                        runOnUiThread {
                            result.success(mapOf("removedBytes" to removed, "availableBytes" to free))
                        }
                    } catch (_: Exception) {
                        runOnUiThread { result.error("CLEANUP_FAILED", "Alan kontrol edilemedi.", null) }
                    }
                }
                "openStorageSettings" -> {
                    val opened = listOf(Settings.ACTION_INTERNAL_STORAGE_SETTINGS, Settings.ACTION_SETTINGS)
                        .any { action -> runCatching { startActivity(Intent(action)) }.isSuccess }
                    result.success(opened)
                }
                "getAppVersion" -> result.success(appVersionName())
                "getAppVersionInfo" -> result.success(
                    mapOf(
                        "versionName" to appVersionName(),
                        "versionCode" to appVersionCode(),
                    ),
                )
                "getSupportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                "getTerminalDiagnostics" -> updateWorker.execute {
                    val snapshot = runCatching { TerminalDiagnostics.read(this) }.getOrNull()
                    runOnUiThread { result.success(snapshot) }
                }
                "getTerminalDeviceInfo" -> updateWorker.execute {
                    try {
                        val dir = cacheDir
                        val total = runCatching { dir.totalSpace }.getOrNull()?.takeIf { it > 0 }
                        val free = total?.let { runCatching { dir.usableSpace }.getOrNull() }
                        val info = mapOf(
                            "appVersion" to appVersionName(),
                            "buildNumber" to appVersionCode(),
                            "manufacturer" to Build.MANUFACTURER,
                            "deviceModel" to Build.MODEL,
                            "androidVersion" to Build.VERSION.RELEASE,
                            "androidSdk" to Build.VERSION.SDK_INT,
                            "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
                            "totalStorageBytes" to total,
                            "availableStorageBytes" to free,
                            "allocatableStorageBytes" to allocatableBytes(dir),
                        )
                        runOnUiThread { result.success(info) }
                    } catch (_: Exception) {
                        runOnUiThread { result.error("DEVICE_INFO_FAILED", "Cihaz bilgisi okunamadı.", null) }
                    }
                }
                "downloadAndInstallApk" -> {
                    val url = call.argument<String>("url")
                    val fileName = call.argument<String>("fileName")
                    val requestId = call.argument<String>("requestId")
                    val expectedVersion = call.argument<String>("expectedVersion")
                    val expectedVersionCode =
                        call.argument<Number>("expectedVersionCode")?.toLong()
                    if (url.isNullOrBlank()) {
                        result.error(
                            "INVALID_URL",
                            "APK adresi gecersiz.",
                            null,
                        )
                        return@setMethodCallHandler
                    }

                    downloadAndInstallApk(
                        url,
                        sanitizedFileName(fileName ?: DEFAULT_APK_FILE_NAME),
                        requestId,
                        expectedVersion,
                        expectedVersionCode,
                        result,
                    )
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()

        val apkFile = pendingApkFile ?: return
        if (canInstallApks()) {
            pendingApkFile = null
            runCatching { openInstaller(apkFile) }.onFailure {
                android.widget.Toast.makeText(this, "Kurulum baslatilamadi. Guncellemeyi tekrar deneyin.",
                    android.widget.Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun appVersionName(): String {
        val packageInfo = installedPackageInfo(0)
        return packageInfo.versionName ?: "0.0.0"
    }

    private fun appVersionCode(): Long = packageVersionCode(installedPackageInfo(0))

    private fun downloadAndInstallApk(
        url: String,
        fileName: String,
        requestId: String?,
        expectedVersion: String?,
        expectedVersionCode: Long?,
        result: MethodChannel.Result,
    ) {
        updateWorker.execute {
            var connection: HttpURLConnection? = null
            var partial: File? = null
            var totalBytes = -1L
            try {
                val updateDir = File(cacheDir, UPDATE_CACHE_DIR)
                if (!updateDir.exists() && !updateDir.mkdirs()) {
                    throw IOException("Guncelleme klasoru hazirlanamadi.")
                }
                val apkFile = File(updateDir, fileName)
                cleanUpdateCache(keep = apkFile)

                if (apkFile.exists()) {
                    try {
                        validateDownloadedApk(
                            apkFile,
                            expectedVersion,
                            expectedVersionCode,
                        )
                        checkStorage(updateDir, apkFile.length(), cached = true)
                        emitDownloadProgress(requestId, apkFile.length(), apkFile.length())
                        runOnUiThread {
                            try {
                                result.success(openInstaller(apkFile))
                            } catch (error: Exception) {
                                result.error(
                                    "INSTALL_FAILED",
                                    error.localizedMessage ?: "Kurulum baslatilamadi.",
                                    null,
                                )
                            }
                        }
                        return@execute
                    } catch (_: ApkValidationException) {
                        apkFile.delete()
                    }
                }

                val apkUrl = URL(url)
                connection = apkUrl.openConnection() as HttpURLConnection
                connection.connectTimeout = CONNECT_TIMEOUT_MS
                connection.readTimeout = READ_TIMEOUT_MS
                connection.instanceFollowRedirects = true
                connection.useCaches = false
                connection.requestMethod = "GET"
                connection.setRequestProperty("Cache-Control", "no-cache, no-store")
                connection.setRequestProperty("Pragma", "no-cache")
                connection.connect()

                val statusCode = connection.responseCode
                if (statusCode !in 200..299) {
                    throw IOException("APK indirilemedi. HTTP $statusCode")
                }
                totalBytes = connection.contentLengthLong
                checkStorage(updateDir, totalBytes)
                val temp = File(updateDir, "$fileName.part")
                partial = temp
                var bytesDownloaded = 0L
                var lastProgressAt = 0L
                emitDownloadProgress(requestId, bytesDownloaded, totalBytes)
                connection.inputStream.use { input ->
                    FileOutputStream(temp).use { output ->
                        val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                        while (true) {
                            val bytesRead = input.read(buffer)
                            if (bytesRead == -1) {
                                break
                            }
                            output.write(buffer, 0, bytesRead)
                            bytesDownloaded += bytesRead.toLong()

                            val now = System.currentTimeMillis()
                            if (
                                now - lastProgressAt >= PROGRESS_EMIT_INTERVAL_MS ||
                                totalBytes > 0 && bytesDownloaded >= totalBytes
                            ) {
                                emitDownloadProgress(
                                    requestId,
                                    bytesDownloaded,
                                    totalBytes,
                                )
                                lastProgressAt = now
                            }
                        }
                    }
                }
                emitDownloadProgress(requestId, bytesDownloaded, totalBytes)
                if (bytesDownloaded <= 0L) {
                    throw ApkValidationException("Indirilen APK dosyasi bos.")
                }
                if (totalBytes > 0L && bytesDownloaded != totalBytes) {
                    throw ApkValidationException(
                        "APK eksik indirildi ($bytesDownloaded / $totalBytes bayt).",
                    )
                }
                if (!temp.renameTo(apkFile)) throw IOException("APK kaydedilemedi.")
                partial = apkFile
                validateDownloadedApk(
                    apkFile,
                    expectedVersion,
                    expectedVersionCode,
                )
                partial = null
                checkStorage(updateDir, bytesDownloaded, cached = true)

                runOnUiThread {
                    try {
                        result.success(openInstaller(apkFile))
                    } catch (error: Exception) {
                        result.error(
                            "INSTALL_FAILED",
                            error.localizedMessage ?: "Kurulum baslatilamadi.",
                            null,
                        )
                    }
                }
            } catch (error: InsufficientStorageException) {
                reportStorageError(result, error)
            } catch (error: ApkValidationException) {
                runOnUiThread {
                    result.error(
                        "INVALID_APK",
                        error.localizedMessage,
                        null,
                    )
                }
            } catch (error: Exception) {
                val diskFull = generateSequence<Throwable>(error) { it.cause }.any {
                    (it is ErrnoException && it.errno == OsConstants.ENOSPC) ||
                        it.message?.contains("ENOSPC") == true
                }
                if (diskFull) {
                    partial?.delete()
                    reportStorageError(result, storageError(cacheDir, requiredBytes(totalBytes, false)))
                } else {
                    runOnUiThread {
                        result.error(
                            "DOWNLOAD_FAILED",
                            error.localizedMessage ?: "APK indirilemedi.",
                            null,
                        )
                    }
                }
            } finally {
                partial?.delete()
                connection?.disconnect()
            }
        }
    }

    private fun requiredBytes(size: Long, cached: Boolean): Long {
        val factor = if (cached) 1L else 2L
        return size.coerceIn(0L, (Long.MAX_VALUE - MIN_FREE_STORAGE_RESERVE_BYTES) / factor) *
            factor + MIN_FREE_STORAGE_RESERVE_BYTES
    }

    private fun checkStorage(dir: File, size: Long, cached: Boolean = false) {
        val required = requiredBytes(size, cached)
        if (dir.usableSpace < required) throw storageError(dir, required)
    }

    private fun allocatableBytes(dir: File): Long? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            runCatching {
                val storage = getSystemService(StorageManager::class.java) ?: return@runCatching null
                storage.getAllocatableBytes(storage.getUuidForPath(dir))
            }.getOrNull()
        } else null

    // Reclaimable cache isn't free space. Don't evict other apps' data to install.
    private fun storageError(dir: File, required: Long) =
        InsufficientStorageException(required, dir.usableSpace, allocatableBytes(dir))

    private fun reportStorageError(result: MethodChannel.Result, error: InsufficientStorageException) {
        runOnUiThread {
            result.error("INSUFFICIENT_STORAGE", error.message, mapOf(
                "requiredBytes" to error.required,
                "availableBytes" to error.available,
                "allocatableBytes" to error.allocatable,
            ))
        }
    }

    // All cache operations and downloads share one worker, even after Activity recreation.
    private fun cleanUpdateCache(keep: File? = null): Long {
        val dir = File(cacheDir, UPDATE_CACHE_DIR)
        val files = dir.listFiles() ?: return 0L
        val installed = appVersionCode()
        var removed = 0L
        for (file in files) {
            if (file == keep || !file.isFile || !file.name.startsWith("furpa-terminal-")) continue
            val stale = when {
                file.name.endsWith(".apk.part") -> true
                file.name.endsWith(".apk") -> {
                    val info = try { archivePackageInfo(file, 0) } catch (_: Exception) { continue }
                    info == null || (info.packageName == packageName && packageVersionCode(info) <= installed)
                }
                else -> false
            }
            if (stale) {
                val size = file.length()
                if (file.delete()) removed += size
            }
        }
        return removed
    }

    private fun validateDownloadedApk(
        apkFile: File,
        expectedVersion: String?,
        expectedVersionCode: Long?,
    ) {
        val signingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            @Suppress("DEPRECATION")
            PackageManager.GET_SIGNATURES
        }
        val archiveInfo = archivePackageInfo(apkFile, signingFlags)
            ?: throw ApkValidationException(
                "Indirilen dosya gecerli bir Android APK'si degil.",
            )
        if (archiveInfo.packageName != packageName) {
            throw ApkValidationException(
                "Indirilen APK bu uygulamaya ait degil (${archiveInfo.packageName}).",
            )
        }

        val archiveVersion = archiveInfo.versionName.orEmpty()
        if (
            !expectedVersion.isNullOrBlank() &&
            compareVersions(archiveVersion, expectedVersion) < 0
        ) {
            throw ApkValidationException(
                "Sunucudaki APK surumu beklenen surumden eski. " +
                    "Beklenen: $expectedVersion, APK: $archiveVersion. " +
                    "APK dosyasini yeniden yayinlayin.",
            )
        }

        val archiveVersionCode = packageVersionCode(archiveInfo)
        if (expectedVersionCode != null && archiveVersionCode < expectedVersionCode) {
            throw ApkValidationException(
                "Sunucudaki APK yapi numarasi beklenenden eski. " +
                    "Beklenen: $expectedVersionCode, APK: $archiveVersionCode.",
            )
        }

        val installedInfo = installedPackageInfo(signingFlags)
        val installedVersionCode = packageVersionCode(installedInfo)
        if (archiveVersionCode <= installedVersionCode) {
            throw ApkValidationException(
                "Indirilen APK yeni degil. Kurulu yapi: $installedVersionCode, " +
                    "APK yapisi: $archiveVersionCode. Sunucudaki dosyayi kontrol edin.",
            )
        }

        val installedSignatures = signingDigests(installedInfo)
        val archiveSignatures = signingDigests(archiveInfo)
        if (
            installedSignatures.isNotEmpty() &&
            archiveSignatures.isNotEmpty() &&
            installedSignatures.intersect(archiveSignatures).isEmpty()
        ) {
            throw ApkValidationException(
                "Guncelleme APK'sinin imzasi kurulu uygulamayla uyusmuyor.",
            )
        }
    }

    private fun installedPackageInfo(flags: Int): PackageInfo {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(
                packageName,
                PackageManager.PackageInfoFlags.of(flags.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, flags)
        }
    }

    private fun archivePackageInfo(apkFile: File, flags: Int): PackageInfo? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageArchiveInfo(
                apkFile.absolutePath,
                PackageManager.PackageInfoFlags.of(flags.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageArchiveInfo(apkFile.absolutePath, flags)
        }
    }

    private fun packageVersionCode(packageInfo: PackageInfo): Long {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            packageInfo.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            packageInfo.versionCode.toLong()
        }
    }

    private fun signingDigests(packageInfo: PackageInfo): Set<String> {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = packageInfo.signingInfo ?: return emptySet()
            if (signingInfo.hasMultipleSigners()) {
                signingInfo.apkContentsSigners
            } else {
                signingInfo.signingCertificateHistory
            }
        } else {
            @Suppress("DEPRECATION")
            packageInfo.signatures
        }

        return signatures.orEmpty().map { signature ->
            MessageDigest.getInstance("SHA-256")
                .digest(signature.toByteArray())
                .joinToString("") { byte -> "%02x".format(byte) }
        }.toSet()
    }

    private fun normalizeVersion(version: String): String {
        return version.trim().removePrefix("v").substringBefore("+")
    }

    private fun compareVersions(left: String, right: String): Int {
        val leftParts = versionParts(left)
        val rightParts = versionParts(right)
        val maxSize = maxOf(leftParts.size, rightParts.size)

        for (index in 0 until maxSize) {
            val leftPart = leftParts.getOrElse(index) { 0 }
            val rightPart = rightParts.getOrElse(index) { 0 }
            if (leftPart != rightPart) {
                return leftPart.compareTo(rightPart)
            }
        }

        return 0
    }

    private fun versionParts(version: String): List<Int> {
        return normalizeVersion(version)
            .substringBefore("-")
            .split(".")
            .map { part -> part.filter(Char::isDigit).toIntOrNull() ?: 0 }
    }

    private fun emitDownloadProgress(
        requestId: String?,
        bytesRead: Long,
        totalBytes: Long,
    ) {
        if (requestId.isNullOrBlank()) {
            return
        }

        runOnUiThread {
            updateChannel.invokeMethod(
                "downloadProgress",
                mapOf(
                    "requestId" to requestId,
                    "bytesRead" to bytesRead,
                    "totalBytes" to totalBytes,
                ),
            )
        }
    }

    private fun openInstaller(apkFile: File): Boolean {
        if (!apkFile.exists()) {
            throw IOException("APK dosyasi bulunamadi.")
        }

        if (!canInstallApks()) {
            pendingApkFile = apkFile
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName"),
            )
            openUnknownSourcesSettings(settingsIntent)
            return false
        }

        val apkUri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            apkFile,
        )
        val installIntent = Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
            setDataAndType(apkUri, APK_MIME_TYPE)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
            putExtra(Intent.EXTRA_RETURN_RESULT, true)
        }

        startActivity(installIntent)
        return true
    }

    private fun openUnknownSourcesSettings(settingsIntent: Intent) {
        try {
            startActivity(settingsIntent)
        } catch (_: ActivityNotFoundException) {
            startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
        }
    }

    private fun canInstallApks(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()
    }

    private fun sanitizedFileName(fileName: String): String {
        val sanitized = fileName.replace(Regex("[^A-Za-z0-9._-]"), "_")
        return sanitized.takeIf { it.startsWith("furpa-terminal-") && it.endsWith(".apk") }
            ?: DEFAULT_APK_FILE_NAME
    }

    private companion object {
        val updateWorker = Executors.newSingleThreadExecutor { Thread(it, "furpa-apk-update") }
        const val UPDATE_CHANNEL = "furpa_merkez_terminal/update"
        const val DEFAULT_APK_FILE_NAME = "furpa-terminal-update.apk"
        const val UPDATE_CACHE_DIR = "updates"
        const val APK_MIME_TYPE = "application/vnd.android.package-archive"
        const val CONNECT_TIMEOUT_MS = 15_000
        const val READ_TIMEOUT_MS = 60_000
        const val PROGRESS_EMIT_INTERVAL_MS = 250L
        const val BYTES_PER_MB = 1024L * 1024L
        const val MIN_FREE_STORAGE_RESERVE_BYTES = 32L * BYTES_PER_MB
    }
}

private class InsufficientStorageException(
    val required: Long,
    val available: Long,
    val allocatable: Long?,
) : IOException("Guncelleme icin yeterli bos alan yok.")

private class ApkValidationException(message: String) : IOException(message)
