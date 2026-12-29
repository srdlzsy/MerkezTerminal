import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:furpa_merkez_terminal/core/utils/default_filter_dates.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/models/warehouse_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/warehouse_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/presentation/view_models/warehouse_acceptances_controller.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_session.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';
import 'package:furpa_merkez_terminal/shared/utils/quantity_unit_rules.dart';
import 'package:furpa_merkez_terminal/shared/widgets/barcode_camera_scan_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/section_card.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_line_filters.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

typedef WarehouseAcceptanceSubmitCallback =
    Future<WarehouseAcceptanceSubmitOutcome> Function(
      WarehouseAcceptanceRequest request,
    );

enum WarehouseAcceptanceSubmitOutcome {
  completed,
  rejected,
  uncertain,
  legacyDifference,
}

const double _warehouseAcceptanceQuantityTolerance = 0.000001;

class WarehouseAcceptancesPage extends StatefulWidget {
  const WarehouseAcceptancesPage({
    super.key,
    required this.repository,
    required this.accessToken,
    required this.defaultWarehouseNo,
    required this.userWarehouseName,
    required this.canSubmit,
    this.currentUserId,
    this.barcodeRepository,
    this.draftRepository,
  });

  final WarehouseAcceptancesRepository repository;
  final String accessToken;
  final String defaultWarehouseNo;
  final String userWarehouseName;
  final bool canSubmit;
  final String? currentUserId;
  final BarcodeResolutionRepository? barcodeRepository;
  final CreateDraftRepository? draftRepository;

  @override
  State<WarehouseAcceptancesPage> createState() =>
      _WarehouseAcceptancesPageState();
}

class _WarehouseAcceptancesPageState extends State<WarehouseAcceptancesPage> {
  late final WarehouseAcceptancesController _controller;
  late DateTime _startDate;
  late DateTime _endDate;
  late final String _userId;
  late final CreateDraftRepository _draftRepository;
  late final Future<void> _draftsReady;
  List<CreateDraft> _savedDrafts = [];
  CreateDraft? _activeDraft;
  String? _draftError;
  static const _draftModule = 'warehouse-acceptances';

  @override
  void initState() {
    super.initState();
    _controller = WarehouseAcceptancesController(
      repository: widget.repository,
      accessToken: widget.accessToken,
      defaultWarehouseNo: widget.defaultWarehouseNo,
    );
    _startDate = _controller.startDate;
    _endDate = _controller.endDate;
    _userId = widget.currentUserId ?? _tokenUserId(widget.accessToken);
    _draftRepository =
        widget.draftRepository ?? LocalWarehouseAcceptanceDraftRepository();
    _draftsReady = _loadDrafts();
    unawaited(_controller.loadAcceptances());
  }

  Future<void> _loadDrafts() async {
    if (_userId.isEmpty) return;
    try {
      final drafts = await _draftRepository.fetchDrafts(
        moduleKey: _draftModule,
        userId: _userId,
        warehouseNo: widget.defaultWarehouseNo,
      );
      if (mounted) {
        setState(() {
          _savedDrafts = drafts;
          _draftError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _draftError = 'Yerel kabul taslaklari okunamadi.';
        });
      }
    }
  }

  CreateDraft? _draftFor(WarehouseAcceptanceDetail? detail) {
    if (detail == null || _userId.isEmpty) return null;
    return _activeDraft ??= CreateDraft.empty(
      moduleKey: _draftModule,
      userId: _userId,
      warehouseNo: widget.defaultWarehouseNo,
      title: detail.header.documentNoLabel,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool isStart}) async {
    final initialDate = isStart ? _startDate : _endDate;
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(DateTime.now().year - 3),
      lastDate: DateTime(DateTime.now().year + 2, 12, 31),
    );

    if (pickedDate == null || !mounted) {
      return;
    }

