import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/data/company_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/data/models/company_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/presentation/company_acceptance_product_rules.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/presentation/widgets/receipt_line_summary.dart';
import 'package:furpa_merkez_terminal/features/order_operations/given_company_orders/data/given_company_orders_repository.dart';
import 'package:furpa_merkez_terminal/features/order_operations/given_company_orders/data/models/given_company_order_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_session.dart';
import 'package:furpa_merkez_terminal/shared/form_memory/remembered_form_values.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_customer_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_product_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_controller.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';
import 'package:furpa_merkez_terminal/shared/utils/client_request_id.dart';
import 'package:furpa_merkez_terminal/shared/utils/create_form_validation.dart';
import 'package:furpa_merkez_terminal/shared/utils/e_despatch_qr_parser.dart';
import 'package:furpa_merkez_terminal/shared/utils/safe_create_retry.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_document_line_order.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_feedback.dart';
import 'package:furpa_merkez_terminal/shared/widgets/barcode_camera_scan_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_create_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_save_summary.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

enum _CompanyAcceptanceCreateStep { document, lines }

const int _documentSerieMaxLength = 20;
const int _shortCodeMaxLength = 25;
const int _descriptionMaxLength = 50;
const int _officialDocumentKindMaxLength = 30;
const int _officialDocumentValueMaxLength = 50;

class CompanyAcceptanceSubmitDecision {
  const CompanyAcceptanceSubmitDecision({
    required this.closeForm,
    required this.allowRetry,
    required this.message,
    this.lockFieldsOnRetry = false,
    this.renewClientRequestId = false,
  });

  final bool closeForm;
  final bool allowRetry;
  final String message;
  final bool lockFieldsOnRetry;
  final bool renewClientRequestId;
}

class CompanyAcceptanceCreateSheet extends StatefulWidget {
  const CompanyAcceptanceCreateSheet({
    super.key,
    required this.repository,
    required this.ordersRepository,
    required this.accessToken,
    required this.defaultWarehouseNo,
    required this.mobileCustomerCatalogRepository,
    required this.mobileProductCatalogRepository,
    this.draft,
    this.draftRepository,
    this.initialMessage,
    this.initialCustomer,
    this.onSubmitRequest,
  });

  final CompanyAcceptancesRepository repository;
  final GivenCompanyOrdersRepository ordersRepository;
  final String accessToken;
  final String defaultWarehouseNo;
  final MobileCustomerCatalogLocalRepository mobileCustomerCatalogRepository;
  final MobileProductCatalogLocalRepository mobileProductCatalogRepository;
  final CreateDraft? draft;
  final CreateDraftRepository? draftRepository;
  final String? initialMessage;
  final CustomerLookupItem? initialCustomer;
  final Future<CompanyAcceptanceSubmitDecision> Function(
    CompanyAcceptanceCreateRequest request,
  )?
  onSubmitRequest;

  @override
  State<CompanyAcceptanceCreateSheet> createState() =>
      _CompanyAcceptanceCreateSheetState();
}

