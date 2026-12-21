import 'package:furpa_merkez_terminal/core/network/api_client.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_repository.dart';

class ExpiryShelfMovementEstimate {
  const ExpiryShelfMovementEstimate({
    required this.observedQuantity,
    required this.enteredQuantity,
    required this.exitedQuantity,
    required this.estimatedRemaining,
    required this.status,
  });

  final double observedQuantity;
  final double? enteredQuantity;
  final double? exitedQuantity;
  final double? estimatedRemaining;
  final String status;

  factory ExpiryShelfMovementEstimate.fromJson(JsonMap json) =>
      ExpiryShelfMovementEstimate(
        observedQuantity: (json['observedQuantity'] as num?)?.toDouble() ?? 0,
        enteredQuantity: (json['enteredQuantity'] as num?)?.toDouble(),
        exitedQuantity: (json['exitedQuantity'] as num?)?.toDouble(),
        estimatedRemaining: (json['estimatedRemaining'] as num?)?.toDouble(),
        status: json['status']?.toString() ?? 'Unavailable',
      );
}

class ExpiryShelfListItem {
  const ExpiryShelfListItem({
    required this.checkId,
    required this.batchId,
    required this.stockCode,
    required this.stockName,
    required this.unitName,
    required this.expiryDate,
    required this.quantity,
    required this.daysRemaining,
    required this.status,
    this.requiresIntegerQuantity = false,
    this.movementEstimate,
  });

  final String checkId;
  final String batchId;
  final String stockCode;
  final String stockName;
  final String unitName;
  final DateTime expiryDate;
  final double quantity;
  final int daysRemaining;
  final String status;
  final bool requiresIntegerQuantity;
  final ExpiryShelfMovementEstimate? movementEstimate;

  factory ExpiryShelfListItem.fromJson(
    JsonMap json, {
    ExpiryShelfMovementEstimate? movementEstimate,
  }) => ExpiryShelfListItem(
    checkId: json['checkId']?.toString() ?? '',
    batchId: json['batchId']?.toString() ?? '',
    stockCode: json['stockCode']?.toString() ?? '',
    stockName: json['stockName']?.toString() ?? '',
    unitName: json['unitName']?.toString() ?? 'ADET',
    expiryDate:
        DateTime.tryParse(json['expiryDate']?.toString() ?? '') ??
        DateTime.now(),
    quantity: (json['quantity'] as num?)?.toDouble() ?? 0,
    daysRemaining: (json['daysRemaining'] as num?)?.toInt() ?? 0,
    status: json['status']?.toString() ?? '',
    requiresIntegerQuantity:
        json['requiresIntegerQuantity'] as bool? ?? json['unitName'] == 'ADET',
    movementEstimate: movementEstimate,
  );
}

abstract class ExpiryShelfControlRepository {
  Future<BarcodeResolutionResult> resolveBarcode({
    required String accessToken,
    required String warehouseNo,
    required String barcode,
  });

  Future<List<ExpiryShelfListItem>> fetchLatest({
    required String accessToken,
    required String warehouseNo,
    String? search,
  });

  Future<void> addAction({
    required String accessToken,
    required String checkId,
    required String batchId,
    required String type,
    required String note,
  });

  Future<void> createCheck({
    required String accessToken,
    required String clientRequestId,
    required String warehouseNo,
    required String stockCode,
    required String barcode,
    required String note,
    required List<Map<String, dynamic>> batches,
  });
}

class ApiExpiryShelfControlRepository implements ExpiryShelfControlRepository {
  const ApiExpiryShelfControlRepository({required ApiClient apiClient})
    : _apiClient = apiClient;
  final ApiClient _apiClient;

  @override
  Future<BarcodeResolutionResult> resolveBarcode({
    required String accessToken,
    required String warehouseNo,
    required String barcode,
  }) => ApiBarcodeResolutionRepository(apiClient: _apiClient).resolveBarcode(
    accessToken: accessToken,
    request: BarcodeResolutionRequest(
      barcode: barcode,
      warehouseNo: warehouseNo,
      operationType: 'expiry-shelf-control',
      screenCode: 'skt-raf-kontrolu',
    ),
  );

  @override
  Future<List<ExpiryShelfListItem>> fetchLatest({
    required String accessToken,
    required String warehouseNo,
    String? search,
  }) async {
    final response = await _apiClient.getJsonMap(
      '/api/stok-islemleri/skt-raf-kontrolu',
      accessToken: accessToken,
      queryParameters: <String, String>{
        'warehouseNo': warehouseNo,
        'take': '100',
        'includeMovementEstimates': 'true',
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      },
    );
    final rawItems = response['items'];
    if (rawItems is! List) return <ExpiryShelfListItem>[];
    final estimates = <String, ExpiryShelfMovementEstimate>{};
    final rawEstimates = response['movementEstimates'];
    if (rawEstimates is List) {
      for (final value in rawEstimates.whereType<Map<String, dynamic>>()) {
        if (value['warehouseNo']?.toString() != warehouseNo) continue;
        final stockCode = value['stockCode']?.toString();
        if (stockCode != null) {
          estimates[stockCode] = ExpiryShelfMovementEstimate.fromJson(value);
        }
      }
    }
    final shownStocks = <String>{};
    return rawItems.whereType<Map<String, dynamic>>().map((value) {
      final stockCode = value['stockCode']?.toString() ?? '';
      final firstRow = shownStocks.add(stockCode);
      return ExpiryShelfListItem.fromJson(
        value,
        movementEstimate: firstRow ? estimates[stockCode] : null,
      );
    }).toList();
  }

  @override
  Future<void> addAction({
    required String accessToken,
    required String checkId,
    required String batchId,
    required String type,
    required String note,
  }) async {
    await _apiClient.postJsonMap(
      '/api/stok-islemleri/skt-raf-kontrolu/${Uri.encodeComponent(checkId)}/aksiyonlar',
      accessToken: accessToken,
      body: <String, dynamic>{'batchId': batchId, 'type': type, 'note': note},
    );
  }

  @override
  Future<void> createCheck({
    required String accessToken,
    required String clientRequestId,
    required String warehouseNo,
    required String stockCode,
    required String barcode,
    required String note,
    required List<Map<String, dynamic>> batches,
  }) async {
    await _apiClient.postJsonMap(
      '/api/stok-islemleri/skt-raf-kontrolu',
      accessToken: accessToken,
      body: <String, dynamic>{
        'clientRequestId': clientRequestId,
        'warehouseNo': int.tryParse(warehouseNo),
        'stockCode': stockCode,
        'barcode': barcode,
        'note': note.trim().isEmpty ? null : note.trim(),
        'batches': batches,
      },
    );
  }
}
