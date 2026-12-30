import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_save_summary.dart';

import '../support/pda_create_screen_contract.dart';

void main() {
  final summary = TerminalSaveSummary.receiving(
    customer: '32000391 · Çok uzun firma adı ve şube açıklaması',
    document: 'IRS.123456789',
    localOnly: true,
    lines: [
      (dispatch: 10, accepted: 8, unit: 'AD'),
      (dispatch: 10, accepted: 12, unit: 'ADET'),
      (dispatch: 3, accepted: 3, unit: 'KG'),
    ],
  );

  test(
    'compares each line, never adding unrelated units or netting differences',
    () {
      expect(summary.details['İrsaliye'], '20 ADET · 3 KG');
      expect(summary.details['Fiili'], '20 ADET · 3 KG');
      expect(summary.details['Eksik'], '2 ADET');
      expect(summary.details['Fazla'], '2 ADET');
    },
  );

  for (final profile in fieldPdaProfiles) {
    testWidgets('save summary: ${profile.name}, keyboard and scanner', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = profile.size;
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final decisions = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(profile.textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async =>
                    decisions.add(await summary.confirm(context)),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.text('Cihaza kaydedilecek'), findsOneWidget);
        expect(find.text('Geri Dön').hitTestable(), findsOneWidget);
        expect(find.text('Kaydet').hitTestable(), findsOneWidget);
      }

      await open();
      for (final key in [
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
      }
      expect(decisions, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(decisions, [false]);
      await open();
      await tester.ensureVisible(find.text('Fazla'));
      await tester.pumpAndSettle();
      expect(find.text('Fazla').hitTestable(), findsOneWidget);
      await confirmDocumentSave(tester);
      await tester.pumpAndSettle();
      expect(decisions, [false, true]);
      expect(tester.takeException(), isNull);
    });
  }
}
