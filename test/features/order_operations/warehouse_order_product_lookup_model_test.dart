import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/features/order_operations/shared/data/models/warehouse_order_models.dart';

void main() {
  test('warehouse order product exposes source information labels', () {
    final item = ProductLookupItem.fromJson(<String, dynamic>{
      'warehouseNo': 120,
      'stockCode': '010416',
      'stockName': 'DOMATES',
      'modelCode': '10',
      'procurementType': 'Warehouse',
      'hasPurchaseRequirement': false,
      'sourceWarehouses': <Map<String, dynamic>>[
        <String, dynamic>{'warehouseNo': 56, 'warehouseName': 'MANAV DEPO'},
      ],
    });

    expect(item.procurementTypeLabel, 'Depo Urunu');
    expect(item.sourceInformationLabels, <String>[
      'Model 10',
      'MANAV DEPO 56',
      'Depo Urunu',
    ]);
  });

  test('warehouse order product reads operation eligibility decision', () {
    final item = ProductLookupItem.fromJson(<String, dynamic>{
      'warehouseNo': 120,
      'stockCode': '010416',
      'stockName': 'DOMATES',
      'isUsableInOperation': false,
      'operationDecisionCode': 'ProductPassive',
      'operationDecision': 'Urun hedef depo 120 icin pasif.',
    });

    expect(item.isUsableInOperation, isFalse);
    expect(item.operationDecisionCode, 'ProductPassive');
    expect(item.operationDecision, 'Urun hedef depo 120 icin pasif.');
  });

  test('legacy product response remains usable when decision is absent', () {
    final item = ProductLookupItem.fromJson(<String, dynamic>{
      'warehouseNo': 120,
      'stockCode': '010416',
      'stockName': 'DOMATES',
    });

    expect(item.isUsableInOperation, isTrue);
    expect(item.operationDecision, isEmpty);
  });

  test('warehouse order detail reads barcode and green grocer estimate', () {
    final item = WarehouseOrderDetailItem.fromJson(<String, dynamic>{
      'lineNo': 1,
      'stockCode': '015792',
      'stockName': 'MNV DOMATES KG',
      'barcode': '2900729',
      'modelCode': '10',
      'quantity': 24,
      'remainingQuantity': 24,
      'greenGrocerCase': <String, dynamic>{
        'inputQuantity': 2,
        'inputMode': 'Case',
        'conversionMode': 'LabelAverageKgPerCase',
        'estimatedQuantity': 24,
        'microUnit': 'KG',
        'averageKgPerCase': 12,
        'averageSource': 'LabelHistory',
        'confidence': 'High',
        'allowOrderLinking': true,
        'isCaseCountEstimated': true,
      },
    });

    expect(item.barcode, '2900729');
    expect(item.modelCode, '10');
    expect(item.greenGrocerCase, isNotNull);
    expect(item.greenGrocerCase!.isCaseCountEstimated, isTrue);
    expect(item.greenGrocerCase!.overDeliveryTolerancePercent, 20);
    expect(item.greenGrocerCase!.severeOverDeliveryMultiplier, 1.5);
  });

  test('warehouse order detail reads green grocer case request', () {
    final item = WarehouseOrderDetailItem.fromJson(<String, dynamic>{
      'lineNo': 1,
      'stockCode': '015792',
      'stockName': 'MNV DOMATES KG',
      'unitName': 'KG',
      'lineGuid': 'manav-request-line-guid',
      'greenGrocerRequest': <String, dynamic>{
        'mode': 'CaseRequest',
        'requestedCaseCount': 3,
        'displayUnit': 'Kasa',
        'isReferenceOnly': true,
      },
    });

    expect(item.greenGrocerRequest, isNotNull);
    expect(item.greenGrocerRequest!.mode, 'CaseRequest');
    expect(item.greenGrocerRequest!.requestedCaseCount, 3);
    expect(item.greenGrocerRequest!.displayUnit, 'Kasa');
    expect(item.greenGrocerRequest!.isReferenceOnly, isTrue);
  });
}
