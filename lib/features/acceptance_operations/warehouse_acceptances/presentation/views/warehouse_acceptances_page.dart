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
import 'package:furpa_merkez_terminal/shared/widgets/section_card.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

typedef WarehouseAcceptanceSubmitCallback =
    Future<WarehouseAcceptanceSubmitOutcome> Function(
      WarehouseAcceptanceRequest request,
    );

enum WarehouseAcceptanceSubmitOutcome { completed, rejected, uncertain }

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

  Future<void> _toggleSelection(
    WarehouseAcceptanceListItem item, {
    CreateDraft? saved,
  }) async {
    await _draftsReady;
    if (!mounted) return;
    _activeDraft = saved;
    if (_activeDraft == null) {
      for (final draft in _savedDrafts) {
        final snapshot = draft.payload['detail'];
        if (snapshot is! Map<String, dynamic>) continue;
        final h = WarehouseAcceptanceDetail.fromJson(snapshot).header;
        if (h.documentSerie == item.documentSerie &&
            h.documentOrderNo == item.documentOrderNo &&
            h.sourceWarehouseNo == item.sourceWarehouseNo &&
            h.targetWarehouseNo == item.targetWarehouseNo &&
            h.isReturn == item.isReturn) {
          _activeDraft = draft;
          break;
        }
      }
    }
    final snapshot = _activeDraft?.payload['detail'];
    final Future<void> detailLoad;
    if (snapshot is Map<String, dynamic>) {
      _controller.restoreAcceptance(
        item,
        WarehouseAcceptanceDetail.fromJson(snapshot),
      );
      detailLoad = Future<void>.value();
    } else {
      detailLoad = _controller.selectAcceptance(item);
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
              return Scaffold(
                appBar: AppBar(title: Text(item.documentNoLabel)),
                body: SafeArea(
                  child: Padding(
                    padding: terminalPdaListPagePadding(context),
                    child: Column(
                      children: <Widget>[
                        _AcceptanceDocumentSummary(item: item),
                        const SizedBox(height: 6),
                        Expanded(
                          child: _AcceptanceDetailBody(
                            key: ValueKey(item.documentNoLabel),
                            isReturn:
                                _controller
                                    .selectedAcceptanceDetail
                                    ?.header
                                    .isReturn ??
                                item.isReturn,
                            detail: _controller.selectedAcceptanceDetail,
                            isLoading: _controller.isLoadingDetail,
                            isSubmitting: _controller.isSubmitting,
                            detailError: _controller.detailError,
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
                            draft: _draftFor(
                              _controller.selectedAcceptanceDetail,
                            ),
                            draftRepository: _draftRepository,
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
    await detailLoad;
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
        return SafeArea(
          top: false,
          bottom: true,
          child: ListView(
            padding: terminalPdaListPagePadding(context),
            children: <Widget>[
              _buildHeader(),
              if (_draftError != null) _ErrorBlock(message: _draftError!),
              for (final draft in _savedDrafts)
                if (draft.payload['detail'] is Map<String, dynamic>)
                  ListTile(
                    leading: const Icon(Icons.pending_actions),
                    title: Text('Devam: ${draft.title}'),
                    subtitle: Text(
                      draft.payload['request'] != null
                          ? 'Kayit / fark iadesi sonucu bekliyor'
                          : 'Sayim taslagi',
                    ),
                    onTap: () {
                      final snapshot =
                          draft.payload['detail'] as Map<String, dynamic>;
                      _toggleSelection(
                        WarehouseAcceptanceListItem.fromJson(
                          snapshot['header'] as Map<String, dynamic>,
                        ),
                        saved: draft,
                      );
                    },
                  ),
              const SizedBox(height: 8),
              _AcceptanceAccordionPanel(
                controller: _controller,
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
    required this.onTap,
  });

  final WarehouseAcceptancesController controller;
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
  const _AcceptanceAccordionCard({required this.item, required this.onTap});

  final WarehouseAcceptanceListItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TerminalPdaRecordCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          TerminalPdaCardHeader(
            title: item.documentNoLabel,
            subtitle: '${item.sourceWarehouse} -> ${item.targetWarehouse}',
            trailing: TerminalPdaCardTrailing(
              badges: <Widget>[
                _DocumentTypeBadge(isReturn: item.isReturn),
                _StateBadge(state: item.shippingState),
              ],
            ),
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
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '${item.sourceWarehouse} -> ${item.targetWarehouse}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${AppFormatters.quantity(item.totalQuantity)} miktar',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: const Color(0xFF6B5A4A),
            fontWeight: FontWeight.w700,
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
    required this.submitError,
    required this.canSubmit,
    required this.onSubmit,
    required this.accessToken,
    required this.barcodeRepository,
    required this.draft,
    required this.draftRepository,
  });

  final WarehouseAcceptanceDetail? detail;
  final bool isReturn;
  final bool isLoading;
  final bool isSubmitting;
  final String? detailError;
  final String? submitError;
  final bool canSubmit;
  final WarehouseAcceptanceSubmitCallback onSubmit;
  final String accessToken;
  final BarcodeResolutionRepository? barcodeRepository;
  final CreateDraft? draft;
  final CreateDraftRepository draftRepository;

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (detailError != null) {
      return _ErrorBlock(message: detailError!);
    }

    if (detail == null) {
      return const _EmptyState(message: 'Detay bilgisi yuklenemedi.');
    }

    return _AcceptanceReadyBody(
      detail: detail!,
      isReturn: isReturn,
      isSubmitting: isSubmitting,
      submitError: submitError,
      canSubmit: canSubmit,
      onSubmit: onSubmit,
      accessToken: accessToken,
      barcodeRepository: barcodeRepository,
      draft: draft,
      draftRepository: draftRepository,
    );
  }
}

class _AcceptanceReadyBody extends StatefulWidget {
  const _AcceptanceReadyBody({
    required this.detail,
    required this.isReturn,
    required this.isSubmitting,
    required this.submitError,
    required this.canSubmit,
    required this.onSubmit,
    required this.accessToken,
    required this.barcodeRepository,
    required this.draft,
    required this.draftRepository,
  });

  final WarehouseAcceptanceDetail detail;
  final bool isReturn;
  final bool isSubmitting;
  final String? submitError;
  final bool canSubmit;
  final WarehouseAcceptanceSubmitCallback onSubmit;
  final String accessToken;
  final BarcodeResolutionRepository? barcodeRepository;
  final CreateDraft? draft;
  final CreateDraftRepository draftRepository;

  @override
  State<_AcceptanceReadyBody> createState() => _AcceptanceReadyBodyState();
}

class _AcceptanceReadyBodyState extends State<_AcceptanceReadyBody> {
  late final List<_AcceptanceLineDraft> _drafts;
  late final TextEditingController _scanController;
  late final FocusNode _scanFocusNode;
  late final ScrollController _linesScrollController;
  late final CreateDraftSession _draftSession;
  WarehouseAcceptanceRequest? _retryRequest;
  bool _saving = false;
  bool _resolving = false;
  bool _choosing = false;
  bool _persistenceFailed = false;
  bool _unversionedRetry = false;
  bool _mayHaveBeenAccepted = false;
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
    final savedLines = widget.draft?.payload['rows'];
    final trustedVersion = widget.draft?.payload['schemaVersion'] == 1;
    for (final draft in _drafts) {
      if (savedLines is Map && savedLines[draft.movementGuid] is Map) {
        final saved = savedLines[draft.movementGuid] as Map;
        draft.receivedQuantityController.text =
            saved['quantity']?.toString() ?? '';
        draft.verified = trustedVersion && saved['verified'] == true;
        draft.confirmed =
            trustedVersion &&
            saved['confirmed'] == true &&
            draft.validQuantity &&
            (draft.verified || draft.receivedQuantity == 0);
      }
    }
    final savedRequest = widget.draft?.payload['request'];
    _unversionedRetry = savedRequest != null && !trustedVersion;
    if (trustedVersion && savedRequest is Map<String, dynamic>) {
      _retryRequest = WarehouseAcceptanceRequest.fromJson(savedRequest);
      _mayHaveBeenAccepted =
          widget.draft!.payload['mayHaveBeenAccepted'] != false;
    }
    _draftSession = CreateDraftSession(
      draft: widget.draft,
      repository: _unversionedRetry ? null : widget.draftRepository,
      hasContent: () => true,
      buildTitle: () => widget.detail.header.documentNoLabel,
      buildPayload: () => {
        'schemaVersion': 1,
        'mayHaveBeenAccepted': _mayHaveBeenAccepted,
        'detail': warehouseAcceptanceSnapshot(widget.detail),
        'rows': {
          for (final d in _drafts)
            d.movementGuid: {
              'quantity': d.receivedQuantityController.text,
              'verified': d.verified,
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
        d.confirmed = false;
        _draftSession.scheduleSave();
        if (mounted) setState(() {});
      });
    }
    _draftSession.scheduleSave();
    _scanController = TextEditingController();
    _scanFocusNode = FocusNode();
    _linesScrollController = ScrollController();
    _scanController.addListener(_handleScanTextChanged);
    _focusScanField();
  }

  @override
  void dispose() {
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
    setState(() {
      _scanQuery = nextQuery;
    });
  }

  void _focusScanField() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _scanFocusNode.requestFocus();
      }
    });
  }

  List<_AcceptanceLineDraft> get _visibleDrafts {
    return [
      ..._drafts.where((d) => d.movementGuid == _selectedGuid),
      ..._drafts.where((d) => d.movementGuid != _selectedGuid),
    ];
  }

  bool get _locked =>
      widget.isSubmitting ||
      _saving ||
      _retryRequest != null ||
      _unversionedRetry;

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
      final matches = resolved.isFound
          ? _drafts
                .where(
                  (d) =>
                      d.stockCode.trim().toUpperCase() ==
                      resolved.stockCode.trim().toUpperCase(),
                )
                .toList()
          : <_AcceptanceLineDraft>[];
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
      final selected = matches.length == 1
          ? matches.single
          : await showDialog<_AcceptanceLineDraft>(
              context: context,
              builder: (context) => SimpleDialog(
                title: const Text('Evrak satiri'),
                children: matches
                    .map(
                      (d) => SimpleDialogOption(
                        onPressed: () => Navigator.pop(context, d),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${d.stockName} - Satir ${widget.detail.items.indexWhere((i) => i.movementGuid == d.movementGuid) + 1}',
                            ),
                            Text(
                              '${d.extraInfo} · ${AppFormatters.quantity(d.shippedQuantity)} ${d.unitName}',
                            ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
              ),
            );
      if (!mounted || selected == null) return;
      setState(() {
        selected.verified = true;
        _selectedGuid = selected.movementGuid;
        _unitMessage =
            resolved.matchedUnitPointer != selected.unitPointer ||
                resolved.matchedUnitName != selected.unitName
            ? 'Barkod birimi: ${resolved.matchedUnitName}. Evrak / sayim birimi: ${selected.unitName}.'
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
    if (_unversionedRetry) return;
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
        _drafts.any((draft) => !draft.validQuantity || !draft.confirmed)) {
      setState(() {
        _validationMessage =
            'Her satiri onaylayin veya gelmeyen satiri sifir olarak onaylayin.';
      });
      return;
    }

    if (_retryRequest == null &&
        !widget.detail.header.isReturn &&
        _drafts.any((draft) => draft.differenceValue > 0.000001)) {
      setState(() {
        _validationMessage =
            'Kabul miktari sevk miktarini asamaz. Fazla urun icin ayri sevk gerekir.';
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
      sent = true;
      final outcome = await widget.onSubmit(_retryRequest!);
      if (outcome == WarehouseAcceptanceSubmitOutcome.rejected &&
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
    final submitError = widget.submitError;
    final hasRequiredEDespatch = _hasRequiredEDespatch;
    final statusMessage =
        _validationMessage ??
        submitError ??
        (!hasRequiredEDespatch
            ? 'Gonderen taraf e-irsaliyesi olusmadan kabul yapilamaz.'
            : !widget.canSubmit
            ? 'Bu kullanicida mal kabul kaydetme yetkisi yok.'
            : null);
    final statusIsError = _validationMessage != null || submitError != null;
    final visibleDrafts = _visibleDrafts;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ProductLookupField(
          controller: _scanController,
          focusNode: _scanFocusNode,
          autofocus: true,
          suppressSoftKeyboard: true,
          enabled: !_locked && !_resolving && widget.canSubmit,
          labelText: 'Stok kodu / barkod okut',
          hintText: 'Kalemi bul',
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
        const SizedBox(height: 5),
        if (_resolving) const LinearProgressIndicator(),
        if (_unitMessage != null)
          Text(_unitMessage!, style: Theme.of(context).textTheme.bodySmall),
        Text(
          '${_drafts.where((d) => d.confirmed).length}/${_drafts.length} onayli',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontSize: 11.5,
            color: const Color(0xFF536171),
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 5),
        Expanded(
          child: visibleDrafts.isEmpty
              ? const Center(
                  child: _InfoBlock(
                    message:
                        'Okutulan kodla eslesen kalem bulunamadi. Kodu kontrol edin.',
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
                    return _AcceptanceLineCard(
                      key: ValueKey(visibleDrafts[index].movementGuid),
                      lineNo:
                          widget.detail.items.indexWhere(
                            (item) =>
                                item.movementGuid ==
                                visibleDrafts[index].movementGuid,
                          ) +
                          1,
                      draft: visibleDrafts[index],
                      enabled: widget.canSubmit && !_locked,
                      isReturn: widget.detail.header.isReturn,
                      onConfirm: () => _confirmLine(visibleDrafts[index]),
                      onZero: () =>
                          _confirmLine(visibleDrafts[index], zero: true),
                      onChanged: () {
                        setState(() {
                          _validationMessage = null;
                        });
                      },
                    );
                  },
                ),
        ),
        if (_retryRequest != null)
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
          const _ErrorBlock(
            message: 'Yerel taslak kaydedilemedi. Yeniden deneyin.',
          ),
        if (statusMessage != null) ...<Widget>[
          const SizedBox(height: 4),
          if (statusIsError)
            _ErrorBlock(message: statusMessage)
          else
            _InfoBlock(message: statusMessage),
        ],
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed:
                widget.canSubmit &&
                    hasRequiredEDespatch &&
                    !widget.isSubmitting &&
                    !_saving &&
                    !_resolving &&
                    !_choosing &&
                    !_unversionedRetry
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
                  : _retryRequest != null
                  ? 'Ayni Istegi Tekrar Dene'
                  : 'Kabul Et',
            ),
          ),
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
    required this.isReturn,
  });

  final int lineNo;
  final _AcceptanceLineDraft draft;
  final VoidCallback onChanged;
  final bool enabled;
  final VoidCallback onConfirm;
  final VoidCallback onZero;
  final bool isReturn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withAlpha(115),
        ),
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
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: theme.colorScheme.outlineVariant.withAlpha(110),
                  ),
                ),
                child: Text(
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
                      'Evrak ${AppFormatters.quantity(draft.shippedQuantity)} ${draft.unitName}',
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
            enabled: enabled && draft.verified,
            label: 'Sayilan',
            minimum: 0,
            dense: true,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.allow(RegExp(r'[0-9,\.]')),
            ],
            onChanged: (_) => onChanged(),
          ),
          Row(
            children: [
              Expanded(
                child: TextButton.icon(
                  onPressed: enabled && draft.verified && draft.validQuantity
                      ? onConfirm
                      : null,
                  icon: const Icon(Icons.check, size: 16),
                  label: const Text('Onayla'),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: enabled ? onZero : null,
                  child: const Text('Gelmedi (0)'),
                ),
              ),
            ],
          ),
          if (draft.confirmed)
            Text(
              '${draft.differenceValue < 0 ? (isReturn ? 'Eksik' : 'Iade') : 'Fark'}: ${AppFormatters.quantity(draft.differenceValue.abs())} ${draft.unitName}',
              style: theme.textTheme.bodySmall,
            ),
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
  bool get validQuantity {
    final value = double.tryParse(
      receivedQuantityController.text.trim().replaceAll(',', '.'),
    );
    return value != null &&
        value.isFinite &&
        value >= 0 &&
        value <= terminalCreateMaximumQuantity;
  }

  double get receivedQuantity {
    final raw = receivedQuantityController.text.trim().replaceAll(',', '.');
    return double.tryParse(raw) ?? 0;
  }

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

String _shippingStateLabel(int state) {
  return switch (state) {
    1 => 'Ulasti',
    0 => 'Yolda',
    _ => 'Durum $state',
  };
}
