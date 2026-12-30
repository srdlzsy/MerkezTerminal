import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/data/company_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/data/models/company_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/presentation/widgets/company_acceptance_create_sheet.dart';
import 'package:furpa_merkez_terminal/features/company_movements/shared/data/models/company_movement_models.dart';
import 'package:furpa_merkez_terminal/features/order_operations/given_company_orders/data/given_company_orders_repository.dart';
import 'package:furpa_merkez_terminal/features/order_operations/given_company_orders/data/models/given_company_order_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_customer_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_product_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_create_page.dart';

import '../../support/barcode_resolution_test_data.dart';
import '../../support/memory_local_database.dart';
import '../../support/pda_create_screen_contract.dart';

void main() {
  testWidgets(
    'inline receiving cannot submit while the last product search is pending',
    (tester) async {
      final database = MemoryLocalDatabase();
      final repository = _SlowCompanyAcceptancesRepository();
      final requests = <CompanyAcceptanceCreateRequest>[];
      final draft =
          CreateDraft.empty(
            moduleKey: 'receiving',
            userId: 'u1',
            warehouseNo: '110',
            title: 'Receiving',
          ).copyWith(
            payload: {
              'customerCode': 'CR001',
              'customerText': 'Test Cari',
              'documentSerie': 'FMK',
              'documentOrderNo': '1001',
              'activeStep': 'lines',
              'lines': [
                {
                  'stockCode': '001',
                  'lookup': 'Existing product',
                  'dispatchQuantity': '1',
                  'acceptedQuantity': '1',
                },
              ],
            },
          );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CompanyAcceptanceCreateSheet(
              repository: repository,
              ordersRepository: _FakeGivenCompanyOrdersRepository(),
              accessToken: 'token',
              defaultWarehouseNo: '110',
              draft: draft,
              mobileCustomerCatalogRepository:
                  MobileCustomerCatalogLocalRepository(database: database),
              mobileProductCatalogRepository:
                  MobileProductCatalogLocalRepository(database: database),
              onSubmitRequest: (request) async {
                requests.add(request);
                return const CompanyAcceptanceSubmitDecision(
                  closeForm: false,
                  allowRetry: true,
                  message: 'Test sonucu',
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final previousSave = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Kaydet'),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Barkod / stok / urun').first,
        'New product',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
      await tester.pump();
      expect(repository.searchProductsCallCount, 1);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Kaydet'))
            .onPressed,
        isNull,
      );
      previousSave.onPressed!();
      await tester.pump();
      expect(requests, isEmpty);
      repository.result.complete([_buildProduct()]);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Ekle').first);
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Kaydet');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await confirmDocumentSave(tester);
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      expect(requests.single.lines, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hardware Back waits for receiving submit and locked form offers list exit',
    (tester) async {
      final result = Completer<CompanyAcceptanceSubmitDecision>();
      final database = MemoryLocalDatabase();
      final forms = LocalCreateDraftRepository(database: database);
      final draft =
          CreateDraft.empty(
            moduleKey: 'receiving',
            userId: 'u1',
            warehouseNo: '110',
            title: 'Receiving',
          ).copyWith(
            payload: {
              'customerCode': 'CR001',
              'customerText': 'Test Cari',
              'documentSerie': 'FMK',
              'documentOrderNo': '1001',
              'activeStep': 'lines',
              'lines': [
                {
                  'stockCode': '001',
                  'lookup': 'Test Urun',
                  'dispatchQuantity': '1',
                  'acceptedQuantity': '1',
                },
              ],
            },
          );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    openTerminalCreatePage<CompanyAcceptanceCreateRequest>(
                      context: context,
                      title: 'Receiving',
                      builder: (_) => CompanyAcceptanceCreateSheet(
                        repository: _FakeCompanyAcceptancesRepository(),
                        ordersRepository: _FakeGivenCompanyOrdersRepository(),
                        accessToken: 'token',
                        defaultWarehouseNo: '110',
                        mobileCustomerCatalogRepository:
                            MobileCustomerCatalogLocalRepository(
                              database: database,
                            ),
                        mobileProductCatalogRepository:
                            MobileProductCatalogLocalRepository(
                              database: database,
                            ),
                        draft: draft,
                        draftRepository: forms,
                        onSubmitRequest: (_) => result.future,
                      ),
                    ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Kaydet'));
      await confirmDocumentSave(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester
            .widgetList<EditableText>(find.byType(EditableText))
            .any((field) => field.focusNode.hasFocus),
        isFalse,
      );
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(CompanyAcceptanceCreateSheet), findsOneWidget);
      result.complete(
        const CompanyAcceptanceSubmitDecision(
          closeForm: false,
          allowRetry: false,
          message: 'Sonuc kontrol ediliyor. Offline ekrandan takip edin.',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Listeye Don').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Listeye Don'));
      await tester.pumpAndSettle();
      expect(find.byType(CompanyAcceptanceCreateSheet), findsNothing);
      expect(
        (await forms.fetchDrafts(
          moduleKey: 'receiving',
          userId: 'u1',
          warehouseNo: '110',
        )).single.payload['lines'],
        isNotEmpty,
      );
    },
  );
  testWidgets('prefills customer carried from cari lookup', (tester) async {
    const customer = CustomerLookupItem(
      customerCode: 'CR001',
      customerName: 'Tasinan Firma',
      customerTitle: 'Tasinan Firma A.S.',
      customerDisplayName: 'Tasinan Firma',
      taxNumber: '1234567890',
      representativeCode: '',
      representativeName: '',
      invoiceAddressNo: 1,
      shippingAddressNo: 1,
      isLocked: false,
      isClosed: false,
      selectionLabel: 'CR001 - Tasinan Firma | Vergi 1234567890 | Temsilci S01',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompanyAcceptanceCreateSheet(
            repository: _FakeCompanyAcceptancesRepository(),
            ordersRepository: _FakeGivenCompanyOrdersRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileCustomerCatalogRepository:
                MobileCustomerCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
            initialCustomer: customer,
          ),
        ),
      ),
    );

    final customerField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Cari Arama'),
    );
    final customerCodeField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Cari Kodu*'),
    );
    expect(customerField.controller?.text, 'CR001 - Tasinan Firma');
    expect(customerCodeField.controller?.text, 'CR001');
  });

  test('company acceptance result matches the submitted document identity', () {
    final request = CompanyAcceptanceCreateRequest.fromJson(<String, dynamic>{
      'customerCode': '12001970',
      'documentSerie': ' ysl ',
      'documentOrderNo': 13721,
      'lines': <dynamic>[],
    });
    final result = CompanyAcceptanceCreateResult.fromJson(<String, dynamic>{
      'customerCode': '12001970',
      'documentSerie': 'YSL',
      'documentOrderNo': 13721,
      'lines': <dynamic>[],
    });

    expect(result.matchesRequestIdentity(request), isTrue);
  });

  test('company acceptance result rejects a stale document result', () {
    final request = CompanyAcceptanceCreateRequest.fromJson(<String, dynamic>{
      'customerCode': '12001970',
      'documentSerie': 'YSL',
      'documentOrderNo': 13721,
      'lines': <dynamic>[],
    });
    final staleResult =
        CompanyAcceptanceCreateResult.fromJson(<String, dynamic>{
          'customerCode': '12001970',
          'documentSerie': 'SYL',
          'documentOrderNo': 3720,
          'lineCount': 19,
          'lines': <dynamic>[],
        });

    expect(staleResult.matchesRequestIdentity(request), isFalse);
  });

  test('parses e-document document identity for company acceptance', () {
    final prefill =
        CompanyAcceptanceEDespatchPrefill.fromJson(<String, dynamic>{
          'isFound': true,
          'warehouseNo': 110,
          'receivingContext': 'firma-mal-kabulleri',
          'ettn': '3fd0e4f4-87a2-43f2-b5ca-f2a4fd778111',
          'documentSerie': 'IRS2026',
          'documentOrderNo': 1234,
        });

    expect(prefill.documentSerie, 'IRS2026');
    expect(prefill.documentOrderNo, 1234);
  });

  testWidgets('prevents selecting locked and closed customers', (tester) async {
    final repository = _FakeCompanyAcceptancesRepository()
      ..customers = <CustomerLookupItem>[
        _buildCustomer(code: 'K001', name: 'Kilitli Cari', isLocked: true),
        _buildCustomer(code: 'P001', name: 'Kapali Cari', isClosed: true),
        _buildCustomer(code: 'A001', name: 'Aktif Cari'),
      ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompanyAcceptanceCreateSheet(
            repository: repository,
            ordersRepository: _FakeGivenCompanyOrdersRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileCustomerCatalogRepository:
                MobileCustomerCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
          ),
        ),
      ),
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cari Arama'),
      'Cari',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Bul').last);
    await tester.pumpAndSettle();

    final lockedTile = tester.widget<ListTile>(
      find.ancestor(
        of: find.text('K001 - Kilitli Cari'),
        matching: find.byType(ListTile),
      ),
    );
    final closedTile = tester.widget<ListTile>(
      find.ancestor(
        of: find.text('P001 - Kapali Cari'),
        matching: find.byType(ListTile),
      ),
    );
    expect(lockedTile.enabled, isFalse);
    expect(closedTile.enabled, isFalse);
    expect(find.byIcon(Icons.block_rounded), findsNWidgets(2));

    await tester.tap(find.text('A001 - Aktif Cari'));
    await tester.pumpAndSettle();

    final customerCodeField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Cari Kodu*'),
    );
    expect(customerCodeField.controller?.text, 'A001');
  });

  testWidgets('passes pda create screen contract with keyboard inset', (
    tester,
  ) async {
    await expectPdaCreateScreenContract(
      tester,
      buildSubject: () => CompanyAcceptanceCreateSheet(
        repository: _FakeCompanyAcceptancesRepository(),
        ordersRepository: _FakeGivenCompanyOrdersRepository(),
        accessToken: 'token',
        defaultWarehouseNo: '110',
        mobileCustomerCatalogRepository: MobileCustomerCatalogLocalRepository(
          database: MemoryLocalDatabase(),
        ),
        mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
          database: MemoryLocalDatabase(),
        ),
      ),
      prepare: _pickProduct,
      entryRowFinder: find.text('Giris satiri'),
      saveButtonFinder: find.widgetWithText(FilledButton, 'Kaydet'),
      lineItemFinder: find.text('Test Urun'),
    );
  });

  testWidgets(
    'keeps fresh company acceptance row and merges duplicate quantity',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CompanyAcceptanceCreateSheet(
              repository: _FakeCompanyAcceptancesRepository(),
              ordersRepository: _FakeGivenCompanyOrdersRepository(),
              accessToken: 'token',
              defaultWarehouseNo: '110',
              mobileCustomerCatalogRepository:
                  MobileCustomerCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
              mobileProductCatalogRepository:
                  MobileProductCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
            ),
          ),
        ),
      );

      await _pickProduct(tester);

      expect(find.text('Giris satiri'), findsOneWidget);
      expect(find.text('01'), findsOneWidget);
      expect(find.text('Test Urun'), findsOneWidget);
      expect(find.text('015792'), findsOneWidget);
      expect(find.text('KL'), findsOneWidget);

      await _pickProduct(tester);

      expect(find.text('Test Urun'), findsOneWidget);
      expect(find.text('2'), findsNWidgets(2));
    },
  );

  testWidgets(
    'alternate barcode adds dispatch but preserves an explicit zero received quantity',
    (tester) async {
      final repository = _FakeCompanyAcceptancesRepository()
        ..barcodeResolution = buildBarcodeResolutionResult(
          barcode: '5449000000439',
          stockCode: '031720',
        );
      await _pumpCompanyAcceptance(tester, repository);
      await _pickProduct(tester);
      repository.barcodeResolution = buildBarcodeResolutionResult(
        barcode: '5000112664911',
        stockCode: '031720',
      );
      await _selectProductWithoutConfirm(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Fiili Miktar*').first,
        '0',
      );
      await tester.pumpAndSettle();
      await _confirmPendingProduct(tester);
      expect(find.text('Test Urun'), findsOneWidget);
      await tester.tap(find.text('Test Urun'));
      await tester.pumpAndSettle();
      expect(_quantityText(tester, 'Irs. Miktar*'), '2');
      expect(_quantityText(tester, 'Fiili Miktar*'), '1');
    },
  );

  testWidgets(
    'same stock with incompatible units stays separate, with zero policy on both lines',
    (tester) async {
      final repository = _FakeCompanyAcceptancesRepository()
        ..products = [
          _buildProduct(
            operationDecisionCode: 'COMPANY_RECEIVING_ZERO_ACCEPTANCE_REQUIRED',
          ),
        ];
      await _pumpCompanyAcceptance(tester, repository);
      await _pickProduct(tester);
      repository.barcodeResolution = buildBarcodeResolutionResult(
        unitName: 'AD',
      );
      await _selectProductWithoutConfirm(tester);
      expect(_quantityText(tester, 'Fiili Miktar*'), '0');
      await _confirmPendingProduct(tester);
      expect(find.text('Test Urun'), findsNWidgets(2));
    },
  );

  testWidgets('different purchase prices keep separate receipt lines', (
    tester,
  ) async {
    final repository = _FakeCompanyAcceptancesRepository()
      ..products = [_buildProduct(purchasePrice: 35)];
    await _pumpCompanyAcceptance(tester, repository);
    await _pickProduct(tester);
    repository.products = [_buildProduct(purchasePrice: 40)];
    await _pickProduct(tester);
    expect(find.text('Test Urun'), findsNWidgets(2));
  });

  testWidgets('one barcode never combines different stock codes', (
    tester,
  ) async {
    final repository = _FakeCompanyAcceptancesRepository()
      ..barcodeResolution = buildBarcodeResolutionResult(stockCode: '031720');
    await _pumpCompanyAcceptance(tester, repository);
    await _pickProduct(tester);
    repository.barcodeResolution = buildBarcodeResolutionResult(
      stockCode: '031721',
    );
    await _pickProduct(tester);
    expect(find.text('031720'), findsOneWidget);
    expect(find.text('031721'), findsOneWidget);
  });

  testWidgets('starts product name selection from one base unit', (
    tester,
  ) async {
    final repository = _FakeCompanyAcceptancesRepository()
      ..products = <SearchProductLookupItem>[_buildProduct(unitMultiplier: 12)];

    await _pumpCompanyAcceptance(tester, repository);
    await _goToLineStepIfNeeded(tester);

    final lookup = find.widgetWithText(TextFormField, 'Barkod / stok / urun');
    await tester.enterText(lookup.first, 'Test Urun');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
    await tester.pumpAndSettle();

    expect(_quantityText(tester, 'Irs. Miktar*'), '1');
    expect(_quantityText(tester, 'Fiili Miktar*'), '1');
    expect(find.textContaining('Koli 12'), findsOneWidget);
  });

  testWidgets('warehouse filter includes accepted warehouse products', (
    tester,
  ) async {
    final repository = _FakeCompanyAcceptancesRepository()
      ..products = [_buildProduct(procurementType: 'Warehouse')];
    await _pumpCompanyAcceptance(tester, repository);
    await _selectProductWithoutConfirm(tester);
    expect(find.text('DEPO'), findsOneWidget);
    expect(_quantityText(tester, 'Fiili Miktar*'), '1');
    await _confirmPendingProduct(tester);

    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is Icon && widget.semanticLabel == 'Kalemleri filtrele',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Tümü (1)'), findsOneWidget);
    expect(find.text('Fark (0)'), findsOneWidget);
    await tester.tap(find.text('Depo (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Test Urun'), findsOneWidget);
  });

  testWidgets('keeps purchase prices out of the operator product card', (
    tester,
  ) async {
    final repository = _FakeCompanyAcceptancesRepository()
      ..products = <SearchProductLookupItem>[
        _buildProduct(purchasePrice: 100, purchaseGrossPrice: 120),
      ];

    await _pumpCompanyAcceptance(tester, repository);
    await _selectProductWithoutConfirm(tester);

    expect(find.text('Net 100 TL | Brut 120 TL'), findsNothing);
    expect(find.text('125 TL'), findsNothing);

    await _confirmPendingProduct(tester);

    expect(find.text('Net 100 TL | Brut 120 TL'), findsNothing);
    expect(find.text('Test Urun'), findsOneWidget);
  });

  testWidgets('rejects company acceptance quantity above shared maximum', (
    tester,
  ) async {
    final repository = _FakeCompanyAcceptancesRepository()
      ..products = <SearchProductLookupItem>[_buildProduct()];

    await _pumpCompanyAcceptance(tester, repository);
    await _selectProductWithoutConfirm(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Irs. Miktar*'),
      '100001',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Ekle').first);
    await tester.pumpAndSettle();

    expect(find.text('En fazla 100000'), findsOneWidget);
  });

  testWidgets('uses case barcode quantity and step for company acceptance', (
    tester,
  ) async {
    final repository = _FakeCompanyAcceptancesRepository()
      ..barcodeResolution = buildBarcodeResolutionResult(
        barcode: '18690000000012',
        unitName: 'ADET',
        unitMultiplier: 12,
        isCaseBarcode: true,
        matchedUnitsPerCase: 12,
      );

    await _pumpCompanyAcceptance(tester, repository);
    await _goToLineStepIfNeeded(tester);

    final lookup = find.widgetWithText(TextFormField, 'Barkod / stok / urun');
    await tester.enterText(lookup.first, '18690000000012');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
    await tester.pumpAndSettle();

    expect(_quantityText(tester, 'Irs. Miktar*'), '12');
    expect(_quantityText(tester, 'Fiili Miktar*'), '12');
    expect(repository.lastBarcodeRequest?.operationType, 'receiving');
    expect(repository.lastBarcodeRequest?.companyCode, 'CR001');
    expect(repository.lastBarcodeRequest?.isRefund, isFalse);
    expect(repository.lastBarcodeRequest?.screenCode, 'firma-mal-kabulleri');

    await tester.tap(find.byIcon(Icons.add_rounded).first);
    await tester.pump();

    expect(_quantityText(tester, 'Irs. Miktar*'), '24');
    expect(_quantityText(tester, 'Fiili Miktar*'), '24');
  });

  testWidgets(
    'keeps depot product actual quantity zero across repeated scans',
    (tester) async {
      final repository = _FakeCompanyAcceptancesRepository()
        ..barcodeResolution = buildBarcodeResolutionResult(
          operationDecisionCode: 'COMPANY_RECEIVING_ZERO_ACCEPTANCE_REQUIRED',
          operationDecision: 'Depo urunu tam iade edilmelidir.',
        );

      await _pumpCompanyAcceptance(tester, repository);
      await _selectProductWithoutConfirm(tester);

      expect(_quantityText(tester, 'Irs. Miktar*'), '1');
      expect(_quantityText(tester, 'Fiili Miktar*'), '0');

      await _selectProductWithoutConfirm(tester);

      expect(_quantityText(tester, 'Irs. Miktar*'), '2');
      expect(_quantityText(tester, 'Fiili Miktar*'), '0');

      await _confirmPendingProduct(tester);
      await _selectProductWithoutConfirm(tester);
      await _confirmPendingProduct(tester);

      await tester.tap(find.text('Test Urun'));
      await tester.pumpAndSettle();

      expect(_quantityText(tester, 'Irs. Miktar*'), '3');
      expect(_quantityText(tester, 'Fiili Miktar*'), '0');
    },
  );

  testWidgets(
    'a later depot decision locks zero acceptance across pending scans and add',
    (tester) async {
      final repository = _FakeCompanyAcceptancesRepository()
        ..barcodeResolution = buildBarcodeResolutionResult();
      await _pumpCompanyAcceptance(tester, repository);
      await _selectProductWithoutConfirm(tester);
      expect(_quantityText(tester, 'Fiili Miktar*'), '1');

      repository.barcodeResolution = buildBarcodeResolutionResult(
        barcode: '5000112664911',
        operationDecisionCode: 'COMPANY_RECEIVING_ZERO_ACCEPTANCE_REQUIRED',
      );
      await _selectProductWithoutConfirm(tester);
      expect(_quantityText(tester, 'Fiili Miktar*'), '0');

      repository.barcodeResolution = buildBarcodeResolutionResult();
      await _selectProductWithoutConfirm(tester);
      expect(_quantityText(tester, 'Fiili Miktar*'), '0');
      await _confirmPendingProduct(tester);
      await tester.tap(find.text('Test Urun'));
      await tester.pumpAndSettle();
      expect(_quantityText(tester, 'Irs. Miktar*'), '3');
      expect(_quantityText(tester, 'Fiili Miktar*'), '0');
    },
  );

  testWidgets(
    'inherits zero acceptance policy when repeated barcode omits decision code',
    (tester) async {
      final repository = _FakeCompanyAcceptancesRepository()
        ..products = <SearchProductLookupItem>[
          _buildProduct(
            operationDecisionCode: 'COMPANY_RECEIVING_ZERO_ACCEPTANCE_REQUIRED',
            operationDecision: 'Depo urunu tam iade edilmelidir.',
          ),
        ];

      await _pumpCompanyAcceptance(tester, repository);
      await _pickProduct(tester);

      // Keep the same unit as the search result to isolate the decision code.
      repository.barcodeResolution = buildBarcodeResolutionResult(
        unitName: 'KL',
      );
      await _selectProductWithoutConfirm(tester);

      expect(_quantityText(tester, 'Irs. Miktar*'), '1');
      expect(_quantityText(tester, 'Fiili Miktar*'), '0');

      final actualField = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Fiili Miktar*'),
      );
      expect(actualField.enabled, isFalse);

      await _confirmPendingProduct(tester);
      await tester.tap(find.text('Test Urun'));
      await tester.pumpAndSettle();

      expect(_quantityText(tester, 'Irs. Miktar*'), '2');
      expect(_quantityText(tester, 'Fiili Miktar*'), '0');
    },
  );

  testWidgets(
    'does not start product fallback after barcode connection error',
    (tester) async {
      final repository = _FakeCompanyAcceptancesRepository()
        ..barcodeError = const ApiException(
          statusCode: 0,
          title: 'Baglanti Hatasi',
          detail: 'Sunucuya baglanilamadi. Tekrar deneyin.',
        );

      await _pumpCompanyAcceptance(tester, repository);
      await _goToLineStepIfNeeded(tester);

      final lookup = find.widgetWithText(TextFormField, 'Barkod / stok / urun');
      await tester.enterText(lookup.first, '8690000000012');
      await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
      await tester.pumpAndSettle();

      expect(repository.searchProductsCallCount, 0);
      expect(find.textContaining('Sunucuya baglanilamadi'), findsOneWidget);
    },
  );

  testWidgets('uses embedded quantity from variable weight barcode', (
    tester,
  ) async {
    final repository = _FakeCompanyAcceptancesRepository()
      ..barcodeResolution = buildBarcodeResolutionResult(
        barcode: '2700174041103',
        unitName: 'KG',
        isVariableWeightBarcode: true,
        embeddedQuantity: 4.11,
        embeddedQuantityUnit: 'KG',
      );

    await _pumpCompanyAcceptance(tester, repository);
    await _goToLineStepIfNeeded(tester);

    final lookup = find.widgetWithText(TextFormField, 'Barkod / stok / urun');
    await tester.enterText(lookup.first, '2700174041103');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
    await tester.pumpAndSettle();

    expect(_quantityText(tester, 'Irs. Miktar*'), '4,11');
    expect(_quantityText(tester, 'Fiili Miktar*'), '4,11');
  });

  testWidgets('does not add a delisted product to company acceptance', (
    tester,
  ) async {
    final repository = _FakeCompanyAcceptancesRepository()
      ..products = const <SearchProductLookupItem>[
        SearchProductLookupItem(
          warehouseNo: 110,
          barcode: '8690000000099',
          stockCode: 'DLS-99',
          stockName: 'DLS Test Urun',
          price: 0,
          priceTypeCode: 0,
          unitName: 'ADET',
          unitMultiplier: 1,
          secondaryUnitName: '',
          secondaryUnitMultiplier: 0,
          salesBlockCode: null,
          orderBlockCode: null,
          goodsAcceptanceBlockCode: null,
          isSalesBlocked: false,
          isOrderBlocked: false,
          isGoodsAcceptanceBlocked: false,
          productManagerCode: '',
          isDelisted: true,
          delistReason: 'DLS/99',
        ),
      ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompanyAcceptanceCreateSheet(
            repository: repository,
            ordersRepository: _FakeGivenCompanyOrdersRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileCustomerCatalogRepository:
                MobileCustomerCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
          ),
        ),
      ),
    );

    await _goToLineStepIfNeeded(tester);
    final lookupFinder = find.widgetWithText(
      TextFormField,
      'Barkod / stok / urun',
    );
    await tester.enterText(lookupFinder.first, '8690000000099');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
    await tester.pumpAndSettle();

    expect(
      find.textContaining(
        'Bu urun pasif veya DLS durumunda ve listeye eklenemez',
      ),
      findsOneWidget,
    );
    expect(find.text('Satir 1'), findsNothing);
  });

  testWidgets('renders two-step company acceptance flow on terminal width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompanyAcceptanceCreateSheet(
            repository: _FakeCompanyAcceptancesRepository(),
            ordersRepository: _FakeGivenCompanyOrdersRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileCustomerCatalogRepository:
                MobileCustomerCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Belge'), findsWidgets);
    expect(find.text('Kalemler'), findsOneWidget);

    await _goToLineStepIfNeeded(tester);

    expect(find.text('Giris satiri'), findsOneWidget);
    expect(
      find.widgetWithText(TextFormField, 'Barkod / stok / urun'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows document error only below the related field', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompanyAcceptanceCreateSheet(
            repository: _FakeCompanyAcceptancesRepository(),
            ordersRepository: _FakeGivenCompanyOrdersRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileCustomerCatalogRepository:
                MobileCustomerCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
          ),
        ),
      ),
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cari Arama'),
      'Test Cari',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cari Kodu*'),
      'CR001',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Evrak Serisi*'),
      'FMK',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Evrak Sirasi*'),
      '0',
    );
    await tester.pump();

    final nextButton = find.widgetWithText(FilledButton, 'Kalemlere Gec');
    await tester.ensureVisible(nextButton);
    await tester.tap(nextButton);
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Evrak sirasi 1 veya daha buyuk bir sayi olmali'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(TextFormField, 'Barkod / stok / urun').evaluate(),
      isEmpty,
    );
  });

  testWidgets('shows editable dispatch and actual quantities before add', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompanyAcceptanceCreateSheet(
            repository: _FakeCompanyAcceptancesRepository(),
            ordersRepository: _FakeGivenCompanyOrdersRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileCustomerCatalogRepository:
                MobileCustomerCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
          ),
        ),
      ),
    );

    await _selectProductWithoutConfirm(tester);

    expect(find.widgetWithText(TextFormField, 'Irs. Miktar*'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Fiili Miktar*'), findsOneWidget);

    final dispatchField = find.widgetWithText(TextFormField, 'Irs. Miktar*');
    final acceptedField = find.widgetWithText(TextFormField, 'Fiili Miktar*');

    await tester.enterText(dispatchField, '7');
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.widget<TextFormField>(acceptedField).controller?.text, '7');

    await tester.enterText(acceptedField, '5');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(dispatchField, '9');
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.widget<TextFormField>(acceptedField).controller?.text, '5');

    final lookupField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Barkod / stok / urun').first,
    );
    expect(lookupField.controller?.text, isEmpty);
    expect(lookupField.controller?.selection.isCollapsed, isTrue);
  });

  testWidgets(
    'keeps e-document lookup compact when focused on terminal width',
    (tester) async {
      tester.view.physicalSize = const Size(320, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CompanyAcceptanceCreateSheet(
              repository: _FakeCompanyAcceptancesRepository(),
              ordersRepository: _FakeGivenCompanyOrdersRepository(),
              accessToken: 'token',
              defaultWarehouseNo: '110',
              mobileCustomerCatalogRepository:
                  MobileCustomerCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
              mobileProductCatalogRepository:
                  MobileProductCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
            ),
          ),
        ),
      );

      final ettnField = find.widgetWithText(TextFormField, 'ETTN / QR');
      expect(ettnField, findsOneWidget);

      final fieldHeight = tester.getSize(ettnField).height;
      final selectorBottom = tester.getBottomLeft(find.text('Kalemler')).dy;
      expect(tester.getTopLeft(ettnField).dy, greaterThan(selectorBottom));

      await tester.tap(ettnField);
      await tester.pumpAndSettle();
      await tester.enterText(ettnField, '12345678-1234-1234-1234-123456789012');
      await tester.pumpAndSettle();

      expect(tester.getSize(ettnField).height, fieldHeight);
      expect(tester.getTopLeft(ettnField).dy, greaterThan(selectorBottom));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('allows supplier document date before movement date', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final draft =
        CreateDraft.empty(
          moduleKey: 'mal-kabul-islemleri.firma-mal-kabulleri',
          userId: '7',
          warehouseNo: '110',
          title: 'Yeni Firma Mal Kabul',
        ).copyWith(
          payload: <String, dynamic>{
            'customerText': 'Test Cari',
            'customerCode': 'CR001',
            'movementDate': '2026-08-05T00:00:00',
            'documentDate': '2026-08-01T00:00:00',
          },
        );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompanyAcceptanceCreateSheet(
            repository: _FakeCompanyAcceptancesRepository(),
            ordersRepository: _FakeGivenCompanyOrdersRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileCustomerCatalogRepository:
                MobileCustomerCatalogLocalRepository(
                  database: MemoryLocalDatabase(),
                ),
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: MemoryLocalDatabase(),
            ),
            draft: draft,
          ),
        ),
      ),
    );

    await _goToLineStepIfNeeded(tester);

    expect(find.text('Giris satiri'), findsOneWidget);
    expect(
      find.text('Belge tarihi hareket tarihinden sonra olamaz.'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('carries resolved official document fields into create request', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _FakeCompanyAcceptancesRepository()
      ..eDocumentPrefill = _buildEDespatchPrefill();
    CompanyAcceptanceCreateRequest? capturedRequest;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    capturedRequest = await Navigator.of(context)
                        .push<CompanyAcceptanceCreateRequest>(
                          MaterialPageRoute(
                            builder: (_) => Scaffold(
                              body: CompanyAcceptanceCreateSheet(
                                repository: repository,
                                ordersRepository:
                                    _FakeGivenCompanyOrdersRepository(),
                                accessToken: 'token',
                                defaultWarehouseNo: '110',
                                mobileCustomerCatalogRepository:
                                    MobileCustomerCatalogLocalRepository(
                                      database: MemoryLocalDatabase(),
                                    ),
                                mobileProductCatalogRepository:
                                    MobileProductCatalogLocalRepository(
                                      database: MemoryLocalDatabase(),
                                    ),
                              ),
                            ),
                          ),
                        );
                  },
                  child: const Text('Ac'),
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('Ac'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'ETTN / QR'),
      '3fd0e4f4-87a2-43f2-b5ca-f2a4fd778111',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Bul').first);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    await _pickProduct(tester);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Kaydet'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Kaydet'));
    await confirmDocumentSave(tester);
    await tester.pumpAndSettle();

    expect(capturedRequest, isNotNull);
    expect(capturedRequest!.officialDocumentKind, 'e-despatch');
    expect(capturedRequest!.officialDocumentNo, 'ST12026000002395');
    expect(capturedRequest!.officialDocumentDate, DateTime(2026, 4, 20));
    expect(capturedRequest!.documentSerie, 'FMK');
    expect(capturedRequest!.documentOrderNo, 1001);
    expect(
      capturedRequest!.officialDocumentEttn,
      '3fd0e4f4-87a2-43f2-b5ca-f2a4fd778111',
    );
    expect(capturedRequest!.description.length, lessThanOrEqualTo(50));
    expect(
      capturedRequest!.description,
      startsWith('Bu e-irsaliye notu firma mal kabul'),
    );
    expect(capturedRequest!.description, isNot(contains('Ikinci uzun not')));
    expect(capturedRequest!.toJson()['officialDocumentKind'], 'e-despatch');
  });

  testWidgets('autosaves and restores company acceptance draft fields', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = MemoryLocalDatabase();
    final draftRepository = LocalCreateDraftRepository(database: database);
    final draft = CreateDraft.empty(
      moduleKey: 'mal-kabul-islemleri.firma-mal-kabulleri',
      userId: '7',
      warehouseNo: '110',
      title: 'Yeni Firma Mal Kabul',
    );

    Widget buildSheet(CreateDraft currentDraft) {
      return MaterialApp(
        home: Scaffold(
          body: CompanyAcceptanceCreateSheet(
            key: ValueKey(currentDraft.updatedAt.microsecondsSinceEpoch),
            repository: _FakeCompanyAcceptancesRepository(),
            ordersRepository: _FakeGivenCompanyOrdersRepository(),
            accessToken: 'token',
            defaultWarehouseNo: '110',
            mobileCustomerCatalogRepository:
                MobileCustomerCatalogLocalRepository(database: database),
            mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
              database: database,
            ),
            draft: currentDraft,
            draftRepository: draftRepository,
          ),
        ),
      );
    }

    await tester.pumpWidget(buildSheet(draft));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cari Arama'),
      'Test Cari',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cari Kodu*'),
      'CR001',
    );
    await tester.pump(const Duration(milliseconds: 350));

    final immediateDrafts = await draftRepository.fetchDrafts(
      moduleKey: 'mal-kabul-islemleri.firma-mal-kabulleri',
      userId: '7',
      warehouseNo: '110',
    );
    expect(immediateDrafts, hasLength(1));
    expect(immediateDrafts.single.payload['customerText'], 'Test Cari');
    expect(immediateDrafts.single.payload['customerCode'], 'CR001');

    await _pickProduct(tester);
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();

    final savedDrafts = await draftRepository.fetchDrafts(
      moduleKey: 'mal-kabul-islemleri.firma-mal-kabulleri',
      userId: '7',
      warehouseNo: '110',
    );
    expect(savedDrafts, hasLength(1));
    expect(savedDrafts.single.payload['customerText'], 'Test Cari');
    expect(savedDrafts.single.payload['customerCode'], 'CR001');
    final savedClientRequestId = savedDrafts.single.payload['clientRequestId']
        ?.toString();
    expect(savedClientRequestId, isNotNull);
    expect(savedClientRequestId, isNotEmpty);
    final lines = savedDrafts.single.payload['lines'] as List<dynamic>;
    expect(lines, hasLength(1));
    expect((lines.single as Map<String, dynamic>)['stockCode'], '015792');

    await tester.pumpWidget(buildSheet(savedDrafts.single));
    await tester.pump();

    if (find.widgetWithText(TextFormField, 'Cari Arama').evaluate().isEmpty) {
      await tester.tap(find.text('Belge').first);
      await tester.pumpAndSettle();
    }

    final customerField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Cari Arama'),
    );
    final customerCodeField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Cari Kodu*'),
    );
    expect(customerField.controller?.text, 'Test Cari');
    expect(customerCodeField.controller?.text, 'CR001');
    await _goToLineStepIfNeeded(tester);
    expect(find.text('Test Urun'), findsOneWidget);
    expect(find.text('015792'), findsOneWidget);
    expect(find.text('KL'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 900));
    final restoredDrafts = await draftRepository.fetchDrafts(
      moduleKey: 'mal-kabul-islemleri.firma-mal-kabulleri',
      userId: '7',
      warehouseNo: '110',
    );
    expect(
      restoredDrafts.single.payload['clientRequestId'],
      savedClientRequestId,
    );
  });
}

