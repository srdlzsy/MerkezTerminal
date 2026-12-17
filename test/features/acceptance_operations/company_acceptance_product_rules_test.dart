import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/presentation/company_acceptance_product_rules.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';

void main() {
  test(
    'API izin verdiginde model kodu istemci tarafinda tekrar yorumlanmaz',
    () {
      expect(
        companyAcceptanceProductBlockReason(
          product: product(modelCode: '99'),
          warehouseNo: '116',
        ),
        isNull,
      );
    },
  );

  test('model 98 API izin verdiginde istemci tarafinda engellenmez', () {
    final reason = companyAcceptanceProductBlockReason(
      product: product(modelCode: '98'),
      warehouseNo: '116',
    );

    expect(reason, isNull);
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

  test('karisik kaynak firma mal kabulde depo urunu olarak anlatilir', () {
    final mixed = product(
      modelCode: '15',
      procurementType: 'Mixed',
      hasPurchaseRequirement: true,
      sourceWarehouses: const <SearchProductSourceWarehouse>[
        SearchProductSourceWarehouse(warehouseNo: 50, warehouseName: 'MERKEZ'),
      ],
      operationDecision: 'Uyari: urun depo urunudur.',
    );

    expect(companyAcceptanceProductTypeLabel(mixed), 'Depo Urunu');
    expect(companyAcceptanceInformationLabels(mixed), <String>[
      'Depo Urunu',
      'MERKEZ 50',
      'Firma tedarik baglantisi mevcut',
      'Uyari: urun depo urunudur.',
    ]);
    expect(companyAcceptanceNeedsAttention(mixed), isTrue);
    expect(companyAcceptanceWarningLabel(mixed), 'Uyari: urun depo urunudur.');
  });
}

SearchProductLookupItem product({
  required String modelCode,
  bool isUsableInOperation = true,
  String operationDecisionCode = '',
  String operationDecision = '',
  String procurementType = '',
  bool hasPurchaseRequirement = false,
  List<SearchProductSourceWarehouse> sourceWarehouses =
      const <SearchProductSourceWarehouse>[],
}) => SearchProductLookupItem(
  warehouseNo: 116,
  barcode: '8690000000001',
  stockCode: '000219',
  stockName: 'PALET',
  price: 0,
  priceTypeCode: 0,
  modelCode: modelCode,
  procurementType: procurementType,
  hasPurchaseRequirement: hasPurchaseRequirement,
  sourceWarehouses: sourceWarehouses,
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
