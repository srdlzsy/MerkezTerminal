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
    await tester.enterText(quantityField, '0.32');
    await tester.pump();
    await tester.tap(find.text('Onayla'));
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
            of: find.widgetWithText(TextFormField, 'Stok kodu / barkod okut'),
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

  testWidgets(
    'starts blank and pending; scan identifies without counting and edits invalidate confirmation',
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
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      await tester.enterText(field, '8');
      await tester.pump();
      await tester.tap(find.text('Onayla'));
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
    'case barcode only verifies document unit; unknown product cannot add rows',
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
        isEmpty,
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
    expect(fields.where((f) => f.controller!.text.isNotEmpty), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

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
      await tester.tap(find.text('Onayla'));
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

  testWidgets(
    'unversioned positive and zero counts require fresh explicit confirmation',
    (tester) async {
      for (final quantity in ['8', '0']) {
        final repository = _FakeWarehouseAcceptancesRepository();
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
          await tester.tap(find.text('Onayla'));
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
    await tester.tap(find.text('Onayla'));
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
    await tester.tap(find.text('Onayla'));
    await tester.pump();
    await _send(tester);
    expect(repository.requests.single.lines.single.receivedQuantity, 10);
    expect(tester.takeException(), isNull);
  });

  testWidgets('incoming return preserves its existing excess acceptance rule', (
    tester,
  ) async {
    final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 10)
      ..incomingReturn = true;
    await _open(tester, repository);
    await _scan(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Sayilan'), '11');
    await tester.pump();
    await tester.tap(find.text('Onayla'));
    await tester.pump();
    await _send(tester);
    expect(repository.requests.single.lines.single.receivedQuantity, 11);
    expect(repository.requests.single.createDifferenceReturn, isFalse);
    expect(repository.requests.single.allowDiscrepancy, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('small PDA keeps quantity editing visible above the keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final repository = _FakeWarehouseAcceptancesRepository(detailQuantity: 10);
    await _open(tester, repository);
    await _scan(tester);
    final field = find.widgetWithText(TextField, 'Sayilan');
    await tester.tap(field);
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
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
  });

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
      await tester.tap(find.text('Onayla'));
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
        await tester.tap(find.text('Onayla'));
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
        await tester.tap(find.text('Onayla'));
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
          'already-accepted',
          'edesp-required',
          'safe-validation-rejected',
        ].contains(uncertain)) {
          repository.acceptanceError = ApiException(
            statusCode: 409,
            title: 'Conflict',
            errorCode: switch (uncertain) {
              'payload-mismatch' => 'CLIENT_REQUEST_PAYLOAD_MISMATCH',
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
        isEmpty,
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
      await tester.enterText(find.widgetWithText(TextField, 'Sayilan'), '10');
      await tester.pump();
      await tester.tap(find.text('Onayla'));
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
}

Future<void> _scan(WidgetTester tester) async {
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Stok kodu / barkod okut'),
    '8690000000012',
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
  await tester.tap(find.text(resume ? 'Devam: F56.1' : 'F56.1'));
  await tester.pumpAndSettle();
}

class _FakeWarehouseAcceptancesRepository
    implements WarehouseAcceptancesRepository, BarcodeResolutionRepository {
  _FakeWarehouseAcceptancesRepository({this.detailQuantity = 2});

  final double detailQuantity;
  bool pendingReturn = false;
  bool incomingReturn = false;
  bool duplicateRows = false;
  int documentUnitPointer = 1;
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
        documentNo: 'FRM2026000000001',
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
        descriptionEttn: '7c9b31f6-1ab4-4ed1-b02b-2a90e5e7d3fd',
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
          unitName: 'KG',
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
