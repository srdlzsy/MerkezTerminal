import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:furpa_merkez_terminal/core/config/app_config.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/green_grocer/product_cases/data/green_grocer_product_cases_repository.dart';
import 'package:furpa_merkez_terminal/features/order_operations/received_warehouse_orders/data/received_warehouse_orders_repository.dart';
import 'package:furpa_merkez_terminal/features/order_operations/shared/data/models/warehouse_order_models.dart';
import 'package:furpa_merkez_terminal/features/shipping_operations/outgoing_warehouse_shipments/data/models/outgoing_warehouse_shipment_models.dart';
import 'package:furpa_merkez_terminal/features/shipping_operations/outgoing_warehouse_shipments/data/outgoing_warehouse_shipments_repository.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_session.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_warehouse_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_controller.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';
import 'package:furpa_merkez_terminal/shared/utils/client_request_id.dart';
import 'package:furpa_merkez_terminal/shared/utils/create_form_validation.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_document_line_order.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_feedback.dart';
import 'package:furpa_merkez_terminal/shared/widgets/barcode_camera_scan_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/section_card.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_create_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_line_filters.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_save_summary.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

enum _ShipmentCreateMode { manual, orderLinked }

enum _GreenGrocerShipmentSeverity { normal, warning, critical }

enum _LinkedShipmentFilter { all, pending, scanned, exceeded }

const _allProductsScanned = 'Tüm ürünler okutuldu';

const double _maxShipmentLineQuantity = 10000;
const List<TextInputFormatter> _shipmentQuantityInputFormatters =
    <TextInputFormatter>[_ShipmentQuantityInputFormatter()];
final RegExp _barcodeLikeQuantityPattern = RegExp(r'^\d{8,}$');

class OutgoingWarehouseShipmentCreateSheet extends StatefulWidget {
  const OutgoingWarehouseShipmentCreateSheet({
    super.key,
    required this.repository,
    required this.receivedWarehouseOrdersRepository,
    required this.accessToken,
    required this.defaultWarehouseNo,
    required this.mobileWarehouseCatalogRepository,
    this.greenGrocerProductCasesRepository,
    this.draft,
    this.draftRepository,
    this.initialOrderLinked = false,
    this.autoOpenOrderPicker = false,
  });

  final OutgoingWarehouseShipmentsRepository repository;
  final ReceivedWarehouseOrdersRepository receivedWarehouseOrdersRepository;
  final String accessToken;
  final String defaultWarehouseNo;
  final MobileWarehouseCatalogLocalRepository mobileWarehouseCatalogRepository;
  final GreenGrocerProductCasesRepository? greenGrocerProductCasesRepository;
  final CreateDraft? draft;
  final CreateDraftRepository? draftRepository;
  final bool initialOrderLinked;
  final bool autoOpenOrderPicker;

  @override
  State<OutgoingWarehouseShipmentCreateSheet> createState() =>
      _OutgoingWarehouseShipmentCreateSheetState();
}

