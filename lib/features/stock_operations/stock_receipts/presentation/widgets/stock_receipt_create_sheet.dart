import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/stock_receipts/data/models/stock_receipt_models.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/stock_receipts/data/stock_receipts_repository.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_session.dart';
import 'package:furpa_merkez_terminal/shared/form_memory/remembered_form_values.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_controller.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';
import 'package:furpa_merkez_terminal/shared/utils/client_request_id.dart';
import 'package:furpa_merkez_terminal/shared/utils/create_form_validation.dart';
import 'package:furpa_merkez_terminal/shared/utils/quantity_unit_rules.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_document_line_order.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_feedback.dart';
import 'package:furpa_merkez_terminal/shared/widgets/barcode_camera_scan_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_create_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_save_summary.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

class StockReceiptCreateSheet extends StatefulWidget {
  const StockReceiptCreateSheet({
    super.key,
    required this.repository,
    required this.kind,
    required this.accessToken,
    required this.defaultWarehouseNo,
    this.draft,
    this.draftRepository,
  });

  final StockReceiptsRepository repository;
  final StockReceiptKind kind;
  final String accessToken;
  final String defaultWarehouseNo;
  final CreateDraft? draft;
  final CreateDraftRepository? draftRepository;

  @override
  State<StockReceiptCreateSheet> createState() =>
      _StockReceiptCreateSheetState();
}

