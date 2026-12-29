import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/models/warehouse_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/warehouse_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/presentation/views/warehouse_acceptances_page.dart';
import 'package:furpa_merkez_terminal/features/shipping_operations/outgoing_warehouse_shipments/data/models/outgoing_warehouse_shipment_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';

import '../../support/barcode_resolution_test_data.dart';
import '../../support/memory_local_database.dart';

void main() {
  Finder acceptButton() => find.widgetWithText(FilledButton, 'Kabul Et');

  testWidgets('draft reads current e-despatch and retains confirmed shortage', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository()
      ..hasEDespatch = false;
    await _open(tester, repository);
    await _scan(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Sayilan'), '1');
    await tester.pump();
    await tester.tap(find.text('1 Eksik'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(acceptButton()).onPressed, isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    repository.hasEDespatch = true;
    await tester.tap(find.text('Devam: F56.1'));
    await tester.pumpAndSettle();
    expect(repository.detailCalls, 2);
    expect(find.text('1/1 onayli'), findsOneWidget);
    expect(find.text('Iade: 1 KG'), findsOneWidget);
    await _send(tester);
    expect(repository.requests.single.lines.single.receivedQuantity, 1);
  });

  testWidgets(
    'manual refresh keeps live counts and blocks stale, offline or closed documents',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository()
        ..hasEDespatch = false;
      await _open(tester, repository);
      await _scan(tester);
      await tester.tap(find.text('Tam Kabul'));
      await tester.pumpAndSettle();
      Future<void> refresh() async {
        await tester.tap(find.byTooltip('Durumu Yenile'));
        await tester.pumpAndSettle();
        expect(find.text('1/1 onayli'), findsOneWidget);
      }

      repository.hasEDespatch = true;
      await refresh();
      expect(tester.widget<FilledButton>(acceptButton()).onPressed, isNotNull);
      repository.detailError = const ApiException(
        statusCode: 0,
        title: 'offline',
      );
      await refresh();
      expect(tester.widget<FilledButton>(acceptButton()).onPressed, isNull);
      repository.detailError = null;
      repository.detailQuantity = 3;
      await refresh();
      expect(find.textContaining('Sevk bilgileri değişti'), findsOneWidget);
      expect(tester.widget<FilledButton>(acceptButton()).onPressed, isNull);
      repository.detailQuantity = 2;
      repository.detailError = const ApiException(
        statusCode: 404,
        title: 'Not found',
      );
      await refresh();
      expect(find.textContaining('Kabul edilmiş olabilir'), findsOneWidget);
      expect(tester.widget<FilledButton>(acceptButton()).onPressed, isNull);
      expect(repository.requests, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'offline resume keeps local quantities until detail retry succeeds',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository();
      await _open(tester, repository);
      await _scan(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Sayilan'), '1,25');
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      repository.detailError = const ApiException(
        statusCode: 0,
        title: 'offline',
      );
      await tester.tap(find.text('Devam: F56.1'));
      await tester.pumpAndSettle();
      expect(acceptButton(), findsNothing);
      expect(find.textContaining('cihazda korunuyor'), findsOneWidget);
      repository.detailError = null;
      await tester.tap(find.text('Durumu Yenile'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Sayilan'))
            .controller!
            .text,
        '1,25',
      );
      expect(repository.requests, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  for (final found in [true, false]) {
    testWidgets(
      'exact document code requires confirmation on barcode mismatch (found=$found)',
      (tester) async {
        final repository = _FakeWarehouseAcceptancesRepository()
          ..barcodeResult = buildBarcodeResolutionResult(
            isFound: found,
            stockCode: '007056',
            unitName: 'KOLI',
          );
        await _open(tester, repository);
        final field = find.widgetWithText(TextField, 'Sayilan');
        await _scan(tester, code: '016129');
        expect(find.text('Stok kodu · 016129'), findsOneWidget);
        await tester.tap(find.text('Vazgeç'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).enabled, isFalse);
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        await _scan(tester, code: '016129');
        await tester.tap(find.text('Bu ürünü doğrula'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, '2');
        expect(find.textContaining('Barkod birimi:'), findsNothing);
        expect(find.text('0/1 onayli'), findsOneWidget);
        expect(repository.requests, isEmpty);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets(
    'collision lets user choose either shipment product, never guesses offline',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository()
        ..extraRows = 1
        ..barcodeStockCode = 'STOCK-0'
        ..scanError = const ApiException(statusCode: 0, title: 'timeout');
      await _open(tester, repository);
      await _scan(tester, code: '016129');
      expect(find.text('Ürünü kontrol edin'), findsNothing);
      expect(find.textContaining('Tekrar deneyin'), findsOneWidget);
      repository.scanError = null;
      await _scan(tester, code: '016129');
      expect(find.text('Stok kodu · 016129'), findsOneWidget);
      await tester.tap(find.text('Barkod · STOCK-0'));
      await tester.pumpAndSettle();
      final fields = tester.widgetList<TextField>(
        find.widgetWithText(TextField, 'Sayilan'),
      );
      expect(fields.where((f) => f.enabled == true), hasLength(1));
      expect(fields.first.controller!.text, '2');
      expect(repository.requests, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('uses a dedicated compact acceptance screen on small PDA', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WarehouseAcceptancesPage(
            repository: _FakeWarehouseAcceptancesRepository(),
            accessToken: 'token',
            barcodeRepository: _FakeWarehouseAcceptancesRepository(),
            defaultWarehouseNo: '56',
            userWarehouseName: 'MANAV DEPO',
            canSubmit: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final document = find.text('F56.1');
    await tester.ensureVisible(document);
    await tester.tap(document);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('warehouse-acceptance-lines')),
      findsOneWidget,
    );
    expect(find.text('MNV DOMATES SALKIM KG'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Kabul Et'), findsOneWidget);
    expect(find.textContaining('Her satirda varsayilan'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('treats an equal decimal KG quantity as complete', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WarehouseAcceptancesPage(
            repository: _FakeWarehouseAcceptancesRepository(
              detailQuantity: 0.31999999999999995,
            ),
            accessToken: 'token',
            barcodeRepository: _FakeWarehouseAcceptancesRepository(),
            defaultWarehouseNo: '56',
            userWarehouseName: 'MANAV DEPO',
            canSubmit: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final document = find.text('F56.1');
    await tester.ensureVisible(document);
    await tester.tap(document);
    await tester.pumpAndSettle();

    final quantityField = find.widgetWithText(TextField, 'Sayilan');
    expect(quantityField, findsOneWidget);
    await _scan(tester);
    expect(tester.widget<TextField>(quantityField).controller!.text, '0,32');
    await tester.pump();
    await tester.tap(find.text('Tam Kabul'));
    await tester.pump();

    expect(find.text('Tam'), findsOneWidget);
    expect(find.text('Fazla'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'autofocuses barcode scan input on open and renders stepper on 320x533 and 360x640',
    (tester) async {
      for (final size in <Size>[const Size(320, 533), const Size(360, 640)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WarehouseAcceptancesPage(
                repository: _FakeWarehouseAcceptancesRepository(),
                accessToken: 'token',
                defaultWarehouseNo: '56',
                userWarehouseName: 'MANAV DEPO',
                canSubmit: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('F56.1'));
        await tester.pumpAndSettle();

        final scanEditable = tester.widget<EditableText>(
          find.descendant(
            of: find.widgetWithText(TextFormField, 'Barkod okut'),
            matching: find.byType(EditableText),
          ),
        );
        expect(
          scanEditable.focusNode.hasFocus,
          isTrue,
          reason: 'Depo Mal Kabul scan input must autofocus on $size',
        );
        expect(find.byTooltip('Azalt'), findsOneWidget);
        expect(find.byTooltip('Artir'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  for (final (unit, pointer, quantity, expected) in [
    ('ADET', 1, 2500.0, '2500'),
    ('KG', 1, 0.32, '0,32'),
    ('KOLI', 2, 12.0, '12'),
  ]) {
    testWidgets('stock code suggests the shipment quantity in $unit', (
      tester,
    ) async {
      final repository =
          _FakeWarehouseAcceptancesRepository(detailQuantity: quantity)
            ..documentUnit = unit
            ..documentUnitPointer = pointer
            ..omitReturn = true
            ..barcodeResult = BarcodeResolutionResult.fromJson({
              'isFound': true,
              'stockCode': '016129',
              'resolutionSource': 'stock-code',
              if (pointer == 2) ...{
                'matchedUnitPointer': 1,
                'matchedUnitName': 'AD',
                'unitMultiplier': 10,
              },
            });
      await _open(tester, repository);
      final field = find.widgetWithText(TextField, 'Sayilan');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Barkod okut'),
        '016129',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Barkodu dogrula'));
      await tester.pumpAndSettle();
      expect(repository.barcodeRequest!.barcode, '016129');
      expect(tester.widget<TextField>(field).controller!.text, expected);
      expect(find.text('0/1 onayli'), findsOneWidget);
      expect(find.textContaining('Miktarı elle girin'), findsNothing);
      await tester.tap(find.text('Tam Kabul'));
      await tester.pumpAndSettle();
      await _send(tester);
      expect(
        repository.requests.single.lines.single.receivedQuantity,
        quantity,
      );
      expect(repository.requests.single.allowDiscrepancy, isFalse);
    });
  }

  testWidgets('exact stock code keeps manual edits and cleared quantities', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 8)
      ..barcodeResult = BarcodeResolutionResult.fromJson({
        'isFound': true,
        'stockCode': '016129',
      });
    await _open(tester, repository);
    final field = find.widgetWithText(TextField, 'Sayilan');
    await _scan(tester, code: '016129');
    expect(tester.widget<TextField>(field).controller!.text, '8');
    for (final input in ['6,5', '']) {
      await tester.enterText(field, input);
      await _scan(tester, code: '016129');
      expect(tester.widget<TextField>(field).controller!.text, input);
    }
  });

  testWidgets('grouped ADET never creates a fractional difference return', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 2500)
      ..documentUnit = 'ADET'
      ..barcodeUnit = 'ADET'
      ..omitReturn = true;
    await _open(tester, repository);
    await _scan(tester);
    final field = find.widgetWithText(TextField, 'Sayilan');
    expect(tester.widget<TextField>(field).controller!.text, '2500');
    await tester.enterText(field, '2.500');
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, '2500');
    await tester.tap(find.text('Tam Kabul'));
    await tester.pumpAndSettle();
    expect(find.text('Fark: 0 ADET'), findsOneWidget);
    await _send(tester);
    expect(repository.requests.single.lines.single.receivedQuantity, 2500);
    expect(repository.requests.single.allowDiscrepancy, isFalse);
  });

  testWidgets('invalid piece counts cannot be confirmed or posted', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 2500)
      ..documentUnit = 'AD'
      ..barcodeUnit = 'ADET';
    await _open(tester, repository);
    await _scan(tester);
    final field = find.widgetWithText(TextField, 'Sayilan');
    expect(tester.widget<TextField>(field).controller!.text, '2500');
    for (final input in ['2,5', '2.5', '0.320', '2..500', '2.500.000']) {
      await tester.enterText(field, input);
      await tester.pump();
      expect(find.textContaining(' Eksik'), findsNothing);
      expect(find.text('Tam Kabul'), findsNothing);
      await _send(tester);
      expect(repository.requests, isEmpty);
    }
  });

  for (final (barcode, unit, pointer, quantity, text) in [
    ('2700126001254', 'KG', 1, 2.5, '2,5'),
    ('2900126001258', 'Kilogram', 1, 0.32, '0,32'),
    ('2700126001254', '', 0, 3.974, '3,974'),
  ]) {
    testWidgets('KG autofill uses shipped weight not label ($unit/$pointer)', (
      tester,
    ) async {
      final repository =
          _FakeWarehouseAcceptancesRepository(detailQuantity: quantity)
            ..omitReturn = true
            ..barcodeResult = BarcodeResolutionResult.fromJson({
              'isFound': true,
              'barcode': barcode,
              'resolutionSource': 'variable-weight',
              'stockCode': '016129',
              'matchedUnitPointer': pointer,
              'matchedUnitName': unit,
              'primaryUnitName': 'KG',
              'isVariableWeightBarcode': true,
              'embeddedQuantity': 0.125,
              'embeddedQuantityUnit': 'KG',
            });
      await _open(tester, repository);
      await _scan(tester, code: barcode);
      expect(repository.barcodeRequest!.barcode, barcode);
      expect(repository.barcodeRequest!.screenCode, 'depo-mal-kabulleri');
      final field = find.widgetWithText(TextField, 'Sayilan');
      expect(tester.widget<TextField>(field).controller!.text, text);
      expect(find.text('0/1 onayli'), findsOneWidget);
      if (pointer == 1) {
        await tester.enterText(field, quantity.toStringAsFixed(3));
        await tester.pump();
      }
      await tester.tap(find.text('Tam Kabul'));
      await tester.pumpAndSettle();
      expect(find.text('Fark: 0 KG'), findsOneWidget);
      await _send(tester);
      expect(
        repository.requests.single.lines.single.receivedQuantity,
        quantity,
      );
      expect(repository.requests.single.allowDiscrepancy, isFalse);
    });
  }

  testWidgets(
    'case barcode uses document KG without multiplying or converting',
    (tester) async {
      final repository =
          _FakeWarehouseAcceptancesRepository(detailQuantity: 12.5)
            ..omitReturn = true
            ..barcodeResult = BarcodeResolutionResult.fromJson({
              'isFound': true,
              'stockCode': '016129',
              'matchedUnitName': 'KOLI',
              'matchedUnitPointer': 2,
              'isCaseBarcode': true,
              'matchedUnitsPerCase': 24,
              'primaryUnitName': 'ADET',
            });
      await _open(tester, repository);
      await _scan(tester);
      final field = find.widgetWithText(TextField, 'Sayilan');
      expect(tester.widget<TextField>(field).controller!.text, '12,5');
      expect(find.textContaining('Miktarı elle girin'), findsNothing);
      expect(find.text('0/1 onayli'), findsOneWidget);
      await tester.tap(find.text('Tam Kabul'));
      await tester.pumpAndSettle();
      await _send(tester);
      expect(repository.requests.single.lines.single.receivedQuantity, 12.5);
      expect(repository.requests.single.allowDiscrepancy, isFalse);
    },
  );

  testWidgets(
    'first matching scan suggests quantity but requires confirmation and preserves edits',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository(
        detailQuantity: 10,
      );
      await _open(tester, repository);
      final field = find.widgetWithText(TextField, 'Sayilan');
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(find.text('Bekliyor'), findsOneWidget);
      await tester.tap(find.text('Kabul Et'));
      await tester.pump();
      expect(repository.requests, isEmpty);
      await _scan(tester);
      expect(tester.widget<TextField>(field).controller!.text, '10');
      expect(find.text('0/1 onayli'), findsOneWidget);
      await tester.tap(find.text('Kabul Et'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Her satiri onaylayin'), findsOneWidget);
      expect(repository.requests, isEmpty);
      await tester.enterText(field, '8');
      await tester.pump();
      await tester.tap(find.text('2 Eksik'));
      await tester.pump();
      expect(find.text('1/1 onayli'), findsOneWidget);
      expect(find.text('Iade: 2 KG'), findsOneWidget);
      await _scan(tester);
      expect(tester.widget<TextField>(field).controller!.text, '8');
      await tester.enterText(field, '7');
      await tester.pump();
      expect(find.text('0/1 onayli'), findsOneWidget);
      expect(repository.barcodeRequest!.screenCode, 'depo-mal-kabulleri');
      expect(repository.barcodeRequest!.warehouseNo, '120');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'full receipt takes one tap, keeps scan focus and posts exactly once',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository(
        detailQuantity: 1234.567,
      )..omitReturn = true;
      await _open(tester, repository);
      final field = find.widgetWithText(TextField, 'Sayilan');
      await _scan(tester);
      await _scan(tester);
      expect(tester.widget<TextField>(field).controller!.text, '1234,567');
      await tester.tap(find.text('Tam Kabul'));
      await tester.pumpAndSettle();
      expect(find.text('1/1 onayli'), findsOneWidget);
      expect(repository.requests, isEmpty);
      final scan = find.widgetWithText(TextFormField, 'Barkod okut');
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: scan, matching: find.byType(EditableText)),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
      await _scan(tester);
      expect(find.text('1/1 onayli'), findsOneWidget);
      await _send(tester);
      expect(
        repository.requests.single.lines.single.receivedQuantity,
        1234.567,
      );
      expect(repository.requests.single.createDifferenceReturn, isTrue);
      expect(repository.requests.single.allowDiscrepancy, isFalse);
    },
  );

  testWidgets('legacy verified empty line gets the shipment amount on rescan', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 6.25)
      ..barcodeUnit = 'KOLI';
    final drafts = LocalWarehouseAcceptanceDraftRepository(
      database: MemoryLocalDatabase(),
    );
    final draft = CreateDraft.empty(
      moduleKey: 'warehouse-acceptances',
      userId: 'user-1',
      warehouseNo: '120',
      title: 'F56.1',
    );
    await drafts.saveDraft(
      draft.copyWith(
        payload: {
          'schemaVersion': 1,
          'detail': warehouseAcceptanceSnapshot(await repository._detail()),
          'rows': {
            '11111111-1111-1111-1111-111111111111': {
              'verified': true,
              'confirmed': false,
              'quantity': '',
            },
          },
        },
      ),
    );
    await _open(tester, repository, drafts: drafts, resume: true);
    final field = find.widgetWithText(TextField, 'Sayilan');
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    await _scan(tester);
    expect(tester.widget<TextField>(field).controller!.text, '6,25');
    expect(find.text('0/1 onayli'), findsOneWidget);
    expect(repository.requests, isEmpty);
  });

  testWidgets(
    'resuming a pending count and rescanning never overwrite manual edits',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository(
        detailQuantity: 24,
      );
      final drafts = LocalWarehouseAcceptanceDraftRepository(
        database: MemoryLocalDatabase(),
      );
      await _open(tester, repository, drafts: drafts);
      final field = find.widgetWithText(TextField, 'Sayilan');
      await _scan(tester);
      expect(tester.widget<TextField>(field).controller!.text, '24');
      await tester.enterText(field, '20');
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Devam: F56.1'));
      await tester.pumpAndSettle();
      await _scan(tester);
      expect(tester.widget<TextField>(field).controller!.text, '20');
      expect(find.text('4 Eksik'), findsOneWidget);
      expect(find.text('0/1 onayli'), findsOneWidget);
      await tester.enterText(field, '');
      await _scan(tester);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      await tester.tap(find.text('Gelmedi (0)'));
      await tester.pumpAndSettle();
      await _scan(tester);
      expect(tester.widget<TextField>(field).controller!.text, '0');
      expect(find.text('1/1 onayli'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'different barcode unit suggests shipped count; unknown product cannot add rows',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository()
        ..barcodeUnit = 'KOLI';
      await _open(tester, repository);
      await _scan(tester);
      expect(find.textContaining('Barkod birimi: KOLI'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Sayilan'))
            .controller!
            .text,
        '2',
      );
      repository.barcodeStockCode = 'FOREIGN';
      await _scan(tester);
      expect(
        find.text('Barkod bu evrakin satirlarinda bulunamadi.'),
        findsOneWidget,
      );
      expect(find.text('MNV DOMATES SALKIM KG'), findsOneWidget);
      expect(find.text('0/1 onayli'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'case and KG scans share one suggestion and respect manual clearing',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository(
        detailQuantity: 0.32,
      )..barcodeUnit = 'KOLI';
      await _open(tester, repository);
      final field = find.widgetWithText(TextField, 'Sayilan');
      await _scan(tester);
      expect(tester.widget<TextField>(field).controller!.text, '0,32');
      await tester.enterText(field, '0,25');
      repository.barcodeUnit = 'KG';
      await _scan(tester);
      expect(tester.widget<TextField>(field).controller!.text, '0,25');
      await tester.enterText(field, '');
      await _scan(tester);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    },
  );

  testWidgets(
    'different unit pointer still suggests the selected document quantity',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository()
        ..documentUnitPointer = 2;
      await _open(tester, repository);
      await _scan(tester);
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Sayilan'),
      );
      expect(field.controller!.text, '2');
      expect(field.enabled, isTrue);
      expect(find.text('Tam Kabul'), findsOneWidget);
    },
  );

  testWidgets('multiple stock rows require party and lot selection', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository()
      ..duplicateRows = true;
    await _open(tester, repository);
    await _scan(tester);
    expect(find.text('Evrak satiri'), findsOneWidget);
    expect(find.textContaining('Parti B'), findsWidgets);
    await tester.tap(find.textContaining('Parti B').last);
    await tester.pumpAndSettle();
    final fields = tester
        .widgetList<TextField>(find.widgetWithText(TextField, 'Sayilan'))
        .toList();
    expect(fields.where((f) => f.enabled == true), hasLength(1));
    expect(fields.singleWhere((f) => f.enabled == true).controller!.text, '2');
    expect(
      fields.singleWhere((f) => f.enabled == false).controller!.text,
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'legacy difference 409 retains read-only evidence across reopening',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository()
        ..acceptanceError = const ApiException(
          statusCode: 409,
          title: 'Conflict',
          errorCode: 'WAREHOUSE_RECEIVING_LEGACY_DIFFERENCE',
          retryable: false,
        );
      final drafts = LocalWarehouseAcceptanceDraftRepository(
        database: MemoryLocalDatabase(),
      );
      await _open(tester, repository, drafts: drafts);
      await tester.tap(find.text('Gelmedi (0)'));
      await tester.pump();
      await _send(tester);

      void checkReview() {
        expect(find.textContaining('Mal Kabul Farklari'), findsOneWidget);
        expect(find.text('Kabul Et'), findsNothing);
        expect(find.text('Ayni Istegi Tekrar Dene'), findsNothing);
        final field = tester.widget<TextField>(
          find.widgetWithText(TextField, 'Sayilan'),
        );
        expect(field.enabled, isFalse);
        expect(field.controller!.text, '0');
        expect(repository.requests, hasLength(1));
        expect(repository.detailCalls, 1);
      }

      checkReview();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('F56.1'), findsNothing);
      expect(find.byTooltip('Taslagi sil'), findsNothing);
      expect(find.text('Incele: F56.1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      repository.accepted = true;
      await _open(tester, repository, drafts: drafts, review: true);
      checkReview();
      await tester.pageBack();
      await tester.pumpAndSettle();
      final stored = await drafts.fetchDrafts(
        moduleKey: 'warehouse-acceptances',
        userId: 'user-1',
        warehouseNo: '120',
      );
      expect(
        stored.single.payload['request'],
        repository.requests.single.toJson(),
      );
      expect(stored.single.payload['mayHaveBeenAccepted'], isTrue);
      expect(
        stored.single.payload['submitErrorCode'],
        warehouseLegacyDifferenceCode,
      );
    },
  );

  testWidgets(
    'pending return survives page close and retry without pending-detail reload',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 10)
        ..pendingReturn = true;
      final drafts = LocalWarehouseAcceptanceDraftRepository(
        database: MemoryLocalDatabase(),
      );
      await _open(tester, repository, drafts: drafts);
      await _scan(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Sayilan'), '8');
      await tester.pump();
      await tester.tap(find.text('2 Eksik'));
      await tester.pump();
      await _send(tester);
      expect(repository.requests.single.createDifferenceReturn, isTrue);
      expect(repository.requests.single.lines.single.receivedQuantity, 8);
      expect(find.text('Ayni Istegi Tekrar Dene'), findsOneWidget);
      expect(find.text('F56.1 kabul edildi'), findsNothing);
      final stored = await drafts.fetchDrafts(
        moduleKey: 'warehouse-acceptances',
        userId: 'user-1',
        warehouseNo: '120',
      );
      expect(stored, hasLength(1));
      expect(
        stored.single.payload['request'],
        repository.requests.single.toJson(),
      );
      expect(repository.detailCalls, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await _open(tester, repository, drafts: drafts, resume: true);
      expect(repository.detailCalls, 1);
      expect(find.text('Ayni Istegi Tekrar Dene'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Sayilan'))
            .controller!
            .text,
        '8',
      );
      repository.pendingReturn = false;
      await tester.tap(find.text('Ayni Istegi Tekrar Dene'));
      await tester.pumpAndSettle();
      expect(repository.requests, hasLength(2));
      expect(repository.requests[1].toJson(), repository.requests[0].toJson());
      expect(
        await drafts.fetchDrafts(
          moduleKey: 'warehouse-acceptances',
          userId: 'user-1',
          warehouseNo: '120',
        ),
        isEmpty,
      );
      expect(
        find.byKey(const ValueKey<String>('warehouse-acceptance-lines')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'uncertain acceptance keeps exact retry evidence across reopening',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository()
        ..throwAfterPersist = true;
      final drafts = LocalWarehouseAcceptanceDraftRepository(
        database: MemoryLocalDatabase(),
      );
      await _open(tester, repository, drafts: drafts);
      await tester.tap(find.text('Gelmedi (0)'));
      await tester.pump();
      await _send(tester);
      expect(find.text('Ayni Istegi Tekrar Dene'), findsOneWidget);
      expect(repository.requests, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await _open(tester, repository, drafts: drafts, resume: true);
      expect(repository.detailCalls, 1);
      repository.throwAfterPersist = false;
      await tester.tap(find.text('Ayni Istegi Tekrar Dene'));
      await tester.pumpAndSettle();
      expect(repository.requests[0].toJson(), repository.requests[1].toJson());
      expect(
        await drafts.fetchDrafts(
          moduleKey: 'warehouse-acceptances',
          userId: 'user-1',
          warehouseNo: '120',
        ),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed local save prevents POST and can retry once storage recovers',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository();
      final database = _FailingDatabase();
      await _open(
        tester,
        repository,
        drafts: LocalWarehouseAcceptanceDraftRepository(database: database),
      );
      await tester.tap(find.text('Gelmedi (0)'));
      await tester.pump();
      await _send(tester);
      expect(repository.requests, isEmpty);
      expect(find.text('Ayni Istegi Tekrar Dene'), findsOneWidget);
      database.fail = false;
      await tester.tap(find.text('Ayni Istegi Tekrar Dene'));
      await tester.pumpAndSettle();
      expect(repository.requests.single.lines.single.receivedQuantity, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'old API without auto-return confirmation does not complete a shortage',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 10)
        ..omitReturn = true;
      final drafts = LocalWarehouseAcceptanceDraftRepository(
        database: MemoryLocalDatabase(),
      );
      await _open(tester, repository, drafts: drafts);
      await tester.tap(find.text('Gelmedi (0)'));
      await tester.pump();
      await _send(tester);
      expect(find.text('Ayni Istegi Tekrar Dene'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('warehouse-acceptance-lines')),
        findsOneWidget,
      );
      expect(
        await drafts.fetchDrafts(
          moduleKey: 'warehouse-acceptances',
          userId: 'user-1',
          warehouseNo: '120',
        ),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  for (final frozen in [false, true]) {
    testWidgets('legacy grouped pieces require review, frozen: $frozen', (
      tester,
    ) async {
      const guid = '11111111-1111-1111-1111-111111111111';
      final repository =
          _FakeWarehouseAcceptancesRepository(detailQuantity: 2500)
            ..documentUnit = 'ADET'
            ..omitReturn = true;
      final drafts = LocalWarehouseAcceptanceDraftRepository(
        database: MemoryLocalDatabase(),
      );
      final draft = CreateDraft.empty(
        moduleKey: 'warehouse-acceptances',
        userId: 'user-1',
        warehouseNo: '120',
        title: 'F56.1',
      );
      await drafts.saveDraft(
        draft.copyWith(
          payload: {
            'schemaVersion': 1,
            'detail': warehouseAcceptanceSnapshot(await repository._detail()),
            'rows': {
              guid: {'quantity': '2.500', 'verified': true, 'confirmed': true},
            },
            if (frozen)
              'request': {
                'allowDiscrepancy': true,
                'createDifferenceReturn': true,
                'lines': [
                  {'movementGuid': guid, 'receivedQuantity': 2.5},
                ],
              },
          },
        ),
      );
      await _open(tester, repository, drafts: drafts, resume: true);
      expect(find.text('0/1 onayli'), findsOneWidget);
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Sayilan'),
      );
      if (frozen) {
        expect(field.controller!.text, '2.500');
        expect(field.enabled, isFalse);
        expect(find.text('Destek gerekli'), findsOneWidget);
        expect(find.text('Ayni Istegi Tekrar Dene'), findsNothing);
        await tester.tap(find.text('Destek gerekli'));
        await tester.pumpAndSettle();
        expect(repository.requests, isEmpty);
      } else {
        expect(field.controller!.text, '2500');
        await _send(tester);
        expect(repository.requests, isEmpty);
        await tester.tap(find.text('Tam Kabul'));
        await tester.pumpAndSettle();
        await _send(tester);
        expect(repository.requests.single.lines.single.receivedQuantity, 2500);
      }
    });
  }

  testWidgets(
    'unversioned positive and zero counts require fresh explicit confirmation',
    (tester) async {
      for (final quantity in ['8', '0']) {
        final repository = _FakeWarehouseAcceptancesRepository(
          detailQuantity: 10,
        );
        final drafts = LocalWarehouseAcceptanceDraftRepository(
          database: MemoryLocalDatabase(),
        );
        final draft = CreateDraft.empty(
          moduleKey: 'warehouse-acceptances',
          userId: 'user-1',
          warehouseNo: '120',
          title: 'F56.1',
        );
        await drafts.saveDraft(
          draft.copyWith(
            payload: {
              'detail': warehouseAcceptanceSnapshot(await repository._detail()),
              'rows': {
                '11111111-1111-1111-1111-111111111111': {
                  'quantity': quantity,
                  'verified': true,
                  'confirmed': true,
                },
              },
            },
          ),
        );
        await _open(tester, repository, drafts: drafts, resume: true);
        expect(find.text('0/1 onayli'), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, 'Sayilan'))
              .enabled,
          isFalse,
        );
        if (quantity == '0') {
          await tester.tap(find.text('Gelmedi (0)'));
        } else {
          await _scan(tester);
          await tester.tap(find.text('2 Eksik'));
        }
        await tester.pump();
        expect(find.text('1/1 onayli'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    },
  );

  for (final isReturn in [false, true]) {
    testWidgets(
      'explicit zero accepts none; auto return only for normal shipment $isReturn',
      (tester) async {
        final repository = _FakeWarehouseAcceptancesRepository(
          detailQuantity: 10,
        )..incomingReturn = isReturn;
        await _open(tester, repository);
        await tester.tap(find.text('Gelmedi (0)'));
        await tester.pump();
        expect(find.text('1/1 onayli'), findsOneWidget);
        await _send(tester);
        expect(repository.requests.single.lines.single.receivedQuantity, 0);
        expect(repository.requests.single.createDifferenceReturn, !isReturn);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('normal shipment excess stays editable and never posts', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 10);
    await _open(tester, repository);
    await _scan(tester);
    final field = find.widgetWithText(TextField, 'Sayilan');
    await tester.enterText(field, '11');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Fazla Miktar'),
          )
          .onPressed,
      isNull,
    );
    expect(find.text('0/1 onayli'), findsOneWidget);
    await tester.pump();
    await _send(tester);
    expect(repository.requests, isEmpty);
    expect(
      find.textContaining('Kabul miktari sevk miktarini asamaz'),
      findsOneWidget,
    );
    expect(find.text('Mal Kabul Onayi'), findsNothing);
    expect(tester.widget<TextField>(field).enabled, isTrue);
    await tester.enterText(field, '10');
    await tester.pump();
    await tester.tap(find.text('Tam Kabul'));
    await tester.pump();
    await _send(tester);
    expect(repository.requests.single.lines.single.receivedQuantity, 10);
    expect(tester.takeException(), isNull);
  });

  testWidgets('incoming return suggests the document count on stock lookup', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 2500)
      ..incomingReturn = true
      ..documentUnit = 'ADET'
      ..barcodeResult = BarcodeResolutionResult.fromJson({
        'isFound': true,
        'stockCode': '016129',
        'resolutionSource': 'stock-code',
      });
    await _open(tester, repository);
    await _scan(tester, code: '016129');
    final field = find.widgetWithText(TextField, 'Sayilan');
    expect(tester.widget<TextField>(field).controller!.text, '2500');
    expect(find.text('0/1 onayli'), findsOneWidget);
    await tester.tap(find.text('Tam Kabul'));
    await tester.pumpAndSettle();
    await _send(tester);
    final request = repository.requests.single;
    expect(request.lines.single.receivedQuantity, 2500);
    expect(request.createDifferenceReturn, isFalse);
    expect(request.allowDiscrepancy, isFalse);
  });

  testWidgets('incoming return preserves its existing excess acceptance rule', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 0.32)
      ..incomingReturn = true;
    await _open(tester, repository);
    await _scan(tester);
    final field = find.widgetWithText(TextField, 'Sayilan');
    expect(tester.widget<TextField>(field).controller!.text, '0,32');
    expect(find.text('0/1 onayli'), findsOneWidget);
    await tester.enterText(field, '11');
    await _scan(tester);
    expect(tester.widget<TextField>(field).controller!.text, '11');
    await tester.tap(find.text('Onayla'));
    await tester.pump();
    await _send(tester);
    expect(repository.requests.single.lines.single.receivedQuantity, 11);
    expect(repository.requests.single.createDifferenceReturn, isFalse);
    expect(repository.requests.single.allowDiscrepancy, isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale, inset) in const [
    (Size(240, 400), 1.0, 160.0),
    (Size(240, 400), 1.3, 160.0),
    (Size(320, 480), 1.0, 200.0),
    (Size(320, 480), 1.3, 200.0),
  ]) {
    testWidgets(
      'small PDA keeps quantity editing visible above keyboard $size x$scale',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        final repository = _FakeWarehouseAcceptancesRepository(
          detailQuantity: 10,
        );
        await _open(tester, repository);
        await _scan(tester);
        final field = find.widgetWithText(TextField, 'Sayilan');
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        await tester.tap(field);
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        final list = find.byKey(
          const ValueKey<String>('warehouse-acceptance-lines'),
        );
        expect(
          tester.getRect(field).intersect(tester.getRect(list)).height,
          greaterThanOrEqualTo(44),
        );
        expect(find.text('Kabul Et').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        tester.view.resetViewInsets();
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets(
    '500 rows: filters never restrict scan matches or submit validation',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository()..extraRows = 499;
      await _open(tester, repository);
      await tester.tap(find.text('Kalan 500'));
      await tester.pumpAndSettle();
      await _scan(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Sayilan').first,
        '1',
      );
      await tester.pump();
      await tester.tap(find.text('1 Eksik').first);
      await tester.pumpAndSettle();
      expect(find.text('Kalan 499'), findsOneWidget);
      await tester.tap(find.text('Fark 1'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Sayilan'), findsOneWidget);
      repository.barcodeStockCode = 'STOCK-498';
      await _scan(tester);
      expect(find.text('Product 498').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Onaylı 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kabul Et'));
      await tester.pumpAndSettle();
      expect(repository.requests, isEmpty);
      expect(find.textContaining('Her satiri onaylayin'), findsOneWidget);
    },
  );

  testWidgets(
    'shortage approval remains usable on a small PDA with larger text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final repository = _FakeWarehouseAcceptancesRepository(
        detailQuantity: 10,
      );
      await _open(tester, repository);
      final zero = find.text('Gelmedi (0)');
      await tester.ensureVisible(zero);
      await tester.tap(zero);
      await tester.pump();
      await tester.tap(find.text('Kabul Et'));
      await tester.pumpAndSettle();
      expect(find.text('Mal Kabul Onayi'), findsOneWidget);
      expect(find.text('Onayla ve Gonder').hitTestable(), findsOneWidget);
      expect(repository.requests, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Vazgec'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'first normal submit requires shortage summary approval and cancel sends nothing',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository(
        detailQuantity: 10,
      );
      await _open(tester, repository);
      await _scan(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Sayilan'), '8');
      await tester.pump();
      await tester.tap(find.text('2 Eksik'));
      await tester.pump();
      await tester.tap(find.text('Kabul Et'));
      await tester.pumpAndSettle();
      expect(find.text('Mal Kabul Onayi'), findsOneWidget);
      expect(find.text('1 eksik satir'), findsOneWidget);
      expect(find.text('Iade toplami: 2 KG'), findsOneWidget);
      expect(
        find.textContaining('Sevk 10, kabul 8, iade 2 KG'),
        findsOneWidget,
      );
      expect(repository.requests, isEmpty);
      await tester.tap(find.text('Vazgec'));
      await tester.pumpAndSettle();
      expect(repository.requests, isEmpty);
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Sayilan'))
            .enabled,
        isTrue,
      );
      await _send(tester);
      expect(repository.requests.single.lines.single.receivedQuantity, 8);
      expect(tester.takeException(), isNull);
    },
  );

  for (final statusCode in [400, 422]) {
    testWidgets(
      'definite validation $statusCode unlocks editable quantity and stored exact request',
      (tester) async {
        final repository =
            _FakeWarehouseAcceptancesRepository(detailQuantity: 10)
              ..acceptanceError = ApiException(
                statusCode: statusCode,
                title: 'Miktari kontrol edin',
              );
        final drafts = LocalWarehouseAcceptanceDraftRepository(
          database: MemoryLocalDatabase(),
        );
        await _open(tester, repository, drafts: drafts);
        await _scan(tester);
        final field = find.widgetWithText(TextField, 'Sayilan');
        await tester.enterText(field, '8');
        await tester.pump();
        await tester.tap(find.text('2 Eksik'));
        await tester.pump();
        await _send(tester);
        expect(find.text('Ayni Istegi Tekrar Dene'), findsNothing);
        expect(tester.widget<TextField>(field).enabled, isTrue);
        final stored = await drafts.fetchDrafts(
          moduleKey: 'warehouse-acceptances',
          userId: 'user-1',
          warehouseNo: '120',
        );
        expect(stored.single.payload['request'], isNull);
        expect(stored.single.payload['mayHaveBeenAccepted'], isFalse);
        await tester.enterText(field, '7');
        await tester.pump();
        expect(find.text('0/1 onayli'), findsOneWidget);
        await tester.tap(find.text('3 Eksik'));
        await tester.pump();
        repository.acceptanceError = null;
        await _send(tester);
        expect(
          repository.requests.map((r) => r.lines.single.receivedQuantity),
          [8, 7],
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final uncertain in [
    'timeout',
    'pending',
    '500',
    '409',
    'payload-mismatch',
    'return-pending',
    'already-accepted',
    'edesp-required',
    'safe-validation-rejected',
  ]) {
    testWidgets(
      '$uncertain preserves exact lock after reopening and later validation',
      (tester) async {
        final repository = _FakeWarehouseAcceptancesRepository(
          detailQuantity: 10,
        );
        if (uncertain == 'timeout') repository.throwAfterPersist = true;
        if (uncertain == 'pending') repository.pendingReturn = true;
        if (uncertain == '500') {
          repository.acceptanceError = const ApiException(
            statusCode: 500,
            title: 'Server error',
          );
        }
        if ([
          '409',
          'payload-mismatch',
          'return-pending',
          'already-accepted',
          'edesp-required',
          'safe-validation-rejected',
        ].contains(uncertain)) {
          repository.acceptanceError = ApiException(
            statusCode: 409,
            title: 'Conflict',
            errorCode: switch (uncertain) {
              'payload-mismatch' => 'CLIENT_REQUEST_PAYLOAD_MISMATCH',
              'return-pending' => 'WAREHOUSE_RECEIVING_RETURN_PENDING',
              'already-accepted' => 'MIKRO_OFFICIAL_DOCUMENT_ALREADY_RECEIVED',
              'edesp-required' => 'WAREHOUSE_RECEIVING_EDESPATCH_REQUIRED',
              'safe-validation-rejected' => 'SAFE_WRITE_VALIDATION_REJECTED',
              _ => null,
            },
          );
        }
        final drafts = LocalWarehouseAcceptanceDraftRepository(
          database: MemoryLocalDatabase(),
        );
        await _open(tester, repository, drafts: drafts);
        await tester.tap(find.text('Gelmedi (0)'));
        await tester.pump();
        await _send(tester);
        expect(find.text('Ayni Istegi Tekrar Dene'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await _open(tester, repository, drafts: drafts, resume: true);
        repository.acceptanceError = const ApiException(
          statusCode: 400,
          title: 'Miktari kontrol edin',
        );
        await tester.tap(find.text('Ayni Istegi Tekrar Dene'));
        await tester.pumpAndSettle();
        expect(find.text('Mal Kabul Onayi'), findsNothing);
        expect(find.text('Ayni Istegi Tekrar Dene'), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, 'Sayilan'))
              .enabled,
          isFalse,
        );
        expect(
          repository.requests[1].toJson(),
          repository.requests[0].toJson(),
        );
        final stored = await drafts.fetchDrafts(
          moduleKey: 'warehouse-acceptances',
          userId: 'user-1',
          warehouseNo: '120',
        );
        expect(stored.single.payload['mayHaveBeenAccepted'], isTrue);
        expect(
          stored.single.payload['request'],
          repository.requests.first.toJson(),
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'barcode match moves original row to top and scrolls scrolled list to start',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _FakeWarehouseAcceptancesRepository()
        ..extraRows = 12
        ..barcodeStockCode = 'STOCK-11';
      await _open(tester, repository);
      final listFinder = find.byKey(
        const ValueKey<String>('warehouse-acceptance-lines'),
      );
      await tester.drag(listFinder, const Offset(0, -700));
      await tester.pumpAndSettle();
      final controller = tester.widget<ListView>(listFinder).controller!;
      expect(controller.offset, greaterThan(0));
      await _scan(tester);
      expect(controller.offset, 0);
      expect(find.text('Product 11').hitTestable(), findsOneWidget);
      final matched = find.byKey(const ValueKey<String>('extra-11'));
      expect(
        find.descendant(of: matched, matching: find.text('13')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextField>(
              find.descendant(of: matched, matching: find.byType(TextField)),
            )
            .controller!
            .text,
        '2',
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'full secondary-unit acceptance with matching barcode remains supported',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 10)
        ..documentUnitPointer = 2
        ..omitReturn = true
        ..barcodeResult = BarcodeResolutionResult.fromJson({
          'isFound': true,
          'stockCode': '016129',
          'matchedUnitPointer': 2,
          'matchedUnitName': 'KG',
          'matchedUnitMultiplier': 12,
          'isUsableInScreen': true,
          'isUsableInOperation': true,
        });
      await _open(tester, repository);
      await _scan(tester);
      expect(find.textContaining('Barkod birimi:'), findsNothing);
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Sayilan'))
            .controller!
            .text,
        '10',
      );
      await tester.pump();
      await tester.tap(find.text('Tam Kabul'));
      await tester.pump();
      expect(find.text('Tam'), findsOneWidget);
      await _send(tester);
      expect(repository.requests.single.lines.single.receivedQuantity, 10);
      expect(repository.requests.single.allowDiscrepancy, isFalse);
      expect(
        find.byKey(const ValueKey<String>('warehouse-acceptance-lines')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('non-primary shortage is rejected before posting', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository()
      ..documentUnitPointer = 2;
    await _open(tester, repository);
    await tester.tap(find.text('Gelmedi (0)'));
    await tester.pump();
    await tester.tap(find.text('Kabul Et'));
    await tester.pumpAndSettle();
    expect(repository.requests, isEmpty);
    expect(find.textContaining('Ana birim disindaki'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('opening a shipment without interaction does not save a draft', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository();
    final drafts = LocalWarehouseAcceptanceDraftRepository(
      database: MemoryLocalDatabase(),
    );

    await _open(tester, repository, drafts: drafts);
    await tester.pageBack();
    await tester.pumpAndSettle();

    final stored = await drafts.fetchDrafts(
      moduleKey: 'warehouse-acceptances',
      userId: 'user-1',
      warehouseNo: '120',
    );
    expect(stored, isEmpty);
    expect(find.text('Yarim Kalan Kabuller'), findsNothing);
    expect(find.text('Devam: F56.1'), findsNothing);
  });

  testWidgets(
    'unsubmitted counting draft shows progress badge and can be deleted, while locked draft cannot be deleted',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository();
      final drafts = LocalWarehouseAcceptanceDraftRepository(
        database: MemoryLocalDatabase(),
      );

      await _open(tester, repository, drafts: drafts);
      await _scan(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Sayilan'), '2');
      await tester.pump();
      await tester.tap(find.text('Tam Kabul'));
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.text('Yarim Kalan Kabuller'), findsOneWidget);
      expect(find.text('Devam: F56.1'), findsOneWidget);
      expect(find.textContaining('Sayim taslagi · 1/1 onayli'), findsOneWidget);
      expect(find.byTooltip('Taslagi sil'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Taslak 1/1'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Taslak 1/1'), findsOneWidget);

      await tester.drag(find.byType(ListView).first, const Offset(0, 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Taslagi sil'));
      await tester.pumpAndSettle();
      expect(find.text('Taslak Silinsin mi?'), findsOneWidget);
      await tester.tap(find.text('Sil'));
      await tester.pumpAndSettle();

      expect(find.text('Yarim Kalan Kabuller'), findsNothing);
      expect(
        await drafts.fetchDrafts(
          moduleKey: 'warehouse-acceptances',
          userId: 'user-1',
          warehouseNo: '120',
        ),
        isEmpty,
      );

      // Now create a locked pending-return draft and verify delete button is hidden.
      repository.pendingReturn = true;
      await tester.scrollUntilVisible(
        find.text('F56.1'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('F56.1'));
      await tester.pumpAndSettle();
      await _scan(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Sayilan'), '1');
      await tester.pump();
      await tester.tap(find.text('1 Eksik'));
      await tester.pump();
      await _send(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.text('Yarim Kalan Kabuller'), findsOneWidget);
      expect(find.text('Devam: F56.1'), findsOneWidget);
      expect(find.byTooltip('Taslagi sil'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Sonuc bekliyor'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Sonuc bekliyor'), findsOneWidget);
    },
  );

  testWidgets(
    'scan row exposes verify and camera buttons, emerald Onayla button, and ignores unit casing differences',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository()
        ..barcodeUnit = ' kg ';

      await _open(tester, repository);
      expect(find.byTooltip('Barkodu dogrula'), findsOneWidget);
      expect(find.byTooltip('Kamera ile oku'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Barkod okut'),
        '8690000000012',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Barkodu dogrula'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Barkod birimi:'), findsNothing);

      final confirmButtonFinder = find.ancestor(
        of: find.text('Tam Kabul'),
        matching: find.byType(FilledButton),
      );
      expect(confirmButtonFinder, findsOneWidget);
      final confirmButton = tester.widget<FilledButton>(confirmButtonFinder);
      expect(
        confirmButton.style?.backgroundColor?.resolve(<WidgetState>{}),
        const Color(0xFF186A3B),
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'displays full 3-decimal KG shipped and return quantities without 2-decimal truncation',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository(
        detailQuantity: 3.974,
      );

      await _open(tester, repository);
      expect(find.text('Evrak 3,974 KG'), findsOneWidget);

      await _scan(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Sayilan'), '3,97');
      await tester.pump();
      await tester.tap(find.text('0,004 Eksik'));
      await tester.pump();
      expect(find.text('Eksik'), findsOneWidget);
      expect(find.text('Iade: 0,004 KG'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Sayilan'),
        '3,974',
      );
      await tester.pump();
      await tester.tap(find.text('Tam Kabul'));
      await tester.pump();
      expect(find.text('Tam'), findsOneWidget);
      expect(find.text('Fark: 0 KG'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Gelmedi (0) visibly marks the line as handled and allows undoing back to pending',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 2);

      await _open(tester, repository);
      expect(find.text('Bekliyor'), findsOneWidget);
      expect(find.text('Gelmedi (0)'), findsOneWidget);

      await tester.tap(find.text('Gelmedi (0)'));
      await tester.pump();
      expect(find.text('1/1 onayli'), findsOneWidget);
      expect(find.text('Gelmedi (0) islendi · Iade: 2 KG'), findsOneWidget);
      expect(find.text('Geri Al'), findsOneWidget);
      expect(find.text('Gelmedi (0)'), findsNothing);

      await tester.tap(find.text('Geri Al'));
      await tester.pump();
      expect(find.text('0/1 onayli'), findsOneWidget);
      expect(find.text('Bekliyor'), findsOneWidget);
      expect(find.text('Gelmedi (0)'), findsOneWidget);

      await _scan(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Sayilan'), '2');
      await tester.pump();
      await tester.tap(find.text('Tam Kabul'));
      await tester.pump();
      expect(find.text('Onaylandi'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'scan input defaults to numeric keyboard and toggles between ABC and 123 cleanly on 320px PDA',
    (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final repository = _FakeWarehouseAcceptancesRepository();
      await _open(tester, repository);

      EditableText scanEditable() => tester.widget<EditableText>(
        find.descendant(
          of: find.widgetWithText(TextFormField, 'Barkod okut'),
          matching: find.byType(EditableText),
        ),
      );

      expect(scanEditable().keyboardType, TextInputType.number);
      expect(find.text('ABC'), findsOneWidget);

      await tester.tap(
        find.byKey(
          const ValueKey<String>('warehouse-acceptance-keyboard-toggle'),
        ),
      );
      await tester.pumpAndSettle();
      expect(scanEditable().keyboardType, TextInputType.text);
      expect(scanEditable().focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.text('123'), findsOneWidget);

      await tester.tap(
        find.byKey(
          const ValueKey<String>('warehouse-acceptance-keyboard-toggle'),
        ),
      );
      await tester.pumpAndSettle();
      expect(scanEditable().keyboardType, TextInputType.number);
      expect(scanEditable().focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.text('ABC'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'closing detail after acceptance does not flash missing detail message during pop animation',
    (tester) async {
      final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 2);
      await _open(tester, repository);
      await _scan(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Sayilan'), '2');
      await tester.pump();
      await tester.tap(find.text('Tam Kabul'));
      await tester.pump();

      await tester.tap(find.text('Kabul Et'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Onayla ve Gonder'));
      // Pump mid-transition frames of the pop animation where clearSelection runs.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Detay bilgisi yuklenemedi.'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Detay bilgisi yuklenemedi.'), findsNothing);
    },
  );

  testWidgets(
    'list drafts panel, draft badges, scan bar, and confirmed cards render without overflow across 240-360dp PDA widths at 1.3x text scale',
    (tester) async {
      for (final size in const <Size>[
        Size(240, 400),
        Size(320, 480),
        Size(320, 533),
        Size(360, 640),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final repository = _FakeWarehouseAcceptancesRepository(
          detailQuantity: 3.974,
        );
        final drafts = LocalWarehouseAcceptanceDraftRepository(
          database: MemoryLocalDatabase(),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WarehouseAcceptancesPage(
                repository: repository,
                accessToken: 'token',
                defaultWarehouseNo: '120',
                userWarehouseName: 'SUBE',
                canSubmit: true,
                currentUserId: 'user-1',
                draftRepository: drafts,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('F56.1'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('F56.1'));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Initial detail screen overflowed on $size',
        );

        await tester.ensureVisible(find.text('Gelmedi (0)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Gelmedi (0)'));
        await tester.pump();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Gelmedi (0) card overflowed on $size',
        );

        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Yarim Kalan Kabuller'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Yarim Kalan Kabuller'), findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'List with Yarim Kalan Kabuller overflowed on $size',
        );

        await tester.scrollUntilVisible(
          find.text('Taslak 1/1'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Taslak 1/1'), findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'Shipment card with Taslak badge overflowed on $size',
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    },
  );
}

Future<void> _scan(WidgetTester tester, {String code = '8690000000012'}) async {
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Barkod okut'),
    code,
  );
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

Future<void> _send(WidgetTester tester) async {
  await tester.tap(find.text('Kabul Et'));
  await tester.pumpAndSettle();
  if (find.text('Onayla ve Gonder').evaluate().isNotEmpty) {
    await tester.tap(find.text('Onayla ve Gonder'));
    await tester.pumpAndSettle();
  }
}

Future<void> _open(
  WidgetTester tester,
  _FakeWarehouseAcceptancesRepository repository, {
  LocalWarehouseAcceptanceDraftRepository? drafts,
  bool resume = false,
  bool review = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: WarehouseAcceptancesPage(
          repository: repository,
          accessToken: 'token',
          defaultWarehouseNo: '120',
          userWarehouseName: 'SUBE',
          canSubmit: true,
          currentUserId: 'user-1',
          draftRepository:
              drafts ??
              LocalWarehouseAcceptanceDraftRepository(
                database: MemoryLocalDatabase(),
              ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(
    find.text(
      review
          ? 'Incele: F56.1'
          : resume
          ? 'Devam: F56.1'
          : 'F56.1',
    ),
  );
  await tester.pumpAndSettle();
}

class _FakeWarehouseAcceptancesRepository
    implements WarehouseAcceptancesRepository, BarcodeResolutionRepository {
  _FakeWarehouseAcceptancesRepository({this.detailQuantity = 2});

  double detailQuantity;
  bool hasEDespatch = true;
  ApiException? detailError;
  ApiException? scanError;
  bool pendingReturn = false;
  bool incomingReturn = false;
  bool duplicateRows = false;
  int documentUnitPointer = 1;
  String documentUnit = 'KG';
  String barcodeUnit = 'KG';
  String barcodeStockCode = '016129';
  int detailCalls = 0;
  bool accepted = false;
  bool throwAfterPersist = false;
  bool omitReturn = false;
  ApiException? acceptanceError;
  int extraRows = 0;
  final List<WarehouseAcceptanceRequest> requests = [];
  BarcodeResolutionRequest? barcodeRequest;
  BarcodeResolutionResult? barcodeResult;

  @override
  Future<BarcodeResolutionResult> resolveBarcode({
    required String accessToken,
    required BarcodeResolutionRequest request,
  }) async {
    barcodeRequest = request;
    if (scanError case final error?) throw error;
    return barcodeResult ??
        buildBarcodeResolutionResult(
          stockCode: barcodeStockCode,
          unitName: barcodeUnit,
          unitMultiplier: 12,
        );
  }

  @override
  Future<List<WarehouseAcceptanceListItem>> fetchAcceptances({
    required String accessToken,
    required WarehouseAcceptanceListFilter filter,
  }) async {
    return accepted
        ? []
        : <WarehouseAcceptanceListItem>[
            WarehouseShipmentListItem.fromJson(
              warehouseAcceptanceSnapshot(await _detail())['header']
                  as Map<String, dynamic>,
            ),
          ];
  }

  @override
  Future<WarehouseAcceptanceDetail> fetchAcceptanceDetail({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required String warehouseNo,
  }) async {
    detailCalls++;
    if (detailError case final error?) throw error;
    if (accepted) {
      throw StateError('Accepted document no longer has pending detail');
    }
    return _detail();
  }

  Future<WarehouseAcceptanceDetail> _detail() async {
    return WarehouseShipmentDetail(
      header: WarehouseShipmentDetailHeader(
        isReturn: incomingReturn,
        documentDate: null,
        movementDate: null,
        documentNo: hasEDespatch ? 'FRM2026000000001' : '',
        documentSerie: 'F56',
        documentOrderNo: 1,
        sourceWarehouseNo: 56,
        sourceWarehouse: 'MANAV DEPO',
        targetWarehouseNo: 120,
        targetWarehouse: 'SUBE 120',
        shippingWarehouseNo: 56,
        shippingState: 1,
        plaque: '',
        driverNameSurname: '',
        driverTckn: '',
        descriptionEttn: hasEDespatch
            ? '7c9b31f6-1ab4-4ed1-b02b-2a90e5e7d3fd'
            : '',
        warehouseOrderNo: '',
        warehouseOrderNos: <String>[],
        lineCount: 1,
        totalQuantity: 2,
        totalAmount: 0,
      ),
      items: <WarehouseShipmentDetailItem>[
        WarehouseShipmentDetailItem(
          movementGuid: '11111111-1111-1111-1111-111111111111',
          lineNo: 1,
          stockCode: '016129',
          stockName: 'MNV DOMATES SALKIM KG',
          unitName: documentUnit,
          unitPointer: documentUnitPointer,
          quantity: detailQuantity,
          unitPrice: 0,
          lineAmount: 0,
          description: '',
          partyCode: 'A',
          lotNo: 1,
          projectCode: '',
          warehouseOrderNo: '',
        ),
        if (duplicateRows)
          WarehouseShipmentDetailItem(
            movementGuid: 'second-row',
            lineNo: 2,
            stockCode: '016129',
            stockName: 'MNV DOMATES SALKIM KG',
            unitName: 'KG',
            unitPointer: documentUnitPointer,
            quantity: detailQuantity,
            unitPrice: 0,
            lineAmount: 0,
            description: '',
            partyCode: 'B',
            lotNo: 2,
            projectCode: '',
            warehouseOrderNo: '',
          ),
        for (var index = 0; index < extraRows; index++)
          WarehouseShipmentDetailItem(
            movementGuid: 'extra-$index',
            lineNo: index + 2,
            stockCode: 'STOCK-$index',
            stockName: 'Product $index',
            unitName: 'KG',
            unitPointer: 1,
            quantity: detailQuantity,
            unitPrice: 0,
            lineAmount: 0,
            description: '',
            partyCode: 'P$index',
            lotNo: index + 2,
            projectCode: '',
            warehouseOrderNo: '',
          ),
      ],
    );
  }

  @override
  Future<WarehouseAcceptanceResult> acceptShipment({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required WarehouseAcceptanceRequest request,
  }) async {
    requests.add(request);
    if (acceptanceError != null) throw acceptanceError!;
    accepted = true;
    if (throwAfterPersist) {
      throw const ApiException(statusCode: 0, title: 'Timeout');
    }
    return WarehouseAcceptanceResult.fromJson({
      'documentSerie': documentSerie,
      'documentOrderNo': documentOrderNo,
      'isReturn': incomingReturn,
      'warehouseNo': 120,
      'sourceWarehouseNo': 56,
      'totalReceivedQuantity': request.lines.fold<double>(
        0,
        (sum, line) => sum + line.receivedQuantity,
      ),
      if (!omitReturn)
        'differenceReturn': {
          'status': pendingReturn ? 'pending' : 'completed',
          'message': pendingReturn ? 'Iade bekliyor' : null,
        },
    });
  }

  @override
  Future<List<WarehouseAcceptanceDifferenceItem>> fetchDifferences({
    required String accessToken,
    required WarehouseAcceptanceDifferenceFilter filter,
  }) async {
    return const <WarehouseAcceptanceDifferenceItem>[];
  }
}

class _FailingDatabase extends MemoryLocalDatabase {
  bool fail = true;

  @override
  Future<void> writeTable(String key, List<Map<String, dynamic>> rows) async {
    if (fail) throw StateError('Local storage unavailable');
    await super.writeTable(key, rows);
  }
}
