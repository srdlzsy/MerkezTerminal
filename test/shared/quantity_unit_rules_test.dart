import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/shared/utils/quantity_unit_rules.dart';

void main() {
  test('piece units require whole quantities', () {
    expect(validateQuantityForUnit(quantity: 2, unitName: 'ADET'), isNull);
    expect(
      validateQuantityForUnit(quantity: 0.002, unitName: 'ADET'),
      'ADET miktari tam sayi olmali.',
    );
    expect(
      validateQuantityForUnit(quantity: 1.001, unitName: 'AD'),
      'ADET miktari tam sayi olmali.',
    );
  });

  test('weight units keep decimal quantities', () {
    expect(validateQuantityForUnit(quantity: 0.316, unitName: 'KG'), isNull);
  });
}
