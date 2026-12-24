import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/models/warehouse_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/warehouse_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';

import '../../support/memory_local_database.dart';

void main() {
  test('only definite pre-write validation permits unlocking', () {
    for (final status in [400, 422]) {
      expect(
        isDefiniteWarehouseAcceptanceRejection(
          ApiException(statusCode: status, title: 'Validation'),
        ),
        isTrue,
      );
    }
    for (final code in [
      'SAFE_WRITE_VALIDATION_REJECTED',
      'WAREHOUSE_RECEIVING_EDESPATCH_REQUIRED',
    ]) {
      expect(
        isDefiniteWarehouseAcceptanceRejection(
          ApiException(statusCode: 409, title: 'Validation', errorCode: code),
        ),
        isFalse,
      );
    }
    for (final status in [0, 408, 409, 429, 500, 502, 503, 504]) {
      expect(
        isDefiniteWarehouseAcceptanceRejection(
          ApiException(statusCode: status, title: 'Error'),
        ),
        isFalse,
      );
    }
    for (final code in [
      'CLIENT_REQUEST_PAYLOAD_MISMATCH',
      'MIKRO_OFFICIAL_DOCUMENT_ALREADY_RECEIVED',
      'WAREHOUSE_RECEIVING_RETURN_PENDING',
    ]) {
      expect(
        isDefiniteWarehouseAcceptanceRejection(
          ApiException(statusCode: 409, title: 'Conflict', errorCode: code),
        ),
        isFalse,
      );
    }
    for (final status in [400, 422]) {
      for (final code in [
        'MIKRO_OFFICIAL_DOCUMENT_ALREADY_RECEIVED',
        'MIKRO_DOCUMENT_CONTENT_MISMATCH',
      ]) {
        expect(
          isDefiniteWarehouseAcceptanceRejection(
            ApiException(
              statusCode: status,
              title: 'Conflict',
              errorCode: code,
            ),
          ),
          isFalse,
        );
      }
    }
    expect(
      isDefiniteWarehouseAcceptanceRejection(
        const ApiException(
          statusCode: 400,
          title: 'Validation',
          recoveryState: 'checking',
        ),
      ),
      isFalse,
    );
    expect(
      isDefiniteWarehouseAcceptanceRejection(
        const ApiException(
          statusCode: 422,
          title: 'Validation',
          retryable: true,
        ),
      ),
      isFalse,
    );
    expect(
      isDefiniteWarehouseAcceptanceRejection(
        const ApiException(
          statusCode: 400,
          title: 'Validation',
          errorCode: 'CLIENT_REQUEST_PAYLOAD_MISMATCH',
        ),
      ),
      isFalse,
    );
  });

  test(
    'optional request flag defaults false and exact retry request round trips',
    () {
      const legacy = WarehouseAcceptanceRequest(
        allowDiscrepancy: false,
        lines: [],
      );
      expect(legacy.toJson()['createDifferenceReturn'], isFalse);
      const request = WarehouseAcceptanceRequest(
        allowDiscrepancy: true,
        createDifferenceReturn: true,
        lines: [
          WarehouseAcceptanceRequestLine(
            movementGuid: 'row',
            receivedQuantity: 8,
          ),
        ],
      );
      expect(
        WarehouseAcceptanceRequest.fromJson(request.toJson()).toJson(),
        request.toJson(),
      );
    },
  );

  test(
    'pending and unknown return status never imply completion; absent status is compatible',
    () {
      expect(WarehouseAcceptanceResult.fromJson({}).isComplete, isTrue);
      expect(
        WarehouseAcceptanceResult.fromJson({
          'differenceResolutionStatus': 'return-pending',
        }).isComplete,
        isFalse,
      );
      for (final status in ['pending', 'unknown', '']) {
        expect(
          WarehouseAcceptanceResult.fromJson({
            'differenceReturn': {'status': status},
          }).isComplete,
          isFalse,
        );
      }
      final result = WarehouseAcceptanceResult.fromJson({
        'differenceReturn': {
          'status': 'completed',
          'documentSerie': 'I120',
          'documentOrderNo': 42,
          'message': 'Bitti',
        },
      });
      expect(result.isComplete, isTrue);
      expect(result.differenceReturn!.documentOrderNo, 42);
    },
  );

  test(
    'auto-return completion requires explicit server confirmation for shortages',
    () {
      const automatic = WarehouseAcceptanceRequest(
        allowDiscrepancy: true,
        createDifferenceReturn: true,
        lines: [],
      );
      const legacy = WarehouseAcceptanceRequest(
        allowDiscrepancy: true,
        lines: [],
      );
      final old = WarehouseAcceptanceResult.fromJson({
        'totalMissingQuantity': 2,
      });
      expect(old.forRequest(automatic).isComplete, isFalse);
      expect(old.forRequest(legacy).isComplete, isTrue);
      expect(
        WarehouseAcceptanceResult.fromJson(
          {},
        ).forRequest(automatic, expectedMissingQuantity: 2).isComplete,
        isFalse,
      );
      expect(
        WarehouseAcceptanceResult.fromJson({}).forRequest(automatic).isComplete,
        isTrue,
      );
      expect(
        WarehouseAcceptanceResult.fromJson({
          'totalMissingQuantity': 2,
          'differenceReturn': {'status': 'completed'},
        }).forRequest(automatic).isComplete,
        isTrue,
      );
      expect(
        WarehouseAcceptanceResult.fromJson({
          'totalMissingQuantity': 2,
          'differenceResolutionStatus': 'return-created',
        }).forRequest(automatic).isComplete,
        isTrue,
      );
    },
  );

  test(
    'difference report tolerates optional fields and retains return reference',
    () {
      final old = WarehouseAcceptanceDifferenceItem.fromJson({});
      expect(old.differenceResolutionStatus, isNull);
      expect(old.returnReference, isNull);
      final closed = WarehouseAcceptanceDifferenceItem.fromJson({
        'differenceResolutionStatus': 'return-created',
        'returnDocumentSerie': 'I120',
        'returnDocumentOrderNo': 42,
      });
      expect(closed.returnReference, 'I120.42');
      expect(closed.differenceResolutionStatus, 'return-created');
    },
  );

  test(
    'snapshot preserves source identity, party, lot and document unit without coercion',
    () {
      final snapshot = <String, dynamic>{
        'header': {
          'sourceWarehouseNo': 50,
          'targetWarehouseNo': 120,
          'documentSerie': 'F50',
          'documentOrderNo': 1,
          'isReturn': true,
        },
        'items': [
          {
            'movementGuid': 'row',
            'stockCode': 'PRODUCT',
            'unitName': 'KOLI',
            'unitPointer': 2,
            'quantity': 10,
            'partyCode': 'P',
            'lotNo': 12,
            'projectCode': 'PROJECT',
            'description': 'Evidence',
          },
        ],
      };
      final restored = WarehouseAcceptanceDetail.fromJson(
        warehouseAcceptanceSnapshot(
          WarehouseAcceptanceDetail.fromJson(snapshot),
        ),
      );
      expect(restored.header.isReturn, isTrue);
      expect(restored.header.sourceWarehouseNo, 50);
      expect(restored.header.targetWarehouseNo, 120);
      expect(restored.items.single.unitPointer, 2);
      expect(restored.items.single.quantity, 10);
      expect(restored.items.single.partyCode, 'P');
      expect(restored.items.single.lotNo, 12);
      expect(restored.items.single.description, 'Evidence');
    },
  );

  test(
    'acceptance evidence is scoped and never prunes other documents or users',
    () async {
      final database = MemoryLocalDatabase();
      final first = LocalWarehouseAcceptanceDraftRepository(database: database);
      final second = LocalWarehouseAcceptanceDraftRepository(
        database: database,
      );
      CreateDraft draft(String user, String warehouse, String title) =>
          CreateDraft.empty(
            moduleKey: 'warehouse-acceptances',
            userId: user,
            warehouseNo: warehouse,
            title: title,
          );
      final documents = List.generate(7, (i) => draft('u1', '120', 'Doc$i'));
      final otherUser = draft('u2', '120', 'Other user');
      final otherWarehouse = draft('u1', '121', 'Other warehouse');
      await Future.wait([
        for (final d in documents) first.saveDraft(d),
        second.saveDraft(otherUser),
        second.saveDraft(otherWarehouse),
      ]);
      expect(
        await first.fetchDrafts(
          moduleKey: 'warehouse-acceptances',
          userId: 'u1',
          warehouseNo: '120',
        ),
        hasLength(7),
      );
      await first.deleteDraft(documents.first.id);
      expect(
        await first.fetchDrafts(
          moduleKey: 'warehouse-acceptances',
          userId: 'u1',
          warehouseNo: '120',
        ),
        hasLength(6),
      );
      expect(
        await first.fetchDrafts(
          moduleKey: 'warehouse-acceptances',
          userId: 'u2',
          warehouseNo: '120',
        ),
        hasLength(1),
      );
      expect(
        await first.fetchDrafts(
          moduleKey: 'warehouse-acceptances',
          userId: 'u1',
          warehouseNo: '121',
        ),
        hasLength(1),
      );
    },
  );
}
