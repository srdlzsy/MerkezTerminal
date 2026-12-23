import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TokenStorage {
  TokenStorage({
    SharedPreferencesAsync? preferences,
    FlutterSecureStorage? secureStorage,
  }) : _preferences = preferences ?? SharedPreferencesAsync(),
       _secureStorage = secureStorage ?? const FlutterSecureStorage();

  final SharedPreferencesAsync _preferences;
  final FlutterSecureStorage _secureStorage;

  static const String _tokenKey = 'session.accessToken';
  static const String _refreshTokenKey = 'session.refreshToken';
  static const String _cachedSessionKey = 'session.cachedAuthSession';
  static const String _deviceIdKey = 'installation.deviceId';
  static const String _authClientProfileKey = 'session.authClientProfile';

  Future<String?> readToken() async {
    return _readSecret(_tokenKey);
  }

  Future<void> writeToken(String token) async {
    await _writeSecret(_tokenKey, token);
  }

  Future<String?> readRefreshToken() async {
    return _readSecret(_refreshTokenKey);
  }

  Future<void> writeRefreshToken(String? refreshToken) async {
    final normalized = refreshToken?.trim() ?? '';
    if (normalized.isEmpty) {
      await _deleteSecret(_refreshTokenKey);
      return;
    }

    await _writeSecret(_refreshTokenKey, normalized);
  }

  Future<String?> readCachedSessionJson() {
    return _preferences.getString(_cachedSessionKey);
  }

  Future<void> writeCachedSessionJson(String rawJson) async {
    await _preferences.setString(_cachedSessionKey, rawJson);
  }

  Future<String> readOrCreateDeviceId() async {
    final existing = (await _preferences.getString(_deviceIdKey))?.trim() ?? '';
    if (existing.isNotEmpty) {
      return existing;
    }

    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    final suffix = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    final deviceId = 'terminal-$suffix';
    await _preferences.setString(_deviceIdKey, deviceId);
    return deviceId;
  }

  Future<bool> ensureAuthClientProfile(String clientType) async {
    final normalizedClientType = clientType.trim().toLowerCase();
    final storedClientType =
        (await _preferences.getString(
          _authClientProfileKey,
        ))?.trim().toLowerCase() ??
        '';
    if (storedClientType == normalizedClientType) {
      return true;
    }

    final hasExistingSession =
        (await _readSecret(_tokenKey))?.isNotEmpty == true ||
        (await _readSecret(_refreshTokenKey))?.isNotEmpty == true ||
        (await _preferences.getString(_cachedSessionKey))?.isNotEmpty == true;
    if (hasExistingSession) {
      await _deleteSecret(_tokenKey);
      await _deleteSecret(_refreshTokenKey);
      await _preferences.remove(_cachedSessionKey);
    }
    await _preferences.setString(_authClientProfileKey, normalizedClientType);
    return !hasExistingSession;
  }

  Future<void> clear() async {
    await _deleteSecret(_tokenKey);
    await _deleteSecret(_refreshTokenKey);
    await _preferences.remove(_cachedSessionKey);
  }

  Future<String?> _readSecret(String key) async {
    final secureValue = await _readSecureValue(key);
    if (secureValue != null && secureValue.isNotEmpty) {
      return secureValue;
    }

    final legacyValue = await _preferences.getString(key);
    if (legacyValue == null || legacyValue.isEmpty) {
      return null;
    }

    if (await _writeSecureValue(key, legacyValue)) {
      await _preferences.remove(key);
    }
    return legacyValue;
  }

  Future<void> _writeSecret(String key, String value) async {
    if (!await _writeSecureValue(key, value)) {
      await _preferences.setString(key, value);
      return;
    }

    await _preferences.remove(key);
  }

  Future<void> _deleteSecret(String key) async {
    await _deleteSecureValue(key);
    await _preferences.remove(key);
  }

  Future<String?> _readSecureValue(String key) async {
    try {
      return await _secureStorage.read(key: key);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> _writeSecureValue(String key, String value) async {
    try {
      await _secureStorage.write(key: key, value: value);
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> _deleteSecureValue(String key) async {
    try {
      await _secureStorage.delete(key: key);
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }
}
