import 'dart:async';

import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/label_documents/data/label_documents_repository.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/label_documents/data/models/label_document_models.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_picker.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_session.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';
import 'package:furpa_merkez_terminal/shared/utils/client_request_id.dart';
import 'package:furpa_merkez_terminal/shared/utils/completed_create_cleanup.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_feedback.dart';
import 'package:furpa_merkez_terminal/shared/widgets/barcode_camera_scan_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/section_card.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_create_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_save_summary.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

enum _LabelDocumentsMode { recent, all }

class LabelDocumentsPage extends StatefulWidget {
  const LabelDocumentsPage({
    super.key,
    required this.repository,
    required this.accessToken,
    required this.canCreate,
    required this.defaultWarehouseNo,
    required this.userWarehouseName,
    required this.currentUserId,
    this.draftRepository,
  });

  final LabelDocumentsRepository repository;
  final String accessToken;
  final bool canCreate;
  final String defaultWarehouseNo;
  final String userWarehouseName;
  final String currentUserId;
  final CreateDraftRepository? draftRepository;

  @override
  State<LabelDocumentsPage> createState() => _LabelDocumentsPageState();
}

class _LabelDocumentsPageState extends State<LabelDocumentsPage> {
  _LabelDocumentsMode _mode = _LabelDocumentsMode.recent;
  bool _isLoading = false;
  bool _createSheetOpen = false;
  bool _isCreating = false;
  String? _errorMessage;
  List<LabelDocumentListItem> _documents = const <LabelDocumentListItem>[];
  final Map<int, List<LabelDocumentProduct>> _documentProductsCache =
      <int, List<LabelDocumentProduct>>{};
  LabelDocumentListItem? _selectedDocument;
  int? _loadingDocumentId;
  int _detailRequestSerial = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCurrentMode());
  }

  Future<void> _loadCurrentMode() async {
    _detailRequestSerial += 1;
    setState(() {
      _isLoading = true;
      _loadingDocumentId = null;
      _errorMessage = null;
    });
    _documentProductsCache.clear();

    try {
      final documents = switch (_mode) {
        _LabelDocumentsMode.recent => widget.repository.fetchRecentDocuments(
          accessToken: widget.accessToken,
          warehouseNo: widget.defaultWarehouseNo,
        ),
        _LabelDocumentsMode.all => widget.repository.fetchAllDocuments(
          accessToken: widget.accessToken,
          warehouseNo: widget.defaultWarehouseNo,
        ),
      };

      final loadedDocuments = await documents;

      if (!mounted) {
        return;
      }

      setState(() {
        _documents = loadedDocuments;
        _selectedDocument = null;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isLoading = false;
        _errorMessage = userFacingErrorMessage(error);
      });
    }
  }

  Future<void> _selectDocument(LabelDocumentListItem item) async {
    if (_loadingDocumentId == item.documentId) {
      return;
    }

    final requestSerial = ++_detailRequestSerial;
    setState(() {
      _selectedDocument = item;
      _loadingDocumentId = item.documentId;
      _errorMessage = null;
    });

    try {
      final detail = await _fetchDocumentProducts(item.documentId);

      if (!mounted || requestSerial != _detailRequestSerial) {
        return;
      }

      setState(() {
        _loadingDocumentId = null;
      });

      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) {
            return _LabelDocumentDetailPage(document: item, products: detail);
          },
        ),
      );

      if (mounted) {
        setState(() {
          _selectedDocument = null;
        });
      }
    } catch (error) {
      if (!mounted || requestSerial != _detailRequestSerial) {
        return;
      }

      final message = userFacingErrorMessage(error);
      setState(() {
        _loadingDocumentId = null;
        _selectedDocument = null;
      });
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<List<LabelDocumentProduct>> _fetchDocumentProducts(
    int documentId,
  ) async {
    final cachedProducts = _documentProductsCache[documentId];
    if (cachedProducts != null) {
      return cachedProducts;
    }

    final products = await widget.repository.fetchDocumentProducts(
      accessToken: widget.accessToken,
      documentId: documentId,
      warehouseNo: widget.defaultWarehouseNo,
    );
    _documentProductsCache[documentId] = products;
    return products;
  }

  Future<void> _openCreateSheet() async {
    if (_createSheetOpen) return;
    _createSheetOpen = true;
    try {
      await _pickDraftAndOpenCreateSheet();
    } finally {
      _createSheetOpen = false;
    }
  }

  Future<void> _pickDraftAndOpenCreateSheet() async {
    CreateDraft? draft;
    if (widget.draftRepository != null) {
      final launch = await showCreateDraftPicker(
        context: context,
        repository: widget.draftRepository!,
        moduleKey: 'kasa-islemleri.etiket-belgeleri',
        userId: widget.currentUserId,
        warehouseNo: widget.defaultWarehouseNo,
        createTitle: 'Yeni Etiket Belgesi',
      );
      if (launch == null || !mounted) {
        return;
      }
      draft =
          launch.draft ??
          CreateDraft.empty(
            moduleKey: 'kasa-islemleri.etiket-belgeleri',
            userId: widget.currentUserId,
            warehouseNo: widget.defaultWarehouseNo,
            title: 'Yeni Etiket Belgesi',
          );
    }

    var submittedInline = false;
    final request = await openTerminalCreatePage<CreateLabelDocumentRequest>(
      context: context,
      title: 'Yeni Etiket Belgesi',
      builder: (context) {
        return LabelDocumentCreateSheet(
          repository: widget.repository,
          accessToken: widget.accessToken,
          defaultWarehouseNo: widget.defaultWarehouseNo,
          draft: draft,
          draftRepository: widget.draftRepository,
        );
      },
      onSubmit: (request) async {
        submittedInline = true;
        return _submitCreateRequest(request, draft);
      },
    );

    if (request == null || !mounted || submittedInline) {
      return;
    }

    await _submitCreateRequest(request, draft);
  }

  Future<bool> _submitCreateRequest(
    CreateLabelDocumentRequest request,
    CreateDraft? draft,
  ) async {
    if (_isCreating) return false;

    setState(() {
      _isCreating = true;
      _errorMessage = null;
    });

    try {
      final result = await widget.repository.createDocument(
        accessToken: widget.accessToken,
        request: request,
      );

      if (!mounted) {
        return false;
      }

      setState(() {
        _isCreating = false;
        _mode = _LabelDocumentsMode.recent;
      });
      await _loadCurrentMode();

      if (!mounted) {
        return false;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Etiket belgesi #${result.documentId} olusturuldu. ${result.lineCount} satir.',
          ),
        ),
      );
      if (draft != null && widget.draftRepository != null) {
        await deleteCompletedDraftBestEffort(
          draftRepository: widget.draftRepository!,
          draftId: draft.id,
        );
      }
      return true;
    } catch (error) {
      if (!mounted) {
        return false;
      }

      setState(() {
        _isCreating = false;
        _errorMessage = userFacingErrorMessage(error);
      });
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      bottom: true,
      child: ListView(
        padding: terminalPdaListPagePadding(context),
        children: <Widget>[
          _buildHeader(),
          const SizedBox(height: 8),
          _buildBody(),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return TerminalListHeaderCard(
      title: 'Etiket Belgeleri',
      subtitle:
          'Etiket belgelerini listeleyin, detaylari acin ve yeni belge olusturun.',
      infoChips: <Widget>[
        TerminalInfoChip(
          label: 'Varsayilan depo',
          value: '${widget.defaultWarehouseNo} - ${widget.userWarehouseName}',
        ),
        TerminalInfoChip(
          label: 'Mod',
          value: switch (_mode) {
            _LabelDocumentsMode.recent => 'Son Belgeler',
            _LabelDocumentsMode.all => 'Tum Gecmis',
          },
        ),
      ],
      filters: <Widget>[
        ChoiceChip(
          label: const Text('Son Belgeler'),
          selected: _mode == _LabelDocumentsMode.recent,
          onSelected: (_) {
            setState(() => _mode = _LabelDocumentsMode.recent);
            unawaited(_loadCurrentMode());
          },
        ),
        ChoiceChip(
          label: const Text('Tum Gecmis'),
          selected: _mode == _LabelDocumentsMode.all,
          onSelected: (_) {
            setState(() => _mode = _LabelDocumentsMode.all);
            unawaited(_loadCurrentMode());
          },
        ),
      ],
      actions: <Widget>[
        FilledButton.icon(
          onPressed: _isLoading ? null : _loadCurrentMode,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Yenile'),
        ),
        if (widget.canCreate)
          FilledButton.tonalIcon(
            onPressed: _isCreating ? null : _openCreateSheet,
            icon: _isCreating
                ? const SizedBox(
                    height: 16,
                    width: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.print_outlined),
            label: Text(
              _isCreating ? 'Kaydediliyor...' : 'Yeni Etiket Belgesi',
            ),
          ),
      ],
    );
  }

  Widget _buildBody() {
    if (_errorMessage != null) {
      return SectionCard(
        title: 'Etiket Belgeleri',
        subtitle: 'Islem sirasinda hata olustu.',
        child: TerminalMessageBlock.error(message: _errorMessage!),
      );
    }

    if (_isLoading) {
      return const SectionCard(
        title: 'Etiket Belgeleri',
        subtitle: 'Yukleniyor...',
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 28),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    return SectionCard(
      title: 'Etiket Belgeleri',
      subtitle: '${_documents.length} belge bulundu.',
      dense: true,
      framed: false,
      child: _buildDocumentsView(),
    );
  }

  Widget _buildDocumentsView() {
    if (_documents.isEmpty) {
      return const TerminalEmptyState(message: 'Etiket belgesi bulunamadi.');
    }

    return Column(
      children: _documents
          .map((item) {
            final isSelected = _selectedDocument?.documentId == item.documentId;
            final isLoadingDetail =
                isSelected && _loadingDocumentId == item.documentId;

            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TerminalPdaRecordCard(
                isSelected: isSelected,
                onTap: () => _selectDocument(item),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    TerminalPdaCardHeader(
                      title: '#${item.documentId}',
                      trailing: TerminalPdaCardTrailing(
                        isLoading: isLoadingDetail,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TerminalPdaInfoGrid(
                      compact: true,
                      items: <TerminalPdaInfo>[
                        TerminalPdaInfo(
                          label: 'Olusturma',
                          value: AppFormatters.dateTimeOrDash(item.createDate),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          })
          .toList(growable: false),
    );
  }
}

class _LabelDocumentDetailPage extends StatelessWidget {
  const _LabelDocumentDetailPage({
    required this.document,
    required this.products,
  });

  final LabelDocumentListItem document;
  final List<LabelDocumentProduct> products;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('#${document.documentId}')),
      body: SafeArea(
        child: ListView(
          padding: terminalPdaListPagePadding(context),
          children: <Widget>[
            SectionCard(
              title: 'Etiket Belgesi',
              dense: true,
              child: TerminalPdaInfoGrid(
                compact: true,
                items: <TerminalPdaInfo>[
                  TerminalPdaInfo(
                    label: 'Olusturma',
                    value: AppFormatters.dateTimeOrDash(document.createDate),
                  ),
                  TerminalPdaInfo(label: 'Urun', value: '${products.length}'),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SectionCard(
              title: 'Urunler',
              subtitle: products.isEmpty
                  ? 'Bu belgeye bagli urun bulunamadi.'
                  : '${products.length} urun bulundu.',
              dense: true,
              framed: false,
              child: products.isEmpty
                  ? const TerminalEmptyState(
                      message: 'Bu belgeye bagli urun bulunamadi.',
                    )
                  : Column(
                      children: products
                          .asMap()
                          .entries
                          .map(
                            (entry) => Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: _LabelDocumentProductCard(
                                lineNo: entry.key + 1,
                                product: entry.value,
                              ),
                            ),
                          )
                          .toList(growable: false),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LabelDocumentProductCard extends StatelessWidget {
  const _LabelDocumentProductCard({
    required this.lineNo,
    required this.product,
  });

  final int lineNo;
  final LabelDocumentProduct product;

  @override
  Widget build(BuildContext context) {
    return TerminalDetailLineCard(
      lineNo: lineNo,
      stockName: product.productName,
      stockCode: product.productCode,
      barcode: product.barcode.trim().isEmpty ? null : product.barcode.trim(),
    );
  }
}

class LabelDocumentCreateSheet extends StatefulWidget {
  const LabelDocumentCreateSheet({
    super.key,
    required this.repository,
    required this.accessToken,
    required this.defaultWarehouseNo,
    this.draft,
    this.draftRepository,
  });

  final LabelDocumentsRepository repository;
  final String accessToken;
  final String defaultWarehouseNo;
  final CreateDraft? draft;
  final CreateDraftRepository? draftRepository;

  @override
  State<LabelDocumentCreateSheet> createState() =>
      _LabelDocumentCreateSheetState();
}

class _LabelDocumentCreateSheetState extends State<LabelDocumentCreateSheet> {
  late final List<_LabelDocumentLineDraft> _lines;
  late final String _clientRequestId;
  bool _isSubmitting = false;
  String? _errorMessage;
  late final CreateDraftSession _draftSession;

  @override
  void initState() {
    super.initState();
    // A retry, including one after reopening the draft, is still this document.
    // Only a new form gets a fresh ID, even if its rows are identical.
    _clientRequestId = resolveDraftClientRequestId(
      widget.draft?.payload ?? const <String, dynamic>{},
    );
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
      buildTitle: () => 'Yeni Etiket Belgesi',
    );
    final rawLines = widget.draft?.payload['lines'];
    _lines = rawLines is List
        ? rawLines
              .map(_labelDraftMap)
              .whereType<Map<String, dynamic>>()
              .map(_createLine)
              .toList(growable: true)
        : <_LabelDocumentLineDraft>[];
    _ensureFreshEntryLine();
  }

  @override
  void dispose() {
    _draftSession.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  _LabelDocumentLineDraft _createLine([Map<String, dynamic>? draft]) {
    return _LabelDocumentLineDraft(
      draft: draft,
      onChanged: _draftSession.scheduleSave,
    );
  }

  bool _hasDraftContent() {
    return _lines.any((line) => line.hasContent);
  }

  Map<String, dynamic> _buildDraftPayload() {
    return <String, dynamic>{
      'clientRequestId': _clientRequestId,
      'lines': _lines
          .where((line) => line.hasContent)
          .map((line) => line.toDraftJson())
          .toList(growable: false),
    };
  }

  Future<void> _searchProduct(_LabelDocumentLineDraft line) async {
    await TerminalCreateSubmitScope.runLookup(
      context,
      () => _searchProductUnlocked(line),
    );
  }

  Future<void> _searchProductUnlocked(_LabelDocumentLineDraft line) async {
    final query = line.lookupController.text.trim();

    if (query.length < 2) {
      setState(() {
        line.setLookupStatus(
          'Urun aramak icin en az 2 karakter veya barkod girilmeli.',
          isError: true,
        );
        _errorMessage =
            'Urun aramak icin en az 2 karakter veya barkod girilmeli.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    List<SearchProductLookupItem> products;
    try {
      setState(() {
        line.setLookupStatus('Urun araniyor: $query', isLoading: true);
        _errorMessage = null;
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
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (!mounted) {
      return;
    }

    SearchProductLookupItem? selected;
    if (products.length == 1) {
      selected = products.single;
    } else {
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
                  'Barkod ${item.barcode.isEmpty ? '-' : item.barcode} | '
                  '${item.unitName} | ${AppFormatters.currency(item.price)}',
              informationLabels: item.sourceInformationLabels,
              showWarning: item.needsStatusAttention,
              showFullText: true,
              onTap: onSelect,
            ),
          );
    }

    if (selected == null) {
      if (mounted) {
        if (products.isEmpty) {
          setState(() {
            line.setLookupStatus('Urun bulunamadi: $query', isError: true);
          });
          _refocusLine(line.lookupFocusNode);
        } else {
          setState(() {
            line.clearLookupStatus();
          });
          _refocusLine(line.lookupFocusNode);
        }
      }
      return;
    }
    final pickedProduct = selected;

    setState(() {
      _applyProductToLine(line, pickedProduct);
      line.setLookupStatus(
        'Secildi: ${pickedProduct.stockCode} | ${pickedProduct.stockName}',
      );
      _ensureFreshEntryLine();
      _errorMessage = null;
    });
    _draftSession.scheduleSave();
    _focusFreshEntryLine();
  }

  Future<void> _scanProductWithCamera(_LabelDocumentLineDraft line) async {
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
      title: 'Etiket Belgesi Kamerasi',
      subtitle: 'Barkodu okutun; bulunan urun belgeye eklenecek.',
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

  bool _applyProductToLine(
    _LabelDocumentLineDraft line,
    SearchProductLookupItem product,
  ) {
    line.applyProduct(product);
    return false;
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

  bool _isBlankLine(_LabelDocumentLineDraft line) {
    return line.selectedProduct == null;
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;

    final activeLines = _lines
        .where((line) => !_isBlankLine(line))
        .toList(growable: false)
        .reversed
        .toList(growable: false);

    if (activeLines.isEmpty) {
      setState(() {
        _errorMessage = 'En az bir urun secilmeli.';
      });
      return;
    }

    if (activeLines.any((line) => line.selectedProduct == null)) {
      setState(() {
        _errorMessage = 'Tum satirlarda urun secimi tamamlanmali.';
      });
      return;
    }

    final request = CreateLabelDocumentRequest(
      clientRequestId: _clientRequestId,
      lines: activeLines
          .map(
            (line) => CreateLabelDocumentLine(
              productCode: line.selectedProduct!.stockCode,
            ),
          )
          .toList(growable: false),
    );

    _isSubmitting = true;
    var completed = false;
    try {
      completed = await TerminalCreateSubmitScope.submit(
        context,
        request,
        summary: TerminalSaveSummary(
          operation: 'Etiket Belgesi',
          lineCount: activeLines.length,
          details: {
            'Farklı ürün': request.lines
                .map((l) => l.productCode)
                .toSet()
                .length
                .toString(),
            'Etiket': request.lines.length.toString(),
          },
        ),
        prepare: _draftSession.complete,
      );
    } finally {
      if (!completed) {
        _isSubmitting = false;
        _draftSession.resumeAfterFailedSubmit();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TerminalSheetHeader(
            title: 'Yeni Etiket Belgesi',
            badges: <Widget>[
              TerminalLineCountBadge(count: _filledLineIndexes().length),
            ],
            padding: EdgeInsets.zero,
          ),
          const SizedBox(height: 4),
          TerminalCreateInputDock(
            padding: EdgeInsets.zero,
            compactChild: _buildEntryLineCard(),
            children: const <Widget>[],
          ),
          const SizedBox(height: 4),
          Expanded(
            child: CustomScrollView(
              slivers: <Widget>[
                _buildLazyLineSliver(),
                if (_lines.every(_isBlankLine))
                  const SliverPadding(
                    padding: EdgeInsets.only(top: 8),
                    sliver: SliverToBoxAdapter(
                      child: TerminalEmptyState(
                        message: 'Etiket belgesi icin secilen urun yok.',
                      ),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 8)),
              ],
            ),
          ),
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: TerminalMessageBlock.error(message: _errorMessage!),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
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
    );
  }

  Widget _buildEntryLineCard() {
    final entryIndex = _lines.indexWhere(_isBlankLine);
    if (entryIndex == -1) {
      return const SizedBox.shrink();
    }

    return _buildLineCard(entryIndex);
  }

  Widget _buildLazyLineSliver() {
    final indexes = _filledLineIndexes();
    if (indexes.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return TerminalSearchableLineSliver<int>(
      items: indexes,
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
        if (!_isBlankLine(_lines[index])) index,
    ];
  }

  Widget _buildLineCard(int index) {
    final line = _lines[index];
    final product = line.selectedProduct;
    final isFreshEntry = index == 0 && _isBlankLine(line);
    final displayLineNo = _lines
        .take(index + 1)
        .where((item) => !_isBlankLine(item))
        .length;

    if (!isFreshEntry && product != null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: TerminalCompactProductLineSummary(
          key: ObjectKey(line),
          lineNo: displayLineNo,
          stockCode: product.stockCode,
          stockName: product.stockName,
          unitLabel: product.unitName,
          barcode: product.barcode,
          packageLabel: product.unitMultiplier > 1
              ? _labelProductPackageText(product)
              : null,
          priceLabel: product.price > 0
              ? AppFormatters.currency(product.price)
              : null,
          highlightOnMount: displayLineNo == 1,
          trailing: _lines.length > 1
              ? TerminalLineDeleteButton(
                  onPressed: () => _removeLineAt(index),
                  compactIconOnly: true,
                )
              : null,
        ),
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
          else if (product != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  product.stockName,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 6),
                TerminalPdaInfoGrid(
                  minTileWidth: 92,
                  items: <TerminalPdaInfo>[
                    TerminalPdaInfo(label: 'Kod', value: product.stockCode),
                    TerminalPdaInfo(
                      label: 'Fiyat',
                      value: AppFormatters.currency(product.price),
                    ),
                    TerminalPdaInfo(label: 'Birim', value: product.unitName),
                    if (product.unitMultiplier > 1)
                      TerminalPdaInfo(
                        label: 'Koli ici',
                        value: _labelProductPackageText(product),
                      ),
                  ],
                ),
                if (product.barcode.trim().isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  _LabelDocumentFullInfo(
                    label: 'Barkod',
                    value: product.barcode,
                  ),
                ],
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
        ],
      ),
    );
  }

  void _removeLineAt(int index) {
    setState(() {
      final line = _lines.removeAt(index);
      line.dispose();
      _ensureFreshEntryLine();
    });
    _draftSession.scheduleSave();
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

class _LabelDocumentFullInfo extends StatelessWidget {
  const _LabelDocumentFullInfo({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(44),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withAlpha(72),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: const Color(0xFF5F6C7B),
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 1),
          SelectableText(
            value,
            style: theme.textTheme.titleSmall?.copyWith(
              color: const Color(0xFF1C2D40),
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _LabelDocumentLineDraft {
  _LabelDocumentLineDraft({Map<String, dynamic>? draft, this.onChanged})
    : lookupController = TextEditingController() {
    if (draft != null) {
      lookupController.text = draft['lookup']?.toString() ?? '';
      final productJson = _labelDraftMap(draft['selectedProduct']);
      if (productJson != null) {
        selectedProduct = SearchProductLookupItem.fromJson(productJson);
        lookupController.clear();
      }
      lookupStatusMessage = draft['lookupStatusMessage']?.toString();
    }
    lookupController.addListener(_notifyChanged);
  }

  final TextEditingController lookupController;
  final FocusNode lookupFocusNode = FocusNode();
  final VoidCallback? onChanged;
  SearchProductLookupItem? selectedProduct;
  String? lookupStatusMessage;
  bool isLookupStatusLoading = false;
  bool isLookupStatusError = false;

  bool get hasContent =>
      selectedProduct != null || lookupController.text.trim().isNotEmpty;

  void applyProduct(SearchProductLookupItem product) {
    selectedProduct = product;
    lookupController.clear();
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
    lookupFocusNode.dispose();
    lookupController.dispose();
  }

  Map<String, dynamic> toDraftJson() {
    return <String, dynamic>{
      'lookup': lookupController.text,
      'lookupStatusMessage': lookupStatusMessage,
      'selectedProduct': selectedProduct == null
          ? null
          : _searchProductJson(selectedProduct!),
    };
  }

  void _notifyChanged() => onChanged?.call();
}

Map<String, dynamic>? _labelDraftMap(Object? value) {
  return switch (value) {
    final Map<String, dynamic> map => Map<String, dynamic>.from(map),
    final Map map => map.map((key, item) => MapEntry(key.toString(), item)),
    _ => null,
  };
}

String _labelProductPackageText(SearchProductLookupItem product) {
  final quantity = AppFormatters.quantity(product.unitMultiplier);
  final unitName = product.unitName.trim();
  return unitName.isEmpty ? quantity : '$quantity $unitName';
}

Map<String, dynamic> _searchProductJson(SearchProductLookupItem item) {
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
