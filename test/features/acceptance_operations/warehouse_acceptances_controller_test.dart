import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/models/warehouse_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/warehouse_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/presentation/view_models/warehouse_acceptances_controller.dart';
import 'package:furpa_merkez_terminal/features/shipping_operations/outgoing_warehouse_shipments/data/models/outgoing_warehouse_shipment_models.dart';

void main() {
  test(
    'loadAcceptances keeps detail closed until a record is selected',
    () async {
      final repository = _FakeWarehouseAcceptancesRepository();
      final controller = WarehouseAcceptancesController(
        repository: repository,
        accessToken: 'token',
        defaultWarehouseNo: '110',
      );

      await controller.loadAcceptances();

      expect(controller.acceptances, hasLength(2));
      expect(controller.selectedAcceptance, isNull);
      expect(controller.selectedAcceptanceDetail, isNull);

      await controller.selectAcceptance(controller.acceptances.first);

      expect(controller.selectedAcceptance?.documentNoLabel, 'F110.3694');
      expect(controller.selectedAcceptanceDetail?.items, hasLength(1));
    },
  );

  test(
    'pending detail 404 removes only stale item without claiming success',
    () async {
      final repository = _FakeWarehouseAcceptancesRepository()
        ..detailError = const ApiException(statusCode: 404, title: 'Not found');
      final controller = WarehouseAcceptancesController(
        repository: repository,
        accessToken: 'token',
        defaultWarehouseNo: '110',
      );
      addTearDown(controller.dispose);
      await controller.loadAcceptances();
      final remaining = controller.acceptances.last;
      await controller.selectAcceptance(controller.acceptances.first);
      expect(controller.acceptances, [remaining]);
      expect(controller.detailError, contains('bekleyenler'));
      expect(controller.selectedAcceptance, isNull);
      expect(controller.selectedAcceptanceDetail, isNull);
      expect(controller.lastAcceptanceResult, isNull);
      expect(repository.acceptShipmentCallCount, 0);
      repository.detailError = null;
      await controller.selectAcceptance(remaining);
      expect(controller.selectedAcceptanceDetail, isNotNull);
    },
  );

  test('acceptShipment stores last result and reloads pending list', () async {
    final repository = _FakeWarehouseAcceptancesRepository();
    final controller = WarehouseAcceptancesController(
      repository: repository,
      accessToken: 'token',
      defaultWarehouseNo: '110',
    );

    await controller.loadAcceptances();
    await controller.selectAcceptance(controller.acceptances.first);
    final result = await controller.acceptShipment(
      const WarehouseAcceptanceRequest(
        allowDiscrepancy: false,
        lines: <WarehouseAcceptanceRequestLine>[
          WarehouseAcceptanceRequestLine(
            movementGuid: 'movement-guid-1',
            receivedQuantity: 10,
          ),
        ],
      ),
    );

    expect(result?.documentNoLabel, 'F110.3694');
    expect(controller.lastAcceptanceResult?.totalReceivedQuantity, 10);
    await Future<void>.delayed(Duration.zero);
    expect(controller.acceptances, hasLength(1));
    expect(controller.selectedAcceptance, isNull);
    expect(controller.selectedAcceptanceDetail, isNull);
  });

  test('acceptShipment ignores a concurrent duplicate submit', () async {
    final repository = _FakeWarehouseAcceptancesRepository();
    final submitGate = Completer<void>();
    repository.acceptShipmentGate = submitGate;
    final controller = WarehouseAcceptancesController(
      repository: repository,
      accessToken: 'token',
      defaultWarehouseNo: '110',
    );

    await controller.loadAcceptances();
    await controller.selectAcceptance(controller.acceptances.first);
    const request = WarehouseAcceptanceRequest(
      allowDiscrepancy: false,
      lines: <WarehouseAcceptanceRequestLine>[
        WarehouseAcceptanceRequestLine(
          movementGuid: 'movement-guid-1',
          receivedQuantity: 10,
        ),
      ],
    );

    final firstSubmit = controller.acceptShipment(request);
    await Future<void>.delayed(Duration.zero);
    final duplicateResult = await controller.acceptShipment(request);

    expect(duplicateResult, isNull);
    expect(repository.acceptShipmentCallCount, 1);

    submitGate.complete();
    expect(await firstSubmit, isNotNull);
  });

  test('late legacy conflict does not block a different shipment', () async {
    final repository = _FakeWarehouseAcceptancesRepository()
      ..acceptShipmentGate = Completer<void>();
    final controller = WarehouseAcceptancesController(
      repository: repository,
      accessToken: 'token',
      defaultWarehouseNo: '110',
    );
    addTearDown(controller.dispose);
    await controller.loadAcceptances();
    await controller.selectAcceptance(controller.acceptances.first);
    const request = WarehouseAcceptanceRequest(
      allowDiscrepancy: true,
      createDifferenceReturn: true,
      lines: [
        WarehouseAcceptanceRequestLine(
          movementGuid: 'movement-guid-1',
          receivedQuantity: 8,
        ),
      ],
    );
    final first = controller.acceptShipment(request);
    final next = controller.acceptances.last;
    await controller.selectAcceptance(next);
    repository.acceptShipmentGate!.completeError(
      const ApiException(
        statusCode: 409,
        title: 'Conflict',
        errorCode: warehouseLegacyDifferenceCode,
      ),
    );
    expect(await first, isNull);
    expect(controller.acceptances, [next]);
    expect(controller.submitError, isNull);
    repository.acceptShipmentGate = null;
    expect(await controller.acceptShipment(request), isNotNull);
    expect(repository.acceptShipmentCallCount, 2);
  });

  test(
    'pending return preserves selection and does not publish completion or refresh detail',
    () async {
      final repository = _FakeWarehouseAcceptancesRepository()
        ..pendingReturn = true;
      final controller = WarehouseAcceptancesController(
        repository: repository,
        accessToken: 'token',
        defaultWarehouseNo: '110',
      );
      await controller.loadAcceptances();
      await controller.selectAcceptance(controller.acceptances.first);
      final detail = controller.selectedAcceptanceDetail;
      const request = WarehouseAcceptanceRequest(
        allowDiscrepancy: true,
        createDifferenceReturn: true,
        lines: [
          WarehouseAcceptanceRequestLine(
            movementGuid: 'movement-guid-1',
            receivedQuantity: 8,
          ),
        ],
      );
      final result = await controller.acceptShipment(request);
      await Future<void>.delayed(Duration.zero);
      expect(result!.isComplete, isFalse);
      expect(controller.lastAcceptanceResult, isNull);
      expect(controller.selectedAcceptanceDetail, same(detail));
      expect(controller.selectedAcceptance, isNotNull);
      expect(controller.submitError, 'Iade bekliyor');
      expect(await controller.acceptShipment(request), isNotNull);
      expect(repository.acceptShipmentCallCount, 2);
      controller.dispose();
    },
  );

  test(
    'old API cannot silently complete auto return even if response omits missing total',
    () async {
      final controller = WarehouseAcceptancesController(
        repository: _FakeWarehouseAcceptancesRepository(),
        accessToken: 'token',
        defaultWarehouseNo: '110',
      );
      await controller.loadAcceptances();
      await controller.selectAcceptance(controller.acceptances.first);
      final result = await controller.acceptShipment(
        const WarehouseAcceptanceRequest(
          allowDiscrepancy: true,
          createDifferenceReturn: true,
          lines: [
            WarehouseAcceptanceRequestLine(
              movementGuid: 'movement-guid-1',
              receivedQuantity: 8,
            ),
          ],
        ),
      );
      expect(result!.isComplete, isFalse);
      expect(controller.lastAcceptanceResult, isNull);
      expect(controller.selectedAcceptanceDetail, isNotNull);
      expect(controller.submitError, isNotNull);
      controller.dispose();
    },
  );

  test('requires official e-despatch trace for warehouse acceptance', () {
    expect(
      _buildHeader(
        documentNo: 'SVK-0001',
        descriptionEttn: '7c9b31f6-1ab4-4ed1-b02b-2a90e5e7d3fd',
      ).hasRequiredEDespatchForAcceptance,
      isFalse,
    );
    expect(
      _buildHeader(
        documentNo: 'FRM2026000000001',
        descriptionEttn: '',
      ).hasRequiredEDespatchForAcceptance,
      isFalse,
    );
    expect(
      _buildHeader(
        documentNo: 'FRM2026000000001',
        descriptionEttn: '7c9b31f6-1ab4-4ed1-b02b-2a90e5e7d3fd',
      ).hasRequiredEDespatchForAcceptance,
      isTrue,
    );
  });
}

