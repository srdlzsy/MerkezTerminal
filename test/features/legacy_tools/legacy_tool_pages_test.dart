import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/core/storage/local_database.dart';
import 'package:furpa_merkez_terminal/features/legacy_tools/data/legacy_tools_repository.dart';
import 'package:furpa_merkez_terminal/features/legacy_tools/presentation/views/legacy_tool_pages.dart';
import 'package:furpa_merkez_terminal/features/order_operations/given_company_orders/data/models/given_company_order_models.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_customer_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_product_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_warehouse_catalog_repository.dart';

void main() {
  testWidgets('fiyat gor uses compact Urun and camera actions', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProductLookupToolPage(
            repository: _FakeLegacyToolsRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            productCatalogRepository: _productCatalogRepository(),
            productCatalogSyncService: _productCatalogSyncService(),
            customerCatalogRepository: _customerCatalogRepository(),
            customerCatalogSyncService: _customerCatalogSyncService(),
            warehouseCatalogRepository: _warehouseCatalogRepository(),
            warehouseCatalogSyncService: _warehouseCatalogSyncService(),
            title: 'Fiyat Gor',
            subtitle: 'Test',
            emptyMessage: 'Bos',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.widgetWithText(FilledButton, 'Urun'), findsOneWidget);
    expect(find.byIcon(Icons.photo_camera_back_rounded), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Ara'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'Kamera'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fiyat gor clears barcode and keeps scanner focus', (
    tester,
  ) async {
    final repository = _FakeLegacyToolsRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProductLookupToolPage(
            repository: repository,
            accessToken: 'token',
            defaultWarehouseNo: '110',
            productCatalogRepository: _productCatalogRepository(),
            productCatalogSyncService: _productCatalogSyncService(),
            customerCatalogRepository: _customerCatalogRepository(),
            customerCatalogSyncService: _customerCatalogSyncService(),
            warehouseCatalogRepository: _warehouseCatalogRepository(),
            warehouseCatalogSyncService: _warehouseCatalogSyncService(),
            title: 'Fiyat Gor',
            subtitle: 'Test',
            emptyMessage: 'Bos',
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.enterText(find.byType(TextField), '8690000000001');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun'));
    await tester.pumpAndSettle();

    final editable = tester.widget<EditableText>(
      find.byType(EditableText).first,
    );
    expect(editable.controller.text, isEmpty);
    expect(editable.focusNode.hasFocus, isTrue);
    expect(repository.productQueries, <String>['8690000000001']);
  });

  testWidgets('fiyat gor shares only matching pending price lookups', (
    tester,
  ) async {
    final pending = Completer<List<SearchProductLookupItem>>();
    final repository = _FakeLegacyToolsRepository(priceResult: pending.future);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProductLookupToolPage(
            repository: repository,
            accessToken: 'token',
            defaultWarehouseNo: '110',
            productCatalogRepository: _productCatalogRepository(),
            productCatalogSyncService: _productCatalogSyncService(),
            customerCatalogRepository: _customerCatalogRepository(),
            customerCatalogSyncService: _customerCatalogSyncService(),
            warehouseCatalogRepository: _warehouseCatalogRepository(),
            warehouseCatalogSyncService: _warehouseCatalogSyncService(),
            title: 'Fiyat Gor',
            subtitle: 'Test',
            emptyMessage: 'Bos',
          ),
        ),
      ),
    );
    await tester.pump();

    Future<void> submit(String query) async {
      await tester.enterText(find.byType(TextField), query);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
    }

    await submit('sut');
    await submit(' sut ');
    await submit('015550');
    await submit('sut');
    expect(repository.productQueries, ['sut', '015550']);

    pending.complete(const <SearchProductLookupItem>[]);
    await tester.pumpAndSettle();
    await submit('sut');
    await tester.pumpAndSettle();
    expect(repository.productQueries, ['sut', '015550', 'sut']);
  });

  testWidgets('var yok uses stock availability result fields', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProductLookupToolPage(
            repository: _FakeLegacyToolsRepository(
              stockAvailabilityProducts: const <SearchProductLookupItem>[
                SearchProductLookupItem(
                  warehouseNo: 110,
                  warehouseName: 'KESTEL 1',
                  barcode: '2700174',
                  stockCode: '015550',
                  stockName: 'MNV SEFTALI KG',
                  price: 99.9,
                  priceTypeCode: 1,
                  unitName: 'KG',
                  unitMultiplier: 12,
                  secondaryUnitName: 'KOLI',
                  secondaryUnitMultiplier: 12,
                  salesBlockCode: 0,
                  orderBlockCode: 0,
                  goodsAcceptanceBlockCode: 0,
                  isSalesBlocked: false,
                  isOrderBlocked: false,
                  isGoodsAcceptanceBlocked: false,
                  productManagerCode: 'PER001',
                  currentStockQuantity: 24.75,
                  hasStock: true,
                  requestedBarcode: '2700174041103',
                  lookupBarcode: '2700174',
                  isVariableWeightBarcode: true,
                  embeddedQuantity: 4.11,
                  embeddedQuantityUnit: 'KG',
                  isBarcodeCheckDigitValid: true,
                  isPassive: true,
                  isDelisted: true,
                  delistReason: 'DLS/99',
                ),
              ],
            ),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            productCatalogRepository: _productCatalogRepository(),
            productCatalogSyncService: _productCatalogSyncService(),
            customerCatalogRepository: _customerCatalogRepository(),
            customerCatalogSyncService: _customerCatalogSyncService(),
            warehouseCatalogRepository: _warehouseCatalogRepository(),
            warehouseCatalogSyncService: _warehouseCatalogSyncService(),
            title: 'Var Yok',
            subtitle: 'Stok durum sorgusu.',
            emptyMessage: 'Bos',
            useStockAvailabilityEndpoint: true,
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '2700174041103');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun'));
    await tester.pumpAndSettle();

    expect(find.text('Pasif / DLS'), findsOneWidget);
    expect(find.text('MNV SEFTALI KG'), findsOneWidget);
    expect(find.text('24,75 KG'), findsOneWidget);
    expect(find.text('KESTEL 1'), findsOneWidget);
    expect(find.text('12 KG'), findsOneWidget);
    expect(find.textContaining('Terazi barkodu: 4,11 KG'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cari bul uses compact Urun and camera actions', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompanyLookupToolPage(
            repository: _FakeLegacyToolsRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            customerCatalogRepository: _customerCatalogRepository(),
            customerCatalogSyncService: _customerCatalogSyncService(),
            title: 'Cari Bul',
            subtitle: 'Test',
            emptyMessage: 'Bos',
          ),
        ),
      ),
    );

    expect(find.widgetWithText(FilledButton, 'Cari'), findsOneWidget);
    expect(find.byIcon(Icons.photo_camera_back_rounded), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Ara'), findsNothing);
    await tester.pump();
    final editable = tester.widget<EditableText>(
      find.byType(EditableText).first,
    );
    expect(editable.focusNode.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'fiyat gor, var yok, and cari bul autofocus scan input on open across 320x533 and 360x640',
    (tester) async {
      for (final size in <Size>[const Size(320, 533), const Size(360, 640)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pages = <Widget>[
          ProductLookupToolPage(
            repository: _FakeLegacyToolsRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            productCatalogRepository: _productCatalogRepository(),
            productCatalogSyncService: _productCatalogSyncService(),
            customerCatalogRepository: _customerCatalogRepository(),
            customerCatalogSyncService: _customerCatalogSyncService(),
            warehouseCatalogRepository: _warehouseCatalogRepository(),
            warehouseCatalogSyncService: _warehouseCatalogSyncService(),
            title: 'Fiyat Gor',
            subtitle: 'Test',
            emptyMessage: 'Bos',
          ),
          ProductLookupToolPage(
            repository: _FakeLegacyToolsRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            productCatalogRepository: _productCatalogRepository(),
            productCatalogSyncService: _productCatalogSyncService(),
            customerCatalogRepository: _customerCatalogRepository(),
            customerCatalogSyncService: _customerCatalogSyncService(),
            warehouseCatalogRepository: _warehouseCatalogRepository(),
            warehouseCatalogSyncService: _warehouseCatalogSyncService(),
            title: 'Var Yok',
            subtitle: 'Test',
            emptyMessage: 'Bos',
            useStockAvailabilityEndpoint: true,
          ),
          CompanyLookupToolPage(
            repository: _FakeLegacyToolsRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            customerCatalogRepository: _customerCatalogRepository(),
            customerCatalogSyncService: _customerCatalogSyncService(),
            title: 'Cari Bul',
            subtitle: 'Test',
            emptyMessage: 'Bos',
          ),
        ];

        for (final page in pages) {
          await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
          await tester.pump();
          await tester.pump();

          final editable = tester.widget<EditableText>(
            find.byType(EditableText).first,
          );
          expect(editable.focusNode.hasFocus, isTrue);
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets('cari bul carries selected customer to document actions', (
    tester,
  ) async {
    const customer = CustomerLookupItem(
      customerCode: 'CR001',
      customerName: 'Test Firma',
      customerTitle: 'Test Firma A.S.',
      customerDisplayName: 'Test Firma',
      taxNumber: '1234567890',
      representativeCode: '',
      representativeName: '',
      invoiceAddressNo: 1,
      shippingAddressNo: 1,
      isLocked: false,
      isClosed: false,
    );
    CustomerLookupItem? acceptanceCustomer;
    CustomerLookupItem? returnCustomer;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompanyLookupToolPage(
            repository: _FakeLegacyToolsRepository(
              customers: const <CustomerLookupItem>[customer],
            ),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            customerCatalogRepository: _customerCatalogRepository(),
            customerCatalogSyncService: _customerCatalogSyncService(),
            title: 'Cari Bul',
            subtitle: 'Test',
            emptyMessage: 'Bos',
            onOpenCompanyAcceptance: (context, selected) async {
              acceptanceCustomer = selected;
            },
            onOpenCompanyReturn: (context, selected) async {
              returnCustomer = selected;
            },
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'CR001');
    await tester.tap(find.widgetWithText(FilledButton, 'Cari'));
    await tester.pumpAndSettle();

    expect(find.text('Mal Kabul'), findsOneWidget);
    expect(find.text('Firma Iade'), findsOneWidget);
    await tester.tap(find.text('Mal Kabul'));
    await tester.pump();
    await tester.tap(find.text('Firma Iade'));
    await tester.pump();

    expect(acceptanceCustomer?.customerCode, 'CR001');
    expect(returnCustomer?.customerCode, 'CR001');
  });

  testWidgets('cari bul falls back to local customer catalog', (tester) async {
    final customerCatalogRepository = _customerCatalogRepository();
    await customerCatalogRepository.replaceCatalog(
      items: <MobileCustomerCatalogItem>[
        MobileCustomerCatalogItem(
          customerCode: '120.01.001',
          customerName: 'Yerel Musteri',
          customerTitle: 'Yerel Musteri A.S.',
          customerDisplayName: 'Yerel Musteri',
          taxNumber: '1234567890',
          representativeCode: 'S01',
          representativeName: 'Temsilci',
          invoiceAddressNo: 1,
          shippingAddressNo: 1,
          isLocked: false,
          isClosed: false,
          isDeleted: false,
        ),
      ],
      deletedCustomerCodes: const <String>[],
      metadata: MobileCustomerCatalogMetadata(
        syncToken: 'token-1',
        generatedAt: DateTime(2026, 4, 23),
        lastCompletedAt: DateTime(2026, 4, 23, 9),
        itemCount: 1,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompanyLookupToolPage(
            repository: _FakeLegacyToolsRepository(
              searchCustomersByBarcodeError: const ApiException(
                statusCode: 0,
                title: 'Baglanti Hatasi',
              ),
            ),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            customerCatalogRepository: customerCatalogRepository,
            customerCatalogSyncService: _customerCatalogSyncService(),
            title: 'Cari Bul',
            subtitle: 'Test',
            emptyMessage: 'Bos',
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'yerel');
    await tester.tap(find.widgetWithText(FilledButton, 'Cari'));
    await tester.pumpAndSettle();

    expect(find.text('120.01.001 - Yerel Musteri'), findsOneWidget);
    expect(find.textContaining('local katalogdan'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

MobileProductCatalogLocalRepository _productCatalogRepository() {
  return MobileProductCatalogLocalRepository(database: _MemoryLocalDatabase());
}

MobileCustomerCatalogLocalRepository _customerCatalogRepository() {
  return MobileCustomerCatalogLocalRepository(database: _MemoryLocalDatabase());
}

MobileWarehouseCatalogLocalRepository _warehouseCatalogRepository() {
  return MobileWarehouseCatalogLocalRepository(
    database: _MemoryLocalDatabase(),
  );
}

MobileProductCatalogSyncService _productCatalogSyncService() {
  final localRepository = _productCatalogRepository();
  return MobileProductCatalogSyncService(
    remoteDataSource: _NoopProductCatalogRemoteDataSource(),
    localRepository: localRepository,
  );
}

MobileCustomerCatalogSyncService _customerCatalogSyncService() {
  final localRepository = _customerCatalogRepository();
  return MobileCustomerCatalogSyncService(
    remoteDataSource: _NoopCustomerCatalogRemoteDataSource(),
    localRepository: localRepository,
  );
}

MobileWarehouseCatalogSyncService _warehouseCatalogSyncService() {
  final localRepository = _warehouseCatalogRepository();
  return MobileWarehouseCatalogSyncService(
    remoteDataSource: _NoopWarehouseCatalogRemoteDataSource(),
    localRepository: localRepository,
  );
}

class _FakeLegacyToolsRepository implements LegacyToolsRepository {
  _FakeLegacyToolsRepository({
    this.priceResult,
    this.searchCustomersByBarcodeError,
    this.stockAvailabilityProducts = const <SearchProductLookupItem>[],
    this.customers = const <CustomerLookupItem>[],
  });

  final Future<List<SearchProductLookupItem>>? priceResult;
  final ApiException? searchCustomersByBarcodeError;
  final List<SearchProductLookupItem> stockAvailabilityProducts;
  final List<CustomerLookupItem> customers;
  final List<String> productQueries = <String>[];

  @override
  Future<List<SearchProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String query,
    bool includeDelisted = true,
  }) async {
    productQueries.add(query);
    if (priceResult != null) {
      return priceResult!;
    }
    return const <SearchProductLookupItem>[];
  }

  @override
  Future<List<SearchProductLookupItem>> searchStockAvailability({
    required String accessToken,
    required String warehouseNo,
    required String query,
    bool includeDelisted = true,
  }) async {
    return stockAvailabilityProducts
        .where((item) => includeDelisted || !item.needsStatusAttention)
        .toList(growable: false);
  }

  @override
  Future<List<CustomerLookupItem>> searchCustomers({
    required String accessToken,
    required String query,
  }) async {
    return customers;
  }

  @override
  Future<List<CustomerLookupItem>> searchCustomersByBarcode({
    required String accessToken,
    required String barcode,
    int? warehouseNo,
  }) async {
    final error = searchCustomersByBarcodeError;
    if (error != null) {
      throw error;
    }

    return customers;
  }
}

class _NoopProductCatalogRemoteDataSource
    implements MobileProductCatalogRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopCustomerCatalogRemoteDataSource
    implements MobileCustomerCatalogRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopWarehouseCatalogRemoteDataSource
    implements MobileWarehouseCatalogRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryLocalDatabase implements LocalDatabase {
  final Map<String, List<Map<String, dynamic>>> _tables =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, Map<String, dynamic>> _documents =
      <String, Map<String, dynamic>>{};

  @override
  Future<List<Map<String, dynamic>>> readTable(String key) async {
    return List<Map<String, dynamic>>.from(
      _tables[key] ?? const <Map<String, dynamic>>[],
    );
  }

  @override
  Future<void> writeTable(String key, List<Map<String, dynamic>> rows) async {
    _tables[key] = List<Map<String, dynamic>>.from(rows);
  }

  @override
  Future<Map<String, dynamic>?> readDocument(String key) async {
    final document = _documents[key];
    return document == null ? null : Map<String, dynamic>.from(document);
  }

  @override
  Future<void> writeDocument(String key, Map<String, dynamic> document) async {
    _documents[key] = Map<String, dynamic>.from(document);
  }

  @override
  Future<void> remove(String key) async {
    _tables.remove(key);
    _documents.remove(key);
  }
}
