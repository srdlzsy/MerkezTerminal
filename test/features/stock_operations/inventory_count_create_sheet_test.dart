import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/inventory_counts/data/inventory_counts_repository.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/inventory_counts/data/models/inventory_count_models.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/inventory_counts/presentation/widgets/inventory_count_create_sheet.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_product_catalog_repository.dart';

import '../../support/barcode_resolution_test_data.dart';
import '../../support/memory_local_database.dart';
import '../../support/pda_create_screen_contract.dart';

void main() {
  test('converts a case barcode quantity to the primary stock unit', () {
    final resolution = buildBarcodeResolutionResult(
      unitName: 'KOLI',
      primaryUnitName: 'ADET',
      unitMultiplier: 12,
      isCaseBarcode: true,
      matchedUnitsPerCase: 12,
    );

    final product = InventoryCountProductLookupItem.fromBarcodeResolution(
      resolution,
    );

    expect(resolution.suggestedQuantity, 12);
    expect(product.unitName, 'ADET');
    expect(product.unitMultiplier, 12);
    expect(product.matchedUnitMultiplier, 12);
  });

  testWidgets('converts repeated case barcode scans to primary unit quantity', (
    tester,
  ) async {
    final repository = _FakeInventoryCountsRepository(
      resolutionBuilder: (request) => buildBarcodeResolutionResult(
        barcode: request.barcode,
        warehouseNo: 110,
        unitName: 'KOLI',
        primaryUnitName: 'ADET',
        unitMultiplier: 12,
        isCaseBarcode: true,
        matchedUnitsPerCase: 12,
        operationType: request.operationType ?? '',
        screenCode: request.screenCode ?? '',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InventoryCountCreateSheet(
            repository: repository,
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
          ),
        ),
      ),
    );

    final lookup = find.widgetWithText(TextFormField, 'Barkod / stok / urun');
    await tester.enterText(lookup, '8690000000012');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
    await tester.pumpAndSettle();

    expect(
      tester
          .widgetList<TextFormField>(find.byType(TextFormField))
          .any((field) => field.controller?.text == '12'),
      isTrue,
    );

    final pendingLookup = find.widgetWithText(
      TextFormField,
      'Barkod okut / urun degistir',
    );
    await tester.enterText(pendingLookup, '8690000000012');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
    await tester.pump();

    expect(
      tester
          .widgetList<TextFormField>(find.byType(TextFormField))
          .any((field) => field.controller?.text == '24'),
      isTrue,
    );
    expect(find.textContaining('toplam 24 ADET'), findsOneWidget);
    expect(find.textContaining('koli kati degil'), findsNothing);
  });

  testWidgets('passes pda create screen contract with keyboard inset', (
    tester,
  ) async {
    await expectPdaCreateScreenContract(
      tester,
      buildSubject: () => InventoryCountCreateSheet(
        repository: _FakeInventoryCountsRepository(),
        accessToken: 'token',
        defaultWarehouseNo: '110',
        mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
          database: MemoryLocalDatabase(),
        ),
      ),
      prepare: _addInventoryCountLine,
      entryRowFinder: find.text('Giris satiri'),
      saveButtonFinder: find.widgetWithText(FilledButton, 'Kaydet'),
      lineItemFinder: find.text('Test Urun'),
    );
  });

  testWidgets('keeps count name editable while the keyboard is open', (
    tester,
  ) async {
    final subject = InventoryCountCreateSheet(
      repository: _FakeInventoryCountsRepository(),
      accessToken: 'token',
      defaultWarehouseNo: '110',
      mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
        database: MemoryLocalDatabase(),
      ),
    );
    Widget buildSubject(double keyboardInset) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(320, 568),
          viewInsets: EdgeInsets.only(bottom: keyboardInset),
        ),
        child: Scaffold(body: subject),
      ),
    );

    await tester.pumpWidget(buildSubject(0));

    final countName = find.widgetWithText(TextFormField, 'Sayim Adi*');
    expect(countName.hitTestable(), findsOneWidget);
    await tester.tap(countName);
    await tester.enterText(countName, 'Gece Sayimi');
    await tester.pump();

    await tester.pumpWidget(buildSubject(180));
    await tester.pump();

    expect(countName.hitTestable(), findsOneWidget);
    expect(find.text('Gece Sayimi'), findsOneWidget);
  });

  testWidgets(
    'shows the existing list quantity when a counted product returns',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InventoryCountCreateSheet(
              repository: _FakeInventoryCountsRepository(),
              accessToken: 'token',
              defaultWarehouseNo: '110',
              mobileProductCatalogRepository:
                  MobileProductCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
            ),
          ),
        ),
      );

      Future<void> scanTestProduct() async {
        final lookup = find.widgetWithText(
          TextFormField,
          'Barkod / stok / urun',
        );
        await tester.enterText(lookup, '8690000000012');
        await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
        await tester.pumpAndSettle();
      }

      await scanTestProduct();
      expect(find.text('Ekle'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Ekle'));
      await tester.pumpAndSettle();

      await scanTestProduct();

      expect(find.textContaining('Listede: 1 AD'), findsOneWidget);
      expect(find.textContaining('Kaleme Ekle'), findsNothing);
    },
  );

  testWidgets(
    'shows the updated total when the same barcode is scanned again',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InventoryCountCreateSheet(
              repository: _FakeInventoryCountsRepository(),
              accessToken: 'token',
              defaultWarehouseNo: '110',
              mobileProductCatalogRepository:
                  MobileProductCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
            ),
          ),
        ),
      );

      final firstLookup = find.widgetWithText(
        TextFormField,
        'Barkod / stok / urun',
      );
      await tester.enterText(firstLookup, '8690000000012');
      await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
      await tester.pumpAndSettle();

      final pendingLookup = find.widgetWithText(
        TextFormField,
        'Barkod okut / urun degistir',
      );
      await tester.enterText(pendingLookup, '8690000000012');
      await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
      await tester.pump();

      expect(find.text('Test Urun: toplam 2 AD sayildi.'), findsOneWidget);
    },
  );

  testWidgets(
    'committed inventory quantity follows the stock across two barcodes',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InventoryCountCreateSheet(
              repository: _FakeInventoryCountsRepository(),
              accessToken: 'token',
              defaultWarehouseNo: '110',
              mobileProductCatalogRepository:
                  MobileProductCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
            ),
          ),
        ),
      );
      for (final barcode in ['5449000000439', '5000112664911']) {
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Barkod / stok / urun').first,
          barcode,
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
        await tester.pumpAndSettle();
        final add = find.widgetWithText(FilledButton, 'Ekle').first;
        await tester.ensureVisible(add);
        await tester.pumpAndSettle();
        await tester.tap(add);
        await tester.pumpAndSettle();
      }
      expect(find.text('Test Urun'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
    },
  );

  testWidgets('keeps pending-line actions visible on a small terminal', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InventoryCountCreateSheet(
            repository: _FakeInventoryCountsRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
          ),
        ),
      ),
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Sayim Adi*'),
      'Terminal Sayimi',
    );
    final lookup = find.widgetWithText(TextFormField, 'Barkod / stok / urun');
    await tester.enterText(lookup, '8690000000012');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilledButton, 'Kaydet'), findsNothing);
    final addButton = find.widgetWithText(FilledButton, 'Ekle');
    expect(addButton, findsOneWidget);
    expect(tester.getBottomLeft(addButton).dy, lessThanOrEqualTo(568));

    await tester.tap(find.text('Vazgec'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilledButton, 'Kaydet'), findsOneWidget);
  });

  testWidgets('shows progress while the draft is prepared for submit', (
    tester,
  ) async {
    final draftRepository = _ControllableDraftRepository();
    final now = DateTime(2026, 11, 2);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InventoryCountCreateSheet(
            repository: _FakeInventoryCountsRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
            draft: CreateDraft(
              id: 'inventory-draft',
              moduleKey: 'inventory-counts',
              userId: 'tester',
              warehouseNo: '110',
              title: 'Sayim',
              createdAt: now,
              updatedAt: now,
              payload: const <String, dynamic>{},
            ),
            draftRepository: draftRepository,
          ),
        ),
      ),
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Sayim Adi*'),
      'Terminal Sayimi',
    );
    await _addInventoryCountLine(tester);
    await tester.pumpAndSettle();

    draftRepository.blockNextSave();
    await tester.tap(find.widgetWithText(FilledButton, 'Kaydet'));
    await confirmDocumentSave(tester);
    await tester.pump();

    expect(find.text('Hazirlaniyor...'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Hazirlaniyor...'),
          )
          .onPressed,
      isNull,
    );

    draftRepository.releaseSave();
    await tester.pumpAndSettle();
  });
}

