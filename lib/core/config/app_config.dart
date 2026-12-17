import 'package:flutter/foundation.dart';

abstract final class AppConfig {
  static const String appName = 'Furpa Merkez Terminal';
  static const String clientVersion = '1.1.117+2117';
  static const Duration requestTimeout = Duration(seconds: 300);
  static const Duration barcodeLookupTimeout = Duration(seconds: 15);
  static const Duration createRequestTimeout = Duration(minutes: 5);
  static const String _defaultBaseUrl = 'http://10.0.0.100:7508';
  static const String updateManifestUrl = String.fromEnvironment(
    'UPDATE_MANIFEST_URL',
    defaultValue: 'http://10.0.0.100:802/Terminal/version.json',
  );
  static const bool greenGrocerProductCasesOrderLinkingEnabled =
      bool.fromEnvironment(
        'GreenGrocerProductCases__OrderLinkingEnabled',
        defaultValue: false,
      );
  static const bool greenGrocerProductCasesEnabled = bool.fromEnvironment(
    'GreenGrocerProductCases__Enabled',
    defaultValue: false,
  );

  static String get baseUrl {
    const configured = String.fromEnvironment('API_BASE_URL');

    if (configured.isNotEmpty) {
      return _normalizeBaseUrl(configured);
    }

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      const configuredAndroid = String.fromEnvironment('API_BASE_URL_ANDROID');

      if (configuredAndroid.isNotEmpty) {
        return _normalizeBaseUrl(configuredAndroid);
      }

      return _defaultBaseUrl;
    }

    if (kIsWeb) {
      const configuredWeb = String.fromEnvironment('API_BASE_URL_WEB');

      if (configuredWeb.isNotEmpty) {
        return _normalizeBaseUrl(configuredWeb);
      }

      return _defaultBaseUrl;
    }

    const configuredDesktop = String.fromEnvironment('API_BASE_URL_DESKTOP');

    if (configuredDesktop.isNotEmpty) {
      return _normalizeBaseUrl(configuredDesktop);
    }

    return _defaultBaseUrl;
  }

  static String _normalizeBaseUrl(String value) {
    final trimmed = value.trim();

    if (trimmed.endsWith('/')) {
      return trimmed.substring(0, trimmed.length - 1);
    }

    return trimmed;
  }

  static String? get authRefreshPath {
    const configured = String.fromEnvironment(
      'AUTH_REFRESH_PATH',
      defaultValue: '/api/auth/refresh',
    );
    return _normalizeOptionalPath(configured);
  }

  static String? get authLogoutPath {
    const configured = String.fromEnvironment(
      'AUTH_LOGOUT_PATH',
      defaultValue: '/api/auth/logout',
    );
    return _normalizeOptionalPath(configured);
  }

  static String? _normalizeOptionalPath(String value) {
    final trimmed = value.trim();

    if (trimmed.isEmpty) {
      return null;
    }

    if (trimmed.startsWith('/')) {
      return trimmed;
    }

    return '/$trimmed';
  }
}