class _StockReceiptCreateSheetState extends State<StockReceiptCreateSheet>
    with CreateFormValidation {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final List<_StockReceiptLineDraft> _lines = <_StockReceiptLineDraft>[];
  late final TextEditingController _creatorController;
  late final TextEditingController _acceptorController;
  late final TextEditingController _documentNoController;
  late final TextEditingController _descriptionController;
  late DateTime _movementDate;
  late DateTime _documentDate;
  late final String _clientRequestId;
  String? _lookupError;
  late final CreateDraftSession _draftSession;
  String? _lastAddedProductKey;
  bool _isHeaderExpanded = false;
  final TerminalLineAccordionController _accordionController =
      TerminalLineAccordionController();

  bool get _showDocumentNoField => widget.kind != StockReceiptKind.expense;

  @override
  void initState() {
    super.initState();
    final payload = widget.draft?.payload ?? const <String, dynamic>{};
    _clientRequestId = resolveDraftClientRequestId(payload);
    _creatorController = TextEditingController(
      text: payload['creator']?.toString() ?? '',
    );
    _acceptorController = TextEditingController(
      text: payload['acceptor']?.toString() ?? '',
    );
    _documentNoController = TextEditingController(
      text: payload['documentNo']?.toString() ?? '',
    );
    _descriptionController = TextEditingController(
      text: payload['description']?.toString() ?? '',
    );
    final today = _normalizeDate(DateTime.now());
    _movementDate =
        DateTime.tryParse(payload['movementDate']?.toString() ?? '') ?? today;
    _documentDate =
        DateTime.tryParse(payload['documentDate']?.toString() ?? '') ?? today;
    _refreshAutomaticDates(today);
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
          ? widget.kind.createTitle
          : '${widget.kind.createTitle} - ${_descriptionController.text.trim()}',
    );
    final rawLines = payload['lines'];
    _lines.addAll(
      rawLines is List
          ? rawLines
                .map(_stockReceiptDraftMap)
                .whereType<Map<String, dynamic>>()
                .map(_createLine)
          : const <_StockReceiptLineDraft>[],
    );
    _ensureFreshEntryLine();
    _draftSession.listenTo(<TextEditingController>[
      _creatorController,
      _acceptorController,
      _documentNoController,
      _descriptionController,
    ]);
  }

  @override
  void dispose() {
    _accordionController.dispose();
    _draftSession.dispose();
    _creatorController.dispose();
    _acceptorController.dispose();
    _documentNoController.dispose();
    _descriptionController.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  _StockReceiptLineDraft _createLine([Map<String, dynamic>? draft]) {
    return _StockReceiptLineDraft(
      draft: draft,
      onChanged: _draftSession.scheduleSave,
    );
  }

  bool _hasDraftContent() {
    final today = _normalizeDate(DateTime.now());
    return _creatorController.text.trim().isNotEmpty ||
        _acceptorController.text.trim().isNotEmpty ||
        _documentNoController.text.trim().isNotEmpty ||
        _descriptionController.text.trim().isNotEmpty ||
        !_isSameDate(_movementDate, today) ||
        !_isSameDate(_documentDate, today) ||
        _lines.any((line) => line.hasContent);
  }

  Map<String, dynamic> _buildDraftPayload() {
    return <String, dynamic>{
      'clientRequestId': _clientRequestId,
      'creator': _creatorController.text,
      'acceptor': _acceptorController.text,
      'documentNo': _documentNoController.text,
      'description': _descriptionController.text,
      'movementDate': _movementDate.toIso8601String(),
      'documentDate': _documentDate.toIso8601String(),
      'lines': _lines
          .where((line) => line.hasContent)
          .map((line) => line.toDraftJson())
          .toList(growable: false),
    };
  }

  void _refreshAutomaticDates([DateTime? referenceDate]) {
    final today = _normalizeDate(referenceDate ?? DateTime.now());
    if (_movementDate.isBefore(today)) {
      _movementDate = today;
    }
    if (_documentDate.isBefore(_movementDate)) {
      _documentDate = _movementDate;
    }
  }

  Future<void> _searchProduct(_StockReceiptLineDraft line) async {
    await TerminalCreateSubmitScope.runLookup(
      context,
      () => _searchProductUnlocked(line),
    );
  }

  Future<void> _searchProductUnlocked(_StockReceiptLineDraft line) async {
    if (line.isLookupStatusLoading) {
      return;
    }
    final query = line.lookupController.text.trim();

    if (query.length < 2) {
      setState(() {
        line.setLookupStatus(
          'Urun aramak icin en az 2 karakter veya barkod girilmeli.',
          isError: true,
        );
        _lookupError = null;
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (await _tryResolveBarcode(line, query)) {
      return;
    }

    List<SearchProductLookupItem> products;
    try {
      setState(() {
        line.setLookupStatus('Urun araniyor: $query', isLoading: true);
        _lookupError = null;
      });

      products = await widget.repository.searchProducts(
        accessToken: widget.accessToken,
        warehouseNo: widget.defaultWarehouseNo,
        query: query,
      );
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        line.setLookupStatus(userFacingErrorMessage(error), isError: true);
        _lookupError = null;
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (!mounted) {
      return;
    }

    if (products.isEmpty) {
      setState(() {
        line.setLookupStatus(
          'API cevap verdi ama urun bulunamadi: $query',
          isError: true,
        );
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    SearchProductLookupItem? selected;
    if (products.length == 1) {
      selected = products.single;
    } else {
      setState(() {
        line.setLookupStatus(
          '${products.length} urun bulundu. Listeden secim bekleniyor.',
        );
      });

      selected =
          await showTerminalProductSelectionSheet<SearchProductLookupItem>(
            context: context,
            items: products,
            reloadItems: ({required bool includeDelisted}) =>
                widget.repository.searchProducts(
                  accessToken: widget.accessToken,
                  warehouseNo: widget.defaultWarehouseNo,
                  query: query,
                  includeDelisted: includeDelisted,
                ),
            itemBuilder: (context, item, onSelect) => TerminalProductLookupTile(
              title: item.displayLabel,
              subtitle:
                  '${item.unitName} | ${AppFormatters.currency(item.price)}',
              informationLabels: item.sourceInformationLabels,
              showWarning: item.needsStatusAttention,
              onTap: onSelect,
            ),
          );
    }

    if (selected == null) {
      if (mounted) {
        setState(() {
          line.clearLookupStatus();
        });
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
      entryLine.applyProduct(pickedProduct);
      entryLine.lookupController.clear();
      entryLine.setLookupStatus(
        'Secildi: ${pickedProduct.stockCode} | ${pickedProduct.stockName}',
      );
      _lookupError = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.lookupFocusNode);
  }

  Future<bool> _tryResolveBarcode(
    _StockReceiptLineDraft line,
    String query,
  ) async {
    if (!looksLikeDirectBarcodeInput(query)) {
      return false;
    }
    final barcodeRequestId = ++line.barcodeRequestId;

    setState(() {
      line.setLookupStatus('Barkod cozumleniyor: $query', isLoading: true);
      _lookupError = null;
    });

    BarcodeResolutionResult resolution;
    try {
      resolution = await widget.repository.resolveBarcode(
        accessToken: widget.accessToken,
        request: BarcodeResolutionRequest(
          barcode: query,
          warehouseNo: widget.defaultWarehouseNo,
          operationType: 'waste',
          screenCode: widget.kind.pathSegment,
        ),
      );
    } on ApiException catch (error) {
      if (!mounted || barcodeRequestId != line.barcodeRequestId) {
        return true;
      }
      if (error.statusCode == 404) {
        if (mounted) {
          setState(() {
            line.clearLookupStatus();
            _lookupError = null;
          });
        }
        return false;
      }

      if (!mounted) {
        return true;
      }
      final message = error.detail ?? error.title;
      setState(() {
        line.setLookupStatus(message, isError: true);
        _lookupError = null;
      });
      _showFeedback(message, tone: TerminalFeedbackTone.error);
      unawaited(TerminalFeedback.error());
      _refocusLine(line.lookupFocusNode);
      return true;
    }

    if (!mounted || barcodeRequestId != line.barcodeRequestId) {
      return true;
    }

    if (!resolution.isFound || !resolution.isUsableInOperation) {
      final message = resolution.quickErrorMessage;
      setState(() {
        line.setLookupStatus(message, isError: true);
        _lookupError = null;
      });
      _showFeedback(message, tone: TerminalFeedbackTone.error);
      unawaited(TerminalFeedback.error());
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
      entryLine.quantityController.text = productEntryController.formatQuantity(
        addedQuantity,
      );
      entryLine.applyProduct(product);
      entryLine.lookupController.clear();
      entryLine.setLookupStatus(_resolvedBarcodeMessage(resolution));
      _lookupError = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.lookupFocusNode);
    if (resolution.quickWarningMessage.isNotEmpty) {
      unawaited(TerminalFeedback.warning());
      _showFeedback(
        resolution.quickWarningMessage,
        tone: TerminalFeedbackTone.warning,
      );
    } else {
      unawaited(TerminalFeedback.success());
    }
    return true;
  }

  Future<void> _scanProductWithCamera(_StockReceiptLineDraft line) async {
    if (!supportsCameraBarcodeScanning) {
      setState(() {
        line.setLookupStatus(
          'Bu cihazda kamera ile barkod okutma desteklenmiyor.',
          isError: true,
        );
      });
      _showFeedback('Bu cihazda kamera ile barkod okutma desteklenmiyor.');
      _refocusLine(line.lookupFocusNode);
      return;
    }

    final barcode = await openBarcodeCameraScanner(
      context,
      title: '${widget.kind.createTitle} Kamerasi',
      subtitle: 'Barkodu okutun; bulunan urun satira eklenecek.',
    );

    if (barcode == null) {
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (!mounted) {
      return;
    }

    line.lookupController.text = barcode;
    setState(() {
      line.setLookupStatus('Barkod okundu: $barcode. Urun araniyor.');
    });
    await _searchProduct(line);
  }

  _StockReceiptLineDraft? _findMergeTarget(
    _StockReceiptLineDraft line,
    SearchProductLookupItem product,
  ) {
    return productEntryController.findDuplicateLine(
      ProductEntryDuplicateMergePolicy<_StockReceiptLineDraft>(
        currentLine: line,
        targetBarcode: product.barcode,
        targetStockCode: product.stockCode,
        lines: _lines,
        lineBarcode: (line) => line.selectedProduct?.barcode ?? '',
        lineStockCode: (line) => line.selectedProduct?.stockCode ?? '',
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
            candidate.unitPointer == line.unitPointer,
      ),
    );
  }

  bool _applyProductToLine(
    _StockReceiptLineDraft line,
    SearchProductLookupItem product,
  ) {
    final existingLine = _findMergeTarget(line, product);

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
    _recycleMergedLine(line, createReplacement: _createLine);
    return true;
  }

  void _recycleMergedLine(
    _StockReceiptLineDraft line, {
    required _StockReceiptLineDraft Function() createReplacement,
  }) {
    final lineIndex = _lines.indexOf(line);
    line.dispose();

    if (lineIndex == 0) {
      _lines[lineIndex] = createReplacement();
      return;
    }

    _lines.removeAt(lineIndex);
  }

  void _ensureFreshEntryLine() {
    if (_lines.isEmpty || !_isBlankLine(_lines.first)) {
      _lines.insert(0, _createLine());
    }
  }

  bool _increasePendingQuantityIfSameProduct(
    _StockReceiptLineDraft line,
    SearchProductLookupItem product, {
    double? addedQuantity,
  }) {
    final selectedProduct = line.selectedProduct;
    if (selectedProduct == null || !_isSameProduct(selectedProduct, product)) {
      return false;
    }

    final increment = addedQuantity ?? 1;
    setState(() {
      line.quantityController.text = productEntryController.formatQuantity(
        line.quantity + increment,
      );
      line.lookupController.clear();
      line.setLookupStatus(
        'Aynı ürün okutuldu. +${AppFormatters.quantity(increment)} eklendi.',
      );
      _lookupError = null;
    });
    unawaited(TerminalFeedback.success());
    return true;
  }

  Future<_StockReceiptLineDraft?> _commitPendingEntryBeforeNextProduct(
    _StockReceiptLineDraft line,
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

  Future<bool> _confirmDuplicateIncrease(
    _StockReceiptLineDraft line,
    SearchProductLookupItem product,
  ) async {
    final existingLine = _findMergeTarget(line, product);
    final key = _productKey(
      stockCode: product.stockCode,
      barcode: product.barcode,
    );
    if (existingLine == null ||
        !productEntryController.shouldConfirmDuplicateIncrease(
          existingQuantityText: existingLine.quantityController.text,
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

  void _rememberAddedProduct(SearchProductLookupItem product) {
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

  bool get _hasPendingEntryLine =>
      _lines.isNotEmpty && !_isBlankLine(_lines.first);

  Future<void> _commitEntryLine(_StockReceiptLineDraft line) async {
    final product = line.selectedProduct;
    if (product == null) {
      _refocusLine(line.lookupFocusNode);
      return;
    }

    final quantityError = _lineQuantityError(line);
    if (quantityError != null) {
      setState(() {
        line.setLookupStatus(quantityError, isError: true);
      });
      return;
    }

    if (!await _confirmDuplicateIncrease(line, product)) {
      return;
    }

    var mergedIntoExisting = false;
    setState(() {
      mergedIntoExisting = _applyProductToLine(line, product);
      _ensureFreshEntryLine();
      _lookupError = null;
    });
    _draftSession.scheduleSave();
    _focusFreshEntryLine();
    _rememberAddedProduct(product);
    unawaited(TerminalFeedback.success());
    _showFeedback(
      mergedIntoExisting
          ? 'Ürün mevcut satıra eklendi. Miktar artırıldı.'
          : 'Kaleme eklendi: ${product.stockName}.',
      tone: TerminalFeedbackTone.success,
    );
  }

  void _cancelPendingEntryLine(_StockReceiptLineDraft line) {
    setState(() {
      line.clear();
      _lookupError = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(line.lookupFocusNode);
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

  bool _isBlankLine(_StockReceiptLineDraft line) {
    return line.selectedProduct == null;
  }

  Future<void> _submit() async {
    final form = _formKey.currentState;

    if (form == null || !validateCreateForm(_formKey)) {
      return;
    }

    if (_hasPendingEntryLine) {
      setState(() {
        _lookupError = 'Secilen urunu once Ekle ile listeye alin.';
      });
      return;
    }

    final activeLines = _committedLines();

    if (activeLines.isEmpty) {
      setState(() {
        _lookupError = 'En az bir urun satiri ekleyin.';
      });
      return;
    }

    for (var index = 0; index < activeLines.length; index += 1) {
      final line = activeLines[index];
      if (line.selectedProduct == null) {
        _accordionController.expand(ObjectKey(line));
        setState(() {
          _lookupError = 'Tum satirlarda urun secimi tamamlanmali.';
        });
        return;
      }
      final quantityError = _lineQuantityError(line);
      if (quantityError != null) {
        _accordionController.expand(ObjectKey(line));
        setState(() {
          _lookupError = '${index + 1}. satir: $quantityError';
        });
        return;
      }
      if (line.quantity > terminalCreateMaximumQuantity) {
        _accordionController.expand(ObjectKey(line));
        setState(() {
          _lookupError =
              '${index + 1}. satir icin miktar en fazla ${terminalCreateMaximumQuantity.toInt()} olabilir.';
        });
        return;
      }
    }

    _refreshAutomaticDates();
    final request = StockReceiptCreateRequest(
      clientRequestId: _clientRequestId,
      creator: _creatorController.text.trim(),
      acceptor: _acceptorController.text.trim(),
      movementDate: _movementDate,
      documentDate: _documentDate,
      documentNo: _showDocumentNoField ? _documentNoController.text.trim() : '',
      description: _descriptionController.text.trim(),
      lines: activeLines
          .map(
            (line) => StockReceiptCreateLine(
              stockCode: line.selectedProduct!.stockCode,
              quantity: line.quantity,
              unitPointer: 1,
              description: line.descriptionController.text.trim(),
              partyCode: line.partyCodeController.text.trim(),
              lotNo: line.lotNo,
              projectCode: line.projectCodeController.text.trim(),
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
          operation: widget.kind.createTitle,
          lineCount: activeLines.length,
          details: {
            'Depo': widget.defaultWarehouseNo,
            'Miktar': TerminalSaveSummary.quantities([
              for (final l in activeLines)
                (l.quantity, l.selectedProduct?.unitName),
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
    final hasPendingEntry = _lines.isNotEmpty && !_isBlankLine(_lines.first);
    final creatorText = _creatorController.text.trim();
    final acceptorText = _acceptorController.text.trim();
    final canCollapseHeader =
        creatorText.isNotEmpty &&
        acceptorText.isNotEmpty &&
        (_filledLineIndexes().isNotEmpty || hasPendingEntry);
    final showCompactHeader = canCollapseHeader && !_isHeaderExpanded;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: Form(
        key: _formKey,
        autovalidateMode: createFormAutovalidateMode,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TerminalSheetHeader(
              title: widget.kind.createTitle,
              badges: <Widget>[
                TerminalLineCountBadge(count: _filledLineIndexes().length),
              ],
              padding: EdgeInsets.zero,
            ),
            const SizedBox(height: 4),
            Expanded(
              child: TerminalCreateLineArea(
                hasPendingEntry: hasPendingEntry,
                dock: TerminalCreateInputDock(
                  padding: const EdgeInsets.only(bottom: 4),
                  compactChild: _buildEntryLineCard(),
                  children: <Widget>[
                    if (canCollapseHeader) ...<Widget>[
                      TerminalCollapsibleHeaderSummary(
                        icon: Icons.assignment_ind_outlined,
                        title: '$creatorText / $acceptorText',
                        subtitle: _descriptionController.text.trim(),
                        expanded: _isHeaderExpanded,
                        onTap: () => setState(
                          () => _isHeaderExpanded = !_isHeaderExpanded,
                        ),
                      ),
                      const SizedBox(height: 4),
                    ],
                    if (!showCompactHeader) ...<Widget>[
                      _buildReceiptSetupSection(),
                      const SizedBox(height: 4),
                    ],
                  ],
                ),
                list: CustomScrollView(
                  slivers: <Widget>[
                    _buildLazyLineSliver(),
                    const SliverToBoxAdapter(child: SizedBox(height: 8)),
                  ],
                ),
              ),
            ),
            if (_lookupError != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: TerminalMessageBlock.error(message: _lookupError!),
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

  Widget _buildReceiptSetupSection() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final twoColumn = maxWidth >= 300;
        final fieldWidth = twoColumn ? (maxWidth - 8) / 2 : maxWidth;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: <Widget>[
                SizedBox(
                  width: fieldWidth,
                  child: RememberedTextFormField(
                    warehouseNo: widget.defaultWarehouseNo,
                    field: RememberedFormField.creator,
                    controller: _creatorController,
                    decoration: const InputDecoration(
                      labelText: 'Olusturan*',
                      hintText: 'Fis olusturan kisi',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                    validator: (value) {
                      if ((value ?? '').trim().isEmpty) {
                        return 'Olusturan zorunlu';
                      }
                      return null;
                    },
                  ),
                ),
                SizedBox(
                  width: fieldWidth,
                  child: RememberedTextFormField(
                    warehouseNo: widget.defaultWarehouseNo,
                    field: RememberedFormField.acceptor,
                    controller: _acceptorController,
                    decoration: const InputDecoration(
                      labelText: 'Onaylayan*',
                      hintText: 'Fis onaylayan kisi',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                    validator: (value) {
                      if ((value ?? '').trim().isEmpty) {
                        return 'Onaylayan zorunlu';
                      }
                      return null;
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            TextFormField(
              controller: _descriptionController,
              minLines: 1,
              maxLines: 2,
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
        );
      },
    );
  }

  Widget _buildEntryLineCard() {
    return _buildLineCard(0);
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

  List<_StockReceiptLineDraft> _committedLines() {
    return oldestEntryFirst(<_StockReceiptLineDraft>[
      for (var index = 0; index < _lines.length; index++)
        if (index != 0 && !_isBlankLine(_lines[index])) _lines[index],
    ]);
  }

  Widget _buildLineCard(int index) {
    final line = _lines[index];
    final isEntrySlot = index == 0;
    final isFreshEntry = isEntrySlot && _isBlankLine(line);
    final isPendingEntry = isEntrySlot && !_isBlankLine(line);
    final displayLineNo = _lines
        .take(index + 1)
        .where((item) => _lines.indexOf(item) != 0 && !_isBlankLine(item))
        .length;
    final product = line.selectedProduct;

    if (isPendingEntry && product != null) {
      return ProductDraftEntryPanel(
        stockCode: product.stockCode,
        stockName: product.stockName,
        quantityController: line.quantityController,
        unitLabel: product.unitName,
        packageLabel: product.unitMultiplier > 1
            ? AppFormatters.quantity(product.unitMultiplier)
            : null,
        validatePackageMultiple: false,
        barcode: product.barcode,
        warningLabel: product.needsStatusAttention
            ? product.statusWarningLabel
            : null,
        informationLabels: product.sourceInformationLabels,
        quantityInputFormatters: _quantityInputFormatters(product.unitName),
        onConfirm: () => _commitEntryLine(line),
        onCancel: () => _cancelPendingEntryLine(line),
        scanRow: TerminalResponsiveLookupRow(
          field: ProductLookupField(
            controller: line.lookupController,
            focusNode: line.lookupFocusNode,
            enabled: !line.isLookupStatusLoading,
            labelText: 'Barkod okut / urun degistir',
            onSubmit: () => _searchProduct(line),
          ),
          action: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              FilledButton.icon(
                onPressed: line.isLookupStatusLoading
                    ? null
                    : () => _searchProduct(line),
                icon: const Icon(Icons.search_rounded),
                label: const Text('Urun'),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                onPressed: line.isLookupStatusLoading
                    ? null
                    : () => _scanProductWithCamera(line),
                tooltip: 'Kamera ile oku',
                icon: const Icon(Icons.photo_camera_back_rounded),
              ),
            ],
          ),
        ),
        quantityValidator: (_) => _lineQuantityError(line),
      );
    }

    if (!isFreshEntry && product != null) {
      return TerminalCompactProductLineCard(
        key: ObjectKey(line),
        lineNo: displayLineNo,
        stockCode: product.stockCode,
        stockName: product.stockName,
        quantityController: line.quantityController,
        unitLabel: product.unitName,
        packageLabel: product.unitMultiplier > 1
            ? AppFormatters.quantity(product.unitMultiplier)
            : null,
        validatePackageMultiple: false,
        barcode: product.barcode,
        quantityInputFormatters: _quantityInputFormatters(product.unitName),
        quantityValidator: (_) => _lineQuantityError(line),
        highlightOnMount: displayLineNo == 1,
        canDelete: _lines.length > 1,
        onDelete: () => _removeLineAt(index),
        onMinimumReached: _lines.length > 1 ? () => _removeLineAt(index) : null,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant.withAlpha(90),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    isFreshEntry ? 'Giris satiri' : 'Satir $displayLineNo',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (!isFreshEntry && _lines.length > 1)
                  TerminalLineDeleteButton(
                    onPressed: () => _removeLineAt(index),
                  ),
              ],
            ),
            if (isFreshEntry)
              TerminalResponsiveLookupRow(
                field: ProductLookupField(
                  controller: line.lookupController,
                  focusNode: line.lookupFocusNode,
                  enabled: !line.isLookupStatusLoading,
                  onSubmit: () => _searchProduct(line),
                ),
                action: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    FilledButton.icon(
                      onPressed: line.isLookupStatusLoading
                          ? null
                          : () => _searchProduct(line),
                      icon: const Icon(Icons.search_rounded),
                      label: const Text('Urun'),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      onPressed: line.isLookupStatusLoading
                          ? null
                          : () => _scanProductWithCamera(line),
                      tooltip: 'Kamera ile oku',
                      icon: const Icon(Icons.photo_camera_back_rounded),
                    ),
                  ],
                ),
              )
            else if (line.selectedProduct != null)
              TerminalPdaInfoGrid(
                minTileWidth: 92,
                items: <TerminalPdaInfo>[
                  TerminalPdaInfo(
                    label: 'Kod',
                    value: line.selectedProduct!.stockCode,
                  ),
                  TerminalPdaInfo(
                    label: 'Birim',
                    value: line.selectedProduct!.unitName,
                  ),
                  if (line.selectedProduct!.barcode.isNotEmpty)
                    TerminalPdaInfo(
                      label: 'Barkod',
                      value: line.selectedProduct!.barcode,
                    ),
                ],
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
            if (!isFreshEntry) ...<Widget>[
              const SizedBox(height: 10),
              TerminalQuantityStepper(
                controller: line.quantityController,
                label: 'Miktar',
                inputFormatters: _quantityInputFormatters(
                  line.selectedProduct?.unitName,
                ),
                onMinimumReached: _lines.length > 1
                    ? () => _removeLineAt(index)
                    : null,
                validator: (_) => _lineQuantityError(line),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _removeLineAt(int index) {
    setState(() {
      _lines[index].dispose();
      _lines.removeAt(index);
    });
    _draftSession.scheduleSave();
  }

  void _showFeedback(
    String message, {
    TerminalFeedbackTone tone = TerminalFeedbackTone.info,
  }) => TerminalFeedback.showMessage(context, message, tone: tone);

  String _resolvedBarcodeMessage(BarcodeResolutionResult resolution) {
    if (resolution.isVariableWeightBarcode) {
      return 'Terazi ${AppFormatters.quantity(resolution.suggestedQuantity)} ${resolution.suggestedQuantityUnit}';
    }
    if (resolution.isCaseBarcode) {
      return 'Koli ici ${AppFormatters.quantity(resolution.suggestedQuantity)}';
    }
    return 'Miktar ${AppFormatters.quantity(resolution.suggestedQuantity)}';
  }

  String? _lineQuantityError(_StockReceiptLineDraft line) =>
      validateQuantityForUnit(
        quantity: line.quantity,
        unitName: line.selectedProduct?.unitName,
      );

  List<TextInputFormatter> _quantityInputFormatters(String? unitName) =>
      isPieceQuantityUnit(unitName)
      ? <TextInputFormatter>[
          TextInputFormatter.withFunction((oldValue, newValue) {
            return RegExp(r'^\d*$').hasMatch(newValue.text)
                ? newValue
                : oldValue;
          }),
        ]
      : const <TextInputFormatter>[];

  void _refocusLine(FocusNode focusNode) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        focusNode.requestFocus();
      }
    });
  }
}

class _StockReceiptLineDraft {
  _StockReceiptLineDraft({Map<String, dynamic>? draft, this.onChanged})
    : lookupController = TextEditingController(),
      quantityController = TextEditingController(),
      unitPointerController = TextEditingController(text: '1'),
      descriptionController = TextEditingController(),
      partyCodeController = TextEditingController(),
      lotNoController = TextEditingController(text: '0'),
      projectCodeController = TextEditingController() {
    if (draft != null) {
      lookupController.text = draft['lookup']?.toString() ?? '';
      quantityController.text = draft['quantity']?.toString() ?? '';
      unitPointerController.text = draft['unitPointer']?.toString() ?? '1';
      descriptionController.text = draft['description']?.toString() ?? '';
      partyCodeController.text = draft['partyCode']?.toString() ?? '';
      lotNoController.text = draft['lotNo']?.toString() ?? '0';
      projectCodeController.text = draft['projectCode']?.toString() ?? '';
      lookupStatusMessage = draft['lookupStatusMessage']?.toString();
      final productJson = _stockReceiptDraftMap(draft['selectedProduct']);
      if (productJson != null) {
        selectedProduct = SearchProductLookupItem.fromJson(productJson);
        lookupController.clear();
      }
    }
    for (final controller in _controllers) {
      controller.addListener(_notifyChanged);
    }
  }

  final TextEditingController lookupController;
  final TextEditingController quantityController;
  final TextEditingController unitPointerController;
  final TextEditingController descriptionController;
  final TextEditingController partyCodeController;
  final TextEditingController lotNoController;
  final TextEditingController projectCodeController;
  final FocusNode lookupFocusNode = FocusNode();
  final VoidCallback? onChanged;

  SearchProductLookupItem? selectedProduct;
  String? lookupStatusMessage;
  bool isLookupStatusLoading = false;
  bool isLookupStatusError = false;
  int barcodeRequestId = 0;

  double get quantity =>
      productEntryController.readQuantity(quantityController.text, fallback: 0);
  int get unitPointer => _readInt(unitPointerController.text, fallback: 1);
  int get lotNo => _readInt(lotNoController.text, fallback: 0);

  List<TextEditingController> get _controllers => <TextEditingController>[
    lookupController,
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
      quantityController.text.trim().isNotEmpty ||
      unitPointerController.text.trim() != '1' ||
      descriptionController.text.trim().isNotEmpty ||
      partyCodeController.text.trim().isNotEmpty ||
      (lotNoController.text.trim().isNotEmpty &&
          lotNoController.text.trim() != '0') ||
      projectCodeController.text.trim().isNotEmpty;

  void applyProduct(SearchProductLookupItem product) {
    selectedProduct = product;
    lookupController.clear();
    if (quantityController.text.trim().isEmpty) {
      quantityController.text = productEntryController.formatQuantity(1);
    }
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

  void clear() {
    selectedProduct = null;
    lookupController.clear();
    quantityController.clear();
    unitPointerController.text = '1';
    descriptionController.clear();
    partyCodeController.clear();
    lotNoController.text = '0';
    projectCodeController.clear();
    clearLookupStatus();
  }

  void dispose() {
    lookupFocusNode.dispose();
    lookupController.dispose();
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
      'quantity': quantityController.text,
      'unitPointer': unitPointerController.text,
      'description': descriptionController.text,
      'partyCode': partyCodeController.text,
      'lotNo': lotNoController.text,
      'projectCode': projectCodeController.text,
      'lookupStatusMessage': lookupStatusMessage,
      'selectedProduct': selectedProduct == null
          ? null
          : _stockReceiptProductJson(selectedProduct!),
    };
  }

  void _notifyChanged() => onChanged?.call();
}

int _readInt(String value, {required int fallback}) {
  return int.tryParse(value.trim()) ?? fallback;
}

DateTime _normalizeDate(DateTime value) {
  return DateTime(value.year, value.month, value.day);
}

bool _isSameDate(DateTime first, DateTime second) {
  return first.year == second.year &&
      first.month == second.month &&
      first.day == second.day;
}

Map<String, dynamic>? _stockReceiptDraftMap(Object? value) {
  return switch (value) {
    final Map<String, dynamic> map => Map<String, dynamic>.from(map),
    final Map map => map.map((key, item) => MapEntry(key.toString(), item)),
    _ => null,
  };
}

Map<String, dynamic> _stockReceiptProductJson(SearchProductLookupItem item) {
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
