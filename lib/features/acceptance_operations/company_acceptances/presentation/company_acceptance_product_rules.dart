import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';

const String companyAcceptanceZeroAcceptanceDecisionCode =
    'COMPANY_RECEIVING_ZERO_ACCEPTANCE_REQUIRED';
const String companyAcceptanceWarehouseRequiredDecisionCode =
    'COMPANY_RECEIVING_SOURCE_WAREHOUSE_REQUIRED';

bool companyAcceptanceRequiresZeroAcceptance(SearchProductLookupItem product) =>
    product.operationDecisionCode.trim().toUpperCase() ==
    companyAcceptanceZeroAcceptanceDecisionCode;

String? companyAcceptanceProductBlockReason({
  required SearchProductLookupItem product,
  required String warehouseNo,
}) {
  if (!product.isUsableInOperation) {
    final operationDecision = product.operationDecision.trim();
    return operationDecision.isEmpty
        ? 'Bu urun secili depoda firma mal kabul isleminde kullanilamaz.'
        : operationDecision;
  }

  if (companyAcceptanceRequiresZeroAcceptance(product)) {
    return null;
  }

  return null;
}

String companyAcceptanceProductTypeLabel(SearchProductLookupItem product) {
  final decisionCode = product.operationDecisionCode.trim().toUpperCase();
  final procurementType = product.procurementType.trim().toLowerCase();
  final isWarehouseProduct =
      decisionCode == companyAcceptanceWarehouseRequiredDecisionCode ||
      decisionCode == companyAcceptanceZeroAcceptanceDecisionCode ||
      product.sourceWarehouses.isNotEmpty ||
      procurementType == 'warehouse' ||
      procurementType == 'mixed';
  return isWarehouseProduct ? 'Depo Urunu' : 'Firma Urunu';
}

List<String> companyAcceptanceInformationLabels(
  SearchProductLookupItem product,
) => <String>[
  companyAcceptanceProductTypeLabel(product),
  for (final warehouse in product.sourceWarehouses) warehouse.displayLabel,
  if (product.hasPurchaseRequirement) 'Firma tedarik baglantisi mevcut',
  if (product.operationDecision.trim().isNotEmpty)
    product.operationDecision.trim(),
];

bool companyAcceptanceNeedsAttention(SearchProductLookupItem product) =>
    product.needsStatusAttention || product.operationDecision.trim().isNotEmpty;

String? companyAcceptanceWarningLabel(SearchProductLookupItem product) {
  final operationDecision = product.operationDecision.trim();
  if (operationDecision.isNotEmpty) {
    return operationDecision;
  }
  return product.needsStatusAttention ? product.statusWarningLabel : null;
}