Future<void> _pickProduct(WidgetTester tester) async {
  await _selectProductWithoutConfirm(tester);
  await _confirmPendingProduct(tester);
}

Future<void> _pumpCompanyAcceptance(
  WidgetTester tester,
  _FakeCompanyAcceptancesRepository repository,
) async {
  tester.view.physicalSize = const Size(390, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CompanyAcceptanceCreateSheet(
          repository: repository,
          ordersRepository: _FakeGivenCompanyOrdersRepository(),
          accessToken: 'token',
          defaultWarehouseNo: '110',
          mobileCustomerCatalogRepository: MobileCustomerCatalogLocalRepository(
            database: MemoryLocalDatabase(),
          ),
          mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
            database: MemoryLocalDatabase(),
          ),
        ),
      ),
    ),
  );
}

String? _quantityText(WidgetTester tester, String label) {
  return tester
      .widget<TextFormField>(find.widgetWithText(TextFormField, label))
      .controller
      ?.text;
}

Future<void> _selectProductWithoutConfirm(WidgetTester tester) async {
  await _goToLineStepIfNeeded(tester);

  final lookupFinder = find.widgetWithText(
    TextFormField,
    'Barkod / stok / urun',
  );

  await tester.enterText(lookupFinder.first, '8690000000012');

  final searchButton = find.widgetWithText(FilledButton, 'Urun').first;
  await tester.ensureVisible(searchButton);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
  await tester.pumpAndSettle();

  expect(find.text('Urun Ara'), findsNothing);
}

