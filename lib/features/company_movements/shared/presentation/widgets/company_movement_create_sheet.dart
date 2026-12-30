import 'dart:async';

import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/company_movements/shared/data/company_movements_repository.dart';
import 'package:furpa_merkez_terminal/features/company_movements/shared/data/models/company_movement_models.dart';
import 'package:furpa_merkez_terminal/features/order_operations/given_company_orders/data/models/given_company_order_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_repository.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/form_memory/remembered_form_values.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_customer_catalog_repository.dart';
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

class CompanyMovementCreateSheet extends StatefulWidget {
  const CompanyMovementCreateSheet({
    super.key,
    required this.repository,
    required this.accessToken,
    required this.defaultWarehouseNo,
    required this.mobileCustomerCatalogRepository,
    required this.title,
    required this.helperText,
    required this.submitLabel,
    this.barcodeOperationType = 'shipment',
    this.barcodeScreenCode = 'giden-firma-sevkleri',
    this.showDocumentNoField = true,
    this.draft,
    this.draftRepository,
    this.initialCustomer,
  });

  final CompanyMovementsRepository repository;
  final String accessToken;
  final String defaultWarehouseNo;
  final MobileCustomerCatalogLocalRepository mobileCustomerCatalogRepository;
  final String title;
  final String helperText;
  final String submitLabel;
  final String barcodeOperationType;
  final String barcodeScreenCode;
  final bool showDocumentNoField;
  final CreateDraft? draft;
  final CreateDraftRepository? draftRepository;
  final CustomerLookupItem? initialCustomer;

  @override
  State<CompanyMovementCreateSheet> createState() =>
      _CompanyMovementCreateSheetState();
}

