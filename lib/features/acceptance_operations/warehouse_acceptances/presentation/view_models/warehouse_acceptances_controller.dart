import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/core/utils/default_filter_dates.dart';
import 'package:furpa_merkez_terminal/core/utils/request_epoch.dart';
import 'package:furpa_merkez_terminal/core/utils/safe_change_notifier.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/models/warehouse_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/warehouse_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/shared/utils/post_create_refresh.dart';

class WarehouseAcceptancesController extends ChangeNotifier
    with SafeChangeNotifier {
  WarehouseAcceptancesController({
    required WarehouseAcceptancesRepository repository,
    required String accessToken,
    required String defaultWarehouseNo,
  }) : _repository = repository,
       _accessToken = accessToken,
       _defaultWarehouseNo = defaultWarehouseNo;

  final WarehouseAcceptancesRepository _repository;
  final String _accessToken;
  final String _defaultWarehouseNo;
  final RequestEpoch _listEpoch = RequestEpoch();
  final RequestEpoch _detailEpoch = RequestEpoch();

  DateTime _startDate = defaultFilterStartDate();
  DateTime _endDate = defaultFilterEndDate();
  String _warehouseNo = '';
  bool _isLoadingList = false;
  bool _isLoadingDetail = false;
  bool _isSubmitting = false;
  String? _listError;
  String? _detailError;
  String? _submitError;
  ApiException? _submitApiError;
  WarehouseAcceptanceListItem? _submitTarget;
  List<WarehouseAcceptanceListItem> _acceptances =
      const <WarehouseAcceptanceListItem>[];
  WarehouseAcceptanceListItem? _selectedAcceptance;
  WarehouseAcceptanceDetail? _selectedAcceptanceDetail;
  WarehouseAcceptanceResult? _lastAcceptanceResult;

  DateTime get startDate => _startDate;
  DateTime get endDate => _endDate;
  String get warehouseNo => _warehouseNo;
  bool get isLoadingList => _isLoadingList;
  bool get isLoadingDetail => _isLoadingDetail;
  bool get isSubmitting => _isSubmitting;
  String? get listError => _listError;
  String? get detailError => _detailError;
  String? get submitError => _submitError;
  ApiException? get submitApiError => _submitApiError;
  List<WarehouseAcceptanceListItem> get acceptances => _acceptances;
  WarehouseAcceptanceListItem? get selectedAcceptance => _selectedAcceptance;
  WarehouseAcceptanceDetail? get selectedAcceptanceDetail =>
      _selectedAcceptanceDetail;
  WarehouseAcceptanceResult? get lastAcceptanceResult => _lastAcceptanceResult;

  void clearSelection() {
    _detailEpoch.invalidate();
    _selectedAcceptance = null;
    _selectedAcceptanceDetail = null;
    _detailError = null;
    _submitError = null;
    _submitApiError = null;
    _isLoadingDetail = false;
    notifySafely();
  }

  void restoreAcceptance(
    WarehouseAcceptanceListItem item,
    WarehouseAcceptanceDetail detail,
  ) {
    _detailEpoch.invalidate();
    _selectedAcceptance = item;
    _selectedAcceptanceDetail = detail;
    _detailError = null;
    _submitError = null;
    _submitApiError = null;
    _isLoadingDetail = false;
    notifySafely();
  }

  Future<void> loadAcceptances({
    bool preserveLastAcceptanceResult = false,
    String? preferredDocumentSerie,
    int? preferredDocumentOrderNo,
  }) async {
    final listRequestId = _listEpoch.next();
    final selectionAtLoad = _detailEpoch.next();
    _isLoadingList = true;
    _listError = null;
    if (!preserveLastAcceptanceResult) {
      _lastAcceptanceResult = null;
    }
    notifySafely();

    try {
      final items = await _repository.fetchAcceptances(
        accessToken: _accessToken,
        filter: WarehouseAcceptanceListFilter(
          startDate: _startDate,
          endDate: _endDate,
          warehouseNo: _warehouseNo.trim().isEmpty ? null : _warehouseNo,
        ),
      );
      if (!_listEpoch.isCurrent(listRequestId)) {
        return;
      }

      _acceptances = items;
      // A draft can be resumed while the initial list request is in flight.
      if (!_detailEpoch.isCurrent(selectionAtLoad)) {
        _isLoadingList = false;
        notifySafely();
        return;
      }
      _selectedAcceptance = _findPreferredAcceptance(
        items,
        preferredDocumentSerie: preferredDocumentSerie,
        preferredDocumentOrderNo: preferredDocumentOrderNo,
      );
      _selectedAcceptanceDetail = null;
      _detailError = null;
      _submitError = null;
      _isLoadingList = false;
      notifySafely();

      if (_selectedAcceptance case final selectedAcceptance?) {
        await selectAcceptance(selectedAcceptance);
      }
    } on ApiException catch (error) {
      if (!_listEpoch.isCurrent(listRequestId)) {
        return;
      }
      _acceptances = const <WarehouseAcceptanceListItem>[];
      if (_detailEpoch.isCurrent(selectionAtLoad)) {
        _selectedAcceptance = null;
        _selectedAcceptanceDetail = null;
      }
      _isLoadingList = false;
      _listError = error.message;
      notifySafely();
    }
  }

  Future<void> selectAcceptance(
    WarehouseAcceptanceListItem item, {
    WarehouseAcceptanceDetail? countedDetail,
  }) async {
    final detailRequestId = _detailEpoch.next();
    _selectedAcceptance = item;
    _selectedAcceptanceDetail = null;
    _detailError = null;
    _submitError = null;
    _submitApiError = null;
    _isLoadingDetail = true;
    notifySafely();

    try {
      final detail = await _repository.fetchAcceptanceDetail(
        accessToken: _accessToken,
        documentSerie: item.documentSerie,
        documentOrderNo: item.documentOrderNo,
        warehouseNo: _effectiveWarehouseNo,
      );
      if (!_detailEpoch.isCurrent(detailRequestId)) {
        return;
      }
      if (countedDetail != null && !_matchesCount(countedDetail, detail)) {
        _detailError =
            'Sevk bilgileri değişti. Sayım korundu. Evrakı kontrol etmeden kabul yapılamaz.';
      } else {
        _selectedAcceptanceDetail = detail;
      }
      _isLoadingDetail = false;
      notifySafely();
    } catch (error) {
      if (!_detailEpoch.isCurrent(detailRequestId)) {
        return;
      }
      _selectedAcceptanceDetail = null;
      if (error is ApiException && error.statusCode == 404) {
        _removePending(item);
        _selectedAcceptance = null;
        _detailError =
            'Evrak bekleyenler listesinde yok. Kabul edilmiş olabilir. Listeyi kontrol edin.';
      } else {
        _detailError = error is ApiException
            ? error.message
            : 'Evrak doğrulanamadı. Bağlantıyı kontrol edip tekrar deneyin.';
      }
      _isLoadingDetail = false;
      notifySafely();
    }
  }

  // E-irsaliye boşken başlatılan sayım, yalnız aynı sevk satırları için geçerli.
  static bool _matchesCount(
    WarehouseAcceptanceDetail counted,
    WarehouseAcceptanceDetail current,
  ) {
    final a = counted.header;
    final b = current.header;
    if (a.documentSerie != b.documentSerie ||
        a.documentOrderNo != b.documentOrderNo ||
        a.sourceWarehouseNo != b.sourceWarehouseNo ||
        a.targetWarehouseNo != b.targetWarehouseNo ||
        a.isReturn != b.isReturn ||
        counted.items.length != current.items.length) {
      return false;
    }
    final lines = {for (final row in counted.items) row.movementGuid: row};
    for (final row in current.items) {
      final old = lines.remove(row.movementGuid);
      if (old == null ||
          row.movementGuid.trim().isEmpty ||
          old.stockCode != row.stockCode ||
          old.unitPointer != row.unitPointer ||
          old.unitName != row.unitName ||
          old.partyCode != row.partyCode ||
          old.lotNo != row.lotNo ||
          old.quantity != row.quantity) {
        return false;
      }
    }
    return lines.isEmpty;
  }

  Future<void> updateFilters({
    required DateTime startDate,
    required DateTime endDate,
    required String warehouseNo,
  }) async {
    _startDate = _normalizedDate(startDate);
    _endDate = _normalizedDate(endDate);
    _warehouseNo = warehouseNo.trim();
    await loadAcceptances();
  }

  Future<WarehouseAcceptanceResult?> acceptShipment(
    WarehouseAcceptanceRequest request,
  ) async {
    if (_isLoadingDetail ||
        _detailError != null ||
        _isSubmitting ||
        (_submitTarget == _selectedAcceptance &&
            isWarehouseLegacyDifference(_submitApiError))) {
      return null;
    }

    final currentSelection = _selectedAcceptance;

    if (currentSelection == null) {
      _submitError = 'Mal kabul icin once bir bekleyen sevk secilmeli.';
      notifySafely();
      return null;
    }

    _isSubmitting = true;
    _submitTarget = currentSelection;
    _submitError = null;
    _submitApiError = null;
    notifySafely();

    final quantities = {
      for (final line in request.lines)
        line.movementGuid: line.receivedQuantity,
    };
    final expectedMissingQuantity =
        _selectedAcceptanceDetail?.items.fold<double>(0, (total, line) {
          final missing = line.quantity - (quantities[line.movementGuid] ?? 0);
          return total + (missing > 0.000001 ? missing : 0);
        }) ??
        0;
    try {
      final response = await _repository.acceptShipment(
        accessToken: _accessToken,
        documentSerie: currentSelection.documentSerie,
        documentOrderNo: currentSelection.documentOrderNo,
        request: request,
      );
      final result = response.forRequest(
        request,
        expectedMissingQuantity: expectedMissingQuantity,
      );

      if (!result.isComplete) {
        _submitError =
            result.differenceReturn?.message ??
            'Kabul kaydedildi; fark iadesi bekliyor. Ayni istegi tekrar deneyin.';
        _isSubmitting = false;
        notifySafely();
        return result;
      }
      _lastAcceptanceResult = result;
      _isSubmitting = false;
      notifySafely();

      refreshAfterSuccessfulCreate(
        () => loadAcceptances(preserveLastAcceptanceResult: true),
      );

      return result;
    } on ApiException catch (error) {
      _isSubmitting = false;
      if (isWarehouseLegacyDifference(error)) {
        _removePending(currentSelection);
      }
      _submitError = _selectedAcceptance == currentSelection
          ? error.message
          : null;
      _submitApiError = error;
      notifySafely();
      return null;
    } finally {
      if (_isSubmitting) {
        _isSubmitting = false;
        notifySafely();
      }
    }
  }

  void _removePending(WarehouseAcceptanceListItem item) {
    _acceptances = _acceptances
        .where(
          (other) =>
              other.documentSerie != item.documentSerie ||
              other.documentOrderNo != item.documentOrderNo ||
              other.sourceWarehouseNo != item.sourceWarehouseNo ||
              other.targetWarehouseNo != item.targetWarehouseNo ||
              other.isReturn != item.isReturn,
        )
        .toList(growable: false);
  }

  String get _effectiveWarehouseNo {
    if (_warehouseNo.trim().isNotEmpty) {
      return _warehouseNo.trim();
    }

    return _defaultWarehouseNo;
  }

  static DateTime _normalizedDate(DateTime value) {
    return DateTime(value.year, value.month, value.day);
  }

  WarehouseAcceptanceListItem? _findPreferredAcceptance(
    List<WarehouseAcceptanceListItem> items, {
    String? preferredDocumentSerie,
    int? preferredDocumentOrderNo,
  }) {
    if (preferredDocumentSerie == null || preferredDocumentOrderNo == null) {
      return null;
    }

    for (final item in items) {
      if (item.documentSerie == preferredDocumentSerie &&
          item.documentOrderNo == preferredDocumentOrderNo) {
        return item;
      }
    }

    return null;
  }
}
