import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/data/company_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/presentation/company_acceptance_product_rules.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/presentation/widgets/receipt_line_summary.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/company_acceptances/presentation/widgets/similar_receipt_dialog.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/offline_company_acceptances/data/models/offline_company_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/offline_company_acceptances/data/offline_company_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/features/order_operations/given_company_orders/data/given_company_orders_repository.dart';
import 'package:furpa_merkez_terminal/features/order_operations/given_company_orders/data/models/given_company_order_models.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_picker.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_session.dart';
import 'package:furpa_merkez_terminal/shared/form_memory/remembered_form_values.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_customer_catalog_repository.dart';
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

class OfflineCompanyAcceptancesPage extends StatefulWidget {
  const OfflineCompanyAcceptancesPage({
    super.key,
    required this.offlineRepository,
    required this.onlineRepository,
    required this.ordersRepository,
    required this.accessToken,
    required this.offlineSyncService,
    required this.mobileCustomerCatalogRepository,
    required this.mobileProductCatalogRepository,
    required this.currentUserId,
    required this.defaultWarehouseNo,
    required this.userWarehouseName,
    this.standalone = false,
    this.useLocalCatalog = false,
    this.draftRepository,
  });

  final OfflineCompanyAcceptancesRepository offlineRepository;
  final CompanyAcceptancesRepository onlineRepository;
  final GivenCompanyOrdersRepository ordersRepository;
  final String accessToken;
  final OfflineSyncService offlineSyncService;
  final MobileCustomerCatalogLocalRepository mobileCustomerCatalogRepository;
  final MobileProductCatalogLocalRepository mobileProductCatalogRepository;
  final String currentUserId;
  final String defaultWarehouseNo;
  final String userWarehouseName;
  final bool standalone;
  final bool useLocalCatalog;
  final CreateDraftRepository? draftRepository;

  @override
  State<OfflineCompanyAcceptancesPage> createState() =>
      _OfflineCompanyAcceptancesPageState();
}

