import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_client.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/expiry_shelf_control/data/expiry_shelf_control_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'addAction sends scoped cancellation with a reason and no quantity',
    () async {
      Uri? uri;
      Map<String, dynamic>? payload;
      final repository = ApiExpiryShelfControlRepository(
        apiClient: ApiClient(
          baseUrl: 'https://terminal.test',
          httpClient: MockClient((request) async {
            uri = request.url;
            payload = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              '{}',
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
      );
      await repository.addAction(
        accessToken: 'token',
        checkId: 'check-1',
        batchId: 'batch-1',
        type: 'RecordCancelled',
        note: 'Hatali kayit',
      );
      expect(
        uri?.path,
        '/api/stok-islemleri/skt-raf-kontrolu/check-1/aksiyonlar',
      );
      expect(payload, {
        'batchId': 'batch-1',
        'type': 'RecordCancelled',
        'note': 'Hatali kayit',
      });
    },
  );

  test('fetchLatest reads the current warehouse shelf observations', () async {
    Uri? requestedUri;
    final repository = ApiExpiryShelfControlRepository(
      apiClient: ApiClient(
        baseUrl: 'https://terminal.test',
        httpClient: MockClient((request) async {
          requestedUri = request.url;
          return http.Response(
            jsonEncode(<String, Object?>{
              'items': <Map<String, Object?>>[
                <String, Object?>{
                  'checkId': 'check-1',
                  'batchId': 'batch-1',
                  'stockCode': '000219',
                  'stockName': 'PALET',
                  'unitName': 'ADET',
                  'expiryDate': '2027-01-15',
                  'quantity': 20,
                  'daysRemaining': 29,
                  'status': 'Tracked',
                },
                <String, Object?>{
                  'checkId': 'check-1',
                  'batchId': 'batch-2',
                  'stockCode': '000219',
                  'stockName': 'PALET',
                  'unitName': 'ADET',
                  'expiryDate': '2027-01-20',
                  'quantity': 5,
                  'daysRemaining': 34,
                  'status': 'Safe',
                },
              ],
              'movementEstimates': <Map<String, Object?>>[
                <String, Object?>{
                  'warehouseNo': 116,
                  'stockCode': '000219',
                  'observedQuantity': 25,
                  'enteredQuantity': 4,
                  'exitedQuantity': 7,
                  'estimatedRemaining': 22,
                  'status': 'Ready',
                },
              ],
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }),
      ),
    );

    final items = await repository.fetchLatest(
      accessToken: 'token',
      warehouseNo: '116',
    );

    expect(requestedUri?.path, '/api/stok-islemleri/skt-raf-kontrolu');
    expect(requestedUri?.queryParameters['warehouseNo'], '116');
    expect(requestedUri?.queryParameters['includeMovementEstimates'], 'true');
    expect(items.length, 2);
    expect(items.first.stockCode, '000219');
    expect(items.first.quantity, 20);
    expect(items.first.movementEstimate?.estimatedRemaining, 22);
    expect(items.last.movementEstimate, isNull);
  });

  test(
    'createCheck preserves the supplied client request id and batches',
    () async {
      Map<String, dynamic>? requestBody;
      final repository = ApiExpiryShelfControlRepository(
        apiClient: ApiClient(
          baseUrl: 'https://terminal.test',
          httpClient: MockClient((request) async {
            requestBody = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              '{}',
              200,
              headers: <String, String>{'content-type': 'application/json'},
            );
          }),
        ),
      );

      await repository.createCheck(
        accessToken: 'token',
        clientRequestId: 'same-request-id',
        warehouseNo: '116',
        stockCode: '000219',
        barcode: '8690000000001',
        note: 'Raf A',
        batches: <Map<String, dynamic>>[
          <String, dynamic>{'expiryDate': '2027-01-15', 'quantity': 0.001},
          <String, dynamic>{'expiryDate': '2027-01-20', 'quantity': 2},
        ],
      );

      expect(requestBody?['clientRequestId'], 'same-request-id');
      expect(requestBody?['warehouseNo'], 116);
      expect((requestBody?['batches'] as List).first['quantity'], 0.001);
      expect((requestBody?['batches'] as List).length, 2);
    },
  );
}
