import 'package:furpa_merkez_terminal/core/network/api_client.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/core/storage/local_database.dart';
import 'package:furpa_merkez_terminal/core/storage/local_sqlite_database.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/models/warehouse_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/shipping_operations/outgoing_warehouse_shipments/data/models/outgoing_warehouse_shipment_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';

abstract class WarehouseAcceptancesRepository {
  Future<List<WarehouseAcceptanceListItem>> fetchAcceptances({
    required String accessToken,
    required WarehouseAcceptanceListFilter filter,
  });

  Future<WarehouseAcceptanceDetail> fetchAcceptanceDetail({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required String warehouseNo,
  });

  Future<WarehouseAcceptanceResult> acceptShipment({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required WarehouseAcceptanceRequest request,
  });

  Future<List<WarehouseAcceptanceDifferenceItem>> fetchDifferences({
    required String accessToken,
    required WarehouseAcceptanceDifferenceFilter filter,
  });
}

const warehouseLegacyDifferenceCode = 'WAREHOUSE_RECEIVING_LEGACY_DIFFERENCE';

bool isWarehouseLegacyDifference(ApiException? error) =>
    error?.statusCode == 409 &&
    error?.errorCode?.trim().toUpperCase() == warehouseLegacyDifferenceCode;

bool isDefiniteWarehouseAcceptanceRejection(ApiException error) {
  final code = error.errorCode?.trim().toUpperCase();
  if (error.recoveryState?.trim().isNotEmpty == true ||
      error.retryable == true ||
      const {
        'MIKRO_WRITE_IN_PROGRESS',
        'MIKRO_WRITE_OUTCOME_UNCONFIRMED',
        'MIKRO_WRITE_QUEUE_BUSY',
        'MIKRO_OFFICIAL_DOCUMENT_ALREADY_RECEIVED',
        'MIKRO_DOCUMENT_CONTENT_MISMATCH',
        'CLIENT_REQUEST_PAYLOAD_MISMATCH',
        warehouseLegacyDifferenceCode,
        'WAREHOUSE_RECEIVING_RETURN_PENDING',
        'SAFE_WRITE_REVIEW_CHECKING',
      }.contains(code)) {
    return false;
  }
  return error.statusCode == 400 || error.statusCode == 422;
}

abstract class WarehouseAcceptanceDifferenceReturnRepository {
  Future<WarehouseAcceptanceResult> retryDifferenceReturn({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required String warehouseNo,
  });
}

