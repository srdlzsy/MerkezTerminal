import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/features/green_grocer/product_cases/data/green_grocer_product_cases_repository.dart';
import 'package:furpa_merkez_terminal/features/order_operations/given_warehouse_orders/presentation/widgets/given_warehouse_order_create_sheet.dart';
import 'package:furpa_merkez_terminal/features/order_operations/shared/data/models/warehouse_order_models.dart';
import 'package:furpa_merkez_terminal/features/order_operations/shared/data/warehouse_orders_repository.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_warehouse_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_create_page.dart';

import '../../support/barcode_resolution_test_data.dart';
import '../../support/memory_local_database.dart';
import '../../support/pda_create_screen_contract.dart';

void main() {
  testWidgets('central warehouse repeats the package step before adding', (
    tester,
  ) async {
    WarehouseOrderCreateRequest? sent;
    await _openOrder(tester, (request) => sent = request);
    await _pickWarehouse(tester);
    await _lookupOrderProduct(tester, 'COCA COLA');
    expect(_pendingQuantity(tester), '6');
    await _lookupOrderProduct(tester, '5000112672039');
    expect(_pendingQuantity(tester), '12');
    await _lookupOrderProduct(tester, 'COCA COLA');
    expect(_pendingQuantity(tester), '18');
    await _confirmPendingProduct(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Kaydet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Kayıt Özeti'), findsOneWidget);
    expect(sent, isNull);
    await tester.tap(find.text('Geri Dön'));
    await tester.pumpAndSettle();
    expect(sent, isNull);
    await _saveOrder(tester);
    expect(sent!.lines.single.quantity, 18);
  });

  for (final profile in [
    ...fieldPdaProfiles,
    const PdaCreateScreenScenario(name: '320x480', size: Size(320, 480)),
    const PdaCreateScreenScenario(name: '320x533', size: Size(320, 533)),
  ]) {
    testWidgets('duplicate quantity limits and keyboard on ${profile.name}', (
      tester,
    ) async {
      WarehouseOrderCreateRequest? sent;
      await _openOrder(tester, (request) => sent = request);
      await _pickWarehouse(tester);
      tester.view.physicalSize = profile.size;
      tester.platformDispatcher.textScaleFactorTestValue = profile.textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await _lookupOrderProduct(tester, 'COCA COLA');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Miktar').first,
        '99996',
      );
      await _lookupOrderProduct(tester, '5000112672039');
      expect(_pendingQuantity(tester), '99996');
      await _confirmPendingProduct(tester);
      await _lookupOrderProduct(tester, '5000112672039');
      await _confirmPendingProduct(tester);
      expect(find.text('Yeni toplam: 100002 ADET'), findsOneWidget);
      await tester.tap(find.text('Miktarı ekle'));
      await tester.pumpAndSettle();
      expect(find.text('En fazla 100000'), findsOneWidget);
      await tester.tap(find.text('Mevcut miktarı düzenle'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      await tester.pumpAndSettle();
      final input = find.widgetWithText(TextFormField, 'Son miktar (ADET)');
      final save = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(FilledButton),
      );
      expect(input.hitTestable(), findsOneWidget);
      expect(save.hitTestable(), findsOneWidget);
      await tester.enterText(input, '100002');
      await tester.tap(save);
      await tester.pumpAndSettle();
      final error = find.text('En fazla 100000');
      expect(error, findsOneWidget);
      final content = tester.getRect(
        find
            .ancestor(of: error, matching: find.byType(SingleChildScrollView))
            .first,
      );
      final message = tester.getRect(error);
      expect(message.top, greaterThanOrEqualTo(content.top));
      expect(message.bottom, lessThanOrEqualTo(content.bottom + 0.1));
      expect(
        tester.getBottomLeft(save).dy,
        lessThanOrEqualTo(profile.size.height - 220),
      );
      await tester.enterText(input, '36');
      await tester.tap(save);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('Ürün siparişte var'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await _saveOrder(tester);
      expect(sent!.lines.single.quantity, 36);
      expect(tester.takeException(), isNull);
    });
  }

  for (final edit in [false, true]) {
    testWidgets(
      'search then alternate barcode requires confirmation, edit=$edit',
      (tester) async {
        WarehouseOrderCreateRequest? sent;
        await _openOrder(tester, (request) => sent = request);
        await _pickWarehouse(tester);
        for (final entry in [('COCA COLA', '24'), ('5000112672039', '12')]) {
          final field = find
              .widgetWithText(TextFormField, 'Barkod / stok / urun')
              .first;
          await tester.ensureVisible(field);
          await tester.enterText(field, entry.$1);
          await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Miktar').first,
            entry.$2,
          );
          await _confirmPendingProduct(tester);
        }

        expect(find.text('Mevcut miktar: 24 ADET'), findsOneWidget);
        expect(find.text('Eklenen miktar: 12 ADET'), findsOneWidget);
        expect(find.text('Yeni toplam: 36 ADET'), findsOneWidget);
        expect(sent, isNull);
        await tester.tap(find.text('Vazgeç'));
        await tester.pumpAndSettle();
        await _confirmPendingProduct(tester);
        expect(find.text('Yeni toplam: 36 ADET'), findsOneWidget);
        if (edit) {
          await tester.tap(find.text('Mevcut miktarı düzenle'));
          await tester.pumpAndSettle();
          final input = find.widgetWithText(TextFormField, 'Son miktar (ADET)');
          await tester.enterText(input, '23');
          await tester.tap(find.text('Miktarı kaydet'));
          await tester.pumpAndSettle();
          expect(find.textContaining('koli katinda'), findsOneWidget);
          await tester.enterText(input, '30');
          await tester.tap(find.text('Miktarı kaydet'));
        } else {
          await tester.tap(find.text('Miktarı ekle'));
        }
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();
        await _saveOrder(tester);
        expect(sent!.lines.single.stockCode, '031720');
        expect(sent!.lines.single.quantity, edit ? 30 : 36);
      },
    );
  }

  testWidgets('screen numbering does not reverse the API order', (
    tester,
  ) async {
    final now = DateTime.now();
    final draft = CreateDraft(
      id: 'ordered',
      moduleKey: 'given-warehouse-orders',
      userId: 'user',
      warehouseNo: '143',
      title: 'Siparis',
      createdAt: now,
      updatedAt: now,
      payload: {
        'outWarehouseNo': '50',
        'lines': [
          {'stockCode': 'NEW', 'quantity': '6'},
          {'stockCode': 'OLD', 'quantity': '12'},
        ],
      },
    );
    WarehouseOrderCreateRequest? sent;
    await _openOrder(tester, (request) => sent = request, draft: draft);
    await _saveOrder(tester);
    expect(sent!.lines.map((line) => line.stockCode), ['OLD', 'NEW']);
  });

  testWidgets('restored duplicate stock cannot be submitted', (tester) async {
    final now = DateTime.now();
    final draft = CreateDraft(
      id: 'duplicate',
      moduleKey: 'given-warehouse-orders',
      userId: 'user',
      warehouseNo: '143',
      title: 'Siparis',
      createdAt: now,
      updatedAt: now,
      payload: {
        'outWarehouseNo': '50',
        'lines': [
          for (final quantity in ['24', '12'])
            {'stockCode': '031720', 'quantity': quantity},
          {'stockCode': 'OTHER', 'quantity': '1'},
        ],
      },
    );
    await _openOrder(tester, (_) => fail('duplicate submitted'), draft: draft);
    await _saveOrder(tester, valid: false);
    expect(find.textContaining('031720 ürünü 1. ve 2.'), findsOneWidget);
  });

  testWidgets('passes selected source warehouse while resolving a stock code', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _BarcodeAwareWarehouseOrdersRepository(
      warehouses: const <WarehouseLookupItem>[
        WarehouseLookupItem(
          warehouseNo: 53,
          warehouseName: 'ET-SARKUTERI DEPO',
          address: '',
          district: 'Osmangazi',
          province: 'Bursa',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: repository,
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );

    await _pickWarehouse(tester, label: '53 - ET-SARKUTERI DEPO');
    final productField = find
        .widgetWithText(TextFormField, 'Barkod / stok / urun')
        .first;
    await tester.enterText(productField, '023127');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
    await tester.pumpAndSettle();

    expect(repository.lastBarcodeRequest, isNotNull);
    expect(repository.lastBarcodeRequest!.sourceWarehouseNo, '53');
    expect(repository.lastBarcodeRequest!.operationType, 'order');
  });

  testWidgets('renders create sheet labels without mojibake', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: _FakeWarehouseOrdersRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );

    expect(find.text('Yeni Verilen Depo Siparisi'), findsOneWidget);
    expect(find.text('0 kalem'), findsOneWidget);
    expect(find.text('Satirlar'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('Kaydet'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('Vazgec'), findsOneWidget);
    expect(find.text('Kaydet'), findsOneWidget);

    final renderedText = tester
        .widgetList<Text>(find.byType(Text))
        .map((widget) => widget.data)
        .whereType<String>()
        .join('\n');

    expect(renderedText, isNot(contains(String.fromCharCode(0x00C3))));
    expect(renderedText, isNot(contains(String.fromCharCode(0x00C2))));
    expect(renderedText, isNot(contains(String.fromCharCode(0x00E2))));
  });

  testWidgets(
    'lays out product entry actions on terminal width without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GivenWarehouseOrderCreateSheet(
              repository: _FakeWarehouseOrdersRepository(),
              accessToken: 'token',
              defaultWarehouseNo: '110',
              mobileWarehouseCatalogRepository:
                  MobileWarehouseCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
            ),
          ),
        ),
      );

      await _pickWarehouse(tester);

      expect(tester.takeException(), isNull);

      expect(
        find.widgetWithText(TextFormField, 'Barkod / stok / urun'),
        findsWidgets,
      );
      expect(find.widgetWithText(FilledButton, 'Urun'), findsWidgets);
      expect(find.byIcon(Icons.photo_camera_back_rounded), findsWidgets);
    },
  );

  testWidgets('re-enables submit when inline create does not complete', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () {
                openTerminalCreatePage<WarehouseOrderCreateRequest>(
                  context: context,
                  title: 'Yeni Siparis',
                  builder: (context) => GivenWarehouseOrderCreateSheet(
                    repository: _FakeWarehouseOrdersRepository(),
                    accessToken: 'token',
                    defaultWarehouseNo: '110',
                    mobileWarehouseCatalogRepository:
                        MobileWarehouseCatalogLocalRepository(
                          database: MemoryLocalDatabase(),
                        ),
                  ),
                  onSubmit: (_) async => false,
                );
              },
              child: const Text('Ac'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Ac'));
    await tester.pumpAndSettle();
    await _pickWarehouse(tester);
    await _pickWarehouseOrderProduct(tester);
    await tester.scrollUntilVisible(
      find.text('Kaydet'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Kaydet'));
    await confirmDocumentSave(tester);
    await tester.pumpAndSettle();

    expect(find.text('Hazirlaniyor'), findsNothing);
    final submit = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Kaydet'),
    );
    expect(submit.onPressed, isNotNull);
  });

  testWidgets('refreshes stale automatic dates before submitting a draft', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    WarehouseOrderCreateRequest? request;
    final oldDate = DateTime(2020, 1, 1);
    final draft = CreateDraft(
      id: 'stale-warehouse-order-draft',
      moduleKey: 'given-warehouse-orders',
      userId: 'user',
      warehouseNo: '110',
      title: 'Eski tarihli depo siparisi',
      createdAt: oldDate,
      updatedAt: oldDate,
      payload: <String, dynamic>{
        'outWarehouseNo': '50',
        'orderDate': oldDate.toIso8601String(),
        'deliveryDate': oldDate.toIso8601String(),
        'lines': <Map<String, dynamic>>[
          <String, dynamic>{
            'stockCode': '015792',
            'barcode': '',
            'quantity': '1',
            'quantityStep': 1,
          },
        ],
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                request =
                    await showModalBottomSheet<WarehouseOrderCreateRequest>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => GivenWarehouseOrderCreateSheet(
                        repository: _FakeWarehouseOrdersRepository(),
                        accessToken: 'token',
                        defaultWarehouseNo: '110',
                        mobileWarehouseCatalogRepository:
                            MobileWarehouseCatalogLocalRepository(
                              database: MemoryLocalDatabase(),
                            ),
                        draft: draft,
                      ),
                    );
              },
              child: const Text('Ac'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Ac'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Kaydet'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Kaydet'));
    await confirmDocumentSave(tester);
    await tester.pumpAndSettle();

    final today = DateTime.now();
    final normalizedToday = DateTime(today.year, today.month, today.day);
    expect(request, isNotNull);
    expect(request!.orderDate, normalizedToday);
    expect(request!.deliveryDate, normalizedToday);
  });

  testWidgets('passes pda create screen contract with keyboard inset', (
    tester,
  ) async {
    await expectPdaCreateScreenContract(
      tester,
      buildSubject: () => GivenWarehouseOrderCreateSheet(
        repository: _FakeWarehouseOrdersRepository(),
        accessToken: 'token',
        defaultWarehouseNo: '110',
        mobileWarehouseCatalogRepository: MobileWarehouseCatalogLocalRepository(
          database: MemoryLocalDatabase(),
        ),
      ),
      prepare: (tester) async {
        await _pickWarehouse(tester);
        await _pickWarehouseOrderProduct(tester);
      },
      entryRowFinder: find.text('Giris satiri'),
      saveButtonFinder: find.widgetWithText(FilledButton, 'Kaydet'),
      lineItemFinder: find.text('Test Urun'),
    );
  });

  testWidgets('keeps a fresh barcode entry row after adding a product', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: _FakeWarehouseOrdersRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );

    await _pickWarehouse(tester);

    await _pickWarehouseOrderProduct(tester);

    expect(find.text('1 kalem'), findsOneWidget);
    expect(find.text('Giris satiri'), findsOneWidget);
    expect(find.text('Okutmaya hazir'), findsOneWidget);
    expect(find.text('Test Urun'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Test Urun')).dy,
      greaterThan(tester.getTopLeft(find.text('Giris satiri')).dy),
    );
  });

  testWidgets('uses user and source warehouses for filtered product search', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeWarehouseOrdersRepository();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: repository,
            accessToken: 'token',
            defaultWarehouseNo: '56',
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );

    await _pickWarehouse(tester);
    await _pickWarehouseOrderProduct(tester);

    expect(repository.lastSearchWarehouseNo, '56');
    expect(repository.lastSearchSourceWarehouseNo, 50);
    expect(repository.lastSourceWarehouseNo, isNull);
  });

  testWidgets('blocks non-package-multiple quantity for central warehouse', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeWarehouseOrdersRepository(
      product: const ProductLookupItem(
        warehouseNo: 56,
        barcode: '8690000000012',
        stockCode: '015792',
        stockName: 'AYTAC TEST URUN',
        price: 125,
        unitName: 'ADET',
        unitMultiplier: 12,
        isOrderBlocked: false,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: repository,
            accessToken: 'token',
            defaultWarehouseNo: '56',
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );

    await _pickWarehouse(tester);

    final productField = find
        .widgetWithText(TextFormField, 'Barkod / stok / urun')
        .first;
    await tester.ensureVisible(productField);
    await tester.enterText(productField, '8690000000012');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'Miktar'), '5');
    await tester.pumpAndSettle();

    expect(
      find.text('Koli ici 12 ADET; girilen miktar koli kati degil.'),
      findsOneWidget,
    );

    await _confirmPendingProduct(tester);

    expect(find.text('0 kalem'), findsOneWidget);
    expect(find.text('AYTAC TEST URUN'), findsOneWidget);
    expect(find.textContaining('12 koli katinda olmali'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'Miktar'), '12');
    await _confirmPendingProduct(tester);

    expect(find.text('1 kalem'), findsOneWidget);
  });

  testWidgets('loads selected source warehouse products into quantity lines', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeWarehouseOrdersRepository(
      warehouses: const <WarehouseLookupItem>[
        WarehouseLookupItem(
          warehouseNo: 56,
          warehouseName: 'MANAV DEPO',
          address: '',
          district: 'Osmangazi',
          province: 'Bursa',
        ),
      ],
      sourceProducts: const <ProductLookupItem>[
        ProductLookupItem(
          warehouseNo: 56,
          barcode: '2900729',
          stockCode: '016167',
          stockName: 'MNV MAYDANOZ ADET',
          price: 0,
          unitName: 'ADET',
          unitMultiplier: 12,
          secondaryUnitName: 'KOLI',
          caseBarcode: '1290072900000',
          isOrderBlocked: false,
        ),
        ProductLookupItem(
          warehouseNo: 56,
          barcode: '2900730',
          stockCode: '016168',
          stockName: 'MNV DEREOTU ADET',
          price: 0,
          unitName: 'ADET',
          unitMultiplier: 10,
          secondaryUnitName: 'KOLI',
          isOrderBlocked: false,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: repository,
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );

    await _pickWarehouse(tester, label: '56 - MANAV DEPO');
    expect(find.widgetWithText(FilledButton, 'Getir'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Getir'));
    await tester.pumpAndSettle();

    expect(repository.lastSourceWarehouseNo, 56);
    expect(find.text('2 kalem'), findsOneWidget);
    expect(find.text('MNV MAYDANOZ ADET'), findsOneWidget);
    expect(find.text('MNV DEREOTU ADET'), findsOneWidget);
    expect(find.textContaining('Koli ici 12 ADET'), findsWidgets);
    expect(find.text('Giris satiri'), findsOneWidget);
  });

  testWidgets('keeps product lines visible on a 320x568 terminal', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeWarehouseOrdersRepository(
      warehouses: const <WarehouseLookupItem>[
        WarehouseLookupItem(
          warehouseNo: 56,
          warehouseName: 'MANAV DEPO',
          address: '',
          district: 'Osmangazi',
          province: 'Bursa',
        ),
      ],
      sourceProducts: List<ProductLookupItem>.generate(
        9,
        (index) => ProductLookupItem(
          warehouseNo: 56,
          barcode: '29007${index + 20}',
          stockCode: '0161${index + 20}',
          stockName: 'MNV TERMINAL URUN ${index + 1}',
          price: 0,
          unitName: 'ADET',
          unitMultiplier: 12,
          secondaryUnitName: 'KOLI',
          isOrderBlocked: false,
        ),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: repository,
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );

    await _pickWarehouse(tester, label: '56 - MANAV DEPO');
    await tester.tap(find.byTooltip('Depo urunleri'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(find.text('9 kalem'), findsOneWidget);
    expect(find.text('Giris satiri').hitTestable(), findsOneWidget);
    expect(find.text('MNV TERMINAL URUN 1').hitTestable(), findsOneWidget);
    expect(
      find.widgetWithText(FilledButton, 'Kaydet').hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows source products action for central warehouse 50', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeWarehouseOrdersRepository(
      sourceProductsByWarehouse: const <int, List<ProductLookupItem>>{
        50: <ProductLookupItem>[
          ProductLookupItem(
            warehouseNo: 50,
            barcode: '8690500000001',
            stockCode: '050001',
            stockName: 'MERKEZ TEST URUN',
            price: 0,
            unitName: 'ADET',
            unitMultiplier: 1,
            isOrderBlocked: false,
          ),
        ],
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: repository,
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );

    await _pickWarehouse(tester);
    expect(find.widgetWithText(FilledButton, 'Getir'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Getir'));
    await tester.pumpAndSettle();

    expect(repository.lastSourceWarehouseNo, 50);
    expect(find.text('1 kalem'), findsOneWidget);
    expect(find.text('MERKEZ TEST URUN'), findsOneWidget);
  });

  testWidgets('removes empty quantity source product lines', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeWarehouseOrdersRepository(
      warehouses: const <WarehouseLookupItem>[
        WarehouseLookupItem(
          warehouseNo: 56,
          warehouseName: 'MANAV DEPO',
          address: '',
          district: 'Osmangazi',
          province: 'Bursa',
        ),
      ],
      sourceProducts: const <ProductLookupItem>[
        ProductLookupItem(
          warehouseNo: 56,
          barcode: '2900729',
          stockCode: '016167',
          stockName: 'MNV MAYDANOZ ADET',
          price: 0,
          unitName: 'ADET',
          isOrderBlocked: false,
        ),
        ProductLookupItem(
          warehouseNo: 56,
          barcode: '2900730',
          stockCode: '016168',
          stockName: 'MNV DEREOTU ADET',
          price: 0,
          unitName: 'ADET',
          isOrderBlocked: false,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: repository,
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );

    await _pickWarehouse(tester, label: '56 - MANAV DEPO');
    await tester.tap(find.widgetWithText(FilledButton, 'Getir'));
    await tester.pumpAndSettle();

    expect(find.text('2 kalem'), findsOneWidget);
    expect(find.text('MNV MAYDANOZ ADET'), findsOneWidget);
    expect(find.text('MNV DEREOTU ADET'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Boslari sil'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Boslari sil'));
    await tester.pumpAndSettle();

    expect(find.text('0 kalem'), findsOneWidget);
    expect(find.text('MNV MAYDANOZ ADET'), findsNothing);
    expect(find.text('MNV DEREOTU ADET'), findsNothing);
    expect(find.text('Giris satiri'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Boslari sil'), findsNothing);
  });

  testWidgets('clears source product lines when selected warehouse changes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeWarehouseOrdersRepository(
      warehouses: const <WarehouseLookupItem>[
        WarehouseLookupItem(
          warehouseNo: 56,
          warehouseName: 'MANAV DEPO',
          address: '',
          district: 'Osmangazi',
          province: 'Bursa',
        ),
        WarehouseLookupItem(
          warehouseNo: 55,
          warehouseName: 'ET DEPO',
          address: '',
          district: 'Osmangazi',
          province: 'Bursa',
        ),
      ],
      sourceProductsByWarehouse: const <int, List<ProductLookupItem>>{
        56: <ProductLookupItem>[
          ProductLookupItem(
            warehouseNo: 56,
            barcode: '2900729',
            stockCode: '016167',
            stockName: 'MNV MAYDANOZ ADET',
            price: 0,
            unitName: 'ADET',
            isOrderBlocked: false,
          ),
        ],
        55: <ProductLookupItem>[
          ProductLookupItem(
            warehouseNo: 55,
            barcode: '8690550000001',
            stockCode: '055001',
            stockName: 'ET TEST URUN',
            price: 0,
            unitName: 'KG',
            isOrderBlocked: false,
          ),
        ],
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: repository,
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );

    await _pickWarehouse(tester, label: '56 - MANAV DEPO');
    await tester.tap(find.widgetWithText(FilledButton, 'Getir'));
    await tester.pumpAndSettle();

    expect(find.text('1 kalem'), findsOneWidget);
    expect(find.text('MNV MAYDANOZ ADET'), findsOneWidget);
    expect(repository.lastSourceWarehouseNo, 56);

    await _pickWarehouse(tester, label: '55 - ET DEPO');
    expect(find.text('Depo degissin mi?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Depoyu Degistir'));
    await tester.pumpAndSettle();

    expect(find.text('0 kalem'), findsOneWidget);
    expect(find.text('MNV MAYDANOZ ADET'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Getir'));
    await tester.pumpAndSettle();

    expect(repository.lastSourceWarehouseNo, 55);
    expect(find.text('1 kalem'), findsOneWidget);
    expect(find.text('ET TEST URUN'), findsOneWidget);
    expect(find.text('MNV MAYDANOZ ADET'), findsNothing);
  });

  testWidgets('resolves manav case quantity before returning create request', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    WarehouseOrderCreateRequest? request;
    final greenGrocerRepository = _FakeGreenGrocerProductCasesRepository();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request =
                      await showModalBottomSheet<WarehouseOrderCreateRequest>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => GivenWarehouseOrderCreateSheet(
                          repository: _FakeWarehouseOrdersRepository(
                            warehouses: const <WarehouseLookupItem>[
                              WarehouseLookupItem(
                                warehouseNo: 56,
                                warehouseName: 'MANAV DEPO',
                                address: '',
                                district: 'Osmangazi',
                                province: 'Bursa',
                              ),
                            ],
                            product: const ProductLookupItem(
                              warehouseNo: 56,
                              barcode: '8690000000012',
                              stockCode: '015792',
                              stockName: 'MNV Test Urun',
                              modelCode: '10',
                              price: 125,
                              unitName: 'KASA',
                              isOrderBlocked: false,
                            ),
                          ),
                          accessToken: 'token',
                          defaultWarehouseNo: '110',
                          greenGrocerProductCasesRepository:
                              greenGrocerRepository,
                          greenGrocerProductCasesEnabled: true,
                          mobileWarehouseCatalogRepository:
                              MobileWarehouseCatalogLocalRepository(
                                database: MemoryLocalDatabase(),
                              ),
                        ),
                      );
                },
                child: const Text('Ac'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Ac'));
    await tester.pumpAndSettle();
    await _pickWarehouse(tester, label: '56 - MANAV DEPO');
    await _pickWarehouseOrderProduct(tester);
    await tester.tap(find.text('MNV Test Urun'));
    await tester.pumpAndSettle();

    final quantityField = find.byWidgetPredicate(
      (widget) => widget is TextFormField && widget.controller?.text == '1',
    );
    await tester.ensureVisible(quantityField.first);
    await tester.enterText(quantityField.first, '3');
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('Kaydet'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Kaydet'));
    await confirmDocumentSave(tester);
    await tester.pumpAndSettle();

    expect(greenGrocerRepository.requests, isNotEmpty);
    expect(greenGrocerRepository.requests.last.stockCode, '015792');
    expect(greenGrocerRepository.requests.last.inputQuantity, 3);
    expect(greenGrocerRepository.requests.last.sourceWarehouseNo, 56);
    expect(greenGrocerRepository.requests.last.targetWarehouseNo, 110);
    expect(request, isNotNull);
    expect(request!.outWarehouseNo, 56);
    expect(request!.lines.single.quantity, 11.25);
    expect(request!.lines.single.greenGrocerCase, isNotNull);
    expect(request!.lines.single.greenGrocerCase!.inputQuantity, 3);
    expect(request!.lines.single.greenGrocerCase!.estimatedQuantity, 11.25);
    final requestJson = request!.toJson();
    final lineJson =
        (requestJson['lines'] as List<dynamic>).single as Map<String, dynamic>;
    final greenGrocerCaseJson =
        lineJson['greenGrocerCase'] as Map<String, dynamic>;
    expect(greenGrocerCaseJson['inputMode'], 'Case');
    expect(greenGrocerCaseJson['microUnit'], 'KG');
    expect(greenGrocerCaseJson['overDeliveryTolerancePercent'], 20);
    expect(greenGrocerCaseJson['severeOverDeliveryMultiplier'], 1.5);
  });

  testWidgets(
    'shows manav mode banner and live KG estimate when editing quantity',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final greenGrocerRepository = _FakeGreenGrocerProductCasesRepository();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GivenWarehouseOrderCreateSheet(
              repository: _FakeWarehouseOrdersRepository(
                warehouses: const <WarehouseLookupItem>[
                  WarehouseLookupItem(
                    warehouseNo: 56,
                    warehouseName: 'MANAV DEPO',
                    address: '',
                    district: 'Osmangazi',
                    province: 'Bursa',
                  ),
                ],
                product: const ProductLookupItem(
                  warehouseNo: 56,
                  barcode: '8690000000012',
                  stockCode: '015792',
                  stockName: 'MNV Test Urun',
                  modelCode: '10',
                  price: 125,
                  unitName: 'KASA',
                  isOrderBlocked: false,
                ),
              ),
              accessToken: 'token',
              defaultWarehouseNo: '110',
              greenGrocerProductCasesRepository: greenGrocerRepository,
              greenGrocerProductCasesEnabled: true,
              mobileWarehouseCatalogRepository:
                  MobileWarehouseCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
            ),
          ),
        ),
      );

      await _pickWarehouse(tester, label: '56 - MANAV DEPO');
      expect(
        find.byKey(const ValueKey<String>('green-grocer-order-mode-banner')),
        findsOneWidget,
      );

      await _pickWarehouseOrderProduct(tester);
      // Preserves resolved KG estimate after Ekle commits the line, on the same
      // single row as stock code and barcode.
      expect(find.text('1 kasa ~= 3,75 KG'), findsOneWidget);
      expect(find.byIcon(Icons.payments_outlined), findsNothing);
      final codeRect = tester.getRect(find.text('015792'));
      final barcodeRect = tester.getRect(find.text('8690000000012'));
      final estimateRect = tester.getRect(find.text('1 kasa ~= 3,75 KG'));
      expect((codeRect.center.dy - barcodeRect.center.dy).abs(), lessThan(2));
      expect((codeRect.center.dy - estimateRect.center.dy).abs(), lessThan(2));
      await tester.tap(find.text('MNV Test Urun'));
      await tester.pumpAndSettle();

      final quantityField = find.byWidgetPredicate(
        (widget) => widget is TextFormField && widget.controller?.text == '1',
      );
      await tester.enterText(quantityField.first, '4');
      await tester.pump();
      // Live local estimate updates immediately before debounce finishes.
      expect(find.text('4 kasa ~= 15 KG'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(greenGrocerRepository.requests.last.inputQuantity, 4);
      expect(find.text('4 kasa ~= 15 KG'), findsOneWidget);
    },
  );

  testWidgets('waits for capabilities before enabling save', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final capabilitiesGate = Completer<void>();
    final greenGrocerRepository = _FakeGreenGrocerProductCasesRepository(
      capabilitiesGate: capabilitiesGate.future,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: _FakeWarehouseOrdersRepository(
              warehouses: const <WarehouseLookupItem>[],
              product: null,
            ),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            greenGrocerProductCasesRepository: greenGrocerRepository,
            greenGrocerProductCasesEnabled: true,
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );
    await tester.pump();

    final loadingButton = find.widgetWithText(
      FilledButton,
      'Ayarlar yukleniyor...',
    );
    expect(loadingButton, findsOneWidget);
    expect(tester.widget<FilledButton>(loadingButton).onPressed, isNull);

    capabilitiesGate.complete();
    await tester.pumpAndSettle();

    final saveButton = find.widgetWithText(FilledButton, 'Kaydet');
    expect(saveButton, findsOneWidget);
    expect(tester.widget<FilledButton>(saveButton).onPressed, isNotNull);
  });

  testWidgets('stops waiting for capabilities after the safe timeout', (
    tester,
  ) async {
    final capabilitiesGate = Completer<void>();
    final greenGrocerRepository = _FakeGreenGrocerProductCasesRepository(
      capabilitiesGate: capabilitiesGate.future,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: _FakeWarehouseOrdersRepository(
              warehouses: const <WarehouseLookupItem>[],
              product: null,
            ),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            greenGrocerProductCasesRepository: greenGrocerRepository,
            greenGrocerProductCasesEnabled: true,
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Ayarlar yukleniyor...'), findsOneWidget);

    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();

    expect(find.text('Kaydet'), findsOneWidget);
    expect(find.text('Ayarlar yukleniyor...'), findsNothing);
  });

  testWidgets('uses capability model codes for manav resolution', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final greenGrocerRepository = _FakeGreenGrocerProductCasesRepository(
      capabilities: const GreenGrocerProductCaseCapabilities(
        enabled: true,
        orderLinkingEnabled: false,
        sourceWarehouseNo: 56,
        modelCodes: <String>['99'],
        defaultOverDeliveryTolerancePercent: 20,
        severeOverDeliveryMultiplier: 1.5,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GivenWarehouseOrderCreateSheet(
            repository: _FakeWarehouseOrdersRepository(
              warehouses: const <WarehouseLookupItem>[
                WarehouseLookupItem(
                  warehouseNo: 56,
                  warehouseName: 'MANAV DEPO',
                  address: '',
                  district: 'Osmangazi',
                  province: 'Bursa',
                ),
              ],
              product: const ProductLookupItem(
                warehouseNo: 56,
                barcode: '8690000000099',
                stockCode: '099999',
                stockName: 'Dinamik Model Urunu',
                modelCode: '99',
                price: 125,
                unitName: 'KASA',
                isOrderBlocked: false,
              ),
            ),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            greenGrocerProductCasesRepository: greenGrocerRepository,
            greenGrocerProductCasesEnabled: true,
            mobileWarehouseCatalogRepository:
                MobileWarehouseCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _pickWarehouse(tester, label: '56 - MANAV DEPO');
    await _pickWarehouseOrderProduct(tester);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(greenGrocerRepository.requests, isNotEmpty);
    expect(greenGrocerRepository.requests.last.stockCode, '099999');
  });
}

Future<void> _pickWarehouse(
  WidgetTester tester, {
  String label = '50 - MERKEZ DEPO',
}) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Sec'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _pickWarehouseOrderProduct(WidgetTester tester) async {
  final productField = find
      .widgetWithText(TextFormField, 'Barkod / stok / urun')
      .first;
  await tester.ensureVisible(productField);
  await tester.enterText(productField, '8690000000012');
  await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
  await tester.pumpAndSettle();

  expect(find.text('Urun Ara'), findsNothing);
  await _confirmPendingProduct(tester);
}

String _pendingQuantity(WidgetTester tester) => tester
    .widget<TextFormField>(find.widgetWithText(TextFormField, 'Miktar').first)
    .controller!
    .text;

Future<void> _lookupOrderProduct(WidgetTester tester, String query) async {
  final input = find
      .ancestor(
        of: find.textContaining('Barkod '),
        matching: find.byType(TextFormField),
      )
      .first;
  await tester.ensureVisible(input);
  await tester.enterText(input, query);
  await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
  await tester.pumpAndSettle();
}

Future<void> _confirmPendingProduct(WidgetTester tester) async {
  final addButton = find.widgetWithText(FilledButton, 'Ekle').first;
  await tester.ensureVisible(addButton);
  await tester.pumpAndSettle();
  await tester.tap(addButton);
  await tester.pumpAndSettle();
}

class _FakeWarehouseOrdersRepository
    implements WarehouseOrdersRepository, SourceWarehouseProductsRepository {
  _FakeWarehouseOrdersRepository({
    ProductLookupItem? product,
    this.warehouses = const <WarehouseLookupItem>[
      WarehouseLookupItem(
        warehouseNo: 50,
        warehouseName: 'MERKEZ DEPO',
        address: '',
        district: 'Osmangazi',
        province: 'Bursa',
      ),
    ],
    this.sourceProducts = const <ProductLookupItem>[],
    this.sourceProductsByWarehouse = const <int, List<ProductLookupItem>>{},
  }) : product =
           product ??
           const ProductLookupItem(
             warehouseNo: 110,
             barcode: '8690000000012',
             stockCode: '015792',
             stockName: 'Test Urun',
             price: 125,
             unitName: 'AD',
             isOrderBlocked: false,
           );

  final ProductLookupItem product;
  final List<WarehouseLookupItem> warehouses;
  final List<ProductLookupItem> sourceProducts;
  final Map<int, List<ProductLookupItem>> sourceProductsByWarehouse;
  int? lastSourceWarehouseNo;
  String? lastSearchWarehouseNo;
  int? lastSearchSourceWarehouseNo;

  @override
  bool get supportsCreate => true;

  @override
  Future<WarehouseOrderCreateResult> createOrder({
    required String accessToken,
    required WarehouseOrderCreateRequest request,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<WarehouseOrderDetail> fetchOrderDetail({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required String warehouseNo,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<WarehouseOrderListItem>> fetchOrders({
    required String accessToken,
    required WarehouseOrderListFilter filter,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<ProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String query,
    int? sourceWarehouseNo,
    bool includeDelisted = true,
  }) async {
    lastSearchWarehouseNo = warehouseNo;
    lastSearchSourceWarehouseNo = sourceWarehouseNo;
    return <ProductLookupItem>[product];
  }

  @override
  Future<List<ProductLookupItem>> fetchSourceWarehouseProducts({
    required String accessToken,
    required int sourceWarehouseNo,
  }) async {
    lastSourceWarehouseNo = sourceWarehouseNo;
    return sourceProductsByWarehouse[sourceWarehouseNo] ?? sourceProducts;
  }

  @override
  Future<List<WarehouseLookupItem>> searchWarehouses({
    required String accessToken,
    String? query,
  }) async {
    return warehouses;
  }
}

class _BarcodeAwareWarehouseOrdersRepository
    extends _FakeWarehouseOrdersRepository
    implements BarcodeResolutionRepository {
  _BarcodeAwareWarehouseOrdersRepository({required super.warehouses});

  BarcodeResolutionRequest? lastBarcodeRequest;

  @override
  Future<BarcodeResolutionResult> resolveBarcode({
    required String accessToken,
    required BarcodeResolutionRequest request,
  }) async {
    lastBarcodeRequest = request;
    return buildBarcodeResolutionResult(
      barcode: request.barcode,
      stockCode: request.barcode,
      operationType: request.operationType ?? '',
      screenCode: request.screenCode ?? '',
    );
  }
}

class _FakeGreenGrocerProductCasesRepository
    implements GreenGrocerProductCasesRepository {
  _FakeGreenGrocerProductCasesRepository({
    this.capabilities = const GreenGrocerProductCaseCapabilities(
      enabled: true,
      orderLinkingEnabled: false,
      sourceWarehouseNo: 56,
      modelCodes: <String>['10', '11', '12', '23'],
      defaultOverDeliveryTolerancePercent: 20,
      severeOverDeliveryMultiplier: 1.5,
    ),
    this.capabilitiesGate,
  });

  final List<GreenGrocerProductCaseResolutionRequest> requests =
      <GreenGrocerProductCaseResolutionRequest>[];
  final GreenGrocerProductCaseCapabilities capabilities;
  final Future<void>? capabilitiesGate;

  @override
  Future<GreenGrocerProductCaseCapabilities> getCapabilities({
    required String accessToken,
  }) async {
    final gate = capabilitiesGate;
    if (gate != null) {
      await gate;
    }
    return capabilities;
  }

  @override
  Future<GreenGrocerProductCaseResolutionResult> resolvePreview({
    required String accessToken,
    required GreenGrocerProductCaseResolutionRequest request,
  }) async {
    requests.add(request);
    return GreenGrocerProductCaseResolutionResult(
      stockCode: request.stockCode,
      stockName: 'MNV Test Urun',
      modelCode: '10',
      modelName: 'MANAV',
      unit1: 'KG',
      unit2: 'KASA',
      unit2Factor: 1,
      inputQuantity: request.inputQuantity,
      inputMode: 'Case',
      conversionMode: 'AverageKgPerCase',
      microUnit: 'KG',
      estimatedQuantity: request.inputQuantity * 3.75,
      averageKgPerCase: 3.75,
      unitsPerCase: 1,
      averageSource: 'Profile',
      averageRecordCount: 4,
      averageCaseCount: request.inputQuantity,
      coefficientOfVariation: 0.1,
      latestLabelDate: DateTime(2026),
      confidence: 'High',
      requiresManualApproval: false,
      isOrderLinkable: false,
      isUsable: true,
      warnings: const <String>[],
      errors: const <String>[],
    );
  }
}

Future<void> _openOrder(
  WidgetTester tester,
  void Function(WarehouseOrderCreateRequest) onSubmit, {
  CreateDraft? draft,
}) async {
  tester.view.physicalSize = const Size(410, 1150);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () {
              openTerminalCreatePage<WarehouseOrderCreateRequest>(
                context: context,
                title: 'Yeni Siparis',
                builder: (context) => GivenWarehouseOrderCreateSheet(
                  repository: _AlternateBarcodeRepository(),
                  accessToken: 'test',
                  defaultWarehouseNo: '143',
                  draft: draft,
                  mobileWarehouseCatalogRepository:
                      MobileWarehouseCatalogLocalRepository(
                        database: MemoryLocalDatabase(),
                      ),
                ),
                onSubmit: (r) async {
                  onSubmit(r);
                  return false;
                },
              );
            },
            child: const Text('Ac'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Ac'));
  await tester.pumpAndSettle();
}

Future<void> _saveOrder(WidgetTester tester, {bool valid = true}) async {
  final save = find.widgetWithText(FilledButton, 'Kaydet');
  await tester.ensureVisible(save);
  await tester.tap(save);
  if (valid) await confirmDocumentSave(tester);
  await tester.pumpAndSettle();
}

class _AlternateBarcodeRepository extends _FakeWarehouseOrdersRepository
    implements BarcodeResolutionRepository {
  _AlternateBarcodeRepository()
    : super(
        product: const ProductLookupItem(
          warehouseNo: 143,
          barcode: '5449000000439',
          stockCode: '031720',
          stockName: 'COCA COLA 1.5LT',
          price: 1,
          unitName: 'ADET',
          unitMultiplier: 6,
          isOrderBlocked: false,
        ),
      );

  @override
  Future<BarcodeResolutionResult> resolveBarcode({
    required String accessToken,
    required BarcodeResolutionRequest request,
  }) async {
    return buildBarcodeResolutionResult(
      barcode: request.barcode,
      stockCode: product.stockCode,
      stockName: product.stockName,
      warehouseNo: 143,
      unitName: 'ADET',
      unitMultiplier: 6,
      operationType: 'order',
    );
  }
}