Future<void> _confirmPendingProduct(WidgetTester tester) async {
  final addButton = find.widgetWithText(FilledButton, 'Ekle').first;
  await tester.ensureVisible(addButton);
  await tester.pumpAndSettle();
  await tester.tap(addButton);
  await tester.pumpAndSettle();
}

Future<void> _goToLineStepIfNeeded(WidgetTester tester) async {
  if (find
      .widgetWithText(TextFormField, 'Barkod / stok / urun')
      .evaluate()
      .isNotEmpty) {
    return;
  }

  final customerField = find.widgetWithText(TextFormField, 'Cari Arama');
  if (customerField.evaluate().isNotEmpty) {
    final widget = tester.widget<TextFormField>(customerField.first);
    if ((widget.controller?.text.trim() ?? '').isEmpty) {
      await tester.enterText(customerField.first, 'Test Cari');
    }
  }

  final customerCodeField = find.widgetWithText(TextFormField, 'Cari Kodu*');
  if (customerCodeField.evaluate().isNotEmpty) {
    final widget = tester.widget<TextFormField>(customerCodeField.first);
    if ((widget.controller?.text.trim() ?? '').isEmpty) {
      await tester.enterText(customerCodeField.first, 'CR001');
    }
  }

  final documentSerieField = find.widgetWithText(
    TextFormField,
    'Evrak Serisi*',
  );
  if (documentSerieField.evaluate().isNotEmpty) {
    final widget = tester.widget<TextFormField>(documentSerieField.first);
    if ((widget.controller?.text.trim() ?? '').isEmpty) {
      await tester.enterText(documentSerieField.first, 'FMK');
    }
  }

  final documentOrderNoField = find.widgetWithText(
    TextFormField,
    'Evrak Sirasi*',
  );
  if (documentOrderNoField.evaluate().isNotEmpty) {
    final widget = tester.widget<TextFormField>(documentOrderNoField.first);
    if ((widget.controller?.text.trim() ?? '').isEmpty) {
      await tester.enterText(documentOrderNoField.first, '1001');
    }
  }

  await tester.pump();
  final nextButton = find.widgetWithText(FilledButton, 'Kalemlere Gec');
  await tester.ensureVisible(nextButton);
  await tester.pumpAndSettle();
  await tester.tap(nextButton);
  await tester.pumpAndSettle();
}