class ApiWarehouseAcceptancesRepository
    implements
        WarehouseAcceptancesRepository,
        BarcodeResolutionRepository,
        WarehouseAcceptanceDifferenceReturnRepository {
  const ApiWarehouseAcceptancesRepository({required ApiClient apiClient})
    : _apiClient = apiClient;

  final ApiClient _apiClient;

  @override
  Future<WarehouseAcceptanceResult> retryDifferenceReturn({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required String warehouseNo,
  }) async => WarehouseAcceptanceResult.fromJson(
    await _apiClient.postJsonMap(
      '/api/mal-kabul-islemleri/depo-mal-kabulleri/${Uri.encodeComponent(documentSerie)}/$documentOrderNo/fark-iadesi/yeniden-dene',
      accessToken: accessToken,
      queryParameters: {'warehouseNo': warehouseNo},
    ),
  );

  @override
  Future<BarcodeResolutionResult> resolveBarcode({
    required String accessToken,
    required BarcodeResolutionRequest request,
  }) => ApiBarcodeResolutionRepository(
    apiClient: _apiClient,
  ).resolveBarcode(accessToken: accessToken, request: request);

  @override
  Future<List<WarehouseAcceptanceListItem>> fetchAcceptances({
    required String accessToken,
    required WarehouseAcceptanceListFilter filter,
  }) async {
    final response = await _apiClient.getJsonList(
      '/api/mal-kabul-islemleri/depo-mal-kabulleri',
      accessToken: accessToken,
      queryParameters: filter.toQueryParameters(),
    );

    return response
        .map(
          (item) => WarehouseShipmentListItem.fromJson(
            item as JsonMap? ?? <String, dynamic>{},
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<WarehouseAcceptanceDetail> fetchAcceptanceDetail({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required String warehouseNo,
  }) async {
    final response = await _apiClient.getJsonMap(
      '/api/mal-kabul-islemleri/depo-mal-kabulleri/'
      '${Uri.encodeComponent(documentSerie)}/$documentOrderNo',
      accessToken: accessToken,
      queryParameters: <String, String>{'warehouseNo': warehouseNo},
    );

    return WarehouseAcceptanceDetail.fromJson(response);
  }

  @override
  Future<WarehouseAcceptanceResult> acceptShipment({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required WarehouseAcceptanceRequest request,
  }) async {
    final response = await _apiClient.postJsonMap(
      '/api/mal-kabul-islemleri/depo-mal-kabulleri/'
      '${Uri.encodeComponent(documentSerie)}/$documentOrderNo/kabul',
      accessToken: accessToken,
      body: request.toJson(),
    );

    return WarehouseAcceptanceResult.fromJson(response);
  }

  @override
  Future<List<WarehouseAcceptanceDifferenceItem>> fetchDifferences({
    required String accessToken,
    required WarehouseAcceptanceDifferenceFilter filter,
  }) async {
    final response = await _apiClient.getJsonList(
      '/api/mal-kabul-islemleri/mal-kabul-farklari',
      accessToken: accessToken,
      queryParameters: filter.toQueryParameters(),
    );

    return response
        .map(
          (item) => WarehouseAcceptanceDifferenceItem.fromJson(
            item as JsonMap? ?? <String, dynamic>{},
          ),
        )
        .toList(growable: false);
  }
}

// Acceptance evidence must survive general create-draft retention and count pruning.
class LocalWarehouseAcceptanceDraftRepository implements CreateDraftRepository {
  LocalWarehouseAcceptanceDraftRepository({LocalDatabase? database})
    : _providedDatabase = database;
  final LocalDatabase? _providedDatabase;
  late final LocalDatabase _database =
      _providedDatabase ?? LocalSqliteDatabase();
  static const storageKey = 'warehouse_acceptance_evidence_v1';

  @override
  Future<List<CreateDraft>> fetchDrafts({
    required String moduleKey,
    required String userId,
    required String warehouseNo,
  }) => runLocalTableOperation(
    _database,
    storageKey,
    () async => (await _database.readTable(storageKey))
        .map(CreateDraft.fromJson)
        .where(
          (d) =>
              d.moduleKey == moduleKey &&
              d.userId == userId &&
              d.warehouseNo == warehouseNo,
        )
        .toList(),
  );

  Future<void> _mutate(List<CreateDraft> Function(List<CreateDraft>) change) =>
      runLocalTableOperation(_database, storageKey, () async {
        List<Map<String, dynamic>> update(List<Map<String, dynamic>> rows) =>
            change(
              rows.map(CreateDraft.fromJson).toList(),
            ).map((d) => d.toJson()).toList();
        final db = _database;
        if (db is AtomicLocalDatabase) {
          await db.mutateTable(storageKey, update);
        } else {
          await db.writeTable(
            storageKey,
            update(await db.readTable(storageKey)),
          );
        }
      });

  @override
  Future<void> saveDraft(CreateDraft draft) =>
      _mutate((rows) => [draft, ...rows.where((d) => d.id != draft.id)]);
  @override
  Future<void> deleteDraft(String id) =>
      _mutate((rows) => rows.where((d) => d.id != id).toList());
  @override
  Future<void> deleteDrafts({
    required String moduleKey,
    required String userId,
    required String warehouseNo,
  }) => _mutate(
    (rows) => rows
        .where(
          (d) =>
              d.moduleKey != moduleKey ||
              d.userId != userId ||
              d.warehouseNo != warehouseNo,
        )
        .toList(),
  );
}
