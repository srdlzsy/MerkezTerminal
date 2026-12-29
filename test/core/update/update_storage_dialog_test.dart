import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/update/app_update_service.dart';
import 'package:furpa_merkez_terminal/core/update/update_storage_dialog.dart';
import 'package:http/testing.dart';

void main() {
  testWidgets(
    'low storage: cleanup refreshes free space and retry is explicit',
    (tester) async {
      tester.view.physicalSize = const Size(240, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const channel = MethodChannel('test/updates');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      const mb = 1024 * 1024;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'openStorageSettings') return true;
        return {'availableBytes': 55 * mb, 'removedBytes': 10 * mb};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final service = AppUpdateService(
        httpClient: MockClient((_) => throw StateError('Unexpected request')),
        channel: channel,
      );
      bool? retry;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  retry = await showDialog<bool>(
                    context: context,
                    builder: (_) => UpdateStorageDialog(
                      service: service,
                      details: const {
                        'requiredBytes': 92 * mb,
                        'availableBytes': 45 * mb,
                      },
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      for (final label in [
        'Open',
        'Eski APK’ları temizle',
        'Depolama ayarları',
        'Tekrar dene',
      ]) {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        if (label == 'Open') {
          expect(find.text('Eksik: 47.0 MB'), findsOneWidget);
        }
        if (label == 'Eski APK’ları temizle') {
          expect(find.text('Eksik: 37.0 MB'), findsOneWidget);
        }
      }
      expect(calls, ['cleanUpdateCache', 'openStorageSettings']);
      expect(retry, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