WarehouseShipmentDetailHeader _buildHeader({
  required String documentNo,
  required String descriptionEttn,
}) {
  return WarehouseShipmentDetailHeader(
    documentDate: null,
    movementDate: null,
    documentNo: documentNo,
    documentSerie: 'F110',
    documentOrderNo: 3694,
    sourceWarehouseNo: 50,
    sourceWarehouse: 'MERKEZ DEPO',
    targetWarehouseNo: 110,
    targetWarehouse: 'KESTEL 1',
    shippingWarehouseNo: 60,
    shippingState: 0,
    plaque: '',
    driverNameSurname: '',
    driverTckn: '',
    descriptionEttn: descriptionEttn,
    warehouseOrderNo: '',
    warehouseOrderNos: const <String>[],
    lineCount: 1,
    totalQuantity: 10,
    totalAmount: 1250,
  );
}

class _FakeWarehouseAcceptancesRepository
    implements WarehouseAcceptancesRepository {
  Completer<void>? acceptShipmentGate;
  ApiException? detailError;
  int acceptShipmentCallCount = 0;
  bool pendingReturn = false;

  final List<WarehouseAcceptanceListItem> _items =
      <WarehouseAcceptanceListItem>[
        const WarehouseShipmentListItem(
          documentDate: null,
          movementDate: null,
          documentNo: 'SVK-0001',
          documentSerie: 'F110',
          documentOrderNo: 3694,
          sourceWarehouseNo: 50,
          sourceWarehouse: 'MERKEZ DEPO',
          targetWarehouseNo: 110,
          targetWarehouse: 'KESTEL 1',
          shippingWarehouseNo: 60,
          shippingState: 0,
          plaque: '',
          driverNameSurname: '',
          driverTckn: '',
          descriptionEttn: '',
          warehouseOrderNo: 'D110.1915',
          lineCount: 1,
          totalQuantity: 10,
          totalAmount: 1250,
        ),
        const WarehouseShipmentListItem(
          documentDate: null,
          movementDate: null,
          documentNo: 'SVK-0002',
          documentSerie: 'F110',
          documentOrderNo: 3695,
          sourceWarehouseNo: 50,
          sourceWarehouse: 'MERKEZ DEPO',
          targetWarehouseNo: 110,
          targetWarehouse: 'KESTEL 1',
          shippingWarehouseNo: 60,
          shippingState: 0,
          plaque: '',
          driverNameSurname: '',
          driverTckn: '',
          descriptionEttn: '',
          warehouseOrderNo: '',
          lineCount: 2,
          totalQuantity: 6,
          totalAmount: 720,
        ),
      ];

  @override
  Future<List<WarehouseAcceptanceListItem>> fetchAcceptances({
    required String accessToken,
    required WarehouseAcceptanceListFilter filter,
  }) async {
    return List<WarehouseAcceptanceListItem>.from(_items);
  }

  @override
  Future<WarehouseAcceptanceDetail> fetchAcceptanceDetail({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required String warehouseNo,
  }) async {
    if (detailError != null) throw detailError!;
    return WarehouseShipmentDetail(
      header: WarehouseShipmentDetailHeader(
        documentDate: null,
        movementDate: null,
        documentNo: 'SVK-0001',
        documentSerie: 'F110',
        documentOrderNo: documentOrderNo,
        sourceWarehouseNo: 50,
        sourceWarehouse: 'MERKEZ DEPO',
        targetWarehouseNo: 110,
        targetWarehouse: 'KESTEL 1',
        shippingWarehouseNo: 60,
        shippingState: 0,
        plaque: '',
        driverNameSurname: '',
        driverTckn: '',
        descriptionEttn: '',
        warehouseOrderNo: '',
        warehouseOrderNos: const <String>[],
        lineCount: 1,
        totalQuantity: 10,
        totalAmount: 1250,
      ),
      items: const <WarehouseShipmentDetailItem>[
        WarehouseShipmentDetailItem(
          movementGuid: 'movement-guid-1',
          lineNo: 0,
          stockCode: '015792',
          stockName: 'Urun',
          unitName: 'AD',
          unitPointer: 1,
          quantity: 10,
          unitPrice: 125,
          lineAmount: 1250,
          description: '',
          partyCode: '',
          lotNo: 0,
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
    acceptShipmentCallCount += 1;
    await acceptShipmentGate?.future;

    _items.removeWhere(
      (item) =>
          item.documentSerie == documentSerie &&
          item.documentOrderNo == documentOrderNo,
    );

    return WarehouseAcceptanceResult(
      differenceReturn: pendingReturn
          ? const WarehouseAcceptanceDifferenceReturn(
              status: 'pending',
              message: 'Iade bekliyor',
            )
          : null,
      documentSerie: 'F110',
      documentOrderNo: 3694,
      warehouseNo: 110,
      sourceWarehouseNo: 50,
      transitWarehouseNo: 60,
      shippingState: 1,
      lineCount: 1,
      totalShippedQuantity: 10,
      totalReceivedQuantity: 10,
      totalMissingQuantity: 0,
      totalExcessQuantity: 0,
      hasDiscrepancy: false,
      differenceResolutionStatus: 'none',
      writeConnectionName: 'testMikroConnection',
      lines: <WarehouseAcceptanceResultLine>[
        WarehouseAcceptanceResultLine(
          movementGuid: 'movement-guid-1',
          lineNo: 0,
          stockCode: '015792',
          shippedQuantity: 10,
          receivedQuantity: 10,
          differenceQuantity: 0,
          differenceType: 'none',
        ),
      ],
    );
  }

  @override
  Future<List<WarehouseAcceptanceDifferenceItem>> fetchDifferences({
    required String accessToken,
    required WarehouseAcceptanceDifferenceFilter filter,
  }) async {
    return const <WarehouseAcceptanceDifferenceItem>[];
  }
}
