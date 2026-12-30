import 'dart:async';

import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/inventory_counts/data/inventory_counts_repository.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/inventory_counts/data/models/inventory_count_models.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/offline_inventory_counts/data/models/offline_inventory_count_models.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/offline_inventory_counts/data/offline_inventory_counts_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_picker.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_session.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_product_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/offline_lookup_session.dart';
import 'package:furpa_merkez_terminal/shared/offline/offline_record_status.dart';
import 'package:furpa_merkez_terminal/shared/offline/offline_sync_service.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_controller.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';
import 'package:furpa_merkez_terminal/shared/utils/client_request_id.dart';
import 'package:furpa_merkez_terminal/shared/utils/completed_create_cleanup.dart';
import 'package:furpa_merkez_terminal/shared/utils/create_form_validation.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_document_line_order.dart';
import 'package:furpa_merkez_terminal/shared/utils/terminal_feedback.dart';
import 'package:furpa_merkez_terminal/shared/widgets/barcode_camera_scan_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/section_card.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_create_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_save_summary.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

class OfflineInventoryCountsPage extends StatefulWidget {
  const OfflineInventoryCountsPage({
    super.key,
    required this.offlineRepository,
    required this.onlineRepository,
    required this.accessToken,
    required this.offlineSyncService,
    required this.mobileProductCatalogRepository,
    required this.currentUserId,
    required this.defaultWarehouseNo,
    required this.userWarehouseName,
    this.standalone = false,
    this.useLocalCatalog = false,
    this.draftRepository,
  });

  final OfflineInventoryCountsRepository offlineRepository;
  final InventoryCountsRepository onlineRepository;
  final String accessToken;
  final OfflineSyncService offlineSyncService;
  final MobileProductCatalogLocalRepository mobileProductCatalogRepository;
  final String currentUserId;
  final String defaultWarehouseNo;
  final String userWarehouseName;
  final bool standalone;
  final bool useLocalCatalog;
  final CreateDraftRepository? draftRepository;

  @override
  State<OfflineInventoryCountsPage> createState() =>
      _OfflineInventoryCountsPageState();
}

