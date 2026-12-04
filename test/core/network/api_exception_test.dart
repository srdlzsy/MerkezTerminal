import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';

void main() {
  test('technical Flutter error is replaced with Turkish user guidance', () {
    const error = ApiException(
      statusCode: 500,
      title: 'Internal Server Error',
      detail: 'Null check operator used on a null value',
      correlationId: 'destek-123',
    );

    expect(error.message, contains('Sunucu hatasi'));
    expect(error.message, contains('Beklenmeyen bir sunucu hatasi'));
    expect(error.message, contains('Destek kodu: destek-123'));
    expect(error.message, isNot(contains('Null check operator')));
  });

  test('Turkish business detail is preserved', () {
    const error = ApiException(
      statusCode: 400,
      title: 'Gecersiz istek',
      detail: 'Miktar sifirdan buyuk olmali.',
    );

    expect(error.message, 'Gecersiz istek: Miktar sifirdan buyuk olmali.');
  });

  test('unexpected terminal runtime error is hidden from the user', () {
    final message = userFacingErrorMessage(
      StateError('Null check operator used on a null value'),
    );

    expect(message, contains('Formdaki bilgiler korundu'));
    expect(message, isNot(contains('Null check operator')));
  });

  test('field path formatting humanizes indexed line paths without duplicating label', () {
    expect(ApiException.formatFieldPath('Lines[1].Quantity'), 'Satır 2 - Miktar');
    expect(
      ApiException.formatValidationEntry(
        'Lines[1].Quantity',
        'Satır 2 - Miktar sıfırdan büyük olmalıdır.',
      ),
      'Satır 2 - Miktar sıfırdan büyük olmalıdır.',
    );
    expect(
      ApiException.formatValidationEntry('Lines[0].StockCode', 'Zorunlu alan.'),
      'Satır 1 - Stok Kodu: Zorunlu alan.',
    );
  });

  test('resolveDetailFragments filters only technical entries and keeps business details', () {
    final resolved = ApiException.resolveDetailFragments(400, const <String>[
      'Line quantity must be greater than zero.',
      'Null check operator used on a null value',
      r'\\10.0.0.55\kasa\144\HR091126.160',
      'Satır 2 - Miktar sıfırdan büyük olmalıdır.',
    ]);

    expect(
      resolved,
      'Line quantity must be greater than zero. | Satır 2 - Miktar sıfırdan büyük olmalıdır.',
    );
  });

  test('internal server errors never expose nontechnical backend details', () {
    const error = ApiException(
      statusCode: 500,
      title: 'Internal parser state',
      detail: 'Internal parser reached impossible state foo_bar_99.',
    );

    expect(error.message, contains('Sunucu hatasi'));
    expect(error.message, contains('Beklenmeyen bir sunucu hatasi'));
    expect(error.message, isNot(contains('foo_bar_99')));
    expect(error.message, isNot(contains('Internal parser state')));
  });
}