class _OfflineCompanyAcceptancesPageState
    extends State<OfflineCompanyAcceptancesPage> {
  List<OfflineCompanyAcceptanceDraft> _drafts =
      const <OfflineCompanyAcceptanceDraft>[];
  bool _isLoading = false;
  String? _errorMessage;
  Set<String> _syncingIds = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_loadDrafts());
  }

  Future<void> _loadDrafts({bool showLoading = true}) async {
    if (showLoading) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final fetchedDrafts = await widget.offlineRepository.fetchDrafts(
        userId: widget.currentUserId,
        warehouseNo: widget.defaultWarehouseNo,
      );
      final drafts = <OfflineCompanyAcceptanceDraft>[];
      for (final draft in fetchedDrafts) {
        if (!draft.hasDocumentIdentityConflict) {
          drafts.add(draft);
          continue;
        }

        try {
          await widget.offlineRepository.deleteDraft(draft.id);
        } catch (_) {
          drafts.add(draft);
        }
      }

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
        LocalOfflineCompanyAcceptancesRepository.maxDraftsPerScope) {
      final message =
          '${LocalOfflineCompanyAcceptancesRepository.maxDraftsPerScope} bekleyen offline mal kabul taslagi var. Yeni kayit icin bir taslagi gonderin veya silin.';
      setState(() => _errorMessage = message);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    CreateDraft? formDraft;
    final draftRepository = widget.draftRepository;
    if (draftRepository != null) {
      const moduleKey = 'offline.mal-kabul-islemleri.firma-mal-kabulleri';
      final launch = await showCreateDraftPicker(
        context: context,
        repository: draftRepository,
        moduleKey: moduleKey,
        userId: widget.currentUserId,
        warehouseNo: widget.defaultWarehouseNo,
        createTitle: 'Offline Firma Mal Kabul',
      );
      if (launch == null || !mounted) return;
      formDraft =
          launch.draft ??
          CreateDraft.empty(
            moduleKey: moduleKey,
            userId: widget.currentUserId,
            warehouseNo: widget.defaultWarehouseNo,
            title: 'Offline Firma Mal Kabul',
          );
    }
    if (!mounted) return;
    final draft = await openTerminalCreatePage<OfflineCompanyAcceptanceDraft>(
      context: context,
      title: 'Yeni Offline Mal Kabul',
      localSaveOnly: true,
      builder: (context) {
        return _OfflineCompanyAcceptanceCreateSheet(
          useLocalCatalog: widget.useLocalCatalog,
          repository: widget.onlineRepository,
          ordersRepository: widget.ordersRepository,
          accessToken: widget.accessToken,
          currentUserId: widget.currentUserId,
          defaultWarehouseNo: widget.defaultWarehouseNo,
          mobileCustomerCatalogRepository:
              widget.mobileCustomerCatalogRepository,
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
        unawaited(
          RememberedFormValuesRepository().rememberAll(
            warehouseNo: widget.defaultWarehouseNo,
            values: <RememberedFormField, String>{
              RememberedFormField.deliverer: draft.deliverer,
              RememberedFormField.receiver: draft.receiver,
            },
          ),
        );
        await _loadDrafts();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Mal kabul cihaza kaydedildi. Sunucuya henuz gonderilmedi.',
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
    unawaited(
      RememberedFormValuesRepository().rememberAll(
        warehouseNo: widget.defaultWarehouseNo,
        values: <RememberedFormField, String>{
          RememberedFormField.deliverer: draft.deliverer,
          RememberedFormField.receiver: draft.receiver,
        },
      ),
    );
    await _loadDrafts();
  }

  Future<void> _deleteDraft(String id) async {
    await widget.offlineRepository.deleteDraft(id);
    await _loadDrafts();
  }

  Future<void> _copyResultReview(OfflineCompanyAcceptanceDraft draft) async {
    await Clipboard.setData(
      ClipboardData(
        text: <String>[
          'Belge: ${draft.documentLabel}',
          'Depo: ${draft.warehouseNo}',
          'Cari: ${draft.customerCode}',
          'clientRequestId: ${draft.effectiveClientRequestId}',
          'Hata: ${draft.errorCode ?? ''}',
          if ((draft.correlationId ?? '').isNotEmpty)
            'Destek kodu: ${draft.correlationId}',
          draft.lastError ?? '',
        ].join('\n'),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Inceleme bilgisi kopyalandi.')),
    );
  }

  Future<void> _syncDraft(
    OfflineCompanyAcceptanceDraft draft, {
    bool statusCheckOnly = false,
    bool recheckExisting = false,
  }) async {
    setState(() {
      _syncingIds = <String>{..._syncingIds, draft.id};
      _errorMessage = null;
    });

    try {
      final result = await widget.offlineSyncService.syncCompanyAcceptanceDraft(
        accessToken: widget.accessToken,
        draft: draft,
        manualRetry: !statusCheckOnly,
        confirmSeparateDelivery: (detail) => mounted
            ? confirmSeparateDelivery(
                context,
                documentLabel: draft.documentLabel,
                detail: detail,
              )
            : Future.value(false),
        statusCheckOnly: statusCheckOnly,
        recheckExisting: recheckExisting,
      );
      if (!mounted) return;
      await _loadDrafts();

      if (!mounted) {
        return;
      }

      final message = switch (result.status) {
        OfflineDraftSyncResultStatus.synced =>
          draft.documentLabel.isEmpty
              ? 'Offline firma mal kabul taslagi sunucuya aktarildi.'
              : '${draft.documentLabel} sunucuya aktarildi.',
        OfflineDraftSyncResultStatus.processing =>
          result.message ?? 'Kayit sonucu henuz kesinlesmedi.',
        OfflineDraftSyncResultStatus.deferred =>
          result.message ??
              'Baglanti yok; kayit kuyrukta beklemeye devam ediyor.',
        OfflineDraftSyncResultStatus.failed =>
          result.message ?? 'Kayit senkronize edilemedi.',
        OfflineDraftSyncResultStatus.cancelled =>
          result.message ??
              'Bu mal kabul yetkili tarafindan iptal edildi. Mikro evraki olusturulmadi.',
      };

      if (result.status == OfflineDraftSyncResultStatus.failed &&
          !statusCheckOnly) {
        setState(() {
          _errorMessage = message;
        });
      } else {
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

  Widget _buildDraftTitleRow({
    required OfflineCompanyAcceptanceDraft draft,
    required String title,
  }) {
    final isDefinitiveFailure =
        draft.hasBeenSubmitted && draft.retryable == false;
    final isChecking = draft.status == OfflineRecordStatus.syncing;
    final statusLabel = !draft.hasBeenSubmitted
        ? 'Cihazda Kayitli'
        : isDefinitiveFailure
        ? 'Kaydedilemedi'
        : isChecking
        ? 'Mikro kontrol ediliyor'
        : 'Sonuc Bekleniyor';
    final statusColor = isDefinitiveFailure
        ? Theme.of(context).colorScheme.error
        : isChecking
        ? const Color(0xFF8A5A00)
        : Theme.of(context).colorScheme.primary;
    final statusBackground = isDefinitiveFailure
        ? Theme.of(context).colorScheme.errorContainer
        : isChecking
        ? const Color(0xFFFFE8A3)
        : null;
    final titleText = Text(
      title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(
        context,
      ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
    );

    final statusBadge = TerminalBadge(
      label: statusLabel,
      icon: isDefinitiveFailure
          ? Icons.error_outline_rounded
          : isChecking
          ? Icons.cloud_sync_rounded
          : null,
      backgroundColor: statusBackground,
      foregroundColor: statusColor,
    );
    final lineCountBadge = TerminalBadge(label: '${draft.lines.length} satir');

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 360) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              titleText,
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[statusBadge, lineCountBadge],
              ),
            ],
          );
        }

        return Row(
          children: <Widget>[
            Expanded(child: titleText),
            statusBadge,
            const SizedBox(width: 8),
            lineCountBadge,
          ],
        );
      },
    );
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
              title: 'Offline Firma Mal Kabul',
              subtitle:
                  'Cihaz katalogu ile internetsiz giris. Sunucu kontrolleri gonderimde yapilir.',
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
                  label: const Text('Yeni Offline Mal Kabul'),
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
                          'Gonderim bekleyen mal kabul yok. Yeni ile internetsiz kayit baslatabilirsiniz.',
                    )
                  else
                    ..._drafts.map((draft) {
                      final isDefinitiveFailure =
                          draft.hasBeenSubmitted && draft.retryable == false;
                      final needsResultReview =
                          draft.errorCode == 'LOCAL_CREATE_RESULT_MISMATCH';
                      final isSyncing = _syncingIds.contains(draft.id);
                      final title = draft.documentLabel.isEmpty
                          ? draft.customerCode
                          : draft.documentLabel;
                      final customerLabel =
                          draft.customerDisplayName.trim().isEmpty
                          ? draft.customerCode
                          : draft.customerDisplayName;

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TerminalPdaDetailPanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              _buildDraftTitleRow(draft: draft, title: title),
                              const SizedBox(height: 8),
                              TerminalPdaInfoGrid(
                                items: <TerminalPdaInfo>[
                                  TerminalPdaInfo(
                                    label: 'Cari',
                                    value: customerLabel,
                                  ),
                                  TerminalPdaInfo(
                                    label: 'Belge',
                                    value: AppFormatters.date(
                                      draft.documentDate,
                                    ),
                                  ),
                                  TerminalPdaInfo(
                                    label: 'Hareket',
                                    value: AppFormatters.date(
                                      draft.movementDate,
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
                                if (isSyncing)
                                  TerminalMessageBlock.loading(
                                    message: draft.lastError!,
                                  )
                                else if (isDefinitiveFailure)
                                  TerminalMessageBlock.error(
                                    message: draft.lastError!,
                                  )
                                else
                                  TerminalMessageBlock.info(
                                    message: draft.lastError!,
                                  ),
                              ],
                              if (isDefinitiveFailure) ...<Widget>[
                                const SizedBox(height: 8),
                                const TerminalMessageBlock.info(
                                  message:
                                      'Bu evrak guvenlik nedeniyle yeniden '
                                      'gonderilmedi. Bilgiler cihazda taslak '
                                      'olarak korunur; diger islemlere devam '
                                      'edebilirsiniz.',
                                ),
                              ],
                              if (draft.description
                                  .trim()
                                  .isNotEmpty) ...<Widget>[
                                const SizedBox(height: 8),
                                TerminalMessageBlock.info(
                                  message: draft.description,
                                ),
                              ],
                              const SizedBox(height: 12),
                              ...draft.lines.take(5).map((line) {
                                final label = line.stockName.trim().isEmpty
                                    ? line.stockCode
                                    : '${line.stockCode} - ${line.stockName}';
                                final extras = <String>[
                                  'Irsaliye ${AppFormatters.quantity(line.dispatchQuantity)}',
                                  'Sayilan ${AppFormatters.quantity(line.acceptedQuantity)}',
                                  if (line.returnQuantity > 0)
                                    'Iade ${AppFormatters.quantity(line.returnQuantity)}',
                                  if ((line.orderGuid ?? '').trim().isNotEmpty)
                                    'Siparisli',
                                ].join(' | ');

                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: TerminalPdaDetailPanel(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          label,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w800,
                                              ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(extras),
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
                                  if (needsResultReview) ...<Widget>[
                                    OutlinedButton.icon(
                                      onPressed: isSyncing
                                          ? null
                                          : () => _syncDraft(
                                              draft,
                                              statusCheckOnly: true,
                                            ),
                                      icon: const Icon(Icons.refresh_rounded),
                                      label: const Text('Sonucu Kontrol Et'),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: () => _copyResultReview(draft),
                                      icon: const Icon(Icons.copy_rounded),
                                      label: const Text(
                                        'Inceleme Bilgisini Kopyala',
                                      ),
                                    ),
                                  ] else if (isDefinitiveFailure)
                                    OutlinedButton.icon(
                                      onPressed: isSyncing
                                          ? null
                                          : () => _deleteDraft(draft.id),
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                      ),
                                      label: const Text('Yerel Taslagi Sil'),
                                    )
                                  else if (!draft.hasBeenSubmitted) ...<Widget>[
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
                                              Icons.cloud_sync_rounded,
                                            ),
                                      label: Text(
                                        isSyncing
                                            ? 'Kontrol ediliyor...'
                                            : 'Sunucuya Gonder',
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: isSyncing
                                          ? null
                                          : () => _deleteDraft(draft.id),
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                      ),
                                      label: const Text('Sil'),
                                    ),
                                  ],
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
      appBar: AppBar(title: const Text('Offline Firma Mal Kabul')),
      body: content,
    );
  }
}

class _OfflineCompanyAcceptanceCreateSheet extends StatefulWidget {
  const _OfflineCompanyAcceptanceCreateSheet({
    required this.repository,
    required this.ordersRepository,
    required this.accessToken,
    required this.currentUserId,
    required this.defaultWarehouseNo,
    required this.mobileCustomerCatalogRepository,
    required this.mobileProductCatalogRepository,
    this.draft,
    this.useLocalCatalog = false,
    this.draftRepository,
  });

  final CompanyAcceptancesRepository repository;
  final GivenCompanyOrdersRepository ordersRepository;
  final String accessToken;
  final String currentUserId;
  final String defaultWarehouseNo;
  final MobileCustomerCatalogLocalRepository mobileCustomerCatalogRepository;
  final MobileProductCatalogLocalRepository mobileProductCatalogRepository;
  final CreateDraft? draft;
  final bool useLocalCatalog;
  final CreateDraftRepository? draftRepository;

  @override
  State<_OfflineCompanyAcceptanceCreateSheet> createState() =>
      _OfflineCompanyAcceptanceCreateSheetState();
}

enum _OfflineCompanyAcceptanceCreateStep { document, lines }

class _OfflineCompanyAcceptanceCreateSheetState
    extends State<_OfflineCompanyAcceptanceCreateSheet>
    with CreateFormValidation {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  ReceiptLineFilter _lineFilter = ReceiptLineFilter.all;
  final TerminalLineAccordionController _accordionController =
      TerminalLineAccordionController();
  final List<_OfflineCompanyAcceptanceLineDraft> _lines =
      <_OfflineCompanyAcceptanceLineDraft>[];
  late final String _draftId;
  late final CreateDraftSession _draftSession;
  late final OfflineLookupSession _lookupSession;
  late final TextEditingController _customerSearchController;
  late final TextEditingController _customerCodeController;
  late final TextEditingController _documentSerieController;
  late final TextEditingController _documentOrderNoController;
  late final TextEditingController _delivererController;
  late final TextEditingController _receiverController;
  late final TextEditingController _descriptionController;
  late DateTime _movementDate;
  late DateTime _documentDate;
  bool _allowOrderOverReceiving = false;
  bool _autoCreateReturnForPartialAcceptance = true;
  bool get _hasZeroAcceptanceOnlyLine =>
      _lines.any((line) => line.requiresZeroAcceptance);
  bool get _shouldAutoCreateReturn =>
      _autoCreateReturnForPartialAcceptance || _hasZeroAcceptanceOnlyLine;
  CustomerLookupItem? _selectedCustomer;
  String? _validationMessage;
  String? _lastAddedProductKey;
  bool _isProductLookupBusy = false;
  _OfflineCompanyAcceptanceCreateStep _step =
      _OfflineCompanyAcceptanceCreateStep.document;

  @override
  void initState() {
    super.initState();
    final payload = widget.draft?.payload ?? <String, dynamic>{};
    _lookupSession = OfflineLookupSession(localOnly: widget.useLocalCatalog);
    _draftId =
        payload['clientRequestId']?.toString() ?? generateClientRequestId();
    _customerSearchController = TextEditingController();
    _customerCodeController = TextEditingController();
    _documentSerieController = TextEditingController();
    _documentOrderNoController = TextEditingController();
    _delivererController = TextEditingController();
    _receiverController = TextEditingController();
    _descriptionController = TextEditingController();
    for (final field in _headerFields.entries) {
      if (payload.containsKey(field.key)) {
        field.value.text = payload[field.key].toString();
      }
    }
    final today = DateUtils.dateOnly(DateTime.now());
    _movementDate = DateUtils.dateOnly(
      DateTime.tryParse(payload['movementDate']?.toString() ?? '') ?? today,
    );
    _documentDate = DateUtils.dateOnly(
      DateTime.tryParse(payload['documentDate']?.toString() ?? '') ?? today,
    );
    _allowOrderOverReceiving = payload['allowOrderOverReceiving'] == true;
    _autoCreateReturnForPartialAcceptance =
        payload['autoCreateReturnForPartialAcceptance'] != false;
    if (payload['step'] == 'lines') {
      _step = _OfflineCompanyAcceptanceCreateStep.lines;
    }
    final customer = payload['selectedCustomer'];
    if (customer is Map) {
      _selectedCustomer = CustomerLookupItem.fromJson(
        Map<String, dynamic>.from(customer),
      );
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
      hasContent: () =>
          _headerFields.values.any((field) => field.text.trim().isNotEmpty) ||
          _lines.any((line) => !_isBlankLine(line)),
      buildTitle: () =>
          'Offline Mal Kabul ${_documentSerieController.text}.${_documentOrderNoController.text}',
      buildPayload: () => <String, dynamic>{
        for (final field in _headerFields.entries) field.key: field.value.text,
        'clientRequestId': _draftId,
        'movementDate': _movementDate.toIso8601String(),
        'documentDate': _documentDate.toIso8601String(),
        'allowOrderOverReceiving': _allowOrderOverReceiving,
        'autoCreateReturnForPartialAcceptance':
            _autoCreateReturnForPartialAcceptance,
        'step': _step.name,
        'selectedCustomer': _selectedCustomer == null
            ? null
            : <String, dynamic>{
                'customerCode': _selectedCustomer!.customerCode,
                'customerDisplayName': _selectedCustomer!.customerDisplayName,
              },
        'lines': _lines.map((line) => line.toJson()).toList(growable: false),
      },
    );
    _draftSession.listenTo(_headerFields.values);
    for (final row in payload['lines'] as List? ?? const []) {
      if (row is Map) _lines.add(_createLine(Map<String, dynamic>.from(row)));
    }
    if (_lines.isEmpty) _lines.add(_createLine());
  }

  Map<String, TextEditingController> get _headerFields => {
    'customerSearch': _customerSearchController,
    'customerCode': _customerCodeController,
    'documentSerie': _documentSerieController,
    'documentOrderNo': _documentOrderNoController,
    'deliverer': _delivererController,
    'receiver': _receiverController,
    'description': _descriptionController,
  };

  _OfflineCompanyAcceptanceLineDraft _createLine([
    Map<String, dynamic>? payload,
  ]) {
    final line = _OfflineCompanyAcceptanceLineDraft();
    if (payload != null) {
      for (final field in line.fields.entries) {
        if (payload.containsKey(field.key)) {
          field.value.text = payload[field.key].toString();
        }
      }
      final product = payload['selectedProduct'];
      if (product is Map) {
        line.selectedProduct = SearchProductLookupItem.fromJson(
          Map<String, dynamic>.from(product),
        );
      }
      line.orderGuid = payload['orderGuid']?.toString();
      line.forceZeroAcceptance = payload['forceZeroAcceptance'] == true;
      if (line.requiresZeroAcceptance) line.enforceZeroAcceptance();
    }
    _draftSession.listenTo(line.fields.values);
    return line;
  }

  @override
  void dispose() {
    _draftSession.dispose();
    _accordionController.dispose();
    _customerSearchController.dispose();
    _customerCodeController.dispose();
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
        _movementDate = DateUtils.dateOnly(pickedDate);
      } else {
        _documentDate = DateUtils.dateOnly(pickedDate);
      }
    });
    _draftSession.scheduleSave();
  }

  Future<void> _searchCustomer() async {
    final query = _customerSearchController.text.trim();

    if (query.length < 2) {
      setState(() {
        _validationMessage = 'Cari aramak icin en az 2 karakter girilmeli.';
      });
      return;
    }

    List<CustomerLookupItem> customers;
    try {
      customers = await _lookupSession.search(
        remote: () => widget.repository.searchCustomers(
          accessToken: widget.accessToken,
          query: query,
        ),
        local: () async {
          final catalogItems = await widget.mobileCustomerCatalogRepository
              .searchCustomers(query: query);
          return catalogItems
              .map((item) => item.toCustomerLookupItem())
              .toList(growable: false);
        },
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _validationMessage = userFacingErrorMessage(error));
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
          return Padding(
            padding: const EdgeInsets.all(24),
            child: TerminalEmptyState(
              message: _lookupSession.isLocalOnly
                  ? 'Cari cihaz katalogunda bulunamadi. Cari kodunu biliyorsaniz elle girebilirsiniz; katalogu internet varken yenileyin.'
                  : 'Cari bulunamadi. Arama bilgisini kontrol edin.',
            ),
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
      _customerSearchController.text = selected.lookupTitle;
      _customerCodeController.text = selected.customerCode;
      _validationMessage = null;
    });
    _focusFreshEntryLine();
  }

  Future<void> _searchProduct(_OfflineCompanyAcceptanceLineDraft line) async {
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

  Future<void> _searchProductUnlocked(
    _OfflineCompanyAcceptanceLineDraft line,
  ) async {
    final query = line.lookupController.text.trim();

    if (query.length < 2) {
      setState(() {
        _validationMessage =
            'Urun aramak icin en az 2 karakter veya barkod girilmeli.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    List<SearchProductLookupItem> products;
    try {
      products = await _searchProductsWithCatalogFallback(query);
    } catch (error) {
      if (!mounted) {
        return;
      }
      unawaited(TerminalFeedback.warning());
      setState(() {
        _validationMessage =
            '${userFacingErrorMessage(error)} Yerel urun katalogunu ana ekrandan yenileyip tekrar deneyin.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    if (!mounted) {
      return;
    }

    if (products.isEmpty) {
      setState(() {
        _validationMessage = _lookupSession.isLocalOnly
            ? offlineProductNotFoundMessage
            : 'Bu aramaya uygun urun bulunamadi.';
      });
      _showFeedback(_validationMessage!, tone: TerminalFeedbackTone.warning);
      _refocusLine(line.lookupFocusNode);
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
                _searchProductsWithCatalogFallback(
                  query,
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
      _refocusLine(line.lookupFocusNode);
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
      _refocusLine(line.lookupFocusNode);
      return;
    }

    final entryLine = await _commitPendingEntryBeforeNextProduct(line);
    if (entryLine == null) {
      return;
    }

    setState(() {
      entryLine.applyProduct(pickedProduct);
      if (_lines.any(
        (candidate) =>
            !identical(candidate, entryLine) &&
            candidate.requiresZeroAcceptance &&
            candidate.stockCodeController.text.trim() ==
                pickedProduct.stockCode.trim(),
      )) {
        entryLine.enforceZeroAcceptance();
      }
      entryLine.lookupController.clear();
      _validationMessage = null;
    });
    unawaited(TerminalFeedback.success());
    _refocusLine(entryLine.lookupFocusNode);
  }

  Future<List<SearchProductLookupItem>> _searchProductsWithCatalogFallback(
    String query, {
    bool includeDelisted = true,
  }) async {
    final customerCode = _customerCodeController.text.trim();
    return _lookupSession.search(
      remote: () => widget.repository.searchProducts(
        accessToken: widget.accessToken,
        warehouseNo: widget.defaultWarehouseNo,
        query: query,
        customerCode: customerCode.isEmpty ? null : customerCode,
        includeDelisted: includeDelisted,
      ),
      local: () async {
        final catalogItems = await widget.mobileProductCatalogRepository
            .searchProducts(
              warehouseNo: widget.defaultWarehouseNo,
              query: query,
            );
        return catalogItems
            .map((item) => item.toSearchProductLookupItem())
            .where((item) => includeDelisted || !item.needsStatusAttention)
            .toList(growable: false);
      },
    );
  }

  Future<void> _scanProductWithCamera(
    _OfflineCompanyAcceptanceLineDraft line,
  ) async {
    if (!supportsCameraBarcodeScanning) {
      setState(() {
        _validationMessage =
            'Bu cihazda kamera ile barkod okutma desteklenmiyor.';
      });
      _refocusLine(line.lookupFocusNode);
      return;
    }

    final barcode = await openBarcodeCameraScanner(
      context,
      title: 'Offline Mal Kabul Kamerasi',
      subtitle: 'Barkodu okutun; bulunan urun satira aktarilacak.',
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
      _validationMessage = null;
    });

    await _searchProduct(line);
  }

  bool _increasePendingQuantityIfSameProduct(
    _OfflineCompanyAcceptanceLineDraft line,
    SearchProductLookupItem product,
  ) {
    final selectedProduct = line.selectedProduct;
    if (selectedProduct == null ||
        !_isSameProduct(selectedProduct, product) ||
        selectedProduct.companyAcceptanceUnitPrice !=
            product.companyAcceptanceUnitPrice) {
      return false;
    }

    final increment = productEntryController.unitMultiplierQuantity(
      product.matchedUnitMultiplier,
    );
    setState(() {
      line.dispatchQuantityController.text = _formatQuantity(
        line.dispatchQuantity + increment,
      );
      if (line.requiresZeroAcceptance || product.requiresZeroAcceptance) {
        line.enforceZeroAcceptance();
      } else {
        line.acceptedQuantityController.text = _formatQuantity(
          line.acceptedQuantity + increment,
        );
      }
      line.lookupController.clear();
      _validationMessage = null;
    });
    unawaited(TerminalFeedback.success());
    return true;
  }

  bool _rejectDelistedProduct(
    _OfflineCompanyAcceptanceLineDraft line,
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
    final message =
        'Bu urun pasif veya DLS durumunda ve listeye eklenemez. '
        'Lutfen yetkililere bildirin.${reason.isEmpty ? '' : ' Aciklama: $reason'}';
    setState(() => _validationMessage = message);
    unawaited(TerminalFeedback.warning());
    _showFeedback(message);
    _refocusLine(line.lookupFocusNode);
    return true;
  }

  bool _rejectOperationBlockedProduct(
    _OfflineCompanyAcceptanceLineDraft line,
    SearchProductLookupItem product,
  ) {
    final reason = companyAcceptanceProductBlockReason(
      product: product,
      warehouseNo: widget.defaultWarehouseNo,
    );
    if (reason == null) {
      return false;
    }

    setState(() => _validationMessage = reason);
    unawaited(TerminalFeedback.warning());
    _showFeedback(reason, tone: TerminalFeedbackTone.warning);
    _refocusLine(line.lookupFocusNode);
    return true;
  }

  Future<_OfflineCompanyAcceptanceLineDraft?>
  _commitPendingEntryBeforeNextProduct(
    _OfflineCompanyAcceptanceLineDraft line,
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
    _OfflineCompanyAcceptanceLineDraft line,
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

  Future<void> _commitEntryLine(_OfflineCompanyAcceptanceLineDraft line) async {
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
        _validationMessage =
            'Irsaliye miktari sifirdan buyuk, sayilan miktar negatif olmamali.';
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
      _validationMessage = null;
    });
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

  void _cancelPendingEntryLine(_OfflineCompanyAcceptanceLineDraft line) {
    setState(() {
      line.clear();
      _validationMessage = null;
    });
    _refocusLine(line.lookupFocusNode);
  }

  List<_OfflineCompanyAcceptanceLineDraft> _committedLines() {
    final visibleLines = <_OfflineCompanyAcceptanceLineDraft>[
      for (var index = 0; index < _lines.length; index++)
        if (index != 0 && !_isBlankLine(_lines[index])) _lines[index],
    ];

    return sourceLinesThenOldestManualEntry(
      visibleLines,
      isSourceLine: (line) => (line.orderGuid ?? '').trim().isNotEmpty,
    );
  }

  bool _applyProductToLine(
    _OfflineCompanyAcceptanceLineDraft line,
    SearchProductLookupItem product,
  ) {
    final existingLine = _findDuplicateLine(line);

    if (existingLine == null) return false;

    existingLine.dispatchQuantityController.text = _formatQuantity(
      _readDouble(existingLine.dispatchQuantityController.text, fallback: 0) +
          line.dispatchQuantity,
    );
    if (existingLine.requiresZeroAcceptance ||
        line.requiresZeroAcceptance ||
        product.requiresZeroAcceptance) {
      existingLine.enforceZeroAcceptance();
    } else {
      existingLine.acceptedQuantityController.text = _formatQuantity(
        existingLine.acceptedQuantity +
            _readDouble(line.acceptedQuantityController.text, fallback: 0),
      );
    }

    _recycleMergedLine(line);
    return true;
  }

  _OfflineCompanyAcceptanceLineDraft? _findDuplicateLine(
    _OfflineCompanyAcceptanceLineDraft line,
  ) {
    if (line.orderGuid != null) return null;
    return productEntryController.findDuplicateLine(
      ProductEntryDuplicateMergePolicy<_OfflineCompanyAcceptanceLineDraft>(
        currentLine: line,
        targetBarcode: line.barcodeController.text,
        targetStockCode: line.stockCodeController.text,
        lines: _lines,
        lineBarcode: (candidate) => candidate.barcodeController.text,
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
            candidate.unitPrice == line.unitPrice &&
            candidate.unitPointer == line.unitPointer,
      ),
    );
  }

  void _recycleMergedLine(_OfflineCompanyAcceptanceLineDraft line) {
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

  bool _isBlankLine(_OfflineCompanyAcceptanceLineDraft line) {
    return line.selectedProduct == null &&
        line.stockCodeController.text.trim().isEmpty;
  }

  void _showFeedback(
    String message, {
    TerminalFeedbackTone tone = TerminalFeedbackTone.info,
  }) => TerminalFeedback.showMessage(context, message, tone: tone);

  void _goToLinesStep() {
    if (!_validateDocumentStep()) {
      return;
    }

    setState(() {
      _step = _OfflineCompanyAcceptanceCreateStep.lines;
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _focusFreshEntryLine();
  }

  void _goToDocumentStep() {
    setState(() {
      _step = _OfflineCompanyAcceptanceCreateStep.document;
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
  }

  bool _validateDocumentStep() {
    final form = _formKey.currentState;
    if (form != null && !validateCreateForm(_formKey)) {
      return false;
    }

    if (_customerCodeController.text.trim().isEmpty) {
      setState(() {
        _step = _OfflineCompanyAcceptanceCreateStep.document;
        _validationMessage = 'Cari kodu zorunludur.';
      });
      return false;
    }

    if (_documentDate.isAfter(_movementDate)) {
      setState(() {
        _step = _OfflineCompanyAcceptanceCreateStep.document;
        _validationMessage = 'Belge tarihi hareket tarihinden sonra olamaz.';
      });
      return false;
    }

    return true;
  }

  Future<void> _addLinesFromOpenOrders() async {
    if (_lookupSession.isLocalOnly) {
      setState(
        () => _validationMessage =
            'Siparis baglamak icin sunucu baglantisi gerekir. Urunleri siparissiz girip cihaza kaydedebilirsiniz.',
      );
      return;
    }
    final customerCode = _customerCodeController.text.trim();

    if (customerCode.isEmpty) {
      setState(() {
        _validationMessage = 'Siparis baglamak icin once cari kodu girilmeli.';
      });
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
        _validationMessage = userFacingErrorMessage(error);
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

    final detail = await widget.ordersRepository.fetchOrderDetail(
      accessToken: widget.accessToken,
      documentSerie: selectedOrder.documentSerie,
      documentOrderNo: selectedOrder.documentOrderNo,
      warehouseNo: widget.defaultWarehouseNo,
    );

    if (!mounted) {
      return;
    }

    setState(() {
      for (final item in detail.items) {
        if (item.remainingQuantity <= 0) {
          continue;
        }

        final line = _OfflineCompanyAcceptanceLineDraft.fromOrderItem(item);
        _draftSession.listenTo(line.fields.values);
        _lines.add(line);
      }
      _ensureFreshEntryLine();
      _validationMessage = null;
    });
  }

  Future<void> _submit() async {
    final form = _formKey.currentState;

    if (form == null || !validateCreateForm(_formKey)) {
      return;
    }

    final customerCode = _customerCodeController.text.trim();
    final documentSerie = _documentSerieController.text.trim();
    final documentOrderNo = int.tryParse(
      _documentOrderNoController.text.trim(),
    );

    if (customerCode.isEmpty) {
      setState(() {
        _step = _OfflineCompanyAcceptanceCreateStep.document;
        _validationMessage = 'Cari kodu zorunludur.';
      });
      return;
    }

    if (documentSerie.isEmpty ||
        documentSerie.length > 20 ||
        !RegExp(r'^[A-Za-z0-9]+$').hasMatch(documentSerie) ||
        documentOrderNo == null ||
        documentOrderNo <= 0) {
      setState(() {
        _step = _OfflineCompanyAcceptanceCreateStep.document;
        _validationMessage =
            'Evrak serisi harf/rakam olmali, evrak sirasi 1 veya daha buyuk olmali.';
      });
      return;
    }

    if (_documentDate.isAfter(_movementDate)) {
      setState(() {
        _step = _OfflineCompanyAcceptanceCreateStep.document;
        _validationMessage = 'Belge tarihi hareket tarihinden sonra olamaz.';
      });
      return;
    }

    if (_hasPendingEntryLine) {
      setState(() {
        _step = _OfflineCompanyAcceptanceCreateStep.lines;
        _validationMessage = 'Secilen urunu once Ekle ile listeye alin.';
      });
      return;
    }

    final activeLines = _committedLines();

    if (activeLines.isEmpty) {
      setState(() {
        _step = _OfflineCompanyAcceptanceCreateStep.lines;
        _validationMessage = 'En az bir urun satiri ekleyin.';
      });
      return;
    }

    final usedOrderGuids = <String>{};
    void failLine(_OfflineCompanyAcceptanceLineDraft line, String message) {
      _lineFilter = ReceiptLineFilter.all;
      _accordionController.expand(ObjectKey(line));
      setState(() {
        _step = _OfflineCompanyAcceptanceCreateStep.lines;
        _validationMessage = message;
      });
    }

    for (var index = 0; index < activeLines.length; index += 1) {
      final line = activeLines[index];
      if (line.stockCodeController.text.trim().isEmpty) {
        failLine(line, '${index + 1}. satir icin stok kodu zorunlu.');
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
          '${index + 1}. satir icin sayilan miktar negatif olamaz.',
        );
        return;
      }
      if (line.acceptedQuantity > terminalCreateMaximumQuantity) {
        failLine(
          line,
          '${index + 1}. satir icin sayilan miktar en fazla ${terminalCreateMaximumQuantity.toInt()} olabilir.',
        );
        return;
      }
      if (line.acceptedQuantity > line.dispatchQuantity) {
        failLine(
          line,
          '${index + 1}. satirda sayilan miktar irsaliye miktarini gecemez.',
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
      final orderGuid = line.orderGuid?.trim() ?? '';
      if (orderGuid.isNotEmpty && !usedOrderGuids.add(orderGuid)) {
        failLine(
          line,
          '${index + 1}. satirda ayni siparis satiri tekrar kullanilamaz.',
        );
        return;
      }
    }

    final draft = OfflineCompanyAcceptanceDraft(
      id: _draftId,
      userId: widget.currentUserId,
      warehouseNo: widget.defaultWarehouseNo,
      customerCode: customerCode,
      customerDisplayName:
          _selectedCustomer?.customerDisplayName ??
          _customerSearchController.text.trim(),
      movementDate: _movementDate,
      documentDate: _documentDate,
      documentSerie: documentSerie,
      documentOrderNo: documentOrderNo,
      officialDocumentKind: null,
      officialDocumentNo: null,
      officialDocumentDate: null,
      officialDocumentEttn: null,
      deliverer: _delivererController.text.trim(),
      receiver: _receiverController.text.trim(),
      description: _descriptionController.text.trim(),
      allowOrderOverReceiving: _allowOrderOverReceiving,
      autoCreateReturnForPartialAcceptance: _shouldAutoCreateReturn,
      createdAt: DateTime.now(),
      status: OfflineRecordStatus.pending,
      lastSyncAttemptAt: null,
      lastError: null,
      lines: activeLines
          .map(
            (line) => OfflineCompanyAcceptanceLine(
              stockCode: line.stockCodeController.text.trim(),
              stockName: line.stockNameController.text.trim(),
              barcode: line.barcodeController.text.trim(),
              dispatchQuantity: line.dispatchQuantity,
              acceptedQuantity: line.acceptedQuantity,
              unitPrice: line.unitPrice,
              unitPointer: 1,
              lastConsumingDate: line.lastConsumingDate,
              orderGuid: line.orderGuid,
              description: line.descriptionController.text.trim(),
              partyCode: line.partyCodeController.text.trim(),
              lotNo: line.lotNo,
              projectCode: line.projectCodeController.text.trim(),
              customerResponsibilityCenter: '',
              productResponsibilityCenter: '',
            ),
          )
          .toList(growable: false),
    );
    final completed = await TerminalCreateSubmitScope.submit(
      context,
      draft,
      summary: TerminalSaveSummary.receiving(
        localOnly: true,
        customer: '$customerCode · ${draft.customerDisplayName}',
        document: '$documentSerie.$documentOrderNo',
        lines: [
          for (final l in activeLines)
            (
              dispatch: l.dispatchQuantity,
              accepted: l.acceptedQuantity,
              unit: l.selectedProduct?.unitName,
            ),
        ],
      ),
      prepare: _draftSession.complete,
    );
    if (!completed) _draftSession.resumeAfterFailedSubmit();
  }

  @override
  Widget build(BuildContext context) {
    final isDocumentStep =
        _step == _OfflineCompanyAcceptanceCreateStep.document;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: Form(
          key: _formKey,
          autovalidateMode: createFormAutovalidateMode,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TerminalSheetHeader(
                title: 'Yeni Offline Firma Mal Kabul',
                badges: <Widget>[
                  TerminalLineCountBadge(count: _filledLineIndexes().length),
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
                  'offline-company-acceptance-step-body',
                ),
                child: isDocumentStep
                    ? _buildDocumentStep()
                    : _buildLinesStep(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepSelector() {
    return SizedBox(
      height: 36,
      child: Align(
        alignment: Alignment.centerLeft,
        child: SegmentedButton<_OfflineCompanyAcceptanceCreateStep>(
          showSelectedIcon: false,
          selected: <_OfflineCompanyAcceptanceCreateStep>{_step},
          style: const ButtonStyle(
            minimumSize: WidgetStatePropertyAll(Size(0, 34)),
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 8),
            ),
            visualDensity: VisualDensity(horizontal: -3, vertical: -3),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          segments: const <ButtonSegment<_OfflineCompanyAcceptanceCreateStep>>[
            ButtonSegment<_OfflineCompanyAcceptanceCreateStep>(
              value: _OfflineCompanyAcceptanceCreateStep.document,
              icon: Icon(Icons.assignment_outlined, size: 18),
              label: Text('Belge'),
            ),
            ButtonSegment<_OfflineCompanyAcceptanceCreateStep>(
              value: _OfflineCompanyAcceptanceCreateStep.lines,
              icon: Icon(Icons.playlist_add_check_rounded, size: 18),
              label: Text('Kalemler'),
            ),
          ],
          onSelectionChanged: (selection) {
            final nextStep = selection.first;
            if (nextStep == _OfflineCompanyAcceptanceCreateStep.lines) {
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
          if (_validationMessage != null) ...<Widget>[
            TerminalMessageBlock.error(message: _validationMessage!),
            const SizedBox(height: 6),
          ],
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
        TerminalCreateInputDock(
          padding: const EdgeInsets.only(bottom: 4),
          compactChild: _buildEntryLineCard(),
          status: _validationMessage == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: TerminalMessageBlock.error(
                    message: _validationMessage!,
                  ),
                ),
          children: <Widget>[
            _buildLineStepSummary(),
            const SizedBox(height: 4),
          ],
        ),
        const SizedBox(height: 4),
        Expanded(
          child: CustomScrollView(slivers: <Widget>[_buildLazyLineSliver()]),
        ),
        const SizedBox(height: 4),
        if (!_hasPendingEntryLine) _buildLineStepActions(),
      ],
    );
  }

  Widget _buildCustomerCodeField() {
    return TextFormField(
      controller: _customerCodeController,
      decoration: const InputDecoration(
        labelText: 'Cari Kodu*',
        hintText: 'Internet yoksa elle girin',
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      onChanged: (_) => setState(() {}),
      validator: (value) {
        if ((value ?? '').trim().isEmpty) {
          return 'Cari kodu zorunlu';
        }

        return null;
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
      onPressed: _submit,
      icon: const Icon(Icons.save_alt_rounded),
      label: const Text('Cihaza Kaydet'),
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
    final customerText = _customerSearchController.text.trim();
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
        return '${product?.stockName ?? line.stockNameController.text} '
            '${product?.stockCode ?? line.stockCodeController.text} '
            '${product?.barcode ?? line.barcodeController.text}';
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
        unitLabel: selectedProduct.unitName,
        barcode: line.barcodeController.text.trim(),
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
        onQuantityChanged: (_) => setState(() {}),
        secondaryQuantityController: line.acceptedQuantityController,
        secondaryQuantityLabel: 'Fiili Miktar*',
        secondaryQuantityEnabled: !line.requiresZeroAcceptance,
        secondaryMaximumQuantity: line.dispatchQuantity,
        onSecondaryQuantityChanged: (_) => setState(() {}),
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
        stockName: line.stockNameController.text.trim(),
        unitLabel: line.selectedProduct?.unitName,
        packageLabel:
            line.selectedProduct != null &&
                line.selectedProduct!.unitMultiplier > 1
            ? AppFormatters.quantity(line.selectedProduct!.unitMultiplier)
            : null,
        barcode: line.barcodeController.text.trim(),
        statusBadge: (line.orderGuid ?? '').trim().isNotEmpty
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
                message:
                    'Iade farki ${AppFormatters.quantity(line.returnQuantity)}. ${_shouldAutoCreateReturn ? 'Firma iadesi olusur, e-irsaliye manuel gonderilir.' : 'Otomatik iade kapali; fark manuel iade bekler.'}',
              )
            : null,
      );
    }

    return TerminalPdaLineCard(
      title: 'Giris satiri',
      subtitle: 'Okutmaya hazir',
      isEntryLine: true,
      leading: Icon(
        Icons.qr_code_scanner_rounded,
        color: Theme.of(context).colorScheme.primary,
      ),
      child: _buildProductLookupRow(line),
    );
  }

  void _removeLineAt(int index) {
    setState(() {
      _lines[index].dispose();
      _lines.removeAt(index);
      _ensureFreshEntryLine();
    });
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
            final fieldWidth = twoColumn ? (maxWidth - 8) / 2 : maxWidth;

            return Wrap(
              spacing: 8,
              runSpacing: 6,
              children: <Widget>[
                SizedBox(
                  width: fieldWidth,
                  child: TextFormField(
                    controller: _documentSerieController,
                    maxLength: 20,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Evrak Serisi*',
                      hintText: 'Orn. ST12026',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: fieldWidth,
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
                  ),
                ),
                SizedBox(
                  width: fieldWidth,
                  child: RememberedTextFormField(
                    warehouseNo: widget.defaultWarehouseNo,
                    field: RememberedFormField.deliverer,
                    controller: _delivererController,
                    decoration: const InputDecoration(
                      labelText: 'Teslim Eden',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: fieldWidth,
                  child: RememberedTextFormField(
                    warehouseNo: widget.defaultWarehouseNo,
                    field: RememberedFormField.receiver,
                    controller: _receiverController,
                    decoration: const InputDecoration(
                      labelText: 'Teslim Alan',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: _descriptionController,
          minLines: 1,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Aciklama',
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          ),
        ),
        const SizedBox(height: 6),
        CheckboxListTile(
          value: _allowOrderOverReceiving,
          title: const Text('Siparis kalanindan fazla kabul etmeye izin ver'),
          subtitle: const Text(
            'Fazla miktar siparissiz kabul olarak kaydedilebilir.',
          ),
          contentPadding: EdgeInsets.zero,
          onChanged: (value) {
            setState(() {
              _allowOrderOverReceiving = value ?? false;
            });
            _draftSession.scheduleSave();
          },
        ),
        CheckboxListTile(
          value: _shouldAutoCreateReturn,
          enabled: !_hasZeroAcceptanceOnlyLine,
          title: const Text('Eksik kabul farki icin firma iadesi olustur'),
          subtitle: const Text(
            'E-irsaliye otomatik gonderilmez; iade evragindan manuel gonderilir.',
          ),
          contentPadding: EdgeInsets.zero,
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

  Widget _buildCustomerLookupRow() {
    final lookupField = TextField(
      controller: _customerSearchController,
      decoration: const InputDecoration(
        labelText: 'Cari ara',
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
        if (constraints.maxWidth < 360) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              lookupField,
              const SizedBox(height: 8),
              searchButton,
            ],
          );
        }

        return Row(
          children: <Widget>[
            Expanded(child: lookupField),
            const SizedBox(width: 12),
            searchButton,
          ],
        );
      },
    );
  }

  Widget _buildProductLookupRow(_OfflineCompanyAcceptanceLineDraft line) {
    final lookupField = ProductLookupField(
      controller: line.lookupController,
      focusNode: line.lookupFocusNode,
      enabled: !_isProductLookupBusy,
      selectTextOnFocus: line.selectedProduct == null,
      onSubmit: () => _searchProduct(line),
    );

    final searchButton = FilledButton.icon(
      onPressed: _isProductLookupBusy ? null : () => _searchProduct(line),
      icon: const Icon(Icons.search_rounded),
      label: const Text('Urun'),
    );

    final scanButton = IconButton.filledTonal(
      onPressed: _isProductLookupBusy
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

  Widget _buildDispatchQuantityField(_OfflineCompanyAcceptanceLineDraft line) {
    return TerminalQuantityStepper(
      unitLabel: line.selectedProduct?.unitName,
      controller: line.dispatchQuantityController,
      label: 'Irs. Miktar*',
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
      },
      onChanged: (_) => setState(() {}),
      validator: (_) {
        if (line.dispatchQuantity <= 0) {
          return 'Miktar > 0';
        }
        return null;
      },
    );
  }

  Widget _buildAcceptedQuantityField(_OfflineCompanyAcceptanceLineDraft line) {
    return TerminalQuantityStepper(
      unitLabel: line.selectedProduct?.unitName,
      enabled: !line.requiresZeroAcceptance,
      controller: line.acceptedQuantityController,
      label: 'Fiili Miktar*',
      dense: true,
      maximum: line.dispatchQuantity,
      onChanged: (_) => setState(() {}),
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
}

class _OfflineCompanyAcceptanceLineDraft {
  _OfflineCompanyAcceptanceLineDraft()
    : lookupController = TextEditingController(),
      stockCodeController = TextEditingController(),
      stockNameController = TextEditingController(),
      barcodeController = TextEditingController(),
      dispatchQuantityController = TextEditingController(),
      acceptedQuantityController = TextEditingController(),
      unitPriceController = TextEditingController(text: '0'),
      unitPointerController = TextEditingController(text: '1'),
      descriptionController = TextEditingController(),
      partyCodeController = TextEditingController(),
      lotNoController = TextEditingController(text: '0'),
      projectCodeController = TextEditingController(),
      lastConsumingDateController = TextEditingController();

  _OfflineCompanyAcceptanceLineDraft.fromOrderItem(CompanyOrderDetailItem item)
    : lookupController = TextEditingController(
        text: '${item.stockCode} - ${item.stockName}',
      ),
      stockCodeController = TextEditingController(text: item.stockCode),
      stockNameController = TextEditingController(text: item.stockName),
      barcodeController = TextEditingController(),
      dispatchQuantityController = TextEditingController(
        text: item.remainingQuantity.toString(),
      ),
      acceptedQuantityController = TextEditingController(
        text: item.remainingQuantity.toString(),
      ),
      unitPriceController = TextEditingController(
        text: item.unitPrice.toString(),
      ),
      unitPointerController = TextEditingController(text: '1'),
      descriptionController = TextEditingController(text: item.description),
      partyCodeController = TextEditingController(),
      lotNoController = TextEditingController(text: '0'),
      projectCodeController = TextEditingController(text: item.projectCode),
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
  }

  final TextEditingController lookupController;
  final TextEditingController stockCodeController;
  final TextEditingController stockNameController;
  final TextEditingController barcodeController;
  final TextEditingController dispatchQuantityController;
  final TextEditingController acceptedQuantityController;
  final TextEditingController unitPriceController;
  final TextEditingController unitPointerController;
  final TextEditingController descriptionController;
  final TextEditingController partyCodeController;
  final TextEditingController lotNoController;
  final TextEditingController projectCodeController;
  final TextEditingController lastConsumingDateController;
  final FocusNode lookupFocusNode = FocusNode();

  SearchProductLookupItem? selectedProduct;
  String? orderGuid;
  bool forceZeroAcceptance = false;
  bool get requiresZeroAcceptance =>
      forceZeroAcceptance || (selectedProduct?.requiresZeroAcceptance ?? false);

  void enforceZeroAcceptance() {
    forceZeroAcceptance = true;
    acceptedQuantityController.text = '0';
  }

  Map<String, TextEditingController> get fields => {
    'lookup': lookupController,
    'stockCode': stockCodeController,
    'stockName': stockNameController,
    'barcode': barcodeController,
    'dispatchQuantity': dispatchQuantityController,
    'acceptedQuantity': acceptedQuantityController,
    'unitPrice': unitPriceController,
    'unitPointer': unitPointerController,
    'description': descriptionController,
    'partyCode': partyCodeController,
    'lotNo': lotNoController,
    'projectCode': projectCodeController,
    'lastConsumingDate': lastConsumingDateController,
  };

  Map<String, dynamic> toJson() => {
    for (final field in fields.entries) field.key: field.value.text,
    'orderGuid': orderGuid,
    'selectedProduct': selectedProduct?.toJson(),
    'forceZeroAcceptance': forceZeroAcceptance,
  };

  double get dispatchQuantity =>
      _readDouble(dispatchQuantityController.text, fallback: 0);
  double get acceptedQuantity =>
      _readDouble(acceptedQuantityController.text, fallback: 0);
  double get returnQuantity {
    final value = dispatchQuantity - acceptedQuantity;
    return value > 0 ? value : 0;
  }

  double get unitPrice => _readDouble(unitPriceController.text, fallback: 0);
  int get unitPointer => _readInt(unitPointerController.text, fallback: 1);
  int get lotNo => _readInt(lotNoController.text, fallback: 0);

  DateTime? get lastConsumingDate {
    final raw = lastConsumingDateController.text.trim();
    if (raw.isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw);
  }

  void applyProduct(SearchProductLookupItem product) {
    selectedProduct = product;
    lookupController.clear();
    stockCodeController.text = product.stockCode;
    stockNameController.text = product.stockName;
    barcodeController.text = product.barcode;
    if (dispatchQuantityController.text.trim().isEmpty) {
      dispatchQuantityController.text = _formatQuantity(
        productEntryController.unitMultiplierQuantity(
          product.matchedUnitMultiplier,
        ),
      );
    }
    if (requiresZeroAcceptance) {
      enforceZeroAcceptance();
    } else if (acceptedQuantityController.text.trim().isEmpty) {
      acceptedQuantityController.text = _formatQuantity(
        productEntryController.unitMultiplierQuantity(
          product.matchedUnitMultiplier,
        ),
      );
    }
    unitPriceController.text = _formatQuantity(
      product.companyAcceptanceUnitPrice,
    );
  }

  void clear() {
    lookupController.clear();
    stockCodeController.clear();
    stockNameController.clear();
    barcodeController.clear();
    dispatchQuantityController.clear();
    acceptedQuantityController.clear();
    unitPriceController.text = '0';
    unitPointerController.text = '1';
    descriptionController.clear();
    partyCodeController.clear();
    lotNoController.text = '0';
    projectCodeController.clear();
    lastConsumingDateController.clear();
    selectedProduct = null;
    orderGuid = null;
    forceZeroAcceptance = false;
  }

  void dispose() {
    lookupFocusNode.dispose();
    lookupController.dispose();
    stockCodeController.dispose();
    stockNameController.dispose();
    barcodeController.dispose();
    dispatchQuantityController.dispose();
    acceptedQuantityController.dispose();
    unitPriceController.dispose();
    unitPointerController.dispose();
    descriptionController.dispose();
    partyCodeController.dispose();
    lotNoController.dispose();
    projectCodeController.dispose();
    lastConsumingDateController.dispose();
  }
}

String? _productIdentity({required String barcode, required String stockCode}) {
  return productEntryController.productIdentity(
    barcode: barcode,
    stockCode: stockCode,
  );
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
