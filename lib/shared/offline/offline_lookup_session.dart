import 'dart:async';

import 'package:furpa_merkez_terminal/core/network/api_exception.dart';

/// Read-only lookups may fall back locally; create requests never use this path.
class OfflineLookupSession {
  OfflineLookupSession({
    bool localOnly = false,
    this.remoteTimeout = const Duration(seconds: 3),
  }) : _localOnly = localOnly;

  final Duration remoteTimeout;
  bool _localOnly;
  bool get isLocalOnly => _localOnly;

  Future<List<T>> search<T>({
    required Future<List<T>> Function() remote,
    required Future<List<T>> Function() local,
  }) async {
    if (!_localOnly) {
      try {
        return await remote().timeout(remoteTimeout);
      } on TimeoutException {
        _localOnly = true;
      } on ApiException catch (error) {
        if (error.statusCode != 0 &&
            error.statusCode != 408 &&
            error.statusCode < 500) {
          rethrow;
        }
        _localOnly = true;
      }
    }
    return local();
  }
}

const offlineProductNotFoundMessage =
    'Urun cihaz katalogunda bulunamadi. Barkodu kontrol edin; internet varken '
    'ana sayfadan urun katalogunu yenileyin. Mevcut bilgileriniz korunur.';
