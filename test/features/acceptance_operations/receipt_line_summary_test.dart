import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/presentation/widgets/receipt_line_summary.dart';

void main() {
  testWidgets(
    'receipt totals keep units separate and expose both filters on a PDA',
    (tester) async {
      tester.view.physicalSize = const Size(240, 400);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      ReceiptLineFilter? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiptLineSummary(
              customer: 'Test',
              document: 'ABC.1',
              filter: ReceiptLineFilter.all,
              onFilter: (filter) => selected = filter,
              actions: const [SizedBox(width: 88)],
              lines: const [
                (
                  dispatch: 20.0,
                  accepted: 20.0,
                  unit: 'ADET',
                  warehouse: false,
                ),
                (dispatch: 5.0, accepted: 4.0, unit: 'KG', warehouse: false),
                (dispatch: 2.0, accepted: 0.0, unit: 'adet', warehouse: true),
              ],
            ),
          ),
        ),
      );
      for (final (label, filter) in [
        ('Fark (2)', ReceiptLineFilter.difference),
        ('Depo (1)', ReceiptLineFilter.warehouse),
      ]) {
        await tester.tap(find.byType(InkWell).first);
        await tester.pumpAndSettle();
        expect(find.textContaining('22 ADET'), findsOneWidget);
        expect(find.textContaining('5 KG'), findsOneWidget);
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(selected, filter);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
