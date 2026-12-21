import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/expiry_shelf_control/data/expiry_shelf_control_repository.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/expiry_shelf_control/presentation/views/expiry_shelf_control_page.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';

import '../../support/barcode_resolution_test_data.dart';

void main() {
  for (final scenario in [
    (size: const Size(240, 480), keyboard: 0.0, textScale: 1.0),
    (size: const Size(320, 533), keyboard: 0.0, textScale: 1.0),
    (size: const Size(360, 640), keyboard: 0.0, textScale: 1.0),
    (size: const Size(320, 480), keyboard: 160.0, textScale: 1.4),
  ]) {
    testWidgets('shared SKT entry row fits $scenario and resolves with Urun', (
      tester,
    ) async {
      tester.view.physicalSize = scenario.size;
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = FakeViewPadding(bottom: scenario.keyboard);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final repository = _FakeExpiryShelfControlRepository();
      await tester.pumpWidget(_app(repository, textScale: scenario.textScale));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.text('Giris satiri'), findsOneWidget);
      expect(find.byTooltip('Kamera ile oku').hitTestable(), findsOneWidget);
      if (scenario.size.width >= 320) {
        expect(find.text('Oku'), findsOneWidget);
      }
      final lookup = find.byType(ProductLookupField);
      expect(lookup.hitTestable(), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '8690000000012');
      final search = find.widgetWithText(FilledButton, 'Urun');
      expect(search.hitTestable(), findsOneWidget);
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(repository.resolvedBarcodes, ['8690000000012']);
      expect(find.text('Test Urun'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('read-only SKT entry disables product and camera lookup', (
    tester,
  ) async {
    final repository = _FakeExpiryShelfControlRepository();
    await tester.pumpWidget(_app(repository, canCreate: false));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ProductLookupField>(find.byType(ProductLookupField))
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Urun'))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Oku'))
          .onPressed,
      isNull,
    );
    expect(repository.resolvedBarcodes, isEmpty);
  });

  testWidgets('long observation quantities fit narrow PDA list rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(240, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _FakeExpiryShelfControlRepository()
      ..items = [
        ExpiryShelfListItem(
          checkId: 'check-1',
          batchId: 'batch-1',
          stockCode: '015792',
          stockName: 'UZUN ISIMLI RAF KONTROL URUNU',
          unitName: 'KILOGRAM',
          expiryDate: DateTime(2027, 1, 1),
          quantity: 123456789.125,
          daysRemaining: 10,
          status: 'Tracked',
        ),
      ];
    await tester.pumpWidget(_app(repository, canUpdate: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    expect(find.text('123456789.125 KILOGRAM'), findsOneWidget);
  });

  testWidgets('hardware Back cannot abandon an in-flight shelf write', (
    tester,
  ) async {
    final saved = Completer<void>();
    addTearDown(() {
      if (!saved.isCompleted) saved.complete();
    });
    final repository = _FakeExpiryShelfControlRepository()..saveGate = saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => ExpiryShelfControlPage(
                    repository: repository,
                    accessToken: 'token',
                    warehouseNo: '116',
                    canCreate: true,
                  ),
                ),
              ),
              child: const Text('Ac'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ac'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '8690000000012');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Miktar (AD)'), '2');
    FocusManager.instance.primaryFocus?.unfocus();
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Kaydet');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    await tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ExpiryShelfControlPage), findsOneWidget);
    expect(repository.savedIds, hasLength(1));
    saved.complete();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Ac'), findsOneWidget);
  });

  for (final invalid in ['NaN', 'Infinity', '0.0001']) {
    testWidgets('rejects invalid shelf quantity $invalid without a POST', (
      tester,
    ) async {
      final repository = _FakeExpiryShelfControlRepository()..unitName = 'KG';
      await tester.pumpWidget(_app(repository));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '8690000000012');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Miktar (KG)'),
        invalid,
      );
      final save = find.widgetWithText(FilledButton, 'Kaydet');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repository.savedIds, isEmpty);
      expect(find.textContaining('en az 0,001'), findsOneWidget);
      expect(find.text('Test Urun'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final unit in ['ADET', 'AD', 'TANE']) {
    testWidgets('piece unit $unit rejects fractional shelf quantities', (
      tester,
    ) async {
      final repository = _FakeExpiryShelfControlRepository()..unitName = unit;
      await tester.pumpWidget(_app(repository));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '8690000000012');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Miktar ($unit)'),
        '1,5',
      );
      final save = find.widgetWithText(FilledButton, 'Kaydet');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repository.savedIds, isEmpty);
      expect(find.textContaining('kusuratli miktar girilemez'), findsOneWidget);
    });
  }

  testWidgets('minimum KG save unlocks scanning before a slow list reload', (
    tester,
  ) async {
    final reload = Completer<List<ExpiryShelfListItem>>();
    addTearDown(() {
      if (!reload.isCompleted) reload.complete([]);
    });
    final repository = _FakeExpiryShelfControlRepository()
      ..unitName = 'KG'
      ..reloadGate = reload;
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '8690000000012');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Miktar (KG)'),
      '0,001',
    );
    final save = find.widgetWithText(FilledButton, 'Kaydet');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(repository.savedIds, hasLength(1));
    expect(repository.listCalls, 2);
    expect(find.text('SKT raf kontrolu kaydedildi.'), findsOneWidget);
    expect(
      tester
          .widget<ProductLookupField>(find.byType(ProductLookupField))
          .enabled,
      isTrue,
    );
    expect(find.text('Kaydediliyor...'), findsNothing);
    await tester.enterText(find.byType(TextFormField).first, '8690000000012');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(
      find.widgetWithText(TextField, 'Miktar (KG)'),
      '0,002',
    );
    final secondSave = find.widgetWithText(FilledButton, 'Kaydet');
    await tester.ensureVisible(secondSave);
    await tester.tap(secondSave);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(repository.savedIds, hasLength(2));
    reload.complete([]);
    await tester.pumpAndSettle();
    expect(repository.listCalls, 3);
  });

  testWidgets(
    'stale observation action refreshes the list without retrying POST',
    (tester) async {
      final repository = _FakeExpiryShelfControlRepository()
        ..items = [_item('batch-1', 1)]
        ..actionError = const ApiException(
          statusCode: 409,
          title: 'Kayit degisti',
          errorCode: 'EXPIRY_SHELF_BATCH_CHANGED',
        );
      await tester.pumpWidget(_app(repository, canUpdate: true));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('SKT islemleri'));
      await tester.tap(find.byTooltip('SKT islemleri'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Takibi kapat'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Kontrol edildi');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Onayla'));
      await tester.pumpAndSettle();
      expect(repository.actionCalls, 1);
      expect(repository.listCalls, 2);
      expect(find.byTooltip('SKT islemleri'), findsNothing);
      expect(find.text(repository.actionError!.message), findsOneWidget);
    },
  );

  testWidgets(
    'separate dates remain visible and cancelling one preserves the other',
    (tester) async {
      final repository = _FakeExpiryShelfControlRepository();
      repository.items = <ExpiryShelfListItem>[
        _item('batch-1', 1),
        _item('batch-2', 5),
      ];
      await tester.pumpWidget(_app(repository, canUpdate: true));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('SKT islemleri').first);
      await tester.tap(find.byTooltip('SKT islemleri').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydi sil (iptal)'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Onayla'))
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField).last, 'Hatali kayit');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Onayla'));
      await tester.pumpAndSettle();
      expect(repository.cancelledBatchId, 'batch-1');
      expect(repository.items.single.batchId, 'batch-2');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows product estimate separately from the SKT row quantity', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 533);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _FakeExpiryShelfControlRepository()
      ..items = <ExpiryShelfListItem>[
        ExpiryShelfListItem(
          checkId: 'check-1',
          batchId: 'batch-1',
          stockCode: '001',
          stockName: 'Yogurt',
          unitName: 'ADET',
          expiryDate: DateTime(2027, 1, 1),
          quantity: 10,
          daysRemaining: 1,
          status: 'Tracked',
          movementEstimate: const ExpiryShelfMovementEstimate(
            observedQuantity: 25,
            enteredQuantity: 4,
            exitedQuantity: 7,
            estimatedRemaining: 22,
            status: 'Ready',
          ),
        ),
        _item('batch-2', 5),
      ];
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tahmini kalan 22 ADET'), findsOneWidget);
    expect(find.text('10 ADET'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('list errors are visible instead of claiming no records', (
    tester,
  ) async {
    final repository = _FakeExpiryShelfControlRepository()..failList = true;
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    expect(find.text('Liste alinamadi'), findsOneWidget);
    expect(find.text('Henuz raf kontrolu yok.'), findsNothing);
  });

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

ExpiryShelfListItem _item(String id, int day) => ExpiryShelfListItem(
  checkId: 'check-$id',
  batchId: id,
  stockCode: '001',
  stockName: 'Yogurt',
  unitName: 'ADET',
  expiryDate: DateTime(2027, 1, day),
  quantity: 6,
  daysRemaining: day,
  status: 'Tracked',
  requiresIntegerQuantity: true,
);

Widget _app(
  ExpiryShelfControlRepository repository, {
  bool canUpdate = false,
  bool canCreate = true,
  double textScale = 1,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: ExpiryShelfControlPage(
    repository: repository,
    accessToken: 'token',
    warehouseNo: '116',
    canCreate: canCreate,
    canUpdate: canUpdate,
  ),
);

class _FakeExpiryShelfControlRepository
    implements ExpiryShelfControlRepository {
  final List<String> resolvedBarcodes = <String>[];
  List<ExpiryShelfListItem> items = <ExpiryShelfListItem>[];
  bool failList = false;
  String? cancelledBatchId;
  String unitName = 'AD';
  Completer<void>? saveGate;
  Completer<List<ExpiryShelfListItem>>? reloadGate;
  final List<String> savedIds = [];
  int listCalls = 0;
  int actionCalls = 0;
  ApiException? actionError;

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
    return buildBarcodeResolutionResult(barcode: barcode, unitName: unitName);
  }

  @override
  Future<List<ExpiryShelfListItem>> fetchLatest({
    required String accessToken,
    required String warehouseNo,
    String? search,
  }) async {
    listCalls += 1;
    if (failList) throw const FormatException('Liste alinamadi');
    if (listCalls > 1 && reloadGate != null) return reloadGate!.future;
    return items;
  }

  @override
  Future<void> addAction({
    required String accessToken,
    required String checkId,
    required String batchId,
    required String type,
    required String note,
  }) async {
    actionCalls += 1;
    cancelledBatchId = batchId;
    items = items.where((item) => item.batchId != batchId).toList();
    if (actionError case final error?) throw error;
  }

  @override
  Future<void> createCheck({
    required String accessToken,
    required String clientRequestId,
    required String warehouseNo,
    required String stockCode,
    required String barcode,
    required String note,
    required List<Map<String, dynamic>> batches,
  }) async {
    savedIds.add(clientRequestId);
    await saveGate?.future;
  }
}
