import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TerminalDiagnostics {
  TerminalDiagnostics({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _preferences;
  static const _channel = MethodChannel('furpa_merkez_terminal/update');
  static const _errorKey = 'installation.lastUpdateFailure';
  static const _errorCodes = {
    'INSUFFICIENT_STORAGE',
    'INVALID_APK',
    'INSTALL_FAILED',
    'DOWNLOAD_FAILED',
    'INVALID_URL',
    'UPDATE_FAILED',
  };

  String _syncKey(String user, String warehouse) =>
      'installation.lastSync.$user.$warehouse';

  void recordSync(String user, String warehouse) {
    unawaited(
      _save(
        _syncKey(user, warehouse),
        DateTime.now().toUtc().toIso8601String(),
      ),
    );
  }

  Future<void> _save(String key, String data) async {
    try {
      await _preferences.setString(key, data);
    } on Object {
      // A measurement must never change the outcome of a stock transaction.
    }
  }

  Future<void> recordUpdateError(String version, int? build, String code) =>
      _save(
        _errorKey,
        jsonEncode({
          'version': version,
          'build': build,
          'code': _errorCodes.contains(code) ? code : 'UPDATE_FAILED',
          'at': DateTime.now().toUtc().toIso8601String(),
        }),
      );

  Future<Map<String, Object?>> history(
    String version,
    int build,
    String user,
    String warehouse,
  ) async {
    final data = <String, Object?>{};
    final sync = await _preferences.getString(_syncKey(user, warehouse));
    if (sync != null && DateTime.tryParse(sync) != null) {
      data['lastSuccessfulSyncAtUtc'] = sync;
    }
    final raw = await _preferences.getString(_errorKey);
    if (raw == null) return data;
    final failure = jsonDecode(raw) as Map<String, dynamic>;
    if (failure['version'] != version ||
        (failure['build'] != null && failure['build'] != build)) {
      await _preferences.remove(_errorKey);
    } else if (_errorCodes.contains(failure['code']) &&
        DateTime.tryParse(failure['at'].toString()) != null) {
      data['lastUpdateErrorCode'] = failure['code'];
      data['lastUpdateErrorAtUtc'] = failure['at'];
    }
    return data;
  }

  static Map<String, Object?> pendingSummary(
    Iterable<(String, DateTime?)> rows,
  ) {
    final ids = <String>{};
    DateTime? oldest;
    for (final (id, date) in rows) {
      if (id.trim().isEmpty) continue;
      ids.add(id.trim().toLowerCase());
      if (date != null && (oldest == null || date.isBefore(oldest))) {
        oldest = date;
      }
    }
    return {
      'pendingOfflineCount': ids.length,
      if (oldest != null)
        'oldestPendingAtUtc': oldest.toUtc().toIso8601String(),
    };
  }

  static Map<String, Object?> viewport(MediaQueryData media) {
    final size = media.size;
    if (size.isEmpty) return {};
    final safe = media.viewPadding;
    final result = <String, Object?>{
      'viewportWidthDp': size.width.round(),
      'viewportHeightDp': size.height.round(),
      'usableWidthDp': (size.width - safe.horizontal).round(),
      'usableHeightDp': (size.height - safe.vertical).round(),
      'textScale': media.textScaler.scale(16) / 16,
    };
    result.removeWhere((_, value) => value is num && value <= 0);
    return result;
  }

  Future<Map<String, Object?>> collect({
    required String version,
    required int build,
    required String user,
    required String warehouse,
    required Future<Map<String, Object?>> Function() queue,
  }) async {
    final data = <String, Object?>{};
    try {
      final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
      if (view != null) data.addAll(viewport(MediaQueryData.fromView(view)));
    } on Object {
      // The app may not have a view during startup.
    }
    Future<Map<String, Object?>> optional(
      Future<Map<String, Object?>> Function() read,
    ) async {
      try {
        return await read().timeout(const Duration(seconds: 2));
      } on Object {
        return {};
      }
    }

    final results = await Future.wait([
      optional(
        () async =>
            await _channel.invokeMapMethod<String, Object?>(
              'getTerminalDiagnostics',
            ) ??
            {},
      ),
      optional(() => history(version, build, user, warehouse)),
      optional(queue),
    ]);
    for (final result in results) {
      data.addAll(result);
    }
    final patch = data['securityPatch']?.toString();
    if (patch != null) {
      final date = DateTime.tryParse(patch);
      if (date == null || date.toIso8601String().split('T').first != patch) {
        data.remove('securityPatch');
      }
    }
    return data;
  }
}