CustomerLookupItem _buildCustomer({
  required String code,
  required String name,
  bool isLocked = false,
  bool isClosed = false,
}) {
  return CustomerLookupItem(
    customerCode: code,
    customerName: name,
    customerTitle: name,
    customerDisplayName: name,
    taxNumber: '',
    representativeCode: '',
    representativeName: '',
    invoiceAddressNo: 0,
    shippingAddressNo: 0,
    isLocked: isLocked,
    isClosed: isClosed,
  );
}

SearchProductLookupItem _buildProduct({
  String procurementType = '',
  double unitMultiplier = 1,
  double purchasePrice = 0,
  double purchaseGrossPrice = 0,
  String operationDecisionCode = '',
  String operationDecision = '',
}) {
  return SearchProductLookupItem(
    warehouseNo: 110,
    barcode: '8690000000012',
    stockCode: '015792',
    stockName: 'Test Urun',
    procurementType: procurementType,
    price: 125,
    priceTypeCode: 0,
    purchasePrice: purchasePrice,
    purchaseGrossPrice: purchaseGrossPrice,
    unitName: 'KL',
    unitMultiplier: unitMultiplier,
    secondaryUnitName: unitMultiplier > 1 ? 'KOLI' : '',
    secondaryUnitMultiplier: unitMultiplier,
    salesBlockCode: null,
    orderBlockCode: null,
    goodsAcceptanceBlockCode: null,
    isSalesBlocked: false,
    isOrderBlocked: false,
    isGoodsAcceptanceBlocked: false,
    productManagerCode: '',
    operationDecisionCode: operationDecisionCode,
    operationDecision: operationDecision,
  );
}

