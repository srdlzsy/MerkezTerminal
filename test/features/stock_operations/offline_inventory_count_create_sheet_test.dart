import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/inventory_counts/data/inventory_counts_repository.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/inventory_counts/data/models/inventory_count_models.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/offline_inventory_counts/presentation/views/offline_inventory_counts_page.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_product_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';

import '../../support/memory_local_database.dart';
import '../../support/pda_create_screen_contract.dart';

void main() {
  testWidgets(
    'offline count scans cached products without contacting the API',
    (tester) async {
      final database = MemoryLocalDatabase();
      final catalog = MobileProductCatalogLocalRepository(database: database);
      await catalog.replaceWarehouseCatalog(
        warehouseNo: 110,
        items: [
          MobileProductCatalogItem.fromJson({
            'warehouseNo': 110,
            'stockCode': '001',
            'stockName': 'Yerel KG Urunu',
            'barcode': '8690000000012',
            'unitName': 'KG',
            'unitMultiplier': 1,
          }),
        ],
        deletedBarcodes: [],
        metadata: MobileProductCatalogMetadata(
          warehouseNo: 110,
          syncToken: 'local',
          generatedAt: DateTime.now(),
          lastCompletedAt: DateTime.now(),
          itemCount: 1,
        ),
      );
      final remote = _NeverOnlineInventoryRepository();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflineInventoryCountCreateSheet(
              onlineRepository: remote,
              accessToken: 'token',
              currentUserId: 'user-1',
              defaultWarehouseNo: '110',
              mobileProductCatalogRepository: catalog,
              useLocalCatalog: true,
            ),
          ),
        ),
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Barkod / stok / urun'),
        '8690000000012',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Bul').first);
      await tester.pumpAndSettle();
      expect(find.text('Yerel KG Urunu'), findsOneWidget);
      expect(remote.searchCount, 0);
      expect(
        find.widgetWithText(FilledButton, 'Ekle').hitTestable(),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'missing offline catalog explains the next step without a remote wait',
    (tester) async {
      final remote = _NeverOnlineInventoryRepository();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflineInventoryCountCreateSheet(
              onlineRepository: remote,
              accessToken: 'token',
              currentUserId: 'user-1',
              defaultWarehouseNo: '110',
              mobileProductCatalogRepository:
                  MobileProductCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
              useLocalCatalog: true,
            ),
          ),
        ),
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Barkod / stok / urun'),
        '8690000000012',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Bul').first);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Urun cihaz katalogunda bulunamadi'),
        findsWidgets,
      );
      expect(remote.searchCount, 0);
    },
  );
  testWidgets(
    'closing offline count preserves pending decimal entry and request identity',
    (tester) async {
      final repository = LocalCreateDraftRepository(
        database: MemoryLocalDatabase(),
      );
      final draft = CreateDraft.empty(
        moduleKey: 'offline-count',
        userId: 'user-1',
        warehouseNo: '110',
        title: 'Offline Sayim',
      );
      Widget build(CreateDraft value) => MaterialApp(
        home: Scaffold(
          body: OfflineInventoryCountCreateSheet(
            onlineRepository: _FakeInventoryCountsRepository(),
            accessToken: 'token',
            currentUserId: 'user-1',
            defaultWarehouseNo: '110',
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
            draft: value,
            draftRepository: repository,
          ),
        ),
      );
      await tester.pumpWidget(build(draft));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Sayim Adi'),
        'Gece sayimi',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Barkod / stok / urun'),
        '8690000000012',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Bul').first);
      await tester.pumpAndSettle();
      tester
              .widget<ProductDraftEntryPanel>(
                find.byType(ProductDraftEntryPanel),
              )
              .quantityController
              .text =
          '0,32';
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      final saved = (await repository.fetchDrafts(
        moduleKey: 'offline-count',
        userId: 'user-1',
        warehouseNo: '110',
      )).single;
      expect(saved.payload['name'], 'Gece sayimi');
      expect((saved.payload['lines'] as List).single['quantity'], '0,32');
      final requestId = saved.payload['clientRequestId'];
      expect(requestId, isNotEmpty);
      await tester.pumpWidget(build(saved));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ProductDraftEntryPanel>(find.byType(ProductDraftEntryPanel))
            .quantityController
            .text,
        '0,32',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(
        (await repository.fetchDrafts(
          moduleKey: 'offline-count',
          userId: 'user-1',
          warehouseNo: '110',
        )).single.payload['clientRequestId'],
        requestId,
      );
    },
  );
  testWidgets('passes pda create screen contract with keyboard inset', (
    tester,
  ) async {
    await expectPdaCreateScreenContract(
      tester,
      buildSubject: () => OfflineInventoryCountCreateSheet(
        onlineRepository: _FakeInventoryCountsRepository(),
        accessToken: 'token',
        currentUserId: 'user-1',
        defaultWarehouseNo: '110',
        mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
          database: MemoryLocalDatabase(),
        ),
      ),
      prepare: _addOfflineInventoryCountLine,
      entryRowFinder: find.text('Giris satiri'),
      saveButtonFinder: find.widgetWithText(FilledButton, 'Cihaza Kaydet'),
      lineItemFinder: find.text('Test Urun'),
    );
  });

  testWidgets('keeps offline count name editable with keyboard inset', (
    tester,
  ) async {
    final subject = OfflineInventoryCountCreateSheet(
      onlineRepository: _FakeInventoryCountsRepository(),
      accessToken: 'token',
      currentUserId: 'user-1',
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

    final countName = find.widgetWithText(TextFormField, 'Sayim Adi');
    expect(countName.hitTestable(), findsOneWidget);
    await tester.tap(countName);
    await tester.enterText(countName, 'Offline Gece Sayimi');
    await tester.pump();

    await tester.pumpWidget(buildSubject(180));
    await tester.pump();

    expect(countName.hitTestable(), findsOneWidget);
    expect(find.text('Offline Gece Sayimi'), findsOneWidget);
  });

  testWidgets('shows the updated total after an offline repeat scan', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OfflineInventoryCountCreateSheet(
            onlineRepository: _FakeInventoryCountsRepository(),
            accessToken: 'token',
            currentUserId: 'user-1',
            defaultWarehouseNo: '110',
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
          ),
        ),
      ),
    );

    final firstLookup = find.widgetWithText(TextField, 'Barkod / stok / urun');
    await tester.enterText(firstLookup, '8690000000012');
    await tester.tap(find.widgetWithText(FilledButton, 'Bul').first);
    await tester.pumpAndSettle();

    final pendingLookup = find.widgetWithText(
      TextField,
      'Barkod okut / urun degistir',
    );
    await tester.enterText(pendingLookup, '8690000000012');
    await tester.tap(find.widgetWithText(FilledButton, 'Bul').first);
    await tester.pump();

    expect(find.text('Test Urun: toplam 2 AD sayildi.'), findsOneWidget);
  });
}