class _OutgoingWarehouseShipmentCreateSheetState
    extends State<OutgoingWarehouseShipmentCreateSheet>
    with CreateFormValidation {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _targetWarehouseNoController;
  late final TextEditingController _transitWarehouseNoController;
  late final TextEditingController _documentNoController;
  late final TextEditingController _descriptionController;
  late DateTime _movementDate;
  late DateTime _documentDate;
  late _ShipmentCreateMode _mode;
  late List<_ManualShipmentLineDraft> _manualLines;
  late final String _clientRequestId;
  List<_LinkedShipmentLineDraft> _linkedLines = <_LinkedShipmentLineDraft>[];
  WarehouseLookupItem? _selectedTargetWarehouse;
  _SelectedWarehouseOrder? _selectedOrder;
  _LinkedShipmentFilter _linkedFilter = _LinkedShipmentFilter.pending;
  String? _validationMessage;
  final ScrollController _scrollController = ScrollController();
  late final CreateDraftSession _draftSession;
  String? _lastAddedProductKey;
  GreenGrocerProductCaseCapabilities? _greenGrocerCapabilities;
  late final Future<void> _greenGrocerCapabilitiesLoad;
  bool _isGreenGrocerCapabilitiesLoading = false;
  bool _isSetupExpanded = false;
  final TerminalLineAccordionController _accordionController =
      TerminalLineAccordionController();

  bool get _hasTargetWarehouseSelection {
    return _selectedTargetWarehouse != null ||
        (int.tryParse(_targetWarehouseNoController.text.trim()) ?? 0) > 0;
  }

  @override
  void initState() {
    super.initState();
    final payload = widget.draft?.payload ?? const <String, dynamic>{};
    _clientRequestId = resolveDraftClientRequestId(payload);
    _targetWarehouseNoController = TextEditingController(
      text: payload['targetWarehouseNo']?.toString() ?? '',
    );
    _transitWarehouseNoController = TextEditingController(
      text: payload['transitWarehouseNo']?.toString() ?? '60',
    );
    _documentNoController = TextEditingController(
      text: payload['documentNo']?.toString() ?? '',
    );
    _descriptionController = TextEditingController(
      text: payload['description']?.toString() ?? '',
    );
    final today = _normalizedDate(DateTime.now());
    _movementDate =
        DateTime.tryParse(payload['movementDate']?.toString() ?? '') ?? today;
    _documentDate =
        DateTime.tryParse(payload['documentDate']?.toString() ?? '') ?? today;
    _refreshAutomaticDates(today);
    final savedMode = payload['mode']?.toString();
    _mode = savedMode == 'orderLinked'
        ? _ShipmentCreateMode.orderLinked
        : savedMode == 'manual'
        ? _ShipmentCreateMode.manual
        : widget.initialOrderLinked
        ? _ShipmentCreateMode.orderLinked
        : _ShipmentCreateMode.manual;
    final warehouseJson = _shipmentDraftMap(payload['selectedTargetWarehouse']);
    if (warehouseJson != null) {
      _selectedTargetWarehouse = WarehouseLookupItem.fromJson(warehouseJson);
    }
    final selectedOrderJson = _shipmentDraftMap(payload['selectedOrder']);
    if (selectedOrderJson != null) {
      _selectedOrder = _SelectedWarehouseOrder.fromDraftJson(selectedOrderJson);
    }
    _draftSession = CreateDraftSession(
      onPersistenceChanged: (error) {
        if (mounted) {
          TerminalCreateSubmitScope.reportDraftPersistence(
            context,
            error,
            retry: _draftSession.flush,
          );
        }
      },
      draft: widget.draft,
      repository: widget.draftRepository,
      hasContent: _hasDraftContent,
      buildPayload: _buildDraftPayload,
      buildTitle: () => _selectedTargetWarehouse == null
          ? 'Yeni Giden Depolar Arasi Sevk'
          : 'Depo Sevk - ${_selectedTargetWarehouse!.warehouseName}',
    );
    final rawManualLines = payload['manualLines'];
    _manualLines = rawManualLines is List
        ? rawManualLines
              .map(_shipmentDraftMap)
              .whereType<Map<String, dynamic>>()
              .map(_createManualLine)
              .toList(growable: true)
        : <_ManualShipmentLineDraft>[];
    _ensureFreshManualEntryLine();
    final rawLinkedLines = payload['linkedLines'];
    _linkedLines = rawLinkedLines is List
        ? rawLinkedLines
              .map(_shipmentDraftMap)
              .whereType<Map<String, dynamic>>()
              .map(
                (line) => _LinkedShipmentLineDraft.fromDraftJson(
                  line,
                  onChanged: _draftSession.scheduleSave,
                ),
              )
              .toList(growable: true)
        : <_LinkedShipmentLineDraft>[];
    if (_mode == _ShipmentCreateMode.orderLinked && _selectedOrder != null) {
      _restoreMissingSelectedOrderLines();
      _ensureFreshLinkedEntryLine();
    }
    _draftSession.listenTo(<TextEditingController>[
      _targetWarehouseNoController,
      _transitWarehouseNoController,
      _documentNoController,
      _descriptionController,
    ]);
    _isGreenGrocerCapabilitiesLoading =
        widget.greenGrocerProductCasesRepository != null;
    _greenGrocerCapabilitiesLoad = _loadGreenGrocerCapabilities();
    if (widget.autoOpenOrderPicker &&
        _mode == _ShipmentCreateMode.orderLinked &&
        _selectedOrder == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_openInitialOrderPicker());
      });
    }
  }

  Future<void> _openInitialOrderPicker() async {
    await _greenGrocerCapabilitiesLoad;
    if (mounted &&
        _mode == _ShipmentCreateMode.orderLinked &&
        _selectedOrder == null) {
      await _pickWarehouseOrder();
    }
  }

  Future<void> _loadGreenGrocerCapabilities() async {
    final repository = widget.greenGrocerProductCasesRepository;
    if (repository == null) {
      return;
    }

    try {
      final capabilities = await repository
          .getCapabilities(accessToken: widget.accessToken)
          .timeout(AppConfig.barcodeLookupTimeout);
      if (mounted) {
        setState(() => _greenGrocerCapabilities = capabilities);
      }
    } on Object {
      // Older API releases may not expose capabilities yet. The API still
      // validates shipment safety; keep the legacy terminal fallback here.
    } finally {
      if (mounted) {
        setState(() => _isGreenGrocerCapabilitiesLoading = false);
      }
    }
  }

  @override
  void dispose() {
    _draftSession.dispose();
    _accordionController.dispose();
    _scrollController.dispose();
    _targetWarehouseNoController.dispose();
    _transitWarehouseNoController.dispose();
    _documentNoController.dispose();
    _descriptionController.dispose();
    for (final line in _manualLines) {
      line.dispose();
    }
    for (final line in _linkedLines) {
      line.dispose();
    }
    super.dispose();
  }

  _ManualShipmentLineDraft _createManualLine([Map<String, dynamic>? draft]) {
    return _ManualShipmentLineDraft(
      draft: draft,
      onChanged: _draftSession.scheduleSave,
    );
  }

  bool _hasDraftContent() {
    return _selectedTargetWarehouse != null ||
        _selectedOrder != null ||
        _targetWarehouseNoController.text.trim().isNotEmpty ||
        _transitWarehouseNoController.text.trim() != '60' ||
        _documentNoController.text.trim().isNotEmpty ||
        _descriptionController.text.trim().isNotEmpty ||
        _manualLines.any((line) => line.hasContent) ||
        _linkedLines.any((line) => line.hasContent);
  }

  Map<String, dynamic> _buildDraftPayload() {
    return <String, dynamic>{
      'clientRequestId': _clientRequestId,
      'targetWarehouseNo': _targetWarehouseNoController.text,
      'transitWarehouseNo': _transitWarehouseNoController.text,
      'documentNo': _documentNoController.text,
      'description': _descriptionController.text,
      'movementDate': _movementDate.toIso8601String(),
      'documentDate': _documentDate.toIso8601String(),
      'mode': _mode == _ShipmentCreateMode.orderLinked
          ? 'orderLinked'
          : 'manual',
      'selectedTargetWarehouse': _selectedTargetWarehouse == null
          ? null
          : _shipmentWarehouseJson(_selectedTargetWarehouse!),
      'selectedOrder': _selectedOrder?.toDraftJson(),
      'manualLines': _manualLines
          .where((line) => line.hasContent)
          .map((line) => line.toDraftJson())
          .toList(growable: false),
      'linkedLines': _linkedLines
          .where((line) => line.hasContent)
          .map((line) => line.toDraftJson())
          .toList(growable: false),
    };
  }

  Future<void> _selectTargetWarehouse() async {
    final warehouse = await showModalBottomSheet<WarehouseLookupItem>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        return _WarehouseLookupSheet(
          repository: widget.repository,
          accessToken: widget.accessToken,
          mobileWarehouseCatalogRepository:
              widget.mobileWarehouseCatalogRepository,
        );
      },
    );

    if (warehouse == null || !mounted) {
      return;
    }

    setState(() {
      _selectedTargetWarehouse = warehouse;
      _targetWarehouseNoController.text = warehouse.warehouseNo.toString();
      _selectedOrder = null;
      for (final line in _linkedLines) {
        line.dispose();
      }
      _linkedLines = <_LinkedShipmentLineDraft>[];
      _validationMessage = null;
    });
    _draftSession.scheduleSave();

    if (_mode == _ShipmentCreateMode.orderLinked) {
      await _pickWarehouseOrder();
    } else {
      _focusFreshManualEntryLine();
    }
  }

  Future<void> _pickWarehouseOrder() async {
    await _greenGrocerCapabilitiesLoad;
    if (!mounted) {
      return;
    }

    final targetWarehouseNo = _parseInt(_targetWarehouseNoController.text);
    final initialTargetWarehouseNo =
        targetWarehouseNo != null && targetWarehouseNo > 0
        ? targetWarehouseNo.toString()
        : '';

    final selectedOrder = await showModalBottomSheet<_SelectedWarehouseOrder>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        return _WarehouseOrderPickerSheet(
          repository: widget.receivedWarehouseOrdersRepository,
          accessToken: widget.accessToken,
          currentWarehouseNo: widget.defaultWarehouseNo,
          targetWarehouseNo: initialTargetWarehouseNo,
        );
      },
    );

    if (selectedOrder == null || !mounted) {
      return;
    }

    final orderedItems =
        selectedOrder.detail.items
            .where(_shouldIncludeOrderItemForShipment)
            .toList(growable: false)
          ..sort(_compareOrderItemsByStockName);
    final linkedLines = orderedItems
        .map(_createLinkedOrderLine)
        .toList(growable: false);

    if (linkedLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Secilen sipariste sevke baglanabilecek acik satir bulunamadi.',
          ),
        ),
      );
      return;
    }

    final resolvedTarget = _resolveOrderTargetWarehouse(
      selectedOrder.item,
      currentWarehouseNo: widget.defaultWarehouseNo,
    );

    final currentWarehouseNo = _parseInt(widget.defaultWarehouseNo);
    final isTargetSameAsSource =
        resolvedTarget != null &&
        currentWarehouseNo != null &&
        resolvedTarget.warehouseNo == currentWarehouseNo;

    setState(() {
      if (resolvedTarget != null) {
        _selectedTargetWarehouse = resolvedTarget;
        _targetWarehouseNoController.text = resolvedTarget.warehouseNo
            .toString();
      }
      if (resolvedTarget == null || isTargetSameAsSource) {
        _isSetupExpanded = true;
      }
      for (final line in _linkedLines) {
        line.dispose();
      }
      _selectedOrder = selectedOrder;
      _linkedFilter = _LinkedShipmentFilter.pending;
      _linkedLines = linkedLines;
      _ensureFreshLinkedEntryLine();
      _validationMessage = isTargetSameAsSource
          ? 'Hedef depo, kaynak depo ile ayni olamaz.'
          : null;
    });
    _draftSession.scheduleSave();
    _focusFreshLinkedEntryLine();
  }

  static WarehouseLookupItem? _resolveOrderTargetWarehouse(
    WarehouseOrderListItem item, {
    required String currentWarehouseNo,
  }) {
    final currentNo = int.tryParse(currentWarehouseNo.trim());
    final candidates = <(int, String)>[
      (item.relatedWarehouseNo, item.relatedWarehouseName),
      (item.outWarehouseNo, item.outWarehouseName),
      (item.inWarehouseNo, item.inWarehouseName),
    ];

    for (final (no, name) in candidates) {
      if (no > 0 && no != currentNo) {
        return WarehouseLookupItem(
          warehouseNo: no,
          warehouseName: name.trim().isEmpty ? 'Depo $no' : name.trim(),
          address: '',
          district: '',
          province: '',
        );
      }
    }

    for (final (no, name) in candidates) {
      if (no > 0) {
        return WarehouseLookupItem(
          warehouseNo: no,
          warehouseName: name.trim().isEmpty ? 'Depo $no' : name.trim(),
          address: '',
          district: '',
          province: '',
        );
      }
    }

    return null;
  }

  _LinkedShipmentLineDraft _createLinkedOrderLine(
    WarehouseOrderDetailItem item,
  ) {
    final line = _LinkedShipmentLineDraft.fromOrderItem(
      item,
      onChanged: _draftSession.scheduleSave,
    );
    if (_isGreenGrocerShipmentLine(line)) {
      line.clearShipmentQuantity();
    }
    return line;
  }

  void _restoreMissingSelectedOrderLines() {
    final selectedOrder = _selectedOrder;
    if (selectedOrder == null) {
      return;
    }

    final existingLineGuids = _linkedLines
        .map((line) => line.lineGuid.trim().toLowerCase())
        .where((guid) => guid.isNotEmpty)
        .toSet();
    final missingItems =
        selectedOrder.detail.items
            .where(_shouldIncludeOrderItemForShipment)
            .where((item) {
              final guid = item.lineGuid.trim().toLowerCase();
              return guid.isNotEmpty && !existingLineGuids.contains(guid);
            })
            .toList(growable: false)
          ..sort(_compareOrderItemsByStockName);

    _linkedLines.addAll(missingItems.map(_createLinkedOrderLine));
  }

  Future<void> _pickProduct(_ManualShipmentLineDraft line) async {
    await TerminalCreateSubmitScope.runLookup(
      context,
      () => _pickProductUnlocked(line),
    );
  }

  Future<void> _pickProductUnlocked(_ManualShipmentLineDraft line) async {
    if (!_hasTargetWarehouseSelection) {
      setState(() {
        line.setLookupStatus(
          'Urun aramasi icin once hedef depo secilmeli.',
          isError: true,
        );
      });
      _showFeedback('Once hedef depo secin, sonra kalem okutun.');
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    setState(() {
      line.setLookupStatus('Urun arama penceresi aciliyor.');
    });

    final query = line.barcodeController.text.trim();
    if (await _tryResolveManualBarcode(line, query)) {
      return;
    }

    ProductLookupItem? product;
    if (query.length >= 2) {
      try {
        final products = await widget.repository.searchProducts(
          accessToken: widget.accessToken,
          warehouseNo: widget.defaultWarehouseNo,
          query: query,
        );
        if (products.length == 1) {
          product = products.single;
        }
      } catch (_) {
        product = null;
      }
    }

    if (!mounted) {
      return;
    }

    product ??= await showModalBottomSheet<ProductLookupItem>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        return _ProductLookupSheet(
          repository: widget.repository,
          accessToken: widget.accessToken,
          warehouseNo: widget.defaultWarehouseNo,
          initialQuery: line.barcodeController.text,
        );
      },
    );

    if (product == null || !mounted) {
      if (mounted) {
        setState(() {
          line.clearLookupStatus();
        });
        _refocusLine(line.barcodeFocusNode);
      }
      return;
    }
    final pickedProduct = product;

    if (_increasePendingManualQuantityIfSameProduct(line, pickedProduct)) {
      _draftSession.scheduleSave();
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    final entryLine = await _commitPendingManualEntryBeforeNextProduct(line);
    if (entryLine == null) {
      return;
    }

    setState(() {
      entryLine.applyProduct(pickedProduct);
      entryLine.setLookupStatus(
        'Secildi: ${pickedProduct.stockCode} | ${pickedProduct.stockName}',
      );
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.barcodeFocusNode);
  }

  Future<void> _pickLinkedProduct(_LinkedShipmentLineDraft line) async {
    await TerminalCreateSubmitScope.runLookup(
      context,
      () => _pickLinkedProductUnlocked(line),
    );
  }

  Future<void> _pickLinkedProductUnlocked(_LinkedShipmentLineDraft line) async {
    if (!_hasTargetWarehouseSelection) {
      setState(() {
        line.setLookupStatus(
          'Urun aramasi icin once hedef depo secilmeli.',
          isError: true,
        );
      });
      _showFeedback('Once hedef depo secin, sonra kalem okutun.');
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    setState(() {
      line.setLookupStatus('Urun arama penceresi aciliyor.');
    });

    final query = line.barcodeController.text.trim();
    if (await _tryResolveLinkedBarcode(line, query)) {
      return;
    }

    ProductLookupItem? product;
    if (query.length >= 2) {
      try {
        final products = await widget.repository.searchProducts(
          accessToken: widget.accessToken,
          warehouseNo: widget.defaultWarehouseNo,
          query: query,
        );
        if (products.length == 1) {
          product = products.single;
        }
      } catch (_) {
        product = null;
      }
    }

    if (!mounted) {
      return;
    }

    product ??= await showModalBottomSheet<ProductLookupItem>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        return _ProductLookupSheet(
          repository: widget.repository,
          accessToken: widget.accessToken,
          warehouseNo: widget.defaultWarehouseNo,
          initialQuery: line.barcodeController.text,
        );
      },
    );

    if (product == null || !mounted) {
      if (mounted) {
        setState(() {
          line.clearLookupStatus();
        });
        _refocusLine(line.barcodeFocusNode);
      }
      return;
    }
    final pickedProduct = product;

    if (_increasePendingLinkedQuantityIfSameProduct(line, pickedProduct)) {
      _draftSession.scheduleSave();
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    final entryLine = await _commitPendingLinkedEntryBeforeNextProduct(line);
    if (entryLine == null) {
      return;
    }

    setState(() {
      entryLine.applyProduct(pickedProduct);
      entryLine.setLookupStatus(
        'Secildi: ${pickedProduct.stockCode} | ${pickedProduct.stockName}',
      );
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.barcodeFocusNode);
  }

  Future<bool> _tryResolveManualBarcode(
    _ManualShipmentLineDraft line,
    String query,
  ) async {
    if (!looksLikeDirectBarcodeInput(query)) {
      return false;
    }
    final barcodeRequestId = ++line.barcodeRequestId;

    setState(() {
      line.setLookupStatus('Barkod cozumleniyor: $query', isLoading: true);
    });

    final attempt = await _resolveShipmentBarcode(query);
    if (!mounted || barcodeRequestId != line.barcodeRequestId) {
      return true;
    }

    if (attempt.shouldFallback) {
      setState(line.clearLookupStatus);
      return false;
    }
    if (attempt.errorMessage != null) {
      setState(
        () => line.setLookupStatus(attempt.errorMessage!, isError: true),
      );
      _showFeedback(attempt.errorMessage!, tone: TerminalFeedbackTone.error);
      unawaited(TerminalFeedback.error());
      _refocusLine(line.barcodeFocusNode);
      return true;
    }

    final resolution = attempt.result;
    if (resolution == null) {
      _refocusLine(line.barcodeFocusNode);
      return true;
    }

    return _applyResolvedManualBarcode(line, resolution);
  }

  Future<bool> _tryResolveLinkedBarcode(
    _LinkedShipmentLineDraft line,
    String query,
  ) async {
    if (!looksLikeDirectBarcodeInput(query)) {
      return false;
    }
    final barcodeRequestId = ++line.barcodeRequestId;

    setState(() {
      line.setLookupStatus('Barkod cozumleniyor: $query', isLoading: true);
    });

    final attempt = await _resolveShipmentBarcode(query);
    if (!mounted || barcodeRequestId != line.barcodeRequestId) {
      return true;
    }

    if (attempt.shouldFallback) {
      setState(line.clearLookupStatus);
      return false;
    }
    if (attempt.errorMessage != null) {
      setState(
        () => line.setLookupStatus(attempt.errorMessage!, isError: true),
      );
      _showFeedback(attempt.errorMessage!, tone: TerminalFeedbackTone.error);
      unawaited(TerminalFeedback.error());
      _refocusLine(line.barcodeFocusNode);
      return true;
    }

    final resolution = attempt.result;
    if (resolution == null) {
      _refocusLine(line.barcodeFocusNode);
      return true;
    }

    return _applyResolvedLinkedBarcode(line, resolution);
  }

  Future<_BarcodeResolutionAttempt> _resolveShipmentBarcode(
    String barcode,
  ) async {
    try {
      return _BarcodeResolutionAttempt.resolved(
        await widget.repository.resolveBarcode(
          accessToken: widget.accessToken,
          request: BarcodeResolutionRequest(
            barcode: barcode,
            warehouseNo: widget.defaultWarehouseNo,
            operationType: 'shipment',
            screenCode: 'giden-depolar-arasi-sevkler',
            targetWarehouseNo: _targetWarehouseNoController.text,
          ),
        ),
      );
    } on ApiException catch (error) {
      if (error.statusCode == 404) {
        return const _BarcodeResolutionAttempt.fallback();
      }

      return _BarcodeResolutionAttempt.handledError(
        error.detail ?? error.title,
      );
    }
  }

  Future<bool> _applyResolvedManualBarcode(
    _ManualShipmentLineDraft line,
    BarcodeResolutionResult resolution,
  ) async {
    if (!_isResolutionUsable(resolution, line.setLookupStatus)) {
      _refocusLine(line.barcodeFocusNode);
      return true;
    }

    final product = ProductLookupItem.fromBarcodeResolution(resolution);
    final addedQuantity = resolution.suggestedQuantity;
    final quantityStep = _quantityStepForResolution(resolution);
    if (!_validateResolvedShipmentQuantity(
      addedQuantity,
      line.setLookupStatus,
      line.barcodeFocusNode,
    )) {
      return true;
    }
    if (_increasePendingManualQuantityIfSameProduct(
      line,
      product,
      addedQuantity: addedQuantity,
      quantityStep: quantityStep,
    )) {
      _draftSession.scheduleSave();
      _refocusLine(line.barcodeFocusNode);
      return true;
    }

    final entryLine = await _commitPendingManualEntryBeforeNextProduct(line);
    if (entryLine == null) {
      return true;
    }

    setState(() {
      entryLine.quantityController.text = productEntryController.formatQuantity(
        addedQuantity,
      );
      entryLine.quantityStep = quantityStep;
      entryLine.applyProduct(product);
      entryLine.setLookupStatus(_resolvedBarcodeMessage(resolution));
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.barcodeFocusNode);
    _notifyPendingBarcodeResolution(resolution);
    return true;
  }

  Future<bool> _applyResolvedLinkedBarcode(
    _LinkedShipmentLineDraft line,
    BarcodeResolutionResult resolution,
  ) async {
    if (!_isResolutionUsable(resolution, line.setLookupStatus)) {
      _refocusLine(line.barcodeFocusNode);
      return true;
    }

    final product = ProductLookupItem.fromBarcodeResolution(resolution);
    final addedQuantity = resolution.suggestedQuantity;
    final quantityStep = _quantityStepForResolution(resolution);
    if (!_validateResolvedShipmentQuantity(
      addedQuantity,
      line.setLookupStatus,
      line.barcodeFocusNode,
    )) {
      return true;
    }
    if (_increasePendingLinkedQuantityIfSameProduct(
      line,
      product,
      addedQuantity: addedQuantity,
      quantityStep: quantityStep,
    )) {
      _draftSession.scheduleSave();
      _refocusLine(line.barcodeFocusNode);
      return true;
    }

    final entryLine = await _commitPendingLinkedEntryBeforeNextProduct(line);
    if (entryLine == null) {
      return true;
    }

    setState(() {
      entryLine.quantityController.text = productEntryController.formatQuantity(
        addedQuantity,
      );
      entryLine.quantityStep = quantityStep;
      entryLine.applyProduct(product, countAsLabelScan: true);
      entryLine.setLookupStatus(_resolvedBarcodeMessage(resolution));
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.barcodeFocusNode);
    _notifyPendingBarcodeResolution(resolution);
    return true;
  }

  double _quantityStepForResolution(BarcodeResolutionResult resolution) {
    return resolution.suggestedQuantity > 0 ? resolution.suggestedQuantity : 1;
  }

  bool _validateResolvedShipmentQuantity(
    double quantity,
    void Function(String message, {bool isLoading, bool isError})
    setLookupStatus,
    FocusNode focusNode,
  ) {
    if (quantity > 0 && quantity <= _maxShipmentLineQuantity) {
      return true;
    }

    final message = quantity <= 0
        ? 'Okunan miktar sifirdan buyuk olmali.'
        : 'Okunan miktar ${AppFormatters.quantity(_maxShipmentLineQuantity)} ustunde. Barkodu yeniden okutun.';
    setState(() {
      setLookupStatus(message, isError: true);
      _validationMessage = message;
    });
    _showFeedback(message, tone: TerminalFeedbackTone.error);
    unawaited(TerminalFeedback.error());
    _refocusLine(focusNode);
    return false;
  }

  bool _isResolutionUsable(
    BarcodeResolutionResult resolution,
    void Function(String message, {bool isLoading, bool isError})
    setLookupStatus,
  ) {
    if (!resolution.isFound ||
        (!resolution.isUsableInOperation &&
            !_isNonBlockingShipmentContextIssue(resolution))) {
      final message = resolution.quickErrorMessage;
      setState(() {
        setLookupStatus(message, isError: true);
      });
      _showFeedback(message, tone: TerminalFeedbackTone.error);
      unawaited(TerminalFeedback.error());
      return false;
    }

    return true;
  }

  void _notifyPendingBarcodeResolution(BarcodeResolutionResult resolution) {
    final warning = _actionableShipmentWarning(resolution);
    if (warning.isNotEmpty) {
      unawaited(TerminalFeedback.warning());
      _showFeedback(warning, tone: TerminalFeedbackTone.warning);
      return;
    }

    unawaited(TerminalFeedback.success());
  }

  void _notifySuccessfulProductAdd({
    required ProductLookupItem product,
    required bool mergedIntoExisting,
    bool lastPendingAdded = false,
  }) {
    _rememberAddedProduct(product);
    unawaited(TerminalFeedback.success());
    _showFeedback(
      lastPendingAdded
          ? _allProductsScanned
          : mergedIntoExisting
          ? 'Mevcut kalemin miktari artirildi: ${product.stockName}.'
          : 'Kaleme eklendi: ${product.stockName}.',
      tone: TerminalFeedbackTone.success,
    );
  }

  Future<bool> _confirmManualDuplicateIncrease(
    _ManualShipmentLineDraft line,
    ProductLookupItem product,
  ) {
    final existingLine = _findManualMergeTarget(line, product);
    return _confirmDuplicateIncrease(
      product: product,
      existingQuantityText: existingLine?.quantityController.text,
    );
  }

  Future<bool> _confirmLinkedDuplicateIncrease(
    _LinkedShipmentLineDraft line,
    ProductLookupItem product,
  ) {
    final existingLine = _findLinkedMergeTarget(line, product);
    return _confirmDuplicateIncrease(
      product: product,
      existingQuantityText: existingLine?.quantityController.text,
    );
  }

  Future<bool> _confirmDuplicateIncrease({
    required ProductLookupItem product,
    required String? existingQuantityText,
  }) async {
    final key = _productKey(
      stockCode: product.stockCode,
      barcode: product.barcode,
    );
    if (existingQuantityText == null ||
        !productEntryController.shouldConfirmDuplicateIncrease(
          existingQuantityText: existingQuantityText,
          productKey: key,
          lastAddedProductKey: _lastAddedProductKey,
        )) {
      return true;
    }

    unawaited(TerminalFeedback.warning());
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Urun listede var'),
          content: Text(
            '${product.stockName} daha once eklenmis. Miktar artirilsin mi?',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Vazgec'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Artir'),
            ),
          ],
        );
      },
    );

    return confirmed == true;
  }

  bool _increasePendingManualQuantityIfSameProduct(
    _ManualShipmentLineDraft line,
    ProductLookupItem product, {
    double? addedQuantity,
    double? quantityStep,
  }) {
    final selectedProduct = line.selectedProduct;
    if (selectedProduct == null || !_isSameProduct(selectedProduct, product)) {
      return false;
    }

    final increment = addedQuantity ?? 1;
    setState(() {
      line.quantityController.text = productEntryController.formatQuantity(
        productEntryController.readQuantity(
              line.quantityController.text,
              fallback: 0,
            ) +
            increment,
      );
      line.barcodeController.clear();
      line.quantityStep = quantityStep ?? line.quantityStep;
      line.setLookupStatus(
        'Aynı ürün okutuldu. +${AppFormatters.quantity(increment)} eklendi.',
      );
      _validationMessage = null;
    });
    unawaited(TerminalFeedback.success());
    return true;
  }

  bool _increasePendingLinkedQuantityIfSameProduct(
    _LinkedShipmentLineDraft line,
    ProductLookupItem product, {
    double? addedQuantity,
    double? quantityStep,
  }) {
    final selectedProduct = line.selectedProduct;
    if (selectedProduct == null || !_isSameProduct(selectedProduct, product)) {
      return false;
    }

    final increment = addedQuantity ?? 1;
    setState(() {
      line.recordLabelScan();
      line.quantityController.text = productEntryController.formatQuantity(
        productEntryController.readQuantity(
              line.quantityController.text,
              fallback: 0,
            ) +
            increment,
      );
      line.barcodeController.clear();
      line.quantityStep = quantityStep ?? line.quantityStep;
      line.setLookupStatus(
        'Aynı ürün okutuldu. +${AppFormatters.quantity(increment)} eklendi.',
      );
      _validationMessage = null;
    });
    unawaited(TerminalFeedback.success());
    return true;
  }

  bool _isSameProduct(ProductLookupItem first, ProductLookupItem second) {
    return first.price == second.price &&
        productEntryController.sameUnit(first.unitName, second.unitName) &&
        productEntryController.isSameProduct(
          firstStockCode: first.stockCode,
          firstBarcode: first.barcode,
          secondStockCode: second.stockCode,
          secondBarcode: second.barcode,
        );
  }

  Future<_ManualShipmentLineDraft?> _commitPendingManualEntryBeforeNextProduct(
    _ManualShipmentLineDraft line,
  ) async {
    if (line.selectedProduct == null) {
      return line;
    }

    await _commitManualEntryLine(line);
    if (!mounted || _manualLines.isEmpty) {
      return null;
    }

    final entryLine = _manualLines.first;
    if (identical(entryLine, line) && !_isBlankManualLine(entryLine)) {
      return null;
    }

    return entryLine;
  }

  Future<_LinkedShipmentLineDraft?> _commitPendingLinkedEntryBeforeNextProduct(
    _LinkedShipmentLineDraft line,
  ) async {
    if (line.selectedProduct == null) {
      return line;
    }

    await _commitLinkedEntryLine(line);
    if (!mounted || _linkedLines.isEmpty) {
      return null;
    }

    final entryLine = _linkedLines.first;
    if (identical(entryLine, line) && !_isBlankLinkedLine(entryLine)) {
      return null;
    }

    return entryLine;
  }

  Future<void> _commitManualEntryLine(_ManualShipmentLineDraft line) async {
    final product = line.selectedProduct;
    if (product == null) {
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    final quantity = _readValidShipmentQuantity(
      text: line.quantityController.text,
      lineLabel: 'Giris satiri',
    );
    if (quantity == null) {
      return;
    }

    if (!await _confirmManualDuplicateIncrease(line, product)) {
      return;
    }

    var mergedIntoExisting = false;
    setState(() {
      mergedIntoExisting = _applyProductToManualLine(
        line,
        product,
        syncQuantityStep: true,
      );
      _ensureFreshManualEntryLine();
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _focusFreshManualEntryLine();
    _notifySuccessfulProductAdd(
      product: product,
      mergedIntoExisting: mergedIntoExisting,
    );
  }

  Future<void> _commitLinkedEntryLine(_LinkedShipmentLineDraft line) async {
    final product = line.selectedProduct;
    if (product == null) {
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    final quantity = _readValidShipmentQuantity(
      text: line.quantityController.text,
      lineLabel: 'Giris satiri',
      maximum: _isLinkedLineQuantityLimited(line) ? line.maxQuantity : null,
      maximumMessage: 'Giris satiri icin miktar kalan siparisi asamaz.',
    );
    if (quantity == null) {
      return;
    }

    final mergeTarget = _findLinkedMergeTarget(line, product);
    if (mergeTarget != null &&
        mergeTarget.isOrderLinked &&
        (!productEntryController.sameUnit(
              mergeTarget.unitName,
              product.unitName,
            ) ||
            (mergeTarget.actualQuantity > 0 &&
                mergeTarget.selectedProduct != null &&
                mergeTarget.selectedProduct!.price != product.price))) {
      setState(
        () => _validationMessage =
            'Sipariş satırının birimi veya okutulan ürünün fiyatı uyuşmuyor. Satırı kontrol edin.',
      );
      unawaited(TerminalFeedback.warning());
      return;
    }
    if (mergeTarget != null && _isLinkedLineQuantityLimited(mergeTarget)) {
      final existingQuantity = productEntryController.readQuantity(
        mergeTarget.quantityController.text,
        fallback: 0,
      );
      if (existingQuantity + quantity > mergeTarget.maxQuantity) {
        final remaining = (mergeTarget.maxQuantity - existingQuantity).clamp(
          0.0,
          mergeTarget.maxQuantity,
        );
        _accordionController.expand(ObjectKey(mergeTarget));
        setState(() {
          _validationMessage = remaining <= 0
              ? '${product.stockName} icin siparis miktari '
                    '(${AppFormatters.quantity(mergeTarget.maxQuantity)}) zaten tamamlandi.'
              : '${product.stockName} icin toplam miktar kalan siparisi '
                    '(${AppFormatters.quantity(mergeTarget.maxQuantity)}) asamaz. '
                    'En fazla ${AppFormatters.quantity(remaining)} daha ekleyebilirsiniz.';
        });
        unawaited(TerminalFeedback.warning());
        return;
      }
    }

    if (!await _confirmLinkedDuplicateIncrease(line, product)) {
      return;
    }

    final wasPending = mergeTarget != null && mergeTarget.actualQuantity <= 0;
    var mergedIntoExisting = false;
    _LinkedShipmentLineDraft? updatedLine;
    setState(() {
      updatedLine = _applyProductToLinkedLine(
        line,
        product,
        syncQuantityStep: true,
      );
      mergedIntoExisting = updatedLine != null && !identical(updatedLine, line);
      if (_accordionController.value == ObjectKey(updatedLine ?? line)) {
        _accordionController.collapse();
      }
      _ensureFreshLinkedEntryLine();
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _focusFreshLinkedEntryLine();
    if (!_notifyLinkedLineOverDelivery(updatedLine ?? line, product: product)) {
      _notifySuccessfulProductAdd(
        product: product,
        mergedIntoExisting: mergedIntoExisting,
        // The pending tab already shows this message in its empty state.
        lastPendingAdded:
            wasPending &&
            _linkedFilter != _LinkedShipmentFilter.pending &&
            _linkedLines.skip(1).every((item) => item.actualQuantity > 0),
      );
    }
  }

  bool _notifyLinkedLineOverDelivery(
    _LinkedShipmentLineDraft targetLine, {
    required ProductLookupItem product,
  }) {
    final snapshot = targetLine.greenGrocerCase;
    if (snapshot == null || snapshot.estimatedQuantity <= 0) {
      return false;
    }

    final actual = productEntryController.readQuantity(
      targetLine.quantityController.text,
      fallback: 0,
    );
    if (actual <= 0) {
      return false;
    }

    final severity = _greenGrocerShipmentSeverity(targetLine, actual);
    if (severity == _GreenGrocerShipmentSeverity.normal) {
      return false;
    }

    _rememberAddedProduct(product);
    final expected = snapshot.estimatedQuantity;
    final previous = snapshot.actualShippedQuantity ?? 0;
    final total = previous + actual;
    if (severity == _GreenGrocerShipmentSeverity.critical) {
      final ratio = total / expected;
      unawaited(TerminalFeedback.error());
      _showFeedback(
        'KRITIK ASIM: ${product.stockName} — Beklenen '
        '${AppFormatters.quantity(expected)} ${snapshot.microUnit}, '
        'onceki ${AppFormatters.quantity(previous)}, '
        'bu sevk ${AppFormatters.quantity(actual)}, '
        'toplam ${AppFormatters.quantity(total)} ${snapshot.microUnit} '
        '(${AppFormatters.quantity(double.parse(ratio.toStringAsFixed(2)))}x)!',
        tone: TerminalFeedbackTone.error,
      );
      return true;
    }

    final overPercent = ((total - expected) / expected * 100).round();
    final previousCaseCount = snapshot.actualShippedCaseCount ?? 0;
    final currentCaseCount =
        _estimateCurrentGreenGrocerCaseCount(targetLine, actual) ?? 0;
    final totalCaseCount = previousCaseCount + currentCaseCount;
    final caseCountExceeded =
        snapshot.inputQuantity > 0 && totalCaseCount > snapshot.inputQuantity;
    unawaited(TerminalFeedback.warning());
    if (total > expected) {
      _showFeedback(
        'SIPARIS MIKTARI ASILDI: ${product.stockName} — Siparis '
        '${AppFormatters.quantity(expected)} ${snapshot.microUnit}, '
        'onceki ${AppFormatters.quantity(previous)}, '
        'bu sevk ${AppFormatters.quantity(actual)}, '
        'toplam ${AppFormatters.quantity(total)} ${snapshot.microUnit} '
        '(+%$overPercent). Kayit engellenmedi.',
        tone: TerminalFeedbackTone.warning,
      );
    } else if (caseCountExceeded) {
      _showFeedback(
        'TAHMINI KASA SAYISI ASILDI: ${product.stockName} — Siparis '
        '${AppFormatters.quantity(snapshot.inputQuantity)} kasa, '
        'onceki ${AppFormatters.quantity(previousCaseCount)}, '
        'bu sevk yaklasik ${AppFormatters.quantity(currentCaseCount)}, '
        'toplam ${AppFormatters.quantity(totalCaseCount)} kasa. '
        'Kayit engellenmedi.',
        tone: TerminalFeedbackTone.warning,
      );
    } else {
      _showFeedback(
        'KONTROL UYARISI: ${product.stockName} icin tahmini kasa bilgisi '
        'kontrol gerektiriyor. Kayit engellenmedi.',
        tone: TerminalFeedbackTone.warning,
      );
    }
    return true;
  }

  void _cancelPendingManualEntryLine(_ManualShipmentLineDraft line) {
    setState(() {
      line.clear();
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(line.barcodeFocusNode);
  }

  void _cancelPendingLinkedEntryLine(_LinkedShipmentLineDraft line) {
    setState(() {
      line.clear();
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(line.barcodeFocusNode);
  }

  void _rememberAddedProduct(ProductLookupItem product) {
    final key = _productKey(
      stockCode: product.stockCode,
      barcode: product.barcode,
    );
    if (key.isNotEmpty) {
      _lastAddedProductKey = key;
    }
  }

  String _productKey({required String stockCode, required String barcode}) {
    return productEntryController.productKey(
      stockCode: stockCode,
      barcode: barcode,
    );
  }

  String _resolvedBarcodeMessage(BarcodeResolutionResult resolution) {
    final labels = <String>[
      if (resolution.isVariableWeightBarcode)
        'Terazi ${AppFormatters.quantity(resolution.suggestedQuantity)} ${resolution.embeddedQuantityUnit}'
      else if (resolution.isCaseBarcode)
        'Koli ici ${AppFormatters.quantity(resolution.suggestedQuantity)}'
      else
        'Miktar ${AppFormatters.quantity(resolution.suggestedQuantity)}',
      if (resolution.barcodeKind.trim().isNotEmpty) resolution.barcodeKind,
    ];

    return labels.join(' | ');
  }

  String _actionableShipmentWarning(BarcodeResolutionResult resolution) {
    for (final warning in resolution.warnings) {
      if (!_isNonBlockingShipmentContextMessage(resolution, warning)) {
        return warning;
      }
    }

    return '';
  }

  bool _isNonBlockingShipmentContextIssue(BarcodeResolutionResult resolution) {
    if (!_isShipmentResolution(resolution) ||
        !resolution.isFound ||
        resolution.isPassive ||
        resolution.isBlocked) {
      return false;
    }

    final messages = <String>[
      resolution.operationDecision,
      resolution.targetWarehouseReason,
      resolution.purchaseRequirementReason,
      ...resolution.errors,
      ...resolution.warnings,
    ].where((message) => message.trim().isNotEmpty).toList(growable: false);

    if (messages.isEmpty) {
      return resolution.isSalesBlocked ||
          resolution.isAllowedForTargetWarehouse == false ||
          resolution.hasPurchaseRequirement == false;
    }

    return messages.every(
      (message) => _isNonBlockingShipmentContextMessage(resolution, message),
    );
  }

  bool _isNonBlockingShipmentContextMessage(
    BarcodeResolutionResult resolution,
    String message,
  ) {
    if (!_isShipmentResolution(resolution)) {
      return false;
    }

    final normalized = _normalizeDecisionMessage(message);
    final isTargetWarehouseModelMessage =
        normalized.contains('hedef') &&
        normalized.contains('depo') &&
        (normalized.contains('model') || normalized.contains('izinli'));
    final isPurchaseRequirementMessage =
        normalized.contains('satinalma') && normalized.contains('sart');
    final isSalesBlockedMessage =
        (normalized.contains('satis') || normalized.contains('sevk')) &&
        (normalized.contains('kapali') ||
            normalized.contains('blok') ||
            normalized.contains('yasak'));

    return isTargetWarehouseModelMessage ||
        isPurchaseRequirementMessage ||
        isSalesBlockedMessage;
  }

  bool _isShipmentResolution(BarcodeResolutionResult resolution) {
    final operationType = resolution.operationType.trim().toLowerCase();
    final screenCode = resolution.screenCode.trim().toLowerCase();

    return operationType == 'shipment' ||
        screenCode == 'giden-depolar-arasi-sevkler' ||
        screenCode == 'giden-firma-sevkleri';
  }

  String _normalizeDecisionMessage(String value) {
    return value
        .trim()
        .toLowerCase()
        .replaceAll('\u0131', 'i')
        .replaceAll('\u00e7', 'c')
        .replaceAll('\u011f', 'g')
        .replaceAll('\u00f6', 'o')
        .replaceAll('\u015f', 's')
        .replaceAll('\u00fc', 'u')
        .replaceAll('\u0307', '');
  }

  Future<void> _scanProductWithCamera(_ManualShipmentLineDraft line) async {
    if (!_hasTargetWarehouseSelection) {
      setState(() {
        line.setLookupStatus(
          'Kamera ile okuma icin once hedef depo secilmeli.',
          isError: true,
        );
      });
      _showFeedback('Once hedef depo secin, sonra kamera ile okutun.');
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    if (!supportsCameraBarcodeScanning) {
      setState(() {
        line.setLookupStatus(
          'Bu cihazda kamera ile barkod okutma desteklenmiyor.',
          isError: true,
        );
      });
      _showFeedback('Bu cihazda kamera ile barkod okutma desteklenmiyor.');
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    final barcode = await openBarcodeCameraScanner(
      context,
      title: 'Depolar Arasi Sevk Kamerasi',
      subtitle: 'Barkodu okutun; bulunan urun satira eklenecek.',
    );

    if (barcode == null) {
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    if (!mounted) {
      return;
    }

    line.barcodeController.text = barcode;
    setState(() {
      line.setLookupStatus('Barkod okundu: $barcode. Urun araniyor.');
    });
    await _pickProduct(line);
  }

  Future<void> _scanLinkedProductWithCamera(
    _LinkedShipmentLineDraft line,
  ) async {
    if (!_hasTargetWarehouseSelection) {
      setState(() {
        line.setLookupStatus(
          'Kamera ile okuma icin once hedef depo secilmeli.',
          isError: true,
        );
      });
      _showFeedback('Once hedef depo secin, sonra kamera ile okutun.');
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    if (!supportsCameraBarcodeScanning) {
      setState(() {
        line.setLookupStatus(
          'Bu cihazda kamera ile barkod okutma desteklenmiyor.',
          isError: true,
        );
      });
      _showFeedback('Bu cihazda kamera ile barkod okutma desteklenmiyor.');
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    final barcode = await openBarcodeCameraScanner(
      context,
      title: 'Depolar Arasi Sevk Kamerasi',
      subtitle: 'Barkodu okutun; bulunan urun satira eklenecek.',
    );

    if (barcode == null) {
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    if (!mounted) {
      return;
    }

    line.barcodeController.text = barcode;
    setState(() {
      line.setLookupStatus('Barkod okundu: $barcode. Urun araniyor.');
    });
    await _pickLinkedProduct(line);
  }

  bool _applyProductToManualLine(
    _ManualShipmentLineDraft line,
    ProductLookupItem product, {
    bool syncQuantityStep = false,
  }) {
    final existingLine = _findManualMergeTarget(line, product);

    if (existingLine == null) {
      line.applyProduct(product);
      return false;
    }

    existingLine.quantityController.text = productEntryController
        .mergedQuantityText(
          existingQuantityText: existingLine.quantityController.text,
          incomingQuantityText: line.quantityController.text,
          unitMultiplier: product.unitMultiplier,
        );
    if (syncQuantityStep) {
      existingLine.quantityStep = line.quantityStep;
    }
    _recycleMergedManualLine(line, createReplacement: _createManualLine);
    return true;
  }

  _ManualShipmentLineDraft? _findManualMergeTarget(
    _ManualShipmentLineDraft line,
    ProductLookupItem product,
  ) {
    return productEntryController.findDuplicateLine(
      ProductEntryDuplicateMergePolicy<_ManualShipmentLineDraft>(
        currentLine: line,
        targetBarcode: product.barcode,
        targetStockCode: product.stockCode,
        lines: _manualLines,
        lineBarcode: (line) => line.selectedProduct?.barcode ?? '',
        lineStockCode: (line) => line.selectedProduct?.stockCode ?? '',
        canMergeLine: (candidate) =>
            candidate.selectedProduct?.price == product.price &&
            productEntryController.sameUnit(
              candidate.selectedProduct?.unitName,
              product.unitName,
            ),
      ),
    );
  }

  _LinkedShipmentLineDraft _applyProductToLinkedLine(
    _LinkedShipmentLineDraft line,
    ProductLookupItem product, {
    bool syncQuantityStep = false,
  }) {
    final existingLine = _findLinkedMergeTarget(line, product);

    if (existingLine == null) {
      line.applyScannedProduct(product);
      return line;
    }

    final quantityText = productEntryController.mergedQuantityText(
      existingQuantityText: existingLine.quantityController.text,
      incomingQuantityText: line.quantityController.text,
      unitMultiplier: product.unitMultiplier,
    );
    existingLine.applyScannedProduct(product);
    existingLine.addLabelScans(line.scannedLabelCount);
    existingLine.quantityController.text = quantityText;
    if (syncQuantityStep) {
      existingLine.quantityStep = line.quantityStep;
    }
    _recycleMergedLinkedLine(line, createReplacement: _createLinkedLine);
    final existingIndex = _linkedLines.indexOf(existingLine);
    if (existingIndex > 1) {
      _linkedLines = <_LinkedShipmentLineDraft>[
        _linkedLines.first,
        existingLine,
        for (var i = 1; i < _linkedLines.length; i += 1)
          if (i != existingIndex) _linkedLines[i],
      ];
    }
    return existingLine;
  }

  _LinkedShipmentLineDraft? _findLinkedMergeTarget(
    _LinkedShipmentLineDraft line,
    ProductLookupItem product,
  ) {
    if (line.isOrderLinked) return null;
    return _findOrderLinkedLineForProduct(line, product) ??
        productEntryController.findDuplicateLine(
          ProductEntryDuplicateMergePolicy<_LinkedShipmentLineDraft>(
            currentLine: line,
            targetBarcode: product.barcode,
            targetStockCode: product.stockCode,
            lines: _linkedLines,
            lineBarcode: (line) => line.selectedProduct?.barcode ?? '',
            lineStockCode: (line) => line.stockCode,
            canMergeLine: (candidate) =>
                !candidate.isOrderLinked &&
                candidate.partyCode == line.partyCode &&
                candidate.lotNo == line.lotNo &&
                candidate.description == line.description &&
                candidate.projectCode == line.projectCode &&
                candidate.unitPointer == line.unitPointer &&
                candidate.selectedProduct?.price == product.price &&
                productEntryController.sameUnit(
                  candidate.selectedProduct?.unitName,
                  product.unitName,
                ),
          ),
        );
  }

  _LinkedShipmentLineDraft? _findOrderLinkedLineForProduct(
    _LinkedShipmentLineDraft currentLine,
    ProductLookupItem product,
  ) {
    _LinkedShipmentLineDraft? firstMatch;
    _LinkedShipmentLineDraft? incompatible;
    for (final candidate in _linkedLines) {
      if (identical(candidate, currentLine) || !candidate.isOrderLinked) {
        continue;
      }

      if (!productEntryController.isSameProduct(
        firstStockCode: candidate.stockCode,
        firstBarcode:
            candidate.selectedProduct?.barcode ??
            candidate.barcodeController.text,
        secondStockCode: product.stockCode,
        secondBarcode: product.barcode,
      )) {
        continue;
      }

      if (!productEntryController.sameUnit(
        candidate.unitName,
        product.unitName,
      )) {
        incompatible ??= candidate;
        continue;
      }
      firstMatch ??= candidate;
      if (!_isLinkedLineQuantityLimited(candidate)) {
        return candidate;
      }

      final currentQty = productEntryController.readQuantity(
        candidate.quantityController.text,
        fallback: 0,
      );
      if (currentQty < candidate.maxQuantity) {
        return candidate;
      }
    }

    return firstMatch ?? incompatible;
  }

  void _recycleMergedManualLine(
    _ManualShipmentLineDraft line, {
    required _ManualShipmentLineDraft Function() createReplacement,
  }) {
    final lineIndex = _manualLines.indexOf(line);
    line.dispose();

    if (lineIndex == 0) {
      _manualLines[lineIndex] = createReplacement();
      return;
    }

    _manualLines = _manualLines.where((item) => item != line).toList();
  }

  void _recycleMergedLinkedLine(
    _LinkedShipmentLineDraft line, {
    required _LinkedShipmentLineDraft Function() createReplacement,
  }) {
    final lineIndex = _linkedLines.indexOf(line);
    line.dispose();

    if (lineIndex == 0) {
      _linkedLines[lineIndex] = createReplacement();
      return;
    }

    _linkedLines = _linkedLines.where((item) => item != line).toList();
  }

  void _switchMode(_ShipmentCreateMode mode) {
    setState(() {
      _mode = mode;
      _validationMessage = null;
      if (_mode == _ShipmentCreateMode.manual && _manualLines.isEmpty) {
        _manualLines = <_ManualShipmentLineDraft>[_createManualLine()];
      }
      if (_mode == _ShipmentCreateMode.manual) {
        _ensureFreshManualEntryLine();
      }
      if (_mode == _ShipmentCreateMode.orderLinked && _selectedOrder != null) {
        _ensureFreshLinkedEntryLine();
      }
    });
    _draftSession.scheduleSave();
    if (_mode == _ShipmentCreateMode.manual) {
      _focusFreshManualEntryLine();
    } else if (_selectedOrder != null) {
      _focusFreshLinkedEntryLine();
    }
  }

  void _ensureFreshManualEntryLine() {
    if (_manualLines.isEmpty || !_isBlankManualLine(_manualLines.first)) {
      _manualLines = <_ManualShipmentLineDraft>[
        _createManualLine(),
        ..._manualLines,
      ];
    }
  }

  _LinkedShipmentLineDraft _createLinkedLine([Map<String, dynamic>? draft]) {
    if (draft != null) {
      return _LinkedShipmentLineDraft.fromDraftJson(
        draft,
        onChanged: _draftSession.scheduleSave,
      );
    }

    return _LinkedShipmentLineDraft.empty(
      onChanged: _draftSession.scheduleSave,
    );
  }

  void _ensureFreshLinkedEntryLine() {
    if (_linkedLines.isEmpty || !_isBlankLinkedLine(_linkedLines.first)) {
      _linkedLines = <_LinkedShipmentLineDraft>[
        _createLinkedLine(),
        ..._linkedLines,
      ];
    }
  }

  void _focusFreshLinkedEntryLine() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _linkedLines.isEmpty) {
        return;
      }

      final firstLine = _linkedLines.first;
      if (_isBlankLinkedLine(firstLine)) {
        firstLine.barcodeFocusNode.requestFocus();
      }
    });
  }

  bool _isBlankLinkedLine(_LinkedShipmentLineDraft line) {
    return !line.isOrderLinked &&
        line.selectedProduct == null &&
        line.stockCode.trim().isEmpty;
  }

  void _focusFreshManualEntryLine() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _manualLines.isEmpty) {
        return;
      }

      final firstLine = _manualLines.first;
      if (_isBlankManualLine(firstLine)) {
        firstLine.barcodeFocusNode.requestFocus();
      }
    });
  }

  bool _isBlankManualLine(_ManualShipmentLineDraft line) {
    return line.selectedProduct == null &&
        line.stockCodeController.text.trim().isEmpty;
  }

  bool get _hasPendingManualEntryLine =>
      _manualLines.isNotEmpty && !_isBlankManualLine(_manualLines.first);

  bool get _hasPendingLinkedEntryLine =>
      _linkedLines.isNotEmpty && !_isBlankLinkedLine(_linkedLines.first);

  List<_ManualShipmentLineDraft> _committedManualLines() {
    return oldestEntryFirst(<_ManualShipmentLineDraft>[
      for (var index = 0; index < _manualLines.length; index++)
        if (index != 0 && !_isBlankManualLine(_manualLines[index]))
          _manualLines[index],
    ]);
  }

  List<_LinkedShipmentLineDraft> _committedLinkedLines() {
    final visibleLines = <_LinkedShipmentLineDraft>[
      for (var index = 0; index < _linkedLines.length; index++)
        if (index != 0 && !_isBlankLinkedLine(_linkedLines[index]))
          _linkedLines[index],
    ];

    return sourceLinesThenOldestManualEntry(
      visibleLines,
      isSourceLine: (line) => line.isOrderLinked,
    );
  }

  int _activeShipmentLineCount() {
    return switch (_mode) {
      _ShipmentCreateMode.manual => _committedManualLines().length,
      _ShipmentCreateMode.orderLinked => _committedLinkedLines().length,
    };
  }

  void _removeManualLine(_ManualShipmentLineDraft line) {
    if (_manualLines.length == 1) {
      line.clear();
      setState(() {
        _validationMessage = null;
      });
      _draftSession.scheduleSave();
      return;
    }

    setState(() {
      _manualLines = _manualLines.where((item) => item != line).toList();
      line.dispose();
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
  }

  void _removeLinkedLine(_LinkedShipmentLineDraft line) {
    if (line.isOrderLinked) {
      setState(() {
        _accordionController.collapse();
        line.clearShipmentQuantity();
        line.clearLookupStatus();
        _validationMessage = null;
      });
      _draftSession.scheduleSave();
      _focusFreshLinkedEntryLine();
      return;
    }

    if (_isBlankLinkedLine(line) && _linkedLines.length == 1) {
      line.clear();
      setState(() {
        _validationMessage = null;
      });
      _draftSession.scheduleSave();
      return;
    }

    setState(() {
      _linkedLines = _linkedLines.where((item) => item != line).toList();
      line.dispose();
      _ensureFreshLinkedEntryLine();
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
  }

  Future<void> _submit() async {
    if (!validateCreateForm(_formKey)) {
      setState(() {
        _validationMessage = 'Lutfen zorunlu alanlari duzeltin.';
      });
      return;
    }

    final targetWarehouseNo = _parseInt(_targetWarehouseNoController.text);
    final currentWarehouseNo = _parseInt(widget.defaultWarehouseNo);
    final transitWarehouseNo = _parseInt(_transitWarehouseNoController.text);

    if (targetWarehouseNo == null || targetWarehouseNo <= 0) {
      setState(() {
        _isSetupExpanded = true;
        _validationMessage = 'Gecerli bir hedef depo numarasi girin.';
      });
      return;
    }

    if (currentWarehouseNo != null && currentWarehouseNo == targetWarehouseNo) {
      setState(() {
        _isSetupExpanded = true;
        _validationMessage = 'Hedef depo, kaynak depo ile ayni olamaz.';
      });
      return;
    }

    if (transitWarehouseNo != null && transitWarehouseNo <= 0) {
      setState(() {
        _isSetupExpanded = true;
        _validationMessage = 'Transit depo numarasi pozitif olmali.';
      });
      return;
    }

    final requestLines = switch (_mode) {
      _ShipmentCreateMode.manual => _buildManualRequestLines(),
      _ShipmentCreateMode.orderLinked => _buildLinkedRequestLines(),
    };

    if (requestLines == null || requestLines.isEmpty) {
      return;
    }

    _refreshAutomaticDates();
    final linkedLines = _mode == _ShipmentCreateMode.orderLinked
        ? _committedLinkedLines()
        : null;
    final request = WarehouseShipmentCreateRequest(
      clientRequestId: _clientRequestId,
      targetWarehouseNo: targetWarehouseNo,
      transitWarehouseNo: transitWarehouseNo,
      movementDate: _movementDate,
      documentDate: _documentDate,
      documentNo: _documentNoController.text.trim(),
      description: _descriptionController.text.trim(),
      lines: requestLines,
    );

    var completed = false;
    try {
      completed = await TerminalCreateSubmitScope.submit(
        context,
        request,
        summary: TerminalSaveSummary(
          operation: 'Depo Sevk',
          lineCount: requestLines.length,
          details: {
            'Hedef depo': '$targetWarehouseNo',
            if (linkedLines != null)
              'Bekleyen':
                  '${linkedLines.where((l) => l.actualQuantity <= 0).length} kalem',
            'Miktar': TerminalSaveSummary.quantities([
              if (linkedLines != null) ...[
                for (final l in linkedLines)
                  if (l.actualQuantity > 0) (l.actualQuantity, l.unitName),
              ] else ...[
                for (final (i, l) in _committedManualLines().indexed)
                  (requestLines[i].quantity, l.selectedProduct?.unitName),
              ],
            ]),
          },
        ),
        prepare: _draftSession.complete,
      );
    } finally {
      if (!completed) {
        _draftSession.resumeAfterFailedSubmit();
      }
    }
  }

  List<WarehouseShipmentCreateLine>? _buildManualRequestLines() {
    final lines = <WarehouseShipmentCreateLine>[];

    if (_hasPendingManualEntryLine) {
      setState(() {
        _validationMessage = 'Secilen urunu once Ekle ile listeye alin.';
      });
      return null;
    }

    final activeLines = _committedManualLines();

    if (activeLines.isEmpty) {
      setState(() {
        _validationMessage = 'En az bir urun satiri ekleyin.';
      });
      return null;
    }

    for (var index = 0; index < activeLines.length; index += 1) {
      final line = activeLines[index];
      final stockCode = line.stockCodeController.text.trim();
      final quantity = _readValidShipmentQuantity(
        text: line.quantityController.text,
        lineLabel: '${index + 1}. satir',
      );

      if (stockCode.isEmpty) {
        _accordionController.expand(ObjectKey(line));
        setState(() {
          _validationMessage = '${index + 1}. satir icin urun secin.';
        });
        return null;
      }

      if (quantity == null) {
        _accordionController.expand(ObjectKey(line));
        return null;
      }

      lines.add(
        WarehouseShipmentCreateLine(
          stockCode: stockCode,
          quantity: quantity,
          unitPrice: line.selectedProduct?.price ?? 0,
          unitPointer: 1,
          description: '',
          partyCode: '',
          lotNo: 0,
          projectCode: '',
        ),
      );
    }

    return lines;
  }

  List<WarehouseShipmentCreateLine>? _buildLinkedRequestLines() {
    if (_selectedOrder == null) {
      setState(() {
        _validationMessage =
            'Siparise bagli sevk icin once bir depo siparisi secin.';
      });
      return null;
    }

    final lines = <WarehouseShipmentCreateLine>[];

    if (_hasPendingLinkedEntryLine) {
      setState(() {
        _validationMessage = 'Secilen urunu once Ekle ile listeye alin.';
      });
      return null;
    }

    final activeLines = _committedLinkedLines();

    for (var index = 0; index < activeLines.length; index += 1) {
      final line = activeLines[index];
      if ((line.isOrderLinked || _isGreenGrocerShipmentLine(line)) &&
          line.quantityController.text.trim().isEmpty) {
        continue;
      }

      final stockCode = line.stockCode.trim();
      final lineLabel = '${index + 1}. siparis satiri';
      final quantity = _readValidShipmentQuantity(
        text: line.quantityController.text,
        lineLabel: lineLabel,
        maximum: _isLinkedLineQuantityLimited(line) ? line.maxQuantity : null,
        maximumMessage:
            '$lineLabel icin miktar kalan siparis miktarini asamaz.',
      );

      if (stockCode.isEmpty) {
        _accordionController.expand(ObjectKey(line));
        setState(() {
          _validationMessage = '${index + 1}. satir icin urun secin.';
        });
        return null;
      }

      if (quantity == null) {
        _accordionController.expand(ObjectKey(line));
        return null;
      }

      final isQuantityLimited = _isLinkedLineQuantityLimited(line);
      if (isQuantityLimited && quantity > line.maxQuantity) {
        setState(() {
          _validationMessage =
              '${index + 1}. satir icin miktar kalan siparis miktarini asamaz.';
        });
        return null;
      }

      lines.add(
        WarehouseShipmentCreateLine(
          warehouseOrderLineGuid: _shouldDetachGreenGrocerOrderLink(line)
              ? null
              : line.lineGuid,
          greenGrocerReferenceOrderLineGuid:
              line.greenGrocerCase == null && line.greenGrocerRequest == null
              ? null
              : line.lineGuid,
          greenGrocerOverDeliveryConfirmed: false,
          greenGrocerActualCaseCount: line.greenGrocerRequest != null
              ? line.scannedLabelCount.toDouble()
              : _estimateCurrentGreenGrocerCaseCount(line, quantity),
          stockCode: stockCode,
          quantity: quantity,
          unitPrice: line.selectedProduct?.price ?? line.unitPrice,
          unitPointer: 1,
          description: line.description,
          partyCode: line.partyCode,
          lotNo: line.lotNo,
          projectCode: line.projectCode,
        ),
      );
    }

    if (lines.isEmpty) {
      setState(() {
        _validationMessage =
            'Secilen sipariste sevke gidecek en az bir satir olmali.';
      });
      return null;
    }

    return lines;
  }

  _GreenGrocerShipmentSeverity _greenGrocerShipmentSeverity(
    _LinkedShipmentLineDraft line,
    double actualQuantity,
  ) {
    final snapshot = line.greenGrocerCase;
    if (snapshot == null || snapshot.estimatedQuantity <= 0) {
      return _GreenGrocerShipmentSeverity.normal;
    }

    final totalActualQuantity =
        (snapshot.actualShippedQuantity ?? 0) + actualQuantity;
    final criticalLimit =
        snapshot.estimatedQuantity * snapshot.severeOverDeliveryMultiplier;
    if (totalActualQuantity >= criticalLimit) {
      return _GreenGrocerShipmentSeverity.critical;
    }
    final estimatedTotalCaseCount =
        (snapshot.actualShippedCaseCount ?? 0) +
        (_estimateCurrentGreenGrocerCaseCount(line, actualQuantity) ?? 0);
    final caseCountExceeded =
        snapshot.inputQuantity > 0 &&
        estimatedTotalCaseCount > snapshot.inputQuantity;
    if (totalActualQuantity > snapshot.estimatedQuantity ||
        caseCountExceeded ||
        snapshot.requiresManualApproval) {
      return _GreenGrocerShipmentSeverity.warning;
    }
    return _GreenGrocerShipmentSeverity.normal;
  }

  double? _estimateCurrentGreenGrocerCaseCount(
    _LinkedShipmentLineDraft line,
    double quantity,
  ) {
    final averageKgPerCase = line.greenGrocerCase?.averageKgPerCase;
    if (quantity <= 0 || averageKgPerCase == null || averageKgPerCase <= 0) {
      return null;
    }

    return double.parse((quantity / averageKgPerCase).toStringAsFixed(2));
  }

  double? _readValidShipmentQuantity({
    required String text,
    required String lineLabel,
    double? maximum,
    String? maximumMessage,
  }) {
    final errorMessage = _shipmentQuantitySubmitError(
      text,
      lineLabel: lineLabel,
      maximum: maximum,
      maximumMessage: maximumMessage,
    );
    if (errorMessage != null) {
      setState(() {
        _validationMessage = errorMessage;
      });
      return null;
    }

    return productEntryController.readQuantity(text, fallback: 0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final useCompactConfiguredInput =
        MediaQuery.textScalerOf(context).scale(1) > 1.2 &&
        _hasTargetWarehouseSelection;
    final entrySection = _mode == _ShipmentCreateMode.manual
        ? _buildManualEntrySection(theme)
        : _buildOrderLinkedEntrySection(theme);
    final hasPendingEntry = _mode == _ShipmentCreateMode.manual
        ? _hasPendingManualEntryLine
        : _hasPendingLinkedEntryLine;

    final canCollapseManualSetup =
        _mode == _ShipmentCreateMode.manual &&
        _hasTargetWarehouseSelection &&
        _manualFilledLineIndexes().isNotEmpty;
    final canCollapseOrderLinkedSetup =
        _mode == _ShipmentCreateMode.orderLinked && _selectedOrder != null;
    final hideFullSetup =
        (canCollapseManualSetup || canCollapseOrderLinkedSetup) &&
        !_isSetupExpanded;
    final manualWarehouseTitle = _selectedTargetWarehouse != null
        ? _selectedTargetWarehouse!.displayLabel
        : 'Depo ${_targetWarehouseNoController.text.trim()}';

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.zero,
        child: Material(
          color: theme.scaffoldBackgroundColor,
          child: Form(
            key: _formKey,
            autovalidateMode: createFormAutovalidateMode,
            child: Column(
              children: <Widget>[
                TerminalSheetHeader(
                  title: 'Yeni Giden Depolar Arasi Sevk',
                  badges: <Widget>[
                    TerminalLineCountBadge(count: _activeShipmentLineCount()),
                  ],
                  elevated: true,
                ),
                TerminalCreateInputDock(
                  compactChild: entrySection,
                  children: useCompactConfiguredInput
                      ? const <Widget>[]
                      : <Widget>[
                          if (canCollapseManualSetup) ...<Widget>[
                            TerminalCollapsibleHeaderSummary(
                              icon: Icons.warehouse_outlined,
                              title: manualWarehouseTitle,
                              subtitle: 'Siparissiz sevk',
                              expanded: _isSetupExpanded,
                              onTap: () => setState(
                                () => _isSetupExpanded = !_isSetupExpanded,
                              ),
                            ),
                            const SizedBox(height: 4),
                          ],
                          if (!hideFullSetup) ...<Widget>[
                            _buildShipmentSetupSection(theme),
                            const SizedBox(height: 5),
                          ],
                        ],
                ),
                Expanded(
                  child: CustomScrollView(
                    controller: _scrollController,
                    slivers: <Widget>[
                      if (_mode == _ShipmentCreateMode.manual &&
                          !_hasTargetWarehouseSelection)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(12, 4, 12, 4),
                            child: _ValidationBlock(
                              message:
                                  'Manuel sevk satirlarina gecmeden once hedef depo secilmelidir.',
                            ),
                          ),
                        ),
                      if (_mode == _ShipmentCreateMode.manual)
                        _buildManualFilledLinesSliver()
                      else
                        _buildLinkedFilledLinesSliver(),
                      const SliverToBoxAdapter(child: SizedBox(height: 8)),
                    ],
                  ),
                ),
                if (_validationMessage != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                    child: _ValidationBlock(message: _validationMessage!),
                  ),
                if (!hasPendingEntry)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: TerminalFormActionRow(
                      submitFlex: 2,
                      cancel: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Vazgec'),
                      ),
                      submit: FilledButton.icon(
                        onPressed: _submit,
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Kaydet'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShipmentSetupSection(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withAlpha(70),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final modeSelector = _buildShipmentModeSelector();
          final targetWarehouseField = TextFormField(
            controller: _targetWarehouseNoController,
            readOnly: true,
            onTap: _selectTargetWarehouse,
            decoration: InputDecoration(
              labelText: 'Hedef depo no*',
              hintText: 'Depo secin',
              border: const OutlineInputBorder(),
              isDense: true,
              prefixIcon: const Icon(Icons.warehouse_outlined, size: 19),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 36,
                minHeight: 40,
              ),
              suffixIcon: IconButton(
                onPressed: _selectTargetWarehouse,
                icon: const Icon(Icons.search_rounded),
                tooltip: 'Depo sec',
              ),
              suffixIconConstraints: const BoxConstraints(
                minWidth: 42,
                minHeight: 40,
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 8,
              ),
            ),
            validator: (value) {
              final parsed = _parseInt(value ?? '');
              if (parsed == null || parsed <= 0) {
                return 'Zorunlu';
              }
              return null;
            },
          );

          if (constraints.maxWidth < 260) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                modeSelector,
                const SizedBox(height: 5),
                targetWarehouseField,
              ],
            );
          }

          final selectorWidth = constraints.maxWidth < 360 ? 128.0 : 176.0;

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(width: selectorWidth, child: modeSelector),
              const SizedBox(width: 8),
              Expanded(child: targetWarehouseField),
            ],
          );
        },
      ),
    );
  }

  Widget _buildShipmentModeSelector() {
    return Row(
      children: <Widget>[
        Expanded(
          child: _ShipmentModeButton(
            label: 'Siparissiz',
            icon: Icons.edit_note_rounded,
            selected: _mode == _ShipmentCreateMode.manual,
            onTap: () => _switchMode(_ShipmentCreateMode.manual),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ShipmentModeButton(
            label: 'Siparisli',
            icon: Icons.fact_check_outlined,
            selected: _mode == _ShipmentCreateMode.orderLinked,
            onTap: () => _switchMode(_ShipmentCreateMode.orderLinked),
          ),
        ),
      ],
    );
  }

  Widget _buildManualEntrySection(ThemeData theme) {
    return _buildManualEntryLine();
  }

  Widget _buildOrderLinkedEntrySection(ThemeData theme) {
    final selectedOrder = _selectedOrder;
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withAlpha(70),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (selectedOrder == null) ...<Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.inventory_2_outlined,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _hasTargetWarehouseSelection
                        ? 'Secili deponun veya tum subelerin siparislerini cagirabilirsiniz.'
                        : 'Depo secmeden tum gelen siparisleri gorup cagirabilirsiniz.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _isGreenGrocerCapabilitiesLoading
                    ? null
                    : _pickWarehouseOrder,
                icon: _isGreenGrocerCapabilitiesLoading
                    ? const SizedBox.square(
                        dimension: 17,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.fact_check_outlined, size: 19),
                label: Text(
                  _isGreenGrocerCapabilitiesLoading
                      ? 'Manav Ayarlari Aliniyor'
                      : 'Depo Siparisi Sec',
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(42),
                  visualDensity: VisualDensity.standard,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ] else ...<Widget>[
            _buildActiveOrderSummaryBanner(theme, selectedOrder),
            const SizedBox(height: 5),
            _buildLinkedEntryLine(),
            if (MediaQuery.viewInsetsOf(context).bottom == 0 &&
                _linkedFilledLineIndexes().isNotEmpty) ...<Widget>[
              _buildLinkedOrderFilterBar(),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildActiveOrderSummaryBanner(
    ThemeData theme,
    _SelectedWarehouseOrder selectedOrder,
  ) {
    final allIndexes = _linkedFilledLineIndexes();
    final listenables = <Listenable>[
      for (final index in allIndexes) _linkedLines[index].quantityController,
    ];
    final targetWarehouse = _resolveOrderTargetWarehouse(
      selectedOrder.item,
      currentWarehouseNo: widget.defaultWarehouseNo,
    );
    final storeTitle = targetWarehouse != null
        ? '${targetWarehouse.warehouseNo} · ${targetWarehouse.warehouseName}'
        : '${selectedOrder.item.outWarehouseName} -> ${selectedOrder.item.inWarehouseName}';

    return AnimatedBuilder(
      animation: Listenable.merge(listenables),
      builder: (context, _) {
        var readyCount = 0;
        var pendingCount = 0;
        var exceededCount = 0;
        var hasPartial = false;
        final shipped = <String, double>{};
        var orderedGreenGrocerKg = 0.0;
        var estimatedGreenGrocerCases = 0.0;

        for (final index in allIndexes) {
          final line = _linkedLines[index];
          final greenGrocerCase = line.greenGrocerCase;
          if (greenGrocerCase != null) {
            orderedGreenGrocerKg += greenGrocerCase.estimatedQuantity;
            estimatedGreenGrocerCases += greenGrocerCase.inputQuantity;
          }
          final qty = productEntryController.readQuantity(
            line.quantityController.text,
            fallback: 0,
          );
          if (qty <= 0) {
            pendingCount += 1;
          } else {
            readyCount += 1;
            final unit = line.unitName.trim().toUpperCase();
            shipped[unit] = (shipped[unit] ?? 0) + qty;
            if (_isLinkedLineExceeded(line, qty)) {
              exceededCount += 1;
            } else if (_isLinkedLineQuantityLimited(line) &&
                line.maxQuantity - qty > 0.000001) {
              hasPartial = true;
            }
          }
        }

        final totalLines = allIndexes.length;
        final progress = totalLines > 0
            ? (readyCount / totalLines).clamp(0.0, 1.0)
            : 0.0;
        final accentColor = exceededCount > 0
            ? theme.colorScheme.error
            : totalLines > 0 && pendingCount == 0 && !hasPartial
            ? Colors.teal.shade700
            : theme.colorScheme.primary;

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
          decoration: BoxDecoration(
            color: accentColor.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: accentColor.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.storefront_outlined, size: 16, color: accentColor),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          storeTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        Text(
                          '${selectedOrder.item.documentNoLabel} · '
                          '$readyCount/$totalLines satir · '
                          '${orderedGreenGrocerKg > 0 ? 'Sip. ${AppFormatters.quantity(orderedGreenGrocerKg)} KG | Tah. ${AppFormatters.quantity(estimatedGreenGrocerCases)} kasa | ' : ''}'
                          'Sevk ${shipped.isEmpty ? '0' : shipped.entries.map((e) => '${AppFormatters.quantity(e.value)} ${e.key}').join(' · ')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: accentColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    onPressed: () =>
                        setState(() => _isSetupExpanded = !_isSetupExpanded),
                    icon: Icon(
                      _isSetupExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.tune_rounded,
                      size: 18,
                    ),
                    tooltip: 'Mod / Hedef depo',
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                  ),
                  TextButton(
                    onPressed: _pickWarehouseOrder,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('Degistir'),
                  ),
                ],
              ),
              if (totalLines > 0) ...<Widget>[
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 3,
                      backgroundColor: accentColor.withValues(alpha: 0.16),
                      valueColor: AlwaysStoppedAnimation<Color>(accentColor),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildLinkedOrderFilterBar() {
    final lines = _linkedFilledLineIndexes()
        .map((i) => _linkedLines[i])
        .toList();
    return AnimatedBuilder(
      animation: Listenable.merge(
        lines.map((line) => line.quantityController).toList(),
      ),
      builder: (context, _) {
        var pending = 0, exceeded = 0;
        for (final line in lines) {
          final quantity = line.actualQuantity;
          if (quantity <= 0) pending++;
          if (_isLinkedLineExceeded(line, quantity)) exceeded++;
        }

        return TerminalLineFilters<_LinkedShipmentFilter>(
          selected: _linkedFilter,
          danger: _LinkedShipmentFilter.exceeded,
          options: {
            _LinkedShipmentFilter.all: 'Tümü (${lines.length})',
            _LinkedShipmentFilter.pending: 'Bekleyen ($pending)',
            _LinkedShipmentFilter.scanned:
                'Okutulan (${lines.length - pending})',
            if (exceeded > 0 || _linkedFilter == _LinkedShipmentFilter.exceeded)
              _LinkedShipmentFilter.exceeded: 'Aşan ($exceeded)',
          },
          onChanged: (value) {
            if (value == null) return;
            _accordionController.collapse();
            setState(() => _linkedFilter = value);
            if (_scrollController.hasClients) _scrollController.jumpTo(0);
          },
        );
      },
    );
  }

  bool _isLinkedLineExceeded(_LinkedShipmentLineDraft line, double qty) {
    if (qty <= 0) {
      return false;
    }
    if (line.greenGrocerCase != null) {
      final severity = _greenGrocerShipmentSeverity(line, qty);
      return severity == _GreenGrocerShipmentSeverity.warning ||
          severity == _GreenGrocerShipmentSeverity.critical;
    }
    if (_isLinkedLineQuantityLimited(line) && line.maxQuantity > 0) {
      return qty > line.maxQuantity;
    }
    return false;
  }

  bool _matchesLinkedFilter(_LinkedShipmentLineDraft line) {
    return switch (_linkedFilter) {
      _LinkedShipmentFilter.all => true,
      _LinkedShipmentFilter.pending => line.actualQuantity <= 0,
      _LinkedShipmentFilter.scanned => line.actualQuantity > 0,
      _LinkedShipmentFilter.exceeded => _isLinkedLineExceeded(
        line,
        line.actualQuantity,
      ),
    };
  }

  Widget _buildManualFilledLinesSliver() {
    final filledIndexes = _manualFilledLineIndexes();
    if (filledIndexes.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      sliver: TerminalSearchableLineSliver<int>(
        key: const ValueKey<String>('manual-shipment-lines'),
        items: filledIndexes,
        accordionController: _accordionController,
        searchText: (index) {
          final line = _manualLines[index];
          final product = line.selectedProduct;
          return '${product?.stockName ?? ''} ${product?.stockCode ?? ''} '
              '${product?.barcode ?? ''} ${line.stockCodeController.text}';
        },
        itemBuilder: (context, index) {
          final line = _manualLines[index];
          return Padding(
            padding: EdgeInsets.only(
              bottom: index == filledIndexes.last ? 0 : 8,
            ),
            child: _ManualShipmentLineCard(
              lineNumber: filledIndexes.indexOf(index) + 1,
              isEntrySlot: false,
              isFreshEntry: false,
              line: line,
              isReadyForScanning: _hasTargetWarehouseSelection,
              canRemove: _manualLines.length > 1,
              onPickProduct: () => _pickProduct(line),
              onScanWithCamera: () => _scanProductWithCamera(line),
              onConfirmPending: () => _commitManualEntryLine(line),
              onCancelPending: () => _cancelPendingManualEntryLine(line),
              onRemove: () => _removeManualLine(line),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLinkedFilledLinesSliver() {
    if (_linkedFilter == _LinkedShipmentFilter.all) return _linkedList(null);
    return ValueListenableBuilder<Object?>(
      valueListenable: _accordionController,
      builder: (_, expanded, _) => _linkedList(expanded),
    );
  }

  Widget _linkedList(Object? expanded) {
    final allFilledIndexes = _linkedFilledLineIndexes();
    if (allFilledIndexes.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    final positions = {
      for (final (i, index) in allFilledIndexes.indexed) index: i + 1,
    };
    final filledIndexes = allFilledIndexes
        .where(
          (index) =>
              expanded == ObjectKey(_linkedLines[index]) ||
              _matchesLinkedFilter(_linkedLines[index]),
        )
        .toList(growable: false);
    if (filledIndexes.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.surfaceContainerHighest.withAlpha(90),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _linkedFilter == _LinkedShipmentFilter.pending
                        ? _allProductsScanned
                        : 'Seçili filtrede gösterilecek satır yok.',
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      setState(() => _linkedFilter = _LinkedShipmentFilter.all),
                  child: const Text('Tümünü Göster'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      sliver: TerminalSearchableLineSliver<int>(
        key: ValueKey(_linkedFilter),
        items: filledIndexes,
        accordionController: _accordionController,
        searchText: (index) {
          final line = _linkedLines[index];
          final product = line.selectedProduct;
          return '${product?.stockName ?? line.stockName} '
              '${product?.stockCode ?? line.stockCode} '
              '${product?.barcode ?? line.barcodeController.text}';
        },
        itemBuilder: (context, index) {
          final line = _linkedLines[index];
          return Padding(
            padding: EdgeInsets.only(
              bottom: index == filledIndexes.last ? 0 : 8,
            ),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: line.quantityController,
              builder: (context, value, child) => _LinkedShipmentLineCard(
                lineNumber: positions[index]!,
                isEntrySlot: false,
                isFreshEntry: false,
                line: line,
                isReadyForScanning: _hasTargetWarehouseSelection,
                isQuantityLimited: _isLinkedLineQuantityLimited(line),
                allowEmptyQuantity:
                    line.isOrderLinked || _isGreenGrocerShipmentLine(line),
                canRemove: true,
                onPickProduct: () => _pickLinkedProduct(line),
                onScanWithCamera: () => _scanLinkedProductWithCamera(line),
                onConfirmPending: () => _commitLinkedEntryLine(line),
                onCancelPending: () => _cancelPendingLinkedEntryLine(line),
                onRemove: () => _removeLinkedLine(line),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildManualEntryLine() {
    final entryIndex = 0;
    final line = _manualLines[entryIndex];

    return _ManualShipmentLineCard(
      lineNumber: 0,
      isEntrySlot: true,
      isFreshEntry: _isBlankManualLine(line),
      line: line,
      isReadyForScanning: _hasTargetWarehouseSelection,
      canRemove: false,
      onPickProduct: () => _pickProduct(line),
      onScanWithCamera: () => _scanProductWithCamera(line),
      onConfirmPending: () => _commitManualEntryLine(line),
      onCancelPending: () => _cancelPendingManualEntryLine(line),
      onRemove: () => _removeManualLine(line),
    );
  }

  List<int> _manualFilledLineIndexes() {
    return <int>[
      for (var index = 0; index < _manualLines.length; index++)
        if (index != 0 && !_isBlankManualLine(_manualLines[index])) index,
    ];
  }

  Widget _buildLinkedEntryLine() {
    final entryIndex = 0;
    final line = _linkedLines[entryIndex];

    return _LinkedShipmentLineCard(
      lineNumber: 0,
      isEntrySlot: true,
      isFreshEntry: _isBlankLinkedLine(line),
      line: line,
      isReadyForScanning: _hasTargetWarehouseSelection,
      isQuantityLimited: _isLinkedLineQuantityLimited(line),
      canRemove: false,
      onPickProduct: () => _pickLinkedProduct(line),
      onScanWithCamera: () => _scanLinkedProductWithCamera(line),
      onConfirmPending: () => _commitLinkedEntryLine(line),
      onCancelPending: () => _cancelPendingLinkedEntryLine(line),
      onRemove: () => _removeLinkedLine(line),
    );
  }

  List<int> _linkedFilledLineIndexes() {
    return <int>[
      for (var index = 0; index < _linkedLines.length; index++)
        if (index != 0 && !_isBlankLinkedLine(_linkedLines[index])) index,
    ];
  }

  static int? _parseInt(String value) {
    return int.tryParse(value.trim());
  }

  static int _compareOrderItemsByStockName(
    WarehouseOrderDetailItem left,
    WarehouseOrderDetailItem right,
  ) {
    final nameComparison = _turkishSortKey(
      left.stockName,
    ).compareTo(_turkishSortKey(right.stockName));
    if (nameComparison != 0) {
      return nameComparison;
    }

    return left.stockCode.compareTo(right.stockCode);
  }

  static String _turkishSortKey(String value) {
    return value
        .trim()
        .toUpperCase()
        .replaceAll('Ç', 'C~')
        .replaceAll('Ğ', 'G~')
        .replaceAll('İ', 'I~')
        .replaceAll('Ö', 'O~')
        .replaceAll('Ş', 'S~')
        .replaceAll('Ü', 'U~');
  }

  bool _shouldIncludeOrderItemForShipment(WarehouseOrderDetailItem item) {
    if (!item.isClosed && item.remainingQuantity > 0) {
      return true;
    }

    return item.greenGrocerCase != null ||
        item.greenGrocerRequest != null ||
        (!_isGreenGrocerOrderLinkingEnabled &&
            _isGreenGrocerSourceWarehouse &&
            _isGreenGrocerCaseRequestUnit(item.unitName) &&
            _isGreenGrocerShipmentModel(
              modelCode: item.modelCode,
              stockName: item.stockName,
            ));
  }

  bool _isLinkedLineQuantityLimited(_LinkedShipmentLineDraft line) {
    if (_isGreenGrocerShipmentLine(line) ||
        _allowsGreenGrocerPieceOverDelivery(line)) {
      return false;
    }

    return line.isOrderLinked;
  }

  bool _allowsGreenGrocerPieceOverDelivery(_LinkedShipmentLineDraft line) {
    return line.isOrderLinked &&
        _isGreenGrocerSourceWarehouse &&
        _isConfiguredGreenGrocerModelCode(line.modelCode);
  }

  bool _isGreenGrocerShipmentLine(_LinkedShipmentLineDraft line) {
    return line.greenGrocerCase != null ||
        line.greenGrocerRequest != null ||
        (_isGreenGrocerSourceWarehouse &&
            _isGreenGrocerCaseRequestUnit(line.unitName) &&
            _isGreenGrocerShipmentModel(
              modelCode: line.modelCode,
              stockName: line.stockName,
            ));
  }

  bool _shouldDetachGreenGrocerOrderLink(_LinkedShipmentLineDraft line) {
    if (line.greenGrocerRequest != null) {
      return true;
    }

    if (line.greenGrocerCase != null) {
      if (!_isGreenGrocerCaseRequestUnit(line.unitName)) {
        return false;
      }

      return !line.greenGrocerCase!.allowOrderLinking;
    }

    return !_isGreenGrocerOrderLinkingEnabled &&
        _isGreenGrocerSourceWarehouse &&
        _isGreenGrocerCaseRequestUnit(line.unitName) &&
        _isGreenGrocerShipmentModel(
          modelCode: line.modelCode,
          stockName: line.stockName,
        );
  }

  bool _isGreenGrocerCaseRequestUnit(String unitName) {
    return unitName.trim().toUpperCase() == 'KG';
  }

  bool get _isGreenGrocerOrderLinkingEnabled {
    return _greenGrocerCapabilities?.orderLinkingEnabled ??
        AppConfig.greenGrocerProductCasesOrderLinkingEnabled;
  }

  bool get _isGreenGrocerSourceWarehouse {
    final capabilities = _greenGrocerCapabilities;
    if (capabilities != null) {
      return capabilities.workflowEnabled &&
          _parseInt(widget.defaultWarehouseNo) ==
              capabilities.sourceWarehouseNo;
    }

    return AppConfig.greenGrocerProductCasesEnabled &&
        _parseInt(widget.defaultWarehouseNo) == 56;
  }

  bool _isConfiguredGreenGrocerModelCode(String modelCode) {
    final normalizedModelCode = modelCode.trim();
    if (normalizedModelCode.isEmpty) {
      return false;
    }

    final modelCodes =
        _greenGrocerCapabilities?.modelCodes ??
        const <String>['10', '11', '12', '23'];
    return modelCodes.contains(normalizedModelCode);
  }

  bool _isGreenGrocerShipmentModel({
    required String modelCode,
    required String stockName,
  }) {
    if (_isConfiguredGreenGrocerModelCode(modelCode)) {
      return true;
    }

    final normalizedName = _normalizeDecisionMessage(stockName);
    return normalizedName == 'mnv' ||
        normalizedName.startsWith('mnv ') ||
        normalizedName.startsWith('manav ');
  }

  static DateTime _normalizedDate(DateTime value) {
    return DateTime(value.year, value.month, value.day);
  }

  void _refreshAutomaticDates([DateTime? referenceDate]) {
    final today = _normalizedDate(referenceDate ?? DateTime.now());
    if (_movementDate.isBefore(today)) {
      _movementDate = today;
    }
    if (_documentDate.isBefore(_movementDate)) {
      _documentDate = _movementDate;
    }
  }

  void _showFeedback(
    String message, {
    TerminalFeedbackTone tone = TerminalFeedbackTone.info,
  }) => TerminalFeedback.showMessage(context, message, tone: tone);

  void _refocusLine(FocusNode focusNode) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        focusNode.requestFocus();
      }
    });
  }
}

class _ManualShipmentLineCard extends StatelessWidget {
  const _ManualShipmentLineCard({
    required this.lineNumber,
    required this.isEntrySlot,
    required this.isFreshEntry,
    required this.line,
    required this.isReadyForScanning,
    required this.canRemove,
    required this.onPickProduct,
    required this.onScanWithCamera,
    required this.onConfirmPending,
    required this.onCancelPending,
    required this.onRemove,
  });

  final int lineNumber;
  final bool isEntrySlot;
  final bool isFreshEntry;
  final _ManualShipmentLineDraft line;
  final bool isReadyForScanning;
  final bool canRemove;
  final VoidCallback onPickProduct;
  final VoidCallback onScanWithCamera;
  final VoidCallback onConfirmPending;
  final VoidCallback onCancelPending;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final product = line.selectedProduct;

    if (isEntrySlot && !isFreshEntry && product != null) {
      return ProductDraftEntryPanel(
        stockCode: product.stockCode,
        stockName: product.stockName,
        quantityController: line.quantityController,
        unitLabel: product.unitName,
        packageLabel: product.unitMultiplier > 1
            ? AppFormatters.quantity(product.unitMultiplier)
            : null,
        barcode: product.barcode,
        priceLabel: product.price > 0
            ? AppFormatters.currency(product.price)
            : null,
        warningLabel: product.needsStatusAttention
            ? product.statusWarningLabel
            : null,
        informationLabels: product.sourceInformationLabels,
        quantityStep: line.quantityStep,
        maximumQuantity: _maxShipmentLineQuantity,
        quantityInputFormatters: _shipmentQuantityInputFormatters,
        quantityValidator: _shipmentQuantityFieldError,
        onConfirm: onConfirmPending,
        onCancel: onCancelPending,
        scanRow: TerminalResponsiveLookupRow(
          field: ProductLookupField(
            controller: line.barcodeController,
            focusNode: line.barcodeFocusNode,
            enabled: isReadyForScanning && !line.isLookupStatusLoading,
            labelText: 'Barkod okut / urun degistir',
            onSubmit: onPickProduct,
          ),
          action: FilledButton.icon(
            onPressed: isReadyForScanning && !line.isLookupStatusLoading
                ? onPickProduct
                : null,
            icon: const Icon(Icons.search_rounded),
            label: const Text('Urun'),
          ),
          trailingAction: IconButton.filledTonal(
            onPressed: isReadyForScanning && !line.isLookupStatusLoading
                ? onScanWithCamera
                : null,
            tooltip: 'Kamera ile oku',
            icon: const Icon(Icons.photo_camera_back_rounded),
          ),
        ),
      );
    }

    if (!isFreshEntry && product != null) {
      return TerminalCompactProductLineCard(
        key: ObjectKey(line),
        lineNo: lineNumber,
        stockCode: product.stockCode,
        stockName: product.stockName,
        quantityController: line.quantityController,
        unitLabel: product.unitName,
        packageLabel: product.unitMultiplier > 1
            ? AppFormatters.quantity(product.unitMultiplier)
            : null,
        barcode: product.barcode,
        quantityStep: line.quantityStep,
        maximumQuantity: _maxShipmentLineQuantity,
        quantityInputFormatters: _shipmentQuantityInputFormatters,
        quantityValidator: _shipmentQuantityFieldError,
        highlightOnMount: lineNumber == 1,
        canDelete: canRemove,
        onDelete: onRemove,
        onMinimumReached: canRemove ? onRemove : null,
      );
    }

    return TerminalPdaLineCard(
      title: isFreshEntry ? 'Giris satiri' : 'Satir $lineNumber',
      subtitle: product?.stockName,
      isEntryLine: isFreshEntry,
      trailing: canRemove
          ? TerminalLineDeleteButton(onPressed: onRemove)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (isFreshEntry && !isReadyForScanning)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF6EFE7),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'Bu satira baslamadan once hedef depo secin.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFF5B4738),
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else if (isFreshEntry)
            TerminalResponsiveLookupRow(
              field: ProductLookupField(
                controller: line.barcodeController,
                focusNode: line.barcodeFocusNode,
                enabled: isReadyForScanning && !line.isLookupStatusLoading,
                onSubmit: onPickProduct,
              ),
              action: FilledButton.icon(
                onPressed: isReadyForScanning && !line.isLookupStatusLoading
                    ? onPickProduct
                    : null,
                icon: const Icon(Icons.search_rounded),
                label: const Text('Urun'),
              ),
              trailingAction: IconButton.filledTonal(
                onPressed: isReadyForScanning && !line.isLookupStatusLoading
                    ? onScanWithCamera
                    : null,
                tooltip: 'Kamera ile oku',
                icon: const Icon(Icons.photo_camera_back_rounded),
              ),
            ),
          if (isFreshEntry && line.lookupStatusMessage != null) ...<Widget>[
            const SizedBox(height: 8),
            if (line.isLookupStatusLoading)
              TerminalMessageBlock.loading(message: line.lookupStatusMessage!)
            else if (line.isLookupStatusError)
              TerminalMessageBlock.error(message: line.lookupStatusMessage!)
            else
              TerminalMessageBlock.info(message: line.lookupStatusMessage!),
          ],
          if (!isFreshEntry && product != null) ...<Widget>[
            TerminalPdaInfoGrid(
              minTileWidth: 92,
              items: <TerminalPdaInfo>[
                TerminalPdaInfo(label: 'Kod', value: product.stockCode),
                TerminalPdaInfo(label: 'Birim', value: product.unitName),
                if (product.barcode.trim().isNotEmpty)
                  TerminalPdaInfo(label: 'Barkod', value: product.barcode),
              ],
            ),
          ],
          if (!isFreshEntry) ...<Widget>[
            const SizedBox(height: 8),
            TerminalQuantityStepper(
              controller: line.quantityController,
              label: 'Miktar',
              step: line.quantityStep,
              maximum: _maxShipmentLineQuantity,
              inputFormatters: _shipmentQuantityInputFormatters,
              onMinimumReached: canRemove ? onRemove : null,
              validator: _shipmentQuantityFieldError,
            ),
          ],
        ],
      ),
    );
  }
}

class _LinkedShipmentLineCard extends StatelessWidget {
  const _LinkedShipmentLineCard({
    required this.lineNumber,
    required this.isEntrySlot,
    required this.isFreshEntry,
    required this.line,
    required this.isReadyForScanning,
    required this.isQuantityLimited,
    this.allowEmptyQuantity = false,
    required this.canRemove,
    required this.onPickProduct,
    required this.onScanWithCamera,
    required this.onConfirmPending,
    required this.onCancelPending,
    required this.onRemove,
  });

  final int lineNumber;
  final bool isEntrySlot;
  final bool isFreshEntry;
  final _LinkedShipmentLineDraft line;
  final bool isReadyForScanning;
  final bool isQuantityLimited;
  final bool allowEmptyQuantity;
  final bool canRemove;
  final VoidCallback onPickProduct;
  final VoidCallback onScanWithCamera;
  final VoidCallback onConfirmPending;
  final VoidCallback onCancelPending;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final product = line.selectedProduct;
    final productStatusWarning = product != null && product.needsStatusAttention
        ? product.statusWarningLabel
        : null;

    if (isEntrySlot && !isFreshEntry && product != null) {
      return ProductDraftEntryPanel(
        stockCode: line.stockCode,
        stockName: line.stockName,
        quantityController: line.quantityController,
        unitLabel: line.unitName,
        barcode: product.barcode,
        packageLabel: product.unitMultiplier > 1
            ? AppFormatters.quantity(product.unitMultiplier)
            : null,
        priceLabel: isQuantityLimited
            ? 'Kalan ${AppFormatters.quantity(line.maxQuantity)}'
            : product.price > 0
            ? AppFormatters.currency(product.price)
            : null,
        warningLabel: _joinShipmentWarningLabels(<String>[
          ?productStatusWarning,
          if (isQuantityLimited) 'Siparisli',
        ]),
        informationLabels: product.sourceInformationLabels,
        quantityStep: line.quantityStep,
        maximumQuantity: _effectiveShipmentMaximumQuantity(
          isQuantityLimited ? line.maxQuantity : null,
        ),
        quantityInputFormatters: _shipmentQuantityInputFormatters,
        quantityValidator: (value) => _shipmentQuantityFieldError(
          value,
          maximum: isQuantityLimited ? line.maxQuantity : null,
          maximumMessage: 'Kalan asildi',
        ),
        onConfirm: onConfirmPending,
        onCancel: onCancelPending,
        scanRow: TerminalResponsiveLookupRow(
          field: ProductLookupField(
            controller: line.barcodeController,
            focusNode: line.barcodeFocusNode,
            enabled: isReadyForScanning && !line.isLookupStatusLoading,
            labelText: 'Barkod okut / urun degistir',
            onSubmit: onPickProduct,
          ),
          action: FilledButton.icon(
            onPressed: isReadyForScanning && !line.isLookupStatusLoading
                ? onPickProduct
                : null,
            icon: const Icon(Icons.search_rounded),
            label: const Text('Urun'),
          ),
          trailingAction: IconButton.filledTonal(
            onPressed: isReadyForScanning && !line.isLookupStatusLoading
                ? onScanWithCamera
                : null,
            tooltip: 'Kamera ile oku',
            icon: const Icon(Icons.photo_camera_back_rounded),
          ),
        ),
      );
    }

    if (!isFreshEntry) {
      final greenGrocerCase = line.greenGrocerCase;
      final greenGrocerRequest = line.greenGrocerRequest;
      final currentQuantity = productEntryController.readQuantity(
        line.quantityController.text,
        fallback: 0,
      );
      final currentCaseCount =
          greenGrocerCase?.averageKgPerCase != null &&
              greenGrocerCase!.averageKgPerCase! > 0
          ? currentQuantity / greenGrocerCase.averageKgPerCase!
          : 0.0;
      final greenGrocerExceeded =
          greenGrocerCase != null &&
          ((greenGrocerCase.actualShippedQuantity ?? 0) + currentQuantity >
                  greenGrocerCase.estimatedQuantity ||
              (greenGrocerCase.inputQuantity > 0 &&
                  (greenGrocerCase.actualShippedCaseCount ?? 0) +
                          currentCaseCount >
                      greenGrocerCase.inputQuantity));
      final orderMetadata = greenGrocerRequest != null
          ? 'Talep ${AppFormatters.quantity(greenGrocerRequest.requestedCaseCount)} kasa | '
                'Okutulan ${line.scannedLabelCount}'
          : greenGrocerCase != null
          ? greenGrocerCase.inputQuantity > 0
                ? 'Kasa ${AppFormatters.quantity(greenGrocerCase.inputQuantity)}'
                : null
          : line.isOrderLinked
          ? 'Sip. ${AppFormatters.quantity(line.orderQuantity)} | '
                'Kalan ${AppFormatters.quantity(line.remainingQuantity)} | '
                'Sevk ${AppFormatters.quantity(currentQuantity)} ${line.unitName}'
          : null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TerminalCompactProductLineCard(
            key: ObjectKey(line),
            lineNo: lineNumber,
            stockCode: line.stockCode,
            stockName: line.stockName,
            quantityController: line.quantityController,
            unitLabel: line.unitName,
            packageLabel: product != null && product.unitMultiplier > 1
                ? AppFormatters.quantity(product.unitMultiplier)
                : null,
            barcode: product?.barcode ?? line.barcodeController.text,
            quantityStep: line.quantityStep,
            priceLabel: isQuantityLimited
                ? 'Kalan ${AppFormatters.quantity(line.remainingQuantity)} · Siparisli'
                : line.isOrderLinked
                ? 'Sip. ${AppFormatters.quantity(line.orderQuantity)} · Manav'
                : null,
            metadataLabel: orderMetadata,
            warningLabel: _joinShipmentWarningLabels(<String>[
              ?productStatusWarning,
              if (greenGrocerExceeded) 'Uyari',
            ]),
            maximumQuantity: _effectiveShipmentMaximumQuantity(
              isQuantityLimited ? line.maxQuantity : null,
            ),
            quantityInputFormatters: _shipmentQuantityInputFormatters,
            allowEmptyQuantity: allowEmptyQuantity,
            quantityValidator: (value) {
              if (allowEmptyQuantity && (value ?? '').trim().isEmpty) {
                return null;
              }
              return _shipmentQuantityFieldError(
                value,
                maximum: isQuantityLimited ? line.maxQuantity : null,
                maximumMessage: 'Kalan asildi',
              );
            },
            highlightOnMount: lineNumber == 1,
            canDelete: canRemove,
            onDelete: onRemove,
            deleteActionLabel: line.isOrderLinked ? 'Sifirla' : 'Sil',
            deleteActionTooltip: line.isOrderLinked
                ? 'Sevk miktarini sifirla'
                : 'Satiri sil',
            deleteActionIcon: line.isOrderLinked
                ? Icons.restart_alt_rounded
                : Icons.delete_outline_rounded,
            deleteActionIsDestructive: !line.isOrderLinked,
            onMinimumReached: canRemove ? onRemove : null,
            expandedExtraChild: greenGrocerRequest != null
                ? _GreenGrocerCaseRequestBand(line: line)
                : greenGrocerCase != null
                ? _GreenGrocerShipmentBand(line: line)
                : line.isOrderLinked
                ? _OrderLinkedLineProgressBand(
                    line: line,
                    isQuantityLimited: isQuantityLimited,
                  )
                : null,
          ),
        ],
      );
    }

    return TerminalPdaLineCard(
      title: isFreshEntry ? 'Giris satiri' : 'Satir $lineNumber',
      subtitle: isFreshEntry ? null : line.stockName,
      isEntryLine: isFreshEntry,
      leading: line.isOrderLinked
          ? const _InfoPill(label: 'Bagli', value: 'Siparis')
          : null,
      trailing: canRemove
          ? TerminalLineDeleteButton(onPressed: onRemove)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (isFreshEntry)
            TerminalResponsiveLookupRow(
              field: ProductLookupField(
                controller: line.barcodeController,
                focusNode: line.barcodeFocusNode,
                enabled: isReadyForScanning && !line.isLookupStatusLoading,
                onSubmit: onPickProduct,
              ),
              action: FilledButton.icon(
                onPressed: isReadyForScanning && !line.isLookupStatusLoading
                    ? onPickProduct
                    : null,
                icon: const Icon(Icons.search_rounded),
                label: const Text('Urun'),
              ),
              trailingAction: IconButton.filledTonal(
                onPressed: isReadyForScanning && !line.isLookupStatusLoading
                    ? onScanWithCamera
                    : null,
                tooltip: 'Kamera ile oku',
                icon: const Icon(Icons.photo_camera_back_rounded),
              ),
            )
          else ...<Widget>[
            TerminalPdaInfoGrid(
              minTileWidth: 92,
              items: <TerminalPdaInfo>[
                TerminalPdaInfo(label: 'Kod', value: line.stockCode),
                TerminalPdaInfo(label: 'Birim', value: line.unitName),
                if (product?.barcode.trim().isNotEmpty == true)
                  TerminalPdaInfo(label: 'Barkod', value: product!.barcode),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                if (line.isOrderLinked) ...<Widget>[
                  _InfoPill(
                    label: 'Sip. miktar',
                    value: AppFormatters.quantity(line.orderQuantity),
                  ),
                  if (isQuantityLimited)
                    _InfoPill(
                      label: 'Kalan',
                      value: AppFormatters.quantity(line.remainingQuantity),
                    ),
                ],
                SizedBox(
                  width: 210,
                  child: TerminalQuantityStepper(
                    unitLabel: line.unitName,
                    controller: line.quantityController,
                    label: 'Sevk miktari',
                    step: line.quantityStep,
                    maximum: _effectiveShipmentMaximumQuantity(
                      isQuantityLimited ? line.maxQuantity : null,
                    ),
                    inputFormatters: _shipmentQuantityInputFormatters,
                    onMinimumReached: canRemove ? onRemove : null,
                    validator: (value) => _shipmentQuantityFieldError(
                      value,
                      maximum: isQuantityLimited ? line.maxQuantity : null,
                      maximumMessage: 'Kalan asildi',
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (line.lookupStatusMessage != null) ...<Widget>[
            const SizedBox(height: 8),
            if (line.isLookupStatusLoading)
              TerminalMessageBlock.loading(message: line.lookupStatusMessage!)
            else if (line.isLookupStatusError)
              TerminalMessageBlock.error(message: line.lookupStatusMessage!)
            else
              TerminalMessageBlock.info(message: line.lookupStatusMessage!),
          ],
          if (!isFreshEntry &&
              !line.isOrderLinked &&
              product == null) ...<Widget>[
            const SizedBox(height: 8),
            TerminalMessageBlock.error(message: 'Bu satir icin urun secin.'),
          ],
        ],
      ),
    );
  }
}

class _WarehouseOrderPickerSheet extends StatefulWidget {
  const _WarehouseOrderPickerSheet({
    required this.repository,
    required this.accessToken,
    required this.currentWarehouseNo,
    required this.targetWarehouseNo,
  });

  final ReceivedWarehouseOrdersRepository repository;
  final String accessToken;
  final String currentWarehouseNo;
  final String targetWarehouseNo;

  @override
  State<_WarehouseOrderPickerSheet> createState() =>
      _WarehouseOrderPickerSheetState();
}

enum _OrderPickerDatePreset { today, yesterday, last3Days, last7Days, custom }

class _WarehouseOrderPickerSheetState
    extends State<_WarehouseOrderPickerSheet> {
  late final TextEditingController _queryController;
  late DateTime _startDate;
  late DateTime _endDate;
  _OrderPickerDatePreset _datePreset = _OrderPickerDatePreset.today;
  late bool _filterByTargetWarehouse;
  bool _isLoading = false;
  String? _errorMessage;
  String? _loadingDetailKey;
  List<WarehouseOrderListItem> _allItems = const <WarehouseOrderListItem>[];

  int? get _parsedTargetWarehouseNo =>
      int.tryParse(widget.targetWarehouseNo.trim());

  bool get _hasTargetWarehouseFilterOption {
    final targetNo = _parsedTargetWarehouseNo;
    return targetNo != null && targetNo > 0;
  }

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController();
    _queryController.addListener(_onQueryChanged);
    final today = _todayDate();
    _startDate = today;
    _endDate = today;
    _filterByTargetWarehouse = _hasTargetWarehouseFilterOption;
    _load();
  }

  @override
  void dispose() {
    _queryController.removeListener(_onQueryChanged);
    _queryController.dispose();
    super.dispose();
  }

  static DateTime _todayDate() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  void _onQueryChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  bool _matchesTargetWarehouse(WarehouseOrderListItem item) {
    final targetNo = _parsedTargetWarehouseNo;
    if (targetNo == null || targetNo <= 0) {
      return true;
    }
    return item.outWarehouseNo == targetNo ||
        item.relatedWarehouseNo == targetNo;
  }

  List<WarehouseOrderListItem> get _filteredItems {
    final query = _queryController.text.trim().toLowerCase();
    return _allItems
        .where((item) {
          if (_filterByTargetWarehouse && !_matchesTargetWarehouse(item)) {
            return false;
          }

          if (query.isEmpty) {
            return true;
          }

          final targetStore =
              _OutgoingWarehouseShipmentCreateSheetState._resolveOrderTargetWarehouse(
                item,
                currentWarehouseNo: widget.currentWarehouseNo,
              );
          return item.documentNoLabel.toLowerCase().contains(query) ||
              item.relatedWarehouseName.toLowerCase().contains(query) ||
              item.relatedWarehouseNo.toString().contains(query) ||
              item.inWarehouseName.toLowerCase().contains(query) ||
              item.outWarehouseName.toLowerCase().contains(query) ||
              item.outWarehouseNo.toString().contains(query) ||
              (targetStore != null &&
                  targetStore.displayLabel.toLowerCase().contains(query));
        })
        .toList(growable: false);
  }

  int get _targetWarehouseOrderCount {
    if (!_hasTargetWarehouseFilterOption) {
      return _allItems.length;
    }
    return _allItems.where(_matchesTargetWarehouse).length;
  }

  void _applyDatePreset(_OrderPickerDatePreset preset) {
    final today = _todayDate();
    final yesterday = today.subtract(const Duration(days: 1));
    setState(() {
      _datePreset = preset;
      _endDate = switch (preset) {
        _OrderPickerDatePreset.yesterday => yesterday,
        _OrderPickerDatePreset.custom => _endDate,
        _ => today,
      };
      _startDate = switch (preset) {
        _OrderPickerDatePreset.today => today,
        _OrderPickerDatePreset.yesterday => yesterday,
        _OrderPickerDatePreset.last3Days => today.subtract(
          const Duration(days: 2),
        ),
        _OrderPickerDatePreset.last7Days => today.subtract(
          const Duration(days: 6),
        ),
        _OrderPickerDatePreset.custom => _startDate,
      };
    });
    unawaited(_load());
  }

  Future<void> _pickDate({required bool isStart}) async {
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: isStart ? _startDate : _endDate,
      firstDate: DateTime(DateTime.now().year - 2),
      lastDate: DateTime(DateTime.now().year + 1, 12, 31),
    );

    if (pickedDate == null || !mounted) {
      return;
    }

    setState(() {
      _datePreset = _OrderPickerDatePreset.custom;
      if (isStart) {
        _startDate = pickedDate;
        if (_endDate.isBefore(_startDate)) {
          _endDate = _startDate;
        }
      } else {
        _endDate = pickedDate;
        if (_startDate.isAfter(_endDate)) {
          _startDate = _endDate;
        }
      }
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final items = await widget.repository.fetchOrders(
        accessToken: widget.accessToken,
        filter: WarehouseOrderListFilter(
          startDate: _startDate,
          endDate: _endDate,
          warehouseNo: widget.currentWarehouseNo,
        ),
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _allItems = items;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = userFacingErrorMessage(error);
        _isLoading = false;
      });
    }
  }

  Future<void> _selectItem(WarehouseOrderListItem item) async {
    if (_loadingDetailKey != null) {
      return;
    }
    setState(() {
      _loadingDetailKey = item.documentKey;
      _errorMessage = null;
    });

    try {
      final detail = await widget.repository.fetchOrderDetail(
        accessToken: widget.accessToken,
        documentSerie: item.documentSerie,
        documentOrderNo: item.documentOrderNo,
        warehouseNo: widget.currentWarehouseNo,
      );

      if (!mounted) {
        return;
      }

      Navigator.of(
        context,
      ).pop(_SelectedWarehouseOrder(item: item, detail: detail));
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _loadingDetailKey = null;
        _errorMessage = userFacingErrorMessage(error);
      });
    }
  }

  Widget _buildFilterPill(
    ThemeData theme, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final activeColor = theme.colorScheme.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? activeColor
              : theme.colorScheme.surfaceContainerHighest.withAlpha(110),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? activeColor : theme.colorScheme.outlineVariant,
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: selected
                ? theme.colorScheme.onPrimary
                : theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _buildOrderCard(ThemeData theme, WarehouseOrderListItem item) {
    final targetStore =
        _OutgoingWarehouseShipmentCreateSheetState._resolveOrderTargetWarehouse(
          item,
          currentWarehouseNo: widget.currentWarehouseNo,
        );
    final isLoadingItem = _loadingDetailKey == item.documentKey;
    final storeNo = targetStore?.warehouseNo ?? item.relatedWarehouseNo;
    final storeName = targetStore?.warehouseName.isNotEmpty == true
        ? targetStore!.warehouseName
        : item.relatedWarehouseName.isNotEmpty
        ? item.relatedWarehouseName
        : item.outWarehouseName;

    Widget metaChip({
      required IconData icon,
      required String label,
      Color? tint,
    }) {
      final fg = tint ?? theme.colorScheme.onSurfaceVariant;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: (tint ?? theme.colorScheme.surfaceContainerHighest).withValues(
            alpha: tint != null ? 0.1 : 0.65,
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 3),
            Text(
              label,
              maxLines: 1,
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: fg,
              ),
            ),
          ],
        ),
      );
    }

    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: isLoadingItem ? null : () => _selectItem(item),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isLoadingItem
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outlineVariant.withAlpha(90),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        if (storeNo > 0) ...<Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '$storeNo',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w900,
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            storeName.isEmpty
                                ? item.documentNoLabel
                                : storeName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          item.documentNoLabel,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        metaChip(
                          icon: Icons.format_list_numbered_rounded,
                          label: '${item.lineCount} satir',
                        ),
                        metaChip(
                          icon: Icons.inventory_2_outlined,
                          label: AppFormatters.quantity(item.totalQuantity),
                          tint: Colors.teal.shade700,
                        ),
                        if (item.documentDate != null)
                          metaChip(
                            icon: Icons.calendar_today_outlined,
                            label: AppFormatters.date(item.documentDate!),
                          ),
                        if (item.deliveryDate != null)
                          metaChip(
                            icon: Icons.local_shipping_outlined,
                            label:
                                'Teslim ${AppFormatters.date(item.deliveryDate!)}',
                            tint: Colors.indigo.shade700,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (isLoadingItem)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(
                  Icons.chevron_right_rounded,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visibleItems = _filteredItems;
    final hasOtherStoreOrders =
        _filterByTargetWarehouse &&
        _allItems.isNotEmpty &&
        visibleItems.isEmpty;

    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.94,
        child: Material(
          color: theme.scaffoldBackgroundColor,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              10,
              4,
              10,
              8 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.fact_check_outlined,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Depo Siparisi Sec',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${visibleItems.length} siparis',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Kapat',
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: theme.colorScheme.outlineVariant.withAlpha(80),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: <Widget>[
                            _buildFilterPill(
                              theme,
                              label: 'Bugun',
                              selected:
                                  _datePreset == _OrderPickerDatePreset.today,
                              onTap: () => _applyDatePreset(
                                _OrderPickerDatePreset.today,
                              ),
                            ),
                            const SizedBox(width: 5),
                            _buildFilterPill(
                              theme,
                              label: 'Dun',
                              selected:
                                  _datePreset ==
                                  _OrderPickerDatePreset.yesterday,
                              onTap: () => _applyDatePreset(
                                _OrderPickerDatePreset.yesterday,
                              ),
                            ),
                            const SizedBox(width: 5),
                            _buildFilterPill(
                              theme,
                              label: 'Son 3 Gun',
                              selected:
                                  _datePreset ==
                                  _OrderPickerDatePreset.last3Days,
                              onTap: () => _applyDatePreset(
                                _OrderPickerDatePreset.last3Days,
                              ),
                            ),
                            const SizedBox(width: 5),
                            _buildFilterPill(
                              theme,
                              label: 'Son 7 Gun',
                              selected:
                                  _datePreset ==
                                  _OrderPickerDatePreset.last7Days,
                              onTap: () => _applyDatePreset(
                                _OrderPickerDatePreset.last7Days,
                              ),
                            ),
                            if (_hasTargetWarehouseFilterOption) ...<Widget>[
                              const SizedBox(width: 8),
                              _buildFilterPill(
                                theme,
                                label:
                                    'Depo ${widget.targetWarehouseNo} ($_targetWarehouseOrderCount)',
                                selected: _filterByTargetWarehouse,
                                onTap: () => setState(
                                  () => _filterByTargetWarehouse = true,
                                ),
                              ),
                              const SizedBox(width: 5),
                              _buildFilterPill(
                                theme,
                                label: 'Tum Subeler (${_allItems.length})',
                                selected: !_filterByTargetWarehouse,
                                onTap: () => setState(
                                  () => _filterByTargetWarehouse = false,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TerminalFilterButton(
                              label: 'Baslangic',
                              value: AppFormatters.date(_startDate),
                              onPressed: () => _pickDate(isStart: true),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: TerminalFilterButton(
                              label: 'Bitis',
                              value: AppFormatters.date(_endDate),
                              onPressed: () => _pickDate(isStart: false),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      TerminalResponsiveLookupRow(
                        breakpoint: 240,
                        field: TerminalLookupSearchField(
                          controller: _queryController,
                          onSearch: _load,
                          decoration: const InputDecoration(
                            labelText: 'Siparis veya sube ara',
                            hintText: 'Sube adi, no veya D110.1915',
                            isDense: true,
                            constraints: BoxConstraints(
                              minHeight: 42,
                              maxHeight: 42,
                            ),
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                        ),
                        action: FilledButton.icon(
                          onPressed: _isLoading ? null : _load,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('Listele'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: _errorMessage != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              _ValidationBlock(message: _errorMessage!),
                              const SizedBox(height: 8),
                              FilledButton.icon(
                                onPressed: _load,
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('Tekrar Dene'),
                              ),
                            ],
                          ),
                        )
                      : _isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : visibleItems.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.inbox_outlined,
                                  size: 36,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  hasOtherStoreOrders
                                      ? 'Depo ${widget.targetWarehouseNo} icin siparis yok, diger subelerde ${_allItems.length} siparis var.'
                                      : 'Secilen aralikta baglanabilir siparis bulunamadi.',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.center,
                                  children: <Widget>[
                                    if (hasOtherStoreOrders)
                                      FilledButton.icon(
                                        onPressed: () => setState(
                                          () =>
                                              _filterByTargetWarehouse = false,
                                        ),
                                        icon: const Icon(
                                          Icons.storefront_outlined,
                                          size: 18,
                                        ),
                                        label: Text(
                                          'Tum Subeleri Goster (${_allItems.length})',
                                        ),
                                      ),
                                    if (_datePreset ==
                                        _OrderPickerDatePreset.today)
                                      OutlinedButton.icon(
                                        onPressed: () => _applyDatePreset(
                                          _OrderPickerDatePreset.last3Days,
                                        ),
                                        icon: const Icon(
                                          Icons.date_range_rounded,
                                          size: 18,
                                        ),
                                        label: const Text('Son 3 Gunu Getir'),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          itemCount: visibleItems.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (context, index) =>
                              _buildOrderCard(theme, visibleItems[index]),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WarehouseLookupSheet extends StatefulWidget {
  const _WarehouseLookupSheet({
    required this.repository,
    required this.accessToken,
    required this.mobileWarehouseCatalogRepository,
  });

  final OutgoingWarehouseShipmentsRepository repository;
  final String accessToken;
  final MobileWarehouseCatalogLocalRepository mobileWarehouseCatalogRepository;

  @override
  State<_WarehouseLookupSheet> createState() => _WarehouseLookupSheetState();
}

class _WarehouseLookupSheetState extends State<_WarehouseLookupSheet> {
  late final TextEditingController _queryController;
  bool _isLoading = false;
  String? _errorMessage;
  List<WarehouseLookupItem> _items = const <WarehouseLookupItem>[];

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController();
    _load();
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final items = await widget.repository.searchWarehouses(
        accessToken: widget.accessToken,
        query: _queryController.text,
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _items = items;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      final catalogItems = await widget.mobileWarehouseCatalogRepository
          .searchWarehouses(query: _queryController.text);
      if (!mounted) {
        return;
      }

      if (catalogItems.isNotEmpty) {
        setState(() {
          _items = catalogItems
              .map((item) => item.toWarehouseLookupItem())
              .toList(growable: false);
          _isLoading = false;
        });
        return;
      }

      setState(() {
        _errorMessage = userFacingErrorMessage(error);
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = userFacingErrorMessage(error);
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _LookupScaffold(
      title: 'Depo Ara',
      subtitle: 'Depo no ya da ad ile arayabilirsiniz.',
      queryController: _queryController,
      hintText: 'Ornek: kestel veya 50',
      onSearch: _load,
      isLoading: _isLoading,
      errorMessage: _errorMessage,
      isEmpty: _items.isEmpty,
      emptyMessage: 'Sonuc bulunamadi.',
      child: ListView.separated(
        itemCount: _items.length,
        separatorBuilder: (context, index) => const SizedBox(height: 4),
        itemBuilder: (context, index) {
          final item = _items[index];

          return ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 2,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(
                color: Theme.of(
                  context,
                ).colorScheme.outlineVariant.withAlpha(80),
              ),
            ),
            title: Text(
              item.displayLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              '${item.district} ${item.province}'.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => Navigator.of(context).pop(item),
          );
        },
      ),
    );
  }
}

class _ProductLookupSheet extends StatefulWidget {
  const _ProductLookupSheet({
    required this.repository,
    required this.accessToken,
    required this.warehouseNo,
    required this.initialQuery,
  });

  final OutgoingWarehouseShipmentsRepository repository;
  final String accessToken;
  final String warehouseNo;
  final String initialQuery;

  @override
  State<_ProductLookupSheet> createState() => _ProductLookupSheetState();
}

class _ProductLookupSheetState extends State<_ProductLookupSheet> {
  late final TextEditingController _queryController;
  bool _isLoading = false;
  bool _hideDelistedProducts = false;
  String? _errorMessage;
  List<ProductLookupItem> _items = const <ProductLookupItem>[];

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: widget.initialQuery);
    if (widget.initialQuery.trim().length >= 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_queryController.text.trim().length < 2) {
      setState(() {
        _errorMessage = 'En az 2 karakter girin.';
        _items = const <ProductLookupItem>[];
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final items = await widget.repository.searchProducts(
        accessToken: widget.accessToken,
        warehouseNo: widget.warehouseNo,
        query: _queryController.text,
        includeDelisted: !_hideDelistedProducts,
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _items = items;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = userFacingErrorMessage(error);
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _LookupScaffold(
      title: 'Urun Ara',
      subtitle:
          'Stok adi, stok kodu veya barkod ile arayabilirsiniz. Arama deposu: ${widget.warehouseNo}',
      queryController: _queryController,
      hintText: 'Ornek: sut, 015550 veya 8690000000000',
      onSearch: _load,
      isLoading: _isLoading,
      errorMessage: _errorMessage,
      isEmpty: _items.isEmpty,
      emptyMessage: 'Sonuc bulunamadi.',
      filter: FilterChip(
        label: const Text('Pasif/DLS gizle'),
        avatar: Icon(
          _hideDelistedProducts
              ? Icons.visibility_off_rounded
              : Icons.visibility_rounded,
          size: 18,
        ),
        selected: _hideDelistedProducts,
        onSelected: _isLoading
            ? null
            : (selected) {
                setState(() => _hideDelistedProducts = selected);
                if (_queryController.text.trim().length >= 2) {
                  _load();
                }
              },
      ),
      child: ListView.separated(
        itemCount: _items.length,
        separatorBuilder: (context, index) => const SizedBox(height: 4),
        itemBuilder: (context, index) {
          final item = _items[index];

          return ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 2,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(
                color: Theme.of(
                  context,
                ).colorScheme.outlineVariant.withAlpha(80),
              ),
            ),
            title: Text(
              item.displayLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              'Birim: ${item.unitName}  |  Fiyat: ${AppFormatters.currency(item.price)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: item.isOrderBlocked
                ? const Icon(Icons.warning_amber_rounded)
                : const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).pop(item),
          );
        },
      ),
    );
  }
}

class _LookupScaffold extends StatelessWidget {
  const _LookupScaffold({
    required this.title,
    required this.subtitle,
    required this.queryController,
    required this.hintText,
    required this.onSearch,
    required this.isLoading,
    required this.errorMessage,
    required this.isEmpty,
    required this.emptyMessage,
    this.filter,
    required this.child,
  });

  final String title;
  final String subtitle;
  final TextEditingController queryController;
  final String hintText;
  final Future<void> Function() onSearch;
  final bool isLoading;
  final String? errorMessage;
  final bool isEmpty;
  final String emptyMessage;
  final Widget? filter;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final viewInsets = MediaQuery.viewInsetsOf(context);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: viewInsets.bottom),
        child: FractionallySizedBox(
          heightFactor: 0.88,
          child: Material(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Column(
                children: <Widget>[
                  SectionCard(
                    title: title,
                    subtitle: subtitle,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        _ResponsiveSearchRow(
                          textField: TerminalLookupSearchField(
                            controller: queryController,
                            onSearch: onSearch,
                            decoration: InputDecoration(
                              labelText: 'Arama',
                              hintText: hintText,
                            ),
                          ),
                          button: FilledButton.icon(
                            onPressed: isLoading ? null : onSearch,
                            icon: const Icon(Icons.search_rounded),
                            label: const Text('Ara'),
                          ),
                        ),
                        if (filter != null) ...<Widget>[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: filter!,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: errorMessage != null
                        ? _ValidationBlock(message: errorMessage!)
                        : isLoading
                        ? const Center(child: CircularProgressIndicator())
                        : isEmpty
                        ? Center(
                            child: Text(
                              emptyMessage,
                              style: Theme.of(context).textTheme.bodyLarge,
                            ),
                          )
                        : child,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarcodeResolutionAttempt {
  const _BarcodeResolutionAttempt.resolved(this.result)
    : shouldFallback = false,
      errorMessage = null;

  const _BarcodeResolutionAttempt.fallback()
    : result = null,
      shouldFallback = true,
      errorMessage = null;

  const _BarcodeResolutionAttempt.handledError(this.errorMessage)
    : result = null,
      shouldFallback = false;

  final BarcodeResolutionResult? result;
  final bool shouldFallback;
  final String? errorMessage;
}

class _ManualShipmentLineDraft {
  _ManualShipmentLineDraft({Map<String, dynamic>? draft, this.onChanged})
    : stockCodeController = TextEditingController(),
      barcodeController = TextEditingController(),
      quantityController = TextEditingController() {
    if (draft != null) {
      stockCodeController.text = draft['stockCode']?.toString() ?? '';
      barcodeController.text = draft['barcode']?.toString() ?? '';
      quantityController.text = draft['quantity']?.toString() ?? '';
      quantityStep = _shipmentQuantityStep(draft['quantityStep']);
      final productJson = _shipmentDraftMap(draft['selectedProduct']);
      if (productJson != null) {
        selectedProduct = ProductLookupItem.fromJson(productJson);
        barcodeController.clear();
      }
    }
    for (final controller in _controllers) {
      controller.addListener(_notifyChanged);
    }
  }

  final TextEditingController stockCodeController;
  final TextEditingController barcodeController;
  final TextEditingController quantityController;
  final FocusNode barcodeFocusNode = FocusNode();
  final VoidCallback? onChanged;
  ProductLookupItem? selectedProduct;
  double quantityStep = 1;
  String? lookupStatusMessage;
  bool isLookupStatusLoading = false;
  bool isLookupStatusError = false;
  int barcodeRequestId = 0;

  List<TextEditingController> get _controllers => <TextEditingController>[
    stockCodeController,
    barcodeController,
    quantityController,
  ];

  bool get hasContent =>
      selectedProduct != null ||
      stockCodeController.text.trim().isNotEmpty ||
      barcodeController.text.trim().isNotEmpty ||
      quantityController.text.trim().isNotEmpty;

  void applyProduct(ProductLookupItem product) {
    selectedProduct = product;
    stockCodeController.text = product.stockCode;
    barcodeController.clear();
    if (quantityController.text.trim().isEmpty) {
      quantityController.text = productEntryController.formatQuantity(1);
    }
  }

  void clear() {
    barcodeFocusNode.unfocus();
    stockCodeController.clear();
    barcodeController.clear();
    quantityController.clear();
    selectedProduct = null;
    quantityStep = 1;
    lookupStatusMessage = null;
    isLookupStatusLoading = false;
    isLookupStatusError = false;
  }

  void setLookupStatus(
    String message, {
    bool isLoading = false,
    bool isError = false,
  }) {
    lookupStatusMessage = message;
    isLookupStatusLoading = isLoading;
    isLookupStatusError = isError;
  }

  void clearLookupStatus() {
    lookupStatusMessage = null;
    isLookupStatusLoading = false;
    isLookupStatusError = false;
  }

  void dispose() {
    barcodeFocusNode.dispose();
    stockCodeController.dispose();
    barcodeController.dispose();
    quantityController.dispose();
  }

  Map<String, dynamic> toDraftJson() {
    return <String, dynamic>{
      'stockCode': stockCodeController.text,
      'barcode': barcodeController.text,
      'quantity': quantityController.text,
      'quantityStep': quantityStep,
      'selectedProduct': selectedProduct == null
          ? null
          : _shipmentProductJson(selectedProduct!),
    };
  }

  void _notifyChanged() => onChanged?.call();
}

class _LinkedShipmentLineDraft {
  _LinkedShipmentLineDraft({
    required this.lineGuid,
    required this.modelCode,
    required String stockCode,
    required String stockName,
    required String unitName,
    required this.unitPointer,
    required this.orderQuantity,
    required this.maxQuantity,
    required this.unitPrice,
    required this.description,
    required this.partyCode,
    required this.lotNo,
    required this.projectCode,
    required this.warehouseOrderNo,
    this.greenGrocerCase,
    this.greenGrocerRequest,
    this.scannedLabelCount = 0,
    this.quantityStep = 1,
    this.selectedProduct,
    this.onChanged,
  }) : stockCodeController = TextEditingController(text: stockCode),
       barcodeController = TextEditingController(),
       stockNameController = TextEditingController(text: stockName),
       unitNameController = TextEditingController(text: unitName),
       quantityController = TextEditingController() {
    for (final controller in _controllers) {
      controller.addListener(_notifyChanged);
    }
  }

  final String lineGuid;
  final String modelCode;
  final TextEditingController stockCodeController;
  final TextEditingController barcodeController;
  final TextEditingController stockNameController;
  final TextEditingController unitNameController;
  final int unitPointer;
  final double orderQuantity;
  final double maxQuantity;
  final double unitPrice;
  final String description;
  final String partyCode;
  final int lotNo;
  final String projectCode;
  final String warehouseOrderNo;
  final WarehouseOrderLineGreenGrocerCase? greenGrocerCase;
  final WarehouseOrderLineGreenGrocerRequest? greenGrocerRequest;
  int scannedLabelCount;
  final TextEditingController quantityController;
  final FocusNode barcodeFocusNode = FocusNode();
  final VoidCallback? onChanged;
  ProductLookupItem? selectedProduct;
  double quantityStep;
  int barcodeRequestId = 0;

  String get stockCode => stockCodeController.text;
  String get stockName => stockNameController.text;
  String get unitName => unitNameController.text;
  bool get isOrderLinked => lineGuid.trim().isNotEmpty;
  double get actualQuantity =>
      productEntryController.readQuantity(quantityController.text, fallback: 0);
  double get remainingQuantity =>
      (maxQuantity - actualQuantity).clamp(0.0, double.infinity);
  bool get hasContent =>
      isOrderLinked ||
      selectedProduct != null ||
      stockCodeController.text.trim().isNotEmpty ||
      barcodeController.text.trim().isNotEmpty ||
      quantityController.text.trim().isNotEmpty;
  bool get isLookupStatusLoading => _isLookupStatusLoading;
  bool get isLookupStatusError => _isLookupStatusError;
  String? get lookupStatusMessage => _lookupStatusMessage;

  String? _lookupStatusMessage;
  bool _isLookupStatusLoading = false;
  bool _isLookupStatusError = false;

  List<TextEditingController> get _controllers => <TextEditingController>[
    stockCodeController,
    barcodeController,
    stockNameController,
    unitNameController,
    quantityController,
  ];

  factory _LinkedShipmentLineDraft.empty({VoidCallback? onChanged}) {
    return _LinkedShipmentLineDraft(
      lineGuid: '',
      modelCode: '',
      stockCode: '',
      stockName: '',
      unitName: '',
      unitPointer: 1,
      orderQuantity: 0,
      maxQuantity: 0,
      unitPrice: 0,
      description: '',
      partyCode: '',
      lotNo: 0,
      projectCode: '',
      warehouseOrderNo: '',
      onChanged: onChanged,
    );
  }

  factory _LinkedShipmentLineDraft.fromOrderItem(
    WarehouseOrderDetailItem item, {
    VoidCallback? onChanged,
  }) {
    final draft = _LinkedShipmentLineDraft(
      lineGuid: item.lineGuid,
      modelCode: item.modelCode,
      stockCode: item.stockCode,
      stockName: item.stockName,
      unitName: item.unitName,
      unitPointer: 1,
      orderQuantity: item.quantity,
      maxQuantity: item.remainingQuantity,
      unitPrice: item.unitPrice,
      description: item.description,
      partyCode: '',
      lotNo: 0,
      projectCode: item.projectCode,
      warehouseOrderNo: '',
      greenGrocerCase: item.greenGrocerCase,
      greenGrocerRequest: item.greenGrocerRequest,
      onChanged: onChanged,
    );
    draft.barcodeController.text = item.barcode;
    return draft;
  }

  factory _LinkedShipmentLineDraft.fromDraftJson(
    Map<String, dynamic> json, {
    VoidCallback? onChanged,
  }) {
    final productJson = _shipmentDraftMap(json['selectedProduct']);
    final selectedProduct = productJson == null
        ? null
        : ProductLookupItem.fromJson(productJson);
    final greenGrocerJson = _shipmentDraftMap(json['greenGrocerCase']);
    final greenGrocerRequestJson = _shipmentDraftMap(
      json['greenGrocerRequest'],
    );
    final draft = _LinkedShipmentLineDraft(
      lineGuid: json['lineGuid']?.toString() ?? '',
      modelCode: json['modelCode']?.toString() ?? '',
      stockCode: json['stockCode']?.toString() ?? '',
      stockName: json['stockName']?.toString() ?? '',
      unitName: json['unitName']?.toString() ?? '',
      unitPointer: 1,
      orderQuantity:
          double.tryParse(json['orderQuantity']?.toString() ?? '') ?? 0,
      maxQuantity: double.tryParse(json['maxQuantity']?.toString() ?? '') ?? 0,
      unitPrice: double.tryParse(json['unitPrice']?.toString() ?? '') ?? 0,
      description: json['description']?.toString() ?? '',
      partyCode: json['partyCode']?.toString() ?? '',
      lotNo: int.tryParse(json['lotNo']?.toString() ?? '') ?? 0,
      projectCode: json['projectCode']?.toString() ?? '',
      warehouseOrderNo: json['warehouseOrderNo']?.toString() ?? '',
      greenGrocerCase: greenGrocerJson == null
          ? null
          : WarehouseOrderLineGreenGrocerCase.fromJson(greenGrocerJson),
      greenGrocerRequest: greenGrocerRequestJson == null
          ? null
          : WarehouseOrderLineGreenGrocerRequest.fromJson(
              greenGrocerRequestJson,
            ),
      scannedLabelCount:
          int.tryParse(json['scannedLabelCount']?.toString() ?? '') ?? 0,
      quantityStep: _shipmentQuantityStep(json['quantityStep']),
      selectedProduct: selectedProduct,
      onChanged: onChanged,
    );
    draft.barcodeController.text = selectedProduct == null
        ? json['barcode']?.toString() ?? ''
        : '';
    draft.quantityController.text = json['quantity']?.toString() ?? '';
    return draft;
  }

  void applyProduct(
    ProductLookupItem product, {
    bool countAsLabelScan = false,
  }) {
    applyScannedProduct(product);
    if (countAsLabelScan) {
      recordLabelScan();
    }
    if (quantityController.text.trim().isEmpty) {
      quantityController.text = productEntryController.formatQuantity(1);
    }
  }

  void applyScannedProduct(ProductLookupItem product) {
    selectedProduct = product;
    if (product.stockCode.trim().isNotEmpty) {
      stockCodeController.text = product.stockCode;
    }
    barcodeController.clear();
    if (product.stockName.trim().isNotEmpty) {
      stockNameController.text = product.stockName;
    }
    if (product.unitName.trim().isNotEmpty) {
      unitNameController.text = product.unitName;
    }
  }

  void clearShipmentQuantity() {
    quantityController.clear();
    scannedLabelCount = 0;
  }

  void recordLabelScan() {
    scannedLabelCount += 1;
  }

  void addLabelScans(int count) {
    if (count > 0) {
      scannedLabelCount += count;
    }
  }

  void clear() {
    barcodeFocusNode.unfocus();
    stockCodeController.clear();
    barcodeController.clear();
    stockNameController.clear();
    unitNameController.clear();
    quantityController.clear();
    scannedLabelCount = 0;
    selectedProduct = null;
    quantityStep = 1;
    _lookupStatusMessage = null;
    _isLookupStatusLoading = false;
    _isLookupStatusError = false;
  }

  void setLookupStatus(
    String message, {
    bool isLoading = false,
    bool isError = false,
  }) {
    _lookupStatusMessage = message;
    _isLookupStatusLoading = isLoading;
    _isLookupStatusError = isError;
  }

  void clearLookupStatus() {
    _lookupStatusMessage = null;
    _isLookupStatusLoading = false;
    _isLookupStatusError = false;
  }

  void dispose() {
    barcodeFocusNode.dispose();
    stockCodeController.dispose();
    barcodeController.dispose();
    stockNameController.dispose();
    unitNameController.dispose();
    quantityController.dispose();
  }

  Map<String, dynamic> toDraftJson() {
    return <String, dynamic>{
      'lineGuid': lineGuid,
      'modelCode': modelCode,
      'stockCode': stockCode,
      'barcode': barcodeController.text,
      'stockName': stockName,
      'unitName': unitName,
      'unitPointer': unitPointer,
      'orderQuantity': orderQuantity,
      'maxQuantity': maxQuantity,
      'unitPrice': unitPrice,
      'description': description,
      'partyCode': partyCode,
      'lotNo': lotNo,
      'projectCode': projectCode,
      'warehouseOrderNo': warehouseOrderNo,
      'greenGrocerCase': greenGrocerCase?.toJson(),
      'greenGrocerRequest': greenGrocerRequest?.toJson(),
      'scannedLabelCount': scannedLabelCount,
      'quantity': quantityController.text,
      'quantityStep': quantityStep,
      'selectedProduct': selectedProduct == null
          ? null
          : _shipmentProductJson(selectedProduct!),
    };
  }

  void _notifyChanged() => onChanged?.call();
}

class _SelectedWarehouseOrder {
  const _SelectedWarehouseOrder({required this.item, required this.detail});

  final WarehouseOrderListItem item;
  final WarehouseOrderDetail detail;

  factory _SelectedWarehouseOrder.fromDraftJson(Map<String, dynamic> json) {
    final itemJson = _shipmentDraftMap(json['item']) ?? <String, dynamic>{};
    final detailJson = _shipmentDraftMap(json['detail']) ?? <String, dynamic>{};
    return _SelectedWarehouseOrder(
      item: WarehouseOrderListItem.fromJson(itemJson),
      detail: WarehouseOrderDetail.fromJson(detailJson),
    );
  }

  Map<String, dynamic> toDraftJson() {
    return <String, dynamic>{
      'item': _warehouseOrderItemJson(item),
      'detail': _warehouseOrderDetailJson(detail),
    };
  }
}

double _effectiveShipmentMaximumQuantity(double? maximum) {
  if (maximum == null || maximum <= 0) {
    return _maxShipmentLineQuantity;
  }

  return maximum < _maxShipmentLineQuantity
      ? maximum
      : _maxShipmentLineQuantity;
}

String? _shipmentQuantityFieldError(
  String? value, {
  double? maximum,
  String? maximumMessage,
}) {
  final rawText = (value ?? '').trim();
  if (_looksLikeBarcodeQuantityInput(rawText)) {
    return 'Barkod miktar alaninda';
  }

  final quantity = productEntryController.readQuantity(
    rawText,
    fallback: double.nan,
  );
  if (quantity.isNaN || quantity <= 0) {
    return 'Miktar > 0';
  }

  if (quantity > _maxShipmentLineQuantity) {
    return 'Maks. ${AppFormatters.quantity(_maxShipmentLineQuantity)}';
  }

  final effectiveMaximum = maximum;
  if (effectiveMaximum != null &&
      effectiveMaximum > 0 &&
      quantity > effectiveMaximum) {
    return maximumMessage ??
        'Maks. ${AppFormatters.quantity(effectiveMaximum)}';
  }

  return null;
}

String? _shipmentQuantitySubmitError(
  String value, {
  required String lineLabel,
  double? maximum,
  String? maximumMessage,
}) {
  final rawText = value.trim();
  if (_looksLikeBarcodeQuantityInput(rawText)) {
    return '$lineLabel miktar alaninda barkod/uzun okutma degeri var. Barkodu urun alanina okutun.';
  }

  final quantity = productEntryController.readQuantity(
    rawText,
    fallback: double.nan,
  );
  if (quantity.isNaN || quantity <= 0) {
    return '$lineLabel icin miktar sifirdan buyuk olmali.';
  }

  if (quantity > _maxShipmentLineQuantity) {
    return '$lineLabel icin miktar ${AppFormatters.quantity(_maxShipmentLineQuantity)} ustunde olamaz.';
  }

  final effectiveMaximum = maximum;
  if (effectiveMaximum != null &&
      effectiveMaximum > 0 &&
      quantity > effectiveMaximum) {
    return maximumMessage ??
        '$lineLabel icin miktar ${AppFormatters.quantity(effectiveMaximum)} ustunde olamaz.';
  }

  return null;
}

String? _joinShipmentWarningLabels(List<String> labels) {
  final normalized = labels
      .map((label) => label.trim())
      .where((label) => label.isNotEmpty)
      .toList(growable: false);
  if (normalized.isEmpty) {
    return null;
  }

  return normalized.join(' | ');
}

bool _looksLikeBarcodeQuantityInput(String value) {
  return _barcodeLikeQuantityPattern.hasMatch(value.trim());
}

class _ShipmentQuantityInputFormatter extends TextInputFormatter {
  const _ShipmentQuantityInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final rawText = newValue.text.trim();
    if (rawText.isEmpty) {
      return newValue;
    }

    if (_looksLikeBarcodeQuantityInput(rawText)) {
      return oldValue;
    }

    final quantity = productEntryController.readQuantity(
      rawText,
      fallback: double.nan,
    );
    if (!quantity.isNaN && quantity > _maxShipmentLineQuantity) {
      return oldValue;
    }

    return newValue;
  }
}

Map<String, dynamic>? _shipmentDraftMap(Object? value) {
  return switch (value) {
    final Map<String, dynamic> map => Map<String, dynamic>.from(map),
    final Map map => map.map((key, item) => MapEntry(key.toString(), item)),
    _ => null,
  };
}

double _shipmentQuantityStep(Object? value) {
  final normalized = value?.toString().trim().replaceAll(',', '.') ?? '';
  final parsed = double.tryParse(normalized);
  if (parsed == null || parsed <= 0) {
    return 1;
  }

  return parsed;
}

Map<String, dynamic> _shipmentWarehouseJson(WarehouseLookupItem item) {
  return <String, dynamic>{
    'warehouseNo': item.warehouseNo,
    'warehouseName': item.warehouseName,
    'address': item.address,
    'district': item.district,
    'province': item.province,
  };
}

Map<String, dynamic> _shipmentProductJson(ProductLookupItem item) {
  return <String, dynamic>{
    'warehouseNo': item.warehouseNo,
    'barcode': item.barcode,
    'stockCode': item.stockCode,
    'stockName': item.stockName,
    'modelCode': item.modelCode,
    'price': item.price,
    'unitName': item.unitName,
    'unitMultiplier': item.unitMultiplier,
    'isPassive': item.isPassive,
    'isDelisted': item.isDelisted,
    'delistReason': item.delistReason,
    'isOrderBlocked': item.isOrderBlocked,
  };
}

Map<String, dynamic> _warehouseOrderItemJson(WarehouseOrderListItem item) {
  return <String, dynamic>{
    'documentKey': item.documentKey,
    'documentDate': item.documentDate?.toIso8601String(),
    'documentSerie': item.documentSerie,
    'documentOrderNo': item.documentOrderNo,
    'documentNumber': item.documentNumber,
    'warehouseNo': item.warehouseNo,
    'warehouseName': item.warehouseName,
    'relatedWarehouseNo': item.relatedWarehouseNo,
    'relatedWarehouseName': item.relatedWarehouseName,
    'inWarehouseNo': item.inWarehouseNo,
    'inWarehouseName': item.inWarehouseName,
    'outWarehouseNo': item.outWarehouseNo,
    'outWarehouseName': item.outWarehouseName,
    'lineCount': item.lineCount,
    'totalQuantity': item.totalQuantity,
    'totalAmount': item.totalAmount,
    'deliveryDate': item.deliveryDate?.toIso8601String(),
  };
}

Map<String, dynamic> _warehouseOrderDetailJson(WarehouseOrderDetail detail) {
  return <String, dynamic>{
    'header': _warehouseOrderHeaderJson(detail.header),
    'items': detail.items.map(_warehouseOrderDetailItemJson).toList(),
  };
}

Map<String, dynamic> _warehouseOrderHeaderJson(
  WarehouseOrderDetailHeader item,
) {
  return <String, dynamic>{
    'documentKey': item.documentKey,
    'documentDate': item.documentDate?.toIso8601String(),
    'deliveryDate': item.deliveryDate?.toIso8601String(),
    'documentSerie': item.documentSerie,
    'documentOrderNo': item.documentOrderNo,
    'documentNumber': item.documentNumber,
    'warehouseNo': item.warehouseNo,
    'warehouseName': item.warehouseName,
    'relatedWarehouseNo': item.relatedWarehouseNo,
    'relatedWarehouseName': item.relatedWarehouseName,
    'inWarehouseNo': item.inWarehouseNo,
    'inWarehouseName': item.inWarehouseName,
    'outWarehouseNo': item.outWarehouseNo,
    'outWarehouseName': item.outWarehouseName,
    'lineCount': item.lineCount,
    'totalQuantity': item.totalQuantity,
    'totalDeliveredQuantity': item.totalDeliveredQuantity,
    'totalRemainingQuantity': item.totalRemainingQuantity,
    'totalAmount': item.totalAmount,
    'isClosed': item.isClosed,
  };
}

Map<String, dynamic> _warehouseOrderDetailItemJson(
  WarehouseOrderDetailItem item,
) {
  return <String, dynamic>{
    'lineNo': item.lineNo,
    'stockCode': item.stockCode,
    'stockName': item.stockName,
    'unitName': item.unitName,
    'unitPointer': item.unitPointer,
    'quantity': item.quantity,
    'deliveredQuantity': item.deliveredQuantity,
    'remainingQuantity': item.remainingQuantity,
    'unitPrice': item.unitPrice,
    'lineAmount': item.lineAmount,
    'isClosed': item.isClosed,
    'description': item.description,
    'packageCode': item.packageCode,
    'projectCode': item.projectCode,
    'modelCode': item.modelCode,
    'lineGuid': item.lineGuid,
    'greenGrocerCase': item.greenGrocerCase?.toJson(),
  };
}

class _ResponsiveSearchRow extends StatelessWidget {
  const _ResponsiveSearchRow({required this.textField, required this.button});

  final Widget textField;
  final Widget button;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 360) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[textField, const SizedBox(height: 8), button],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(child: textField),
            const SizedBox(width: 12),
            button,
          ],
        );
      },
    );
  }
}

class _ShipmentModeButton extends StatelessWidget {
  const _ShipmentModeButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: selected ? colorScheme.primaryContainer : colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: selected ? colorScheme.primary : colorScheme.outlineVariant,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: 38,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      icon,
                      size: 16,
                      color: selected
                          ? colorScheme.onPrimaryContainer
                          : colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OrderLinkedLineProgressBand extends StatelessWidget {
  const _OrderLinkedLineProgressBand({
    required this.line,
    required this.isQuantityLimited,
  });

  final _LinkedShipmentLineDraft line;
  final bool isQuantityLimited;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: line.quantityController,
      builder: (context, _) {
        final actual = productEntryController.readQuantity(
          line.quantityController.text,
          fallback: 0,
        );
        final target = line.maxQuantity > 0
            ? line.maxQuantity
            : line.orderQuantity;
        final isExceeded =
            isQuantityLimited &&
            line.maxQuantity > 0 &&
            actual > line.maxQuantity;
        final isOverWarning =
            !isQuantityLimited &&
            line.maxQuantity > 0 &&
            actual > line.maxQuantity;
        final isPending = actual <= 0;
        final isComplete =
            !isPending &&
            !isExceeded &&
            !isOverWarning &&
            target > 0 &&
            actual >= target;

        final color = isExceeded
            ? theme.colorScheme.error
            : isOverWarning
            ? Colors.amber.shade900
            : isPending
            ? Colors.blueGrey.shade600
            : isComplete
            ? Colors.teal.shade700
            : Colors.amber.shade900;
        final icon = isExceeded
            ? Icons.error_outline_rounded
            : isOverWarning
            ? Icons.warning_amber_rounded
            : isPending
            ? Icons.hourglass_empty_rounded
            : isComplete
            ? Icons.check_circle_outline_rounded
            : Icons.timelapse_rounded;
        final status = isExceeded
            ? 'Kalan asildi'
            : isOverWarning
            ? 'Fazla sevk'
            : isPending
            ? 'Bekliyor'
            : isComplete
            ? 'Tam'
            : 'Kismi';
        final progress = target > 0 ? (actual / target).clamp(0.0, 1.0) : 0.0;
        final unitSuffix = line.unitName.trim().isEmpty
            ? ''
            : ' ${line.unitName.trim()}';
        final summary =
            'Sip. ${AppFormatters.quantity(line.orderQuantity)} · '
            'Kalan ${AppFormatters.quantity(line.remainingQuantity)} · '
            'Sevk ${AppFormatters.quantity(actual)}$unitSuffix';

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            border: Border.all(color: color.withValues(alpha: 0.4)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(icon, size: 15, color: color),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      status,
                      maxLines: 1,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
              if (target > 0) ...<Widget>[
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 3,
                    backgroundColor: color.withValues(alpha: 0.16),
                    valueColor: AlwaysStoppedAnimation<Color>(color),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _GreenGrocerCaseRequestBand extends StatelessWidget {
  const _GreenGrocerCaseRequestBand({required this.line});

  final _LinkedShipmentLineDraft line;

  @override
  Widget build(BuildContext context) {
    final request = line.greenGrocerRequest!;
    final requested = request.requestedCaseCount;
    final scanned = line.scannedLabelCount.toDouble();
    final exceeded = requested > 0 && scanned > requested;
    final complete = requested > 0 && scanned >= requested;
    final color = exceeded
        ? Theme.of(context).colorScheme.error
        : complete
        ? Colors.teal.shade700
        : Colors.blueGrey.shade700;
    final status = exceeded
        ? 'Talep asildi'
        : complete
        ? 'Etiket tamam'
        : 'Etiket bekliyor';
    final progress = requested > 0
        ? (scanned / requested).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                exceeded
                    ? Icons.warning_amber_rounded
                    : complete
                    ? Icons.check_circle_outline_rounded
                    : Icons.qr_code_scanner_rounded,
                size: 15,
                color: color,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  'Sube talebi ${AppFormatters.quantity(requested)} kasa | '
                  'Okutulan ${line.scannedLabelCount}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                status,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          if (requested > 0) ...<Widget>[
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 3,
                backgroundColor: color.withValues(alpha: 0.16),
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _GreenGrocerShipmentBand extends StatelessWidget {
  const _GreenGrocerShipmentBand({required this.line});

  final _LinkedShipmentLineDraft line;

  @override
  Widget build(BuildContext context) {
    final snapshot = line.greenGrocerCase!;
    return AnimatedBuilder(
      animation: line.quantityController,
      builder: (context, child) {
        final actual = productEntryController.readQuantity(
          line.quantityController.text,
          fallback: 0,
        );
        final expected = snapshot.estimatedQuantity;
        final previous = snapshot.actualShippedQuantity ?? 0;
        final total = previous + actual;
        final currentEstimatedCases =
            snapshot.averageKgPerCase != null &&
                snapshot.averageKgPerCase! > 0 &&
                actual > 0
            ? actual / snapshot.averageKgPerCase!
            : 0.0;
        final totalEstimatedCases =
            (snapshot.actualShippedCaseCount ?? 0) + currentEstimatedCases;
        final caseCountExceeded =
            snapshot.inputQuantity > 0 &&
            totalEstimatedCases > snapshot.inputQuantity;
        final isPending = actual <= 0;
        final warningLimit = expected > 0
            ? expected * (1 + (snapshot.overDeliveryTolerancePercent / 100))
            : 0.0;
        final criticalLimit = expected > 0
            ? expected * snapshot.severeOverDeliveryMultiplier
            : 0.0;
        final severity = isPending || expected <= 0
            ? _GreenGrocerShipmentSeverity.normal
            : total >= criticalLimit
            ? _GreenGrocerShipmentSeverity.critical
            : total > expected ||
                  caseCountExceeded ||
                  snapshot.requiresManualApproval
            ? _GreenGrocerShipmentSeverity.warning
            : _GreenGrocerShipmentSeverity.normal;

        final color = isPending
            ? Colors.blueGrey.shade600
            : switch (severity) {
                _GreenGrocerShipmentSeverity.normal => Colors.teal.shade700,
                _GreenGrocerShipmentSeverity.warning => Colors.amber.shade900,
                _GreenGrocerShipmentSeverity.critical => Colors.red.shade800,
              };
        final icon = isPending
            ? Icons.hourglass_empty_rounded
            : switch (severity) {
                _GreenGrocerShipmentSeverity.normal =>
                  Icons.check_circle_outline_rounded,
                _GreenGrocerShipmentSeverity.warning =>
                  Icons.warning_amber_rounded,
                _GreenGrocerShipmentSeverity.critical =>
                  Icons.error_outline_rounded,
              };

        final String status;
        if (isPending) {
          status = 'Bekliyor';
        } else if (severity == _GreenGrocerShipmentSeverity.critical &&
            expected > 0) {
          final ratio = double.parse((total / expected).toStringAsFixed(2));
          status = 'KRITIK ${AppFormatters.quantity(ratio)}x';
        } else if (severity == _GreenGrocerShipmentSeverity.warning) {
          if (expected > 0 && total > warningLimit) {
            final overPercent = ((total - expected) / expected * 100).round();
            status = '+%$overPercent Uyari';
          } else {
            status = 'Kontrol';
          }
        } else {
          status = 'Uygun';
        }

        final difference = total - expected;
        final remaining = (expected - total) > 0 ? (expected - total) : 0.0;
        final progress = expected > 0
            ? (total / expected).clamp(0.0, 1.0)
            : 0.0;
        final caseCountInfo = totalEstimatedCases > 0
            ? 'Tah. sevk kasa: ${AppFormatters.quantity(totalEstimatedCases)} / ${AppFormatters.quantity(snapshot.inputQuantity)}'
            : 'Tahmini sevk kasa hesabi yok';
        final coeffInfo =
            snapshot.averageKgPerCase != null && snapshot.averageKgPerCase! > 0
            ? ' | Katsayi ${AppFormatters.quantity(snapshot.averageKgPerCase!)} KG/kasa'
            : '';
        final priorInfo =
            snapshot.priorAverageKgPerCase != null &&
                snapshot.priorAverageKgPerCase! > 0
            ? ' | Onceki ort ${AppFormatters.quantity(snapshot.priorAverageKgPerCase!)} KG'
            : '';
        final detailText = isPending
            ? 'Istenen ${AppFormatters.quantity(snapshot.inputQuantity)} '
                  '${snapshot.displayInputMode} | '
                  'Hedef ${AppFormatters.quantity(expected)} ${snapshot.microUnit} | '
                  '${previous > 0 ? 'Onceki ${AppFormatters.quantity(previous)} | ' : ''}'
                  'Kalan ${AppFormatters.quantity(remaining)} ${snapshot.microUnit} | '
                  '$caseCountInfo$coeffInfo$priorInfo'
            : 'Istenen ${AppFormatters.quantity(snapshot.inputQuantity)} '
                  '${snapshot.displayInputMode} | '
                  'Hedef ${AppFormatters.quantity(expected)} ${snapshot.microUnit} | '
                  '${previous > 0 ? 'Onceki ${AppFormatters.quantity(previous)} | ' : ''}'
                  'Bu ${AppFormatters.quantity(actual)} | '
                  'Toplam ${AppFormatters.quantity(total)} | '
                  'Kalan ${AppFormatters.quantity(remaining)} | '
                  'Fark ${difference >= 0 ? '+' : ''}'
                  '${AppFormatters.quantity(difference)} | '
                  '$caseCountInfo$coeffInfo$priorInfo';
        final compactText =
            'Sip. ${AppFormatters.quantity(expected)} ${snapshot.microUnit}'
            ' | Tah. ${AppFormatters.quantity(snapshot.inputQuantity)} kasa'
            ' | Sevk ${AppFormatters.quantity(total)} ${snapshot.microUnit}'
            '${totalEstimatedCases > 0 ? ' / ${AppFormatters.quantity(totalEstimatedCases)} kasa' : ''}';

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: color.withValues(
              alpha: severity == _GreenGrocerShipmentSeverity.critical
                  ? 0.14
                  : 0.08,
            ),
            border: Border.all(
              color: color.withValues(
                alpha: severity == _GreenGrocerShipmentSeverity.critical
                    ? 0.75
                    : 0.45,
              ),
              width: severity == _GreenGrocerShipmentSeverity.critical
                  ? 1.4
                  : 1,
            ),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(icon, color: color, size: 17),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Tooltip(
                      message: detailText,
                      child: Text(
                        compactText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      status,
                      maxLines: 1,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
              if (expected > 0) ...<Widget>[
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 3,
                    backgroundColor: color.withValues(alpha: 0.16),
                    valueColor: AlwaysStoppedAnimation<Color>(color),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F1EA),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant.withAlpha(90),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: const Color(0xFF6B5A4A),
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: const Color(0xFF231C17),
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _ValidationBlock extends StatelessWidget {
  const _ValidationBlock({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFE5E5),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFEAA3A3)),
      ),
      child: Text(
        message,
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(color: const Color(0xFF7A1818)),
      ),
    );
  }
}