class _SlowCompanyAcceptancesRepository
    extends _FakeCompanyAcceptancesRepository {
  final result = Completer<List<SearchProductLookupItem>>();

  @override
  Future<List<SearchProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String query,
    String? customerCode,
    bool includeDelisted = true,
  }) {
    searchProductsCallCount++;
    return result.future;
  }
}

class _FakeCompanyAcceptancesRepository
    implements CompanyAcceptancesRepository {
  CompanyAcceptanceEDespatchPrefill? eDocumentPrefill;
  List<CustomerLookupItem> customers = const <CustomerLookupItem>[];
  List<SearchProductLookupItem>? products;
  BarcodeResolutionResult? barcodeResolution;
  BarcodeResolutionRequest? lastBarcodeRequest;
  ApiException? barcodeError;
  int searchProductsCallCount = 0;

  @override
  Future<CompanyAcceptanceCreateResult> createAcceptance({
    required String accessToken,
    required CompanyAcceptanceCreateRequest request,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<CompanyMovementDetail> fetchAcceptanceDetail({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required String warehouseNo,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<CompanyMovementListItem>> fetchAcceptances({
    required String accessToken,
    required CompanyMovementListFilter filter,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<CompanyAcceptanceOfflineSyncStatus> fetchOfflineSyncStatus({
    required String accessToken,
    required String clientRequestId,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<CompanyAcceptanceEDespatchPrefill> resolveEDespatchByEttn({
    required String accessToken,
    required String warehouseNo,
    required String ettn,
  }) {
    final prefill = eDocumentPrefill;
    if (prefill == null) {
      throw UnimplementedError();
    }

    return Future<CompanyAcceptanceEDespatchPrefill>.value(prefill);
  }

  @override
  Future<List<CustomerLookupItem>> searchCustomers({
    required String accessToken,
    required String query,
  }) async {
    return customers;
  }

  @override
  Future<List<SearchProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String query,
    String? customerCode,
    bool includeDelisted = true,
  }) async {
    searchProductsCallCount += 1;
    return products ??
        const <SearchProductLookupItem>[
          SearchProductLookupItem(
            warehouseNo: 110,
            barcode: '8690000000012',
            stockCode: '015792',
            stockName: 'Test Urun',
            price: 125,
            priceTypeCode: 0,
            unitName: 'KL',
            unitMultiplier: 2,
            secondaryUnitName: '',
            secondaryUnitMultiplier: 0,
            salesBlockCode: null,
            orderBlockCode: null,
            goodsAcceptanceBlockCode: null,
            isSalesBlocked: false,
            isOrderBlocked: false,
            isGoodsAcceptanceBlocked: false,
            productManagerCode: '',
          ),
        ];
  }

  @override
  Future<BarcodeResolutionResult> resolveBarcode({
    required String accessToken,
    required BarcodeResolutionRequest request,
  }) async {
    lastBarcodeRequest = request;
    final error = barcodeError;
    if (error != null) {
      throw error;
    }
    final resolution = barcodeResolution;
    if (resolution != null) {
      return resolution;
    }
    if (products != null) {
      throw const ApiException(statusCode: 404, title: 'Bulunamadi');
    }
    return buildBarcodeResolutionResult(
      barcode: request.barcode,
      unitName: 'KL',
      unitMultiplier: 2,
      operationType: request.operationType ?? '',
      screenCode: request.screenCode ?? '',
    );
  }
}

CompanyAcceptanceEDespatchPrefill _buildEDespatchPrefill() {
  return CompanyAcceptanceEDespatchPrefill(
    isFound: true,
    warehouseNo: 110,
    receivingContext: 'firma-mal-kabulleri',
    ettn: '3fd0e4f4-87a2-43f2-b5ca-f2a4fd778111',
    sourceDocumentKind: 'e-despatch',
    sourceDocumentLabel: 'E-Irsaliye',
    sourceDocumentNumber: 'ST12026000002395',
    documentSerie: 'FMK',
    documentOrderNo: 1001,
    despatchNumber: 'ST12026000002395',
    issueDate: DateTime(2026, 4, 20),
    actualDespatchDate: DateTime(2026, 4, 20),
    profileId: '',
    despatchAdviceTypeCode: 'SEVK',
    invoiceNumber: '',
    invoiceDate: null,
    invoiceTotal: null,
    taxExclusiveAmount: null,
    taxTotal: null,
    currencyCode: '',
    despatchReferences: const <String>[],
    warnings: const <String>[],
    notes: const <String>[
      'Bu e-irsaliye notu firma mal kabul aciklamasini gereksiz uzatmamali ve limit icinde kalmali.',
      'Ikinci uzun not da aciklamayi sisirmemeli.',
    ],
    sender: const CompanyAcceptanceEDespatchParty(
      title: 'ORNEK TEDARIKCI A.S.',
      taxNoOrTckn: '1234567890',
      alias: '',
      city: '',
    ),
    receiver: const CompanyAcceptanceEDespatchParty(
      title: 'FURPA KESTEL 1',
      taxNoOrTckn: '0987654321',
      alias: '',
      city: '',
    ),
    primaryCustomerSuggestion: const CompanyAcceptanceCustomerSuggestion(
      customerCode: 'CR001',
      customerName: 'Test Cari',
      taxNoOrTckn: '1234567890',
      matchReason: 'vkn-tckn',
      isPrimarySuggestion: true,
    ),
    totalLineCount: 1,
    matchedLineCount: 1,
    unmatchedLineCount: 0,
    suggestedCustomers: const <CompanyAcceptanceCustomerSuggestion>[],
    lines: const <CompanyAcceptanceEDespatchLine>[],
  );
}

class _FakeGivenCompanyOrdersRepository
    implements GivenCompanyOrdersRepository {
  @override
  bool get supportsCreate => true;

  @override
  Future<CompanyOrderCreateResult> createOrder({
    required String accessToken,
    required CompanyOrderCreateRequest request,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<CompanyOrderDetail> fetchOrderDetail({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required String warehouseNo,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<CompanyOrderListItem>> fetchOrders({
    required String accessToken,
    required CompanyOrderListFilter filter,
  }) async {
    return const <CompanyOrderListItem>[];
  }

  @override
  Future<List<CustomerLookupItem>> searchCustomers({
    required String accessToken,
    required String query,
  }) async {
    return const <CustomerLookupItem>[];
  }

  @override
  Future<List<CompanyOrderProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String customerCode,
    required String query,
    bool includeDelisted = true,
  }) async {
    return const <CompanyOrderProductLookupItem>[];
  }

  @override
  Future<List<CompanyOrderProductLookupItem>> fetchCustomerProducts({
    required String accessToken,
    required String warehouseNo,
    required String customerCode,
    String? search,
    int take = 500,
  }) async {
    return const <CompanyOrderProductLookupItem>[];
  }
}
