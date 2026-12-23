import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/storage/token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (_) async => throw PlatformException(code: 'unavailable'),
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SharedPreferencesAsyncPlatform.instance = null;
  });

  test('fallback access and refresh tokens survive repeated reads', () async {
    final storage = TokenStorage();
    await storage.writeToken('access-token');
    await storage.writeRefreshToken('refresh-token');
    for (var i = 0; i < 3; i++) {
      expect(await storage.readToken(), 'access-token');
      expect(await storage.readRefreshToken(), 'refresh-token');
    }
    await storage.clear();
    expect(await storage.readToken(), isNull);
    expect(await storage.readRefreshToken(), isNull);
  });

  test(
    'successful secure migration removes only the migrated fallback',
    () async {
      final secrets = <String, String>{};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final arguments = Map<String, dynamic>.from(call.arguments as Map);
            final key = arguments['key'] as String;
            if (call.method == 'write') {
              secrets[key] = arguments['value'] as String;
            }
            if (call.method == 'read') return secrets[key];
            return null;
          });
      final preferences = SharedPreferencesAsync();
      await preferences.setString('session.accessToken', 'legacy-access');
      await preferences.setString('session.refreshToken', 'legacy-refresh');
      final storage = TokenStorage(preferences: preferences);
      expect(await storage.readToken(), 'legacy-access');
      expect(await preferences.getString('session.accessToken'), isNull);
      expect(
        await preferences.getString('session.refreshToken'),
        'legacy-refresh',
      );
      expect(await storage.readToken(), 'legacy-access');
    },
  );
}
