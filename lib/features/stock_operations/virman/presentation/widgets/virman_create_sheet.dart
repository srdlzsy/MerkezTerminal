import 'dart:async';

import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/virman/data/models/virman_models.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/virman/data/virman_repository.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_repository.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_session.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_product_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_controller.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';
import 'package:furpa_merkez_terminal/shared/utils/client_request_id.dart';
import 'package:furpa_merkez_terminal/shared/utils/create_form_validation.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_document_line_order.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_feedback.dart';
import 'package:furpa_merkez_terminal/shared/widgets/barcode_camera_scan_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_create_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_save_summary.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

class VirmanCreateSheet extends StatefulWidget {
  const VirmanCreateSheet({
    super.key,
    required this.repository,
    required this.accessToken,
    required this.defaultWarehouseNo,
    required this.mobileProductCatalogRepository,
    this.draft,
    this.draftRepository,
  });

  final VirmanRepository repository;
  final String accessToken;
  final String defaultWarehouseNo;
  final MobileProductCatalogLocalRepository mobileProductCatalogRepository;
  final CreateDraft? draft;
  final CreateDraftRepository? draftRepository;

  @override
  State<VirmanCreateSheet> createState() => _VirmanCreateSheetState();
}

class _VirmanCreateSheetState extends State<VirmanCreateSheet>
    with CreateFormValidation {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _descriptionController;
  late List<_VirmanDraftLine> _lines;
  late DateTime _movementDate;
  late DateTime _documentDate;
  late final String _clientRequestId;
  String? _errorMessage;
  String? _conversionSuggestionMessage;
  late final CreateDraftSession _draftSession;
  String? _lastAddedProductKey;
  bool _isProductLookupBusy = false;
  bool _isHeaderExpanded = false;
  final TerminalLineAccordionController _accordionController =
      TerminalLineAccordionController();

  @override
  void initState() {
    super.initState();
    final payload = widget.draft?.payload ?? const <String, dynamic>{};
    _clientRequestId = resolveDraftClientRequestId(payload);
    _descriptionController = TextEditingController(
      text: payload['description']?.toString() ?? '',
    );
    _movementDate =
        DateTime.tryParse(payload['movementDate']?.toString() ?? '') ??
        _normalizeDate(DateTime.now());
    _documentDate =
        DateTime.tryParse(payload['documentDate']?.toString() ?? '') ??
        _normalizeDate(DateTime.now());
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
      buildTitle: () => _descriptionController.text.trim().isEmpty
          ? 'Yeni Virman'
          : 'Virman - ${_descriptionController.text.trim()}',
    );
    final rawLines = payload['lines'];
    _lines = rawLines is List
        ? rawLines
              .map(_virmanDraftMap)
              .whereType<Map<String, dynamic>>()
              .map((draft) => _createLine(draft))
              .toList(growable: true)
        : <_VirmanDraftLine>[];
    _ensureFreshEntryLine();
    _draftSession.listenTo(<TextEditingController>[_descriptionController]);
  }

  @override
  void dispose() {
    _accordionController.dispose();
    _draftSession.dispose();
    _descriptionController.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  _VirmanDraftLine _createLine([
    Map<String, dynamic>? draft,
    int initialMovementType = 1,
  ]) {
    late final _VirmanDraftLine line;
    line = _VirmanDraftLine(
      draft: draft,
      initialMovementType: initialMovementType,
      onChanged: _draftSession.scheduleSave,
      onQuantityChanged: () => _handleLineQuantityChanged(line),
    );
    return line;
  }

  bool _hasDraftContent() {
    final today = _normalizeDate(DateTime.now());
    return _descriptionController.text.trim().isNotEmpty ||
        !_isSameDate(_movementDate, today) ||
        !_isSameDate(_documentDate, today) ||
        _lines.any((line) => line.hasContent);
  }

  Map<String, dynamic> _buildDraftPayload() {
    return <String, dynamic>{
      'clientRequestId': _clientRequestId,
      'movementDate': _movementDate.toIso8601String(),
      'documentDate': _documentDate.toIso8601String(),
      'description': _descriptionController.text,
      'lines': _lines
          .where((line) => line.hasContent)
          .map((line) => line.toDraftJson())
          .toList(growable: false),
    };
  }

  Future<void> _pickDate({required bool isMovementDate}) async {
    final initialDate = isMovementDate ? _movementDate : _documentDate;
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(DateTime.now().year - 2),
      lastDate: DateTime(DateTime.now().year + 2, 12, 31),
    );

    if (pickedDate == null || !mounted) {
      return;
    }

    setState(() {
      if (isMovementDate) {
        _movementDate = pickedDate;
      } else {
        _documentDate = pickedDate;
      }
    });
    _draftSession.scheduleSave();
  }

  void _removeLine(_VirmanDraftLine line) {
    if (_lines.length == 1) {
      return;
    }

    setState(() {
      if (line.movementType == 1) {
        line.suggestionRequestId += 1;
        _removeGeneratedTargetsFor(line.stockCodeController.text);
      }
      _lines.remove(line);
      line.dispose();
    });
    _draftSession.scheduleSave();
  }

  void _handleLineQuantityChanged(_VirmanDraftLine line) {
    if (line.movementType != 1 || _lines.indexOf(line) <= 0) {
      return;
    }

    final sourceStockCode = line.stockCodeController.text.trim();
    final sourceQuantity = productEntryController.readQuantity(
      line.quantityController.text,
      fallback: 0,
    );
    if (sourceStockCode.isEmpty || sourceQuantity <= 0) {
      return;
    }

    for (final target in _lines.where(
      (candidate) =>
          candidate.isConversionSuggestion &&
          candidate.conversionSourceStockCode.toUpperCase() ==
              sourceStockCode.toUpperCase() &&
          candidate.conversionMultiplier > 0,
    )) {
      target.quantityController.text = productEntryController.formatQuantity(
        sourceQuantity * target.conversionMultiplier,
      );
    }
  }

  void _handleMovementTypeChanged(_VirmanDraftLine line) {
    setState(() {
      if (line.isConversionSuggestion) {
        line
          ..isConversionSuggestion = false
          ..conversionSourceStockCode = ''
          ..conversionMultiplier = 0;
      }
      if (line.movementType != 1) {
        line.suggestionRequestId += 1;
        _removeGeneratedTargetsFor(line.stockCodeController.text);
      }
    });
    _draftSession.scheduleSave();

    if (line.movementType == 1 && _lines.indexOf(line) > 0) {
      unawaited(_loadConversionSuggestion(line));
    }
  }

  void _removeGeneratedTargetsFor(String sourceStockCode) {
    final normalizedSource = sourceStockCode.trim().toUpperCase();
    if (normalizedSource.isEmpty) {
      return;
    }
    final generatedTargets = _lines
        .where(
          (candidate) =>
              candidate.isConversionSuggestion &&
              candidate.conversionSourceStockCode.toUpperCase() ==
                  normalizedSource,
        )
        .toList(growable: false);
    for (final target in generatedTargets) {
      _lines.remove(target);
      target.dispose();
    }
  }

  Future<void> _loadConversionSuggestion(_VirmanDraftLine sourceLine) async {
    final sourceProduct = sourceLine.selectedProduct;
    final sourceQuantity = productEntryController.readQuantity(
      sourceLine.quantityController.text,
      fallback: 0,
    );
    if (sourceProduct == null ||
        sourceLine.movementType != 1 ||
        sourceQuantity <= 0) {
      return;
    }

    final requestId = ++sourceLine.suggestionRequestId;
    setState(() {
      _conversionSuggestionMessage =
          '${sourceProduct.stockName} icin donusum onerisi araniyor...';
    });

    try {
      final suggestion = await widget.repository.fetchConversionSuggestion(
        accessToken: widget.accessToken,
        sourceStockCode: sourceProduct.stockCode,
        sourceQuantity: sourceQuantity,
      );
      if (!mounted ||
          !_lines.contains(sourceLine) ||
          requestId != sourceLine.suggestionRequestId) {
        return;
      }

      if (!suggestion.hasUsableTarget) {
        setState(() {
          _conversionSuggestionMessage =
              suggestion.warning?.trim().isNotEmpty == true
              ? suggestion.warning!.trim()
              : 'Guvenilir otomatik donusum bulunamadi; giris urununu manuel secin.';
        });
        return;
      }

      final manualIncomingExists = _committedLines().any(
        (line) => line.movementType == 0 && !line.isConversionSuggestion,
      );
      final targetStockCode = suggestion.targetStockCode!.trim();
      final multiplier = suggestion.multiplier!;
      final currentSourceQuantity = productEntryController.readQuantity(
        sourceLine.quantityController.text,
        fallback: 0,
      );
      if (currentSourceQuantity <= 0) {
        return;
      }
      final targetQuantity = currentSourceQuantity * multiplier;

      if (manualIncomingExists) {
        setState(() {
          _conversionSuggestionMessage =
              'Gecmis virman onerisi: ${suggestion.targetStockName ?? targetStockCode} '
              '${AppFormatters.quantity(targetQuantity)} ${suggestion.targetUnitName ?? ''}. '
              'Mevcut giris satiri degistirilmedi.';
        });
        return;
      }

      final normalizedSource = sourceProduct.stockCode.trim().toUpperCase();
      _VirmanDraftLine? targetLine;
      for (final candidate in _committedLines()) {
        if (candidate.isConversionSuggestion &&
            candidate.conversionSourceStockCode.toUpperCase() ==
                normalizedSource) {
          targetLine = candidate;
          break;
        }
      }

      final targetProduct = SearchProductLookupItem(
        warehouseNo: int.tryParse(widget.defaultWarehouseNo) ?? 0,
        barcode: '',
        stockCode: targetStockCode,
        stockName: suggestion.targetStockName?.trim() ?? targetStockCode,
        price: 0,
        priceTypeCode: 0,
        unitName: suggestion.targetUnitName?.trim() ?? '',
        unitMultiplier: 1,
        secondaryUnitName: '',
        secondaryUnitMultiplier: 0,
        salesBlockCode: null,
        orderBlockCode: null,
        goodsAcceptanceBlockCode: null,
        isSalesBlocked: false,
        isOrderBlocked: false,
        isGoodsAcceptanceBlocked: false,
        productManagerCode: '',
      );

      setState(() {
        targetLine ??= _createLine(null, 0);
        targetLine!
          ..applyProduct(targetProduct)
          ..movementTypeController.text = '0'
          ..quantityController.text = productEntryController.formatQuantity(
            targetQuantity,
          )
          ..isConversionSuggestion = true
          ..conversionSourceStockCode = sourceProduct.stockCode.trim()
          ..conversionMultiplier = multiplier;
        if (!_lines.contains(targetLine)) {
          _lines.add(targetLine!);
        }
        _conversionSuggestionMessage =
            'Gecmis virmanlardan onerildi: ${targetProduct.stockName} '
            '${AppFormatters.quantity(targetQuantity)} ${targetProduct.unitName} '
            '(%${AppFormatters.quantity(suggestion.confidencePercent)} guven).';
      });
      _draftSession.scheduleSave();
    } catch (_) {
      if (!mounted ||
          !_lines.contains(sourceLine) ||
          requestId != sourceLine.suggestionRequestId) {
        return;
      }
      setState(() {
        _conversionSuggestionMessage =
            'Donusum onerisi alinamadi; giris urununu manuel secebilirsiniz.';
      });
    }
  }

  Future<void> _searchProduct(_VirmanDraftLine line) async {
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

  Future<void> _searchProductUnlocked(_VirmanDraftLine line) async {
    final query = line.lookupController.text.trim();
    if (query.length < 2) {
      setState(() {
        _errorMessage = 'Urun aramak icin en az 2 karakter veya barkod girin.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (await _tryResolveBarcode(line, query)) {
      return;
    }

    Future<List<SearchProductLookupItem>> loadProducts({
      bool includeDelisted = true,
    }) async {
      try {
        return await widget.repository.searchProducts(
          accessToken: widget.accessToken,
          warehouseNo: widget.defaultWarehouseNo,
          query: query,
          includeDelisted: includeDelisted,
        );
      } catch (_) {
        final catalogItems = await widget.mobileProductCatalogRepository
            .searchProducts(
              warehouseNo: widget.defaultWarehouseNo,
              query: query,
            );
        return catalogItems
            .map((item) => item.toSearchProductLookupItem())
            .where((item) => includeDelisted || !item.needsStatusAttention)
            .toList(growable: false);
      }
    }

    final products = await loadProducts();

    if (!mounted) {
      return;
    }

    if (products.isEmpty) {
      setState(() {
        _errorMessage = 'Bu aramaya uygun urun bulunamadi.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    SearchProductLookupItem? selected;
    if (products.length == 1) {
      selected = products.single;
    } else {
      selected = await showTerminalProductSelectionSheet<SearchProductLookupItem>(
        context: context,
        items: products,
        reloadItems: ({required bool includeDelisted}) =>
            loadProducts(includeDelisted: includeDelisted),
        itemBuilder: (context, item, onSelect) => TerminalProductLookupTile(
          title: item.displayLabel,
          subtitle:
              '${item.unitName}${item.barcode.isNotEmpty ? ' | ${item.barcode}' : ''}',
          informationLabels: item.sourceInformationLabels,
          showWarning: item.needsStatusAttention,
          onTap: onSelect,
        ),
      );
    }

    if (selected == null || !mounted) {
      if (mounted) {
        _refocusLine(line.lookupFocusNode);
      }
      return;
    }
    final pickedProduct = selected;

    if (_increasePendingQuantityIfSameProduct(line, pickedProduct)) {
      _draftSession.scheduleSave();
      _refocusLine(line.lookupFocusNode);
      return;
    }

    final entryLine = await _commitPendingEntryBeforeNextProduct(line);
    if (entryLine == null) {
      return;
    }

    setState(() {
      entryLine.applyProduct(pickedProduct, initialQuantity: 1);
      entryLine.lookupController.clear();
      _errorMessage = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.lookupFocusNode);
  }

  Future<bool> _tryResolveBarcode(_VirmanDraftLine line, String query) async {
    final repository = widget.repository;
    if (!looksLikeDirectBarcodeInput(query) ||
        repository is! BarcodeResolutionRepository) {
      return false;
    }
    final resolver = repository as BarcodeResolutionRepository;
    final barcodeRequestId = ++line.barcodeRequestId;

    setState(() {
      _errorMessage = null;
    });

    BarcodeResolutionResult resolution;
    try {
      resolution = await resolver.resolveBarcode(
        accessToken: widget.accessToken,
        request: BarcodeResolutionRequest(
          barcode: query,
          warehouseNo: widget.defaultWarehouseNo,
          screenCode: 'virmanlar',
        ),
      );
    } on ApiException catch (error) {
      if (!mounted || barcodeRequestId != line.barcodeRequestId) {
        return true;
      }
      if (error.statusCode == 404) {
        return false;
      }
      if (!mounted) {
        return true;
      }
      setState(() => _errorMessage = error.detail ?? error.title);
      _refocusLine(line.lookupFocusNode);
      return true;
    }

    if (!mounted || barcodeRequestId != line.barcodeRequestId) {
      return true;
    }
    if (!resolution.isFound || !resolution.isUsableInOperation) {
      setState(() => _errorMessage = resolution.quickErrorMessage);
      _refocusLine(line.lookupFocusNode);
      return true;
    }

    final product = SearchProductLookupItem.fromBarcodeResolution(resolution);
    final addedQuantity = resolution.suggestedQuantity;
    if (_increasePendingQuantityIfSameProduct(
      line,
      product,
      addedQuantity: addedQuantity,
    )) {
      _draftSession.scheduleSave();
      _refocusLine(line.lookupFocusNode);
      return true;
    }

    final entryLine = await _commitPendingEntryBeforeNextProduct(line);
    if (entryLine == null) {
      return true;
    }
    setState(() {
      entryLine.applyProduct(
        product,
        initialQuantity: addedQuantity,
        quantityStep: addedQuantity,
      );
      entryLine.lookupController.clear();
      _errorMessage = resolution.quickWarningMessage.isEmpty
          ? null
          : resolution.quickWarningMessage;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.lookupFocusNode);
    return true;
  }

  Future<void> _scanProductWithCamera(_VirmanDraftLine line) async {
    if (!supportsCameraBarcodeScanning) {
      setState(() {
        _errorMessage = 'Bu cihazda kamera ile barkod okutma desteklenmiyor.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    final barcode = await openBarcodeCameraScanner(
      context,
      title: 'Virman Barkod Kamerasi',
      subtitle: 'Barkodu okutun; bulunan urun satira aktarilacak.',
    );

    if (barcode == null) {
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (!mounted) {
      return;
    }

    line.lookupController.text = barcode;
    await _searchProduct(line);
  }

  _VirmanDraftLine? _findMergeTarget(
    _VirmanDraftLine line,
    SearchProductLookupItem product,
  ) {
    return productEntryController.findDuplicateLine(
      ProductEntryDuplicateMergePolicy<_VirmanDraftLine>(
        currentLine: line,
        targetBarcode: product.barcode,
        targetStockCode: product.stockCode,
        lines: _lines,
        lineBarcode: (line) => line.barcode,
        lineStockCode: (line) => line.stockCodeController.text,
        canMergeLine: (candidate) =>
            productEntryController.sameUnit(
              candidate.selectedProduct?.unitName,
              line.selectedProduct?.unitName,
            ) &&
            candidate.partyCodeController.text.trim() ==
                line.partyCodeController.text.trim() &&
            candidate.lotNoController.text.trim() ==
                line.lotNoController.text.trim() &&
            candidate.descriptionController.text.trim() ==
                line.descriptionController.text.trim() &&
            candidate.projectCodeController.text.trim() ==
                line.projectCodeController.text.trim() &&
            candidate.unitPointerController.text.trim() ==
                line.unitPointerController.text.trim() &&
            candidate.movementType == line.movementType &&
            candidate.isConversionSuggestion == line.isConversionSuggestion &&
            candidate.conversionSourceStockCode ==
                line.conversionSourceStockCode &&
            candidate.conversionMultiplier == line.conversionMultiplier,
      ),
    );
  }

  bool _applyProductToLine(
    _VirmanDraftLine line,
    SearchProductLookupItem product,
  ) {
    final existingLine = _findMergeTarget(line, product);

    if (existingLine == null) {
      line.applyProduct(product);
      return false;
    }

    existingLine.quantityController.text = productEntryController
        .formatQuantity(
          productEntryController.readQuantity(
                existingLine.quantityController.text,
                fallback: 0,
              ) +
              productEntryController.quantityInputOrUnitMultiplier(
                line.quantityController.text,
                product.unitMultiplier,
              ),
        );
    _recycleMergedLine(line);
    return true;
  }

  void _recycleMergedLine(_VirmanDraftLine line) {
    final lineIndex = _lines.indexOf(line);
    line.dispose();

    if (lineIndex == 0) {
      _lines[lineIndex] = _createLine(null, line.movementType);
      return;
    }

    _lines.removeAt(lineIndex);
  }

  void _ensureFreshEntryLine({int initialMovementType = 1}) {
    if (_lines.isEmpty || !_isBlankLine(_lines.first)) {
      _lines.insert(0, _createLine(null, initialMovementType));
    }
  }

  void _focusFreshEntryLine() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _lines.isEmpty) {
        return;
      }

      final firstLine = _lines.first;
      if (_isBlankLine(firstLine)) {
        firstLine.lookupFocusNode.requestFocus();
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

  bool _isBlankLine(_VirmanDraftLine line) {
    return line.stockCodeController.text.trim().isEmpty;
  }

  bool _increasePendingQuantityIfSameProduct(
    _VirmanDraftLine line,
    SearchProductLookupItem product, {
    double addedQuantity = 1,
  }) {
    final selectedProduct = line.selectedProduct;
    if (selectedProduct == null || !_isSameProduct(selectedProduct, product)) {
      return false;
    }

    setState(() {
      line.quantityController.text = productEntryController.formatQuantity(
        productEntryController.readQuantity(
              line.quantityController.text,
              fallback: 0,
            ) +
            addedQuantity,
      );
      line.lookupController.clear();
      line.quantityStep = addedQuantity;
      _errorMessage = null;
    });
    return true;
  }

  Future<_VirmanDraftLine?> _commitPendingEntryBeforeNextProduct(
    _VirmanDraftLine line,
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

  bool _isSameProduct(
    SearchProductLookupItem first,
    SearchProductLookupItem second,
  ) {
    return productEntryController.sameUnit(first.unitName, second.unitName) &&
        productEntryController.isSameProduct(
          firstStockCode: first.stockCode,
          firstBarcode: first.barcode,
          secondStockCode: second.stockCode,
          secondBarcode: second.barcode,
        );
  }

  bool get _hasPendingEntryLine =>
      _lines.isNotEmpty && !_isBlankLine(_lines.first);

  Future<void> _commitEntryLine(_VirmanDraftLine line) async {
    final product = line.selectedProduct;
    if (product == null) {
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (productEntryController.readQuantity(
          line.quantityController.text,
          fallback: 0,
        ) <=
        0) {
      setState(() {
        _errorMessage = 'Miktar sifirdan buyuk olmali.';
      });
      return;
    }

    if (!await _confirmDuplicateIncrease(line, product)) {
      return;
    }

    var mergedIntoExisting = false;
    final nextMovementType = line.movementType;
    setState(() {
      mergedIntoExisting = _applyProductToLine(line, product);
      _ensureFreshEntryLine(initialMovementType: nextMovementType);
      _errorMessage = null;
    });
    _draftSession.scheduleSave();
    _focusFreshEntryLine();
    _rememberAddedProduct(product, movementType: nextMovementType);

    if (mergedIntoExisting) {
      _showFeedback(
        'Ürün mevcut satıra eklendi. Miktar artırıldı.',
        tone: TerminalFeedbackTone.success,
      );
    }
    if (nextMovementType == 1) {
      final sourceLine = _committedLines().firstWhere(
        (candidate) =>
            candidate.movementType == 1 &&
            candidate.stockCodeController.text.trim().toUpperCase() ==
                product.stockCode.trim().toUpperCase(),
      );
      unawaited(_loadConversionSuggestion(sourceLine));
    }
  }

  void _cancelPendingEntryLine(_VirmanDraftLine line) {
    setState(() {
      line.clear();
      _errorMessage = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(line.lookupFocusNode);
  }

  List<_VirmanDraftLine> _committedLines() {
    final visibleLines = <_VirmanDraftLine>[
      for (var index = 0; index < _lines.length; index++)
        if (index != 0 && !_isBlankLine(_lines[index])) _lines[index],
    ];

    final generatedLines = visibleLines
        .where((line) => line.isConversionSuggestion)
        .toList(growable: true);
    final enteredLines = oldestEntryFirst(
      visibleLines.where((line) => !line.isConversionSuggestion),
    );
    final orderedLines = <_VirmanDraftLine>[];

    for (final line in enteredLines) {
      orderedLines.add(line);
      final sourceStockCode = line.stockCodeController.text
          .trim()
          .toUpperCase();
      if (sourceStockCode.isEmpty) {
        continue;
      }

      final matchingGeneratedLines = generatedLines
          .where(
            (candidate) =>
                candidate.conversionSourceStockCode.trim().toUpperCase() ==
                sourceStockCode,
          )
          .toList(growable: false);
      orderedLines.addAll(matchingGeneratedLines);
      generatedLines.removeWhere(matchingGeneratedLines.contains);
    }

    orderedLines.addAll(generatedLines);
    return orderedLines;
  }

  Future<bool> _confirmDuplicateIncrease(
    _VirmanDraftLine line,
    SearchProductLookupItem product,
  ) async {
    final existingLine = _findMergeTarget(line, product);
    final key = _productKey(
      stockCode: product.stockCode,
      barcode: product.barcode,
      movementType: line.movementType,
    );

    if (existingLine == null ||
        productEntryController.readQuantity(
              existingLine.quantityController.text,
              fallback: 0,
            ) <=
            0 ||
        key.isEmpty ||
        _lastAddedProductKey == key) {
      return true;
    }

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

  void _rememberAddedProduct(
    SearchProductLookupItem product, {
    required int movementType,
  }) {
    final key = _productKey(
      stockCode: product.stockCode,
      barcode: product.barcode,
      movementType: movementType,
    );
    if (key.isNotEmpty) {
      _lastAddedProductKey = key;
    }
  }

  String _productKey({
    required String stockCode,
    required String barcode,
    required int movementType,
  }) {
    final normalizedStockCode = stockCode.trim().toUpperCase();
    if (normalizedStockCode.isNotEmpty) {
      return 'M:$movementType:S:$normalizedStockCode';
    }

    final normalizedBarcode = barcode.trim().toUpperCase();
    if (normalizedBarcode.isNotEmpty) {
      return 'M:$movementType:B:$normalizedBarcode';
    }

    return '';
  }

  void _showFeedback(
    String message, {
    TerminalFeedbackTone tone = TerminalFeedbackTone.info,
  }) => TerminalFeedback.showMessage(context, message, tone: tone);

  Future<void> _submit() async {
    if (!validateCreateForm(_formKey)) {
      setState(() {
        _errorMessage = 'Lutfen zorunlu alanlari duzeltin.';
      });
      return;
    }

    final requestLines = <VirmanCreateLine>[];

    if (_hasPendingEntryLine) {
      setState(() {
        _errorMessage = 'Secilen urunu once Ekle ile listeye alin.';
      });
      return;
    }

    final activeLines = _committedLines();

    if (activeLines.isEmpty) {
      setState(() {
        _errorMessage = 'En az bir urun satiri ekleyin.';
      });
      return;
    }

    for (final line in activeLines) {
      final stockCode = line.stockCodeController.text.trim();
      final movementType = line.movementType;
      final quantity = double.tryParse(
        line.quantityController.text.trim().replaceAll(',', '.'),
      );
      final lotNo = int.tryParse(line.lotNoController.text.trim()) ?? 0;

      if (stockCode.isEmpty) {
        _accordionController.expand(ObjectKey(line));
        setState(() {
          _errorMessage = 'Her satirda stok kodu zorunlu.';
        });
        return;
      }

      if (movementType != 0 && movementType != 1) {
        _accordionController.expand(ObjectKey(line));
        setState(() {
          _errorMessage = 'Her satir tipi Cikis veya Giris olmali.';
        });
        return;
      }

      if (quantity == null || quantity <= 0) {
        _accordionController.expand(ObjectKey(line));
        setState(() {
          _errorMessage = 'Her satirda miktar sifirdan buyuk olmali.';
        });
        return;
      }

      requestLines.add(
        VirmanCreateLine(
          stockCode: stockCode,
          movementType: movementType,
          quantity: quantity,
          unitPointer: 1,
          description: line.descriptionController.text.trim(),
          partyCode: line.partyCodeController.text.trim(),
          lotNo: lotNo,
          projectCode: line.projectCodeController.text.trim(),
        ),
      );
    }

    final hasOutgoingLine = requestLines.any((line) => line.movementType == 1);
    final hasIncomingLine = requestLines.any((line) => line.movementType == 0);
    if (!hasOutgoingLine || !hasIncomingLine) {
      setState(() {
        _errorMessage =
            'Virman icin en az bir Cikis ve bir Giris satiri ekleyin.';
      });
      return;
    }

    setState(() {
      _errorMessage = null;
    });

    final request = VirmanCreateRequest(
      clientRequestId: _clientRequestId,
      movementDate: _movementDate,
      documentDate: _documentDate,
      documentNo: '',
      description: _descriptionController.text.trim(),
      lines: requestLines,
    );

    var completed = false;
    try {
      completed = await TerminalCreateSubmitScope.submit(
        context,
        request,
        summary: TerminalSaveSummary(
          operation: 'Virman',
          lineCount: activeLines.length,
          details: {
            'Depo': widget.defaultWarehouseNo,
            'Çıkış': TerminalSaveSummary.quantities([
              for (final (i, l) in activeLines.indexed)
                if (requestLines[i].movementType == 1)
                  (requestLines[i].quantity, l.selectedProduct?.unitName),
            ]),
            'Giriş': TerminalSaveSummary.quantities([
              for (final (i, l) in activeLines.indexed)
                if (requestLines[i].movementType == 0)
                  (requestLines[i].quantity, l.selectedProduct?.unitName),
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

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final compactHeight =
        mediaQuery.size.height - mediaQuery.viewInsets.bottom < 650;
    final hasPendingEntry = _lines.isNotEmpty && !_isBlankLine(_lines.first);
    final useCompactConfiguredInput =
        (mediaQuery.size.width < 260 || mediaQuery.textScaler.scale(1) > 1.2) &&
        (_filledLineIndexes().isNotEmpty || hasPendingEntry);
    final descriptionText = _descriptionController.text.trim();

    return Padding(
      padding: EdgeInsets.fromLTRB(10, 4, 10, compactHeight ? 4 : 8),
      child: Form(
        key: _formKey,
        autovalidateMode: createFormAutovalidateMode,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TerminalSheetHeader(
              title: 'Yeni Virman',
              badges: <Widget>[
                _VirmanHeaderSummaryBadge(
                  lineCount: _filledLineIndexes().length,
                  outgoingCount: _movementLineCount(1),
                  incomingCount: _movementLineCount(0),
                ),
              ],
              padding: EdgeInsets.zero,
            ),
            const SizedBox(height: 4),
            TerminalCreateInputDock(
              padding: EdgeInsets.zero,
              compactChild: _buildEntryLineCard(),
              children: useCompactConfiguredInput
                  ? const <Widget>[]
                  : <Widget>[
                      TerminalCollapsibleHeaderSummary(
                        icon: Icons.event_note_outlined,
                        title: AppFormatters.date(_movementDate),
                        subtitle: descriptionText.isNotEmpty
                            ? descriptionText
                            : 'Belge & Aciklama',
                        expanded: _isHeaderExpanded,
                        onTap: () => setState(
                          () => _isHeaderExpanded = !_isHeaderExpanded,
                        ),
                      ),
                      if (_isHeaderExpanded) ...<Widget>[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: <Widget>[
                            TerminalFilterButton(
                              label: 'Hareket Tarihi',
                              value: AppFormatters.date(_movementDate),
                              onPressed: () => _pickDate(isMovementDate: true),
                            ),
                            TerminalFilterButton(
                              label: 'Belge Tarihi',
                              value: AppFormatters.date(_documentDate),
                              onPressed: () => _pickDate(isMovementDate: false),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        TextFormField(
                          controller: _descriptionController,
                          maxLines: 1,
                          decoration: const InputDecoration(
                            labelText: 'Aciklama',
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                    ],
            ),
            const SizedBox(height: 4),
            Expanded(
              child: CustomScrollView(
                slivers: <Widget>[
                  if (_conversionSuggestionMessage != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: compactHeight
                            ? _buildCompactConversionMessage(context)
                            : TerminalMessageBlock.info(
                                message: _conversionSuggestionMessage!,
                              ),
                      ),
                    ),
                  _buildLazyLineSliver(),
                  const SliverToBoxAdapter(child: SizedBox(height: 8)),
                ],
              ),
            ),
            if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: TerminalMessageBlock.error(message: _errorMessage!),
              ),
            if (!hasPendingEntry)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 2),
                child: TerminalFormActionRow(
                  cancel: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Vazgec'),
                  ),
                  submit: FilledButton.icon(
                    onPressed: _submit,
                    icon: const Icon(Icons.save_alt_rounded),
                    label: const Text('Kaydet'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEntryLineCard() {
    return _buildLineCard(0);
  }

  Widget _buildCompactConversionMessage(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 32),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withAlpha(90),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: theme.colorScheme.primary.withAlpha(90)),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.auto_awesome_rounded,
            size: 17,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _conversionSuggestionMessage!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLazyLineSliver() {
    final indexes = _filledLineIndexes();
    if (indexes.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return TerminalSearchableLineSliver<int>(
      items: indexes,
      accordionController: _accordionController,
      searchText: (index) {
        final line = _lines[index];
        final product = line.selectedProduct;
        return '${product?.stockName ?? ''} ${product?.stockCode ?? ''} '
            '${product?.barcode ?? ''} ${line.lookupController.text}';
      },
      itemBuilder: (context, index) => _buildLineCard(index),
    );
  }

  List<int> _filledLineIndexes() {
    return <int>[
      for (var index = 0; index < _lines.length; index++)
        if (index != 0 && !_isBlankLine(_lines[index])) index,
    ];
  }

  int _movementLineCount(int movementType) {
    return _filledLineIndexes()
        .where((index) => _lines[index].movementType == movementType)
        .length;
  }

  Widget _buildLineCard(int index) {
    final line = _lines[index];
    final isEntrySlot = index == 0;
    final isFreshEntry = isEntrySlot && _isBlankLine(line);
    final displayLineNo = _lines
        .take(index + 1)
        .where((item) => _lines.indexOf(item) != 0 && !_isBlankLine(item))
        .length;

    return Padding(
      padding: EdgeInsets.only(bottom: isEntrySlot ? 0 : 8),
      child: _VirmanDraftLineCard(
        lineNumber: displayLineNo,
        isEntrySlot: isEntrySlot,
        isFreshEntry: isFreshEntry,
        line: line,
        isLookupBusy: _isProductLookupBusy,
        canRemove: !isFreshEntry && _lines.length > 1,
        onPickProduct: () => _searchProduct(line),
        onScanWithCamera: () => _scanProductWithCamera(line),
        onConfirmPending: () => _commitEntryLine(line),
        onCancelPending: () => _cancelPendingEntryLine(line),
        onRemove: () => _removeLine(line),
        onMovementTypeChanged: () => _handleMovementTypeChanged(line),
      ),
    );
  }
}

class _VirmanDraftLineCard extends StatelessWidget {
  const _VirmanDraftLineCard({
    required this.lineNumber,
    required this.isEntrySlot,
    required this.isFreshEntry,
    required this.line,
    required this.isLookupBusy,
    required this.canRemove,
    required this.onPickProduct,
    required this.onScanWithCamera,
    required this.onConfirmPending,
    required this.onCancelPending,
    required this.onRemove,
    required this.onMovementTypeChanged,
  });

  final int lineNumber;
  final bool isEntrySlot;
  final bool isFreshEntry;
  final _VirmanDraftLine line;
  final bool isLookupBusy;
  final bool canRemove;
  final VoidCallback onPickProduct;
  final VoidCallback onScanWithCamera;
  final VoidCallback onConfirmPending;
  final VoidCallback onCancelPending;
  final VoidCallback onRemove;
  final VoidCallback onMovementTypeChanged;

  @override
  Widget build(BuildContext context) {
    final product = line.selectedProduct;
    final movementType = line.movementType;
    final movementTitle = _movementTypeTitle(movementType);
    final movementColor = _movementTypeForegroundColor(movementType, context);
    final packageLabel = product != null
        ? _packageLabelForProduct(product)
        : null;

    if (isEntrySlot && !isFreshEntry && product != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ProductDraftEntryPanel(
            stockCode: product.stockCode,
            stockName: product.stockName,
            quantityController: line.quantityController,
            quantityStep: line.quantityStep,
            unitLabel: product.unitName,
            packageLabel: packageLabel,
            barcode: product.barcode,
            priceLabel: product.price > 0
                ? '$movementTitle · ${AppFormatters.currency(product.price)}'
                : movementTitle,
            informationLabels: product.sourceInformationLabels,
            onConfirm: onConfirmPending,
            onCancel: onCancelPending,
            scanRow: TerminalResponsiveLookupRow(
              field: ProductLookupField(
                controller: line.lookupController,
                focusNode: line.lookupFocusNode,
                enabled: !isLookupBusy,
                labelText: 'Barkod / stok / urun',
                onSubmit: onPickProduct,
              ),
              action: FilledButton.icon(
                onPressed: isLookupBusy ? null : onPickProduct,
                icon: const Icon(Icons.search_rounded),
                label: const Text('Urun'),
              ),
              trailingAction: IconButton.filledTonal(
                onPressed: isLookupBusy ? null : onScanWithCamera,
                tooltip: 'Kamera ile oku',
                icon: const Icon(Icons.photo_camera_back_rounded),
              ),
            ),
            quantityValidator: (value) {
              final quantity = double.tryParse(
                (value ?? '').trim().replaceAll(',', '.'),
              );
              if (quantity == null || quantity <= 0) {
                return 'Miktar > 0';
              }
              return null;
            },
          ),
          const SizedBox(height: 6),
          _buildMovementTypeSelector(context),
        ],
      );
    }

    if (!isFreshEntry && product != null) {
      final movementBg = _movementTypeBackgroundColor(movementType, context);
      return TerminalCompactProductLineCard(
        key: ObjectKey(line),
        lineNo: lineNumber,
        stockCode: product.stockCode,
        stockName: product.stockName,
        quantityController: line.quantityController,
        quantityStep: line.quantityStep,
        unitLabel: product.unitName,
        packageLabel: packageLabel,
        barcode: product.barcode,
        priceLabel: product.price > 0
            ? AppFormatters.currency(product.price)
            : null,
        highlightOnMount: lineNumber == 1,
        canDelete: canRemove,
        onDelete: onRemove,
        onMinimumReached: canRemove ? onRemove : null,
        collapsedPillPrefix: movementType == 1 ? '↑ Cikis' : '↓ Giris',
        collapsedPillBackgroundColor: movementBg,
        collapsedPillBorderColor: movementColor.withAlpha(90),
        collapsedPillForegroundColor: movementColor,
        expandedExtraChild: _buildMovementTypeSelector(
          context,
          caption: 'Bu satirin hareket yonu',
        ),
      );
    }

    return TerminalPdaLineCard(
      title: isFreshEntry ? 'Virman urunu ekle' : 'Satir $lineNumber',
      subtitle: isFreshEntry ? null : product?.stockName,
      leading: Icon(_movementTypeIcon(movementType), color: movementColor),
      isEntryLine: isFreshEntry,
      trailing: canRemove
          ? TerminalLineDeleteButton(onPressed: onRemove)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _buildMovementTypeSelector(context),
          const SizedBox(height: 6),
          if (isFreshEntry)
            TerminalResponsiveLookupRow(
              field: ProductLookupField(
                controller: line.lookupController,
                focusNode: line.lookupFocusNode,
                enabled: !isLookupBusy,
                labelText: 'Barkod / stok / urun',
                onSubmit: onPickProduct,
              ),
              action: FilledButton.icon(
                onPressed: isLookupBusy ? null : onPickProduct,
                icon: const Icon(Icons.search_rounded),
                label: const Text('Urun'),
              ),
              trailingAction: IconButton.filledTonal(
                onPressed: isLookupBusy ? null : onScanWithCamera,
                tooltip: 'Kamera ile oku',
                icon: const Icon(Icons.photo_camera_back_rounded),
              ),
            )
          else if (product != null)
            TerminalPdaInfoGrid(
              minTileWidth: 92,
              items: <TerminalPdaInfo>[
                TerminalPdaInfo(label: 'Kod', value: product.stockCode),
                TerminalPdaInfo(label: 'Birim', value: product.unitName),
                if (product.barcode.trim().isNotEmpty)
                  TerminalPdaInfo(label: 'Barkod', value: product.barcode),
              ],
            ),
          if (!isFreshEntry) ...<Widget>[
            const SizedBox(height: 10),
            TextFormField(
              controller: line.stockCodeController,
              decoration: const InputDecoration(labelText: 'Stok Kodu*'),
              validator: (value) {
                if ((value ?? '').trim().isEmpty) {
                  return 'Zorunlu';
                }
                return null;
              },
            ),
            const SizedBox(height: 10),
            TerminalQuantityStepper(
              controller: line.quantityController,
              onMinimumReached: canRemove ? onRemove : null,
              validator: (value) {
                final quantity = double.tryParse(
                  (value ?? '').trim().replaceAll(',', '.'),
                );
                if (quantity == null || quantity <= 0) {
                  return 'Miktar > 0';
                }
                return null;
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMovementTypeSelector(BuildContext context, {String? caption}) {
    final row = Row(
      children: <Widget>[
        Expanded(
          child: _VirmanMovementTypeOption(
            movementType: 1,
            selected: line.movementType == 1,
            onTap: () => _setMovementType(1),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _VirmanMovementTypeOption(
            movementType: 0,
            selected: line.movementType == 0,
            onTap: () => _setMovementType(0),
          ),
        ),
      ],
    );
    if (caption == null || caption.trim().isEmpty) {
      return row;
    }
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          caption,
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 3),
        row,
      ],
    );
  }

  void _setMovementType(int movementType) {
    if (line.movementType == movementType) {
      return;
    }

    line.movementTypeController.text = movementType.toString();
    onMovementTypeChanged();
  }
}

class _VirmanHeaderSummaryBadge extends StatelessWidget {
  const _VirmanHeaderSummaryBadge({
    required this.lineCount,
    required this.outgoingCount,
    required this.incomingCount,
  });

  final int lineCount;
  final int outgoingCount;
  final int incomingCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withAlpha(90),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: theme.colorScheme.primary.withAlpha(44)),
      ),
      child: Text(
        '$lineCount kalem | Cikis $outgoingCount | Giris $incomingCount',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall?.copyWith(
          height: 1,
          fontSize: 10.5,
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _VirmanMovementTypeOption extends StatelessWidget {
  const _VirmanMovementTypeOption({
    required this.movementType,
    required this.selected,
    required this.onTap,
  });

  final int movementType;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foregroundColor = _movementTypeForegroundColor(movementType, context);
    final backgroundColor = _movementTypeBackgroundColor(movementType, context);
    final borderColor = selected
        ? foregroundColor
        : theme.colorScheme.outlineVariant.withAlpha(120);

    return Material(
      color: selected
          ? backgroundColor
          : theme.colorScheme.surfaceContainerHighest.withAlpha(38),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minHeight: 38),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderColor, width: selected ? 1.4 : 1),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: foregroundColor.withAlpha(selected ? 36 : 20),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Icon(
                  _movementTypeIcon(movementType),
                  size: 15,
                  color: foregroundColor,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _movementTypeTitle(movementType),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontSize: 12.5,
                    height: 1.05,
                    color: foregroundColor,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              if (selected) ...<Widget>[
                const SizedBox(width: 4),
                Icon(
                  Icons.check_circle_rounded,
                  size: 16,
                  color: foregroundColor,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _VirmanDraftLine {
  _VirmanDraftLine({
    Map<String, dynamic>? draft,
    int initialMovementType = 1,
    this.onChanged,
    this.onQuantityChanged,
  }) : lookupController = TextEditingController(),
       stockCodeController = TextEditingController(),
       movementTypeController = TextEditingController(
         text: initialMovementType == 0 ? '0' : '1',
       ),
       quantityController = TextEditingController(),
       unitPointerController = TextEditingController(text: '1'),
       descriptionController = TextEditingController(),
       partyCodeController = TextEditingController(),
       lotNoController = TextEditingController(text: '0'),
       projectCodeController = TextEditingController() {
    if (draft != null) {
      lookupController.text = draft['lookup']?.toString() ?? '';
      stockCodeController.text = draft['stockCode']?.toString() ?? '';
      movementTypeController.text = draft['movementType']?.toString() == '0'
          ? '0'
          : '1';
      quantityController.text = draft['quantity']?.toString() ?? '';
      quantityStep = productEntryController.readQuantity(
        draft['quantityStep']?.toString() ?? '',
        fallback: 1,
      );
      unitPointerController.text = draft['unitPointer']?.toString() ?? '1';
      descriptionController.text = draft['description']?.toString() ?? '';
      partyCodeController.text = draft['partyCode']?.toString() ?? '';
      lotNoController.text = draft['lotNo']?.toString() ?? '0';
      projectCodeController.text = draft['projectCode']?.toString() ?? '';
      final productJson = _virmanDraftMap(draft['selectedProduct']);
      if (productJson != null) {
        selectedProduct = SearchProductLookupItem.fromJson(productJson);
        lookupController.clear();
      }
      isConversionSuggestion = draft['isConversionSuggestion'] == true;
      conversionSourceStockCode =
          draft['conversionSourceStockCode']?.toString() ?? '';
      conversionMultiplier =
          double.tryParse(draft['conversionMultiplier']?.toString() ?? '') ?? 0;
    }
    for (final controller in _controllers) {
      controller.addListener(_notifyChanged);
    }
    quantityController.addListener(_notifyQuantityChanged);
  }

  final TextEditingController lookupController;
  final TextEditingController stockCodeController;
  final TextEditingController movementTypeController;
  final TextEditingController quantityController;
  final TextEditingController unitPointerController;
  final TextEditingController descriptionController;
  final TextEditingController partyCodeController;
  final TextEditingController lotNoController;
  final TextEditingController projectCodeController;
  final FocusNode lookupFocusNode = FocusNode();
  final VoidCallback? onChanged;
  final VoidCallback? onQuantityChanged;
  SearchProductLookupItem? selectedProduct;
  bool isConversionSuggestion = false;
  String conversionSourceStockCode = '';
  double conversionMultiplier = 0;
  double quantityStep = 1;
  int suggestionRequestId = 0;
  int barcodeRequestId = 0;

  String get barcode => selectedProduct?.barcode ?? '';

  int get movementType => movementTypeController.text.trim() == '0' ? 0 : 1;

  List<TextEditingController> get _controllers => <TextEditingController>[
    lookupController,
    stockCodeController,
    movementTypeController,
    quantityController,
    unitPointerController,
    descriptionController,
    partyCodeController,
    lotNoController,
    projectCodeController,
  ];

  bool get hasContent =>
      selectedProduct != null ||
      lookupController.text.trim().isNotEmpty ||
      stockCodeController.text.trim().isNotEmpty ||
      movementTypeController.text.trim() != '1' ||
      quantityController.text.trim().isNotEmpty ||
      unitPointerController.text.trim() != '1' ||
      descriptionController.text.trim().isNotEmpty ||
      partyCodeController.text.trim().isNotEmpty ||
      (lotNoController.text.trim().isNotEmpty &&
          lotNoController.text.trim() != '0') ||
      projectCodeController.text.trim().isNotEmpty;

  void applyProduct(
    SearchProductLookupItem product, {
    double initialQuantity = 1,
    double quantityStep = 1,
  }) {
    selectedProduct = product;
    lookupController.clear();
    stockCodeController.text = product.stockCode;
    this.quantityStep = quantityStep > 0 ? quantityStep : 1;
    if (quantityController.text.trim().isEmpty) {
      quantityController.text = productEntryController.formatQuantity(
        initialQuantity > 0 ? initialQuantity : 1,
      );
    }
  }

  void clear() {
    lookupController.clear();
    stockCodeController.clear();
    movementTypeController.text = '1';
    quantityController.clear();
    unitPointerController.text = '1';
    descriptionController.clear();
    partyCodeController.clear();
    lotNoController.text = '0';
    projectCodeController.clear();
    selectedProduct = null;
    isConversionSuggestion = false;
    conversionSourceStockCode = '';
    conversionMultiplier = 0;
    quantityStep = 1;
  }

  void dispose() {
    lookupFocusNode.dispose();
    lookupController.dispose();
    stockCodeController.dispose();
    movementTypeController.dispose();
    quantityController.dispose();
    unitPointerController.dispose();
    descriptionController.dispose();
    partyCodeController.dispose();
    lotNoController.dispose();
    projectCodeController.dispose();
  }

  Map<String, dynamic> toDraftJson() {
    return <String, dynamic>{
      'lookup': lookupController.text,
      'stockCode': stockCodeController.text,
      'movementType': movementTypeController.text,
      'quantity': quantityController.text,
      'quantityStep': quantityStep,
      'unitPointer': unitPointerController.text,
      'description': descriptionController.text,
      'partyCode': partyCodeController.text,
      'lotNo': lotNoController.text,
      'projectCode': projectCodeController.text,
      'isConversionSuggestion': isConversionSuggestion,
      'conversionSourceStockCode': conversionSourceStockCode,
      'conversionMultiplier': conversionMultiplier,
      'selectedProduct': selectedProduct == null
          ? null
          : _virmanProductJson(selectedProduct!),
    };
  }

  void _notifyChanged() => onChanged?.call();

  void _notifyQuantityChanged() => onQuantityChanged?.call();
}

DateTime _normalizeDate(DateTime value) {
  return DateTime(value.year, value.month, value.day);
}

bool _isSameDate(DateTime first, DateTime second) {
  return first.year == second.year &&
      first.month == second.month &&
      first.day == second.day;
}

Map<String, dynamic>? _virmanDraftMap(Object? value) {
  return switch (value) {
    final Map<String, dynamic> map => Map<String, dynamic>.from(map),
    final Map map => map.map((key, item) => MapEntry(key.toString(), item)),
    _ => null,
  };
}

Map<String, dynamic> _virmanProductJson(SearchProductLookupItem item) {
  return <String, dynamic>{
    'warehouseNo': item.warehouseNo,
    'barcode': item.barcode,
    'stockCode': item.stockCode,
    'stockName': item.stockName,
    'price': item.price,
    'priceTypeCode': item.priceTypeCode,
    'unitName': item.unitName,
    'unitMultiplier': item.unitMultiplier,
    'secondaryUnitName': item.secondaryUnitName,
    'secondaryUnitMultiplier': item.secondaryUnitMultiplier,
    'salesBlockCode': item.salesBlockCode,
    'orderBlockCode': item.orderBlockCode,
    'goodsAcceptanceBlockCode': item.goodsAcceptanceBlockCode,
    'isSalesBlocked': item.isSalesBlocked,
    'isOrderBlocked': item.isOrderBlocked,
    'isGoodsAcceptanceBlocked': item.isGoodsAcceptanceBlocked,
    'isPassive': item.isPassive,
    'isDelisted': item.isDelisted,
    'delistReason': item.delistReason,
    'productManagerCode': item.productManagerCode,
  };
}

String _movementTypeLabel(int movementType) {
  return switch (movementType) {
    1 => 'Cikis',
    0 => 'Giris',
    2 => 'Teknik',
    _ => 'Tip $movementType',
  };
}

String _movementTypeTitle(int movementType) {
  return switch (movementType) {
    1 => 'Cikis urunu',
    0 => 'Giris urunu',
    _ => _movementTypeLabel(movementType),
  };
}

IconData _movementTypeIcon(int movementType) {
  return switch (movementType) {
    1 => Icons.north_east_rounded,
    0 => Icons.south_west_rounded,
    _ => Icons.compare_arrows_rounded,
  };
}

Color _movementTypeForegroundColor(int movementType, BuildContext context) {
  final colorScheme = Theme.of(context).colorScheme;
  return switch (movementType) {
    1 => const Color(0xFF9A4D00),
    0 => const Color(0xFF087443),
    _ => colorScheme.primary,
  };
}

Color _movementTypeBackgroundColor(int movementType, BuildContext context) {
  return switch (movementType) {
    1 => const Color(0xFFFFF4E6),
    0 => const Color(0xFFEAF8EF),
    _ => Theme.of(context).colorScheme.primaryContainer.withAlpha(56),
  };
}

String? _packageLabelForProduct(SearchProductLookupItem product) {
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
