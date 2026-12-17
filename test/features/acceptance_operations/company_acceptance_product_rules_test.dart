import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/presentation/company_acceptance_product_rules.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';

void main() {
  test('subede model 99 firma mal kabule izin verir', () {
    expect(
      companyAcceptanceProductBlockReason(
        product: product(modelCode: '99'),
        warehouseNo: '116',
      ),
      isNull,
    );
  });

  test('subede model 98 firma mal kabulu engeller', () {
    final reason = companyAcceptanceProductBlockReason(
      product: product(modelCode: '98'),
      warehouseNo: '116',
    );

    expect(reason, contains('Model 98'));
    expect(reason, contains('yalniz Model 99'));
  });

  test('API operasyon karari her depoda onceliklidir', () {
    final reason = companyAcceptanceProductBlockReason(
      product: product(
        modelCode: '99',
        isUsableInOperation: false,
        operationDecision: 'Kaynak depo 50 kullanilmali.',
      ),
      warehouseNo: '116',
    );

    expect(reason, 'Kaynak depo 50 kullanilmali.');
  });

  test('API tam iade karari depo urununu secilebilir yapar', () {
    final depotProduct = product(
      modelCode: '15',
      operationDecisionCode: companyAcceptanceZeroAcceptanceDecisionCode,
      operationDecision: 'Fiili kabul 0 olmali.',
    );

    expect(companyAcceptanceRequiresZeroAcceptance(depotProduct), isTrue);
    expect(
      companyAcceptanceProductBlockReason(
        product: depotProduct,
        warehouseNo: '116',
      ),
      isNull,
    );
  });

  test('API kullanilamaz karari tam iade kodundan once gelir', () {
    final reason = companyAcceptanceProductBlockReason(
      product: product(
        modelCode: '15',
        isUsableInOperation: false,
        operationDecisionCode: companyAcceptanceZeroAcceptanceDecisionCode,
        operationDecision: 'Urun pasif.',
      ),
      warehouseNo: '116',
    );

    expect(reason, 'Urun pasif.');
  });
}

SearchProductLookupItem product({
  required String modelCode,
  bool isUsableInOperation = true,
  String operationDecisionCode = '',
  String operationDecision = '',
}) => SearchProductLookupItem(
  warehouseNo: 116,
  barcode: '8690000000001',
  stockCode: '000219',
  stockName: 'PALET',
  price: 0,
  priceTypeCode: 0,
  modelCode: modelCode,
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
  isUsableInOperation: isUsableInOperation,
  operationDecisionCode: operationDecisionCode,
  operationDecision: operationDecision,
);