class _CompanyMovementCreateSheetState extends State<CompanyMovementCreateSheet>
    with CreateFormValidation, WidgetsBindingObserver {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final List<_MovementLineDraft> _lines = <_MovementLineDraft>[];
  late final TextEditingController _customerController;
  late final TextEditingController _documentNoController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _delivererController;
  late final TextEditingController _receiverController;
  late final String _clientRequestId;
  CustomerLookupItem? _selectedCustomer;
  String? _lookupError;
  Timer? _draftSaveTimer;
  Future<void> _draftSaveQueue = Future<void>.value();
  bool _restoringDraft = true;
  bool _submitted = false;
  String? _lastAddedProductKey;
  bool _isHeaderExpanded = false;
  final TerminalLineAccordionController _accordionController =
      TerminalLineAccordionController();

  bool get _isCompanyReturn => widget.barcodeOperationType == 'return';

  @override
  void initState() {
    super.initState();
    _customerController = TextEditingController();
    _documentNoController = TextEditingController();
    _descriptionController = TextEditingController();
    _delivererController = TextEditingController();
    _receiverController = TextEditingController();
    _clientRequestId = resolveDraftClientRequestId(
      widget.draft?.payload ?? const <String, dynamic>{},
    );
    _restoreDraft();
    _applyInitialCustomer();
    _customerController.addListener(_scheduleDraftSave);
    _documentNoController.addListener(_scheduleDraftSave);
    _descriptionController.addListener(_scheduleDraftSave);
    _delivererController.addListener(_scheduleDraftSave);
    _receiverController.addListener(_scheduleDraftSave);
    WidgetsBinding.instance.addObserver(this);
    _restoringDraft = false;
  }

  void _applyInitialCustomer() {
    final initialCustomer = widget.initialCustomer;
    if (_selectedCustomer != null || initialCustomer == null) {
      return;
    }

    _selectedCustomer = initialCustomer;
    _customerController.text = initialCustomer.lookupTitle;
  }

  @override
  void dispose() {
    _accordionController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _draftSaveTimer?.cancel();
    if (!_submitted) {
      unawaited(_saveDraftInBackground());
    }
    _customerController.dispose();
    _documentNoController.dispose();
    _descriptionController.dispose();
    _delivererController.dispose();
    _receiverController.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _draftSaveTimer?.cancel();
      unawaited(_saveDraftInBackground());
    }
  }

  void _restoreDraft() {
    final payload = widget.draft?.payload;
    if (payload == null || payload.isEmpty) {
      _lines.add(_createLine());
      return;
    }

    _customerController.text = payload['customerText']?.toString() ?? '';
    _documentNoController.text = payload['documentNo']?.toString() ?? '';
    _descriptionController.text = payload['description']?.toString() ?? '';
    _delivererController.text = payload['deliverer']?.toString() ?? '';
    _receiverController.text = payload['receiver']?.toString() ?? '';

    final customerJson = _asJsonMap(payload['selectedCustomer']);
    if (customerJson != null) {
      _selectedCustomer = CustomerLookupItem.fromJson(customerJson);
    }

    final rawLines = payload['lines'];
    if (rawLines is List) {
      for (final rawLine in rawLines) {
        final lineJson = _asJsonMap(rawLine);
        if (lineJson != null) {
          _lines.add(_createLine(lineJson));
        }
      }
    }

    if (_isCompanyReturn) {
      for (final line in _lines) {
        line.unitPriceController.text = '0';
      }
    }

    _ensureFreshEntryLine();
  }

  _MovementLineDraft _createLine([Map<String, dynamic>? draft]) {
    return _MovementLineDraft(draft: draft, onChanged: _scheduleDraftSave);
  }

  void _scheduleDraftSave() {
    if (_restoringDraft ||
        _submitted ||
        widget.draft == null ||
        widget.draftRepository == null) {
      return;
    }

    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 800), () {
      unawaited(_saveDraftInBackground());
    });
  }

  Future<void> _saveDraftInBackground() async {
    if (_submitted) return;
    try {
      await _saveDraft();
    } catch (error, stackTrace) {
      debugPrint('Company movement draft autosave failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> _saveDraft() {
    final draft = widget.draft;
    final repository = widget.draftRepository;
    if (draft == null || repository == null) {
      return Future<void>.value();
    }

    final meaningful = _hasMeaningfulDraftContent;
    final payload = _draftPayload();
    Future<void> persist() async {
      try {
        if (!meaningful) {
          await repository.deleteDraft(draft.id);
        } else {
          await repository.saveDraft(
            draft.copyWith(
              title: _draftTitle,
              updatedAt: DateTime.now(),
              payload: payload,
            ),
          );
        }
        if (mounted) {
          TerminalCreateSubmitScope.reportDraftPersistence(
            context,
            null,
            retry: _saveDraft,
          );
        }
      } catch (error) {
        if (mounted) {
          TerminalCreateSubmitScope.reportDraftPersistence(
            context,
            error,
            retry: _saveDraft,
          );
        }
        rethrow;
      }
    }

    _draftSaveQueue = _draftSaveQueue.then(
      (_) => persist(),
      onError: (Object error, StackTrace stackTrace) => persist(),
    );
    return _draftSaveQueue;
  }

  String get _draftTitle {
    final customer = _selectedCustomer?.displayName.trim() ?? '';
    if (customer.isEmpty) {
      return widget.title;
    }
    return '${widget.title} - $customer';
  }

  bool get _hasMeaningfulDraftContent {
    return _selectedCustomer != null ||
        _customerController.text.trim().isNotEmpty ||
        _documentNoController.text.trim().isNotEmpty ||
        _descriptionController.text.trim().isNotEmpty ||
        _delivererController.text.trim().isNotEmpty ||
        _receiverController.text.trim().isNotEmpty ||
        _lines.any((line) => line.hasMeaningfulContent);
  }

  Map<String, dynamic> _draftPayload() {
    return <String, dynamic>{
      'clientRequestId': _clientRequestId,
      'customerText': _customerController.text,
      'documentNo': _documentNoController.text,
      'description': _descriptionController.text,
      'deliverer': _delivererController.text,
      'receiver': _receiverController.text,
      'selectedCustomer': _selectedCustomer == null
          ? null
          : _customerToJson(_selectedCustomer!),
      'lines': _lines
          .where((line) => line.hasMeaningfulContent)
          .map((line) => line.toDraftJson())
          .toList(growable: false),
    };
  }

  Future<void> _searchCustomer() async {
    final query = _customerController.text.trim();

    if (query.length < 2) {
      setState(() {
        _lookupError = 'Cari aramak icin en az 2 karakter girilmeli.';
      });
      return;
    }

    List<CustomerLookupItem> customers;
    try {
      customers = await widget.repository.searchCustomers(
        accessToken: widget.accessToken,
        query: query,
      );
    } on ApiException catch (error) {
      final catalogItems = await widget.mobileCustomerCatalogRepository
          .searchCustomers(query: query);
      if (catalogItems.isNotEmpty) {
        customers = catalogItems
            .map((item) => item.toCustomerLookupItem())
            .toList(growable: false);
      } else {
        if (!mounted) {
          return;
        }

        setState(() {
          _lookupError = error
              .toString()
              .replaceFirst('Exception: ', '')
              .trim();
        });
        return;
      }
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _lookupError = userFacingErrorMessage(error);
      });
      return;
    }

    if (!mounted) {
      return;
    }

    final selected = await showModalBottomSheet<CustomerLookupItem>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        if (customers.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: TerminalEmptyState(message: 'Cari bulunamadi.'),
          );
        }

        return FractionallySizedBox(
          heightFactor: 0.82,
          child: ListView.separated(
            itemCount: customers.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final item = customers[index];
              final isUnavailable = item.isLocked || item.isClosed;
              return ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 2,
                ),
                isThreeLine: item.lookupDetailParts.length > 3,
                title: Text(
                  item.lookupTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  item.lookupDetailLabel,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: isUnavailable
                    ? const Icon(
                        Icons.block_rounded,
                        semanticLabel: 'Secilemez',
                      )
                    : null,
                enabled: !isUnavailable,
                onTap: isUnavailable
                    ? null
                    : () => Navigator.of(context).pop(item),
              );
            },
          ),
        );
      },
    );

    if (selected == null) {
      return;
    }

    setState(() {
      _selectedCustomer = selected;
      _customerController.text = selected.lookupTitle;
      _lookupError = null;
    });
    _scheduleDraftSave();
    _focusFreshEntryLine();
  }

  Future<void> _searchProduct(_MovementLineDraft line) async {
    await TerminalCreateSubmitScope.runLookup(
      context,
      () => _searchProductUnlocked(line),
    );
  }

  Future<void> _searchProductUnlocked(_MovementLineDraft line) async {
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
        customerCode: _selectedCustomer?.customerCode,
        operationType: widget.barcodeOperationType,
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
                  customerCode: _selectedCustomer?.customerCode,
                  operationType: widget.barcodeOperationType,
                  includeDelisted: includeDelisted,
                ),
            itemBuilder: (context, item, onSelect) => TerminalProductLookupTile(
              title: item.displayLabel,
              subtitle: [
                item.unitName,
                if (!_isCompanyReturn) AppFormatters.currency(item.price),
                if (item.barcode.isNotEmpty) item.barcode,
              ].join(' | '),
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
      _scheduleDraftSave();
      _refocusLine(line.lookupFocusNode);
      return;
    }

    final entryLine = await _commitPendingEntryBeforeNextProduct(line);
    if (entryLine == null) {
      return;
    }

    setState(() {
      entryLine.applyProduct(
        pickedProduct,
        initialQuantity: 1,
        useProductPrice: !_isCompanyReturn,
      );
      entryLine.lookupController.clear();
      entryLine.setLookupStatus(
        'Secildi: ${pickedProduct.stockCode} | ${pickedProduct.stockName}',
      );
      _lookupError = null;
    });
    _scheduleDraftSave();
    _refocusLine(entryLine.lookupFocusNode);
  }

  Future<bool> _tryResolveBarcode(_MovementLineDraft line, String query) async {
    final repository = widget.repository;
    if (!looksLikeDirectBarcodeInput(query) ||
        repository is! BarcodeResolutionRepository) {
      return false;
    }
    final resolver = repository as BarcodeResolutionRepository;
    final barcodeRequestId = ++line.barcodeRequestId;

    setState(() {
      line.setLookupStatus('Barkod cozumleniyor: $query', isLoading: true);
      _lookupError = null;
    });

    BarcodeResolutionResult resolution;
    try {
      resolution = await resolver.resolveBarcode(
        accessToken: widget.accessToken,
        request: BarcodeResolutionRequest(
          barcode: query,
          warehouseNo: widget.defaultWarehouseNo,
          operationType: widget.barcodeOperationType,
          companyCode: _selectedCustomer?.customerCode,
          isRefund: widget.barcodeOperationType == 'return',
          screenCode: widget.barcodeScreenCode,
        ),
      );
    } on ApiException catch (error) {
      if (!mounted || barcodeRequestId != line.barcodeRequestId) {
        return true;
      }
      if (error.statusCode == 404) {
        if (mounted) {
          setState(line.clearLookupStatus);
        }
        return false;
      }
      if (!mounted) {
        return true;
      }
      final message = error.detail ?? error.title;
      setState(() => line.setLookupStatus(message, isError: true));
      unawaited(TerminalFeedback.error());
      _refocusLine(line.lookupFocusNode);
      return true;
    }

    if (!mounted || barcodeRequestId != line.barcodeRequestId) {
      return true;
    }
    if (!resolution.isFound || !resolution.isUsableInOperation) {
      final message = resolution.quickErrorMessage;
      setState(() => line.setLookupStatus(message, isError: true));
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
      _scheduleDraftSave();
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
        useProductPrice: !_isCompanyReturn,
      );
      entryLine.lookupController.clear();
      entryLine.setLookupStatus(_resolvedBarcodeMessage(resolution));
      _lookupError = null;
    });
    _scheduleDraftSave();
    _refocusLine(entryLine.lookupFocusNode);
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

  Future<void> _scanProductWithCamera(_MovementLineDraft line) async {
    if (!supportsCameraBarcodeScanning) {
      setState(() {
        _lookupError = 'Bu cihazda kamera ile barkod okutma desteklenmiyor.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    final barcode = await openBarcodeCameraScanner(
      context,
      title: 'Barkod Kamerasi',
      subtitle: 'Barkodu okutun; bulunan urun secim listesine aktarilacak.',
    );

    if (barcode == null) {
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (!mounted) {
      return;
    }

    setState(() {
      line.lookupController.text = barcode;
      line.setLookupStatus('Barkod okundu: $barcode. Urun araniyor.');
      _lookupError = null;
    });

    await _searchProduct(line);
  }

  bool _applyProductToLine(
    _MovementLineDraft line,
    SearchProductLookupItem product,
  ) {
    final existingLine = _findMergeTarget(line, product);

    if (existingLine == null) return false;

    existingLine.quantityController.text = productEntryController
        .mergedQuantityText(
          existingQuantityText: existingLine.quantityController.text,
          incomingQuantityText: line.quantityController.text,
          unitMultiplier: product.unitMultiplier,
        );

    _recycleMergedLine(line, createReplacement: _createLine);
    return true;
  }

  _MovementLineDraft? _findMergeTarget(
    _MovementLineDraft line,
    SearchProductLookupItem product,
  ) {
    return productEntryController.findDuplicateLine(
      ProductEntryDuplicateMergePolicy<_MovementLineDraft>(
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
            candidate.customerRcController.text.trim() ==
                line.customerRcController.text.trim() &&
            candidate.productRcController.text.trim() ==
                line.productRcController.text.trim() &&
            candidate.unitPrice == line.unitPrice &&
            candidate.unitPointer == line.unitPointer,
      ),
    );
  }

  void _notifySuccessfulProductAdd({
    required SearchProductLookupItem product,
    required bool mergedIntoExisting,
  }) {
    _rememberAddedProduct(product);
    unawaited(TerminalFeedback.success());
    TerminalFeedback.showMessage(
      context,
      mergedIntoExisting
          ? 'Mevcut kalemin miktari artirildi: ${product.stockName}.'
          : 'Kaleme eklendi: ${product.stockName}.',
      tone: TerminalFeedbackTone.success,
    );
  }

  Future<bool> _confirmDuplicateIncrease(
    _MovementLineDraft line,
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

  void _recycleMergedLine(
    _MovementLineDraft line, {
    required _MovementLineDraft Function() createReplacement,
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
    _MovementLineDraft line,
    SearchProductLookupItem product, {
    double addedQuantity = 1,
  }) {
    final selectedProduct = line.selectedProduct;
    if (selectedProduct == null || !_isSameProduct(selectedProduct, product)) {
      return false;
    }

    setState(() {
      line.quantityController.text = productEntryController.formatQuantity(
        line.quantity + addedQuantity,
      );
      line.lookupController.clear();
      line.quantityStep = addedQuantity;
      line.setLookupStatus(
        'Aynı ürün okutuldu. +${AppFormatters.quantity(addedQuantity)} eklendi.',
      );
      _lookupError = null;
    });
    unawaited(TerminalFeedback.success());
    return true;
  }

  Future<_MovementLineDraft?> _commitPendingEntryBeforeNextProduct(
    _MovementLineDraft line,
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
        (_isCompanyReturn || first.price == second.price) &&
        productEntryController.isSameProduct(
          firstStockCode: first.stockCode,
          firstBarcode: first.barcode,
          secondStockCode: second.stockCode,
          secondBarcode: second.barcode,
        );
  }

  bool get _hasPendingEntryLine =>
      _lines.isNotEmpty && !_isBlankLine(_lines.first);

  Future<void> _commitEntryLine(_MovementLineDraft line) async {
    final product = line.selectedProduct;
    if (product == null) {
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (line.quantity <= 0) {
      setState(() {
        line.setLookupStatus('Miktar sifirdan buyuk olmali.', isError: true);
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
    _scheduleDraftSave();
    _focusFreshEntryLine();
    _notifySuccessfulProductAdd(
      product: product,
      mergedIntoExisting: mergedIntoExisting,
    );
  }

  void _cancelPendingEntryLine(_MovementLineDraft line) {
    setState(() {
      line.clear();
      _lookupError = null;
    });
    _scheduleDraftSave();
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

  bool _isBlankLine(_MovementLineDraft line) {
    return line.selectedProduct == null;
  }

  Future<void> _submit() async {
    final form = _formKey.currentState;

    if (form == null || !validateCreateForm(_formKey)) {
      return;
    }

    if (_selectedCustomer == null) {
      setState(() {
        _lookupError = 'Cari secimi zorunludur.';
      });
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
      if (line.quantity <= 0) {
        _accordionController.expand(ObjectKey(line));
        setState(() {
          _lookupError =
              '${index + 1}. satir icin miktar sifirdan buyuk olmali.';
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

    final request = CompanyMovementCreateRequest(
      clientRequestId: _clientRequestId,
      customerCode: _selectedCustomer!.customerCode,
      movementDate: DateTime.now(),
      documentDate: DateTime.now(),
      documentNo: widget.showDocumentNoField
          ? _documentNoController.text.trim()
          : '',
      description: _descriptionController.text.trim(),
      deliverer: _delivererController.text.trim(),
      receiver: _receiverController.text.trim(),
      lines: activeLines
          .map(
            (line) => CompanyMovementCreateLine(
              stockCode: line.selectedProduct!.stockCode,
              quantity: line.quantity,
              unitPrice: _isCompanyReturn ? 0 : line.unitPrice,
              unitPointer: 1,
              description: line.descriptionController.text.trim(),
              partyCode: line.partyCodeController.text.trim(),
              lotNo: line.lotNo,
              projectCode: line.projectCodeController.text.trim(),
              customerResponsibilityCenter: line.customerRcController.text
                  .trim(),
              productResponsibilityCenter: line.productRcController.text.trim(),
            ),
          )
          .toList(growable: false),
    );

    final completed = await TerminalCreateSubmitScope.submit(
      context,
      request,
      summary: TerminalSaveSummary(
        operation: widget.title,
        lineCount: activeLines.length,
        details: {
          'Cari': _selectedCustomer!.displayName,
          'Belge': request.documentNo,
          'Miktar': TerminalSaveSummary.quantities([
            for (final l in activeLines)
              (l.quantity, l.selectedProduct?.unitName),
          ]),
        },
      ),
      prepare: () async {
        _draftSaveTimer?.cancel();
        await _saveDraft();
        _submitted = true;
      },
    );
    if (!completed && mounted) {
      setState(() => _submitted = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final hasPendingEntry = _lines.isNotEmpty && !_isBlankLine(_lines.first);
    final useCompactConfiguredInput =
        (mediaQuery.size.width < 260 || mediaQuery.textScaler.scale(1) > 1.2) &&
        (_filledLineIndexes().isNotEmpty || hasPendingEntry);
    final canCollapseHeader =
        _selectedCustomer != null && _filledLineIndexes().isNotEmpty;
    final showCompactHeader = canCollapseHeader && !_isHeaderExpanded;
    final deliverySummary = <String>[
      if (_delivererController.text.trim().isNotEmpty)
        _delivererController.text.trim(),
      if (_receiverController.text.trim().isNotEmpty)
        _receiverController.text.trim(),
    ].join(' -> ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: Form(
        key: _formKey,
        autovalidateMode: createFormAutovalidateMode,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TerminalSheetHeader(
              title: widget.title,
              badges: <Widget>[
                TerminalLineCountBadge(count: _filledLineIndexes().length),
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
                      if (canCollapseHeader) ...<Widget>[
                        TerminalCollapsibleHeaderSummary(
                          icon: Icons.business_outlined,
                          title: _selectedCustomer!.displayLabel,
                          subtitle: deliverySummary,
                          expanded: _isHeaderExpanded,
                          onTap: () => setState(
                            () => _isHeaderExpanded = !_isHeaderExpanded,
                          ),
                        ),
                        const SizedBox(height: 4),
                      ],
                      if (!showCompactHeader) ...<Widget>[
                        TerminalResponsiveLookupRow(
                          field: TextFormField(
                            controller: _customerController,
                            decoration: const InputDecoration(
                              labelText: 'Cari',
                              hintText: 'Cari adi veya kodu',
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                            ),
                            validator: (_) {
                              if (_selectedCustomer == null) {
                                return 'Cari secimi zorunludur.';
                              }

                              return null;
                            },
                          ),
                          action: FilledButton.icon(
                            onPressed: _searchCustomer,
                            icon: const Icon(Icons.search_rounded),
                            label: const Text('Bul'),
                          ),
                        ),
                        const SizedBox(height: 4),
                        _buildDeliveryInfoRow(),
                        if (_filledLineIndexes().isEmpty) ...<Widget>[
                          const SizedBox(height: 4),
                          TerminalSectionToolbar(
                            title: 'Satirlar',
                            actions: const <Widget>[],
                          ),
                        ],
                        const SizedBox(height: 4),
                      ],
                    ],
            ),
            const SizedBox(height: 4),
            Expanded(
              child: CustomScrollView(
                slivers: <Widget>[
                  _buildLazyLineSliver(),
                  const SliverToBoxAdapter(child: SizedBox(height: 8)),
                ],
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
                    label: Text(widget.submitLabel),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeliveryInfoRow() {
    final delivererField = RememberedTextFormField(
      warehouseNo: widget.defaultWarehouseNo,
      field: RememberedFormField.deliverer,
      controller: _delivererController,
      textInputAction: TextInputAction.next,
      decoration: const InputDecoration(
        labelText: 'Teslim Eden',
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
    );
    final receiverField = RememberedTextFormField(
      warehouseNo: widget.defaultWarehouseNo,
      field: RememberedFormField.receiver,
      controller: _receiverController,
      textInputAction: TextInputAction.done,
      decoration: const InputDecoration(
        labelText: 'Teslim Alan',
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260) {
          return Column(
            children: <Widget>[
              delivererField,
              const SizedBox(height: 4),
              receiverField,
            ],
          );
        }

        return Row(
          children: <Widget>[
            Expanded(child: delivererField),
            const SizedBox(width: 8),
            Expanded(child: receiverField),
          ],
        );
      },
    );
  }

  Widget _buildEntryLineCard() {
    if (_lines.isEmpty) {
      return const SizedBox.shrink();
    }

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

  List<_MovementLineDraft> _committedLines() {
    return oldestEntryFirst(<_MovementLineDraft>[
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
        quantityStep: line.quantityStep,
        unitLabel: product.unitName,
        barcode: product.barcode,
        packageLabel: product.unitMultiplier > 1
            ? AppFormatters.quantity(product.unitMultiplier)
            : null,
        priceLabel: _isCompanyReturn
            ? null
            : AppFormatters.currency(product.price),
        warningLabel: product.needsStatusAttention
            ? product.statusWarningLabel
            : null,
        informationLabels: product.sourceInformationLabels,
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
          action: FilledButton.icon(
            onPressed: line.isLookupStatusLoading
                ? null
                : () => _searchProduct(line),
            icon: const Icon(Icons.search_rounded),
            label: const Text('Urun'),
          ),
          trailingAction: IconButton.filledTonal(
            onPressed: line.isLookupStatusLoading
                ? null
                : () => _scanProductWithCamera(line),
            tooltip: 'Kamera ile oku',
            icon: const Icon(Icons.photo_camera_back_rounded),
          ),
        ),
        quantityValidator: (_) {
          if (line.quantity <= 0) {
            return 'Miktar > 0 olmali.';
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
        unitLabel: product.unitName,
        packageLabel: product.unitMultiplier > 1
            ? AppFormatters.quantity(product.unitMultiplier)
            : null,
        priceLabel: _isCompanyReturn
            ? null
            : AppFormatters.currency(product.price),
        barcode: product.barcode,
        highlightOnMount: displayLineNo == 1,
        canDelete: _lines.length > 1,
        onDelete: _lines.length > 1 ? () => _removeLineAt(index) : null,
        onMinimumReached: _lines.length > 1 ? () => _removeLineAt(index) : null,
      );
    }

    return TerminalPdaLineCard(
      title: isFreshEntry ? 'Giris satiri' : 'Satir $displayLineNo',
      subtitle: isFreshEntry ? 'Okutmaya hazir' : null,
      isEntryLine: isFreshEntry,
      leading: Icon(
        isFreshEntry
            ? Icons.qr_code_scanner_rounded
            : Icons.inventory_2_rounded,
        color: Theme.of(context).colorScheme.primary,
      ),
      trailing: !isFreshEntry && _lines.length > 1
          ? TerminalLineDeleteButton(onPressed: () => _removeLineAt(index))
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (isFreshEntry)
            TerminalResponsiveLookupRow(
              field: ProductLookupField(
                controller: line.lookupController,
                focusNode: line.lookupFocusNode,
                enabled: !line.isLookupStatusLoading,
                onSubmit: () => _searchProduct(line),
              ),
              action: FilledButton.icon(
                onPressed: line.isLookupStatusLoading
                    ? null
                    : () => _searchProduct(line),
                icon: const Icon(Icons.search_rounded),
                label: const Text('Urun'),
              ),
              trailingAction: IconButton.filledTonal(
                onPressed: line.isLookupStatusLoading
                    ? null
                    : () => _scanProductWithCamera(line),
                tooltip: 'Kamera ile oku',
                icon: const Icon(Icons.photo_camera_back_rounded),
              ),
            )
          else if (line.selectedProduct != null)
            TerminalPdaInfoGrid(
              minTileWidth: 92,
              items: <TerminalPdaInfo>[
                TerminalPdaInfo(
                  label: 'Urun',
                  value: line.selectedProduct!.stockName,
                ),
                TerminalPdaInfo(
                  label: 'Kod',
                  value: line.selectedProduct!.stockCode,
                ),
                TerminalPdaInfo(
                  label: 'Birim',
                  value: line.selectedProduct!.unitName,
                ),
                if (!_isCompanyReturn)
                  TerminalPdaInfo(
                    label: 'Fiyat',
                    value: AppFormatters.currency(line.selectedProduct!.price),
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
              onMinimumReached: _lines.length > 1
                  ? () => _removeLineAt(index)
                  : null,
              validator: (_) {
                if (line.quantity <= 0) {
                  return 'Miktar > 0 olmali.';
                }

                return null;
              },
            ),
          ],
        ],
      ),
    );
  }

  void _removeLineAt(int index) {
    setState(() {
      _lines[index].dispose();
      _lines.removeAt(index);
      _ensureFreshEntryLine();
    });
    _scheduleDraftSave();
  }

  void _refocusLine(FocusNode focusNode) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        focusNode.requestFocus();
      }
    });
  }
}

class _MovementLineDraft {
  _MovementLineDraft({Map<String, dynamic>? draft, this.onChanged})
    : lookupController = TextEditingController(),
      quantityController = TextEditingController(),
      unitPriceController = TextEditingController(text: '0'),
      unitPointerController = TextEditingController(text: '1'),
      descriptionController = TextEditingController(),
      partyCodeController = TextEditingController(),
      lotNoController = TextEditingController(text: '0'),
      projectCodeController = TextEditingController(),
      customerRcController = TextEditingController(),
      productRcController = TextEditingController() {
    if (draft != null) {
      lookupController.text = draft['lookup']?.toString() ?? '';
      quantityController.text = draft['quantity']?.toString() ?? '';
      quantityStep = productEntryController.readQuantity(
        draft['quantityStep']?.toString() ?? '',
        fallback: 1,
      );
      unitPriceController.text = draft['unitPrice']?.toString() ?? '0';
      unitPointerController.text = draft['unitPointer']?.toString() ?? '1';
      descriptionController.text = draft['description']?.toString() ?? '';
      partyCodeController.text = draft['partyCode']?.toString() ?? '';
      lotNoController.text = draft['lotNo']?.toString() ?? '0';
      projectCodeController.text = draft['projectCode']?.toString() ?? '';
      customerRcController.text = draft['customerRc']?.toString() ?? '';
      productRcController.text = draft['productRc']?.toString() ?? '';
      final productJson = _asJsonMap(draft['selectedProduct']);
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
  final TextEditingController unitPriceController;
  final TextEditingController unitPointerController;
  final TextEditingController descriptionController;
  final TextEditingController partyCodeController;
  final TextEditingController lotNoController;
  final TextEditingController projectCodeController;
  final TextEditingController customerRcController;
  final TextEditingController productRcController;
  final FocusNode lookupFocusNode = FocusNode();
  final VoidCallback? onChanged;

  SearchProductLookupItem? selectedProduct;
  String? lookupStatusMessage;
  bool isLookupStatusLoading = false;
  bool isLookupStatusError = false;
  double quantityStep = 1;
  int barcodeRequestId = 0;

  double get quantity =>
      productEntryController.readQuantity(quantityController.text, fallback: 0);
  double get unitPrice => productEntryController.readQuantity(
    unitPriceController.text,
    fallback: 0,
  );
  int get unitPointer => _readInt(unitPointerController.text, fallback: 1);
  int get lotNo => _readInt(lotNoController.text, fallback: 0);
  bool get hasMeaningfulContent =>
      selectedProduct != null ||
      lookupController.text.trim().isNotEmpty ||
      quantityController.text.trim().isNotEmpty ||
      unitPriceController.text.trim() != '0' ||
      unitPointerController.text.trim() != '1' ||
      descriptionController.text.trim().isNotEmpty ||
      partyCodeController.text.trim().isNotEmpty ||
      (lotNoController.text.trim().isNotEmpty &&
          lotNoController.text.trim() != '0') ||
      projectCodeController.text.trim().isNotEmpty ||
      customerRcController.text.trim().isNotEmpty ||
      productRcController.text.trim().isNotEmpty;

  List<TextEditingController> get _controllers => <TextEditingController>[
    lookupController,
    quantityController,
    unitPriceController,
    unitPointerController,
    descriptionController,
    partyCodeController,
    lotNoController,
    projectCodeController,
    customerRcController,
    productRcController,
  ];

  void applyProduct(
    SearchProductLookupItem product, {
    double initialQuantity = 1,
    double quantityStep = 1,
    bool useProductPrice = true,
  }) {
    selectedProduct = product;
    lookupController.clear();
    this.quantityStep = quantityStep > 0 ? quantityStep : 1;
    if (quantityController.text.trim().isEmpty) {
      quantityController.text = productEntryController.formatQuantity(
        initialQuantity > 0 ? initialQuantity : 1,
      );
    }
    unitPriceController.text = useProductPrice ? product.price.toString() : '0';
  }

  void clear() {
    lookupFocusNode.unfocus();
    lookupController.clear();
    quantityController.clear();
    unitPriceController.text = '0';
    unitPointerController.text = '1';
    descriptionController.clear();
    partyCodeController.clear();
    lotNoController.text = '0';
    projectCodeController.clear();
    customerRcController.clear();
    productRcController.clear();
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

  Map<String, dynamic> toDraftJson() {
    return <String, dynamic>{
      'lookup': lookupController.text,
      'quantity': quantityController.text,
      'quantityStep': quantityStep,
      'unitPrice': unitPriceController.text,
      'unitPointer': unitPointerController.text,
      'description': descriptionController.text,
      'partyCode': partyCodeController.text,
      'lotNo': lotNoController.text,
      'projectCode': projectCodeController.text,
      'customerRc': customerRcController.text,
      'productRc': productRcController.text,
      'selectedProduct': selectedProduct == null
          ? null
          : _productToJson(selectedProduct!),
    };
  }

  void _notifyChanged() {
    onChanged?.call();
  }

  void dispose() {
    lookupFocusNode.dispose();
    lookupController.dispose();
    quantityController.dispose();
    unitPriceController.dispose();
    unitPointerController.dispose();
    descriptionController.dispose();
    partyCodeController.dispose();
    lotNoController.dispose();
    projectCodeController.dispose();
    customerRcController.dispose();
    productRcController.dispose();
  }
}

int _readInt(String value, {required int fallback}) {
  return int.tryParse(value.trim()) ?? fallback;
}

Map<String, dynamic>? _asJsonMap(Object? value) {
  return switch (value) {
    final Map<String, dynamic> map => Map<String, dynamic>.from(map),
    final Map map => map.map((key, item) => MapEntry(key.toString(), item)),
    _ => null,
  };
}

Map<String, dynamic> _customerToJson(CustomerLookupItem customer) {
  return <String, dynamic>{
    'customerCode': customer.customerCode,
    'customerName': customer.customerName,
    'customerTitle': customer.customerTitle,
    'customerDisplayName': customer.customerDisplayName,
    'taxNumber': customer.taxNumber,
    'representativeCode': customer.representativeCode,
    'representativeName': customer.representativeName,
    'invoiceAddressNo': customer.invoiceAddressNo,
    'shippingAddressNo': customer.shippingAddressNo,
    'isLocked': customer.isLocked,
    'isClosed': customer.isClosed,
    'taxIdentityNo': customer.taxIdentityNo,
    'taxOfficeNo': customer.taxOfficeNo,
    'taxOfficeName': customer.taxOfficeName,
    'mainCustomerCode': customer.mainCustomerCode,
    'regionCode': customer.regionCode,
    'groupCode': customer.groupCode,
    'sectorCode': customer.sectorCode,
    'mobilePhone': customer.mobilePhone,
    'email': customer.email,
    'isEInvoiceCustomer': customer.isEInvoiceCustomer,
    'isEDespatchCustomer': customer.isEDespatchCustomer,
    'sameTaxCustomerCount': customer.sameTaxCustomerCount,
    'selectionLabel': customer.selectionLabel,
  };
}

Map<String, dynamic> _productToJson(SearchProductLookupItem product) {
  return <String, dynamic>{
    'warehouseNo': product.warehouseNo,
    'barcode': product.barcode,
    'stockCode': product.stockCode,
    'stockName': product.stockName,
    'price': product.price,
    'priceTypeCode': product.priceTypeCode,
    'unitName': product.unitName,
    'unitMultiplier': product.unitMultiplier,
    'secondaryUnitName': product.secondaryUnitName,
    'secondaryUnitMultiplier': product.secondaryUnitMultiplier,
    'salesBlockCode': product.salesBlockCode,
    'orderBlockCode': product.orderBlockCode,
    'goodsAcceptanceBlockCode': product.goodsAcceptanceBlockCode,
    'isSalesBlocked': product.isSalesBlocked,
    'isOrderBlocked': product.isOrderBlocked,
    'isGoodsAcceptanceBlocked': product.isGoodsAcceptanceBlocked,
    'isPassive': product.isPassive,
    'isDelisted': product.isDelisted,
    'delistReason': product.delistReason,
    'productManagerCode': product.productManagerCode,
  };
}
