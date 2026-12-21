import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/update/app_update_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('furpa_merkez_terminal/update');

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  for (final installed in [
    (abi: 'arm64-v8a', build: 4117),
    (abi: 'armeabi-v7a', build: 3117),
    (abi: 'x86_64', build: 6117),
    (abi: 'arm64-v8a', build: 2117),
  ]) {
    test(
      '117 build ${installed.build} on ${installed.abi} selects the matching 118 APK',
      () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'getAppVersionInfo') {
                return {
                  'versionName': '1.1.117',
                  'versionCode': installed.build,
                };
              }
              if (call.method == 'getSupportedAbis') return [installed.abi];
              return null;
            });
        final service = AppUpdateService(
          channel: channel,
          manifestUri: Uri.parse('http://updates.test/version.json'),
          httpClient: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'version': '1.1.118',
                'apk':
                    'http://updates.test/furpa-terminal-1.1.118-2118-universal.apk',
                'android': {
                  'apks': {
                    for (final abi in ['arm64-v8a', 'armeabi-v7a', 'x86_64'])
                      abi:
                          'http://updates.test/furpa-terminal-1.1.118-2118-$abi.apk',
                  },
                },
              }),
              200,
            ),
          ),
        );
        final update = await service.checkForUpdate();
        expect(update?.currentVersion, '1.1.117');
        expect(update?.currentBuildNumber, installed.build);
        expect(update?.version, '1.1.118');
        expect(update?.apkAbi, installed.abi);
        expect(
          update?.apkUri.toString(),
          'http://updates.test/furpa-terminal-1.1.118-2118-${installed.abi}.apk',
        );
      },
    );
  }

  test(
    'checkForUpdate returns remote APK when manifest version is newer',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getAppVersion') {
              return '1.1.20';
            }
            return null;
          });

      final service = AppUpdateService(
        httpClient: MockClient((request) async {
          expect(
            request.url.origin + request.url.path,
            'http://updates.test/version.json',
          );
          expect(request.url.queryParameters['_ts'], isNotEmpty);
          return http.Response(
            '{"version":"1.1.21","apk":"http://updates.test/app-release.apk"}',
            200,
          );
        }),
        manifestUri: Uri.parse('http://updates.test/version.json'),
        channel: channel,
      );

      final updateInfo = await service.checkForUpdate();

      expect(updateInfo?.currentVersion, '1.1.20');
      expect(updateInfo?.version, '1.1.21');
      expect(
        updateInfo?.apkUri.toString(),
        'http://updates.test/app-release.apk',
      );
    },
  );

  test(
    'checkForUpdate selects ABI specific APK before universal fallback',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getAppVersion') {
              return '1.1.20';
            }
            if (call.method == 'getSupportedAbis') {
              return <String>['arm64-v8a', 'armeabi-v7a'];
            }
            return null;
          });

      final service = AppUpdateService(
        httpClient: MockClient((request) async {
          expect(
            request.url.origin + request.url.path,
            'http://updates.test/version.json',
          );
          expect(request.url.queryParameters['_ts'], isNotEmpty);
          return http.Response('''
            {
              "version": "1.1.21",
              "apk": "http://updates.test/app-universal-release.apk",
              "android": {
                "apks": {
                  "armeabi-v7a": "http://updates.test/app-armeabi-v7a-release.apk",
                  "arm64-v8a": "http://updates.test/app-arm64-v8a-release.apk"
                }
              }
            }
            ''', 200);
        }),
        manifestUri: Uri.parse('http://updates.test/version.json'),
        channel: channel,
      );

      final updateInfo = await service.checkForUpdate();

      expect(updateInfo?.version, '1.1.21');
      expect(updateInfo?.apkAbi, 'arm64-v8a');
      expect(
        updateInfo?.apkUri.toString(),
        'http://updates.test/app-arm64-v8a-release.apk',
      );
    },
  );

  for (final installedVersion in <String>['1.1.108', '1.1.109']) {
    test(
      '$installedVersion can update directly to 1.1.110 with ABI manifest',
      () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'getAppVersion') {
                return installedVersion;
              }
              if (call.method == 'getSupportedAbis') {
                return <String>['arm64-v8a', 'armeabi-v7a'];
              }
              return null;
            });

        final service = AppUpdateService(
          httpClient: MockClient((_) async {
            return http.Response('''
              {
                "version": "1.1.110",
                "apk": "http://updates.test/furpa-terminal-1.1.110-2110-universal.apk",
                "android": {
                  "apks": {
                    "armeabi-v7a": "http://updates.test/furpa-terminal-1.1.110-2110-armeabi-v7a.apk",
                    "arm64-v8a": "http://updates.test/furpa-terminal-1.1.110-2110-arm64-v8a.apk"
                  }
                }
              }
              ''', 200);
          }),
          manifestUri: Uri.parse('http://updates.test/version.json'),
          channel: channel,
        );

        final updateInfo = await service.checkForUpdate();

        expect(updateInfo?.currentVersion, installedVersion);
        expect(updateInfo?.version, '1.1.110');
        expect(updateInfo?.apkAbi, 'arm64-v8a');
        expect(
          updateInfo?.apkUri.toString(),
          'http://updates.test/furpa-terminal-1.1.110-2110-arm64-v8a.apk',
        );
      },
    );
  }

  test(
    'checkForUpdate uses Android build number when manifest provides it',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getAppVersionInfo') {
              return <String, Object?>{
                'versionName': '1.1.83',
                'versionCode': 84,
              };
            }
            return null;
          });

      final service = AppUpdateService(
        httpClient: MockClient((_) async {
          return http.Response(
            '{"version":"1.1.83","buildNumber":85,'
            '"apk":"http://updates.test/app-release.apk"}',
            200,
          );
        }),
        manifestUri: Uri.parse('http://updates.test/version.json'),
        channel: channel,
      );

      final updateInfo = await service.checkForUpdate();

      expect(updateInfo?.currentBuildNumber, 84);
      expect(updateInfo?.buildNumber, 85);
      expect(updateInfo?.version, '1.1.83');
    },
  );

  test('getInstalledVersion exposes version and Android build label', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getAppVersionInfo') {
            return <String, Object?>{
              'versionName': '1.1.89',
              'versionCode': 90,
            };
          }
          return null;
        });

    final service = AppUpdateService(
      httpClient: MockClient((_) async => http.Response('{}', 200)),
      manifestUri: Uri.parse('http://updates.test/version.json'),
      channel: channel,
    );

    final installed = await service.getInstalledVersion();

    expect(installed?.version, '1.1.89');
    expect(installed?.buildNumber, 90);
    expect(installed?.label, '1.1.89 (90)');
  });

  test(
    'checkForUpdate does not loop when build number is already installed',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getAppVersionInfo') {
              return <String, Object?>{
                'versionName': '1.1.83',
                'versionCode': 84,
              };
            }
            return null;
          });

      final service = AppUpdateService(
        httpClient: MockClient((_) async {
          return http.Response(
            '{"version":"1.1.99","buildNumber":84,'
            '"apk":"http://updates.test/app-release.apk"}',
            200,
          );
        }),
        manifestUri: Uri.parse('http://updates.test/version.json'),
        channel: channel,
      );

      expect(await service.checkForUpdate(), isNull);
    },
  );

  test(
    'checkForUpdate falls back to universal APK without matching ABI',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getAppVersion') {
              return '1.1.20';
            }
            if (call.method == 'getSupportedAbis') {
              return <String>['x86'];
            }
            return null;
          });

      final service = AppUpdateService(
        httpClient: MockClient((_) async {
          return http.Response('''
          {
            "version": "1.1.21",
            "android": {
              "universalUrl": "http://updates.test/app-universal-release.apk",
              "apks": {
                "arm64-v8a": "http://updates.test/app-arm64-v8a-release.apk"
              }
            }
          }
          ''', 200);
        }),
        manifestUri: Uri.parse('http://updates.test/version.json'),
        channel: channel,
      );

      final updateInfo = await service.checkForUpdate();

      expect(updateInfo?.apkAbi, isNull);
      expect(
        updateInfo?.apkUri.toString(),
        'http://updates.test/app-universal-release.apk',
      );
    },
  );

  test(
    'downloadAndInstall sends sanitized update file request to channel',
    () async {
      Object? sentArguments;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'downloadAndInstallApk');
            sentArguments = call.arguments;
            return true;
          });

      final service = AppUpdateService(
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        manifestUri: Uri.parse('http://updates.test/version.json'),
        channel: channel,
      );

      final opened = await service.downloadAndInstall(
        AppUpdateInfo(
          currentVersion: '1.1.20',
          version: '1.1.21 beta/terminal',
          apkUri: Uri.parse('http://updates.test/app-release.apk'),
          currentBuildNumber: 20,
          buildNumber: 21,
          apkAbi: 'arm64-v8a',
        ),
      );

      expect(opened, isTrue);
      final arguments = sentArguments as Map<Object?, Object?>;
      expect(arguments['url'], 'http://updates.test/app-release.apk');
      expect(
        arguments['fileName'],
        'furpa-terminal-1.1.21_beta_terminal-arm64-v8a.apk',
      );
      expect(arguments['requestId'], isA<String>());
      expect(arguments['expectedVersion'], '1.1.21 beta/terminal');
      expect(arguments['expectedVersionCode'], 21);
      expect(arguments['installedVersionCode'], 20);
    },
  );

  test('checkForUpdate skips invalid manifest URL', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getAppVersion') {
            return '1.1.20';
          }
          return null;
        });

    final service = AppUpdateService(
      httpClient: MockClient((request) async {
        fail('Invalid manifest URL should not be requested.');
      }),
      manifestUri: Uri.parse('/version.json'),
      channel: channel,
    );

    expect(await service.checkForUpdate(), isNull);
  });
}
