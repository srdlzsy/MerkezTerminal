bool isPieceQuantityUnit(String? unitName) {
  final normalized = unitName?.trim().toUpperCase() ?? '';
  return normalized == 'ADET' || normalized == 'AD' || normalized == 'TANE';
}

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