class _OfflineInventoryCountsPageState
    extends State<OfflineInventoryCountsPage> {
  List<OfflineInventoryCountDraft> _drafts =
      const <OfflineInventoryCountDraft>[];
  bool _isLoading = false;
  String? _errorMessage;
  Set<String> _syncingIds = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_loadDrafts());
  }

  Future<void> _loadDrafts() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final drafts = await widget.offlineRepository.fetchDrafts(
        userId: widget.currentUserId,
        warehouseNo: widget.defaultWarehouseNo,
      );
      if (!mounted) {
        return;
      }

      setState(() {
        _drafts = drafts;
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

  Future<void> _openCreateSheet() async {
    if (_drafts.length >=
        LocalOfflineInventoryCountsRepository.maxDraftsPerScope) {
      final message =
          '${LocalOfflineInventoryCountsRepository.maxDraftsPerScope} bekleyen offline sayim taslagi var. Yeni kayit icin bir taslagi gonderin veya silin.';
      setState(() => _errorMessage = message);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    CreateDraft? formDraft;
    final draftRepository = widget.draftRepository;
    if (draftRepository != null) {
      const moduleKey = 'offline.stok-islemleri.sayim-sonuclari';
      final launch = await showCreateDraftPicker(
        context: context,
        repository: draftRepository,
        moduleKey: moduleKey,
        userId: widget.currentUserId,
        warehouseNo: widget.defaultWarehouseNo,
        createTitle: 'Offline Sayim',
      );
      if (launch == null || !mounted) return;
      formDraft =
          launch.draft ??
          CreateDraft.empty(
            moduleKey: moduleKey,
            userId: widget.currentUserId,
            warehouseNo: widget.defaultWarehouseNo,
            title: 'Offline Sayim',
          );
    }
    if (!mounted) return;
    final draft = await openTerminalCreatePage<OfflineInventoryCountDraft>(
      context: context,
      title: 'Yeni Offline Sayim',
      localSaveOnly: true,
      builder: (context) {
        return OfflineInventoryCountCreateSheet(
          useLocalCatalog: widget.useLocalCatalog,
          onlineRepository: widget.onlineRepository,
          accessToken: widget.accessToken,
          currentUserId: widget.currentUserId,
          defaultWarehouseNo: widget.defaultWarehouseNo,
          mobileProductCatalogRepository: widget.mobileProductCatalogRepository,
          draft: formDraft,
          draftRepository: draftRepository,
        );
      },
      onSubmit: (draft) async {
        await widget.offlineRepository.saveDraft(draft);
        if (formDraft != null) {
          await deleteCompletedDraftBestEffort(
            draftRepository: draftRepository!,
            draftId: formDraft.id,
          );
        }
        await _loadDrafts();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Sayim cihaza kaydedildi. Sunucuya henuz gonderilmedi.',
              ),
            ),
          );
        }
        return true;
      },
    );

    if (draft == null) {
      return;
    }

    await widget.offlineRepository.saveDraft(draft);
    await _loadDrafts();
  }

  Future<void> _deleteDraft(String id) async {
    await widget.offlineRepository.deleteDraft(id);
    await _loadDrafts();
  }

  Future<void> _syncDraft(OfflineInventoryCountDraft draft) async {
    setState(() {
      _syncingIds = <String>{..._syncingIds, draft.id};
      _errorMessage = null;
    });

    try {
      final result = await widget.offlineSyncService.syncInventoryDraft(
        accessToken: widget.accessToken,
        draft: draft,
      );
      await _loadDrafts();

      if (!mounted) {
        return;
      }

      final message = switch (result.status) {
        OfflineDraftSyncResultStatus.synced =>
          '${draft.name.isEmpty ? 'Offline sayim' : draft.name} sunucuya aktarildi.',
        OfflineDraftSyncResultStatus.processing =>
          result.message ?? 'Kayit sonucu henuz kesinlesmedi.',
        OfflineDraftSyncResultStatus.deferred =>
          result.message ??
              'Baglanti yok; kayit kuyrukta beklemeye devam ediyor.',
        OfflineDraftSyncResultStatus.failed =>
          result.message ?? 'Kayit senkronize edilemedi.',
        OfflineDraftSyncResultStatus.cancelled =>
          result.message ??
              'Bu sayim yetkili tarafindan iptal edildi. Mikro evraki olusturulmadi.',
      };

      if (result.status == OfflineDraftSyncResultStatus.failed) {
        unawaited(TerminalFeedback.error());
        setState(() {
          _errorMessage = message;
        });
      } else {
        unawaited(
          result.status == OfflineDraftSyncResultStatus.deferred
              ? TerminalFeedback.warning()
              : TerminalFeedback.success(),
        );
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = userFacingErrorMessage(error);
      });
    } finally {
      if (mounted) {
        setState(() {
          _syncingIds = _syncingIds.where((item) => item != draft.id).toSet();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        top: false,
        bottom: true,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            20 + MediaQuery.paddingOf(context).bottom,
          ),
          children: <Widget>[
            TerminalListHeaderCard(
              title: 'Offline Sayim',
              subtitle:
                  'Internetsiz giris yapabilirsiniz. Cihaza kayit ile sunucuya gonderim ayridir.',
              infoChips: <Widget>[
                TerminalInfoChip(
                  label: 'Varsayilan depo',
                  value:
                      '${widget.defaultWarehouseNo} - ${widget.userWarehouseName}',
                ),
                TerminalInfoChip(
                  label: 'Bekleyen taslak',
                  value: '${_drafts.length}',
                ),
              ],
              filters: const <Widget>[],
              actions: <Widget>[
                FilledButton.icon(
                  onPressed: _openCreateSheet,
                  icon: const Icon(Icons.add_task_rounded),
                  label: const Text('Yeni Offline Sayim'),
                ),
                OutlinedButton.icon(
                  onPressed: _loadDrafts,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Listeyi Yenile'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'Cihazdaki Evraklar',
              subtitle: _isLoading
                  ? 'Yukleniyor...'
                  : '${_drafts.length} taslak bulundu.',
              child: Column(
                children: <Widget>[
                  if (_errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TerminalMessageBlock.error(
                        message: _errorMessage!,
                      ),
                    ),
                  if (_isLoading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 28),
                      child: CircularProgressIndicator(),
                    )
                  else if (_drafts.isEmpty)
                    const TerminalEmptyState(
                      message:
                          'Gonderim bekleyen sayim yok. Yeni ile internetsiz kayit baslatabilirsiniz.',
                    )
                  else
                    ..._drafts.map((draft) {
                      final isSyncing = _syncingIds.contains(draft.id);
                      final isDefinitiveFailure =
                          draft.hasBeenSubmitted &&
                          draft.status == OfflineRecordStatus.failed;

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TerminalPdaDetailPanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              TerminalTitleBadgeRow(
                                title: draft.name.isEmpty
                                    ? 'Adsiz Sayim Taslagi'
                                    : draft.name,
                                badges: <Widget>[
                                  TerminalBadge(
                                    label: !draft.hasBeenSubmitted
                                        ? 'Cihazda Kayitli'
                                        : offlineRecordStatusLabel(
                                            draft.status,
                                          ),
                                  ),
                                  TerminalBadge(
                                    label: '${draft.lines.length} satir',
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              TerminalPdaInfoGrid(
                                items: <TerminalPdaInfo>[
                                  TerminalPdaInfo(
                                    label: 'Belge Trh',
                                    value: AppFormatters.date(
                                      draft.documentDate,
                                    ),
                                  ),
                                  TerminalPdaInfo(
                                    label: 'Olusturma',
                                    value: AppFormatters.dateTime(
                                      draft.createdAt,
                                    ),
                                  ),
                                  if (draft.lastSyncAttemptAt != null)
                                    TerminalPdaInfo(
                                      label: 'Son deneme',
                                      value: AppFormatters.dateTime(
                                        draft.lastSyncAttemptAt!,
                                      ),
                                    ),
                                ],
                              ),
                              if ((draft.lastError ?? '')
                                  .trim()
                                  .isNotEmpty) ...<Widget>[
                                const SizedBox(height: 8),
                                TerminalMessageBlock.error(
                                  message: draft.lastError!,
                                ),
                              ],
                              const SizedBox(height: 12),
                              ...draft.lines.take(5).map((line) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: TerminalPdaDetailPanel(
                                    child: TerminalPdaInfoGrid(
                                      items: <TerminalPdaInfo>[
                                        TerminalPdaInfo(
                                          label: 'Kod',
                                          value: line.stockCode,
                                        ),
                                        TerminalPdaInfo(
                                          label: 'Urun',
                                          value: line.stockName.isEmpty
                                              ? '-'
                                              : line.stockName,
                                        ),
                                        TerminalPdaInfo(
                                          label: 'Miktar',
                                          value: AppFormatters.quantity(
                                            line.quantity,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                              if (draft.lines.length > 5)
                                Text('+ ${draft.lines.length - 5} satir daha'),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: <Widget>[
                                  if (!draft.hasBeenSubmitted)
                                    FilledButton.icon(
                                      onPressed: isSyncing
                                          ? null
                                          : () => _syncDraft(draft),
                                      icon: isSyncing
                                          ? const SizedBox(
                                              height: 16,
                                              width: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Icon(
                                              Icons.cloud_upload_rounded,
                                            ),
                                      label: Text(
                                        isSyncing
                                            ? 'Gonderiliyor...'
                                            : 'Sunucuya Gonder',
                                      ),
                                    ),
                                  if (!draft.hasBeenSubmitted ||
                                      isDefinitiveFailure)
                                    OutlinedButton.icon(
                                      onPressed: isSyncing
                                          ? null
                                          : () => _deleteDraft(draft.id),
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                      ),
                                      label: Text(
                                        isDefinitiveFailure
                                            ? 'Yerel Taslagi Sil'
                                            : 'Sil',
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    if (!widget.standalone) {
      return content;
    }

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(title: const Text('Offline Sayim')),
      body: content,
    );
  }
}

class OfflineInventoryCountCreateSheet extends StatefulWidget {
  const OfflineInventoryCountCreateSheet({
    super.key,
    required this.onlineRepository,
    required this.accessToken,
    required this.currentUserId,
    required this.defaultWarehouseNo,
    required this.mobileProductCatalogRepository,
    this.draft,
    this.useLocalCatalog = false,
    this.draftRepository,
  });

  final InventoryCountsRepository onlineRepository;
  final String accessToken;
  final String currentUserId;
  final String defaultWarehouseNo;
  final MobileProductCatalogLocalRepository mobileProductCatalogRepository;
  final CreateDraft? draft;
  final bool useLocalCatalog;
  final CreateDraftRepository? draftRepository;

  @override
  State<OfflineInventoryCountCreateSheet> createState() =>
      _OfflineInventoryCountCreateSheetState();
}

class _OfflineInventoryCountCreateSheetState
    extends State<OfflineInventoryCountCreateSheet>
    with CreateFormValidation {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  final List<_OfflineLineDraft> _lines = <_OfflineLineDraft>[];
  late final String _draftId;
  late final CreateDraftSession _draftSession;
  late final OfflineLookupSession _lookupSession;
  DateTime _documentDate = DateTime.now();
  String? _errorMessage;
  String? _lastAddedProductKey;
  bool _isProductLookupBusy = false;
  bool _isHeaderExpanded = false;
  final TerminalLineAccordionController _accordionController =
      TerminalLineAccordionController();

  @override
  void initState() {
    super.initState();
    final payload = widget.draft?.payload ?? <String, dynamic>{};
    _lookupSession = OfflineLookupSession(localOnly: widget.useLocalCatalog);
    _draftId =
        payload['clientRequestId']?.toString() ?? generateClientRequestId();
    _nameController.text = payload['name']?.toString() ?? '';
    _documentDate =
        DateTime.tryParse(payload['documentDate']?.toString() ?? '') ??
        _documentDate;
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
      hasContent: () =>
          _nameController.text.trim().isNotEmpty ||
          _lines.any((line) => !_isBlankLine(line)),
      buildTitle: () => _nameController.text.trim().isEmpty
          ? 'Offline Sayim'
          : _nameController.text.trim(),
      buildPayload: () => <String, dynamic>{
        'clientRequestId': _draftId,
        'name': _nameController.text,
        'documentDate': _documentDate.toIso8601String(),
        'lines': _lines.map((line) => line.toJson()).toList(growable: false),
      },
    );
    _draftSession.listenTo([_nameController]);
    for (final row in payload['lines'] as List? ?? const []) {
      if (row is Map) _lines.add(_createLine(Map<String, dynamic>.from(row)));
    }
    if (_lines.isEmpty) _lines.add(_createLine());
  }

  _OfflineLineDraft _createLine([Map<String, dynamic>? payload]) {
    final line = _OfflineLineDraft();
    if (payload != null) {
      for (final field in line.fields.entries) {
        if (payload.containsKey(field.key)) {
          field.value.text = payload[field.key].toString();
        }
      }
      line.unitName = payload['unitName']?.toString() ?? 'ADET';
    }
    _draftSession.listenTo(line.fields.values);
    return line;
  }

  @override
  void dispose() {
    _draftSession.dispose();
    _accordionController.dispose();
    _nameController.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate() async {
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: _documentDate,
      firstDate: DateTime(DateTime.now().year - 2),
      lastDate: DateTime(DateTime.now().year + 2, 12, 31),
    );

    if (pickedDate == null) {
      return;
    }

    setState(() {
      _documentDate = pickedDate;
    });
    _draftSession.scheduleSave();
  }

  Future<void> _searchProduct(_OfflineLineDraft line) async {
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

  Future<void> _searchProductUnlocked(_OfflineLineDraft line) async {
    final query = line.lookupController.text.trim();

    if (query.length < 2) {
      unawaited(TerminalFeedback.warning());
      setState(() {
        _errorMessage =
            'Urun aramak icin en az 2 karakter girin veya barkod okutun.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    List<InventoryCountProductLookupItem> products;
    try {
      products = await _searchProductsWithCatalogFallback(query);
    } catch (error) {
      if (!mounted) {
        return;
      }
      unawaited(TerminalFeedback.warning());
      setState(() {
        _errorMessage =
            '${userFacingErrorMessage(error)} Yerel urun katalogunu ana ekrandan yenileyip tekrar deneyin.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (!mounted) {
      return;
    }

    if (products.isEmpty) {
      unawaited(TerminalFeedback.warning());
      setState(() {
        _errorMessage = _lookupSession.isLocalOnly
            ? offlineProductNotFoundMessage
            : 'Bu aramaya uygun urun bulunamadi.';
      });
      _showFeedback(_errorMessage!, tone: TerminalFeedbackTone.warning);
      _refocusLine(line.lookupFocusNode);
      return;
    }

    InventoryCountProductLookupItem? selected;
    if (products.length == 1) {
      selected = products.single;
    } else {
      selected =
          await showTerminalProductSelectionSheet<
            InventoryCountProductLookupItem
          >(
            context: context,
            items: products,
            reloadItems: ({required bool includeDelisted}) =>
                _searchProductsWithCatalogFallback(
                  query,
                  includeDelisted: includeDelisted,
                ),
            itemBuilder: (context, item, onSelect) => ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 2,
              ),
              title: Text(
                item.displayLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                item.barcode.isEmpty ? '-' : item.barcode,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: item.needsStatusAttention
                  ? const Icon(Icons.warning_amber_rounded)
                  : null,
              onTap: onSelect,
            ),
          );
    }

    if (selected == null) {
      _refocusLine(line.lookupFocusNode);
      return;
    }
    final pickedProduct = selected;

    if (_increasePendingQuantityIfSameProduct(line, pickedProduct)) {
      _refocusLine(line.lookupFocusNode);
      return;
    }

    final entryLine = await _commitPendingEntryBeforeNextProduct(line);
    if (entryLine == null) {
      return;
    }

    setState(() {
      entryLine.applyLookup(pickedProduct);
      entryLine.lookupController.clear();
      _errorMessage = null;
    });
    unawaited(TerminalFeedback.success());
    _refocusLine(entryLine.lookupFocusNode);
  }

  Future<List<InventoryCountProductLookupItem>>
  _searchProductsWithCatalogFallback(
    String query, {
    bool includeDelisted = true,
  }) async {
    return _lookupSession.search(
      remote: () => widget.onlineRepository.searchProducts(
        accessToken: widget.accessToken,
        warehouseNo: widget.defaultWarehouseNo,
        query: query,
        includeDelisted: includeDelisted,
      ),
      local: () async {
        final catalogItems = await widget.mobileProductCatalogRepository
            .searchProducts(
              warehouseNo: widget.defaultWarehouseNo,
              query: query,
            );
        return catalogItems
            .map((item) => item.toInventoryCountProductLookupItem())
            .where((item) => includeDelisted || !item.needsStatusAttention)
            .toList(growable: false);
      },
    );
  }

  Future<void> _scanProductWithCamera(_OfflineLineDraft line) async {
    if (!supportsCameraBarcodeScanning) {
      unawaited(TerminalFeedback.warning());
      setState(() {
        _errorMessage = 'Bu cihazda kamera ile barkod okutma desteklenmiyor.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    final barcode = await openBarcodeCameraScanner(
      context,
      title: 'Offline Sayim Kamerasi',
      subtitle: 'Barkodu okutun; bulunan deger urun aramasina aktarilacak.',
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
      _errorMessage = null;
    });

    await _searchProduct(line);
  }

  bool _applyProductToLine(
    _OfflineLineDraft line,
    InventoryCountProductLookupItem product,
  ) {
    final existingLine = _findDuplicateLine(
      currentLine: line,
      barcode: product.barcode,
      stockCode: product.stockCode,
    );

    if (existingLine == null) {
      line.applyLookup(product);
      return false;
    }

    existingLine.quantityController.text = productEntryController
        .mergedQuantityText(
          existingQuantityText: existingLine.quantityController.text,
          incomingQuantityText: line.quantityController.text,
          unitMultiplier: product.matchedUnitMultiplier,
        );
    _recycleMergedLine(line);
    return true;
  }

  _OfflineLineDraft? _findDuplicateLine({
    required _OfflineLineDraft currentLine,
    required String barcode,
    required String stockCode,
  }) {
    final targetKey = _productIdentity(barcode: barcode, stockCode: stockCode);
    if (targetKey == null) {
      return null;
    }

    for (final candidate in _lines) {
      if (identical(candidate, currentLine)) {
        continue;
      }

      final candidateKey = _productIdentity(
        barcode: candidate.barcodeController.text,
        stockCode: candidate.stockCodeController.text,
      );
      if (candidateKey == targetKey) {
        return candidate;
      }
    }

    return null;
  }

  void _recycleMergedLine(_OfflineLineDraft line) {
    final lineIndex = _lines.indexOf(line);
    line.dispose();

    if (lineIndex == 0) {
      _lines[lineIndex] = _createLine();
      return;
    }

    _lines.removeAt(lineIndex);
  }

  void _ensureFreshEntryLine() {
    if (_lines.isEmpty || !_isBlankLine(_lines.first)) {
      _lines.insert(0, _createLine());
    }
    _draftSession.scheduleSave();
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

  bool _isBlankLine(_OfflineLineDraft line) {
    return line.stockCodeController.text.trim().isEmpty;
  }

  bool _increasePendingQuantityIfSameProduct(
    _OfflineLineDraft line,
    InventoryCountProductLookupItem product,
  ) {
    if (!_isSameProduct(line, product)) {
      return false;
    }

    final increment = _unitMultiplierQuantity(product.matchedUnitMultiplier);
    final totalQuantity = line.quantity + increment;
    setState(() {
      line.quantityController.text = _formatQuantity(totalQuantity);
      line.lookupController.clear();
      _errorMessage = null;
    });
    unawaited(TerminalFeedback.success());
    _showCountedTotal(product, totalQuantity);
    return true;
  }

  Future<_OfflineLineDraft?> _commitPendingEntryBeforeNextProduct(
    _OfflineLineDraft line,
  ) async {
    if (_isBlankLine(line)) {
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
    _OfflineLineDraft line,
    InventoryCountProductLookupItem product,
  ) {
    return productEntryController.isSameProduct(
      firstStockCode: line.stockCodeController.text,
      firstBarcode: line.barcodeController.text,
      secondStockCode: product.stockCode,
      secondBarcode: product.barcode,
    );
  }

  double? _existingQuantityForProduct(_OfflineLineDraft currentLine) {
    final existingLine = _findDuplicateLine(
      currentLine: currentLine,
      barcode: currentLine.barcodeController.text,
      stockCode: currentLine.stockCodeController.text,
    );
    return existingLine?.quantity;
  }

  Future<bool> _confirmDuplicateIncrease(
    _OfflineLineDraft line,
    InventoryCountProductLookupItem product,
  ) async {
    final existingLine = _findDuplicateLine(
      currentLine: line,
      barcode: product.barcode,
      stockCode: product.stockCode,
    );
    final key = _productIdentity(
      barcode: product.barcode,
      stockCode: product.stockCode,
    );
    if (existingLine == null ||
        key == null ||
        !productEntryController.shouldConfirmDuplicateIncrease(
          existingQuantityText: existingLine.quantityController.text,
          productKey: key,
          lastAddedProductKey: _lastAddedProductKey,
        )) {
      return true;
    }

    unawaited(TerminalFeedback.warning());
    final existingQuantity = existingLine.quantity;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Urun listede var'),
          content: Text(
            '${product.stockName} daha once eklenmis. Mevcut toplam '
            '${AppFormatters.quantity(existingQuantity)} ${product.unitName}. '
            'Miktar artirilsin mi?',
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

  double _totalQuantityForProduct(InventoryCountProductLookupItem product) {
    return _lines.fold<double>(0, (total, candidate) {
      if (!_isSameProduct(candidate, product)) {
        return total;
      }
      return total + candidate.quantity;
    });
  }

  void _showCountedTotal(
    InventoryCountProductLookupItem product,
    double totalQuantity,
  ) {
    _showFeedback(
      '${product.stockName}: toplam '
      '${AppFormatters.quantity(totalQuantity)} ${product.unitName} sayildi.',
      tone: TerminalFeedbackTone.success,
    );
  }

  void _rememberAddedProduct(InventoryCountProductLookupItem product) {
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

  Future<void> _commitEntryLine(_OfflineLineDraft line) async {
    if (_isBlankLine(line)) {
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (line.quantity <= 0) {
      unawaited(TerminalFeedback.warning());
      setState(() {
        _errorMessage = 'Miktar sifirdan buyuk olmali.';
      });
      return;
    }

    final product = _productFromLine(line);
    if (!await _confirmDuplicateIncrease(line, product)) {
      return;
    }

    var mergedIntoExisting = false;
    setState(() {
      mergedIntoExisting = _applyProductToLine(line, product);
      _ensureFreshEntryLine();
      _errorMessage = null;
    });
    _focusFreshEntryLine();
    _rememberAddedProduct(product);
    unawaited(TerminalFeedback.success());
    if (mergedIntoExisting) {
      _showCountedTotal(product, _totalQuantityForProduct(product));
    }
  }

  void _cancelPendingEntryLine(_OfflineLineDraft line) {
    setState(() {
      line.clear();
      _errorMessage = null;
    });
    _refocusLine(line.lookupFocusNode);
  }

  List<_OfflineLineDraft> _committedLines() {
    return oldestEntryFirst(<_OfflineLineDraft>[
      for (var index = 0; index < _lines.length; index++)
        if (index != 0 && !_isBlankLine(_lines[index])) _lines[index],
    ]);
  }

  InventoryCountProductLookupItem _productFromLine(_OfflineLineDraft line) {
    return InventoryCountProductLookupItem(
      stockCode: line.stockCodeController.text.trim(),
      stockName: line.stockNameController.text.trim(),
      barcode: line.barcodeController.text.trim(),
      unitName: line.unitName,
      unitMultiplier: line.unitMultiplier,
      matchedUnitMultiplier: line.matchedUnitMultiplier,
      warehouseNo: int.tryParse(widget.defaultWarehouseNo) ?? 0,
      price: 0,
      isGoodsAcceptanceBlocked: false,
    );
  }

  void _showFeedback(
    String message, {
    TerminalFeedbackTone tone = TerminalFeedbackTone.info,
  }) => TerminalFeedback.showMessage(context, message, tone: tone);

  Future<void> _submit() async {
    final form = _formKey.currentState;

    if (form == null || !validateCreateForm(_formKey)) {
      return;
    }

    if (_hasPendingEntryLine) {
      unawaited(TerminalFeedback.warning());
      setState(() {
        _errorMessage = 'Secilen urunu once Ekle ile listeye alin.';
      });
      return;
    }

    final activeLines = _committedLines();

    if (activeLines.isEmpty) {
      unawaited(TerminalFeedback.warning());
      setState(() {
        _errorMessage = 'En az bir urun satiri ekleyin.';
      });
      return;
    }

    for (var index = 0; index < activeLines.length; index += 1) {
      final line = activeLines[index];
      if (line.stockCodeController.text.trim().isEmpty) {
        _accordionController.expand(ObjectKey(line));
        unawaited(TerminalFeedback.warning());
        setState(() {
          _errorMessage = '${index + 1}. satir icin urun secin.';
        });
        return;
      }
      if (line.quantity <= 0) {
        _accordionController.expand(ObjectKey(line));
        unawaited(TerminalFeedback.warning());
        setState(() {
          _errorMessage =
              '${index + 1}. satir icin miktar sifirdan buyuk olmali.';
        });
        return;
      }
      if (line.quantity > terminalCreateMaximumQuantity) {
        _accordionController.expand(ObjectKey(line));
        unawaited(TerminalFeedback.warning());
        setState(() {
          _errorMessage =
              '${index + 1}. satir icin miktar en fazla ${terminalCreateMaximumQuantity.toInt()} olabilir.';
        });
        return;
      }
    }

    final draft = OfflineInventoryCountDraft(
      id: _draftId,
      userId: widget.currentUserId,
      warehouseNo: widget.defaultWarehouseNo,
      name: _nameController.text.trim(),
      documentDate: _documentDate,
      createdAt: DateTime.now(),
      status: OfflineRecordStatus.pending,
      lastSyncAttemptAt: null,
      lastError: null,
      lines: activeLines
          .map(
            (line) => OfflineInventoryCountLine(
              stockCode: line.stockCodeController.text.trim(),
              stockName: line.stockNameController.text.trim(),
              barcode: line.barcodeController.text.trim(),
              quantity: line.quantity,
              unitPointer: 1,
            ),
          )
          .toList(growable: false),
    );
    final completed = await TerminalCreateSubmitScope.submit(
      context,
      draft,
      summary: TerminalSaveSummary(
        operation: 'Stok Sayımı',
        lineCount: activeLines.length,
        localOnly: true,
        details: {
          'Depo': widget.defaultWarehouseNo,
          'Sayım': _nameController.text.trim(),
          'Miktar': TerminalSaveSummary.quantities([
            for (final l in activeLines) (l.quantity, l.unitName),
          ]),
        },
      ),
      prepare: _draftSession.complete,
    );
    if (!completed) _draftSession.resumeAfterFailedSubmit();
    if (completed) {
      unawaited(TerminalFeedback.success());
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasPendingEntry = _lines.isNotEmpty && !_isBlankLine(_lines.first);
    final nameText = _nameController.text.trim();
    final canCollapseHeader =
        nameText.isNotEmpty &&
        (_filledLineIndexes().isNotEmpty || hasPendingEntry);
    final showCompactHeader = canCollapseHeader && !_isHeaderExpanded;

    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
        child: Form(
          key: _formKey,
          autovalidateMode: createFormAutovalidateMode,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TerminalSheetHeader(
                title: 'Yeni Offline Sayim',
                badges: <Widget>[
                  TerminalLineCountBadge(count: _filledLineIndexes().length),
                ],
                padding: EdgeInsets.zero,
              ),
              const SizedBox(height: 4),
              TerminalCreateInputDock(
                padding: EdgeInsets.zero,
                compactChild: _buildEntryLineCard(),
                children: <Widget>[
                  if (canCollapseHeader) ...<Widget>[
                    TerminalCollapsibleHeaderSummary(
                      icon: Icons.inventory_outlined,
                      title: nameText,
                      subtitle: AppFormatters.date(_documentDate),
                      expanded: _isHeaderExpanded,
                      onTap: () => setState(
                        () => _isHeaderExpanded = !_isHeaderExpanded,
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                  if (!showCompactHeader) ...<Widget>[
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final nameField = TextFormField(
                          controller: _nameController,
                          decoration: const InputDecoration(
                            labelText: 'Sayim Adi',
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                          validator: (value) {
                            if ((value ?? '').trim().isEmpty) {
                              return 'Sayim adi zorunludur.';
                            }
                            return null;
                          },
                        );
                        final dateButton = TerminalFilterButton(
                          label: 'Belge Tarihi',
                          value: AppFormatters.date(_documentDate),
                          onPressed: _pickDate,
                        );

                        if (constraints.maxWidth < 260) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              nameField,
                              const SizedBox(height: 4),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: dateButton,
                              ),
                            ],
                          );
                        }

                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Expanded(child: nameField),
                            const SizedBox(width: 6),
                            dateButton,
                          ],
                        );
                      },
                    ),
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
                      label: const Text('Cihaza Kaydet'),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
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
        return '${line.stockNameController.text} '
            '${line.stockCodeController.text} ${line.barcodeController.text}';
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

  Widget _buildLineCard(int index) {
    final line = _lines[index];
    final isEntrySlot = index == 0;
    final isFreshEntry = isEntrySlot && _isBlankLine(line);
    final isPendingEntry = isEntrySlot && !_isBlankLine(line);
    final displayLineNo = _lines
        .take(index + 1)
        .where((item) => _lines.indexOf(item) != 0 && !_isBlankLine(item))
        .length;

    if (isPendingEntry) {
      final existingQuantity = _existingQuantityForProduct(line);
      return ProductDraftEntryPanel(
        stockCode: line.stockCodeController.text.trim(),
        stockName: line.stockNameController.text.trim().isEmpty
            ? 'Urun secilmedi'
            : line.stockNameController.text.trim(),
        quantityController: line.quantityController,
        unitLabel: line.unitName,
        packageLabel: line.unitMultiplier > 1
            ? AppFormatters.quantity(line.unitMultiplier)
            : null,
        barcode: line.barcodeController.text.trim(),
        extraInfo: <TerminalPdaInfo>[
          if (existingQuantity != null)
            TerminalPdaInfo(
              label: 'Listede',
              value:
                  '${AppFormatters.quantity(existingQuantity)} ${line.unitName}',
            ),
        ],
        onConfirm: () => _commitEntryLine(line),
        onCancel: () => _cancelPendingEntryLine(line),
        scanRow: TerminalResponsiveLookupRow(
          field: TerminalSubmitOnTab(
            enabled: !_isProductLookupBusy,
            onSubmit: () => _searchProduct(line),
            child: TextField(
              controller: line.lookupController,
              focusNode: line.lookupFocusNode,
              enabled: !_isProductLookupBusy,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _searchProduct(line),
              decoration: const InputDecoration(
                labelText: 'Barkod okut / urun degistir',
              ),
            ),
          ),
          action: FilledButton.icon(
            onPressed: _isProductLookupBusy ? null : () => _searchProduct(line),
            icon: const Icon(Icons.search_rounded),
            label: const Text('Bul'),
          ),
          trailingAction: IconButton.filledTonal(
            onPressed: _isProductLookupBusy
                ? null
                : () => _scanProductWithCamera(line),
            tooltip: 'Kamera ile oku',
            icon: const Icon(Icons.photo_camera_back_rounded),
          ),
        ),
        quantityValidator: (_) {
          if (line.quantity <= 0) {
            return 'Miktar > 0';
          }
          return null;
        },
      );
    }

    if (!isFreshEntry) {
      return TerminalCompactProductLineCard(
        key: ObjectKey(line),
        lineNo: displayLineNo,
        stockCode: line.stockCodeController.text.trim(),
        stockName: line.stockNameController.text.trim().isEmpty
            ? 'Urun secilmedi'
            : line.stockNameController.text.trim(),
        quantityController: line.quantityController,
        unitLabel: line.unitName,
        packageLabel: line.unitMultiplier > 1
            ? AppFormatters.quantity(line.unitMultiplier)
            : null,
        barcode: line.barcodeController.text.trim(),
        highlightOnMount: displayLineNo == 1,
        canDelete: _lines.length > 1,
        onDelete: _lines.length > 1 ? () => _removeLineAt(index) : null,
        onMinimumReached: _lines.length > 1 ? () => _removeLineAt(index) : null,
      );
    }

    return TerminalPdaLineCard(
      title: 'Giris satiri',
      subtitle: line.stockNameController.text.trim().isEmpty
          ? 'Okutmaya hazir'
          : line.stockNameController.text.trim(),
      isEntryLine: true,
      leading: Icon(
        Icons.qr_code_scanner_rounded,
        color: Theme.of(context).colorScheme.primary,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          TerminalResponsiveLookupRow(
            field: TerminalSubmitOnTab(
              enabled: !_isProductLookupBusy,
              onSubmit: () => _searchProduct(line),
              child: TextField(
                controller: line.lookupController,
                focusNode: line.lookupFocusNode,
                enabled: !_isProductLookupBusy,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _searchProduct(line),
                decoration: const InputDecoration(
                  labelText: 'Barkod / stok / urun',
                ),
              ),
            ),
            action: FilledButton.icon(
              onPressed: _isProductLookupBusy
                  ? null
                  : () => _searchProduct(line),
              icon: const Icon(Icons.search_rounded),
              label: const Text('Bul'),
            ),
            trailingAction: IconButton.filledTonal(
              onPressed: _isProductLookupBusy
                  ? null
                  : () => _scanProductWithCamera(line),
              tooltip: 'Kamera ile oku',
              icon: const Icon(Icons.photo_camera_back_rounded),
            ),
          ),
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
  }
}

class _OfflineLineDraft {
  _OfflineLineDraft()
    : lookupController = TextEditingController(),
      stockCodeController = TextEditingController(),
      stockNameController = TextEditingController(),
      barcodeController = TextEditingController(),
      quantityController = TextEditingController(),
      unitPointerController = TextEditingController(text: '1'),
      unitMultiplierController = TextEditingController(text: '1'),
      matchedUnitMultiplierController = TextEditingController(text: '1');

  final TextEditingController lookupController;
  final TextEditingController stockCodeController;
  final TextEditingController stockNameController;
  final TextEditingController barcodeController;
  final TextEditingController quantityController;
  final TextEditingController unitPointerController;
  final TextEditingController unitMultiplierController;
  final TextEditingController matchedUnitMultiplierController;
  final FocusNode lookupFocusNode = FocusNode();
  String unitName = 'ADET';

  Map<String, TextEditingController> get fields => {
    'lookup': lookupController,
    'stockCode': stockCodeController,
    'stockName': stockNameController,
    'barcode': barcodeController,
    'quantity': quantityController,
    'unitPointer': unitPointerController,
    'unitMultiplier': unitMultiplierController,
    'matchedUnitMultiplier': matchedUnitMultiplierController,
  };

  Map<String, dynamic> toJson() => {
    for (final field in fields.entries) field.key: field.value.text,
    'unitName': unitName,
  };

  double get quantity => _readDouble(quantityController.text, fallback: 0);
  int get unitPointer => _readInt(unitPointerController.text, fallback: 1);
  double get unitMultiplier =>
      _readDouble(unitMultiplierController.text, fallback: 1);
  double get matchedUnitMultiplier =>
      _readDouble(matchedUnitMultiplierController.text, fallback: 1);

  void applyLookup(InventoryCountProductLookupItem product) {
    stockCodeController.text = product.stockCode;
    stockNameController.text = product.stockName;
    barcodeController.text = product.barcode;
    unitName = product.unitName.trim().isEmpty ? 'ADET' : product.unitName;
    unitPointerController.text = '1';
    unitMultiplierController.text = _formatQuantity(
      _unitMultiplierQuantity(product.unitMultiplier),
    );
    matchedUnitMultiplierController.text = _formatQuantity(
      _unitMultiplierQuantity(product.matchedUnitMultiplier),
    );
    lookupController.clear();
    if (quantityController.text.trim().isEmpty) {
      quantityController.text = _formatQuantity(
        _unitMultiplierQuantity(product.matchedUnitMultiplier),
      );
    }
  }

  void clear() {
    lookupController.clear();
    stockCodeController.clear();
    stockNameController.clear();
    barcodeController.clear();
    quantityController.clear();
    unitName = 'ADET';
    unitPointerController.text = '1';
    unitMultiplierController.text = '1';
    matchedUnitMultiplierController.text = '1';
  }

  void dispose() {
    lookupFocusNode.dispose();
    lookupController.dispose();
    stockCodeController.dispose();
    stockNameController.dispose();
    barcodeController.dispose();
    quantityController.dispose();
    unitPointerController.dispose();
    unitMultiplierController.dispose();
    matchedUnitMultiplierController.dispose();
  }
}

String? _productIdentity({required String barcode, required String stockCode}) {
  return productEntryController.productIdentity(
    barcode: barcode,
    stockCode: stockCode,
  );
}

double _unitMultiplierQuantity(double unitMultiplier) {
  return productEntryController.unitMultiplierQuantity(unitMultiplier);
}

String _formatQuantity(double value) {
  final fixed = value.toStringAsFixed(6);
  final normalized = fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  return normalized.replaceAll('.', ',');
}

double _readDouble(String value, {required double fallback}) {
  return double.tryParse(value.trim().replaceAll(',', '.')) ?? fallback;
}

int _readInt(String value, {required int fallback}) {
  return int.tryParse(value.trim()) ?? fallback;
}