Future<void> _addInventoryCountLine(WidgetTester tester) async {
  final lookup = find.widgetWithText(TextFormField, 'Barkod / stok / urun');
  await tester.enterText(lookup.first, '8690000000012');
  await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
  await tester.pumpAndSettle();
  final addButton = find.widgetWithText(FilledButton, 'Ekle').first;
  await tester.ensureVisible(addButton);
  await tester.tap(addButton);
  await tester.pumpAndSettle();
}

class _FakeInventoryCountsRepository implements InventoryCountsRepository {
  _FakeInventoryCountsRepository({this.resolutionBuilder});

  final BarcodeResolutionResult Function(BarcodeResolutionRequest request)?
  resolutionBuilder;

  @override
  Future<InventoryCountCreateResult> createCount({
    required String accessToken,
    required InventoryCountCreateRequest request,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<InventoryCountDetail> fetchCountDetail({
    required String accessToken,
    required int documentNo,
    required DateTime documentDate,
    required String warehouseNo,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<InventoryCountListItem>> fetchCounts({
    required String accessToken,
    required InventoryCountListFilter filter,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<InventoryCountOfflineSyncStatus> fetchOfflineSyncStatus({
    required String accessToken,
    required String clientRequestId,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<BarcodeResolutionResult> resolveBarcode({
    required String accessToken,
    required BarcodeResolutionRequest request,
  }) async {
    final builder = resolutionBuilder;
    if (builder != null) {
      return builder(request);
    }

    return buildBarcodeResolutionResult(
      barcode: request.barcode,
      warehouseNo: int.tryParse(request.warehouseNo ?? '') ?? 110,
      operationType: request.operationType ?? '',
      screenCode: request.screenCode ?? '',
    );
  }

  @override
  Future<List<InventoryCountProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String query,
    bool includeDelisted = true,
  }) async {
    return const <InventoryCountProductLookupItem>[];
  }
}

class _ControllableDraftRepository implements CreateDraftRepository {
  Completer<void>? _saveCompleter;

  void blockNextSave() {
    _saveCompleter = Completer<void>();
  }

  void releaseSave() {
    _saveCompleter?.complete();
    _saveCompleter = null;
  }

  @override
  Future<void> saveDraft(CreateDraft draft) async {
    await _saveCompleter?.future;
  }

  @override
  Future<void> deleteDraft(String id) async {}

  @override
  Future<void> deleteDrafts({
    required String moduleKey,
    required String userId,
    required String warehouseNo,
  }) async {}

  @override
  Future<List<CreateDraft>> fetchDrafts({
    required String moduleKey,
    required String userId,
    required String warehouseNo,
  }) async => const <CreateDraft>[];
}
