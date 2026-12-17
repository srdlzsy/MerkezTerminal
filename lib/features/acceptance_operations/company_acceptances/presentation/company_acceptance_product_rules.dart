import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';

const String companyAcceptanceBranchModelCode = '99';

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

  final parsedWarehouseNo = int.tryParse(warehouseNo.trim()) ?? 0;
  final modelCode = product.modelCode.trim();
  if (parsedWarehouseNo >= 100 &&
      modelCode.isNotEmpty &&
      modelCode != companyAcceptanceBranchModelCode) {
    return '${product.stockCode} - ${product.stockName} Model $modelCode urunu '
        'Depo $parsedWarehouseNo subesinde firma mal kabul edilemez. '
        'Subelerde yalniz Model $companyAcceptanceBranchModelCode kabul edilir; '
        'urunu merkez/depo kabul akisindan subeye sevk edin.';
  }

  return null;
}
