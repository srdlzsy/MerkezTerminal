import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/expiry_shelf_control/data/expiry_shelf_control_repository.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/expiry_shelf_control/presentation/views/expiry_shelf_control_page.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';

import '../../support/barcode_resolution_test_data.dart';

void main() {
  testWidgets('renders on a 320x533 PDA and submits scanner Tab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 533);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeExpiryShelfControlRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).first, '8690000000012');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();

    expect(repository.resolvedBarcodes, <String>['8690000000012']);
    expect(find.text('Test Urun'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'failed second lookup cannot save the previously selected stock',
    (tester) async {
      final repository = _FakeExpiryShelfControlRepository();
      await tester.pumpWidget(_app(repository));
      await tester.pumpAndSettle();

      final lookup = find.byType(TextFormField).first;
      await tester.enterText(lookup, '8690000000012');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Test Urun'), findsOneWidget);

      await tester.tap(lookup);
      await tester.enterText(lookup, 'missing');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.text('Test Urun'), findsNothing);
      expect(find.textContaining('Urun bulunamadi'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Kaydet'), findsNothing);
    },
  );

  testWidgets('blocks a product that is not usable for the operation', (
    tester,
  ) async {
    final repository = _FakeExpiryShelfControlRepository();
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    final lookup = find.byType(TextFormField).first;
    await tester.enterText(lookup, 'blocked');
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await tester.pumpAndSettle();

    expect(find.text('Bu urun raf kontrolunde kullanilamaz.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Kaydet'), findsNothing);
  });
}

Widget _app(ExpiryShelfControlRepository repository) => MaterialApp(
  home: ExpiryShelfControlPage(
    repository: repository,
    accessToken: 'token',
    warehouseNo: '116',
    canCreate: true,
  ),
);

class _FakeExpiryShelfControlRepository
    implements ExpiryShelfControlRepository {
  final List<String> resolvedBarcodes = <String>[];

  @override
  Future<BarcodeResolutionResult> resolveBarcode({
    required String accessToken,
    required String warehouseNo,
    required String barcode,
  }) async {
    resolvedBarcodes.add(barcode);
    if (barcode == 'missing') {
      return buildBarcodeResolutionResult(
        barcode: barcode,
        isFound: false,
        stockCode: '',
      );
    }
    if (barcode == 'blocked') {
      return buildBarcodeResolutionResult(
        barcode: barcode,
        isUsableInOperation: false,
        operationDecision: 'Bu urun raf kontrolunde kullanilamaz.',
      );
    }
    return buildBarcodeResolutionResult(barcode: barcode);
  }

  @override
  Future<List<ExpiryShelfListItem>> fetchLatest({
    required String accessToken,
    required String warehouseNo,
  }) async => <ExpiryShelfListItem>[];

  @override
  Future<void> createCheck({
    required String accessToken,
    required String clientRequestId,
    required String warehouseNo,
    required String stockCode,
    required String barcode,
    required String note,
    required List<Map<String, dynamic>> batches,
  }) async {}
}
