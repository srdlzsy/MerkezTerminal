import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_controller.dart';

void main() {
  const controller = ProductEntryController();

  test(
    'prefers stock code and only falls back to barcode without a stock code',
    () {
      expect(
        controller.productIdentity(barcode: ' 8691 ', stockCode: 'STK-1'),
        'S:STK-1',
      );
      expect(
        controller.productIdentity(barcode: '', stockCode: ' STK-1 '),
        'S:STK-1',
      );
      expect(controller.productIdentity(barcode: '', stockCode: ''), isNull);
    },
  );

  test('lookup, duplicate detection and confirmation share one identity', () {
    for (final (a, b, c, d, expected) in [
      ('031720', '5449000000439', '031720', '5000112664911', true),
      (' abc ', '', 'ABC', '123', true),
      ('031720', '123', '31720', '123', false),
      ('A', '123', '', '123', false),
      ('', '123', '', ' 123 ', true),
      ('', '', '', '', false),
    ]) {
      final first = ProductEntryLine(
        stockCode: a,
        barcode: b,
        quantityText: '24',
      );
      final next = ProductEntryLine(
        stockCode: c,
        barcode: d,
        quantityText: '12',
      );
      final found = controller.findDuplicateLine(
        ProductEntryDuplicateMergePolicy<ProductEntryLine>(
          currentLine: next,
          lines: [next, first],
          targetBarcode: d,
          targetStockCode: c,
          lineStockCode: (line) => line.stockCode,
          lineBarcode: (line) => line.barcode,
        ),
      );
      expect(found, expected ? first : null);
      expect(
        controller.isSameProduct(
          firstStockCode: a,
          firstBarcode: b,
          secondStockCode: c,
          secondBarcode: d,
        ),
        expected,
      );
      final key = controller.productKey(stockCode: a, barcode: b);
      expect(
        key.isNotEmpty &&
            key == controller.productKey(stockCode: c, barcode: d),
        expected,
      );
    }
  });

  test('checks units without applying the case multiplier twice', () {
    expect(controller.sameUnit(' kg ', 'KG'), isTrue);
    expect(controller.sameUnit('KG', 'AD'), isFalse);
    expect(controller.sameUnit('AD', 'Adet'), isTrue);
    expect(controller.sameUnit(null, null), isFalse);
    expect(
      controller.mergedQuantityText(
        existingQuantityText: '1',
        incomingQuantityText: '12',
        unitMultiplier: 12,
      ),
      '13',
    );
    expect(
      controller.mergedQuantityText(
        existingQuantityText: '1,25',
        incomingQuantityText: '0,375',
        unitMultiplier: 1,
      ),
      '1,625',
    );
  });

  test('compares products and creates scoped product keys', () {
    expect(
      controller.isSameProduct(
        firstStockCode: ' stk-1 ',
        firstBarcode: '',
        secondStockCode: 'STK-1',
        secondBarcode: '8691',
      ),
      isTrue,
    );
    expect(
      controller.isSameProduct(
        firstStockCode: '',
        firstBarcode: ' 8691 ',
        secondStockCode: '',
        secondBarcode: '8691',
      ),
      isTrue,
    );
    expect(
      controller.isSameProduct(
        firstStockCode: 'STK-1',
        firstBarcode: '8691',
        secondStockCode: 'STK-2',
        secondBarcode: '8692',
      ),
      isFalse,
    );

    expect(
      controller.productKey(stockCode: ' stk-1 ', barcode: '8691'),
      'S:STK-1',
    );
    expect(
      controller.productKey(stockCode: '', barcode: ' 8691 ', scope: 'T:1'),
      'T:1|B:8691',
    );
    expect(controller.productKey(stockCode: '', barcode: ''), '');
  });

  test('parses and formats terminal quantity values', () {
    expect(controller.readQuantity('12,5', fallback: 0), 12.5);
    expect(controller.readQuantity('x', fallback: 7), 7);
    expect(controller.isPositiveQuantityText('0'), isFalse);
    expect(controller.isPositiveQuantityText('0,5'), isTrue);
    expect(controller.formatQuantity(12), '12');
    expect(controller.formatQuantity(12.5), '12,5');
    expect(controller.formatQuantity(0.125), '0,125');
  });

  test('uses unit multiplier when quantity input is empty or invalid', () {
    expect(controller.unitMultiplierQuantity(0), 1);
    expect(controller.unitMultiplierQuantity(12), 12);
    expect(controller.quantityInputOrUnitMultiplier('', 12), 12);
    expect(controller.quantityInputOrUnitMultiplier('0', 12), 12);
    expect(controller.quantityInputOrUnitMultiplier('3,5', 12), 3.5);
  });

  test('merges quantities and decides duplicate confirmation', () {
    expect(
      controller.mergedQuantityText(
        existingQuantityText: '2,5',
        incomingQuantityText: '',
        unitMultiplier: 12,
      ),
      '14,5',
    );
    expect(
      controller.mergedQuantityText(
        existingQuantityText: '2',
        incomingQuantityText: '3',
        unitMultiplier: 12,
      ),
      '5',
    );
    expect(
      controller.shouldConfirmDuplicateIncrease(
        existingQuantityText: '2',
        productKey: 'S:STK-1',
        lastAddedProductKey: 'S:STK-2',
      ),
      isTrue,
    );
    expect(
      controller.shouldConfirmDuplicateIncrease(
        existingQuantityText: '2',
        productKey: 'S:STK-1',
        lastAddedProductKey: 'S:STK-1',
      ),
      isFalse,
    );
    expect(
      controller.shouldConfirmDuplicateIncrease(
        existingQuantityText: '0',
        productKey: 'S:STK-1',
        lastAddedProductKey: null,
      ),
      isFalse,
    );
  });

  test('finds duplicate line using merge policy', () {
    const currentLine = ProductEntryLine(
      barcode: 'new',
      stockCode: 'NEW',
      quantityText: '',
    );
    const duplicate = ProductEntryLine(
      barcode: '8691',
      stockCode: 'STK-1',
      quantityText: '1',
    );
    const blocked = ProductEntryLine(
      barcode: '8691',
      stockCode: 'STK-1',
      quantityText: 'blocked',
    );

    final result = controller.findDuplicateLine(
      ProductEntryDuplicateMergePolicy<ProductEntryLine>(
        currentLine: currentLine,
        targetBarcode: '8691',
        targetStockCode: 'STK-1',
        lines: const <ProductEntryLine>[currentLine, blocked, duplicate],
        lineBarcode: (line) => line.barcode,
        lineStockCode: (line) => line.stockCode,
        canMergeLine: (line) => line.quantityText != 'blocked',
      ),
    );

    expect(result, duplicate);
  });
}