class _CompanyAcceptanceCreateSheetState
    extends State<CompanyAcceptanceCreateSheet>
    with CreateFormValidation {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final List<_AcceptanceLineDraft> _lines = <_AcceptanceLineDraft>[];
  late final TextEditingController _customerController;
  late final TextEditingController _customerCodeController;
  late final TextEditingController _ettnController;
  late final TextEditingController _documentSerieController;
  late final TextEditingController _documentOrderNoController;
  late final TextEditingController _delivererController;
  late final TextEditingController _receiverController;
  late final TextEditingController _descriptionController;
  DateTime _movementDate = DateTime.now();
  DateTime _documentDate = DateTime.now();
  bool _allowOrderOverReceiving = false;
  bool _autoCreateReturnForPartialAcceptance = true;
  bool _isResolvingEDespatch = false;
  String? _lookupError;
  CompanyAcceptanceEDespatchPrefill? _lastEDespatchPrefill;
  _CompanyAcceptanceCreateStep _step = _CompanyAcceptanceCreateStep.document;
  late final CreateDraftSession _draftSession;
  late String _clientRequestId;
  String? _lastAddedProductKey;
  bool _isSubmitting = false;
  bool _isProductLookupBusy = false;
  bool _submissionLocked = false;
  bool _retryWithSnapshot = false;
  ReceiptLineFilter _lineFilter = ReceiptLineFilter.all;
  final TerminalLineAccordionController _accordionController =
      TerminalLineAccordionController();

  @override
  void initState() {
    super.initState();
    _lookupError = widget.initialMessage;
    final payload = widget.draft?.payload ?? const <String, dynamic>{};
    final savedClientRequestId = payload['clientRequestId']?.toString().trim();
    _clientRequestId =
        savedClientRequestId == null || savedClientRequestId.isEmpty
        ? generateClientRequestId()
        : savedClientRequestId;
    _customerController = TextEditingController(
      text: payload['customerText']?.toString() ?? '',
    );
    _customerCodeController = TextEditingController(
      text: payload['customerCode']?.toString() ?? '',
    );
    final initialCustomer = widget.initialCustomer;
    if (_customerCodeController.text.trim().isEmpty &&
        initialCustomer != null) {
      _customerController.text = initialCustomer.lookupTitle;
      _customerCodeController.text = initialCustomer.customerCode.trim();
    }
    _ettnController = TextEditingController(
      text: payload['ettn']?.toString() ?? '',
    );
    final legacyDocumentIdentity = parseCompanyAcceptanceDocumentIdentity(
      payload['documentNo']?.toString() ?? '',
    );
    _documentSerieController = TextEditingController(
      text:
          payload['documentSerie']?.toString() ??
          legacyDocumentIdentity?.serie ??
          '',
    );
    _documentOrderNoController = TextEditingController(
      text:
          payload['documentOrderNo']?.toString() ??
          legacyDocumentIdentity?.orderNo.toString() ??
          '',
    );
    _delivererController = TextEditingController(
      text: payload['deliverer']?.toString() ?? '',
    );
    _receiverController = TextEditingController(
      text: payload['receiver']?.toString() ?? '',
    );
    _descriptionController = TextEditingController(
      text: payload['description']?.toString() ?? '',
    );
    _movementDate =
        DateTime.tryParse(payload['movementDate']?.toString() ?? '') ??
        DateTime.now();
    _documentDate =
        DateTime.tryParse(payload['documentDate']?.toString() ?? '') ??
        DateTime.now();
    _allowOrderOverReceiving =
        payload['allowOrderOverReceiving'] == true ||
        payload['allowOrderOverReceiving']?.toString() == 'true';
    _autoCreateReturnForPartialAcceptance =
        payload.containsKey('autoCreateReturnForPartialAcceptance')
        ? payload['autoCreateReturnForPartialAcceptance'] == true ||
              payload['autoCreateReturnForPartialAcceptance']?.toString() ==
                  'true'
        : true;
    _step =
        widget.initialMessage == null &&
            payload['activeStep']?.toString() == 'lines'
        ? _CompanyAcceptanceCreateStep.lines
        : _CompanyAcceptanceCreateStep.document;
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
      buildTitle: () {
        final customer = _customerController.text.trim();
        return customer.isEmpty
            ? 'Yeni Firma Mal Kabul'
            : 'Mal Kabul - $customer';
      },
    );
    final rawLines = payload['lines'];
    if (rawLines is List) {
      _lines.addAll(
        rawLines
            .map(_acceptanceDraftMap)
            .whereType<Map<String, dynamic>>()
            .map(_createLine),
      );
    }
    _ensureFreshEntryLine();
    _draftSession.listenTo(<TextEditingController>[
      _customerController,
      _customerCodeController,
      _ettnController,
      _documentSerieController,
      _documentOrderNoController,
      _delivererController,
      _receiverController,
      _descriptionController,
    ]);
  }

  @override
  void dispose() {
    _accordionController.dispose();
    _draftSession.dispose();
    _customerController.dispose();
    _customerCodeController.dispose();
    _ettnController.dispose();
    _documentSerieController.dispose();
    _documentOrderNoController.dispose();
    _delivererController.dispose();
    _receiverController.dispose();
    _descriptionController.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  _AcceptanceLineDraft _createLine([Map<String, dynamic>? draft]) {
    return _AcceptanceLineDraft(
      draft: draft,
      onChanged: _draftSession.scheduleSave,
    );
  }

  bool _hasDraftContent() {
    return _customerController.text.trim().isNotEmpty ||
        _customerCodeController.text.trim().isNotEmpty ||
        _ettnController.text.trim().isNotEmpty ||
        _documentSerieController.text.trim().isNotEmpty ||
        _documentOrderNoController.text.trim().isNotEmpty ||
        _delivererController.text.trim().isNotEmpty ||
        _receiverController.text.trim().isNotEmpty ||
        _descriptionController.text.trim().isNotEmpty ||
        _allowOrderOverReceiving ||
        !_autoCreateReturnForPartialAcceptance ||
        _lines.any((line) => line.hasContent);
  }

  Map<String, dynamic> _buildDraftPayload() {
    return <String, dynamic>{
      'clientRequestId': _clientRequestId,
      'customerText': _customerController.text,
      'customerCode': _customerCodeController.text,
      'ettn': _ettnController.text,
      'documentSerie': _documentSerieController.text,
      'documentOrderNo': _documentOrderNoController.text,
      'deliverer': _delivererController.text,
      'receiver': _receiverController.text,
      'description': _descriptionController.text,
      'movementDate': _movementDate.toIso8601String(),
      'documentDate': _documentDate.toIso8601String(),
      'allowOrderOverReceiving': _allowOrderOverReceiving,
      'autoCreateReturnForPartialAcceptance':
          _autoCreateReturnForPartialAcceptance,
      'activeStep': _step.name,
      'lines': _lines
          .where((line) => line.hasContent)
          .map((line) => line.toDraftJson())
          .toList(growable: false),
    };
  }

  Future<void> _pickDate({required bool movementDate}) async {
    final initialDate = movementDate ? _movementDate : _documentDate;
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(DateTime.now().year - 2),
      lastDate: DateTime(DateTime.now().year + 2, 12, 31),
    );

    if (pickedDate == null) {
      return;
    }

    setState(() {
      if (movementDate) {
        _movementDate = pickedDate;
      } else {
        _documentDate = pickedDate;
      }
    });
    _draftSession.scheduleSave();
    _focusFreshEntryLine();
  }

  Future<void> _scanEDespatchQr() async {
    if (!supportsCameraBarcodeScanning) {
      setState(() {
        _lookupError =
            'Bu cihazda kamera ile e-belge QR okutma desteklenmiyor.';
      });
      return;
    }

    final qrValue = await openBarcodeCameraScanner(
      context,
      title: 'E-Belge QR',
      subtitle: 'Tedarikci belgesindeki QR kodu okutun.',
      qrOnly: true,
      initialZoom: 0.2,
    );

    if (qrValue == null || !mounted) {
      return;
    }

    _ettnController.text = qrValue;
    await _resolveEDespatchFromValue(qrValue);
  }

  Future<void> _resolveEDespatchFromInput() async {
    await _resolveEDespatchFromValue(_ettnController.text);
  }

  Future<void> _resolveEDespatchFromValue(String rawValue) async {
    final qrPayload = parseEDespatchQrPayload(rawValue);
    final ettn = qrPayload.ettn;
    if (ettn == null) {
      setState(() {
        _lookupError = 'Gecerli bir ETTN/UUID bulunamadi.';
      });
      return;
    }

    setState(() {
      _ettnController.text = ettn;
      _applyQrPayloadPrefill(qrPayload);
      _isResolvingEDespatch = true;
      _lookupError = null;
    });
    _draftSession.scheduleSave();

    try {
      final prefill = await widget.repository.resolveEDespatchByEttn(
        accessToken: widget.accessToken,
        warehouseNo: widget.defaultWarehouseNo,
        ettn: ettn,
      );

      if (!mounted) {
        return;
      }

      if (!prefill.isFound) {
        final documentLabel = prefill.effectiveDocumentLabel;
        setState(() {
          _ettnController.text = ettn;
          _lastEDespatchPrefill = prefill;
          _isResolvingEDespatch = false;
          _lookupError = qrPayload.hasDocumentPrefill
              ? 'Bu ETTN ile gelen $documentLabel bulunamadi; QR belge bilgileri forma aktarildi.'
              : 'Bu ETTN ile gelen $documentLabel bulunamadi: $ettn';
        });
        _draftSession.scheduleSave();
        return;
      }

      setState(() {
        _ettnController.text = prefill.ettn.trim().isEmpty
            ? ettn
            : prefill.ettn.trim();
        _lastEDespatchPrefill = prefill;
        _applyEDespatchPrefill(prefill);
        _isResolvingEDespatch = false;
        _lookupError = null;
      });
      _draftSession.scheduleSave();

      await _fillCustomerFromQrSenderIfNeeded(qrPayload);

      final documentNo = prefill.effectiveDocumentNumber;
      final documentLabel = prefill.effectiveDocumentLabel;
      _showFeedback(
        documentNo.isEmpty
            ? '$documentLabel bilgileri forma aktarildi.'
            : '$documentNo icin $documentLabel bilgileri forma aktarildi.',
      );
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isResolvingEDespatch = false;
        _lookupError = userFacingErrorMessage(error);
      });
      _draftSession.scheduleSave();

      await _fillCustomerFromQrSenderIfNeeded(qrPayload);
    }
  }

  Future<void> _fillCustomerFromQrSenderIfNeeded(
    EDespatchQrPayload qrPayload,
  ) async {
    if (_customerCodeController.text.trim().isNotEmpty) {
      return;
    }

    final taxNoOrTckn = qrPayload.senderTaxNoOrTckn?.trim() ?? '';
    if (taxNoOrTckn.length < 6) {
      return;
    }

    try {
      final customers = await _searchCustomersWithFallback(taxNoOrTckn);
      if (!mounted ||
          customers.isEmpty ||
          _customerCodeController.text.trim().isNotEmpty) {
        return;
      }

      final selectableCustomers = customers
          .where((item) => !item.isLocked && !item.isClosed)
          .toList(growable: false);
      if (selectableCustomers.isEmpty) {
        return;
      }
      final selectedCustomer =
          _findCustomerByTaxNo(selectableCustomers, taxNoOrTckn) ??
          selectableCustomers.first;
      setState(() {
        _customerController.text = selectedCustomer.lookupTitle;
        _customerCodeController.text = selectedCustomer.customerCode;
      });
      _draftSession.scheduleSave();
    } catch (_) {
      // QR belge bilgileri yine de kullanilabilir; cari arama basarisizsa
      // kullanici cari kodunu manuel girebilir.
    }
  }

  void _applyQrPayloadPrefill(EDespatchQrPayload qrPayload) {
    _applyDocumentIdentityFromCombinedValue(qrPayload.documentNo);

    final issueDate = qrPayload.issueDate;
    if (issueDate != null) {
      _documentDate = _normalizedDate(issueDate);
    }
  }

  void _applyEDespatchPrefill(CompanyAcceptanceEDespatchPrefill prefill) {
    final documentSerie = prefill.documentSerie?.trim() ?? '';
    final documentOrderNo = prefill.documentOrderNo;
    if (documentSerie.isNotEmpty &&
        documentOrderNo != null &&
        documentOrderNo > 0) {
      _documentSerieController.text = documentSerie;
      _documentOrderNoController.text = documentOrderNo.toString();
    }

    final documentDate = prefill.effectiveDocumentDate;
    if (documentDate != null) {
      _documentDate = _normalizedDate(documentDate);
    }

    final suggestedCustomer = _preferredCustomerSuggestion(prefill);
    if (suggestedCustomer != null &&
        suggestedCustomer.customerCode.trim().isNotEmpty) {
      _customerController.text = suggestedCustomer.displayLabel;
      _customerCodeController.text = suggestedCustomer.customerCode.trim();
    } else if (prefill.sender.title.trim().isNotEmpty &&
        _customerController.text.trim().isEmpty) {
      _customerController.text = prefill.sender.title.trim();
    }

    if (_descriptionController.text.trim().isEmpty &&
        prefill.notes.isNotEmpty) {
      _descriptionController.text = _compactEDespatchDescriptionFromNotes(
        prefill.notes,
      );
    }
  }

  void _applyDocumentIdentityFromCombinedValue(String? value) {
    final identity = parseCompanyAcceptanceDocumentIdentity(value ?? '');
    if (identity == null) {
      return;
    }

    _documentSerieController.text = identity.serie;
    _documentOrderNoController.text = identity.orderNo.toString();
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
      customers = await _searchCustomersWithFallback(query);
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
                trailing: item.isLocked || item.isClosed
                    ? const Icon(
                        Icons.block_rounded,
                        semanticLabel: 'Secilemez',
                      )
                    : null,
                enabled: !item.isLocked && !item.isClosed,
                onTap: item.isLocked || item.isClosed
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
      _customerController.text = selected.lookupTitle;
      _customerCodeController.text = selected.customerCode;
      _lookupError = null;
    });
    _draftSession.scheduleSave();
  }

  Future<void> _searchProduct(_AcceptanceLineDraft line) async {
    if (_isProductLookupBusy || _isSubmitting || _submissionLocked) return;
    setState(() => _isProductLookupBusy = true);
    try {
      await TerminalCreateSubmitScope.runLookup(
        context,
        () => _searchProductUnlocked(line),
      );
    } finally {
      if (mounted) setState(() => _isProductLookupBusy = false);
    }
  }

  Future<void> _searchProductUnlocked(_AcceptanceLineDraft line) async {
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

      products = await _searchProductsWithFallback(
        query,
        customerCode: _customerCodeController.text.trim(),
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
                _searchProductsWithFallback(
                  query,
                  customerCode: _customerCodeController.text.trim(),
                  includeDelisted: includeDelisted,
                ),
            itemBuilder: (context, item, onSelect) => TerminalProductLookupTile(
              title: item.displayLabel,
              subtitle:
                  '${item.unitName} | ${AppFormatters.currency(item.price)}',
              informationLabels: companyAcceptanceInformationLabels(item),
              showWarning: companyAcceptanceNeedsAttention(item),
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

    if (_rejectDelistedProduct(line, pickedProduct)) {
      return;
    }

    if (_rejectOperationBlockedProduct(line, pickedProduct)) {
      return;
    }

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
      _applyProductToEntryLine(entryLine, pickedProduct);
      entryLine.lookupController.clear();
      entryLine.setLookupStatus(
        companyAcceptanceWarningLabel(pickedProduct) ??
            'Secildi: ${pickedProduct.stockCode} | ${pickedProduct.stockName}',
      );
      _lookupError = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.lookupFocusNode);
  }

  Future<bool> _tryResolveBarcode(
    _AcceptanceLineDraft line,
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
          operationType: 'receiving',
          companyCode: _customerCodeController.text.trim(),
          isRefund: false,
          screenCode: 'firma-mal-kabulleri',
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
      unawaited(TerminalFeedback.error());
      _refocusLine(line.lookupFocusNode);
      return true;
    }

    if (!mounted || barcodeRequestId != line.barcodeRequestId) {
      return true;
    }

    if (!resolution.isFound) {
      final message = resolution.quickErrorMessage;
      setState(() {
        line.setLookupStatus(message, isError: true);
        _lookupError = null;
      });
      unawaited(TerminalFeedback.error());
      _refocusLine(line.lookupFocusNode);
      return true;
    }

    final product = SearchProductLookupItem.fromBarcodeResolution(resolution);
    if (_rejectDelistedProduct(line, product)) {
      return true;
    }

    if (_rejectOperationBlockedProduct(line, product)) {
      return true;
    }

    if (!resolution.isUsableInOperation) {
      final message = resolution.quickErrorMessage;
      setState(() {
        line.setLookupStatus(message, isError: true);
        _lookupError = null;
      });
      unawaited(TerminalFeedback.error());
      _refocusLine(line.lookupFocusNode);
      return true;
    }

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
      _applyProductToEntryLine(
        entryLine,
        product,
        initialQuantity: addedQuantity,
        quantityStep: addedQuantity,
      );
      entryLine.lookupController.clear();
      entryLine.setLookupStatus(_resolvedBarcodeMessage(resolution));
      _lookupError = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(entryLine.lookupFocusNode);
    if (resolution.quickWarningMessage.isNotEmpty) {
      unawaited(TerminalFeedback.warning());
    } else {
      unawaited(TerminalFeedback.success());
    }
    return true;
  }

  void _applyProductToEntryLine(
    _AcceptanceLineDraft line,
    SearchProductLookupItem product, {
    double initialQuantity = 1,
    double quantityStep = 1,
  }) {
    line.applyProduct(
      product,
      initialQuantity: initialQuantity,
      quantityStep: quantityStep,
      forceZeroAcceptance: _hasZeroAcceptancePolicyForProduct(line, product),
    );
  }

  bool _hasZeroAcceptancePolicyForProduct(
    _AcceptanceLineDraft currentLine,
    SearchProductLookupItem product,
  ) {
    for (final candidate in _lines) {
      if (identical(candidate, currentLine) ||
          !candidate.requiresZeroAcceptance) {
        continue;
      }
      final candidateProduct = candidate.selectedProduct;
      if (candidateProduct != null &&
          productEntryController.isSameProduct(
            firstStockCode: candidateProduct.stockCode,
            firstBarcode: candidateProduct.barcode,
            secondStockCode: product.stockCode,
            secondBarcode: product.barcode,
          )) {
        return true;
      }
    }
    return false;
  }

  String _resolvedBarcodeMessage(BarcodeResolutionResult resolution) {
    final quantity = AppFormatters.quantity(resolution.suggestedQuantity);
    final warning = resolution.quickWarningMessage.trim().isNotEmpty
        ? resolution.quickWarningMessage.trim()
        : resolution.operationDecision.trim();
    late final String resolved;
    if (resolution.isVariableWeightBarcode) {
      resolved =
          'Terazi barkodu | $quantity ${resolution.embeddedQuantityUnit}';
    } else if (resolution.isCaseBarcode) {
      resolved =
          'Koli barkodu | Koli ici $quantity ${resolution.matchedUnitName}';
    } else {
      resolved =
          'Urun barkodu | Miktar $quantity ${resolution.matchedUnitName}';
    }
    return warning.isEmpty ? resolved : '$resolved | $warning';
  }

  Future<void> _scanProductWithCamera(_AcceptanceLineDraft line) async {
    if (!supportsCameraBarcodeScanning) {
      setState(() {
        _lookupError = 'Bu cihazda kamera ile barkod okutma desteklenmiyor.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    final barcode = await openBarcodeCameraScanner(
      context,
      title: 'Mal Kabul Kamerasi',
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
    _draftSession.scheduleSave();

    await _searchProduct(line);
  }

  bool _increasePendingQuantityIfSameProduct(
    _AcceptanceLineDraft line,
    SearchProductLookupItem product, {
    double? addedQuantity,
  }) {
    final selectedProduct = line.selectedProduct;
    if (selectedProduct == null ||
        !_isSameProduct(selectedProduct, product) ||
        selectedProduct.companyAcceptanceUnitPrice !=
            product.companyAcceptanceUnitPrice) {
      return false;
    }

    final increment = addedQuantity ?? 1;
    setState(() {
      line.dispatchQuantityController.text = _formatDraftQuantity(
        line.dispatchQuantity + increment,
      );
      if (line.requiresZeroAcceptance || product.requiresZeroAcceptance) {
        line.enforceZeroAcceptance();
      } else {
        line.acceptedQuantityController.text = _formatDraftQuantity(
          line.acceptedQuantity + increment,
        );
      }
      line.previousDispatchQuantity = line.dispatchQuantity;
      line.quantityStep = increment > 0 ? increment : 1;
      line.lookupController.clear();
      line.setLookupStatus(
        'Aynı ürün okutuldu. +${AppFormatters.quantity(increment)} eklendi.',
      );
      _lookupError = null;
    });
    unawaited(TerminalFeedback.success());
    return true;
  }

  bool _rejectDelistedProduct(
    _AcceptanceLineDraft line,
    SearchProductLookupItem product,
  ) {
    final isUnavailable =
        product.isPassive ||
        product.isDelisted ||
        product.stockName.trimLeft().toUpperCase().startsWith('DLS');
    if (!isUnavailable) {
      return false;
    }

    final reason = product.delistReason.trim();
    setState(() {
      line.setLookupStatus(
        'Bu urun pasif veya DLS durumunda ve listeye eklenemez. '
        'Lutfen yetkililere bildirin.${reason.isEmpty ? '' : ' Aciklama: $reason'}',
        isError: true,
      );
      _lookupError = null;
    });
    unawaited(TerminalFeedback.warning());
    _refocusLine(line.lookupFocusNode);
    return true;
  }

  bool _rejectOperationBlockedProduct(
    _AcceptanceLineDraft line,
    SearchProductLookupItem product,
  ) {
    final reason = companyAcceptanceProductBlockReason(
      product: product,
      warehouseNo: widget.defaultWarehouseNo,
    );
    if (reason == null) {
      return false;
    }
    setState(() {
      line.setLookupStatus(reason, isError: true);
      _lookupError = null;
    });
    unawaited(TerminalFeedback.warning());
    _refocusLine(line.lookupFocusNode);
    return true;
  }

  Future<_AcceptanceLineDraft?> _commitPendingEntryBeforeNextProduct(
    _AcceptanceLineDraft line,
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
    _AcceptanceLineDraft line,
    SearchProductLookupItem product,
  ) async {
    final existingLine = _findDuplicateLine(line);
    final key = _productIdentity(
      barcode: product.barcode,
      stockCode: product.stockCode,
    );
    if (existingLine == null ||
        key == null ||
        !productEntryController.shouldConfirmDuplicateIncrease(
          existingQuantityText: existingLine.acceptedQuantityController.text,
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
    final key = _productIdentity(
      barcode: product.barcode,
      stockCode: product.stockCode,
    );
    if (key != null) {
      _lastAddedProductKey = key;
    }
  }

  bool get _hasPendingEntryLine =>
      _lines.isNotEmpty && !_isBlankLine(_lines.first);

  Future<void> _commitEntryLine(_AcceptanceLineDraft line) async {
    final product = line.selectedProduct;
    if (product == null) {
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (_rejectDelistedProduct(line, product)) {
      return;
    }

    if (_rejectOperationBlockedProduct(line, product)) {
      return;
    }

    if (line.dispatchQuantity <= 0 || line.acceptedQuantity < 0) {
      setState(() {
        line.setLookupStatus(
          'Irsaliye miktari sifirdan buyuk, fiili kabul negatif olmamali.',
          isError: true,
        );
      });
      return;
    }

    if (!await _confirmDuplicateIncrease(line, product)) {
      return;
    }

    var mergedIntoExisting = false;
    setState(() {
      _lineFilter = ReceiptLineFilter.all;
      mergedIntoExisting = _applyProductToLine(line, product);
      _ensureFreshEntryLine();
      _lookupError = null;
    });
    _draftSession.scheduleSave();
    _focusFreshEntryLine();
    _rememberAddedProduct(product);
    unawaited(TerminalFeedback.success());
    if (mergedIntoExisting) {
      _showFeedback(
        'Ürün mevcut satıra eklendi. Miktar artırıldı.',
        tone: TerminalFeedbackTone.success,
      );
    }
  }

  void _cancelPendingEntryLine(_AcceptanceLineDraft line) {
    setState(() {
      line.clear();
      _lookupError = null;
    });
    _draftSession.scheduleSave();
    _refocusLine(line.lookupFocusNode);
  }

  List<_AcceptanceLineDraft> _committedLines() {
    final visibleLines = <_AcceptanceLineDraft>[
      for (var index = 0; index < _lines.length; index++)
        if (index != 0 && !_isBlankLine(_lines[index])) _lines[index],
    ];

    return sourceLinesThenOldestManualEntry(
      visibleLines,
      isSourceLine: (line) => (line.orderGuid ?? '').trim().isNotEmpty,
    );
  }

  bool _applyProductToLine(
    _AcceptanceLineDraft line,
    SearchProductLookupItem product,
  ) {
    final existingLine = _findDuplicateLine(line);

    if (existingLine == null) return false;

    existingLine.dispatchQuantityController.text = _formatQuantity(
      _readDouble(existingLine.dispatchQuantityController.text, fallback: 0) +
          line.dispatchQuantity,
    );
    final requiresZeroAcceptance =
        existingLine.requiresZeroAcceptance ||
        line.requiresZeroAcceptance ||
        product.requiresZeroAcceptance;
    if (requiresZeroAcceptance) {
      if (!existingLine.requiresZeroAcceptance) {
        existingLine.selectedProduct = line.requiresZeroAcceptance
            ? line.selectedProduct
            : product;
      }
      existingLine.enforceZeroAcceptance();
    } else {
      existingLine.acceptedQuantityController.text = _formatQuantity(
        _readDouble(existingLine.acceptedQuantityController.text, fallback: 0) +
            line.acceptedQuantity,
      );
    }
    existingLine.acceptedQuantityManuallyChanged =
        existingLine.requiresZeroAcceptance ||
        !_quantitiesEqual(
          existingLine.acceptedQuantity,
          existingLine.dispatchQuantity,
        );
    existingLine.previousDispatchQuantity = existingLine.dispatchQuantity;
    existingLine.quantityStep = line.quantityStep;

    _recycleMergedLine(line, createReplacement: _createLine);
    return true;
  }

  _AcceptanceLineDraft? _findDuplicateLine(_AcceptanceLineDraft line) {
    if (line.orderGuid != null) return null;
    return productEntryController.findDuplicateLine(
      ProductEntryDuplicateMergePolicy<_AcceptanceLineDraft>(
        currentLine: line,
        targetBarcode: line.selectedProduct?.barcode ?? '',
        targetStockCode: line.stockCodeController.text,
        lines: _lines,
        lineBarcode: (candidate) => candidate.selectedProduct?.barcode ?? '',
        lineStockCode: (candidate) => candidate.stockCodeController.text,
        canMergeLine: (candidate) =>
            productEntryController.sameUnit(
              candidate.selectedProduct?.unitName,
              line.selectedProduct?.unitName,
            ) &&
            candidate.orderGuid == null &&
            candidate.partyCodeController.text.trim() ==
                line.partyCodeController.text.trim() &&
            candidate.lotNoController.text.trim() ==
                line.lotNoController.text.trim() &&
            candidate.descriptionController.text.trim() ==
                line.descriptionController.text.trim() &&
            candidate.projectCodeController.text.trim() ==
                line.projectCodeController.text.trim() &&
            candidate.lastConsumingDateController.text.trim() ==
                line.lastConsumingDateController.text.trim() &&
            candidate.customerRcController.text.trim() ==
                line.customerRcController.text.trim() &&
            candidate.productRcController.text.trim() ==
                line.productRcController.text.trim() &&
            candidate.unitPrice == line.unitPrice &&
            candidate.unitPointer == line.unitPointer,
      ),
    );
  }

  void _recycleMergedLine(
    _AcceptanceLineDraft line, {
    required _AcceptanceLineDraft Function() createReplacement,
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

  bool _isBlankLine(_AcceptanceLineDraft line) {
    return line.selectedProduct == null &&
        line.stockCodeController.text.trim().isEmpty;
  }

  Future<void> _addLinesFromOpenOrders() async {
    final customerCode = _customerCodeController.text.trim();

    if (customerCode.isEmpty) {
      setState(() {
        _lookupError = 'Siparis baglamak icin once cari kodu girilmeli.';
      });
      return;
    }

    final documentIdentityError = _validateDocumentIdentity();
    if (documentIdentityError != null) {
      _showStepError(
        step: _CompanyAcceptanceCreateStep.document,
        message: documentIdentityError,
      );
      return;
    }

    List<CompanyOrderListItem> orders;
    try {
      final today = DateTime.now();
      orders = await widget.ordersRepository.fetchOrders(
        accessToken: widget.accessToken,
        filter: CompanyOrderListFilter(
          startDate: DateTime(today.year, today.month, today.day),
          endDate: DateTime.now().add(const Duration(days: 30)),
          warehouseNo: widget.defaultWarehouseNo,
          customerCode: customerCode,
          onlyOpen: true,
        ),
      );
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

    final selectedOrder = await showModalBottomSheet<CompanyOrderListItem>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        if (orders.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: TerminalEmptyState(message: 'Acik siparis bulunamadi.'),
          );
        }

        return FractionallySizedBox(
          heightFactor: 0.82,
          child: ListView.separated(
            itemCount: orders.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final item = orders[index];
              return ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 2,
                ),
                title: Text(
                  item.documentNoLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${item.customerDisplayName} | Kalan ${AppFormatters.quantity(item.totalRemainingQuantity)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.of(context).pop(item),
              );
            },
          ),
        );
      },
    );

    if (selectedOrder == null) {
      return;
    }

    CompanyOrderDetail detail;
    try {
      detail = await widget.ordersRepository.fetchOrderDetail(
        accessToken: widget.accessToken,
        documentSerie: selectedOrder.documentSerie,
        documentOrderNo: selectedOrder.documentOrderNo,
        warehouseNo: widget.defaultWarehouseNo,
      );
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

    setState(() {
      for (final item in detail.items) {
        if (item.remainingQuantity <= 0) {
          continue;
        }

        _lines.add(
          _AcceptanceLineDraft.fromOrderItem(
            item,
            onChanged: _draftSession.scheduleSave,
          ),
        );
      }
      _ensureFreshEntryLine();
      _lookupError = null;
    });
    _draftSession.scheduleSave();
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    if (_isProductLookupBusy || _isResolvingEDespatch) {
      setState(
        () => _lookupError =
            'Urun veya belge aramasi tamamlandiktan sonra kaydedin.',
      );
      return;
    }
    final form = _formKey.currentState;

    if (form == null || !validateCreateForm(_formKey)) {
      return;
    }

    final customerCode = _customerCodeController.text.trim();
    if (customerCode.isEmpty) {
      _showStepError(
        step: _CompanyAcceptanceCreateStep.document,
        message: 'Cari kodu zorunludur.',
      );
      return;
    }

    if (_isDocumentDateAfterMovementDate()) {
      _showStepError(
        step: _CompanyAcceptanceCreateStep.document,
        message: 'Belge tarihi hareket tarihinden sonra olamaz.',
      );
      return;
    }

    final officialDocumentKind = _officialDocumentKindForRequest();
    final officialDocumentNo = _officialDocumentNoForRequest();
    final officialDocumentDate = _officialDocumentDateForRequest();
    final officialDocumentEttn = _officialDocumentEttnForRequest();
    final headerLengthError = _validateHeaderLengthLimits(
      customerCode: customerCode,
      officialDocumentKind: officialDocumentKind,
      officialDocumentNo: officialDocumentNo,
      officialDocumentEttn: officialDocumentEttn,
    );
    if (headerLengthError != null) {
      _showStepError(
        step: _CompanyAcceptanceCreateStep.document,
        message: headerLengthError,
      );
      return;
    }

    if (_hasPendingEntryLine) {
      _showStepError(
        step: _CompanyAcceptanceCreateStep.lines,
        message: 'Secilen urunu once Ekle ile listeye alin.',
      );
      return;
    }

    final activeLines = _committedLines();

    if (activeLines.isEmpty) {
      _showStepError(
        step: _CompanyAcceptanceCreateStep.lines,
        message: 'En az bir urun satiri ekleyin.',
      );
      return;
    }

    final usedOrderGuids = <String>{};
    void failLine(_AcceptanceLineDraft line, String message) {
      _lineFilter = ReceiptLineFilter.all;
      _accordionController.expand(ObjectKey(line));
      _showStepError(
        step: _CompanyAcceptanceCreateStep.lines,
        message: message,
      );
    }

    for (var index = 0; index < activeLines.length; index += 1) {
      final line = activeLines[index];
      if (line.stockCodeController.text.trim().isEmpty) {
        failLine(line, '${index + 1}. satir icin urun secin.');
        return;
      }

      if (line.dispatchQuantity <= 0) {
        failLine(
          line,
          '${index + 1}. satir icin irsaliye miktari sifirdan buyuk olmali.',
        );
        return;
      }

      if (line.dispatchQuantity > terminalCreateMaximumQuantity) {
        failLine(
          line,
          '${index + 1}. satir icin irsaliye miktari en fazla ${terminalCreateMaximumQuantity.toInt()} olabilir.',
        );
        return;
      }

      if (line.acceptedQuantity < 0) {
        failLine(
          line,
          '${index + 1}. satir icin fiili kabul miktari negatif olamaz.',
        );
        return;
      }

      if (line.acceptedQuantity > terminalCreateMaximumQuantity) {
        failLine(
          line,
          '${index + 1}. satir icin fiili kabul miktari en fazla ${terminalCreateMaximumQuantity.toInt()} olabilir.',
        );
        return;
      }

      if (line.acceptedQuantity > line.dispatchQuantity) {
        failLine(
          line,
          '${index + 1}. satirda fiili kabul irsaliye miktarini gecemez.',
        );
        return;
      }

      if (line.requiresZeroAcceptance && line.acceptedQuantity != 0) {
        failLine(
          line,
          '${index + 1}. satir depo urunudur; fiili kabul miktari 0 olmalidir.',
        );
        return;
      }

      if (line.unitPointer <= 0 || line.unitPointer > 255) {
        failLine(line, '${index + 1}. satir icin unitPointer 1-255 olmali.');
        return;
      }

      if (line.lotNo < 0) {
        failLine(line, '${index + 1}. satir icin lot no negatif olamaz.');
        return;
      }

      final lineLengthError = _validateLineLengthLimits(line, index);
      if (lineLengthError != null) {
        failLine(line, lineLengthError);
        return;
      }

      final orderGuid = line.orderGuid?.trim() ?? '';
      if (orderGuid.isNotEmpty && !usedOrderGuids.add(orderGuid)) {
        failLine(
          line,
          '${index + 1}. satirda ayni siparis satiri tekrar kullanilamaz.',
        );
        return;
      }
    }

    final request = CompanyAcceptanceCreateRequest(
      customerCode: customerCode,
      movementDate: _movementDate,
      documentDate: _documentDate,
      documentSerie: _documentSerieController.text.trim(),
      documentOrderNo: int.parse(_documentOrderNoController.text.trim()),
      clientRequestId: _clientRequestId,
      officialDocumentKind: officialDocumentKind,
      officialDocumentNo: officialDocumentNo,
      officialDocumentDate: officialDocumentDate,
      officialDocumentEttn: officialDocumentEttn,
      deliverer: _delivererController.text.trim(),
      receiver: _receiverController.text.trim(),
      description: _descriptionController.text.trim(),
      allowOrderOverReceiving: _allowOrderOverReceiving,
      autoCreateReturnForPartialAcceptance:
          _effectiveAutoCreateReturnForPartialAcceptance,
      lines: activeLines
          .map(
            (line) => CompanyAcceptanceCreateLine(
              stockCode: line.stockCodeController.text.trim(),
              dispatchQuantity: line.dispatchQuantity,
              acceptedQuantity: line.acceptedQuantity,
              unitPrice: line.unitPrice,
              unitPointer: 1,
              lastConsumingDate: line.lastConsumingDate,
              orderGuid: line.orderGuid,
              description: _trimForApi(
                line.descriptionController.text,
                _descriptionMaxLength,
              ),
              partyCode: _trimForApi(
                line.partyCodeController.text,
                _shortCodeMaxLength,
              ),
              lotNo: line.lotNo,
              projectCode: _trimForApi(
                line.projectCodeController.text,
                _shortCodeMaxLength,
              ),
              customerResponsibilityCenter: _trimForApi(
                line.customerRcController.text,
                _shortCodeMaxLength,
              ),
              productResponsibilityCenter: _trimForApi(
                line.productRcController.text,
                _shortCodeMaxLength,
              ),
            ),
          )
          .toList(growable: false),
    );

    if (!_retryWithSnapshot) {
      final summary = TerminalSaveSummary.receiving(
        customer: _customerController.text.trim().isEmpty
            ? customerCode
            : _customerController.text.trim(),
        document: '${request.documentSerie}.${request.documentOrderNo}',
        lines: [
          for (final l in activeLines)
            (
              dispatch: l.dispatchQuantity,
              accepted: l.acceptedQuantity,
              unit: l.selectedProduct?.unitName,
            ),
        ],
      );
      if (!await summary.confirm(context) || !mounted) return;
    }
    final onSubmitRequest = widget.onSubmitRequest;
    if (onSubmitRequest == null) {
      await _draftSession.complete();
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(request);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _submissionLocked = false;
      _retryWithSnapshot = false;
      _lookupError = null;
    });
    try {
      await _draftSession.complete();
      if (!mounted) return;
      final decision = await onSubmitRequest(request);
      if (!mounted) {
        return;
      }
      if (decision.closeForm) {
        _draftSession.markSubmittedWithoutFlush();
        if (mounted) {
          Navigator.of(context).pop(request);
        }
        return;
      }

      _draftSession.resumeAfterFailedSubmit();
      setState(() {
        _isSubmitting = false;
        if (decision.renewClientRequestId) {
          _clientRequestId = generateClientRequestId();
        }
        _retryWithSnapshot = decision.allowRetry && decision.lockFieldsOnRetry;
        _submissionLocked = !decision.allowRetry || _retryWithSnapshot;
        _lookupError = decision.message;
      });
      if (decision.renewClientRequestId) {
        _draftSession.scheduleSave();
      }
    } catch (error) {
      _draftSession.resumeAfterFailedSubmit();
      if (!mounted) {
        return;
      }
      setState(() {
        _isSubmitting = false;
        _submissionLocked = false;
        _lookupError = error is ApiException
            ? safeCreateRetryErrorMessage(error)
            : userFacingErrorMessage(error);
      });
    }
  }

  String? _validateHeaderLengthLimits({
    required String customerCode,
    required String? officialDocumentKind,
    required String? officialDocumentNo,
    required String? officialDocumentEttn,
  }) {
    return _maxLengthError(
          label: 'Cari kodu',
          value: customerCode,
          maxLength: _shortCodeMaxLength,
        ) ??
        _maxLengthError(
          label: 'Teslim eden',
          value: _delivererController.text,
          maxLength: _shortCodeMaxLength,
        ) ??
        _maxLengthError(
          label: 'Teslim alan',
          value: _receiverController.text,
          maxLength: _shortCodeMaxLength,
        ) ??
        _maxLengthError(
          label: 'Aciklama',
          value: _descriptionController.text,
          maxLength: _descriptionMaxLength,
        ) ??
        _maxLengthError(
          label: 'Resmi belge tipi',
          value: officialDocumentKind ?? '',
          maxLength: _officialDocumentKindMaxLength,
        ) ??
        _maxLengthError(
          label: 'Resmi belge no',
          value: officialDocumentNo ?? '',
          maxLength: _officialDocumentValueMaxLength,
        ) ??
        _maxLengthError(
          label: 'ETTN / UUID',
          value: officialDocumentEttn ?? '',
          maxLength: _officialDocumentValueMaxLength,
        );
  }

  String? _validateDocumentIdentity() {
    return _validateDocumentSerie() ?? _validateDocumentOrderNo();
  }

  String? _validateDocumentSerie() {
    final serie = _documentSerieController.text.trim();
    if (serie.isEmpty) {
      return 'Evrak serisi zorunludur.';
    }
    if (serie.length > _documentSerieMaxLength ||
        !RegExp(r'^[A-Za-z0-9]+$').hasMatch(serie)) {
      return 'Evrak serisi en fazla $_documentSerieMaxLength harf veya rakam olmali.';
    }

    return null;
  }

  String? _validateDocumentOrderNo() {
    final orderNo = int.tryParse(_documentOrderNoController.text.trim());
    if (orderNo == null || orderNo <= 0) {
      return 'Evrak sirasi 1 veya daha buyuk bir sayi olmali.';
    }
    return null;
  }

  String? _validateLineLengthLimits(_AcceptanceLineDraft line, int index) {
    final lineLabel = '${index + 1}. satir';
    return _maxLengthError(
      label: '$lineLabel stok kodu',
      value: line.stockCodeController.text,
      maxLength: _shortCodeMaxLength,
    );
  }

  String? _officialDocumentKindForRequest() {
    final prefill = _lastEDespatchPrefill;
    if (prefill == null || !prefill.isFound) {
      return null;
    }

    final kind = prefill.sourceDocumentKind.trim();
    return kind.isEmpty || kind == 'auto' ? null : kind;
  }

  String? _officialDocumentNoForRequest() {
    final prefill = _lastEDespatchPrefill;
    if (prefill == null || !prefill.isFound) {
      return null;
    }

    final documentNo = prefill.effectiveDocumentNumber.trim();
    return documentNo.isEmpty ? null : documentNo;
  }

  DateTime? _officialDocumentDateForRequest() {
    final prefill = _lastEDespatchPrefill;
    if (prefill == null || !prefill.isFound) {
      return null;
    }

    return prefill.effectiveDocumentDate;
  }

  String? _officialDocumentEttnForRequest() {
    final prefill = _lastEDespatchPrefill;
    if (prefill == null || !prefill.isFound) {
      return null;
    }

    final ettn = prefill.ettn.trim();
    return ettn.isEmpty ? _ettnController.text.trim() : ettn;
  }

  Future<List<CustomerLookupItem>> _searchCustomersWithFallback(
    String query,
  ) async {
    try {
      return await widget.repository.searchCustomers(
        accessToken: widget.accessToken,
        query: query,
      );
    } on ApiException {
      final catalogItems = await widget.mobileCustomerCatalogRepository
          .searchCustomers(query: query);
      if (catalogItems.isNotEmpty) {
        return catalogItems
            .map((item) => item.toCustomerLookupItem())
            .toList(growable: false);
      }
      rethrow;
    }
  }

  Future<List<SearchProductLookupItem>> _searchProductsWithFallback(
    String query, {
    String? customerCode,
    bool includeDelisted = true,
  }) async {
    final normalizedCustomerCode = customerCode?.trim();
    try {
      return await widget.repository.searchProducts(
        accessToken: widget.accessToken,
        warehouseNo: widget.defaultWarehouseNo,
        query: query,
        includeDelisted: includeDelisted,
        customerCode:
            normalizedCustomerCode == null || normalizedCustomerCode.isEmpty
            ? null
            : normalizedCustomerCode,
      );
    } on ApiException {
      if (normalizedCustomerCode != null && normalizedCustomerCode.isNotEmpty) {
        rethrow;
      }
      final catalogItems = await widget.mobileProductCatalogRepository
          .searchProducts(warehouseNo: widget.defaultWarehouseNo, query: query);
      if (catalogItems.isNotEmpty) {
        return catalogItems
            .map((item) => item.toSearchProductLookupItem())
            .where((item) => includeDelisted || !item.needsStatusAttention)
            .toList(growable: false);
      }
      rethrow;
    }
  }

  void _goToLinesStep() {
    if (!_validateDocumentStep()) {
      return;
    }

    setState(() {
      _step = _CompanyAcceptanceCreateStep.lines;
      _lookupError = null;
    });
    _draftSession.scheduleSave();
    _focusFreshEntryLine();
  }

  void _goToDocumentStep() {
    setState(() {
      _step = _CompanyAcceptanceCreateStep.document;
      _lookupError = null;
    });
    _draftSession.scheduleSave();
  }

  bool _validateDocumentStep() {
    final form = _formKey.currentState;
    if (form != null && !validateCreateForm(_formKey)) {
      return false;
    }

    final customerCode = _customerCodeController.text.trim();
    if (customerCode.isEmpty) {
      setState(() {
        _step = _CompanyAcceptanceCreateStep.document;
        _lookupError = 'Cari kodu zorunludur.';
      });
      return false;
    }

    if (_isDocumentDateAfterMovementDate()) {
      setState(() {
        _step = _CompanyAcceptanceCreateStep.document;
        _lookupError = 'Belge tarihi hareket tarihinden sonra olamaz.';
      });
      return false;
    }

    return true;
  }

  bool _isDocumentDateAfterMovementDate() {
    return _normalizedDate(
      _documentDate,
    ).isAfter(_normalizedDate(_movementDate));
  }

  void _showStepError({
    required _CompanyAcceptanceCreateStep step,
    required String message,
  }) {
    setState(() {
      _step = step;
      _lookupError = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDocumentStep = _step == _CompanyAcceptanceCreateStep.document;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;

    return PopScope(
      canPop: !_isSubmitting,
      child: Column(
        children: [
          Expanded(
            child: Stack(
              children: <Widget>[
                AbsorbPointer(
                  absorbing: _isSubmitting || _submissionLocked,
                  child: ExcludeFocus(
                    excluding: _isSubmitting || _submissionLocked,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                      child: Form(
                        key: _formKey,
                        autovalidateMode: createFormAutovalidateMode,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            TerminalSheetHeader(
                              title: 'Yeni Firma Mal Kabul',
                              badges: <Widget>[
                                TerminalLineCountBadge(
                                  count: _filledLineIndexes().length,
                                ),
                              ],
                              padding: EdgeInsets.zero,
                            ),
                            if (!keyboardVisible) ...<Widget>[
                              const SizedBox(height: 4),
                              _buildStepSelector(),
                              const SizedBox(height: 5),
                            ] else
                              const SizedBox(height: 2),
                            Expanded(
                              key: const ValueKey<String>(
                                'company-acceptance-step-body',
                              ),
                              child: isDocumentStep
                                  ? _buildDocumentStep()
                                  : _buildLinesStep(),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (_isSubmitting)
                  const Positioned.fill(
                    child: ColoredBox(
                      color: Color(0x99FFFFFF),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            CircularProgressIndicator(),
                            SizedBox(height: 12),
                            Text('Kaydediliyor, sonuc kontrol ediliyor...'),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_submissionLocked && !_isSubmitting)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back_rounded),
                        label: const Text('Listeye Don'),
                      ),
                    ),
                    if (_retryWithSnapshot) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _submit,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Tekrar Dene'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStepSelector() {
    return SizedBox(
      height: 36,
      child: Align(
        alignment: Alignment.centerLeft,
        child: SegmentedButton<_CompanyAcceptanceCreateStep>(
          showSelectedIcon: false,
          selected: <_CompanyAcceptanceCreateStep>{_step},
          style: const ButtonStyle(
            minimumSize: WidgetStatePropertyAll(Size(0, 34)),
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 8),
            ),
            visualDensity: VisualDensity(horizontal: -3, vertical: -3),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          segments: const <ButtonSegment<_CompanyAcceptanceCreateStep>>[
            ButtonSegment<_CompanyAcceptanceCreateStep>(
              value: _CompanyAcceptanceCreateStep.document,
              icon: Icon(Icons.assignment_outlined, size: 18),
              label: Text('Belge'),
            ),
            ButtonSegment<_CompanyAcceptanceCreateStep>(
              value: _CompanyAcceptanceCreateStep.lines,
              icon: Icon(Icons.playlist_add_check_rounded, size: 18),
              label: Text('Kalemler'),
            ),
          ],
          onSelectionChanged: (selection) {
            final nextStep = selection.first;
            if (nextStep == _CompanyAcceptanceCreateStep.lines) {
              _goToLinesStep();
              return;
            }

            _goToDocumentStep();
          },
        ),
      ),
    );
  }

  Widget _buildDocumentStep() {
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_lookupError != null) ...<Widget>[
            TerminalMessageBlock.error(message: _lookupError!),
            const SizedBox(height: 6),
          ],
          _buildEDespatchLookupRow(),
          if (_lastEDespatchPrefill != null) ...<Widget>[
            const SizedBox(height: 4),
            TerminalMessageBlock.info(
              message: _eDespatchSummaryMessage(_lastEDespatchPrefill!),
            ),
          ],
          const SizedBox(height: 4),
          _buildCustomerLookupRow(),
          const SizedBox(height: 4),
          _buildCustomerCodeField(),
          const SizedBox(height: 4),
          _buildDocumentDetailsSection(),
          const SizedBox(height: 8),
          _buildDocumentStepActions(),
        ],
      ),
    );
  }

  Widget _buildLinesStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: TerminalCreateLineArea(
            hasPendingEntry: _hasPendingEntryLine,
            dock: TerminalCreateInputDock(
              padding: const EdgeInsets.only(bottom: 8),
              compactChild: _buildEntryLineCard(),
              status: _lookupError == null
                  ? null
                  : Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: TerminalMessageBlock.error(message: _lookupError!),
                    ),
              children: <Widget>[
                _buildLineStepSummary(),
                const SizedBox(height: 4),
              ],
            ),
            list: CustomScrollView(slivers: <Widget>[_buildLazyLineSliver()]),
          ),
        ),
        const SizedBox(height: 4),
        if (!_hasPendingEntryLine) _buildLineStepActions(),
      ],
    );
  }

  Widget _buildCustomerCodeField() {
    return TextFormField(
      controller: _customerCodeController,
      maxLength: _shortCodeMaxLength,
      maxLengthEnforcement: MaxLengthEnforcement.none,
      decoration: const InputDecoration(
        labelText: 'Cari Kodu*',
        hintText: 'Internet yoksa elle girin',
        counterText: '',
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      onChanged: (_) {
        setState(() {});
        _draftSession.scheduleSave();
      },
      validator: (value) {
        if ((value ?? '').trim().isEmpty) {
          return 'Cari kodu zorunlu';
        }

        return _maxLengthError(
          label: 'Cari kodu',
          value: value ?? '',
          maxLength: _shortCodeMaxLength,
        );
      },
    );
  }

  Widget _buildDocumentStepActions() {
    final cancelButton = OutlinedButton(
      onPressed: () => Navigator.of(context).pop(),
      child: const Text('Vazgec'),
    );

    final nextButton = FilledButton.icon(
      onPressed: _goToLinesStep,
      icon: const Icon(Icons.arrow_forward_rounded),
      label: const Text('Kalemlere Gec'),
    );

    return TerminalFormActionRow(cancel: cancelButton, submit: nextButton);
  }

  Widget _buildLineStepActions() {
    final documentButton = OutlinedButton.icon(
      onPressed: _goToDocumentStep,
      icon: const Icon(Icons.assignment_outlined),
      label: const Text('Belge'),
    );

    final submitButton = FilledButton.icon(
      onPressed:
          _isSubmitting ||
              _submissionLocked ||
              _isProductLookupBusy ||
              _isResolvingEDespatch
          ? null
          : _submit,
      icon: const Icon(Icons.save_alt_rounded),
      label: const Text('Kaydet'),
    );

    return TerminalFormActionRow(cancel: documentButton, submit: submitButton);
  }

  ReceiptLineInfo _lineInfo(int index) {
    final line = _lines[index];
    return (
      dispatch: line.dispatchQuantity,
      accepted: line.acceptedQuantity,
      unit: line.selectedProduct?.unitName ?? '',
      warehouse:
          line.forceZeroAcceptance ||
          companyAcceptanceIsWarehouseProduct(line.selectedProduct),
    );
  }

  Widget _buildLineStepSummary() {
    final customerText = _customerController.text.trim();
    final customerCode = _customerCodeController.text.trim();
    final documentSerie = _documentSerieController.text.trim();
    final documentOrderNo = _documentOrderNoController.text.trim();
    final title = customerText.isNotEmpty
        ? customerText
        : customerCode.isNotEmpty
        ? customerCode
        : 'Cari secilmedi';
    final orderButton = IconButton.outlined(
      visualDensity: VisualDensity.compact,
      tooltip: 'Siparis bagla',
      onPressed: _customerCodeController.text.trim().isEmpty
          ? null
          : _addLinesFromOpenOrders,
      icon: const Icon(Icons.link_rounded),
    );
    final documentButton = IconButton.outlined(
      visualDensity: VisualDensity.compact,
      tooltip: 'Belge bilgileri',
      onPressed: _goToDocumentStep,
      icon: const Icon(Icons.edit_note_rounded),
    );

    return ReceiptLineSummary(
      customer: title,
      document: documentSerie.isNotEmpty && documentOrderNo.isNotEmpty
          ? '$documentSerie.$documentOrderNo'
          : '',
      lines: _filledLineIndexes().map(_lineInfo),
      filter: _lineFilter,
      onFilter: (value) {
        _accordionController.collapse();
        setState(() => _lineFilter = value);
      },
      actions: [orderButton, documentButton],
    );
  }

  bool get _hasZeroAcceptanceOnlyLine =>
      _lines.any((line) => line.requiresZeroAcceptance);

  bool get _effectiveAutoCreateReturnForPartialAcceptance =>
      _autoCreateReturnForPartialAcceptance || _hasZeroAcceptanceOnlyLine;

  Widget _buildEntryLineCard() {
    return _buildLineCard(0);
  }

  Widget _buildLazyLineSliver() {
    if (_lineFilter == ReceiptLineFilter.all) return _lineList(null);
    return ValueListenableBuilder<Object?>(
      valueListenable: _accordionController,
      builder: (_, expanded, _) => _lineList(expanded),
    );
  }

  Widget _lineList(Object? expanded) {
    final all = _filledLineIndexes();
    final positions = {for (final (i, index) in all.indexed) index: i + 1};
    final indexes = _lineFilter == ReceiptLineFilter.all
        ? all
        : all
              .where(
                (index) =>
                    expanded == ObjectKey(_lines[index]) ||
                    _lineFilter.matches(_lineInfo(index)),
              )
              .toList();
    if (indexes.isEmpty && _lineFilter != ReceiptLineFilter.all) {
      return SliverToBoxAdapter(
        child: TextButton(
          onPressed: () => setState(() => _lineFilter = ReceiptLineFilter.all),
          child: const Text('Tüm kalemleri göster'),
        ),
      );
    }
    if (indexes.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return TerminalSearchableLineSliver<int>(
      key: ValueKey(_lineFilter),
      items: indexes,
      accordionController: _accordionController,
      searchText: (index) {
        final line = _lines[index];
        final product = line.selectedProduct;
        return '${product?.stockName ?? ''} ${product?.stockCode ?? ''} '
            '${product?.barcode ?? ''} ${line.stockCodeController.text}';
      },
      itemBuilder: (context, index) =>
          _buildLineCard(index, displayLineNo: positions[index]!),
    );
  }

  List<int> _filledLineIndexes() {
    return <int>[
      for (var index = 0; index < _lines.length; index++)
        if (index != 0 && !_isBlankLine(_lines[index])) index,
    ];
  }

  Widget _buildLineCard(int index, {int displayLineNo = 0}) {
    final line = _lines[index];
    final isEntrySlot = index == 0;
    final isFreshEntry = isEntrySlot && _isBlankLine(line);
    final isPendingEntry = isEntrySlot && !_isBlankLine(line);
    final selectedProduct = line.selectedProduct;

    if (isPendingEntry && selectedProduct != null) {
      return ProductDraftEntryPanel(
        stockCode: selectedProduct.stockCode,
        stockName: selectedProduct.stockName,
        quantityController: line.dispatchQuantityController,
        title: 'Secilen urun',
        quantityLabel: 'Irs. Miktar*',
        quantityStep: line.quantityStep,
        unitLabel: selectedProduct.unitName,
        barcode: selectedProduct.barcode,
        packageLabel: selectedProduct.unitMultiplier > 1
            ? AppFormatters.quantity(selectedProduct.unitMultiplier)
            : null,
        warningLabel: companyAcceptanceWarningLabel(selectedProduct),
        informationLabels: companyAcceptanceInformationLabels(selectedProduct),
        onConfirm: () => _commitEntryLine(line),
        onCancel: () => _cancelPendingEntryLine(line),
        scanRow: _buildProductLookupRow(line),
        quantityValidator: (_) {
          if (line.dispatchQuantity <= 0) {
            return 'Miktar > 0';
          }
          return null;
        },
        onQuantityChanged: (_) => _handleDispatchQuantityChanged(line),
        secondaryQuantityController: line.acceptedQuantityController,
        secondaryQuantityLabel: 'Fiili Miktar*',
        secondaryQuantityStep: line.quantityStep,
        secondaryMaximumQuantity: line.dispatchQuantity,
        secondaryQuantityEnabled: !line.requiresZeroAcceptance,
        onSecondaryQuantityChanged: (_) => _handleAcceptedQuantityChanged(line),
        secondaryQuantityValidator: (_) {
          if (line.acceptedQuantity < 0) {
            return 'Negatif olamaz';
          }
          if (line.acceptedQuantity > line.dispatchQuantity) {
            return 'Irsaliyeyi gecemez';
          }
          return null;
        },
      );
    }

    if (!isFreshEntry) {
      return TerminalDualQuantityProductLineCard(
        key: ObjectKey(line),
        lineNo: displayLineNo,
        stockCode: line.stockCodeController.text.trim(),
        stockName:
            line.selectedProduct?.stockName ??
            line.lookupController.text.trim(),
        unitLabel: line.selectedProduct?.unitName,
        packageLabel:
            line.selectedProduct != null &&
                line.selectedProduct!.unitMultiplier > 1
            ? AppFormatters.quantity(line.selectedProduct!.unitMultiplier)
            : null,
        barcode: line.selectedProduct?.barcode,
        statusBadge: (line.orderGuid ?? '').isNotEmpty
            ? const TerminalBadge(label: 'Siparisli')
            : null,
        highlightOnMount: displayLineNo == 1,
        canDelete: _lines.length > 1,
        onDelete: () => _removeLineAt(index),
        primaryQuantityController: line.dispatchQuantityController,
        secondaryQuantityController: line.acceptedQuantityController,
        primaryQuantity: _buildDispatchQuantityField(line),
        secondaryQuantity: _buildAcceptedQuantityField(line),
        footerBanner: line.returnQuantity > 0
            ? TerminalMessageBlock.info(
                message: line.requiresZeroAcceptance
                    ? 'Depo urunu: irsaliye miktarinin tamami (${AppFormatters.quantity(line.returnQuantity)}) firma iadesi olur. Iade e-irsaliyesi manuel gonderilir.'
                    : 'Iade farki ${AppFormatters.quantity(line.returnQuantity)}. ${_effectiveAutoCreateReturnForPartialAcceptance ? 'Firma iadesi olusur, e-irsaliye manuel gonderilir.' : 'Otomatik iade kapali; fark manuel iade bekler.'}',
              )
            : null,
      );
    }

    return TerminalPdaLineCard(
      title: 'Giris satiri',
      isEntryLine: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _buildProductLookupRow(line),
          if (line.lookupStatusMessage != null) ...<Widget>[
            const SizedBox(height: 6),
            if (line.isLookupStatusLoading)
              TerminalMessageBlock.loading(message: line.lookupStatusMessage!)
            else if (line.isLookupStatusError)
              TerminalMessageBlock.error(message: line.lookupStatusMessage!)
            else
              TerminalMessageBlock.info(message: line.lookupStatusMessage!),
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
    _draftSession.scheduleSave();
  }

  void _handleDispatchQuantityChanged(_AcceptanceLineDraft line) {
    if (line.requiresZeroAcceptance) {
      line.acceptedQuantityController.text = '0';
      line.acceptedQuantityManuallyChanged = true;
      line.previousDispatchQuantity = line.dispatchQuantity;
      _draftSession.scheduleSave();
      setState(() {});
      return;
    }

    final shouldSyncAccepted =
        !line.acceptedQuantityManuallyChanged ||
        line.acceptedQuantityController.text.trim().isEmpty ||
        _quantitiesEqual(line.acceptedQuantity, line.previousDispatchQuantity);

    final dispatchQuantity = line.dispatchQuantity;
    if (shouldSyncAccepted) {
      line.acceptedQuantityController.text = _formatQuantity(dispatchQuantity);
      line.acceptedQuantityController.selection = TextSelection.collapsed(
        offset: line.acceptedQuantityController.text.length,
      );
      line.acceptedQuantityManuallyChanged = false;
    }
    line.previousDispatchQuantity = dispatchQuantity;
    _draftSession.scheduleSave();
    setState(() {});
  }

  void _handleAcceptedQuantityChanged(_AcceptanceLineDraft line) {
    line.acceptedQuantityManuallyChanged = !_quantitiesEqual(
      line.acceptedQuantity,
      line.dispatchQuantity,
    );
    _draftSession.scheduleSave();
    setState(() {});
  }

  Widget _buildDocumentDetailsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: <Widget>[
            TerminalFilterButton(
              label: 'Hareket Tarihi',
              value: AppFormatters.date(_movementDate),
              onPressed: () => _pickDate(movementDate: true),
            ),
            TerminalFilterButton(
              label: 'Belge Tarihi',
              value: AppFormatters.date(_documentDate),
              onPressed: () => _pickDate(movementDate: false),
            ),
          ],
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final maxWidth = constraints.maxWidth;
            final twoColumn = maxWidth >= 300;
            final halfWidth = twoColumn ? (maxWidth - 8) / 2 : maxWidth;

            return Wrap(
              spacing: 8,
              runSpacing: 6,
              children: <Widget>[
                SizedBox(
                  width: halfWidth,
                  child: TextFormField(
                    controller: _documentSerieController,
                    maxLength: _documentSerieMaxLength,
                    maxLengthEnforcement: MaxLengthEnforcement.none,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Evrak Serisi*',
                      hintText: 'Orn. ST12026',
                      counterText: '',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    validator: (_) => _validateDocumentSerie(),
                  ),
                ),
                SizedBox(
                  width: halfWidth,
                  child: TextFormField(
                    controller: _documentOrderNoController,
                    keyboardType: TextInputType.number,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.digitsOnly,
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Evrak Sirasi*',
                      hintText: 'Orn. 2395',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    validator: (_) => _validateDocumentOrderNo(),
                  ),
                ),
                SizedBox(
                  width: halfWidth,
                  child: RememberedTextFormField(
                    warehouseNo: widget.defaultWarehouseNo,
                    field: RememberedFormField.deliverer,
                    controller: _delivererController,
                    maxLength: _shortCodeMaxLength,
                    maxLengthEnforcement: MaxLengthEnforcement.none,
                    decoration: const InputDecoration(
                      labelText: 'Teslim Eden',
                      counterText: '',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    validator: (value) => _maxLengthError(
                      label: 'Teslim eden',
                      value: value ?? '',
                      maxLength: _shortCodeMaxLength,
                    ),
                  ),
                ),
                SizedBox(
                  width: halfWidth,
                  child: RememberedTextFormField(
                    warehouseNo: widget.defaultWarehouseNo,
                    field: RememberedFormField.receiver,
                    controller: _receiverController,
                    maxLength: _shortCodeMaxLength,
                    maxLengthEnforcement: MaxLengthEnforcement.none,
                    decoration: const InputDecoration(
                      labelText: 'Teslim Alan',
                      counterText: '',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    validator: (value) => _maxLengthError(
                      label: 'Teslim alan',
                      value: value ?? '',
                      maxLength: _shortCodeMaxLength,
                    ),
                  ),
                ),
                SizedBox(
                  width: maxWidth,
                  child: TextFormField(
                    controller: _descriptionController,
                    maxLength: _descriptionMaxLength,
                    maxLengthEnforcement: MaxLengthEnforcement.none,
                    minLines: 1,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Aciklama',
                      counterText: '',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    validator: (value) => _maxLengthError(
                      label: 'Aciklama',
                      value: value ?? '',
                      maxLength: _descriptionMaxLength,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 4),
        _CompactCheckboxTile(
          value: _allowOrderOverReceiving,
          title: 'Siparis kalanindan fazla kabul etmeye izin ver',
          subtitle: 'Fazla miktar siparissiz kabul olarak kaydedilebilir.',
          onChanged: (value) {
            setState(() {
              _allowOrderOverReceiving = value ?? false;
            });
            _draftSession.scheduleSave();
          },
        ),
        _CompactCheckboxTile(
          value: _effectiveAutoCreateReturnForPartialAcceptance,
          title: 'Eksik kabul farki icin firma iadesi olustur',
          subtitle: _hasZeroAcceptanceOnlyLine
              ? 'Depo urunu tam iade edilecegi icin bu secenek zorunludur.'
              : 'E-irsaliye otomatik gonderilmez; iade evragindan manuel gonderilir.',
          enabled: !_hasZeroAcceptanceOnlyLine,
          onChanged: (value) {
            setState(() {
              _autoCreateReturnForPartialAcceptance = value ?? true;
            });
            _draftSession.scheduleSave();
          },
        ),
      ],
    );
  }

  Widget _buildEDespatchLookupRow() {
    final lookupField = TerminalSubmitOnTab(
      enabled: !_isResolvingEDespatch,
      onSubmit: _resolveEDespatchFromInput,
      child: TextFormField(
        controller: _ettnController,
        maxLines: 1,
        scrollPadding: EdgeInsets.zero,
        textAlignVertical: TextAlignVertical.center,
        textInputAction: TextInputAction.search,
        onFieldSubmitted: (_) => _resolveEDespatchFromInput(),
        decoration: const InputDecoration(
          labelText: 'ETTN / QR',
          hintText: 'UUID veya QR okut',
          floatingLabelBehavior: FloatingLabelBehavior.never,
          isDense: true,
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
      ),
    );
    final fixedLookupField = SizedBox(height: 42, child: lookupField);

    final resolveButton = FilledButton.icon(
      onPressed: _isResolvingEDespatch ? null : _resolveEDespatchFromInput,
      icon: _isResolvingEDespatch
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.fact_check_rounded),
      label: Text(_isResolvingEDespatch ? 'Sorgu' : 'Bul'),
    );

    final scanButton = IconButton.filledTonal(
      onPressed: _isResolvingEDespatch ? null : _scanEDespatchQr,
      tooltip: 'E-belge QR oku',
      icon: const Icon(Icons.qr_code_scanner_rounded),
    );

    return TerminalResponsiveLookupRow(
      field: fixedLookupField,
      action: resolveButton,
      trailingAction: scanButton,
      breakpoint: 250,
    );
  }

  Widget _buildCustomerLookupRow() {
    final lookupField = TextFormField(
      controller: _customerController,
      decoration: const InputDecoration(
        labelText: 'Cari Arama',
        hintText: 'Cari adi veya kodu',
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
    );

    final searchButton = FilledButton.icon(
      onPressed: _searchCustomer,
      icon: const Icon(Icons.search_rounded),
      label: const Text('Bul'),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 330) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              lookupField,
              const SizedBox(height: 6),
              searchButton,
            ],
          );
        }

        return Row(
          children: <Widget>[
            Expanded(child: lookupField),
            const SizedBox(width: 8),
            searchButton,
          ],
        );
      },
    );
  }

  Widget _buildProductLookupRow(_AcceptanceLineDraft line) {
    final lookupField = ProductLookupField(
      controller: line.lookupController,
      focusNode: line.lookupFocusNode,
      enabled: !line.isLookupStatusLoading,
      hintText: 'Arama veya barkod',
      selectTextOnFocus: line.selectedProduct == null,
      onSubmit: () => _searchProduct(line),
      validator: (_) {
        if (_isBlankLine(line)) {
          return null;
        }

        if (line.stockCodeController.text.trim().isEmpty) {
          return 'Urun secin';
        }
        return null;
      },
    );

    final searchButton = FilledButton.icon(
      onPressed: line.isLookupStatusLoading ? null : () => _searchProduct(line),
      icon: const Icon(Icons.search_rounded),
      label: const Text('Urun'),
    );

    final scanButton = IconButton.filledTonal(
      onPressed: line.isLookupStatusLoading
          ? null
          : () => _scanProductWithCamera(line),
      tooltip: 'Kamera ile oku',
      icon: const Icon(Icons.photo_camera_back_rounded),
    );

    return TerminalResponsiveLookupRow(
      field: lookupField,
      action: searchButton,
      trailingAction: scanButton,
    );
  }

  Widget _buildDispatchQuantityField(_AcceptanceLineDraft line) {
    return TerminalQuantityStepper(
      unitLabel: line.selectedProduct?.unitName,
      controller: line.dispatchQuantityController,
      label: 'Irs. Miktar*',
      step: line.quantityStep,
      dense: true,
      onMinimumReached: () {
        final index = _lines.indexOf(line);
        if (index < 0 || _lines.length <= 1) {
          return;
        }
        setState(() {
          line.dispose();
          _lines.removeAt(index);
        });
        _draftSession.scheduleSave();
      },
      onChanged: (_) => _handleDispatchQuantityChanged(line),
      validator: (_) {
        if (line.dispatchQuantity <= 0) {
          return 'Miktar > 0';
        }
        return null;
      },
    );
  }

  Widget _buildAcceptedQuantityField(_AcceptanceLineDraft line) {
    return TerminalQuantityStepper(
      unitLabel: line.selectedProduct?.unitName,
      controller: line.acceptedQuantityController,
      label: 'Fiili Miktar*',
      step: line.quantityStep,
      dense: true,
      enabled: !line.requiresZeroAcceptance,
      maximum: line.dispatchQuantity,
      onChanged: (_) => _handleAcceptedQuantityChanged(line),
      validator: (_) {
        if (line.acceptedQuantity < 0) {
          return 'Negatif olamaz';
        }
        if (line.acceptedQuantity > line.dispatchQuantity) {
          return 'Irsaliyeyi gecemez';
        }
        return null;
      },
    );
  }

  static String? _productIdentity({
    required String barcode,
    required String stockCode,
  }) {
    return productEntryController.productIdentity(
      barcode: barcode,
      stockCode: stockCode,
    );
  }

  static String _formatQuantity(double value) {
    final fixed = value.toStringAsFixed(6);
    final normalized = fixed.replaceFirst(RegExp(r'\.?0+$'), '');
    return normalized.replaceAll('.', ',');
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

  String _eDespatchSummaryMessage(CompanyAcceptanceEDespatchPrefill prefill) {
    final documentLabel = prefill.effectiveDocumentLabel;
    if (!prefill.isFound) {
      final parts = <String>[
        '$documentLabel bulunamadi',
        'ETTN: ${prefill.ettn}',
        if (prefill.warnings.isNotEmpty)
          'Uyari: ${prefill.warnings.join(' / ')}',
      ];
      return parts.join(' | ');
    }

    final suggestedCustomer = _preferredCustomerSuggestion(prefill);
    final parts = <String>[
      if (prefill.effectiveDocumentNumber.isNotEmpty)
        '$documentLabel: ${prefill.effectiveDocumentNumber}',
      'Belge satiri: ${prefill.totalLineCount}',
      'Kalemler manuel girilecek',
      if (prefill.isInvoice && prefill.invoiceTotal != null)
        'Fatura tutari: ${AppFormatters.currency(prefill.invoiceTotal!)} ${prefill.currencyCode}',
      if (prefill.warnings.isNotEmpty) 'Uyari: ${prefill.warnings.join(' / ')}',
      if (prefill.sender.title.trim().isNotEmpty)
        'Gonderici: ${prefill.sender.title}',
      if (suggestedCustomer != null)
        'Cari onerisi: ${suggestedCustomer.displayLabel}',
    ];

    return parts.join(' | ');
  }

  static CompanyAcceptanceCustomerSuggestion? _preferredCustomerSuggestion(
    CompanyAcceptanceEDespatchPrefill prefill,
  ) {
    final primarySuggestion = prefill.primaryCustomerSuggestion;
    if (primarySuggestion != null &&
        primarySuggestion.customerCode.trim().isNotEmpty) {
      return primarySuggestion;
    }

    for (final suggestion in prefill.suggestedCustomers) {
      if (suggestion.isPrimarySuggestion &&
          suggestion.customerCode.trim().isNotEmpty) {
        return suggestion;
      }
    }

    for (final suggestion in prefill.suggestedCustomers) {
      if (suggestion.customerCode.trim().isNotEmpty) {
        return suggestion;
      }
    }

    return null;
  }

  static CustomerLookupItem? _findCustomerByTaxNo(
    List<CustomerLookupItem> customers,
    String taxNoOrTckn,
  ) {
    final normalizedTaxNo = _onlyDigits(taxNoOrTckn);
    if (normalizedTaxNo.isEmpty) {
      return null;
    }

    for (final customer in customers) {
      if (_onlyDigits(customer.taxNumber) == normalizedTaxNo) {
        return customer;
      }
    }

    return null;
  }

  static String _onlyDigits(String value) {
    return value.replaceAll(RegExp(r'\D'), '');
  }

  static DateTime _normalizedDate(DateTime value) {
    return DateTime(value.year, value.month, value.day);
  }
}

bool _quantitiesEqual(double first, double second) {
  return (first - second).abs() < 0.000001;
}

String _formatDraftQuantity(double value) {
  final fixed = value.toStringAsFixed(6);
  final normalized = fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  return normalized.replaceAll('.', ',');
}

String? _maxLengthError({
  required String label,
  required String value,
  required int maxLength,
}) {
  final length = value.trim().length;
  if (length <= maxLength) {
    return null;
  }

  return '$label en fazla $maxLength karakter olabilir. Su an $length karakter.';
}

String _trimForApi(String value, int maxLength) {
  final normalized = value.trim();
  if (normalized.length <= maxLength) {
    return normalized;
  }

  return normalized.substring(0, maxLength);
}

String _compactEDespatchDescriptionFromNotes(List<String> notes) {
  final normalized = notes
      .map((note) => note.trim().replaceAll(RegExp(r'\s+'), ' '))
      .where((note) => note.isNotEmpty)
      .join(' / ');
  return _trimForApi(normalized, _descriptionMaxLength);
}

class _CompactCheckboxTile extends StatelessWidget {
  const _CompactCheckboxTile({
    required this.value,
    required this.title,
    required this.onChanged,
    this.subtitle,
    this.enabled = true,
  });

  final bool value;
  final String title;
  final String? subtitle;
  final ValueChanged<bool?> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: enabled ? () => onChanged(!value) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 40,
              height: 40,
              child: Checkbox(
                value: value,
                onChanged: enabled ? onChanged : null,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: 2),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                      ),
                    ),
                    if (subtitle != null) ...<Widget>[
                      const SizedBox(height: 1),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withAlpha(150),
                          height: 1.12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AcceptanceLineDraft {
  _AcceptanceLineDraft({Map<String, dynamic>? draft, this.onChanged})
    : lookupController = TextEditingController(),
      stockCodeController = TextEditingController(),
      dispatchQuantityController = TextEditingController(),
      acceptedQuantityController = TextEditingController(),
      unitPriceController = TextEditingController(text: '0'),
      descriptionController = TextEditingController(),
      partyCodeController = TextEditingController(),
      lotNoController = TextEditingController(text: '0'),
      projectCodeController = TextEditingController(),
      customerRcController = TextEditingController(),
      productRcController = TextEditingController(),
      lastConsumingDateController = TextEditingController() {
    if (draft != null) {
      lookupController.text = draft['lookup']?.toString() ?? '';
      stockCodeController.text = draft['stockCode']?.toString() ?? '';
      dispatchQuantityController.text =
          draft['dispatchQuantity']?.toString() ?? '';
      acceptedQuantityController.text =
          draft['acceptedQuantity']?.toString() ?? '';
      unitPriceController.text = draft['unitPrice']?.toString() ?? '0';
      descriptionController.text = draft['description']?.toString() ?? '';
      partyCodeController.text = draft['partyCode']?.toString() ?? '';
      lotNoController.text = draft['lotNo']?.toString() ?? '0';
      projectCodeController.text = draft['projectCode']?.toString() ?? '';
      customerRcController.text = draft['customerRc']?.toString() ?? '';
      productRcController.text = draft['productRc']?.toString() ?? '';
      lastConsumingDateController.text =
          draft['lastConsumingDate']?.toString() ?? '';
      quantityStep = _readDouble(
        draft['quantityStep']?.toString() ?? '',
        fallback: 1,
      );
      if (quantityStep <= 0) {
        quantityStep = 1;
      }
      orderGuid = draft['orderGuid']?.toString().trim().isEmpty ?? true
          ? null
          : draft['orderGuid']?.toString();
      forceZeroAcceptance = draft['forceZeroAcceptance'] == true;
      unitPointer = 1;
      final productJson = _acceptanceDraftMap(draft['selectedProduct']);
      if (productJson != null) {
        selectedProduct = SearchProductLookupItem.fromJson(productJson);
        lookupController.clear();
      }
      if (requiresZeroAcceptance) {
        acceptedQuantityController.text = '0';
      }
      acceptedQuantityManuallyChanged = !_quantitiesEqual(
        dispatchQuantity,
        acceptedQuantity,
      );
      previousDispatchQuantity = dispatchQuantity;
    }
    for (final controller in _controllers) {
      controller.addListener(_notifyChanged);
    }
  }

  _AcceptanceLineDraft.fromOrderItem(
    CompanyOrderDetailItem item, {
    this.onChanged,
  }) : lookupController = TextEditingController(
         text: '${item.stockCode} - ${item.stockName}',
       ),
       stockCodeController = TextEditingController(text: item.stockCode),
       dispatchQuantityController = TextEditingController(
         text: item.remainingQuantity.toString(),
       ),
       acceptedQuantityController = TextEditingController(
         text: item.remainingQuantity.toString(),
       ),
       unitPriceController = TextEditingController(
         text: item.unitPrice.toString(),
       ),
       descriptionController = TextEditingController(text: item.description),
       partyCodeController = TextEditingController(),
       lotNoController = TextEditingController(text: '0'),
       projectCodeController = TextEditingController(text: item.projectCode),
       customerRcController = TextEditingController(),
       productRcController = TextEditingController(),
       lastConsumingDateController = TextEditingController() {
    selectedProduct = SearchProductLookupItem(
      warehouseNo: 0,
      barcode: '',
      stockCode: item.stockCode,
      stockName: item.stockName,
      price: item.unitPrice,
      priceTypeCode: 0,
      unitName: item.unitName,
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
    orderGuid = item.orderGuid;
    unitPointer = 1;
    previousDispatchQuantity = dispatchQuantity;
    for (final controller in _controllers) {
      controller.addListener(_notifyChanged);
    }
  }

  final TextEditingController lookupController;
  final TextEditingController stockCodeController;
  final TextEditingController dispatchQuantityController;
  final TextEditingController acceptedQuantityController;
  final TextEditingController unitPriceController;
  final TextEditingController descriptionController;
  final TextEditingController partyCodeController;
  final TextEditingController lotNoController;
  final TextEditingController projectCodeController;
  final TextEditingController customerRcController;
  final TextEditingController productRcController;
  final TextEditingController lastConsumingDateController;
  final FocusNode lookupFocusNode = FocusNode();
  final VoidCallback? onChanged;

  SearchProductLookupItem? selectedProduct;
  String? lookupStatusMessage;
  bool isLookupStatusLoading = false;
  bool isLookupStatusError = false;
  int barcodeRequestId = 0;
  String? orderGuid;
  int unitPointer = 1;
  bool acceptedQuantityManuallyChanged = false;
  bool forceZeroAcceptance = false;
  double previousDispatchQuantity = 0;
  double quantityStep = 1;

  List<TextEditingController> get _controllers => <TextEditingController>[
    lookupController,
    stockCodeController,
    dispatchQuantityController,
    acceptedQuantityController,
    unitPriceController,
    descriptionController,
    partyCodeController,
    lotNoController,
    projectCodeController,
    customerRcController,
    productRcController,
    lastConsumingDateController,
  ];

  bool get hasContent =>
      selectedProduct != null ||
      orderGuid != null ||
      lookupController.text.trim().isNotEmpty ||
      stockCodeController.text.trim().isNotEmpty ||
      dispatchQuantityController.text.trim().isNotEmpty ||
      acceptedQuantityController.text.trim().isNotEmpty ||
      unitPriceController.text.trim() != '0' ||
      descriptionController.text.trim().isNotEmpty ||
      partyCodeController.text.trim().isNotEmpty ||
      (lotNoController.text.trim().isNotEmpty &&
          lotNoController.text.trim() != '0') ||
      projectCodeController.text.trim().isNotEmpty ||
      customerRcController.text.trim().isNotEmpty ||
      productRcController.text.trim().isNotEmpty ||
      lastConsumingDateController.text.trim().isNotEmpty;

  double get dispatchQuantity =>
      _readDouble(dispatchQuantityController.text, fallback: 0);
  double get acceptedQuantity =>
      _readDouble(acceptedQuantityController.text, fallback: 0);
  bool get requiresZeroAcceptance =>
      forceZeroAcceptance || (selectedProduct?.requiresZeroAcceptance ?? false);
  double get returnQuantity {
    final value = dispatchQuantity - acceptedQuantity;
    return value > 0 ? value : 0;
  }

  double get unitPrice => _readDouble(unitPriceController.text, fallback: 0);
  int get lotNo => _readInt(lotNoController.text, fallback: 0);
  DateTime? get lastConsumingDate {
    final raw = lastConsumingDateController.text.trim();
    if (raw.isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw);
  }

  void applyProduct(
    SearchProductLookupItem product, {
    double initialQuantity = 1,
    double quantityStep = 1,
    bool forceZeroAcceptance = false,
  }) {
    selectedProduct = product;
    this.forceZeroAcceptance = forceZeroAcceptance;
    lookupController.clear();
    stockCodeController.text = product.stockCode;
    acceptedQuantityManuallyChanged = false;
    final safeInitialQuantity = initialQuantity > 0 ? initialQuantity : 1.0;
    this.quantityStep = quantityStep > 0 ? quantityStep : 1.0;
    if (dispatchQuantityController.text.trim().isEmpty) {
      dispatchQuantityController.text = _formatDraftQuantity(
        safeInitialQuantity,
      );
    }
    if (acceptedQuantityController.text.trim().isEmpty) {
      acceptedQuantityController.text = _formatDraftQuantity(
        requiresZeroAcceptance ? 0 : safeInitialQuantity,
      );
    }
    if (requiresZeroAcceptance) {
      acceptedQuantityController.text = '0';
      acceptedQuantityManuallyChanged = true;
    }
    previousDispatchQuantity = dispatchQuantity;
    unitPriceController.text = _formatDraftQuantity(
      product.companyAcceptanceUnitPrice,
    );
    unitPointer = 1;
  }

  void enforceZeroAcceptance() {
    // Later barcode responses may omit the warehouse decision for this stock.
    forceZeroAcceptance = true;
    acceptedQuantityController.text = '0';
    acceptedQuantityManuallyChanged = true;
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
    lookupController.clear();
    stockCodeController.clear();
    dispatchQuantityController.clear();
    acceptedQuantityController.clear();
    unitPriceController.text = '0';
    descriptionController.clear();
    partyCodeController.clear();
    lotNoController.text = '0';
    projectCodeController.clear();
    customerRcController.clear();
    productRcController.clear();
    lastConsumingDateController.clear();
    selectedProduct = null;
    orderGuid = null;
    unitPointer = 1;
    acceptedQuantityManuallyChanged = false;
    forceZeroAcceptance = false;
    previousDispatchQuantity = 0;
    quantityStep = 1;
    clearLookupStatus();
  }

  void dispose() {
    lookupFocusNode.dispose();
    lookupController.dispose();
    stockCodeController.dispose();
    dispatchQuantityController.dispose();
    acceptedQuantityController.dispose();
    unitPriceController.dispose();
    descriptionController.dispose();
    partyCodeController.dispose();
    lotNoController.dispose();
    projectCodeController.dispose();
    customerRcController.dispose();
    productRcController.dispose();
    lastConsumingDateController.dispose();
  }

  Map<String, dynamic> toDraftJson() {
    return <String, dynamic>{
      'lookup': lookupController.text,
      'stockCode': stockCodeController.text,
      'dispatchQuantity': dispatchQuantityController.text,
      'acceptedQuantity': acceptedQuantityController.text,
      'unitPrice': unitPriceController.text,
      'unitPointer': unitPointer,
      'quantityStep': quantityStep,
      'description': descriptionController.text,
      'partyCode': partyCodeController.text,
      'lotNo': lotNoController.text,
      'projectCode': projectCodeController.text,
      'customerRc': customerRcController.text,
      'productRc': productRcController.text,
      'lastConsumingDate': lastConsumingDateController.text,
      'orderGuid': orderGuid,
      'forceZeroAcceptance': forceZeroAcceptance,
      'selectedProduct': selectedProduct == null
          ? null
          : _acceptanceProductJson(selectedProduct!),
    };
  }

  void _notifyChanged() => onChanged?.call();
}

Map<String, dynamic>? _acceptanceDraftMap(Object? value) {
  return switch (value) {
    final Map<String, dynamic> map => Map<String, dynamic>.from(map),
    final Map map => map.map((key, item) => MapEntry(key.toString(), item)),
    _ => null,
  };
}

Map<String, dynamic> _acceptanceProductJson(SearchProductLookupItem item) {
  return <String, dynamic>{
    'warehouseNo': item.warehouseNo,
    'barcode': item.barcode,
    'stockCode': item.stockCode,
    'stockName': item.stockName,
    'price': item.price,
    'priceTypeCode': item.priceTypeCode,
    'purchasePrice': item.purchasePrice,
    'purchaseGrossPrice': item.purchaseGrossPrice,
    'purchasePriceSource': item.purchasePriceSource,
    'purchaseSupplierCode': item.purchaseSupplierCode,
    'modelCode': item.modelCode,
    'procurementType': item.procurementType,
    'sourceWarehouses': item.sourceWarehouses
        .map(
          (warehouse) => <String, dynamic>{
            'warehouseNo': warehouse.warehouseNo,
            'warehouseName': warehouse.warehouseName,
          },
        )
        .toList(growable: false),
    'hasPurchaseRequirement': item.hasPurchaseRequirement,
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
    'isUsableInOperation': item.isUsableInOperation,
    'operationDecisionCode': item.operationDecisionCode,
    'operationDecision': item.operationDecision,
  };
}

double _readDouble(String value, {required double fallback}) {
  return double.tryParse(value.trim().replaceAll(',', '.')) ?? fallback;
}

int _readInt(String value, {required int fallback}) {
  return int.tryParse(value.trim()) ?? fallback;
}
