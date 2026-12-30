import 'dart:async';

import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/core/config/app_config.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/green_grocer/product_cases/data/green_grocer_product_cases_repository.dart';
import 'package:furpa_merkez_terminal/features/order_operations/shared/data/models/warehouse_order_models.dart';
import 'package:furpa_merkez_terminal/features/order_operations/shared/data/warehouse_orders_repository.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_session.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_warehouse_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_controller.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';
import 'package:furpa_merkez_terminal/shared/utils/create_form_validation.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_document_line_order.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_feedback.dart';
import 'package:furpa_merkez_terminal/shared/widgets/barcode_camera_scan_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_create_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_save_summary.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

import 'warehouse_order_quantity_dialog.dart';

const Set<int> _givenWarehouseOrderSourceProductWarehouseNos = <int>{
  50,
  53,
  55,
  56,
  58,
};
const Duration _greenGrocerCapabilitiesTimeout = Duration(seconds: 10);

class GivenWarehouseOrderCreateSheet extends StatefulWidget {
  const GivenWarehouseOrderCreateSheet({
    super.key,
    required this.repository,
    required this.accessToken,
    required this.defaultWarehouseNo,
    required this.mobileWarehouseCatalogRepository,
    this.greenGrocerProductCasesRepository,
    this.greenGrocerProductCasesEnabled =
        AppConfig.greenGrocerProductCasesEnabled,
    this.draft,
    this.draftRepository,
  });

  final WarehouseOrdersRepository repository;
  final String accessToken;
  final String defaultWarehouseNo;
  final MobileWarehouseCatalogLocalRepository mobileWarehouseCatalogRepository;
  final GreenGrocerProductCasesRepository? greenGrocerProductCasesRepository;
  final bool greenGrocerProductCasesEnabled;
  final CreateDraft? draft;
  final CreateDraftRepository? draftRepository;

  @override
  State<GivenWarehouseOrderCreateSheet> createState() =>
      _GivenWarehouseOrderCreateSheetState();
}

