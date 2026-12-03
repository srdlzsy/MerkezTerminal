import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/features/green_grocer/product_cases/data/green_grocer_product_cases_repository.dart';

void main() {
  test('legacy resolution response uses safe shipment tolerance defaults', () {
    final result = GreenGrocerProductCaseResolutionResult.fromJson(
      const <String, dynamic>{
        'stockCode': '016167',
        'stockName': 'MNV MAYDANOZ ADET',
      },
    );

    expect(result.overDeliveryTolerancePercent, 20);
    expect(result.severeOverDeliveryMultiplier, 1.5);
  });

  test('legacy capabilities response uses safe tolerance defaults', () {
    final capabilities = GreenGrocerProductCaseCapabilities.fromJson(
      const <String, dynamic>{
        'enabled': false,
        'orderLinkingEnabled': true,
        'sourceWarehouseNo': 56,
      },
    );

    expect(capabilities.defaultOverDeliveryTolerancePercent, 20);
    expect(capabilities.severeOverDeliveryMultiplier, 1.5);
    expect(capabilities.modelCodes, <String>['10', '11', '12', '23']);
    expect(capabilities.requireOrderUserManualApproval, isFalse);
    expect(capabilities.authDbProfileStorageEnabled, isFalse);
    expect(capabilities.authDbTrackingEnabled, isFalse);
  });

  test('current capabilities response exposes optional Auth DB decisions', () {
    final capabilities =
        GreenGrocerProductCaseCapabilities.fromJson(const <String, dynamic>{
          'enabled': true,
          'orderLinkingEnabled': true,
          'requireOrderUserManualApproval': true,
          'authDbProfileStorageEnabled': true,
          'authDbTrackingEnabled': true,
          'sourceWarehouseNo': 56,
        });

    expect(capabilities.requireOrderUserManualApproval, isTrue);
    expect(capabilities.authDbProfileStorageEnabled, isTrue);
    expect(capabilities.authDbTrackingEnabled, isTrue);
  });

  test('explicit empty model code list remains authoritative', () {
    final capabilities =
        GreenGrocerProductCaseCapabilities.fromJson(const <String, dynamic>{
          'enabled': true,
          'orderLinkingEnabled': true,
          'sourceWarehouseNo': 56,
          'modelCodes': <String>[],
        });

    expect(capabilities.modelCodes, isEmpty);
  });

  test('case request reference mode does not enable quantity conversion', () {
    final capabilities = GreenGrocerProductCaseCapabilities.fromJson(
      const <String, dynamic>{
        'enabled': false,
        'workflowMode': 'CaseRequestReference',
        'workflowEnabled': true,
        'quantityConversionEnabled': false,
        'orderLinkingEnabled': false,
        'sourceWarehouseNo': 56,
        'modelCodes': <String>['10', '11', '12', '23'],
      },
    );

    expect(capabilities.isCaseRequestReferenceMode, isTrue);
    expect(capabilities.enabled, isFalse);
    expect(capabilities.quantityConversionEnabled, isFalse);
    expect(capabilities.orderLinkingEnabled, isFalse);
  });

  test('all workflow modes preserve their effective capability matrix', () {
    const cases = <Map<String, Object>>[
      <String, Object>{
        'mode': 'Disabled',
        'workflow': false,
        'conversion': false,
        'linking': false,
      },
      <String, Object>{
        'mode': 'CaseRequestReference',
        'workflow': true,
        'conversion': false,
        'linking': false,
      },
      <String, Object>{
        'mode': 'CaseToEstimatedQuantity',
        'workflow': true,
        'conversion': true,
        'linking': false,
      },
      <String, Object>{
        'mode': 'LinkedQuantity',
        'workflow': true,
        'conversion': true,
        'linking': true,
      },
    ];

    for (final item in cases) {
      final capabilities =
          GreenGrocerProductCaseCapabilities.fromJson(<String, dynamic>{
            'enabled': true,
            'workflowMode': item['mode'],
            'workflowEnabled': item['workflow'],
            'quantityConversionEnabled': item['conversion'],
            'orderLinkingEnabled': item['linking'],
            'sourceWarehouseNo': 56,
          });

      expect(capabilities.workflowMode, item['mode']);
      expect(capabilities.workflowEnabled, item['workflow']);
      expect(capabilities.quantityConversionEnabled, item['conversion']);
      expect(capabilities.orderLinkingEnabled, item['linking']);
      expect(
        capabilities.isCaseRequestReferenceMode,
        item['mode'] == 'CaseRequestReference',
      );
    }
  });

  test(
    'explicit zero tolerance remains valid while invalid multiplier falls back',
    () {
      final capabilities = GreenGrocerProductCaseCapabilities.fromJson(
        const <String, dynamic>{
          'enabled': true,
          'orderLinkingEnabled': true,
          'sourceWarehouseNo': 56,
          'modelCodes': <String>['10'],
          'defaultOverDeliveryTolerancePercent': 0,
          'severeOverDeliveryMultiplier': 0,
        },
      );

      expect(capabilities.defaultOverDeliveryTolerancePercent, 0);
      expect(capabilities.severeOverDeliveryMultiplier, 1.5);
    },
  );
}
