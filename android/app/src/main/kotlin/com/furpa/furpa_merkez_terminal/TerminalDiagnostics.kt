package com.furpa.furpa_merkez_terminal

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.SystemClock
import java.io.File

internal object TerminalDiagnostics {
    @Suppress("DEPRECATION")
    fun read(activity: Activity): Map<String, Any> {
        val result = mutableMapOf<String, Any>()
        result["densityDpi"] = activity.resources.displayMetrics.densityDpi
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            runCatching {
                val mode = activity.windowManager.defaultDisplay.mode
                result["screenWidthPx"] = mode.physicalWidth
                result["screenHeightPx"] = mode.physicalHeight
            }
            Build.VERSION.SECURITY_PATCH?.let { result["securityPatch"] = it }
            runCatching {
                val manager = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                val network = manager.activeNetwork
                val caps = network?.let { manager.getNetworkCapabilities(it) }
                result["networkType"] = when {
                    network == null -> "offline"
                    caps == null -> return@runCatching
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
                    else -> "other"
                }
            }
        }
        runCatching {
            val memory = ActivityManager.MemoryInfo()
            (activity.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(memory)
            if (memory.totalMem > 0) result["totalRamBytes"] = memory.totalMem
        }
        runCatching {
            val intent = activity.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                ?: return@runCatching
            val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
            val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
            if (scale > 0 && level in 0..scale) result["batteryPercent"] = level * 100 / scale
            when (intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)) {
                BatteryManager.BATTERY_STATUS_CHARGING, BatteryManager.BATTERY_STATUS_FULL ->
                    result["isCharging"] = true
                BatteryManager.BATTERY_STATUS_DISCHARGING, BatteryManager.BATTERY_STATUS_NOT_CHARGING ->
                    result["isCharging"] = false
            }
        }
        runCatching { cacheSize(activity.cacheDir)?.let { result["appCacheBytes"] = it } }
        return result
    }

    // Never report a partial scan as the size. Do not follow symbolic links.
    private fun cacheSize(root: File): Long? {
        val until = SystemClock.elapsedRealtime() + 250
        var size = 0L
        var visited = 0
        val directories = java.util.ArrayDeque<File>()
        directories.add(root.canonicalFile)
        while (!directories.isEmpty()) {
            for (file in directories.removeFirst().listFiles() ?: return null) {
                if (++visited > 4000 || SystemClock.elapsedRealtime() > until) return null
                if (file.canonicalFile != file) continue
                if (file.isDirectory) directories.add(file)
                else if (file.isFile) size += file.length()
            }
        }
        return size
    }
}