    setState(() {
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
  }

  Future<void> _applyFilters() async {
    await _controller.updateFilters(
      startDate: _startDate,
      endDate: _endDate,
      warehouseNo: '',
    );
  }

  void _resetFilters() {
    setState(() {
      _startDate = defaultFilterStartDate();
      _endDate = defaultFilterEndDate();
    });

    unawaited(_applyFilters());
  }

  CreateDraft? _findDraftForItem(WarehouseAcceptanceListItem item) {
    for (final draft in _savedDrafts) {
      final snapshot = draft.payload['detail'];
      if (snapshot is! Map<String, dynamic>) continue;
      final header = WarehouseAcceptanceDetail.fromJson(snapshot).header;
      if (header.documentSerie == item.documentSerie &&
          header.documentOrderNo == item.documentOrderNo &&
          header.sourceWarehouseNo == item.sourceWarehouseNo &&
          header.targetWarehouseNo == item.targetWarehouseNo &&
          header.isReturn == item.isReturn) {
        return draft;
      }
    }
    return null;
  }

  Future<void> _deleteDraft(CreateDraft draft) async {
    if (_isLockedAcceptanceDraft(draft)) {
      return;
    }

    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Taslak Silinsin mi?'),
            content: Text(
              '${draft.title} icin yerel sayim taslagi silinecek. '
              'Evragi listeden tekrar acip sayima bastan baslayabilirsiniz.',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Vazgec'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Sil'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) {
      return;
    }

    try {
      await _draftRepository.deleteDraft(draft.id);
      await _loadDrafts();
    } catch (_) {
      if (mounted) {
        setState(() {
          _draftError = 'Yerel kabul taslagi silinemedi.';
        });
      }
    }
  }

  Future<void> _toggleSelection(
    WarehouseAcceptanceListItem item, {
    CreateDraft? saved,
  }) async {
    await _draftsReady;
    if (!mounted) return;
    _activeDraft = saved ?? _findDraftForItem(item);
    final draft = _activeDraft;
    final snapshot = draft?.payload['detail'];
    final counted = snapshot is Map<String, dynamic>
        ? WarehouseAcceptanceDetail.fromJson(snapshot)
        : null;
    WarehouseAcceptanceDetail? cachedDetail;
    Future<void> refresh() => _controller.selectAcceptance(
      item,
      countedDetail: cachedDetail ?? counted,
    );
    if (draft != null && counted != null && _isLockedAcceptanceDraft(draft)) {
      // A submitted document can already be absent from the pending endpoint.
      _controller.restoreAcceptance(item, counted);
    } else {
      unawaited(refresh());
    }
    if (!mounted) {
      return;
    }

    final navigation = Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (detailContext) {
          return ListenableBuilder(
            listenable: _controller,
            builder: (context, child) {
              final selectedDetail = _controller.selectedAcceptanceDetail;
              if (selectedDetail != null) {
                cachedDetail = selectedDetail;
              }
              final effectiveDetail = selectedDetail ?? cachedDetail;
              final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
              return Scaffold(
                appBar: AppBar(
                  toolbarHeight: keyboard ? 40 : null,
                  title: Text(item.documentNoLabel),
                ),
                body: SafeArea(
                  child: Padding(
                    padding: keyboard
                        ? const EdgeInsets.symmetric(horizontal: 8)
                        : terminalPdaListPagePadding(context),
                    child: Column(
                      children: <Widget>[
                        if (!keyboard) ...[
                          _AcceptanceDocumentSummary(item: item),
                          const SizedBox(height: 6),
                        ],
                        Expanded(
                          child: _AcceptanceDetailBody(
                            key: ValueKey(item.documentNoLabel),
                            isReturn:
                                effectiveDetail?.header.isReturn ??
                                item.isReturn,
                            detail: effectiveDetail,
                            isLoading: _controller.isLoadingDetail,
                            isSubmitting: _controller.isSubmitting,
                            detailError: _controller.detailError,
                            onRefresh: refresh,
                            submitError: _controller.submitError,
                            canSubmit: widget.canSubmit,
                            accessToken: widget.accessToken,
                            barcodeRepository:
                                widget.barcodeRepository ??
                                (widget.repository
                                        is BarcodeResolutionRepository
                                    ? widget.repository
                                          as BarcodeResolutionRepository
                                    : null),
                            draft: _draftFor(effectiveDetail) ?? draft,
                            draftRepository: _draftRepository,
                            onDraftSaved: () {
                              if (mounted) {
                                unawaited(_loadDrafts());
                              }
                            },
                            onSubmit: _submitAcceptance,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
    await navigation;

    if (mounted) {
      _controller.clearSelection();
      await _loadDrafts();
    }
  }

  Future<WarehouseAcceptanceSubmitOutcome> _submitAcceptance(
    WarehouseAcceptanceRequest request,
  ) async {
    final result = await _controller.acceptShipment(request);

    if (result == null &&
        isWarehouseLegacyDifference(_controller.submitApiError)) {
      return WarehouseAcceptanceSubmitOutcome.legacyDifference;
    }
    if (!mounted) {
      return WarehouseAcceptanceSubmitOutcome.uncertain;
    }

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();

    if (result == null) {
      final error = _controller.submitApiError;
      return error != null && isDefiniteWarehouseAcceptanceRejection(error)
          ? WarehouseAcceptanceSubmitOutcome.rejected
          : WarehouseAcceptanceSubmitOutcome.uncertain;
    }
    if (!result.isComplete) {
      return WarehouseAcceptanceSubmitOutcome.uncertain;
    }

    final documentType = result.isReturn ? 'iade' : 'sevk';
    final discrepancyInfo = result.hasDiscrepancy
        ? ' Eksik ${AppFormatters.quantity(result.totalMissingQuantity)}, fazla ${AppFormatters.quantity(result.totalExcessQuantity)}.'
        : '';

    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '${result.documentNoLabel} $documentType kabul edildi. Toplam kabul ${AppFormatters.quantity(result.totalReceivedQuantity)}.$discrepancyInfo',
        ),
      ),
    );
    return WarehouseAcceptanceSubmitOutcome.completed;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, child) {
        final validDrafts = _savedDrafts
            .where((draft) => draft.payload['detail'] is Map<String, dynamic>)
            .toList(growable: false);

        return SafeArea(
          top: false,
          bottom: true,
          child: ListView(
            padding: terminalPdaListPagePadding(context),
            children: <Widget>[
              _buildHeader(),
              if (_draftError != null) ...<Widget>[
                const SizedBox(height: 8),
                _ErrorBlock(message: _draftError!),
              ],
              if (validDrafts.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                _SavedAcceptanceDraftsPanel(
                  drafts: validDrafts,
                  onResume: (draft) {
                    final snapshot =
                        draft.payload['detail'] as Map<String, dynamic>;
                    _toggleSelection(
                      WarehouseAcceptanceListItem.fromJson(
                        snapshot['header'] as Map<String, dynamic>,
                      ),
                      saved: draft,
                    );
                  },
                  onDelete: _deleteDraft,
                ),
              ],
              const SizedBox(height: 8),
              _AcceptanceAccordionPanel(
                controller: _controller,
                draftForItem: _findDraftForItem,
                onTap: _toggleSelection,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader() {
    final lastResult = _controller.lastAcceptanceResult;

    return TerminalListHeaderCard(
      title: 'Depo Mal Kabulleri',
      subtitle:
          'Bekleyen gelen depo sevk ve iadelerini listeler, detaydan sayim miktari girilip ayni ekrandan kabul edilir.',
      infoChips: <Widget>[
        TerminalInfoChip(
          label: 'Varsayilan depo',
          value: '${widget.defaultWarehouseNo} - ${widget.userWarehouseName}',
        ),
        TerminalInfoChip(
          label: 'Bekleyen sevk/iade',
          value: '${_controller.acceptances.length}',
        ),
      ],
      filters: <Widget>[
        TerminalFilterButton(
          label: 'Baslangic',
          value: AppFormatters.date(_startDate),
          onPressed: () => _pickDate(isStart: true),
        ),
        TerminalFilterButton(
          label: 'Bitis',
          value: AppFormatters.date(_endDate),
          onPressed: () => _pickDate(isStart: false),
        ),
      ],
      actions: <Widget>[
        _WarehouseAcceptanceListButton(
          onPressed: _controller.isLoadingList ? null : _applyFilters,
        ),
        OutlinedButton.icon(
          onPressed: _controller.isLoadingList ? null : _resetFilters,
          icon: const Icon(Icons.restart_alt_rounded),
          label: const Text('Temizle'),
        ),
      ],
      footer: lastResult == null
          ? null
          : _AcceptanceResultBanner(result: lastResult),
    );
  }
}

class _WarehouseAcceptanceListButton extends StatelessWidget {
  const _WarehouseAcceptanceListButton({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.search_rounded),
      label: const Text('Listele'),
    );
  }
}

class _AcceptanceAccordionPanel extends StatelessWidget {
  const _AcceptanceAccordionPanel({
    required this.controller,
    required this.draftForItem,
    required this.onTap,
  });

  final WarehouseAcceptancesController controller;
  final CreateDraft? Function(WarehouseAcceptanceListItem item) draftForItem;
  final ValueChanged<WarehouseAcceptanceListItem> onTap;

  @override
  Widget build(BuildContext context) {
    if (controller.listError != null && controller.acceptances.isEmpty) {
      return SectionCard(
        title: 'Bekleyen Sevk/Iadeler',
        subtitle: 'Listeleme sirasinda hata olustu.',
        child: _ErrorBlock(message: controller.listError!),
      );
    }

    return SectionCard(
      title: 'Bekleyen Sevk/Iadeler',
      subtitle: controller.isLoadingList
          ? 'Liste yenileniyor...'
          : '${controller.acceptances.length} kayit bulundu.',
      dense: true,
      framed: false,
      child: Column(
        children: <Widget>[
          if (controller.listError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _ErrorBlock(message: controller.listError!),
            ),
          if (controller.isLoadingList)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: CircularProgressIndicator(),
            )
          else if (controller.acceptances.isEmpty)
            const _EmptyState(
              message:
                  'Secilen tarih araliginda bekleyen depo sevki veya iadesi bulunamadi.',
            )
          else
            Column(
              children: controller.acceptances
                  .map(
                    (item) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _AcceptanceAccordionCard(
                        item: item,
                        draft: draftForItem(item),
                        onTap: () => onTap(item),
                      ),
                    ),
                  )
                  .toList(growable: false),
            ),
        ],
      ),
    );
  }
}

class _AcceptanceAccordionCard extends StatelessWidget {
  const _AcceptanceAccordionCard({
    required this.item,
    required this.draft,
    required this.onTap,
  });

  final WarehouseAcceptanceListItem item;
  final CreateDraft? draft;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activeDraft = draft;

    return TerminalPdaRecordCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          TerminalPdaCardHeader(
            title: item.documentNoLabel,
            subtitle: '${item.sourceWarehouse} -> ${item.targetWarehouse}',
            trailing: TerminalPdaCardTrailing(
              badges: <Widget>[_StateBadge(state: item.shippingState)],
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: <Widget>[
              _DocumentTypeBadge(isReturn: item.isReturn),
              if (activeDraft != null)
                _AcceptanceDraftStatusBadge(draft: activeDraft),
            ],
          ),
          const SizedBox(height: 6),
          TerminalPdaInfoGrid(
            compact: true,
            items: <TerminalPdaInfo>[
              TerminalPdaInfo(
                label: 'Sevk Trh',
                value: AppFormatters.dateOrDash(item.movementDate),
              ),
              TerminalPdaInfo(
                label: item.isReturn ? 'Iade' : 'Siparis',
                value: item.warehouseOrderNo.isEmpty
                    ? '-'
                    : item.warehouseOrderNo,
              ),
              TerminalPdaInfo(
                label: 'Miktar',
                value: AppFormatters.quantity(item.totalQuantity),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AcceptanceDocumentSummary extends StatelessWidget {
  const _AcceptanceDocumentSummary({required this.item});

  final WarehouseAcceptanceListItem item;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        _DocumentTypeBadge(isReturn: item.isReturn),
        const SizedBox(width: 6),
        Expanded(
          flex: 3,
          child: Text(
            '${item.sourceWarehouse} -> ${item.targetWarehouse}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          flex: 2,
          child: Text(
            '${AppFormatters.quantity(item.totalQuantity)} miktar',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: const Color(0xFF6B5A4A),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _AcceptanceDetailBody extends StatelessWidget {
  const _AcceptanceDetailBody({
    super.key,
    required this.detail,
    required this.isReturn,
    required this.isLoading,
    required this.isSubmitting,
    required this.detailError,
    required this.onRefresh,
    required this.submitError,
    required this.canSubmit,
    required this.onSubmit,
    required this.accessToken,
    required this.barcodeRepository,
    required this.draft,
    required this.draftRepository,
    this.onDraftSaved,
  });

  final WarehouseAcceptanceDetail? detail;
  final bool isReturn;
  final bool isLoading;
  final bool isSubmitting;
  final String? detailError;
  final VoidCallback onRefresh;
  final String? submitError;
  final bool canSubmit;
  final WarehouseAcceptanceSubmitCallback onSubmit;
  final String accessToken;
  final BarcodeResolutionRepository? barcodeRepository;
  final CreateDraft? draft;
  final CreateDraftRepository draftRepository;
  final VoidCallback? onDraftSaved;

  @override
  Widget build(BuildContext context) {
    if (detail == null && isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (detail == null && detailError != null) {
      return ListView(
        children: [
          _ErrorBlock(message: detailError!),
          if (draft != null) const Text('Sayım taslağınız cihazda korunuyor.'),
          TextButton.icon(
            onPressed: onRefresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Durumu Yenile'),
          ),
        ],
      );
    }

    if (detail == null) {
      return const _EmptyState(message: 'Detay bilgisi yuklenemedi.');
    }

    return _AcceptanceReadyBody(
      detail: detail!,
      onRefresh: onRefresh,
      refreshing: isLoading,
      refreshError: detailError,
      isReturn: isReturn,
      isSubmitting: isSubmitting,
      submitError: submitError,
      canSubmit: canSubmit,
      onSubmit: onSubmit,
      accessToken: accessToken,
      barcodeRepository: barcodeRepository,
      draft: draft,
      draftRepository: draftRepository,
      onDraftSaved: onDraftSaved,
    );
  }
}

class _AcceptanceReadyBody extends StatefulWidget {
  const _AcceptanceReadyBody({
    required this.detail,
    required this.onRefresh,
    required this.refreshing,
    required this.refreshError,
    required this.isReturn,
    required this.isSubmitting,
    required this.submitError,
    required this.canSubmit,
    required this.onSubmit,
    required this.accessToken,
    required this.barcodeRepository,
    required this.draft,
    required this.draftRepository,
    this.onDraftSaved,
  });

  final WarehouseAcceptanceDetail detail;
  final VoidCallback onRefresh;
  final bool refreshing;
  final String? refreshError;
  final bool isReturn;
  final bool isSubmitting;
  final String? submitError;
  final bool canSubmit;
  final WarehouseAcceptanceSubmitCallback onSubmit;
  final String accessToken;
  final BarcodeResolutionRepository? barcodeRepository;
  final CreateDraft? draft;
  final CreateDraftRepository draftRepository;
  final VoidCallback? onDraftSaved;

  @override
  State<_AcceptanceReadyBody> createState() => _AcceptanceReadyBodyState();
}

enum _ReceiptFilter { pending, confirmed, difference }

class _AcceptanceReadyBodyState extends State<_AcceptanceReadyBody> {
  late final List<_AcceptanceLineDraft> _drafts;
  late final Map<_AcceptanceLineDraft, int> _lineNumbers;
  _ReceiptFilter? _filter;
  late final TextEditingController _scanController;
  late final FocusNode _scanFocusNode;
  late final ScrollController _linesScrollController;
  late final CreateDraftSession _draftSession;
  late Map<String, dynamic> _savedPayload;
  late bool _legacyDifference;
  WarehouseAcceptanceRequest? _retryRequest;
  bool _saving = false;
  bool _resolving = false;
  bool _choosing = false;
  bool _persistenceFailed = false;
  bool _unversionedRetry = false;
  bool _unsafeQuantityRetry = false;
  bool _mayHaveBeenAccepted = false;
  bool _useNumericScanKeyboard = true;
  bool _scanSoftKeyboardRequested = false;
  bool _togglingKeyboard = false;
  String? _selectedGuid;
  String? _unitMessage;
  String? _validationMessage;
  String _scanQuery = '';

  @override
  void initState() {
    super.initState();
    _drafts = widget.detail.items
        .map(_AcceptanceLineDraft.fromDetailItem)
        .toList(growable: false);
    _lineNumbers = {
      for (final (index, draft) in _drafts.indexed) draft: index + 1,
    };
    final savedLines = widget.draft?.payload['rows'];
    final trustedVersion = widget.draft?.payload['schemaVersion'] == 1;
    final savedRequest = widget.draft?.payload['request'];
    _legacyDifference = _requiresDifferenceReview(widget.draft);
    _unversionedRetry = savedRequest != null && !trustedVersion;
    if (trustedVersion && savedRequest is Map<String, dynamic>) {
      _retryRequest = WarehouseAcceptanceRequest.fromJson(savedRequest);
      _mayHaveBeenAccepted =
          widget.draft!.payload['mayHaveBeenAccepted'] != false;
    }
    final frozenQuantities = {
      for (final line
          in _retryRequest?.lines ?? const <WarehouseAcceptanceRequestLine>[])
        line.movementGuid: line.receivedQuantity,
    };
    for (final draft in _drafts) {
      if (savedLines is Map && savedLines[draft.movementGuid] is Map) {
        final saved = savedLines[draft.movementGuid] as Map;
        final raw = saved['quantity']?.toString() ?? '';
        final normalized = draft.isPiece ? normalizePieceCountInput(raw) : raw;
        final changed = raw != normalized;
        draft.receivedQuantityController.text = savedRequest == null
            ? normalized
            : raw;
        draft.verified = trustedVersion && saved['verified'] == true;
        // Older drafts could be verified without ever receiving a suggestion.
        draft.suggestionUsed = saved['suggestionUsed'] == true;
        draft.confirmed =
            trustedVersion &&
            !changed &&
            saved['confirmed'] == true &&
            draft.validQuantity &&
            (draft.verified || draft.receivedQuantity == 0);
        if (savedRequest == null &&
            (changed || (saved['confirmed'] == true && !draft.validQuantity))) {
          _validationMessage =
              'Miktarı kontrol edip ilgili satırı tekrar onaylayın.';
        }
      }
      // Never repair a payload which may already have reached Mikro.
      final frozen = frozenQuantities[draft.movementGuid];
      if (frozen != null &&
          draft.isPiece &&
          (!isWholeQuantity(frozen) ||
              !draft.validQuantity ||
              draft.receivedQuantity != frozen)) {
        _unsafeQuantityRetry = true;
      }
    }
    _draftSession = CreateDraftSession(
      draft: widget.draft,
      repository:
          _legacyDifference ||
              _unversionedRetry ||
              _unsafeQuantityRetry ||
              !widget.canSubmit
          ? null
          : widget.draftRepository,
      hasContent: () => _hasDraftActivity,
      buildTitle: () => widget.detail.header.documentNoLabel,
      buildPayload: () => _savedPayload = {
        'schemaVersion': 1,
        if (_legacyDifference) 'submitErrorCode': warehouseLegacyDifferenceCode,
        'mayHaveBeenAccepted': _mayHaveBeenAccepted,
        'detail': warehouseAcceptanceSnapshot(widget.detail),
        'rows': {
          for (final d in _drafts)
            d.movementGuid: {
              'quantity': d.receivedQuantityController.text,
              'verified': d.verified,
              'suggestionUsed': d.suggestionUsed,
              'confirmed': d.confirmed,
            },
        },
        if (_retryRequest != null) 'request': _retryRequest!.toJson(),
      },
      onPersistenceChanged: (error) {
        if (mounted) {
          setState(() {
            _persistenceFailed = error != null;
          });
        }
      },
    );
    for (final d in _drafts) {
      var previousQuantity = d.receivedQuantityController.text;
      d.receivedQuantityController.addListener(() {
        if (d.receivedQuantityController.text == previousQuantity) return;
        previousQuantity = d.receivedQuantityController.text;
        d.suggestionUsed = true;
        d.confirmed = false;
        // Keep an edited field mounted if its confirmation is invalidated.
        if (_filter != _ReceiptFilter.pending) _filter = null;
        _draftSession.scheduleSave();
        if (mounted) setState(() {});
      });
    }
    _scanController = TextEditingController();
    _scanFocusNode = FocusNode();
    _linesScrollController = ScrollController();
    _scanController.addListener(_handleScanTextChanged);
    _focusScanField();
  }

  @override
  void dispose() {
    final onDraftSaved = widget.onDraftSaved;
    if (onDraftSaved != null) {
      unawaited(
        _draftSession.flush().then<void>((_) {
          onDraftSaved();
        }, onError: (_, _) {}),
      );
    }
    _draftSession.dispose();
    _scanController.removeListener(_handleScanTextChanged);
    _scanController.dispose();
    _scanFocusNode.dispose();
    _linesScrollController.dispose();
    for (final draft in _drafts) {
      draft.dispose();
    }
    super.dispose();
  }

  void _handleScanTextChanged() {
    final nextQuery = _scanController.text;
    if (nextQuery == _scanQuery) {
      return;
    }
    final changed = nextQuery.trim().isEmpty != _scanQuery.trim().isEmpty;
    _scanQuery = nextQuery;
    if (changed) setState(() {});
  }

  void _focusScanField() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _scanFocusNode.requestFocus();
      }
    });
  }

  bool _matchesFilter(_AcceptanceLineDraft draft) => switch (_filter) {
    null => true,
    _ReceiptFilter.pending => !draft.confirmed,
    _ReceiptFilter.confirmed => draft.confirmed,
    _ReceiptFilter.difference => draft.confirmed && draft.differenceValue != 0,
  };

  List<_AcceptanceLineDraft> get _visibleDrafts {
    final result = _drafts.where(_matchesFilter).toList();
    final index = result.indexWhere((d) => d.movementGuid == _selectedGuid);
    if (index > 0) result.insert(0, result.removeAt(index));
    return result;
  }

  bool get _hasDraftActivity =>
      _retryRequest != null ||
      _unversionedRetry ||
      _mayHaveBeenAccepted ||
      _drafts.any(
        (d) =>
            d.verified ||
            d.confirmed ||
            d.receivedQuantityController.text.trim().isNotEmpty,
      );

  bool get _locked =>
      widget.refreshing ||
      widget.refreshError != null ||
      _legacyDifference ||
      widget.isSubmitting ||
      _saving ||
      _retryRequest != null ||
      _unversionedRetry;

  Future<void> _toggleScanKeyboardMode() async {
    if (_locked || _resolving || _togglingKeyboard || !widget.canSubmit) {
      return;
    }
    _togglingKeyboard = true;
    try {
      _scanFocusNode.unfocus();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (!mounted || _locked || _resolving || !widget.canSubmit) {
        return;
      }
      setState(() {
        _useNumericScanKeyboard = !_useNumericScanKeyboard;
        _scanSoftKeyboardRequested = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _locked || _resolving || !widget.canSubmit) {
          return;
        }
        _scanFocusNode.requestFocus();
        SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      });
    } finally {
      _togglingKeyboard = false;
    }
  }

  Future<void> _scanWithCamera() async {
    if (_locked || _resolving || _choosing || !widget.canSubmit) {
      return;
    }
    if (!supportsCameraBarcodeScanning) {
      setState(() {
        _validationMessage =
            'Bu cihazda kamera ile barkod okutma desteklenmiyor.';
      });
      _focusScanField();
      return;
    }

    final barcode = await openBarcodeCameraScanner(
      context,
      title: 'Mal Kabul Barkod Kamerasi',
      subtitle: 'Barkodu okutun; eslesen evrak satiri acilacak.',
    );
    if (!mounted) {
      return;
    }
    if (barcode == null || barcode.trim().isEmpty) {
      _focusScanField();
      return;
    }

    _scanController.text = barcode.trim();
    await _resolveScan();
  }

  Future<void> _resolveScan() async {
    final barcode = _scanController.text.trim();
    if (_locked ||
        _resolving ||
        _choosing ||
        barcode.isEmpty ||
        !widget.canSubmit) {
      return;
    }
    final repository = widget.barcodeRepository;
    if (repository == null) {
      setState(() {
        _validationMessage = 'Barkod cozumleme kullanilamiyor.';
      });
      return;
    }
    setState(() {
      _resolving = true;
      _validationMessage = null;
    });
    try {
      final resolved = await repository.resolveBarcode(
        accessToken: widget.accessToken,
        request: BarcodeResolutionRequest(
          barcode: barcode,
          screenCode: 'depo-mal-kabulleri',
          warehouseNo: widget.detail.header.targetWarehouseNo.toString(),
          targetWarehouseNo: widget.detail.header.targetWarehouseNo.toString(),
        ),
      );
      if (!mounted) return;
      final resolvedCode = resolved.isFound
          ? resolved.stockCode.trim().toUpperCase()
          : '';
      final enteredCode = barcode.toUpperCase();
      final barcodeRows = <_AcceptanceLineDraft>[];
      final codeRows = <_AcceptanceLineDraft>[];
      for (final row in _drafts) {
        final code = row.stockCode.trim().toUpperCase();
        if (code.isEmpty) continue;
        if (code == resolvedCode) {
          barcodeRows.add(row);
        } else if (code == enteredCode) {
          codeRows.add(row);
        }
      }
      final matches = [...barcodeRows, ...codeRows];
      if (matches.isEmpty) {
        setState(() {
          _validationMessage = 'Barkod bu evrakin satirlarinda bulunamadi.';
        });
        return;
      }
      setState(() {
        _resolving = false;
        _choosing = true;
      });
      final selected = matches.length == 1 && codeRows.isEmpty
          ? matches.single
          : await _chooseScanRow(resolved, barcodeRows, codeRows);
      if (!mounted || selected == null || _locked || !widget.canSubmit) return;
      // For both shipments and returns, the scan identifies the movement;
      // the document supplies the quantity, not the barcode weight or unit.
      selected.suggestShippedQuantity();
      final labelUnit = codeRows.contains(selected)
          ? ''
          : resolved.matchedUnitName.trim();
      setState(() {
        selected.verified = true;
        _selectedGuid = selected.movementGuid;
        if (!_matchesFilter(selected)) _filter = null;
        _scanSoftKeyboardRequested = false;
        _unitMessage =
            labelUnit.isNotEmpty &&
                resolved.resolutionSource != 'stock-code' &&
                _AcceptanceLineDraft._unitKey(labelUnit) !=
                    _AcceptanceLineDraft._unitKey(selected.unitName)
            ? 'Barkod birimi: $labelUnit. Evrak / sayim birimi: ${selected.unitName}.'
            : null;
      });
      _draftSession.scheduleSave();
      _scanController.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _linesScrollController.hasClients) {
          _linesScrollController.jumpTo(0);
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _validationMessage = 'Barkod cozumlenemedi. Tekrar deneyin.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _resolving = false;
          _choosing = false;
        });
      }
    }
  }

  Future<_AcceptanceLineDraft?> _chooseScanRow(
    BarcodeResolutionResult resolved,
    List<_AcceptanceLineDraft> barcodeRows,
    List<_AcceptanceLineDraft> codeRows,
  ) {
    final conflict = codeRows.isNotEmpty;
    return showDialog<_AcceptanceLineDraft>(
      context: context,
      builder: (dialogContext) {
        Widget option(_AcceptanceLineDraft row, String source) =>
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, row),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (conflict)
                    Text(
                      '$source · ${row.stockCode}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  Text('${row.stockName} - Satir ${_lineNumbers[row]}'),
                  Text('${row.extraInfo} · ${row.shippedText} ${row.unitName}'),
                  if (conflict)
                    const Text(
                      'Bu ürünü doğrula',
                      style: TextStyle(color: Color(0xFF186A3B)),
                    ),
                ],
              ),
            );
        return SimpleDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 16,
          ),
          title: Text(conflict ? 'Ürünü kontrol edin' : 'Evrak satiri'),
          children: [
            if (conflict)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 6,
                ),
                child: Text(
                  resolved.isFound
                      ? 'Barkod başka ürüne ait: ${resolved.stockCode} ${resolved.stockName}. Elinizdeki ürünü kontrol edip doğru satırı seçin.'
                      : 'Barkod bulunamadı. Stok kodu eşleşti. Elinizdeki ürünü kontrol edin.',
                ),
              ),
            for (final row in barcodeRows) option(row, 'Barkod'),
            for (final row in codeRows) option(row, 'Stok kodu'),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Vazgeç'),
            ),
          ],
        );
      },
    );
  }

  void _confirmLine(_AcceptanceLineDraft draft, {bool zero = false}) {
    if (_locked || !widget.canSubmit) return;
    if (zero) draft.receivedQuantityController.text = '0';
    if (!draft.validQuantity || (!zero && !draft.verified)) {
      setState(() {
        _validationMessage =
            'Urunu barkodla dogrulayin ve gecerli sayim miktari girin.';
      });
      return;
    }
    setState(() {
      draft.confirmed = true;
      _scanSoftKeyboardRequested = false;
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _focusScanField();
  }

  void _undoZeroLine(_AcceptanceLineDraft draft) {
    if (_locked || !widget.canSubmit) return;
    draft.receivedQuantityController.clear();
    setState(() {
      draft.confirmed = false;
      _scanSoftKeyboardRequested = false;
      _validationMessage = null;
    });
    _draftSession.scheduleSave();
    _focusScanField();
  }

  bool get _hasDiscrepancy {
    return _drafts.any(
      (draft) => draft.validQuantity && draft.differenceType != 'none',
    );
  }

  bool get _hasRequiredEDespatch {
    return widget.detail.header.hasRequiredEDespatchForAcceptance;
  }

  Future<bool> _confirmAcceptance() async {
    final missing = _drafts
        .where((d) => d.validQuantity && d.differenceValue < 0)
        .toList();
    final totals = <String, double>{};
    for (final d in missing) {
      totals.update(
        d.unitName,
        (total) => total - d.differenceValue,
        ifAbsent: () => -d.differenceValue,
      );
    }
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            title: const Text('Mal Kabul Onayi'),
            content: SizedBox(
              width: 340,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${missing.length} eksik satir'),
                    if (missing.isEmpty) const Text('Fark iadesi yok'),
                    for (final entry in totals.entries)
                      Text(
                        'Iade toplami: ${AppFormatters.quantity(entry.value)} ${entry.key}',
                      ),
                    for (final d in missing)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '${d.stockCode} · ${d.stockName}\n${d.extraInfo}\nSevk ${AppFormatters.quantity(d.shippedQuantity)}, kabul ${AppFormatters.quantity(d.receivedQuantity)}, iade ${AppFormatters.quantity(-d.differenceValue)} ${d.unitName}',
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Vazgec'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Onayla ve Gonder'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _submit() async {
    if (widget.refreshing || widget.refreshError != null) return;
    if (_legacyDifference || _unversionedRetry || _unsafeQuantityRetry) return;
    if (widget.isSubmitting ||
        _saving ||
        _resolving ||
        _choosing ||
        !widget.canSubmit) {
      return;
    }

    if (!_hasRequiredEDespatch) {
      setState(() {
        _validationMessage =
            'Gonderen taraf e-irsaliyesi olusmadan depo mal kabul yapilamaz.';
      });
      return;
    }

    if (_drafts.isEmpty) {
      setState(() {
        _validationMessage = 'Kabul edilecek satir bulunamadi.';
      });
      return;
    }

    if (_retryRequest == null &&
        !widget.detail.header.isReturn &&
        _drafts.any(
          (draft) => draft.validQuantity && draft.differenceValue > 0,
        )) {
      setState(() {
        _filter = null;
        _validationMessage =
            'Kabul miktari sevk miktarini asamaz. Fazla urun icin ayri sevk gerekir.';
      });
      return;
    }

    if (_retryRequest == null &&
        _drafts.any((draft) => !draft.validQuantity || !draft.confirmed)) {
      setState(() {
        _filter = null;
        _validationMessage =
            'Her satiri onaylayin veya gelmeyen satiri sifir olarak onaylayin.';
      });
      return;
    }

    if (!widget.detail.header.isReturn &&
        _drafts.any(
          (d) => d.unitPointer > 1 && d.validQuantity && d.differenceValue < 0,
        )) {
      setState(() {
        _validationMessage =
            'Ana birim disindaki eksik satirlar otomatik fark iadesiyle kabul edilemiyor.';
      });
      return;
    }

    if (widget.draft == null) {
      setState(() {
        _validationMessage =
            'Kullanici oturumu dogrulanamadi; yerel kabul kaydi olusturulamiyor.';
      });
      return;
    }
    setState(() {
      _saving = true;
      _validationMessage = null;
    });
    FocusScope.of(context).unfocus();
    final previouslyUncertain = _mayHaveBeenAccepted;
    var sent = false;
    try {
      if (_retryRequest == null && !widget.detail.header.isReturn) {
        if (!await _confirmAcceptance() || !mounted) return;
      }
      _retryRequest ??= WarehouseAcceptanceRequest(
        allowDiscrepancy: _hasDiscrepancy,
        createDifferenceReturn: !widget.detail.header.isReturn,
        lines: _drafts
            .map(
              (draft) => WarehouseAcceptanceRequestLine(
                movementGuid: draft.movementGuid,
                receivedQuantity: draft.receivedQuantity,
              ),
            )
            .toList(growable: false),
      );
      _mayHaveBeenAccepted = true;
      _draftSession.scheduleSave();
      await _draftSession.flush();
      if (!mounted) return;
      final onDraftSaved = widget.onDraftSaved;
      sent = true;
      final outcome = await widget.onSubmit(_retryRequest!);
      if (outcome == WarehouseAcceptanceSubmitOutcome.legacyDifference) {
        _legacyDifference = true;
        // Keep the exact pre-POST evidence even if the route closed in flight.
        await _draftSession.repository!.saveDraft(
          _draftSession.draft!.copyWith(
            updatedAt: DateTime.now(),
            payload: {
              ..._savedPayload,
              'submitErrorCode': warehouseLegacyDifferenceCode,
            },
          ),
        );
        onDraftSaved?.call();
      } else if (outcome == WarehouseAcceptanceSubmitOutcome.rejected &&
          !previouslyUncertain) {
        _retryRequest = null;
        _mayHaveBeenAccepted = false;
        _draftSession.scheduleSave();
        await _draftSession.flush();
      } else if (outcome == WarehouseAcceptanceSubmitOutcome.completed) {
        _draftSession.markSubmittedWithoutFlush();
        await widget.draftRepository.deleteDraft(widget.draft!.id);
        if (mounted) Navigator.of(context).pop();
      }
    } catch (_) {
      if (_legacyDifference) {
        _persistenceFailed = true;
        _draftSession.scheduleSave();
        return;
      }
      if (!sent) {
        _mayHaveBeenAccepted = previouslyUncertain;
        _draftSession.scheduleSave();
      }
      if (mounted) {
        setState(() {
          _validationMessage =
              'Kayit sonucu tamamlanamadi. Taslak korunuyor; ayni istegi tekrar deneyin.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final submitError = _legacyDifference ? null : widget.submitError;
    final hasRequiredEDespatch = _hasRequiredEDespatch;
    final statusMessage =
        widget.refreshError ??
        _validationMessage ??
        submitError ??
        (!hasRequiredEDespatch
            ? 'E-irsaliye doğrulanamadı. Durumu yenileyin.'
            : !widget.canSubmit
            ? 'Bu kullanicida mal kabul kaydetme yetkisi yok.'
            : null);
    final statusIsError =
        widget.refreshError != null ||
        _validationMessage != null ||
        submitError != null;
    final visibleDrafts = _visibleDrafts;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final confirmed = _drafts.where((d) => d.confirmed).length;
    final differences = _drafts
        .where((d) => d.confirmed && d.differenceValue != 0)
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: ProductLookupField(
                controller: _scanController,
                focusNode: _scanFocusNode,
                autofocus: true,
                suppressSoftKeyboard: !_scanSoftKeyboardRequested,
                enabled: !_locked && !_resolving && widget.canSubmit,
                keyboardType: _useNumericScanKeyboard
                    ? TextInputType.number
                    : TextInputType.text,
                labelText: 'Barkod okut',
                hintText: 'Evrak kalemini dogrula',
                onSubmit: _resolveScan,
                suffixIcon: _scanQuery.trim().isEmpty
                    ? const Icon(Icons.qr_code_scanner_rounded, size: 18)
                    : IconButton(
                        onPressed: () {
                          _scanController.clear();
                          setState(() {
                            _scanQuery = '';
                          });
                          _focusScanField();
                        },
                        tooltip: 'Temizle',
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
              ),
            ),
            const SizedBox(width: 4),
            Tooltip(
              message: _useNumericScanKeyboard
                  ? 'Metin klavyesine gec'
                  : 'Sayisal klavyeye gec',
              child: OutlinedButton(
                key: const ValueKey<String>(
                  'warehouse-acceptance-keyboard-toggle',
                ),
                onPressed: !_locked && !_resolving && widget.canSubmit
                    ? _toggleScanKeyboardMode
                    : null,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(36, 40),
                  maximumSize: const Size(44, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: Text(
                  _useNumericScanKeyboard ? 'ABC' : '123',
                  maxLines: 1,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton.filled(
              onPressed:
                  !_locked &&
                      !_resolving &&
                      !_choosing &&
                      widget.canSubmit &&
                      _scanQuery.trim().isNotEmpty
                  ? _resolveScan
                  : null,
              tooltip: 'Barkodu dogrula',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 38, height: 40),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.search_rounded, size: 20),
            ),
            const SizedBox(width: 4),
            IconButton.filledTonal(
              onPressed:
                  !_locked && !_resolving && !_choosing && widget.canSubmit
                  ? _scanWithCamera
                  : null,
              tooltip: 'Kamera ile oku',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 38, height: 40),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.photo_camera_back_rounded, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 5),
        if (_resolving) const LinearProgressIndicator(),
        if (_unitMessage != null)
          Text(_unitMessage!, style: Theme.of(context).textTheme.bodySmall),
        if (!keyboard && _drafts.length > 1)
          TerminalLineFilters<_ReceiptFilter>(
            selected: _filter,
            options: {
              _ReceiptFilter.pending: 'Kalan ${_drafts.length - confirmed}',
              _ReceiptFilter.confirmed: 'Onaylı $confirmed',
              _ReceiptFilter.difference: 'Fark $differences',
            },
            onChanged: (value) {
              setState(() => _filter = value);
              if (_linesScrollController.hasClients) {
                _linesScrollController.jumpTo(0);
              }
            },
          )
        else if (!keyboard)
          Text(
            '$confirmed/${_drafts.length} onayli',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontSize: 11.5,
              color: const Color(0xFF536171),
              fontWeight: FontWeight.w700,
            ),
          ),
        if (!keyboard) const SizedBox(height: 5),
        Expanded(
          child: visibleDrafts.isEmpty
              ? Center(
                  child: TextButton(
                    onPressed: () => setState(() => _filter = null),
                    child: const Text('Tüm kalemleri göster'),
                  ),
                )
              : ListView.separated(
                  controller: _linesScrollController,
                  key: const ValueKey<String>('warehouse-acceptance-lines'),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.only(bottom: 4),
                  itemCount: visibleDrafts.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final lineDraft = visibleDrafts[index];
                    return _AcceptanceLineCard(
                      key: ValueKey(lineDraft.movementGuid),
                      lineNo: _lineNumbers[lineDraft]!,
                      draft: lineDraft,
                      enabled: widget.canSubmit && !_locked,
                      isReturn: widget.detail.header.isReturn,
                      isSelected: lineDraft.movementGuid == _selectedGuid,
                      onConfirm: () => _confirmLine(lineDraft),
                      onZero: () => _confirmLine(lineDraft, zero: true),
                      onUndoZero: () => _undoZeroLine(lineDraft),
                      onChanged: () {
                        setState(() {
                          _validationMessage = null;
                        });
                      },
                    );
                  },
                ),
        ),
        if (_legacyDifference ||
            _retryRequest != null ||
            _unversionedRetry ||
            _persistenceFailed ||
            statusMessage != null)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: keyboard ? 48 : 116),
            child: SingleChildScrollView(
              primary: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_legacyDifference)
                    const _InfoBlock(
                      message:
                          'Evrak daha once kabul edilmis. Otomatik fark iadesi yapilamaz. Mal Kabul Farklari raporunu kontrol edin.',
                    )
                  else if (_unsafeQuantityRetry)
                    const _ErrorBlock(
                      message:
                          'Eski istekte adet miktarı tutarsız. Tekrar göndermeyin. Destek ekibi kabul ve iadeyi kontrol etmeli.',
                    )
                  else if (_retryRequest != null)
                    const _InfoBlock(
                      message:
                          'Kabul / fark iadesi sonucu bekliyor. Ayni istek korunuyor.',
                    ),
                  if (_unversionedRetry)
                    const _ErrorBlock(
                      message:
                          'Eski surumden kalan istek korunuyor. Fark raporundan sunucu kaydiyla yeniden deneyin.',
                    ),
                  if (_persistenceFailed)
                    _ErrorBlock(
                      message: _legacyDifference
                          ? 'Inceleme durumu kaydedilemedi. Evragi tekrar gondermeyin.'
                          : 'Yerel taslak kaydedilemedi. Yeniden deneyin.',
                    ),
                  if (statusMessage != null) ...<Widget>[
                    const SizedBox(height: 4),
                    if (statusIsError)
                      _ErrorBlock(message: statusMessage)
                    else
                      _InfoBlock(message: statusMessage),
                  ],
                ],
              ),
            ),
          ),
        const SizedBox(height: 6),
        if (!_legacyDifference)
          Row(
            children: [
              if (_retryRequest == null && !_unversionedRetry)
                IconButton(
                  tooltip: 'Durumu Yenile',
                  onPressed:
                      widget.refreshing ||
                          _saving ||
                          widget.isSubmitting ||
                          _resolving ||
                          _choosing
                      ? null
                      : () {
                          setState(() => _validationMessage = null);
                          widget.onRefresh();
                        },
                  icon: widget.refreshing
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
              Expanded(
                child: FilledButton.icon(
                  onPressed:
                      widget.canSubmit &&
                          !widget.refreshing &&
                          widget.refreshError == null &&
                          hasRequiredEDespatch &&
                          !widget.isSubmitting &&
                          !_saving &&
                          !_resolving &&
                          !_choosing &&
                          !_unversionedRetry &&
                          !_unsafeQuantityRetry
                      ? _submit
                      : null,
                  icon: widget.isSubmitting
                      ? const SizedBox(
                          height: 16,
                          width: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.inventory_2_rounded),
                  label: Text(
                    widget.isSubmitting || _saving
                        ? 'Kaydediliyor...'
                        : _unsafeQuantityRetry
                        ? 'Destek gerekli'
                        : _retryRequest != null
                        ? 'Ayni Istegi Tekrar Dene'
                        : 'Kabul Et',
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _AcceptanceLineCard extends StatelessWidget {
  const _AcceptanceLineCard({
    super.key,
    required this.lineNo,
    required this.draft,
    required this.onChanged,
    required this.enabled,
    required this.onConfirm,
    required this.onZero,
    required this.onUndoZero,
    required this.isReturn,
    this.isSelected = false,
  });

  static const Color _confirmButtonBackground = Color(0xFF186A3B);

  final int lineNo;
  final _AcceptanceLineDraft draft;
  final VoidCallback onChanged;
  final bool enabled;
  final VoidCallback onConfirm;
  final VoidCallback onZero;
  final VoidCallback onUndoZero;
  final bool isReturn;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isZeroConfirmed = draft.confirmed && draft.receivedQuantity == 0;
    final ready = draft.verified && draft.validQuantity;
    final excess = ready && !isReturn && draft.differenceValue > 0;
    final missing = ready && draft.differenceValue < 0;
    var confirmLabel = 'Onayla';
    if (excess) {
      confirmLabel = 'Fazla Miktar';
    } else if (draft.confirmed && !isZeroConfirmed) {
      confirmLabel = 'Onaylandi';
    } else if (ready && draft.differenceValue == 0) {
      confirmLabel = 'Tam Kabul';
    } else if (missing && !isZeroConfirmed) {
      confirmLabel = '${AppFormatters.quantity(-draft.differenceValue)} Eksik';
    }
    final isMissingConfirmed =
        draft.confirmed && draft.differenceType == 'missing';
    final isExcessConfirmed =
        draft.confirmed && draft.differenceType == 'excess';
    final cardColor = isZeroConfirmed || isMissingConfirmed
        ? const Color(0xFFFFF8EC)
        : isExcessConfirmed
        ? const Color(0xFFFFF3F3)
        : draft.confirmed
        ? const Color(0xFFF1F9F4)
        : isSelected
        ? const Color(0xFFF3FAF6)
        : theme.colorScheme.surface;
    final borderColor = isZeroConfirmed || isMissingConfirmed
        ? const Color(0xFFE7C582)
        : isExcessConfirmed
        ? const Color(0xFFEAA3A3)
        : draft.confirmed || isSelected
        ? _confirmButtonBackground
        : theme.colorScheme.outlineVariant.withAlpha(115);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
        boxShadow: isSelected
            ? <BoxShadow>[
                BoxShadow(
                  color: _confirmButtonBackground.withAlpha(28),
                  blurRadius: 6,
                  offset: const Offset(0, 1),
                ),
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isZeroConfirmed || isMissingConfirmed
                      ? const Color(0xFF9A5A00)
                      : draft.confirmed
                      ? _confirmButtonBackground
                      : theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: draft.confirmed
                        ? Colors.transparent
                        : theme.colorScheme.outlineVariant.withAlpha(110),
                  ),
                ),
                child: draft.confirmed
                    ? Icon(
                        isZeroConfirmed
                            ? Icons.block_rounded
                            : Icons.check_rounded,
                        size: 15,
                        color: Colors.white,
                      )
                    : Text(
                        lineNo.toString().padLeft(2, '0'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          height: 1,
                          color: theme.colorScheme.onSurface,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  draft.stockName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontSize: 13.5,
                    height: 1.12,
                    fontWeight: FontWeight.w900,
                    color: const Color(0xFF182230),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (draft.confirmed)
                _DifferenceBadge(type: draft.differenceType)
              else
                Text('Bekliyor', style: theme.textTheme.labelSmall),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.qr_code_scanner_rounded,
                size: 14,
                color: theme.colorScheme.onSurface.withAlpha(185),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      draft.stockCode,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11.5,
                        color: theme.colorScheme.onSurface.withAlpha(215),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'Evrak ${draft.shippedText} ${draft.unitName}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11.5,
                        color: const Color(0xFF1C2D40),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (draft.extraInfo.isNotEmpty)
                      Text(
                        draft.extraInfo,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TerminalQuantityStepper(
            controller: draft.receivedQuantityController,
            unitLabel: draft.unitName,
            enabled: enabled && draft.verified,
            label: 'Sayilan',
            minimum: 0,
            dense: true,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.allow(RegExp(r'[0-9,\.]')),
            ],
            onChanged: (_) => onChanged(),
          ),
          if (draft.isPiece &&
              draft.receivedQuantityController.text.isNotEmpty &&
              !draft.validQuantity)
            Text(
              'Adet tam sayı olmalı (0-100000). Örnek: 2500',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                flex: 5,
                child: FilledButton.icon(
                  onPressed: enabled && ready && !excess && !isZeroConfirmed
                      ? onConfirm
                      : null,
                  icon: Icon(
                    excess
                        ? Icons.warning_amber_rounded
                        : draft.confirmed && !isZeroConfirmed
                        ? Icons.check_circle_rounded
                        : Icons.check_rounded,
                    size: 16,
                  ),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(confirmLabel, maxLines: 1),
                  ),
                  style: FilledButton.styleFrom(
                    disabledBackgroundColor: excess
                        ? theme.colorScheme.errorContainer
                        : null,
                    disabledForegroundColor: excess
                        ? theme.colorScheme.onErrorContainer
                        : null,
                    backgroundColor: draft.confirmed && !isZeroConfirmed
                        ? const Color(0xFFE6F7EE)
                        : missing
                        ? const Color(0xFF9A4B00)
                        : _confirmButtonBackground,
                    foregroundColor: draft.confirmed && !isZeroConfirmed
                        ? _confirmButtonBackground
                        : Colors.white,
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 0,
                    ),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 4,
                child: isZeroConfirmed
                    ? OutlinedButton.icon(
                        onPressed: enabled ? onUndoZero : null,
                        icon: const Icon(Icons.undo_rounded, size: 15),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF9A5A00),
                          side: const BorderSide(color: Color(0xFFE7C582)),
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 0,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        label: const Text(
                          'Geri Al',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      )
                    : OutlinedButton(
                        onPressed: enabled ? onZero : null,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: theme.colorScheme.error,
                          side: BorderSide(color: theme.colorScheme.error),
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 0,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: const Text(
                          'Gelmedi (0)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
              ),
            ],
          ),
          if (draft.confirmed) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              isZeroConfirmed
                  ? 'Gelmedi (0) islendi · ${isReturn ? 'Eksik' : 'Iade'}: ${AppFormatters.quantity(draft.differenceValue.abs())} ${draft.unitName}'
                  : '${draft.differenceValue < 0 ? (isReturn ? 'Eksik' : 'Iade') : 'Fark'}: ${AppFormatters.quantity(draft.differenceValue.abs())} ${draft.unitName}',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: isZeroConfirmed || isMissingConfirmed
                    ? const Color(0xFF8A4B00)
                    : isExcessConfirmed
                    ? const Color(0xFF7A1818)
                    : _confirmButtonBackground,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _tokenUserId(String token) {
  try {
    final parts = token.split('.');
    if (parts.length != 3) return '';
    final claims =
        jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))))
            as Map<String, dynamic>;
    return (claims['sub'] ??
                claims['nameid'] ??
                claims['userId'] ??
                claims['http://schemas.xmlsoap.org/ws/2005/05/identity/claims/nameidentifier'])
            ?.toString() ??
        '';
  } on FormatException {
    return '';
  } on TypeError {
    return '';
  }
}

class _AcceptanceResultBanner extends StatelessWidget {
  const _AcceptanceResultBanner({required this.result});

  final WarehouseAcceptanceResult result;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFE9F6EE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFB0DEC0)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: <Widget>[
          _MiniMetric(label: 'Son kabul', value: result.documentNoLabel),
          _MiniMetric(label: 'Tip', value: result.isReturn ? 'Iade' : 'Sevk'),
          _MiniMetric(
            label: 'Toplam kabul',
            value: AppFormatters.quantity(result.totalReceivedQuantity),
          ),
          _MiniMetric(
            label: 'Eksik',
            value: AppFormatters.quantity(result.totalMissingQuantity),
          ),
          _MiniMetric(
            label: 'Fazla',
            value: AppFormatters.quantity(result.totalExcessQuantity),
          ),
          _MiniMetric(
            label: 'Durum',
            value: result.hasDiscrepancy
                ? result.differenceResolutionStatus
                : 'tam',
          ),
        ],
      ),
    );
  }
}

class _AcceptanceLineDraft {
  _AcceptanceLineDraft({
    required this.movementGuid,
    required this.stockCode,
    required this.stockName,
    required this.unitName,
    required this.unitPointer,
    required this.shippedQuantity,
    required this.extraInfo,
  }) : receivedQuantityController = TextEditingController();

  factory _AcceptanceLineDraft.fromDetailItem(
    WarehouseAcceptanceDetailItem item,
  ) {
    final cleanNote = terminalDisplayableNote(item.description);
    final extra = <String>[
      ?cleanNote,
      if (item.partyCode.isNotEmpty) 'Parti ${item.partyCode}',
      if (item.lotNo > 0) 'Lot ${item.lotNo}',
    ].join(' · ');

    return _AcceptanceLineDraft(
      movementGuid: item.movementGuid,
      stockCode: item.stockCode,
      stockName: item.stockName,
      unitName: item.unitName,
      unitPointer: item.unitPointer,
      shippedQuantity: item.quantity,
      extraInfo: extra,
    );
  }

  final String movementGuid;
  final String stockCode;
  final String stockName;
  final String unitName;
  final int unitPointer;
  final double shippedQuantity;
  final String extraInfo;
  final TextEditingController receivedQuantityController;
  bool verified = false;
  bool confirmed = false;
  bool suggestionUsed = false;

  bool get isPiece => isPieceQuantityUnit(unitName);
  String get shippedText => shippedQuantity
      .toStringAsFixed(6)
      .replaceFirst(RegExp(r'\.?0+$'), '')
      .replaceAll('.', ',');

  static String _unitKey(String name) {
    if (isPieceQuantityUnit(name)) return 'ADET';
    final key = name.trim().toUpperCase().replaceAll('İ', 'I');
    return switch (key) {
      'KG.' || 'KILO' || 'KILOGRAM' || 'KGR' => 'KG',
      _ => key,
    };
  }

  void suggestShippedQuantity() {
    // A second scan must never replace a count, even one cleared by hand.
    if (suggestionUsed ||
        confirmed ||
        receivedQuantityController.text.isNotEmpty ||
        !shippedQuantity.isFinite ||
        shippedQuantity <= 0 ||
        shippedQuantity > terminalCreateMaximumQuantity) {
      return;
    }
    final text = shippedText;
    if (text != '0') {
      receivedQuantityController.text = text;
    }
  }

  double? get _count {
    final raw = receivedQuantityController.text.trim();
    final value = isPiece
        ? int.tryParse(raw, radix: 10)?.toDouble()
        : double.tryParse(raw.replaceAll(',', '.'));
    if (value == null ||
        !value.isFinite ||
        value < 0 ||
        value > terminalCreateMaximumQuantity) {
      return null;
    }
    return value;
  }

  bool get validQuantity => _count != null;
  double get receivedQuantity => _count ?? 0;

  double get differenceValue {
    final difference = receivedQuantity - shippedQuantity;
    return difference.abs() <= _warehouseAcceptanceQuantityTolerance
        ? 0
        : difference;
  }

  String get differenceType {
    if (differenceValue == 0) {
      return 'none';
    }

    return differenceValue < 0 ? 'missing' : 'excess';
  }

  String get shortGuid {
    if (movementGuid.length <= 8) {
      return movementGuid;
    }

    return movementGuid.substring(0, 8);
  }

  void dispose() {
    receivedQuantityController.dispose();
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant.withAlpha(80),
        ),
      ),
      child: Text(
        '$label: $value',
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w700,
          color: const Color(0xFF231C17),
        ),
      ),
    );
  }
}

class _DifferenceBadge extends StatelessWidget {
  const _DifferenceBadge({required this.type});

  final String type;

  @override
  Widget build(BuildContext context) {
    final (background, foreground, label) = switch (type) {
      'missing' => (const Color(0xFFFFF1D8), const Color(0xFF9A5A00), 'Eksik'),
      'excess' => (const Color(0xFFFFE5E5), const Color(0xFF7A1818), 'Fazla'),
      _ => (const Color(0xFFE6F7EE), const Color(0xFF1B7A46), 'Tam'),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _StateBadge extends StatelessWidget {
  const _StateBadge({required this.state});

  final int state;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (state) {
      1 => (const Color(0xFFE6F7EE), const Color(0xFF1B7A46)),
      0 => (const Color(0xFFFFF1D8), const Color(0xFF9A5A00)),
      _ => (const Color(0xFFE9EEF7), const Color(0xFF32598B)),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        _shippingStateLabel(state),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _DocumentTypeBadge extends StatelessWidget {
  const _DocumentTypeBadge({required this.isReturn});

  final bool isReturn;

  @override
  Widget build(BuildContext context) {
    final background = isReturn
        ? const Color(0xFFFFEEDB)
        : const Color(0xFFE9EEF7);
    final foreground = isReturn
        ? const Color(0xFF8A4B00)
        : const Color(0xFF32598B);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        isReturn ? 'Iade' : 'Sevk',
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _InfoBlock extends StatelessWidget {
  const _InfoBlock({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F9FD),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFD8DFEC)),
      ),
      child: Text(
        message,
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(color: const Color(0xFF35506D)),
      ),
    );
  }
}

class _ErrorBlock extends StatelessWidget {
  const _ErrorBlock({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFE5E5),
        borderRadius: BorderRadius.circular(14),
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

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Center(
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyLarge,
        ),
      ),
    );
  }
}

bool _requiresDifferenceReview(CreateDraft? draft) =>
    draft?.payload['submitErrorCode'] == warehouseLegacyDifferenceCode;

bool _isLockedAcceptanceDraft(CreateDraft draft) {
  return _requiresDifferenceReview(draft) ||
      draft.payload['request'] != null ||
      draft.payload['mayHaveBeenAccepted'] == true;
}

({int confirmed, int total}) _acceptanceDraftProgress(CreateDraft draft) {
  final detail = draft.payload['detail'];
  final items = detail is Map<String, dynamic> ? detail['items'] : null;
  final total = items is List ? items.length : 0;
  final rows = draft.payload['rows'];
  var confirmed = 0;
  if (rows is Map) {
    for (final value in rows.values) {
      if (value is Map && value['confirmed'] == true) {
        confirmed += 1;
      }
    }
  }
  return (confirmed: confirmed, total: total);
}

class _SavedAcceptanceDraftsPanel extends StatelessWidget {
  const _SavedAcceptanceDraftsPanel({
    required this.drafts,
    required this.onResume,
    required this.onDelete,
  });

  final List<CreateDraft> drafts;
  final ValueChanged<CreateDraft> onResume;
  final ValueChanged<CreateDraft> onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SectionCard(
      key: const ValueKey<String>('warehouse-acceptance-drafts-panel'),
      title: 'Yarim Kalan Kabuller',
      subtitle: '${drafts.length} yerel kayit devam etmeyi bekliyor.',
      dense: true,
      child: Column(
        children: <Widget>[
          for (var index = 0; index < drafts.length; index += 1)
            Padding(
              padding: EdgeInsets.only(top: index == 0 ? 0 : 8),
              child: _SavedAcceptanceDraftCard(
                draft: drafts[index],
                onResume: () => onResume(drafts[index]),
                onDelete: () => onDelete(drafts[index]),
                theme: theme,
              ),
            ),
        ],
      ),
    );
  }
}

class _SavedAcceptanceDraftCard extends StatelessWidget {
  const _SavedAcceptanceDraftCard({
    required this.draft,
    required this.onResume,
    required this.onDelete,
    required this.theme,
  });

  final CreateDraft draft;
  final VoidCallback onResume;
  final VoidCallback onDelete;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final locked = _isLockedAcceptanceDraft(draft);
    final progress = _acceptanceDraftProgress(draft);
    final detail = draft.payload['detail'];
    final headerMap = detail is Map<String, dynamic> ? detail['header'] : null;
    final header = headerMap is Map<String, dynamic>
        ? WarehouseAcceptanceListItem.fromJson(headerMap)
        : null;
    final routeLabel = header == null
        ? ''
        : '${header.sourceWarehouse} -> ${header.targetWarehouse}';
    final statusLabel = _requiresDifferenceReview(draft)
        ? 'Daha once kabul edilmis · Fark kontrolu gerekli'
        : locked
        ? 'Kayit / fark iadesi sonucu bekliyor'
        : progress.total > 0
        ? 'Sayim taslagi · ${progress.confirmed}/${progress.total} onayli'
        : 'Sayim taslagi';

    return Material(
      key: ValueKey<String>('warehouse-acceptance-draft-${draft.id}'),
      color: locked ? const Color(0xFFFFF8EC) : theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: locked
              ? const Color(0xFFE7C582)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onResume,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Icon(
                locked
                    ? Icons.pending_actions_rounded
                    : Icons.edit_note_rounded,
                color: locked
                    ? const Color(0xFF9A5B13)
                    : theme.colorScheme.primary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      _requiresDifferenceReview(draft)
                          ? 'Incele: ${draft.title}'
                          : 'Devam: ${draft.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    if (routeLabel.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        routeLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 2),
                    Text(
                      '$statusLabel · ${AppFormatters.dateTime(draft.updatedAt)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: locked
                            ? const Color(0xFF8A4B00)
                            : theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              if (!locked)
                IconButton(
                  key: ValueKey<String>(
                    'warehouse-acceptance-draft-delete-${draft.id}',
                  ),
                  tooltip: 'Taslagi sil',
                  onPressed: onDelete,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                )
              else
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: Color(0xFF9A5B13),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AcceptanceDraftStatusBadge extends StatelessWidget {
  const _AcceptanceDraftStatusBadge({required this.draft});

  final CreateDraft draft;

  @override
  Widget build(BuildContext context) {
    final locked = _isLockedAcceptanceDraft(draft);
    final progress = _acceptanceDraftProgress(draft);
    final label = _requiresDifferenceReview(draft)
        ? 'Fark kontrolu'
        : locked
        ? 'Sonuc bekliyor'
        : progress.total > 0
        ? 'Taslak ${progress.confirmed}/${progress.total}'
        : 'Taslak';
    final background = locked
        ? const Color(0xFFFFF1D8)
        : const Color(0xFFE6F7EE);
    final foreground = locked
        ? const Color(0xFF9A5A00)
        : const Color(0xFF186A3B);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

String _shippingStateLabel(int state) {
  return switch (state) {
    1 => 'Ulasti',
    0 => 'Yolda',
    _ => 'Durum $state',
  };
}