class _GivenWarehouseOrderCreateSheetState
    extends State<GivenWarehouseOrderCreateSheet>
    with CreateFormValidation {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _outWarehouseNoController;
  late DateTime _orderDate;
  late DateTime _deliveryDate;
  late List<_CreateLineDraft> _lines;
  WarehouseLookupItem? _selectedWarehouse;
  String? _validationMessage;
  bool _isPreparingSubmit = false;
  bool _isGreenGrocerPreviewEnabled = true;
  late bool _isGreenGrocerFeatureEnabled;
  bool _isGreenGrocerCaseRequestReferenceMode = false;
  int _greenGrocerSourceWarehouseNo = 56;
  bool _greenGrocerRequireOrderUserManualApproval = false;
  Set<String> _greenGrocerModelCodes = const <String>{'10', '11', '12', '23'};
  bool _isGreenGrocerCapabilitiesLoading = false;
  Future<void>? _greenGrocerCapabilitiesFuture;
  bool _isLoadingSourceProducts = false;
  bool _isProductLookupBusy = false;
  final ScrollController _scrollController = ScrollController();
  late final CreateDraftSession _draftSession;
  bool _confirmingQuantity = false;

  bool get _hasWarehouseSelection {
    return _selectedWarehouse != null ||
        (int.tryParse(_outWarehouseNoController.text.trim()) ?? 0) > 0;
  }

  int? get _selectedSourceWarehouseNo =>
      int.tryParse(_outWarehouseNoController.text.trim());

  int? get _targetWarehouseNo => int.tryParse(widget.defaultWarehouseNo.trim());

  String get _productLookupWarehouseNo => widget.defaultWarehouseNo;

  SourceWarehouseProductsRepository? get _sourceProductsRepository {
    final repository = widget.repository;
    return repository is SourceWarehouseProductsRepository
        ? repository as SourceWarehouseProductsRepository
        : null;
  }

  bool get _canLoadSourceWarehouseProducts {
    final sourceWarehouseNo = _selectedSourceWarehouseNo;
    return sourceWarehouseNo != null &&
        _givenWarehouseOrderSourceProductWarehouseNos.contains(
          sourceWarehouseNo,
        ) &&
        _sourceProductsRepository != null;
  }

  bool get _isGreenGrocerOrderFlow {
    return !_isGreenGrocerCapabilitiesLoading &&
        _selectedSourceWarehouseNo == _greenGrocerSourceWarehouseNo &&
        _isGreenGrocerFeatureEnabled &&
        widget.greenGrocerProductCasesRepository != null &&
        _isGreenGrocerPreviewEnabled;
  }

  bool get _isGreenGrocerCaseRequestFlow =>
      !_isGreenGrocerCapabilitiesLoading &&
      _selectedSourceWarehouseNo == _greenGrocerSourceWarehouseNo &&
      _isGreenGrocerCaseRequestReferenceMode;

  @override
  void initState() {
    super.initState();
    _isGreenGrocerFeatureEnabled = widget.greenGrocerProductCasesEnabled;
    final payload = widget.draft?.payload ?? const <String, dynamic>{};
    _outWarehouseNoController = TextEditingController(
      text: payload['outWarehouseNo']?.toString() ?? '',
    );
    final today = _normalizeDate(DateTime.now());
    _orderDate =
        DateTime.tryParse(payload['orderDate']?.toString() ?? '') ?? today;
    _deliveryDate =
        DateTime.tryParse(payload['deliveryDate']?.toString() ?? '') ?? today;
    _refreshAutomaticDates(today);
    final warehouseJson = _warehouseOrderDraftMap(payload['selectedWarehouse']);
    if (warehouseJson != null) {
      _selectedWarehouse = WarehouseLookupItem.fromJson(warehouseJson);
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
      buildTitle: () => _selectedWarehouse == null
          ? 'Yeni Verilen Depo Siparisi'
          : 'Depo Siparisi - ${_selectedWarehouse!.warehouseName}',
    );
    final rawLines = payload['lines'];
    _lines = rawLines is List
        ? rawLines
              .map(_warehouseOrderDraftMap)
              .whereType<Map<String, dynamic>>()
              .map(_createLine)
              .toList(growable: true)
        : <_CreateLineDraft>[];
    _isGreenGrocerCapabilitiesLoading =
        widget.greenGrocerProductCasesRepository != null;
    _greenGrocerCapabilitiesFuture = _loadGreenGrocerCapabilities();
    _ensureFreshEntryLine();
    _draftSession.listenTo(<TextEditingController>[_outWarehouseNoController]);
  }

  Future<void> _loadGreenGrocerCapabilities() async {
    final repository = widget.greenGrocerProductCasesRepository;
    if (repository == null) {
      _isGreenGrocerCapabilitiesLoading = false;
      return;
    }

    try {
      final capabilities = await repository
          .getCapabilities(accessToken: widget.accessToken)
          .timeout(_greenGrocerCapabilitiesTimeout);
      if (!mounted) {
        return;
      }
      setState(() {
        _isGreenGrocerFeatureEnabled = capabilities.quantityConversionEnabled;
        _isGreenGrocerCaseRequestReferenceMode =
            capabilities.isCaseRequestReferenceMode;
        _greenGrocerRequireOrderUserManualApproval =
            capabilities.requireOrderUserManualApproval;
        if (capabilities.sourceWarehouseNo > 0) {
          _greenGrocerSourceWarehouseNo = capabilities.sourceWarehouseNo;
        }
        final modelCodes = capabilities.modelCodes
            .map((code) => code.trim().toUpperCase())
            .where((code) => code.isNotEmpty)
            .toSet();
        _greenGrocerModelCodes = modelCodes;
      });
    } catch (_) {
      // Eski API surumlerinde derleme ayariyla mevcut davranis korunur.
    } finally {
      if (mounted) {
        setState(() => _isGreenGrocerCapabilitiesLoading = false);
        if (_isGreenGrocerOrderFlow) {
          _scheduleGreenGrocerResolutionForExistingLines();
        }
      }
    }
  }

  void _scheduleGreenGrocerResolutionForExistingLines() {
    final outWarehouseNo = _selectedSourceWarehouseNo;
    if (outWarehouseNo == null || outWarehouseNo <= 0) {
      return;
    }

    for (final line in _lines) {
      if (!_shouldResolveGreenGrocerLine(line)) {
        continue;
      }
      final quantity = productEntryController.readQuantity(
        line.quantityController.text,
        fallback: 0,
      );
      if (quantity <= 0) {
        continue;
      }
      if (line.productCaseResolution != null &&
          _isProductCaseResolutionCurrent(line, line.productCaseResolution!)) {
        continue;
      }
      _scheduleGreenGrocerLineResolution(line, immediate: true);
    }
  }

  @override
  void dispose() {
    _draftSession.dispose();
    _outWarehouseNoController.dispose();
    _scrollController.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  _CreateLineDraft _createLine([Map<String, dynamic>? draft]) {
    late final _CreateLineDraft line;
    line = _CreateLineDraft(
      draft: draft,
      onChanged: _draftSession.scheduleSave,
      onQuantityChanged: () => _handleLineQuantityChanged(line),
    );
    return line;
  }

  void _handleLineQuantityChanged(_CreateLineDraft line) {
    if (!mounted || !_shouldResolveGreenGrocerLine(line)) {
      return;
    }

    final quantity = productEntryController.readQuantity(
      line.quantityController.text,
      fallback: 0,
    );
    if (quantity <= 0) {
      line.cancelProductCaseDebounce();
      line.productCaseRequestId += 1;
      if (line.isProductCaseStatusLoading ||
          line.isProductCaseStatusError ||
          line.isProductCaseStatusWarning) {
        setState(() {
          line.productCaseStatusMessage = null;
          line.isProductCaseStatusLoading = false;
          line.isProductCaseStatusError = false;
          line.isProductCaseStatusWarning = false;
        });
      }
      return;
    }

    final resolution = line.productCaseResolution;
    if (resolution != null &&
        _isProductCaseResolutionCurrent(line, resolution)) {
      return;
    }

    // Canli tahmini KG etiketi aninda guncellensin, ardindan API dogrulamasi gelsin.
    if (resolution != null &&
        resolution.stockCode.trim() == line.stockCodeController.text.trim()) {
      setState(() {});
    }

    _scheduleGreenGrocerLineResolution(line);
  }

  void _scheduleGreenGrocerLineResolution(
    _CreateLineDraft line, {
    bool immediate = false,
    bool showWarnings = false,
  }) {
    if (!_shouldResolveGreenGrocerLine(line)) {
      return;
    }

    final outWarehouseNo = _selectedSourceWarehouseNo;
    if (outWarehouseNo == null || outWarehouseNo <= 0) {
      return;
    }

    line.cancelProductCaseDebounce();
    if (immediate) {
      unawaited(
        _resolveGreenGrocerLineResolution(
          line,
          outWarehouseNo: outWarehouseNo,
          showWarnings: showWarnings,
        ),
      );
      return;
    }

    line.productCaseDebounceTimer = Timer(
      const Duration(milliseconds: 350),
      () {
        if (!mounted || !_lines.contains(line)) {
          return;
        }
        final currentWarehouseNo = _selectedSourceWarehouseNo;
        if (currentWarehouseNo == null || currentWarehouseNo <= 0) {
          return;
        }
        unawaited(
          _resolveGreenGrocerLineResolution(
            line,
            outWarehouseNo: currentWarehouseNo,
            showWarnings: showWarnings,
          ),
        );
      },
    );
  }

  bool _hasDraftContent() {
    return _selectedWarehouse != null ||
        _outWarehouseNoController.text.trim().isNotEmpty ||
        _lines.any((line) => line.hasContent);
  }

  Map<String, dynamic> _buildDraftPayload() {
    return <String, dynamic>{
      'outWarehouseNo': _outWarehouseNoController.text,
      'orderDate': _orderDate.toIso8601String(),
      'deliveryDate': _deliveryDate.toIso8601String(),
      'selectedWarehouse': _selectedWarehouse == null
          ? null
          : _warehouseLookupJson(_selectedWarehouse!),
      'lines': _lines
          .where((line) => line.hasContent)
          .map((line) => line.toDraftJson())
          .toList(growable: false),
    };
  }

  void _refreshAutomaticDates([DateTime? referenceDate]) {
    final today = _normalizeDate(referenceDate ?? DateTime.now());
    if (_orderDate.isBefore(today)) {
      _orderDate = today;
    }
    if (_deliveryDate.isBefore(_orderDate)) {
      _deliveryDate = _orderDate;
    }
  }

  Future<void> _searchWarehouse() async {
    final previousWarehouseNo = _selectedSourceWarehouseNo;
    final warehouse = await showModalBottomSheet<WarehouseLookupItem>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => _WarehouseLookupSheet(
        repository: widget.repository,
        accessToken: widget.accessToken,
        mobileWarehouseCatalogRepository:
            widget.mobileWarehouseCatalogRepository,
      ),
    );

    if (warehouse == null || !mounted) {
      return;
    }

    final shouldClearLines =
        previousWarehouseNo != null &&
        previousWarehouseNo > 0 &&
        previousWarehouseNo != warehouse.warehouseNo &&
        _lines.any((line) => line.hasContent);
    if (shouldClearLines) {
      final confirmed = await _confirmWarehouseChangeClearsLines(warehouse);
      if (!confirmed || !mounted) {
        return;
      }
    }

    setState(() {
      if (shouldClearLines) {
        _replaceLinesWithFreshEntry();
        _isGreenGrocerPreviewEnabled = true;
      }
      _selectedWarehouse = warehouse;
      _outWarehouseNoController.text = warehouse.warehouseNo.toString();
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _focusFreshEntryLine();
  }

  Future<bool> _confirmWarehouseChangeClearsLines(
    WarehouseLookupItem warehouse,
  ) async {
    unawaited(TerminalFeedback.warning());
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Depo degissin mi?'),
          content: Text(
            'Mevcut kalemler temizlenecek. Yeni depo: ${warehouse.displayLabel}',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Vazgec'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Depoyu Degistir'),
            ),
          ],
        );
      },
    );

    return confirmed == true;
  }

  void _replaceLinesWithFreshEntry() {
    for (final line in _lines) {
      line.dispose();
    }
    _lines = <_CreateLineDraft>[_createLine()];
  }

  Future<void> _loadSourceWarehouseProducts() async {
    if (_isLoadingSourceProducts) {
      return;
    }

    if (!_hasWarehouseSelection) {
      _showFeedback('Once karsi depo secin, sonra depo urunlerini getirin.');
      return;
    }

    if (_hasPendingEntryLine) {
      _showFeedback('Once giris satirindaki urunu Ekle ile listeye alin.');
      _focusFreshEntryLine();
      return;
    }

    final sourceWarehouseNo = _selectedSourceWarehouseNo;
    final repository = _sourceProductsRepository;
    if (sourceWarehouseNo == null || repository == null) {
      return;
    }

    setState(() {
      _isLoadingSourceProducts = true;
      _validationMessage = null;
    });

    try {
      final products = await repository.fetchSourceWarehouseProducts(
        accessToken: widget.accessToken,
        sourceWarehouseNo: sourceWarehouseNo,
      );
      if (!mounted) {
        return;
      }

      if (products.isEmpty) {
        setState(() => _isLoadingSourceProducts = false);
        _showFeedback('Bu depo icin urun bulunamadi.');
        return;
      }

      final existingKeys = <String>{
        for (final line in _lines)
          if (line.selectedProduct != null)
            _productKey(
              stockCode: line.selectedProduct!.stockCode,
              barcode: line.selectedProduct!.barcode,
            ),
      }..remove('');

      final addedLines = <_CreateLineDraft>[];
      var skippedCount = 0;
      for (final product in products) {
        final key = _productKey(
          stockCode: product.stockCode,
          barcode: product.barcode,
        );
        if (key.isEmpty || existingKeys.contains(key)) {
          skippedCount += 1;
          continue;
        }

        final line = _createLine();
        line.applyProduct(
          product,
          initialQuantity: _initialQuantityForProduct(product),
          quantityStep: _quantityStepForProduct(product),
        );
        line.quantityController.clear();
        addedLines.add(line);
        existingKeys.add(key);
      }

      setState(() {
        _lines = <_CreateLineDraft>[
          _lines.first,
          ...addedLines,
          ..._lines.skip(1),
        ];
        _isLoadingSourceProducts = false;
      });
      _draftSession.scheduleSave();
      _focusFreshEntryLine();

      if (addedLines.isEmpty) {
        _showFeedback('Depodaki urunlerin tamami zaten listede.');
      } else {
        final skippedLabel = skippedCount > 0
            ? ' $skippedCount urun zaten vardi.'
            : '';
        _showFeedback(
          '${addedLines.length} urun listeye eklendi.$skippedLabel',
        );
      }
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isLoadingSourceProducts = false;
        _validationMessage = userFacingErrorMessage(error);
      });
    }
  }

  Future<void> _searchProduct(_CreateLineDraft line) async {
    if (_isProductLookupBusy) {
      return;
    }
    setState(() => _isProductLookupBusy = true);
    try {
      await TerminalCreateSubmitScope.runLookup(
        context,
        () => _searchProductUnlocked(line),
      );
    } finally {
      if (mounted) {
        setState(() => _isProductLookupBusy = false);
      }
    }
  }

  Future<void> _searchProductUnlocked(_CreateLineDraft line) async {
    if (!_hasWarehouseSelection) {
      _showFeedback('Once karsi depo secin, sonra kalem okutun.');
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    ProductLookupItem? product;
    final query = line.barcodeController.text.trim();
    final productWarehouseNo = _productLookupWarehouseNo;
    if (await _tryResolveBarcode(line, query, productWarehouseNo)) {
      return;
    }
    if (query.length >= 2) {
      try {
        final products = await widget.repository.searchProducts(
          accessToken: widget.accessToken,
          warehouseNo: productWarehouseNo,
          query: query,
          sourceWarehouseNo: _selectedSourceWarehouseNo,
        );
        if (products.length == 1) {
          final candidate = products.single;
          if (!candidate.isUsableInOperation) {
            final message = candidate.operationDecision.isNotEmpty
                ? candidate.operationDecision
                : 'Urun depo siparisi icin kullanilamaz.';
            setState(() => line.setProductCaseStatus(message, isError: true));
            _showFeedback(message, tone: TerminalFeedbackTone.error);
            unawaited(TerminalFeedback.error());
            _refocusLine(line.barcodeFocusNode);
            return;
          }
          product = candidate;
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
      builder: (context) => _ProductLookupSheet(
        repository: widget.repository,
        accessToken: widget.accessToken,
        warehouseNo: productWarehouseNo,
        sourceWarehouseNo: _selectedSourceWarehouseNo,
        initialQuery: line.barcodeController.text,
      ),
    );

    if (product == null || !mounted) {
      if (mounted) {
        _refocusLine(line.barcodeFocusNode);
      }
      return;
    }
    final pickedProduct = product;

    if (_increasePendingQuantityIfSameProduct(line, pickedProduct)) {
      _draftSession.scheduleSave();
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    final entryLine = await _commitPendingEntryBeforeNextProduct(line);
    if (entryLine == null) {
      return;
    }

    setState(() {
      entryLine.applyProduct(
        pickedProduct,
        initialQuantity: _initialQuantityForProduct(pickedProduct),
        quantityStep: _quantityStepForProduct(pickedProduct),
      );
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.barcodeFocusNode);

    final outWarehouseNo = _selectedSourceWarehouseNo;
    if (outWarehouseNo != null && outWarehouseNo > 0) {
      _scheduleGreenGrocerLineResolution(
        entryLine,
        immediate: true,
        showWarnings: true,
      );
    }
  }

  Future<bool> _tryResolveBarcode(
    _CreateLineDraft line,
    String query,
    String warehouseNo,
  ) async {
    final repository = widget.repository;
    if (!looksLikeDirectBarcodeInput(query) ||
        repository is! BarcodeResolutionRepository) {
      return false;
    }
    final resolver = repository as BarcodeResolutionRepository;
    final barcodeRequestId = ++line.barcodeRequestId;

    setState(() {
      line.setProductCaseStatus('Barkod cozumleniyor: $query', isLoading: true);
      _validationMessage = null;
    });

    BarcodeResolutionResult resolution;
    try {
      resolution = await resolver.resolveBarcode(
        accessToken: widget.accessToken,
        request: BarcodeResolutionRequest(
          barcode: query,
          warehouseNo: warehouseNo,
          operationType: 'order',
          sourceWarehouseNo: _selectedSourceWarehouseNo?.toString(),
          screenCode: 'verilen-depo-siparisleri',
        ),
      );
    } on ApiException catch (error) {
      if (!mounted || barcodeRequestId != line.barcodeRequestId) {
        return true;
      }
      if (error.statusCode == 404) {
        if (mounted) {
          setState(line.clearProductCaseStatus);
        }
        return false;
      }
      if (!mounted) {
        return true;
      }
      final message = error.detail ?? error.title;
      setState(() => line.setProductCaseStatus(message, isError: true));
      unawaited(TerminalFeedback.error());
      _refocusLine(line.barcodeFocusNode);
      return true;
    }

    if (!mounted || barcodeRequestId != line.barcodeRequestId) {
      return true;
    }
    if (!resolution.isFound || !resolution.isUsableInOperation) {
      final message = resolution.quickErrorMessage;
      setState(() => line.setProductCaseStatus(message, isError: true));
      _showFeedback(message, tone: TerminalFeedbackTone.error);
      unawaited(TerminalFeedback.error());
      _refocusLine(line.barcodeFocusNode);
      return true;
    }

    final product = ProductLookupItem.fromBarcodeResolution(resolution);
    final addedQuantity = resolution.suggestedQuantity;
    if (_increasePendingQuantityIfSameProduct(
      line,
      product,
      addedQuantity: addedQuantity,
    )) {
      _draftSession.scheduleSave();
      _refocusLine(line.barcodeFocusNode);
      return true;
    }

    final entryLine = await _commitPendingEntryBeforeNextProduct(line);
    if (entryLine == null) {
      return true;
    }
    setState(() {
      entryLine.applyProduct(
        product,
        initialQuantity: _initialQuantityForProduct(
          product,
          fallback: addedQuantity,
        ),
        quantityStep: _quantityStepForProduct(product, fallback: addedQuantity),
      );
      entryLine.setProductCaseStatus(_resolvedBarcodeMessage(resolution));
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.barcodeFocusNode);
    final sourceWarehouseNo = _selectedSourceWarehouseNo;
    if (sourceWarehouseNo != null && sourceWarehouseNo > 0) {
      _scheduleGreenGrocerLineResolution(
        entryLine,
        immediate: true,
        showWarnings: true,
      );
    }
    unawaited(
      resolution.quickWarningMessage.isEmpty
          ? TerminalFeedback.success()
          : TerminalFeedback.warning(),
    );
    return true;
  }

  String _resolvedBarcodeMessage(BarcodeResolutionResult resolution) {
    final quantity = AppFormatters.quantity(resolution.suggestedQuantity);
    if (resolution.isVariableWeightBarcode) {
      return 'Terazi barkodu | $quantity ${resolution.embeddedQuantityUnit}';
    }
    if (resolution.isCaseBarcode) {
      return 'Koli barkodu | Koli ici $quantity ${resolution.matchedUnitName}';
    }
    return 'Urun barkodu | Miktar $quantity ${resolution.matchedUnitName}';
  }

  Future<void> _scanProductWithCamera(_CreateLineDraft line) async {
    if (!_hasWarehouseSelection) {
      _showFeedback('Once karsi depo secin, sonra kamera ile okutun.');
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    if (!supportsCameraBarcodeScanning) {
      _showFeedback('Bu cihazda kamera ile barkod okutma desteklenmiyor.');
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    final barcode = await openBarcodeCameraScanner(
      context,
      title: 'Depo Siparisi Kamerasi',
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
    await _searchProduct(line);
  }

  void _ensureFreshEntryLine() {
    if (_lines.isEmpty || !_isBlankLine(_lines.first)) {
      _lines = <_CreateLineDraft>[_createLine(), ..._lines];
    }
  }

  bool _increasePendingQuantityIfSameProduct(
    _CreateLineDraft line,
    ProductLookupItem product, {
    double addedQuantity = 1,
  }) {
    final selectedProduct = line.selectedProduct;
    if (selectedProduct == null || !_isSameProduct(selectedProduct, product)) {
      return false;
    }

    final step = _quantityStepForProduct(product, fallback: addedQuantity);
    final next =
        productEntryController.readQuantity(
          line.quantityController.text,
          fallback: 0,
        ) +
        step;
    final error = _quantityRangeError(next);
    if (error != null) {
      setState(() => _validationMessage = error);
      unawaited(TerminalFeedback.warning());
      return true;
    }
    setState(() {
      line.quantityController.text = productEntryController.formatQuantity(
        next,
      );
      line.barcodeController.clear();
      line.quantityStep = step;
      _validationMessage = null;
    });
    unawaited(TerminalFeedback.success());
    return true;
  }

  Future<_CreateLineDraft?> _commitPendingEntryBeforeNextProduct(
    _CreateLineDraft line,
  ) async {
    if (line.selectedProduct == null) {
      return line;
    }

    await _commitEntryLine(line);
    if (!mounted || _lines.isEmpty) {
      return null;
    }

    final entryLine = _lines.first;
    if (identical(entryLine, line) && !_isBlankLine(entryLine)) {
      return null;
    }

    return entryLine;
  }

  bool _sameUnit(ProductLookupItem first, ProductLookupItem second) =>
      first.unitName.trim().toUpperCase() ==
          second.unitName.trim().toUpperCase() &&
      first.unitMultiplier == second.unitMultiplier;

  bool _isSameProduct(ProductLookupItem first, ProductLookupItem second) =>
      first.stockCode.trim().isNotEmpty &&
      first.stockCode.trim().toUpperCase() ==
          second.stockCode.trim().toUpperCase() &&
      _sameUnit(first, second);

  _CreateLineDraft? _existingLine(_CreateLineDraft entry, String stockCode) {
    final code = stockCode.trim().toUpperCase();
    if (code.isEmpty) return null;
    for (final item in _lines) {
      if (item != entry &&
          item.stockCodeController.text.trim().toUpperCase() == code) {
        return item;
      }
    }
    return null;
  }

  String _productKey({required String stockCode, required String barcode}) {
    return productEntryController.productKey(
      stockCode: stockCode,
      barcode: barcode,
    );
  }

  bool get _hasPendingEntryLine =>
      _lines.isNotEmpty && !_isBlankLine(_lines.first);

  Future<void> _commitEntryLine(_CreateLineDraft line) async {
    if (_confirmingQuantity || !_lines.contains(line)) return;
    final product = line.selectedProduct;
    if (product == null) {
      _refocusLine(line.barcodeFocusNode);
      return;
    }

    final quantity = productEntryController.readQuantity(
      line.quantityController.text,
      fallback: 0,
    );
    final quantityError = _orderQuantityError(product, quantity);
    if (quantityError != null) {
      setState(() => _validationMessage = quantityError);
      unawaited(TerminalFeedback.warning());
      return;
    }

    final existing = _existingLine(line, product.stockCode);
    var finalQuantity = quantity;
    if (existing != null) {
      final selected = existing.selectedProduct;
      if (selected == null || !_sameUnit(selected, product)) {
        setState(
          () => _validationMessage =
              '${product.stockCode} listede var. Birim veya koli bilgisi uyuşmuyor. Mevcut satırı kontrol edin.',
        );
        unawaited(TerminalFeedback.warning());
        return;
      }
      final current = productEntryController.readQuantity(
        existing.quantityController.text,
        fallback: 0,
      );
      if (current > 0) {
        unawaited(TerminalFeedback.warning());
        _confirmingQuantity = true;
        try {
          final result = await confirmWarehouseOrderQuantity(
            context,
            product: '${product.stockCode} - ${product.stockName}',
            unit: _greenGrocerUnitLabel(existing, selected),
            current: current,
            incoming: quantity,
            validate: (value) => _orderQuantityError(selected, value),
          );
          if (!mounted ||
              result == null ||
              !_lines.contains(existing) ||
              !_lines.contains(line)) {
            return;
          }
          finalQuantity = result;
        } finally {
          _confirmingQuantity = false;
        }
      }
    }

    setState(() {
      if (existing != null) {
        existing.quantityController.text = productEntryController
            .formatQuantity(finalQuantity);
        _recycleMergedLine(line, createReplacement: _createLine);
      } else {
        line.barcodeController.clear();
      }
      _ensureFreshEntryLine();
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _focusFreshEntryLine();
    if (existing != null) {
      _showFeedback(
        '${product.stockCode} miktarı ${productEntryController.formatQuantity(finalQuantity)} olarak güncellendi.',
        tone: TerminalFeedbackTone.success,
      );
    }
  }

  void _cancelPendingEntryLine(_CreateLineDraft line) {
    setState(() {
      line.clear();
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(line.barcodeFocusNode);
  }

  void _focusFreshEntryLine() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _lines.isEmpty) {
        return;
      }

      final firstLine = _lines.first;
      if (_isBlankLine(firstLine)) {
        firstLine.barcodeFocusNode.requestFocus();
      }
    });
  }

  void _refocusLine(FocusNode focusNode) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        focusNode.requestFocus();
      }
    });
  }

  bool _isBlankLine(_CreateLineDraft line) {
    return line.selectedProduct == null &&
        line.stockCodeController.text.trim().isEmpty;
  }

  bool _isEmptyQuantityLine(_CreateLineDraft line) {
    if (_isBlankLine(line)) {
      return false;
    }

    return productEntryController.readQuantity(
          line.quantityController.text,
          fallback: 0,
        ) <=
        0;
  }

  int get _emptyQuantityLineCount {
    return _lines.skip(1).where(_isEmptyQuantityLine).length;
  }

  void _recycleMergedLine(
    _CreateLineDraft line, {
    required _CreateLineDraft Function() createReplacement,
  }) {
    final lineIndex = _lines.indexOf(line);
    line.dispose();

    if (lineIndex == 0) {
      _lines[lineIndex] = createReplacement();
      return;
    }

    _lines = _lines.where((item) => item != line).toList(growable: false);
  }

  void _removeLine(_CreateLineDraft line) {
    if (_lines.length == 1) {
      return;
    }

    setState(() {
      _lines = _lines.where((item) => item != line).toList(growable: false);
      line.dispose();
    });
    _draftSession.scheduleSave();
  }

  void _removeEmptyQuantityLines() {
    final removableLines = _lines.skip(1).where(_isEmptyQuantityLine).toSet();
    if (removableLines.isEmpty) {
      _showFeedback('Kaldirilacak bos miktarli satir yok.');
      _focusFreshEntryLine();
      return;
    }

    setState(() {
      _lines = <_CreateLineDraft>[
        _lines.first,
        for (final line in _lines.skip(1))
          if (!removableLines.contains(line)) line,
      ];
      _validationMessage = null;
    });

    for (final line in removableLines) {
      line.dispose();
    }
    _draftSession.scheduleSave();
    _focusFreshEntryLine();
    _showFeedback(
      '${removableLines.length} bos miktarli satir kaldirildi.',
      tone: TerminalFeedbackTone.success,
    );
  }

  Future<void> _submit() async {
    if (_isPreparingSubmit) {
      return;
    }

    final capabilitiesFuture = _greenGrocerCapabilitiesFuture;
    if (capabilitiesFuture != null) {
      await capabilitiesFuture;
      if (!mounted) {
        return;
      }
    }

    _refreshAutomaticDates();

    if (!validateCreateForm(_formKey)) {
      setState(() => _validationMessage = 'Lutfen zorunlu alanlari duzeltin.');
      return;
    }

    final outWarehouseNo = int.tryParse(_outWarehouseNoController.text.trim());

    if (outWarehouseNo == null || outWarehouseNo <= 0) {
      setState(
        () => _validationMessage = 'Gecerli bir karsi depo numarasi girin.',
      );
      return;
    }

    if (_hasPendingEntryLine) {
      setState(() {
        _validationMessage = 'Secilen urunu once Ekle ile listeye alin.';
      });
      return;
    }

    final activeLines = _committedLines();

    if (activeLines.isEmpty) {
      setState(() => _validationMessage = 'En az bir urun satiri ekleyin.');
      return;
    }

    final firstLineByStock = <String, int>{};
    for (var index = 0; index < activeLines.length; index += 1) {
      final line = activeLines[index];
      final code = line.stockCodeController.text.trim().toUpperCase();
      if (code.isEmpty) {
        setState(
          () => _validationMessage = '${index + 1}. satir icin urun secin.',
        );
        return;
      }
      final first = firstLineByStock.putIfAbsent(code, () => index + 1);
      if (first != index + 1) {
        setState(
          () => _validationMessage =
              '$code ürünü $first. ve ${index + 1}. satırlarda var. Miktarı kontrol edip tek satır bırakın.',
        );
        unawaited(TerminalFeedback.warning());
        return;
      }

      final quantity = productEntryController.readQuantity(
        line.quantityController.text,
        fallback: 0,
      );
      final error = _orderQuantityError(line.selectedProduct, quantity);
      if (error != null) {
        setState(() => _validationMessage = '${index + 1}. satir: $error');
        return;
      }
    }

    setState(() {
      _isPreparingSubmit = true;
      _validationMessage = _isGreenGrocerOrderFlow
          ? 'Manav kasa miktarlari cozumleniyor.'
          : null;
    });

    final resolved = await _resolveGreenGrocerLinesBeforeSubmit(
      activeLines,
      outWarehouseNo: outWarehouseNo,
    );
    if (!resolved || !mounted) {
      if (mounted) {
        setState(() => _isPreparingSubmit = false);
      }
      return;
    }

    final request = WarehouseOrderCreateRequest(
      outWarehouseNo: outWarehouseNo,
      orderDate: _orderDate,
      deliveryDate: _deliveryDate,
      description: '',
      // Validate in screen order, but send the oldest entry first.
      lines: oldestEntryFirst(activeLines)
          .map(
            (line) => WarehouseOrderCreateLine(
              stockCode: line.stockCodeController.text.trim(),
              quantity: _requestQuantityForLine(line),
              recommendedQuantity: 0,
              unitPrice: 0,
              unitPointer: 1,
              description: '',
              packageCode: '',
              projectCode: '',
              responsibilityCenter: '',
              greenGrocerCase: _greenGrocerCaseForLine(line),
            ),
          )
          .toList(growable: false),
    );

    var completed = false;
    try {
      completed = await TerminalCreateSubmitScope.submit(
        context,
        request,
        summary: TerminalSaveSummary(
          operation: 'Depo Siparişi',
          lineCount: activeLines.length,
          details: {
            'Kaynak depo': '$outWarehouseNo',
            'Miktar': TerminalSaveSummary.quantities([
              for (final l in activeLines)
                (
                  productEntryController.readQuantity(
                    l.quantityController.text,
                    fallback: 0,
                  ),
                  l.selectedProduct == null
                      ? null
                      : _greenGrocerUnitLabel(l, l.selectedProduct!),
                ),
            ]),
          },
        ),
        prepare: _draftSession.complete,
      );
    } finally {
      if (mounted && !completed) {
        _draftSession.resumeAfterFailedSubmit();
        setState(() => _isPreparingSubmit = false);
      }
    }
  }

  Future<bool> _resolveGreenGrocerLinesBeforeSubmit(
    List<_CreateLineDraft> activeLines, {
    required int outWarehouseNo,
  }) async {
    if (!_isGreenGrocerOrderFlow) {
      return true;
    }

    for (var index = 0; index < activeLines.length; index += 1) {
      final line = activeLines[index];
      if (!_shouldResolveGreenGrocerLine(line)) {
        continue;
      }

      line.cancelProductCaseDebounce();
      final existingResolution = line.productCaseResolution;
      if (existingResolution != null &&
          existingResolution.isUsable &&
          _isProductCaseResolutionCurrent(line, existingResolution)) {
        continue;
      }

      final resolved = await _resolveGreenGrocerLineResolution(
        line,
        outWarehouseNo: outWarehouseNo,
        showWarnings: false,
      );
      if (!mounted) {
        return false;
      }

      if (!resolved) {
        setState(() {
          _validationMessage =
              '${index + 1}. satir: ${line.productCaseStatusMessage ?? 'Manav kasa cozumleme tamamlanamadi.'}';
        });
        return false;
      }
    }

    if (mounted &&
        _validationMessage == 'Manav kasa miktarlari cozumleniyor.') {
      setState(() => _validationMessage = null);
    }

    return true;
  }

  Future<bool> _resolveGreenGrocerLineResolution(
    _CreateLineDraft line, {
    required int outWarehouseNo,
    bool showWarnings = true,
  }) async {
    if (!_shouldResolveGreenGrocerLine(line)) {
      return true;
    }

    final repository = widget.greenGrocerProductCasesRepository;
    final sourceWarehouseNo = outWarehouseNo;
    final targetWarehouseNo = _targetWarehouseNo;
    if (repository == null || sourceWarehouseNo <= 0) {
      return true;
    }

    final inputQuantity = productEntryController.readQuantity(
      line.quantityController.text,
      fallback: 0,
    );
    if (inputQuantity <= 0) {
      setState(() {
        line.setProductCaseStatus(
          'Manav kasa miktari sifirdan buyuk olmali.',
          isError: true,
        );
      });
      _showFeedback('Manav kasa miktari sifirdan buyuk olmali.');
      unawaited(TerminalFeedback.error());
      return false;
    }

    final stockCode = line.stockCodeController.text.trim();
    final requestId = ++line.productCaseRequestId;
    final hasSameStockResolution =
        line.productCaseResolution != null &&
        line.productCaseResolution!.stockCode.trim() == stockCode;

    if (!hasSameStockResolution) {
      setState(() {
        line.setProductCaseStatus('Manav kasa cozumleniyor.', isLoading: true);
      });
    }

    try {
      final result = await repository.resolvePreview(
        accessToken: widget.accessToken,
        request: GreenGrocerProductCaseResolutionRequest(
          stockCode: stockCode,
          inputQuantity: inputQuantity,
          sourceWarehouseNo: sourceWarehouseNo,
          targetWarehouseNo: targetWarehouseNo,
          orderDate: _orderDate,
        ),
      );
      if (!mounted || requestId != line.productCaseRequestId) {
        return false;
      }

      if (!result.isUsable) {
        final message = result.primaryError;
        setState(() {
          line.setProductCaseStatus(message, isError: true);
        });
        if (showWarnings) {
          _showFeedback(message);
        }
        unawaited(TerminalFeedback.error());
        return false;
      }

      final warning = result.primaryWarning;
      final message = _greenGrocerResolutionLabel(result);
      setState(() {
        line.setProductCaseResolution(
          result,
          message: warning.isEmpty ? message : '$message | $warning',
          isWarning: warning.isNotEmpty,
        );
        _validationMessage = null;
      });

      if (warning.isNotEmpty) {
        unawaited(TerminalFeedback.warning());
        if (showWarnings) {
          _showFeedback(warning);
        }
      }

      return true;
    } on ApiException catch (error) {
      if (!mounted || requestId != line.productCaseRequestId) {
        return false;
      }

      if (error.statusCode == 409) {
        setState(() {
          _isGreenGrocerPreviewEnabled = false;
          line.clearProductCaseStatus();
        });
        _showFeedback(
          'Manav kasa cozumleme kapali; eski miktar akisi kullaniliyor.',
        );
        return true;
      }

      setState(() {
        _isGreenGrocerPreviewEnabled = false;
        line.clearProductCaseStatus();
      });
      if (showWarnings) {
        _showFeedback(
          'Manav kasa hesabi yapilamadi; girilen miktarla devam edilecek.',
        );
      }
      unawaited(TerminalFeedback.warning());
      return true;
    } catch (_) {
      if (!mounted || requestId != line.productCaseRequestId) {
        return false;
      }

      setState(() {
        _isGreenGrocerPreviewEnabled = false;
        line.clearProductCaseStatus();
      });
      if (showWarnings) {
        _showFeedback(
          'Manav kasa hesabi yapilamadi; girilen miktarla devam edilecek.',
        );
      }
      unawaited(TerminalFeedback.warning());
      return true;
    }
  }

  bool _shouldResolveGreenGrocerLine(_CreateLineDraft line) {
    if (!_isGreenGrocerOrderFlow) {
      return false;
    }

    if (line.stockCodeController.text.trim().isEmpty) {
      return false;
    }

    final modelCode =
        line.selectedProduct?.modelCode.trim().toUpperCase() ?? '';
    if (modelCode.isEmpty) {
      return true;
    }

    return _greenGrocerModelCodes.contains(modelCode);
  }

  double _requestQuantityForLine(_CreateLineDraft line) {
    final resolution = line.productCaseResolution;
    if (resolution != null &&
        resolution.isUsable &&
        _isProductCaseResolutionCurrent(line, resolution)) {
      return resolution.estimatedQuantity;
    }

    return productEntryController.readQuantity(
      line.quantityController.text,
      fallback: 0,
    );
  }

  WarehouseOrderLineGreenGrocerCase? _greenGrocerCaseForLine(
    _CreateLineDraft line,
  ) {
    final resolution = line.productCaseResolution;
    if (resolution == null ||
        !resolution.isUsable ||
        !_isProductCaseResolutionCurrent(line, resolution)) {
      return null;
    }

    return WarehouseOrderLineGreenGrocerCase(
      inputQuantity: resolution.inputQuantity,
      inputMode: resolution.inputMode,
      conversionMode: resolution.conversionMode,
      estimatedQuantity: resolution.estimatedQuantity,
      microUnit: resolution.displayMicroUnit,
      averageKgPerCase: resolution.averageKgPerCase > 0
          ? resolution.averageKgPerCase
          : null,
      unitsPerCase: resolution.unitsPerCase > 0
          ? resolution.unitsPerCase
          : null,
      averageSource: resolution.averageSource,
      averageRecordCount: resolution.averageRecordCount > 0
          ? resolution.averageRecordCount
          : null,
      averageCaseCount: resolution.averageCaseCount > 0
          ? resolution.averageCaseCount
          : null,
      coefficientOfVariation: resolution.coefficientOfVariation > 0
          ? resolution.coefficientOfVariation
          : null,
      confidence: resolution.confidence,
      requiresManualApproval:
          _greenGrocerRequireOrderUserManualApproval &&
          resolution.requiresManualApproval,
      allowOrderLinking: resolution.isOrderLinkable,
      overDeliveryTolerancePercent: resolution.overDeliveryTolerancePercent,
      severeOverDeliveryMultiplier: resolution.severeOverDeliveryMultiplier,
      calculationTier: resolution.calculationTier,
      averageWindowDaysUsed: resolution.averageWindowDaysUsed,
      labelAgeDays: resolution.labelAgeDays,
      priorAverageKgPerCase: resolution.priorAverageKgPerCase,
      driftPercent: resolution.driftPercent,
      manualApprovalConfirmed: false,
      approvedKgPerCase: null,
    );
  }

  bool _isProductCaseResolutionCurrent(
    _CreateLineDraft line,
    GreenGrocerProductCaseResolutionResult resolution,
  ) {
    if (line.stockCodeController.text.trim() != resolution.stockCode.trim()) {
      return false;
    }

    final inputQuantity = productEntryController.readQuantity(
      line.quantityController.text,
      fallback: -1,
    );
    return (inputQuantity - resolution.inputQuantity).abs() < 0.000001;
  }

  String _greenGrocerResolutionLabel(
    GreenGrocerProductCaseResolutionResult result,
  ) {
    final base =
        '${AppFormatters.quantity(result.inputQuantity)} '
        '${result.displayInputMode} ~= '
        '${AppFormatters.quantity(result.estimatedQuantity)} '
        '${result.displayMicroUnit}';
    if (result.driftDetected && result.priorAverageKgPerCase != null) {
      return '$base | Onceki ${AppFormatters.quantity(result.priorAverageKgPerCase!)} KG/kasa';
    }
    return base;
  }

  String _greenGrocerUnitLabel(
    _CreateLineDraft line,
    ProductLookupItem product,
  ) {
    if (_isGreenGrocerCaseRequestLine(line)) {
      return 'kasa';
    }

    if (!_shouldResolveGreenGrocerLine(line)) {
      return product.unitName;
    }

    final resolution = line.productCaseResolution;
    if (resolution != null &&
        resolution.stockCode.trim() == line.stockCodeController.text.trim()) {
      return resolution.displayInputMode;
    }

    return 'kasa/koli';
  }

  String _greenGrocerQuantityLabel(_CreateLineDraft line) {
    if (_isGreenGrocerCaseRequestLine(line)) {
      return 'Miktar (kasa)';
    }

    if (!_shouldResolveGreenGrocerLine(line)) {
      return 'Miktar';
    }

    final resolution = line.productCaseResolution;
    if (resolution != null &&
        resolution.stockCode.trim() == line.stockCodeController.text.trim()) {
      return 'Miktar (${resolution.displayInputMode})';
    }

    return 'Miktar (kasa/koli)';
  }

  bool _isGreenGrocerCaseRequestLine(_CreateLineDraft line) {
    if (!_isGreenGrocerCaseRequestFlow) {
      return false;
    }

    final product = line.selectedProduct;
    if (product == null || product.unitName.trim().toUpperCase() != 'KG') {
      return false;
    }

    final modelCode = product.modelCode.trim().toUpperCase();
    return _greenGrocerModelCodes.contains(modelCode);
  }

  String? _productPackageLabel(ProductLookupItem product) {
    if (product.unitMultiplier <= 1) {
      return null;
    }

    final quantity = AppFormatters.quantity(product.unitMultiplier);
    final unitName = product.unitName.trim();
    if (unitName.isEmpty) {
      return quantity;
    }

    return '$quantity $unitName';
  }

  double _initialQuantityForProduct(
    ProductLookupItem product, {
    double fallback = 1,
  }) {
    final step = _quantityStepForProduct(product, fallback: fallback);
    return step > 0 ? step : 1;
  }

  double _quantityStepForProduct(
    ProductLookupItem product, {
    double fallback = 1,
  }) {
    final factor = product.unitMultiplier.abs();
    if (_selectedSourceWarehouseNo == 50 && factor > 1) {
      return factor;
    }
    return fallback > 0 ? fallback : 1;
  }

  String? _quantityRangeError(double quantity) {
    if (!quantity.isFinite || quantity <= 0) {
      return 'Sıfırdan büyük bir miktar girin.';
    }
    if (quantity > terminalCreateMaximumQuantity) {
      return 'En fazla ${productEntryController.formatQuantity(terminalCreateMaximumQuantity)}';
    }
    return null;
  }

  String? _orderQuantityError(ProductLookupItem? product, double quantity) {
    final error = _quantityRangeError(quantity);
    if (error != null || product == null || _selectedSourceWarehouseNo != 50) {
      return error;
    }

    final factor = product.unitMultiplier.abs();
    if (factor <= 1) {
      return null;
    }

    final ratio = quantity / factor;
    if ((ratio - ratio.roundToDouble()).abs() < 0.000001) {
      return null;
    }

    final lower = ratio.floorToDouble() * factor;
    final upper = ratio.ceilToDouble() * factor;
    final validQuantities = lower > 0
        ? '${AppFormatters.quantity(lower)} veya ${AppFormatters.quantity(upper)}'
        : AppFormatters.quantity(upper);
    return '${product.stockCode} icin miktar '
        '${AppFormatters.quantity(factor)} koli katinda olmali. '
        'En yakin gecerli miktar: $validQuantities.';
  }

  String? _greenGrocerMetaLabel(_CreateLineDraft line) {
    if (!_shouldResolveGreenGrocerLine(line)) {
      return null;
    }

    final resolution = line.productCaseResolution;
    final stockCode = line.stockCodeController.text.trim();
    if (resolution != null && resolution.stockCode.trim() == stockCode) {
      if (_isProductCaseResolutionCurrent(line, resolution)) {
        return _greenGrocerResolutionLabel(resolution);
      }

      final currentInput = productEntryController.readQuantity(
        line.quantityController.text,
        fallback: 0,
      );
      if (currentInput > 0 &&
          resolution.inputQuantity > 0 &&
          resolution.estimatedQuantity > 0) {
        final liveEstimated =
            currentInput *
            (resolution.estimatedQuantity / resolution.inputQuantity);
        return '${AppFormatters.quantity(currentInput)} '
            '${resolution.displayInputMode} ~= '
            '${AppFormatters.quantity(liveEstimated)} '
            '${resolution.displayMicroUnit}';
      }
    }

    if (line.isProductCaseStatusLoading) {
      return line.productCaseStatusMessage;
    }

    return 'Kasa/koli girisi';
  }

  List<TerminalPdaInfo> _greenGrocerEntryExtraInfo(_CreateLineDraft line) {
    if (!_shouldResolveGreenGrocerLine(line)) {
      return const <TerminalPdaInfo>[];
    }

    final items = <TerminalPdaInfo>[];
    final meta = _greenGrocerMetaLabel(line);
    if (meta != null && meta.trim().isNotEmpty) {
      items.add(TerminalPdaInfo(label: 'Tahmini', value: meta));
    }

    final resolution = line.productCaseResolution;
    if (resolution != null &&
        resolution.stockCode.trim() == line.stockCodeController.text.trim() &&
        resolution.averageKgPerCase > 0) {
      items.add(
        TerminalPdaInfo(
          label: 'Ort.',
          value:
              '${AppFormatters.quantity(resolution.averageKgPerCase)} '
              '${resolution.displayMicroUnit}/${resolution.displayInputMode}',
        ),
      );
    }

    return items;
  }

  String? _greenGrocerWarningLabel(
    _CreateLineDraft line,
    ProductLookupItem product,
  ) {
    final labels = <String>[
      if (product.needsStatusAttention) product.statusWarningLabel,
      if (product.isOrderBlocked) 'Blokeli',
      if (line.productCaseStatusMessage != null &&
          (line.isProductCaseStatusError || line.isProductCaseStatusWarning))
        line.productCaseStatusMessage!,
    ];

    if (labels.isEmpty) {
      return null;
    }

    return labels.join(' | ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Material(
        color: theme.scaffoldBackgroundColor,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compactHeight = constraints.maxHeight < 650;

            return Form(
              key: _formKey,
              autovalidateMode: createFormAutovalidateMode,
              child: Column(
                children: <Widget>[
                  TerminalSheetHeader(
                    title: 'Yeni Verilen Depo Siparisi',
                    badges: <Widget>[
                      TerminalLineCountBadge(
                        count: _filledLineIndexes().length,
                      ),
                    ],
                    elevated: true,
                  ),

                  Expanded(
                    child: TerminalCreateLineArea(
                      hasPendingEntry: _hasPendingEntryLine,
                      dock: TerminalCreateInputDock(
                        padding: EdgeInsets.fromLTRB(
                          8,
                          compactHeight ? 2 : 4,
                          8,
                          compactHeight ? 2 : 4,
                        ),
                        compactChild: _buildEntryLineCard(theme),
                        children: <Widget>[
                          _buildWarehouseSection(
                            theme,
                            compactHeight: compactHeight,
                          ),
                          if (_isGreenGrocerOrderFlow) ...<Widget>[
                            SizedBox(height: compactHeight ? 2 : 4),
                            _buildGreenGrocerModeBanner(
                              theme,
                              compactHeight: compactHeight,
                            ),
                          ],
                          if (_emptyQuantityLineCount > 0) ...<Widget>[
                            SizedBox(height: compactHeight ? 2 : 5),
                            _buildLinesToolbar(
                              theme,
                              compactHeight: compactHeight,
                            ),
                            SizedBox(height: compactHeight ? 2 : 4),
                          ],
                        ],
                      ),
                      list: CustomScrollView(
                        controller: _scrollController,
                        slivers: <Widget>[
                          _buildLazyLineSliver(theme),
                          const SliverToBoxAdapter(child: SizedBox(height: 6)),
                        ],
                      ),
                    ),
                  ),
                  if (_validationMessage != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                      child: _buildValidationMessage(theme),
                    ),
                  if (!_hasPendingEntryLine)
                    _buildActionFooter(theme, compactHeight: compactHeight),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildGreenGrocerModeBanner(
    ThemeData theme, {
    required bool compactHeight,
  }) {
    return Container(
      key: const ValueKey<String>('green-grocer-order-mode-banner'),
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: 8,
        vertical: compactHeight ? 4 : 6,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFFFB300)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.scale_outlined, size: 16, color: Color(0xFF8A5A00)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Manav kasa modu aktif: Miktari kasa/koli girin; tahmini KG otomatik hesaplanir.',
              maxLines: compactHeight ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: const Color(0xFF6D4500),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWarehouseSection(
    ThemeData theme, {
    required bool compactHeight,
  }) {
    final selectedWarehouse = _selectedWarehouse;
    if (selectedWarehouse != null) {
      final useIconOnlyActions = MediaQuery.sizeOf(context).width < 280;
      return Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(
          8,
          compactHeight ? 3 : 5,
          4,
          compactHeight ? 3 : 5,
        ),
        decoration: BoxDecoration(
          color: theme.colorScheme.primaryContainer.withAlpha(50),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: theme.colorScheme.primary.withAlpha(45)),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              Icons.check_circle_outline,
              size: 18,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                selectedWarehouse.displayLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (useIconOnlyActions)
              IconButton.filledTonal(
                onPressed: _searchWarehouse,
                tooltip: 'Depo sec',
                icon: const Icon(Icons.warehouse_outlined, size: 18),
                constraints: const BoxConstraints.tightFor(
                  width: 40,
                  height: 40,
                ),
                padding: EdgeInsets.zero,
              )
            else
              FilledButton.tonalIcon(
                onPressed: _searchWarehouse,
                icon: const Icon(Icons.warehouse_outlined, size: 17),
                label: const Text('Sec'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(64, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            if (_canLoadSourceWarehouseProducts) ...<Widget>[
              const SizedBox(width: 4),
              if (useIconOnlyActions)
                IconButton.filledTonal(
                  onPressed: _isLoadingSourceProducts || !_hasWarehouseSelection
                      ? null
                      : _loadSourceWarehouseProducts,
                  tooltip: 'Depo urunlerini getir',
                  icon: _isLoadingSourceProducts
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_rounded, size: 17),
                  constraints: const BoxConstraints.tightFor(
                    width: 40,
                    height: 40,
                  ),
                  padding: EdgeInsets.zero,
                )
              else
                Tooltip(
                  message: 'Depo urunleri',
                  child: FilledButton.tonalIcon(
                    onPressed:
                        _isLoadingSourceProducts || !_hasWarehouseSelection
                        ? null
                        : _loadSourceWarehouseProducts,
                    icon: _isLoadingSourceProducts
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_rounded, size: 17),
                    label: Text(_isLoadingSourceProducts ? 'Bekle' : 'Getir'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(62, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
            ],
          ],
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(30),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withAlpha(50),
        ),
      ),
      child: Column(
        children: <Widget>[
          Padding(
            padding: EdgeInsets.all(compactHeight ? 5 : 8),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final warehouseField = TextFormField(
                  controller: _outWarehouseNoController,
                  readOnly: true,
                  onTap: _searchWarehouse,
                  decoration: const InputDecoration(
                    labelText: 'Karsi Depo No*',
                    hintText: 'Depo secin',
                    border: OutlineInputBorder(),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                  validator: (value) {
                    final parsed = int.tryParse(value?.trim() ?? '');
                    if (parsed == null || parsed <= 0) {
                      return 'Zorunlu';
                    }
                    return null;
                  },
                );
                final warehouseButton = FilledButton.tonalIcon(
                  onPressed: _searchWarehouse,
                  icon: const Icon(Icons.warehouse, size: 18),
                  label: const Text('Sec'),
                );

                if (constraints.maxWidth < 260) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      warehouseField,
                      const SizedBox(height: 5),
                      warehouseButton,
                    ],
                  );
                }

                return Row(
                  children: <Widget>[
                    Expanded(child: warehouseField),
                    const SizedBox(width: 8),
                    warehouseButton,
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLinesToolbar(ThemeData theme, {required bool compactHeight}) {
    return Align(
      alignment: Alignment.centerRight,
      child: FilledButton.tonalIcon(
        onPressed: _removeEmptyQuantityLines,
        icon: const Icon(Icons.cleaning_services_rounded, size: 17),
        label: const Text('Boslari sil'),
        style: FilledButton.styleFrom(
          minimumSize: Size(0, compactHeight ? 36 : 40),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          visualDensity: VisualDensity.compact,
        ),
      ),
    );
  }

  Widget _buildValidationMessage(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.error_outline, color: theme.colorScheme.error, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _validationMessage!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionFooter(ThemeData theme, {required bool compactHeight}) {
    return Container(
      padding: EdgeInsets.fromLTRB(10, compactHeight ? 5 : 7, 10, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
              ),
              child: const Text('Vazgec'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              onPressed: _isPreparingSubmit || _isGreenGrocerCapabilitiesLoading
                  ? null
                  : _submit,
              icon: _isPreparingSubmit || _isGreenGrocerCapabilitiesLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_rounded),
              label: Text(
                _isPreparingSubmit
                    ? 'Kaydediliyor...'
                    : _isGreenGrocerCapabilitiesLoading
                    ? 'Ayarlar yukleniyor...'
                    : 'Kaydet',
              ),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
                padding: EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: compactHeight ? 10 : 12,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEntryLineCard(ThemeData theme) {
    return _buildLineCard(index: 0, line: _lines.first, theme: theme);
  }

  Widget _buildLazyLineSliver(ThemeData theme) {
    final indexes = _filledLineIndexes();
    if (indexes.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      sliver: TerminalSearchableLineSliver<int>(
        items: indexes,
        searchText: (index) {
          final line = _lines[index];
          final product = line.selectedProduct;
          return '${product?.stockName ?? ''} ${product?.stockCode ?? ''} '
              '${product?.barcode ?? ''} ${line.stockCodeController.text}';
        },
        itemBuilder: (context, index) {
          return _buildLineCard(
            index: index,
            line: _lines[index],
            theme: theme,
          );
        },
      ),
    );
  }

  List<int> _filledLineIndexes() {
    return <int>[
      for (var index = 0; index < _lines.length; index++)
        if (index != 0 && !_isBlankLine(_lines[index])) index,
    ];
  }

  List<_CreateLineDraft> _committedLines() {
    return <_CreateLineDraft>[
      for (var index = 0; index < _lines.length; index++)
        if (index != 0 && !_isBlankLine(_lines[index])) _lines[index],
    ];
  }

  Widget _buildLineCard({
    required int index,
    required _CreateLineDraft line,
    required ThemeData theme,
  }) {
    final product = line.selectedProduct;
    final hasWarehouseSelection = _hasWarehouseSelection;
    final canScan = hasWarehouseSelection && !_isProductLookupBusy;
    final isEntrySlot = index == 0;
    final isFreshEntry = isEntrySlot && _isBlankLine(line);
    final isPendingEntry = isEntrySlot && !_isBlankLine(line);
    final displayLineNo = _lines
        .take(index + 1)
        .where((item) => _lines.indexOf(item) != 0 && !_isBlankLine(item))
        .length;

    if (isPendingEntry && product != null) {
      return ProductDraftEntryPanel(
        stockCode: product.stockCode,
        stockName: product.stockName,
        quantityController: line.quantityController,
        quantityLabel: _greenGrocerQuantityLabel(line),
        quantityStep: line.quantityStep,
        unitLabel: _greenGrocerUnitLabel(line, product),
        packageLabel: _productPackageLabel(product),
        barcode: product.barcode,
        extraInfo: _greenGrocerEntryExtraInfo(line),
        warningLabel: _greenGrocerWarningLabel(line, product),
        informationLabels: product.sourceInformationLabels,
        onConfirm: () => _commitEntryLine(line),
        onCancel: () => _cancelPendingEntryLine(line),
        scanRow: hasWarehouseSelection
            ? TerminalResponsiveLookupRow(
                field: ProductLookupField(
                  controller: line.barcodeController,
                  focusNode: line.barcodeFocusNode,
                  enabled: canScan,
                  labelText: 'Barkod okut / urun degistir',
                  onSubmit: () => _searchProduct(line),
                ),
                action: FilledButton.icon(
                  onPressed: canScan ? () => _searchProduct(line) : null,
                  icon: const Icon(Icons.search_rounded),
                  label: const Text('Urun'),
                ),
                trailingAction: IconButton.filledTonal(
                  onPressed: canScan
                      ? () => _scanProductWithCamera(line)
                      : null,
                  tooltip: 'Kamera ile oku',
                  icon: const Icon(Icons.photo_camera_back_rounded),
                ),
              )
            : null,
        quantityValidator: (value) {
          final parsed = double.tryParse(
            (value ?? '').trim().replaceAll(',', '.'),
          );
          if (parsed == null || parsed <= 0) {
            return 'Zorunlu';
          }
          return null;
        },
      );
    }

    if (!isFreshEntry && product != null) {
      return TerminalCompactProductLineCard(
        key: ObjectKey(line),
        lineNo: displayLineNo,
        stockCode: product.stockCode,
        stockName: product.stockName,
        quantityController: line.quantityController,
        quantityStep: line.quantityStep,
        unitLabel: _greenGrocerUnitLabel(line, product),
        packageLabel: _productPackageLabel(product),
        barcode: product.barcode,
        metadataLabel: _greenGrocerMetaLabel(line),
        warningLabel: _greenGrocerWarningLabel(line, product),
        highlightOnMount: displayLineNo == 1,
        canDelete: _lines.length > 1,
        onDelete: () => _removeLine(line),
        onMinimumReached: _lines.length > 1 ? () => _removeLine(line) : null,
      );
    }

    return TerminalPdaLineCard(
      title: isFreshEntry ? 'Giris satiri' : 'Satir $displayLineNo',
      subtitle:
          product?.stockName ??
          (isFreshEntry ? 'Okutmaya hazir' : 'Urun secilmedi'),
      isEntryLine: isFreshEntry,
      leading: Icon(
        isFreshEntry
            ? Icons.qr_code_scanner_rounded
            : Icons.inventory_2_rounded,
        color: theme.colorScheme.primary,
      ),
      trailing: !isFreshEntry && _lines.length > 1
          ? TerminalLineDeleteButton(onPressed: () => _removeLine(line))
          : null,
      child: Column(
        children: [
          if (isFreshEntry && !hasWarehouseSelection)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF6EFE7),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Bu satirda isleme baslamak icin once karsi depo secin.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFF5B4738),
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else if (isFreshEntry)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TerminalResponsiveLookupRow(
                  field: ProductLookupField(
                    controller: line.barcodeController,
                    focusNode: line.barcodeFocusNode,
                    enabled: canScan,
                    onSubmit: () => _searchProduct(line),
                  ),
                  action: FilledButton.icon(
                    onPressed: canScan ? () => _searchProduct(line) : null,
                    icon: const Icon(Icons.search_rounded),
                    label: const Text('Urun'),
                  ),
                  trailingAction: IconButton.filledTonal(
                    onPressed: canScan
                        ? () => _scanProductWithCamera(line)
                        : null,
                    tooltip: 'Kamera ile oku',
                    icon: const Icon(Icons.photo_camera_back_rounded),
                  ),
                ),
                if (line.productCaseStatusMessage != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: line.isProductCaseStatusError
                          ? theme.colorScheme.errorContainer
                          : theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (line.isProductCaseStatusLoading)
                          const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          Icon(
                            line.isProductCaseStatusError
                                ? Icons.error_outline_rounded
                                : Icons.info_outline_rounded,
                            size: 18,
                          ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            line.productCaseStatusMessage!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            )
          else if (product != null)
            TerminalPdaInfoGrid(
              minTileWidth: 92,
              items: <TerminalPdaInfo>[
                TerminalPdaInfo(label: 'Kod', value: product.stockCode),
                TerminalPdaInfo(label: 'Birim', value: product.unitName),
                if (product.barcode.isNotEmpty)
                  TerminalPdaInfo(label: 'Barkod', value: product.barcode),
                if (product.isOrderBlocked)
                  const TerminalPdaInfo(label: 'Durum', value: 'Blokeli'),
              ],
            ),
          if (!isFreshEntry) ...<Widget>[
            const SizedBox(height: 10),
            TerminalQuantityStepper(
              controller: line.quantityController,
              onMinimumReached: !isFreshEntry && _lines.length > 1
                  ? () => _removeLine(line)
                  : null,
              validator: (value) {
                final parsed = double.tryParse(
                  (value ?? '').trim().replaceAll(',', '.'),
                );
                if (parsed == null || parsed <= 0) {
                  return 'Zorunlu';
                }
                return null;
              },
            ),
          ],
        ],
      ),
    );
  }

  static DateTime _normalizeDate(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  void _showFeedback(
    String message, {
    TerminalFeedbackTone tone = TerminalFeedbackTone.info,
  }) => TerminalFeedback.showMessage(context, message, tone: tone);
}

// ==================== LOOKUP SHEETS (Optimize edildi) ====================

class _WarehouseLookupSheet extends StatefulWidget {
  const _WarehouseLookupSheet({
    required this.repository,
    required this.accessToken,
    required this.mobileWarehouseCatalogRepository,
  });
  final WarehouseOrdersRepository repository;
  final String accessToken;
  final MobileWarehouseCatalogLocalRepository mobileWarehouseCatalogRepository;

  @override
  State<_WarehouseLookupSheet> createState() => _WarehouseLookupSheetState();
}

class _WarehouseLookupSheetState extends State<_WarehouseLookupSheet> {
  late final TextEditingController _queryController;
  bool _isLoading = false;
  String? _errorMessage;
  List<WarehouseLookupItem> _items = [];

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
    return _buildLookupSheet(
      title: 'Depo Ara',
      subtitle: 'Depo no veya ad ile arayin',
      child: ListView.separated(
        itemCount: _items.length,
        separatorBuilder: (_, _) => const SizedBox(height: 4),
        itemBuilder: (context, index) {
          final item = _items[index];
          return ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 2,
            ),
            tileColor: Theme.of(
              context,
            ).colorScheme.surfaceContainerHighest.withAlpha(40),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            title: Text(
              item.displayLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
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

  Widget _buildLookupSheet({
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: FractionallySizedBox(
          heightFactor: 0.88,
          child: Material(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TerminalLookupSearchField(
                              controller: _queryController,
                              onSearch: _load,
                              decoration: const InputDecoration(
                                hintText: 'Ara...',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          FilledButton(
                            onPressed: _isLoading ? null : _load,
                            child: const Text('Ara'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : _errorMessage != null
                      ? Center(child: Text(_errorMessage!))
                      : _items.isEmpty
                      ? const Center(child: Text('Sonuc bulunamadi'))
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: child,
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

class _ProductLookupSheet extends StatefulWidget {
  const _ProductLookupSheet({
    required this.repository,
    required this.accessToken,
    required this.warehouseNo,
    required this.sourceWarehouseNo,
    required this.initialQuery,
  });

  final WarehouseOrdersRepository repository;
  final String accessToken;
  final String warehouseNo;
  final int? sourceWarehouseNo;
  final String initialQuery;

  @override
  State<_ProductLookupSheet> createState() => _ProductLookupSheetState();
}

class _ProductLookupSheetState extends State<_ProductLookupSheet> {
  late final TextEditingController _queryController;
  bool _isLoading = false;
  bool _hideDelistedProducts = false;
  String? _errorMessage;
  List<ProductLookupItem> _items = [];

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
        _errorMessage = 'En az 2 karakter girin';
        _items = [];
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
        sourceWarehouseNo: widget.sourceWarehouseNo,
        includeDelisted: !_hideDelistedProducts,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _items = _hideDelistedProducts
            ? items
                  .where((item) => item.isUsableInOperation)
                  .toList(growable: false)
            : items;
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
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: FractionallySizedBox(
          heightFactor: 0.88,
          child: Material(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Urun Ara',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Depo: ${widget.warehouseNo}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TerminalLookupSearchField(
                              controller: _queryController,
                              onSearch: _load,
                              decoration: const InputDecoration(
                                hintText: 'Stok adi, kodu veya barkod',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          FilledButton(
                            onPressed: _isLoading ? null : _load,
                            child: const Text('Ara'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      FilterChip(
                        label: const Text('Kilitli urunleri gizle'),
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
                                setState(() {
                                  _hideDelistedProducts = selected;
                                });
                                if (_queryController.text.trim().length >= 2) {
                                  _load();
                                }
                              },
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : _errorMessage != null
                      ? Center(child: Text(_errorMessage!))
                      : _items.isEmpty
                      ? const Center(child: Text('Sonuc bulunamadi'))
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          itemCount: _items.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 4),
                          itemBuilder: (context, index) {
                            final item = _items[index];
                            final isUsable = item.isUsableInOperation;
                            return TerminalProductLookupTile(
                              title: item.displayLabel,
                              subtitle: isUsable
                                  ? 'Birim: ${item.unitName} | Fiyat: ${AppFormatters.currency(item.price)}'
                                  : item.operationDecision,
                              informationLabels: item.sourceInformationLabels,
                              showWarning:
                                  !isUsable ||
                                  item.isOrderBlocked ||
                                  item.needsStatusAttention,
                              onTap: isUsable
                                  ? () => Navigator.of(context).pop(item)
                                  : null,
                            );
                          },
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

// ==================== DATA MODEL ====================

class _CreateLineDraft {
  _CreateLineDraft({
    Map<String, dynamic>? draft,
    this.onChanged,
    this.onQuantityChanged,
  }) : stockCodeController = TextEditingController(),
       barcodeController = TextEditingController(),
       quantityController = TextEditingController() {
    if (draft != null) {
      stockCodeController.text = draft['stockCode']?.toString() ?? '';
      barcodeController.text = draft['barcode']?.toString() ?? '';
      quantityController.text = draft['quantity']?.toString() ?? '';
      quantityStep = productEntryController.readQuantity(
        draft['quantityStep']?.toString() ?? '',
        fallback: 1,
      );
      final productJson = _warehouseOrderDraftMap(draft['selectedProduct']);
      if (productJson != null) {
        selectedProduct = ProductLookupItem.fromJson(productJson);
        barcodeController.clear();
      }
    }
    _lastQuantityText = quantityController.text;
    for (final controller in _controllers) {
      controller.addListener(_notifyChanged);
    }
    quantityController.addListener(_notifyQuantityChanged);
  }

  final TextEditingController stockCodeController;
  final TextEditingController barcodeController;
  final TextEditingController quantityController;
  final FocusNode barcodeFocusNode = FocusNode();
  final VoidCallback? onChanged;
  final VoidCallback? onQuantityChanged;
  Timer? productCaseDebounceTimer;
  int barcodeRequestId = 0;
  int productCaseRequestId = 0;
  bool _suppressQuantityNotification = false;
  String _lastQuantityText = '';
  ProductLookupItem? selectedProduct;
  GreenGrocerProductCaseResolutionResult? productCaseResolution;
  String? productCaseStatusMessage;
  bool isProductCaseStatusLoading = false;
  bool isProductCaseStatusError = false;
  bool isProductCaseStatusWarning = false;
  double quantityStep = 1;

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

  void applyProduct(
    ProductLookupItem product, {
    double initialQuantity = 1,
    double quantityStep = 1,
  }) {
    selectedProduct = product;
    stockCodeController.text = product.stockCode;
    barcodeController.clear();
    this.quantityStep = quantityStep > 0 ? quantityStep : 1;
    clearProductCaseStatus(notify: false);
    if (quantityController.text.trim().isEmpty) {
      _suppressQuantityNotification = true;
      try {
        quantityController.text = productEntryController.formatQuantity(
          initialQuantity > 0 ? initialQuantity : 1,
        );
        _lastQuantityText = quantityController.text;
      } finally {
        _suppressQuantityNotification = false;
      }
    }
  }

  void cancelProductCaseDebounce() {
    productCaseDebounceTimer?.cancel();
    productCaseDebounceTimer = null;
  }

  void setProductCaseResolution(
    GreenGrocerProductCaseResolutionResult result, {
    required String message,
    bool isWarning = false,
  }) {
    productCaseResolution = result;
    productCaseStatusMessage = message;
    isProductCaseStatusLoading = false;
    isProductCaseStatusError = false;
    isProductCaseStatusWarning = isWarning;
    onChanged?.call();
  }

  void setProductCaseStatus(
    String message, {
    bool isLoading = false,
    bool isError = false,
    bool isWarning = false,
  }) {
    productCaseStatusMessage = message;
    isProductCaseStatusLoading = isLoading;
    isProductCaseStatusError = isError;
    isProductCaseStatusWarning = isWarning;
    if (isError) {
      productCaseResolution = null;
    }
    onChanged?.call();
  }

  void clearProductCaseStatus({bool notify = true}) {
    cancelProductCaseDebounce();
    productCaseRequestId += 1;
    productCaseResolution = null;
    productCaseStatusMessage = null;
    isProductCaseStatusLoading = false;
    isProductCaseStatusError = false;
    isProductCaseStatusWarning = false;
    if (notify) {
      onChanged?.call();
    }
  }

  void clear() {
    selectedProduct = null;
    stockCodeController.clear();
    barcodeController.clear();
    _suppressQuantityNotification = true;
    try {
      quantityController.clear();
      _lastQuantityText = '';
    } finally {
      _suppressQuantityNotification = false;
    }
    quantityStep = 1;
    clearProductCaseStatus(notify: false);
    onChanged?.call();
  }

  void dispose() {
    cancelProductCaseDebounce();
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
          : _warehouseOrderProductJson(selectedProduct!),
    };
  }

  void _notifyChanged() => onChanged?.call();

  void _notifyQuantityChanged() {
    final currentText = quantityController.text;
    if (_suppressQuantityNotification || currentText == _lastQuantityText) {
      return;
    }
    _lastQuantityText = currentText;
    onQuantityChanged?.call();
  }
}

Map<String, dynamic>? _warehouseOrderDraftMap(Object? value) {
  return switch (value) {
    final Map<String, dynamic> map => Map<String, dynamic>.from(map),
    final Map map => map.map((key, item) => MapEntry(key.toString(), item)),
    _ => null,
  };
}

Map<String, dynamic> _warehouseLookupJson(WarehouseLookupItem item) {
  return <String, dynamic>{
    'warehouseNo': item.warehouseNo,
    'warehouseName': item.warehouseName,
    'address': item.address,
    'district': item.district,
    'province': item.province,
    'displayName': item.displayName,
    'modelCodes': item.modelCodes,
    'modelNames': item.modelNames,
  };
}

Map<String, dynamic> _warehouseOrderProductJson(ProductLookupItem item) {
  return <String, dynamic>{
    'warehouseNo': item.warehouseNo,
    'barcode': item.barcode,
    'stockCode': item.stockCode,
    'stockName': item.stockName,
    'price': item.price,
    'unitName': item.unitName,
    'unitMultiplier': item.unitMultiplier,
    'secondaryUnitName': item.secondaryUnitName,
    'caseBarcode': item.caseBarcode,
    'modelCode': item.modelCode,
    'procurementType': item.procurementType,
    'sourceWarehouses': item.sourceWarehouses
        .map((warehouse) => warehouse.toJson())
        .toList(growable: false),
    'hasPurchaseRequirement': item.hasPurchaseRequirement,
    'isPassive': item.isPassive,
    'isDelisted': item.isDelisted,
    'delistReason': item.delistReason,
    'isOrderBlocked': item.isOrderBlocked,
    'isUsableInOperation': item.isUsableInOperation,
    'operationDecisionCode': item.operationDecisionCode,
    'operationDecision': item.operationDecision,
  };
}
