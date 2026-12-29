bool isPieceQuantityUnit(String? unitName) {
  final normalized = unitName?.trim().toUpperCase() ?? '';
  return normalized == 'ADET' || normalized == 'AD' || normalized == 'TANE';
}

// Only typed piece counts use Turkish thousands grouping. Never apply this
// to weights, prices or numeric values returned by the API.
final _groupedPieces = RegExp(r'^[1-9][0-9]{0,2}(?:\.[0-9]{3})+$');

String normalizePieceCountInput(String text) =>
    _groupedPieces.hasMatch(text) ? text.replaceAll('.', '') : text;

bool isWholeQuantity(double quantity) {
  return (quantity - quantity.roundToDouble()).abs() <= 0.000000001;
}

String? validateQuantityForUnit({
  required double quantity,
  required String? unitName,
}) {
  if (quantity <= 0) {
    return 'Miktar sifirdan buyuk olmali.';
  }

  if (isPieceQuantityUnit(unitName) && !isWholeQuantity(quantity)) {
    return 'ADET miktari tam sayi olmali.';
  }

  return null;
}