Future<void> _addOfflineInventoryCountLine(WidgetTester tester) async {
  final lookup = find.widgetWithText(TextField, 'Barkod / stok / urun');
  await tester.enterText(lookup.first, '8690000000012');
  await tester.tap(find.widgetWithText(FilledButton, 'Bul').first);
  await tester.pumpAndSettle();
  final addButton = find.widgetWithText(FilledButton, 'Ekle').first;
  await tester.ensureVisible(addButton);
  await tester.tap(addButton);
  await tester.pumpAndSettle();
}

class _NeverOnlineInventoryRepository extends _FakeInventoryCountsRepository {
  int searchCount = 0;
  @override
  Future<List<InventoryCountProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String query,
    bool includeDelisted = true,
  }) {
    searchCount += 1;
    return Completer<List<InventoryCountProductLookupItem>>().future;
  }
}

class _FakeInventoryCountsRepository implements InventoryCountsRepository {
  @override
  Future<InventoryCountCreateResult> createCount({
    required String accessToken,
    required InventoryCountCreateRequest request,
  }) => throw UnimplementedError();

  @override
  Future<InventoryCountDetail> fetchCountDetail({
    required String accessToken,
    required int documentNo,
    required DateTime documentDate,
    required String warehouseNo,
  }) => throw UnimplementedError();

  @override
  Future<List<InventoryCountListItem>> fetchCounts({
    required String accessToken,
    required InventoryCountListFilter filter,
  }) async => const <InventoryCountListItem>[];

  @override
  Future<InventoryCountOfflineSyncStatus> fetchOfflineSyncStatus({
    required String accessToken,
    required String clientRequestId,
  }) => throw UnimplementedError();

  @override
  Future<BarcodeResolutionResult> resolveBarcode({
    required String accessToken,
    required BarcodeResolutionRequest request,
  }) => throw UnimplementedError();

  @override
  Future<List<InventoryCountProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String query,
    bool includeDelisted = true,
  }) async => const <InventoryCountProductLookupItem>[
    InventoryCountProductLookupItem(
      warehouseNo: 110,
      barcode: '8690000000012',
      stockCode: '015792',
      stockName: 'Test Urun',
      unitName: 'AD',
      price: 125,
      isGoodsAcceptanceBlocked: false,
    ),
  ];
}
