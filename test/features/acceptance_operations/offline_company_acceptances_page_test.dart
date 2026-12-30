import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/data/company_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/data/models/company_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/offline_company_acceptances/data/models/offline_company_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/offline_company_acceptances/data/offline_company_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/offline_company_acceptances/presentation/views/offline_company_acceptances_page.dart';
import 'package:furpa_merkez_terminal/features/company_movements/shared/data/models/company_movement_models.dart';
import 'package:furpa_merkez_terminal/features/order_operations/given_company_orders/data/given_company_orders_repository.dart';
import 'package:furpa_merkez_terminal/features/order_operations/given_company_orders/data/models/given_company_order_models.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/inventory_counts/data/inventory_counts_repository.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/inventory_counts/data/models/inventory_count_models.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/offline_inventory_counts/data/models/offline_inventory_count_models.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/offline_inventory_counts/data/offline_inventory_counts_repository.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_customer_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_product_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/offline_record_status.dart';
import 'package:furpa_merkez_terminal/shared/offline/offline_sync_service.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';

import '../../support/memory_local_database.dart';
import '../../support/pda_create_screen_contract.dart';

void main() {
  testWidgets(
    'offline save waits for the last product lookup before building the queue record',
    (tester) async {
      tester.view.physicalSize = const Size(320, 533);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = MemoryLocalDatabase();
      final forms = LocalCreateDraftRepository(database: database);
      final queue = _FakeOfflineCompanyAcceptancesRepository();
      final remote = _SlowCompanyAcceptancesRepository();
      await forms.saveDraft(
        CreateDraft.empty(
          moduleKey: 'offline.mal-kabul-islemleri.firma-mal-kabulleri',
          userId: 'u1',
          warehouseNo: '110',
          title: 'Lookup regression',
        ).copyWith(
          payload: {
            'clientRequestId': 'lookup-regression',
            'customerCode': 'CR-001',
            'documentSerie': 'FMK',
            'documentOrderNo': '1001',
            'step': 'lines',
            'lines': [
              <String, dynamic>{},
              {
                'stockCode': '001',
                'stockName': 'Existing product',
                'dispatchQuantity': '2',
                'acceptedQuantity': '2',
              },
            ],
          },
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflineCompanyAcceptancesPage(
              offlineRepository: queue,
              onlineRepository: remote,
              ordersRepository: _FakeGivenCompanyOrdersRepository(),
              accessToken: 'token',
              offlineSyncService: OfflineSyncService(
                inventoryRepository: _FakeInventoryCountsRepository(),
                companyAcceptanceRepository: remote,
                offlineInventoryRepository:
                    _FakeOfflineInventoryCountsRepository(),
                offlineCompanyAcceptanceRepository: queue,
              ),
              mobileCustomerCatalogRepository:
                  MobileCustomerCatalogLocalRepository(database: database),
              mobileProductCatalogRepository:
                  MobileProductCatalogLocalRepository(database: database),
              currentUserId: 'u1',
              defaultWarehouseNo: '110',
              userWarehouseName: 'TEST',
              draftRepository: forms,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.add_task_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Devam Et'));
      await tester.pumpAndSettle();
      final input = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Barkod / stok / urun',
      );
      await tester.enterText(input, '8690000000001');
      await tester.tap(find.widgetWithText(FilledButton, 'Urun'));
      await tester.pump();
      expect(remote.productSearchCount, 1);
      // A direct callback also has to be rejected, even if it bypasses hit testing.
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Cihaza Kaydet'),
          )
          .onPressed!();
      await tester.pump();
      expect(queue.drafts, isEmpty);
      expect(find.text('Cihaza Kaydet'), findsOneWidget);
      remote.result.complete([
        SearchProductLookupItem.fromJson({
          'stockCode': '002',
          'stockName': 'Last scanned product',
          'barcode': '8690000000001',
          'unitName': 'ADET',
        }),
      ]);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Ekle'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Cihaza Kaydet');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await confirmDocumentSave(tester);
      await tester.pumpAndSettle();
      expect(queue.drafts, hasLength(1));
      expect(
        queue.drafts.single.lines.map((line) => line.stockCode),
        containsAll(['001', '002']),
      );
      expect(queue.drafts.single.id, 'lookup-regression');
      expect(tester.takeException(), isNull);
    },
  );

  for (final step in ['document', 'lines']) {
    for (final scenario in [
      (name: 'default dates', movement: null, document: null, valid: true),
      (
        name: 'same day microseconds',
        movement: DateTime(2026, 12, 22, 10),
        document: DateTime(2026, 12, 22, 10, 0, 0, 0, 1),
        valid: true,
      ),
      (
        name: 'same day midnight and afternoon',
        movement: DateTime(2026, 12, 22),
        document: DateTime(2026, 12, 22, 15),
        valid: true,
      ),
      (
        name: 'previous document day',
        movement: DateTime(2026, 12, 22),
        document: DateTime(2026, 12, 21, 23, 59),
        valid: true,
      ),
      (
        name: 'next document day',
        movement: DateTime(2026, 12, 22, 23, 59),
        document: DateTime(2026, 12, 23),
        valid: false,
      ),
    ]) {
      testWidgets('offline dates: ${scenario.name}, resume $step', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 533);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final database = MemoryLocalDatabase();
        final forms = LocalCreateDraftRepository(database: database);
        final queue = _FakeOfflineCompanyAcceptancesRepository();
        final remote = _FakeCompanyAcceptancesRepository();
        await forms.saveDraft(
          CreateDraft.empty(
            moduleKey: 'offline.mal-kabul-islemleri.firma-mal-kabulleri',
            userId: 'u1',
            warehouseNo: '110',
            title: 'Date regression',
          ).copyWith(
            payload: {
              'clientRequestId': 'date-regression-request',
              'customerCode': 'CR-001',
              'documentSerie': 'FMK',
              'documentOrderNo': '1001',
              'step': step,
              if (scenario.movement != null)
                'movementDate': scenario.movement!.toIso8601String(),
              if (scenario.document != null)
                'documentDate': scenario.document!.toIso8601String(),
              'lines': [
                <String, dynamic>{},
                {
                  'stockCode': '001',
                  'stockName': 'Test Urunu',
                  'dispatchQuantity': '2',
                  'acceptedQuantity': '2',
                },
              ],
            },
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: OfflineCompanyAcceptancesPage(
                useLocalCatalog: true,
                offlineRepository: queue,
                onlineRepository: remote,
                ordersRepository: _FakeGivenCompanyOrdersRepository(),
                accessToken: 'token',
                offlineSyncService: OfflineSyncService(
                  inventoryRepository: _FakeInventoryCountsRepository(),
                  companyAcceptanceRepository: remote,
                  offlineInventoryRepository:
                      _FakeOfflineInventoryCountsRepository(),
                  offlineCompanyAcceptanceRepository: queue,
                ),
                mobileCustomerCatalogRepository:
                    MobileCustomerCatalogLocalRepository(database: database),
                mobileProductCatalogRepository:
                    MobileProductCatalogLocalRepository(database: database),
                currentUserId: 'u1',
                defaultWarehouseNo: '110',
                userWarehouseName: 'TEST',
                draftRepository: forms,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.add_task_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Devam Et'));
        await tester.pumpAndSettle();
        if (step == 'document') {
          final next = find.widgetWithText(FilledButton, 'Kalemlere Gec');
          await tester.ensureVisible(next);
          await tester.tap(next);
          await tester.pumpAndSettle();
        }
        if (step == 'lines' || scenario.valid) {
          final save = find.widgetWithText(FilledButton, 'Cihaza Kaydet');
          await tester.ensureVisible(save);
          await tester.tap(save);
          if (scenario.valid) await confirmDocumentSave(tester);
          await tester.pumpAndSettle();
        }
        if (scenario.valid) {
          expect(queue.drafts, hasLength(1));
          final saved = queue.drafts.single;
          expect(saved.id, 'date-regression-request');
          expect(
            saved.documentDate,
            DateUtils.dateOnly(scenario.document ?? DateTime.now()),
          );
          expect(
            saved.movementDate,
            DateUtils.dateOnly(scenario.movement ?? DateTime.now()),
          );
          expect(saved.lines.single.acceptedQuantity, 2);
        } else {
          expect(queue.drafts, isEmpty);
          expect(
            find.text('Belge tarihi hareket tarihinden sonra olamaz.'),
            findsWidgets,
          );
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'result identity review permits status GET but not POST or local deletion',
    (tester) async {
      final queue = _FakeOfflineCompanyAcceptancesRepository();
      queue.drafts.add(
        OfflineCompanyAcceptanceDraft.fromCreateRequest(
          _buildCompanyAcceptanceRequest(),
          userId: 'u1',
          warehouseNo: '110',
          customerDisplayName: 'Test Cari',
          createdAt: DateTime.now(),
          status: OfflineRecordStatus.failed,
          lastSyncAttemptAt: DateTime.now(),
          hasBeenSubmitted: true,
          retryable: false,
          errorCode: 'LOCAL_CREATE_RESULT_MISMATCH',
          lastError: 'Sonuc bu belgeyle eslesmedi.',
        ),
      );
      final remote = _ResultReviewRepository();
      final database = MemoryLocalDatabase();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflineCompanyAcceptancesPage(
              offlineRepository: queue,
              onlineRepository: remote,
              ordersRepository: _FakeGivenCompanyOrdersRepository(),
              accessToken: 'token',
              offlineSyncService: OfflineSyncService(
                inventoryRepository: _FakeInventoryCountsRepository(),
                companyAcceptanceRepository: remote,
                offlineInventoryRepository:
                    _FakeOfflineInventoryCountsRepository(),
                offlineCompanyAcceptanceRepository: queue,
              ),
              mobileCustomerCatalogRepository:
                  MobileCustomerCatalogLocalRepository(database: database),
              mobileProductCatalogRepository:
                  MobileProductCatalogLocalRepository(database: database),
              currentUserId: 'u1',
              defaultWarehouseNo: '110',
              userWarehouseName: 'TEST',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(remote.statusCalls, 0);
      expect(find.text('Yerel Taslagi Sil'), findsNothing);
      expect(find.text('Kaydet'), findsNothing);
      expect(find.text('Inceleme Bilgisini Kopyala'), findsOneWidget);
      await tester.ensureVisible(find.text('Sonucu Kontrol Et'));
      await tester.tap(find.text('Sonucu Kontrol Et'));
      await tester.pumpAndSettle();
      expect(remote.statusCalls, 1);
      expect(remote.createCalls, 0);
      expect(queue.drafts, isEmpty);
    },
  );
  for (final scenario in [
    (size: const Size(320, 533), zeroRequired: true, localOnly: false),
    (size: const Size(360, 640), zeroRequired: true, localOnly: false),
    (size: const Size(320, 533), zeroRequired: false, localOnly: false),
    (size: const Size(320, 533), zeroRequired: false, localOnly: true),
  ]) {
    final size = scenario.size;
    testWidgets(
      'offline zero acceptance (required=${scenario.zeroRequired}, local=${scenario.localOnly}), resume and queue save on $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final database = MemoryLocalDatabase();
        final forms = LocalCreateDraftRepository(database: database);
        final queue = _FakeOfflineCompanyAcceptancesRepository();
        final product = SearchProductLookupItem.fromJson({
          'stockCode': '001',
          'stockName': 'Depo Test Urunu',
          'barcode': '8690000000012',
          'procurementType': scenario.zeroRequired ? '' : 'Mixed',
          'unitName': 'ADET',
          'unitMultiplier': 12,
          'matchedUnitMultiplier': 1,
          'operationDecisionCode': scenario.zeroRequired
              ? 'COMPANY_RECEIVING_ZERO_ACCEPTANCE_REQUIRED'
              : '',
        });
        final remote = _FakeCompanyAcceptancesRepository()
          ..products = [product];
        if (scenario.localOnly) {
          await MobileProductCatalogLocalRepository(
            database: database,
          ).applyCatalogDelta(
            warehouseNo: 110,
            items: [
              MobileProductCatalogItem.fromJson({
                ...product.toJson(),
                'warehouseNo': 110,
              }),
            ],
            deletedBarcodes: [],
          );
          await MobileCustomerCatalogLocalRepository(
            database: database,
          ).replaceCatalog(
            items: [
              MobileCustomerCatalogItem.fromJson({
                'customerCode': 'CR-001',
                'customerName': 'Test Cari',
                'customerDisplayName': 'Test Cari',
              }),
            ],
            deletedCustomerCodes: [],
            metadata: MobileCustomerCatalogMetadata(
              syncToken: 'local',
              generatedAt: DateTime.now(),
              lastCompletedAt: DateTime.now(),
              itemCount: 1,
            ),
          );
        }
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: OfflineCompanyAcceptancesPage(
                useLocalCatalog: scenario.localOnly,
                offlineRepository: queue,
                onlineRepository: remote,
                ordersRepository: _FakeGivenCompanyOrdersRepository(),
                accessToken: 'token',
                offlineSyncService: OfflineSyncService(
                  inventoryRepository: _FakeInventoryCountsRepository(),
                  companyAcceptanceRepository: remote,
                  offlineInventoryRepository:
                      _FakeOfflineInventoryCountsRepository(),
                  offlineCompanyAcceptanceRepository: queue,
                ),
                mobileCustomerCatalogRepository:
                    MobileCustomerCatalogLocalRepository(database: database),
                mobileProductCatalogRepository:
                    MobileProductCatalogLocalRepository(database: database),
                currentUserId: 'u1',
                defaultWarehouseNo: '110',
                userWarehouseName: 'TEST',
                draftRepository: forms,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _openOfflineCompanyAcceptanceLines(
          tester,
          pickLocalCustomer: scenario.localOnly,
        );
        Future<void> scan() async {
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Barkod / stok / urun').first,
            '8690000000012',
          );
          await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
          await tester.pumpAndSettle();
        }

        Future<void> add() async {
          final button = find.widgetWithText(FilledButton, 'Ekle').first;
          await tester.ensureVisible(button);
          await tester.tap(button);
          await tester.pumpAndSettle();
        }

        await scan();
        await scan();
        var entry = tester.widget<ProductDraftEntryPanel>(
          find.byType(ProductDraftEntryPanel),
        );
        expect(entry.quantityController.text, '2');
        if (!scenario.zeroRequired) {
          entry.secondaryQuantityController!.text = '0';
        }
        expect(entry.secondaryQuantityController!.text, '0');
        expect(entry.secondaryQuantityEnabled, !scenario.zeroRequired);
        await add();
        // A later lookup can omit the decision: the existing row's policy wins.
        remote.products = [
          SearchProductLookupItem.fromJson({
            ...product.toJson(),
            'operationDecisionCode': '',
          }),
        ];
        await scan();
        entry = tester.widget<ProductDraftEntryPanel>(
          find.byType(ProductDraftEntryPanel),
        );
        if (!scenario.zeroRequired) {
          entry.secondaryQuantityController!.text = '0';
        }
        expect(entry.secondaryQuantityController!.text, '0');
        await add();
        expect(queue.drafts, isEmpty);
        if (!scenario.localOnly) {
          await tester.tap(
            find.byWidgetPredicate(
              (widget) =>
                  widget is Icon &&
                  widget.semanticLabel == 'Kalemleri filtrele',
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Depo (1)'), findsOneWidget);
          await tester.tap(find.text('Tümü (1)'));
          await tester.pumpAndSettle();
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        const module = 'offline.mal-kabul-islemleri.firma-mal-kabulleri';
        final saved = (await forms.fetchDrafts(
          moduleKey: module,
          userId: 'u1',
          warehouseNo: '110',
        )).single;
        final rows = (saved.payload['lines'] as List)
            .where((row) => row['stockCode'] == '001')
            .toList();
        expect(rows, hasLength(1));
        expect(rows.single['dispatchQuantity'], '3');
        expect(rows.single['acceptedQuantity'], '0');
        final id = saved.payload['clientRequestId'];
        await tester.tap(find.byIcon(Icons.add_task_rounded));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Devam Et'));
        expect(find.text('Devam Et').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Devam Et'));
        await tester.pumpAndSettle();
        final save = find.widgetWithText(FilledButton, 'Cihaza Kaydet');
        await tester.ensureVisible(save);
        await tester.tap(save);
        await confirmDocumentSave(tester);
        await tester.pumpAndSettle();
        expect(queue.drafts.single.id, id);
        expect(queue.drafts.single.lines.single.acceptedQuantity, 0);
        expect(queue.drafts.single.lines.single.dispatchQuantity, 3);
        expect(
          queue.drafts.single.autoCreateReturnForPartialAcceptance,
          isTrue,
        );
        expect(
          await forms.fetchDrafts(
            moduleKey: module,
            userId: 'u1',
            warehouseNo: '110',
          ),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
        if (scenario.localOnly) {
          expect(remote.productSearchCount, 0);
          expect(remote.customerSearchCount, 0);
        }
      },
    );
  }
  testWidgets('removes persisted document identity conflicts on load', (
    tester,
  ) async {
    final offlineRepository = _FakeOfflineCompanyAcceptancesRepository();
    offlineRepository.drafts.add(
      OfflineCompanyAcceptanceDraft.fromCreateRequest(
        _buildCompanyAcceptanceRequest(),
        userId: 'u1',
        warehouseNo: '110',
        customerDisplayName: 'Test Cari',
        createdAt: DateTime(2026, 10, 19, 15, 28),
        status: OfflineRecordStatus.failed,
        lastSyncAttemptAt: DateTime(2026, 10, 23, 14, 43),
        lastError: 'Bu belge seri ve sira numarasi Mikroda zaten kullaniliyor.',
        hasBeenSubmitted: true,
        operationCode: 'company-acceptance-create',
        errorCode: 'MIKRO_DOCUMENT_IDENTITY_CONFLICT',
        retryable: false,
        correlationId: 'identity-conflict-support-code',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: OfflineCompanyAcceptancesPage(
          offlineRepository: offlineRepository,
          onlineRepository: _FakeCompanyAcceptancesRepository(),
          ordersRepository: _FakeGivenCompanyOrdersRepository(),
          accessToken: 'token',
          offlineSyncService: OfflineSyncService(
            inventoryRepository: _FakeInventoryCountsRepository(),
            companyAcceptanceRepository: _FakeCompanyAcceptancesRepository(),
            offlineInventoryRepository: _FakeOfflineInventoryCountsRepository(),
            offlineCompanyAcceptanceRepository: offlineRepository,
          ),
          mobileCustomerCatalogRepository: MobileCustomerCatalogLocalRepository(
            database: MemoryLocalDatabase(),
          ),
          mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
            database: MemoryLocalDatabase(),
          ),
          currentUserId: 'u1',
          defaultWarehouseNo: '110',
          userWarehouseName: 'TEST DEPO',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(offlineRepository.drafts, isEmpty);
    expect(find.text('Destek gerekli'), findsNothing);
    expect(find.text('Yerel Taslagi Sil'), findsNothing);
  });

  testWidgets('does not expose a recheck loop for definitive failure', (
    tester,
  ) async {
    final offlineRepository = _FakeOfflineCompanyAcceptancesRepository();
    offlineRepository.drafts.add(
      OfflineCompanyAcceptanceDraft.fromCreateRequest(
        CompanyAcceptanceCreateRequest(
          clientRequestId: 'support-request-1',
          customerCode: 'CR-001',
          movementDate: DateTime(2026, 10, 16),
          documentDate: DateTime(2026, 10, 16),
          documentSerie: 'ERS',
          documentOrderNo: 5530,
          deliverer: '',
          receiver: '',
          description: '',
          allowOrderOverReceiving: false,
          lines: const <CompanyAcceptanceCreateLine>[
            CompanyAcceptanceCreateLine(
              stockCode: '030841',
              dispatchQuantity: 10,
              acceptedQuantity: 10,
              unitPrice: 0,
              unitPointer: 1,
              lastConsumingDate: null,
              orderGuid: null,
              description: '',
              partyCode: '',
              lotNo: 0,
              projectCode: '',
              customerResponsibilityCenter: '',
              productResponsibilityCenter: '',
            ),
          ],
        ),
        userId: 'u1',
        warehouseNo: '110',
        customerDisplayName: 'Test Cari',
        createdAt: DateTime(2026, 10, 16, 10, 45),
        status: OfflineRecordStatus.failed,
        lastSyncAttemptAt: DateTime(2026, 10, 16, 12, 52),
        lastError:
            'Bu belge tekrar gonderilmemeli; yetkili incelemesi gerekli.',
        hasBeenSubmitted: true,
        operationCode: 'company-acceptance-create',
        errorCode: 'MIKRO_DOCUMENT_CONTENT_MISMATCH',
        retryable: false,
        correlationId: 'support-code-1',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: OfflineCompanyAcceptancesPage(
          offlineRepository: offlineRepository,
          onlineRepository: _FakeCompanyAcceptancesRepository(),
          ordersRepository: _FakeGivenCompanyOrdersRepository(),
          accessToken: 'token',
          offlineSyncService: OfflineSyncService(
            inventoryRepository: _FakeInventoryCountsRepository(),
            companyAcceptanceRepository: _FakeCompanyAcceptancesRepository(),
            offlineInventoryRepository: _FakeOfflineInventoryCountsRepository(),
            offlineCompanyAcceptanceRepository: offlineRepository,
          ),
          mobileCustomerCatalogRepository: MobileCustomerCatalogLocalRepository(
            database: MemoryLocalDatabase(),
          ),
          mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
            database: MemoryLocalDatabase(),
          ),
          currentUserId: 'u1',
          defaultWarehouseNo: '110',
          userWarehouseName: 'TEST DEPO',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Kaydedilemedi'), findsWidgets);
    expect(
      find.textContaining('Bu evrak guvenlik nedeniyle yeniden gonderilmedi.'),
      findsOneWidget,
    );
    final deleteButton = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Yerel Taslagi Sil'),
    );
    expect(deleteButton.onPressed, isNotNull);
    expect(find.text('Durumu Kontrol Et'), findsNothing);
    expect(find.text('Mikro Kaydini Dogrula'), findsNothing);
  });

  testWidgets(
    'similar receipt requires explicit confirmation after offline cancel',
    (tester) async {
      final local = _FakeOfflineCompanyAcceptancesRepository();
      final remote = _SimilarReceiptRepository();
      final request = _buildCompanyAcceptanceRequest();
      local.drafts.add(
        OfflineCompanyAcceptanceDraft.fromCreateRequest(
          request,
          userId: 'u1',
          warehouseNo: '110',
          customerDisplayName: 'Test Cari',
          createdAt: DateTime(2026, 10, 20),
          status: OfflineRecordStatus.pending,
          lastSyncAttemptAt: null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflineCompanyAcceptancesPage(
              offlineRepository: local,
              onlineRepository: remote,
              ordersRepository: _FakeGivenCompanyOrdersRepository(),
              accessToken: 'token',
              offlineSyncService: OfflineSyncService(
                inventoryRepository: _FakeInventoryCountsRepository(),
                companyAcceptanceRepository: remote,
                offlineInventoryRepository:
                    _FakeOfflineInventoryCountsRepository(),
                offlineCompanyAcceptanceRepository: local,
              ),
              mobileCustomerCatalogRepository:
                  MobileCustomerCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
              mobileProductCatalogRepository:
                  MobileProductCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
              currentUserId: 'u1',
              defaultWarehouseNo: '110',
              userWarehouseName: 'TEST DEPO',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> send() async {
        final button = find.text('Sunucuya Gonder');
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining('Önceki belge F53.6005'),
          ),
          findsOneWidget,
        );
        expect(local.drafts.single.hasBeenSubmitted, isFalse);
      }

      await send();
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(remote.posts, [request.toJson()]);
      expect(local.drafts.single.toCreateRequest().toJson(), request.toJson());
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await send();
      await tester.tap(find.text('Ayrı teslimat, kaydet'));
      await tester.pumpAndSettle();
      expect(remote.posts, [
        request.toJson(),
        request.toJson(),
        {...request.toJson(), 'checkSimilarReceipt': false},
      ]);
      expect(local.drafts, isEmpty);
    },
  );

  testWidgets('shows normal save when server never received the draft', (
    tester,
  ) async {
    final offlineRepository = _FakeOfflineCompanyAcceptancesRepository();
    offlineRepository.drafts.add(
      OfflineCompanyAcceptanceDraft.fromCreateRequest(
        _buildCompanyAcceptanceRequest(),
        userId: 'u1',
        warehouseNo: '110',
        customerDisplayName: 'Test Cari',
        createdAt: DateTime(2026, 10, 20, 9),
        status: OfflineRecordStatus.pending,
        lastSyncAttemptAt: DateTime(2026, 10, 20, 9, 1),
        lastError:
            'Sunucuda bu istek icin islem kaydi olusmadi. Evrak cihazda '
            'korunuyor; baglantiyi kontrol edip Tekrar Dene butonuna basin.',
        hasBeenSubmitted: false,
        errorCode: 'LOCAL_SEND_RETRY_REQUIRED',
        retryable: true,
      ),
    );

    final companyRepository = _FakeCompanyAcceptancesRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: OfflineCompanyAcceptancesPage(
          offlineRepository: offlineRepository,
          onlineRepository: companyRepository,
          ordersRepository: _FakeGivenCompanyOrdersRepository(),
          accessToken: 'token',
          offlineSyncService: OfflineSyncService(
            inventoryRepository: _FakeInventoryCountsRepository(),
            companyAcceptanceRepository: companyRepository,
            offlineInventoryRepository: _FakeOfflineInventoryCountsRepository(),
            offlineCompanyAcceptanceRepository: offlineRepository,
          ),
          mobileCustomerCatalogRepository: MobileCustomerCatalogLocalRepository(
            database: MemoryLocalDatabase(),
          ),
          mobileProductCatalogRepository: MobileProductCatalogLocalRepository(
            database: MemoryLocalDatabase(),
          ),
          currentUserId: 'u1',
          defaultWarehouseNo: '110',
          userWarehouseName: 'TEST DEPO',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sunucuya Gonder'), findsOneWidget);
    final deleteButton = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Sil'),
    );
    expect(deleteButton.onPressed, isNotNull);
    expect(find.text('Durumu Kontrol Et'), findsNothing);
  });

  testWidgets('passes offline pda create contract with keyboard inset', (
    tester,
  ) async {
    final database = MemoryLocalDatabase();
    final productCatalog = MobileProductCatalogLocalRepository(
      database: database,
    );
    await productCatalog.applyCatalogDelta(
      warehouseNo: 110,
      items: const <MobileProductCatalogItem>[
        MobileProductCatalogItem(
          warehouseNo: 110,
          barcode: '8690000000012',
          lookupSource: 'barcode',
          stockCode: '015792',
          stockName: 'Koli Test Urun',
          price: 0,
          priceTypeCode: 0,
          unitPointer: 1,
          unitName: 'ADET',
          unitMultiplier: 12,
          matchedUnitMultiplier: 1,
          secondaryUnitName: 'KOLI',
          secondaryUnitMultiplier: 12,
          salesBlockCode: null,
          orderBlockCode: null,
          goodsAcceptanceBlockCode: null,
          isSalesBlocked: false,
          isOrderBlocked: false,
          isGoodsAcceptanceBlocked: false,
          isPassive: false,
          isDelisted: false,
          delistReason: '',
          isDeleted: false,
          productManagerCode: '',
        ),
      ],
      deletedBarcodes: const <String>[],
    );

    await expectPdaCreateScreenContract(
      tester,
      buildSubject: () {
        final offlineRepository = _FakeOfflineCompanyAcceptancesRepository();
        return OfflineCompanyAcceptancesPage(
          offlineRepository: offlineRepository,
          onlineRepository: _FakeCompanyAcceptancesRepository(
            productSearchError: const ApiException(
              statusCode: 0,
              title: 'Baglanti Hatasi',
            ),
          ),
          ordersRepository: _FakeGivenCompanyOrdersRepository(),
          accessToken: 'token',
          offlineSyncService: OfflineSyncService(
            inventoryRepository: _FakeInventoryCountsRepository(),
            companyAcceptanceRepository: _FakeCompanyAcceptancesRepository(),
            offlineInventoryRepository: _FakeOfflineInventoryCountsRepository(),
            offlineCompanyAcceptanceRepository: offlineRepository,
          ),
          mobileCustomerCatalogRepository: MobileCustomerCatalogLocalRepository(
            database: database,
          ),
          mobileProductCatalogRepository: productCatalog,
          currentUserId: 'u1',
          defaultWarehouseNo: '110',
          userWarehouseName: 'TEST DEPO',
        );
      },
      prepare: (tester) async {
        await _openOfflineCompanyAcceptanceLines(tester);
        final lookup = find.widgetWithText(
          TextFormField,
          'Barkod / stok / urun',
        );
        await tester.enterText(lookup.first, '8690000000012');
        await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Ekle').first);
        await tester.pumpAndSettle();
      },
      entryRowFinder: find.text('Giris satiri'),
      saveButtonFinder: find.widgetWithText(FilledButton, 'Cihaza Kaydet'),
      lineItemFinder: find.text('Koli Test Urun'),
    );
  });

  testWidgets(
    'opens offline company acceptance with document and lines steps',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final offlineRepository = _FakeOfflineCompanyAcceptancesRepository();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflineCompanyAcceptancesPage(
              offlineRepository: offlineRepository,
              onlineRepository: _FakeCompanyAcceptancesRepository(),
              ordersRepository: _FakeGivenCompanyOrdersRepository(),
              accessToken: 'token',
              offlineSyncService: OfflineSyncService(
                inventoryRepository: _FakeInventoryCountsRepository(),
                companyAcceptanceRepository:
                    _FakeCompanyAcceptancesRepository(),
                offlineInventoryRepository:
                    _FakeOfflineInventoryCountsRepository(),
                offlineCompanyAcceptanceRepository: offlineRepository,
              ),
              mobileCustomerCatalogRepository:
                  MobileCustomerCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
              mobileProductCatalogRepository:
                  MobileProductCatalogLocalRepository(
                    database: MemoryLocalDatabase(),
                  ),
              currentUserId: 'u1',
              defaultWarehouseNo: '110',
              userWarehouseName: 'TEST DEPO',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.add_task_rounded));
      await tester.pumpAndSettle();

      expect(find.text('Yeni Offline Firma Mal Kabul'), findsOneWidget);
      expect(find.text('Belge'), findsWidgets);
      expect(find.text('Kalemler'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Cari ara'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Cari Kodu*'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Kalemlere Gec'),
        findsOneWidget,
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Cari Kodu*'),
        'CR-001',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Kalemlere Gec'));
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(TextFormField, 'Barkod / stok / urun'),
        findsOneWidget,
      );
      expect(find.text('CR-001'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Cihaza Kaydet'),
        findsOneWidget,
      );
      expect(find.widgetWithText(OutlinedButton, 'Belge'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('blocks delisted product from the offline catalog', (
    tester,
  ) async {
    final database = MemoryLocalDatabase();
    final productCatalog = MobileProductCatalogLocalRepository(
      database: database,
    );
    await productCatalog.applyCatalogDelta(
      warehouseNo: 110,
      items: const <MobileProductCatalogItem>[
        MobileProductCatalogItem(
          warehouseNo: 110,
          barcode: '8690000000099',
          lookupSource: 'barcode',
          stockCode: 'DLS-99',
          stockName: 'DLS Test Urun',
          price: 0,
          priceTypeCode: 0,
          unitPointer: 1,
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
          isPassive: false,
          isDelisted: true,
          delistReason: 'DLS/99',
          isDeleted: false,
          productManagerCode: '',
        ),
      ],
      deletedBarcodes: const <String>[],
    );
    final offlineRepository = _FakeOfflineCompanyAcceptancesRepository();

    await tester.pumpWidget(
      MaterialApp(
        home: OfflineCompanyAcceptancesPage(
          offlineRepository: offlineRepository,
          onlineRepository: _FakeCompanyAcceptancesRepository(
            productSearchError: const ApiException(
              statusCode: 0,
              title: 'Baglanti Hatasi',
            ),
          ),
          ordersRepository: _FakeGivenCompanyOrdersRepository(),
          accessToken: 'token',
          offlineSyncService: OfflineSyncService(
            inventoryRepository: _FakeInventoryCountsRepository(),
            companyAcceptanceRepository: _FakeCompanyAcceptancesRepository(),
            offlineInventoryRepository: _FakeOfflineInventoryCountsRepository(),
            offlineCompanyAcceptanceRepository: offlineRepository,
          ),
          mobileCustomerCatalogRepository: MobileCustomerCatalogLocalRepository(
            database: database,
          ),
          mobileProductCatalogRepository: productCatalog,
          currentUserId: 'u1',
          defaultWarehouseNo: '110',
          userWarehouseName: 'TEST DEPO',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openOfflineCompanyAcceptanceLines(tester);

    final lookup = find.widgetWithText(TextFormField, 'Barkod / stok / urun');
    await tester.enterText(lookup.first, '8690000000099');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
    await tester.pumpAndSettle();

    expect(
      find.textContaining(
        'Bu urun pasif veya DLS durumunda ve listeye eklenemez',
      ),
      findsWidgets,
    );
    expect(find.text('Satir 1'), findsNothing);
  });

  testWidgets('starts offline catalog product from one base unit', (
    tester,
  ) async {
    final database = MemoryLocalDatabase();
    final productCatalog = MobileProductCatalogLocalRepository(
      database: database,
    );
    await productCatalog.applyCatalogDelta(
      warehouseNo: 110,
      items: const <MobileProductCatalogItem>[
        MobileProductCatalogItem(
          warehouseNo: 110,
          barcode: '8690000000012',
          lookupSource: 'barcode',
          stockCode: '015792',
          stockName: 'Koli Test Urun',
          price: 0,
          priceTypeCode: 0,
          unitPointer: 1,
          unitName: 'ADET',
          unitMultiplier: 12,
          matchedUnitMultiplier: 1,
          secondaryUnitName: 'KOLI',
          secondaryUnitMultiplier: 12,
          salesBlockCode: null,
          orderBlockCode: null,
          goodsAcceptanceBlockCode: null,
          isSalesBlocked: false,
          isOrderBlocked: false,
          isGoodsAcceptanceBlocked: false,
          isPassive: false,
          isDelisted: false,
          delistReason: '',
          isDeleted: false,
          productManagerCode: '',
        ),
      ],
      deletedBarcodes: const <String>[],
    );
    final offlineRepository = _FakeOfflineCompanyAcceptancesRepository();

    await tester.pumpWidget(
      MaterialApp(
        home: OfflineCompanyAcceptancesPage(
          offlineRepository: offlineRepository,
          onlineRepository: _FakeCompanyAcceptancesRepository(
            productSearchError: const ApiException(
              statusCode: 0,
              title: 'Baglanti Hatasi',
            ),
          ),
          ordersRepository: _FakeGivenCompanyOrdersRepository(),
          accessToken: 'token',
          offlineSyncService: OfflineSyncService(
            inventoryRepository: _FakeInventoryCountsRepository(),
            companyAcceptanceRepository: _FakeCompanyAcceptancesRepository(),
            offlineInventoryRepository: _FakeOfflineInventoryCountsRepository(),
            offlineCompanyAcceptanceRepository: offlineRepository,
          ),
          mobileCustomerCatalogRepository: MobileCustomerCatalogLocalRepository(
            database: database,
          ),
          mobileProductCatalogRepository: productCatalog,
          currentUserId: 'u1',
          defaultWarehouseNo: '110',
          userWarehouseName: 'TEST DEPO',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openOfflineCompanyAcceptanceLines(tester);

    final lookup = find.widgetWithText(TextFormField, 'Barkod / stok / urun');
    await tester.enterText(lookup.first, '8690000000012');
    await tester.tap(find.widgetWithText(FilledButton, 'Urun').first);
    await tester.pumpAndSettle();

    final dispatch = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Irs. Miktar*'),
    );
    final accepted = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Fiili Miktar*'),
    );
    expect(dispatch.controller?.text, '1');
    expect(accepted.controller?.text, '1');
  });
}

Future<void> _openOfflineCompanyAcceptanceLines(
  WidgetTester tester, {
  bool pickLocalCustomer = false,
}) async {
  await tester.tap(find.byIcon(Icons.add_task_rounded));
  await tester.pumpAndSettle();
  if (pickLocalCustomer) {
    await tester.enterText(
      find.widgetWithText(TextField, 'Cari ara'),
      'Test Cari',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Bul'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CR-001 - Test Cari'));
    await tester.pumpAndSettle();
  } else {
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cari Kodu*'),
      'CR-001',
    );
  }
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Evrak Serisi*'),
    'FMK',
  );
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Evrak Sirasi*'),
    '1001',
  );
  FocusManager.instance.primaryFocus?.unfocus();
  tester.testTextInput.hide();
  await tester.pump();
  final nextButton = find.widgetWithText(FilledButton, 'Kalemlere Gec');
  await tester.ensureVisible(nextButton);
  await tester.tap(nextButton);
  await tester.pumpAndSettle();
  expect(find.text('Giris satiri'), findsOneWidget);
}

CompanyAcceptanceCreateRequest _buildCompanyAcceptanceRequest() {
  return CompanyAcceptanceCreateRequest(
    clientRequestId: 'local-retry-request-1',
    customerCode: 'CR-001',
    movementDate: DateTime(2026, 10, 20),
    documentDate: DateTime(2026, 10, 20),
    documentSerie: 'F54',
    documentOrderNo: 6005,
    deliverer: '',
    receiver: '',
    description: '',
    allowOrderOverReceiving: false,
    lines: const <CompanyAcceptanceCreateLine>[
      CompanyAcceptanceCreateLine(
        stockCode: '030841',
        dispatchQuantity: 10,
        acceptedQuantity: 10,
        unitPrice: 0,
        unitPointer: 1,
        lastConsumingDate: null,
        orderGuid: null,
        description: '',
        partyCode: '',
        lotNo: 0,
        projectCode: '',
        customerResponsibilityCenter: '',
        productResponsibilityCenter: '',
      ),
    ],
  );
}

class _FakeOfflineCompanyAcceptancesRepository
    implements OfflineCompanyAcceptancesRepository {
  final List<OfflineCompanyAcceptanceDraft> drafts =
      <OfflineCompanyAcceptanceDraft>[];

  @override
  Future<void> deleteDraft(String id) async {
    drafts.removeWhere((item) => item.id == id);
  }

  @override
  Future<void> completeDraft(String id) => deleteDraft(id);

  @override
  Future<List<OfflineCompanyAcceptanceDraft>> fetchDrafts({
    required String userId,
    required String warehouseNo,
  }) async {
    return drafts
        .where(
          (item) =>
              item.matchesContext(userId: userId, warehouseNo: warehouseNo),
        )
        .toList(growable: false);
  }

  @override
  Future<OfflineCompanyAcceptanceDraft?> findDraft(String id) async {
    for (final draft in drafts) {
      if (draft.id == id) {
        return draft;
      }
    }

    return null;
  }

  @override
  Future<void> saveDraft(OfflineCompanyAcceptanceDraft draft) async {
    drafts
      ..removeWhere((item) => item.id == draft.id)
      ..add(draft);
  }
}

class _SimilarReceiptRepository extends _FakeCompanyAcceptancesRepository {
  final posts = <Map<String, dynamic>>[];

  @override
  Future<CompanyAcceptanceCreateResult> createAcceptance({
    required String accessToken,
    required CompanyAcceptanceCreateRequest request,
  }) async {
    posts.add(request.toJson());
    if (request.checkSimilarReceipt) {
      throw const ApiException(
        statusCode: 409,
        title: 'Benzer mal kabul',
        detail: 'Önceki belge F53.6005',
        errorCode: 'COMPANY_RECEIVING_SIMILAR_RECEIPT',
        recommendedAction: 'EditAndRetry',
        retryable: false,
      );
    }
    return CompanyAcceptanceCreateResult.fromJson(request.toJson());
  }
}

class _ResultReviewRepository extends _FakeCompanyAcceptancesRepository {
  int statusCalls = 0;
  int createCalls = 0;

  @override
  Future<CompanyAcceptanceOfflineSyncStatus> fetchOfflineSyncStatus({
    required String accessToken,
    required String clientRequestId,
  }) async {
    statusCalls += 1;
    return CompanyAcceptanceOfflineSyncStatus(
      clientRequestId: clientRequestId,
      operationCode: 'company-acceptance-create',
      status: 'Completed',
      createdAtUtc: DateTime.now().toUtc(),
      completedAtUtc: DateTime.now().toUtc(),
      errorMessage: null,
      result: CompanyAcceptanceCreateResult.fromJson({
        'documentSerie': 'F54',
        'documentOrderNo': 6005,
        'customerCode': 'CR-001',
        'warehouseNo': 110,
      }),
    );
  }

  @override
  Future<CompanyAcceptanceCreateResult> createAcceptance({
    required String accessToken,
    required CompanyAcceptanceCreateRequest request,
  }) {
    createCalls += 1;
    throw StateError('Status review must never post');
  }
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
    productSearchCount++;
    return result.future;
  }
}

class _FakeCompanyAcceptancesRepository
    implements CompanyAcceptancesRepository {
  List<SearchProductLookupItem> products = [];
  int productSearchCount = 0;
  int customerSearchCount = 0;
  _FakeCompanyAcceptancesRepository({this.productSearchError});

  final ApiException? productSearchError;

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
  }) async {
    return <CompanyMovementListItem>[];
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
    throw UnimplementedError();
  }

  @override
  Future<List<CustomerLookupItem>> searchCustomers({
    required String accessToken,
    required String query,
  }) async {
    customerSearchCount += 1;
    return <CustomerLookupItem>[];
  }

  @override
  Future<List<SearchProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String query,
    String? customerCode,
    bool includeDelisted = true,
  }) async {
    productSearchCount += 1;
    if (productSearchError case final error?) {
      throw error;
    }
    return products;
  }

  @override
  Future<BarcodeResolutionResult> resolveBarcode({
    required String accessToken,
    required BarcodeResolutionRequest request,
  }) {
    throw UnsupportedError('Offline testinde barkod cozumleme kullanilmaz.');
  }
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
    return <CompanyOrderListItem>[];
  }

  @override
  Future<List<CustomerLookupItem>> searchCustomers({
    required String accessToken,
    required String query,
  }) async {
    return <CustomerLookupItem>[];
  }

  @override
  Future<List<CompanyOrderProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String customerCode,
    required String query,
    bool includeDelisted = true,
  }) async {
    return <CompanyOrderProductLookupItem>[];
  }

  @override
  Future<List<CompanyOrderProductLookupItem>> fetchCustomerProducts({
    required String accessToken,
    required String warehouseNo,
    required String customerCode,
    String? search,
    int take = 500,
  }) async {
    return <CompanyOrderProductLookupItem>[];
  }
}

class _FakeInventoryCountsRepository implements InventoryCountsRepository {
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
  }) async {
    return <InventoryCountListItem>[];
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
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<InventoryCountProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String query,
    bool includeDelisted = true,
  }) async {
    return <InventoryCountProductLookupItem>[];
  }
}

class _FakeOfflineInventoryCountsRepository
    implements OfflineInventoryCountsRepository {
  @override
  Future<void> completeDraft(String id) async {}

  @override
  Future<void> deleteDraft(String id) async {}

  @override
  Future<List<OfflineInventoryCountDraft>> fetchDrafts({
    required String userId,
    required String warehouseNo,
  }) async {
    return <OfflineInventoryCountDraft>[];
  }

  @override
  Future<OfflineInventoryCountDraft?> findDraft(String id) async => null;

  @override
  Future<void> saveDraft(OfflineInventoryCountDraft draft) async {}
}
