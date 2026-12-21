import 'dart:async';

import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/expiry_shelf_control/data/expiry_shelf_control_repository.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';
import 'package:furpa_merkez_terminal/shared/utils/client_request_id.dart';
import 'package:furpa_merkez_terminal/shared/utils/quantity_unit_rules.dart';
import 'package:furpa_merkez_terminal/shared/widgets/barcode_camera_scan_page.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_ui_parts.dart';

class ExpiryShelfControlPage extends StatefulWidget {
  const ExpiryShelfControlPage({
    super.key,
    required this.repository,
    required this.accessToken,
    required this.warehouseNo,
    required this.canCreate,
    this.canUpdate = false,
  });

  final ExpiryShelfControlRepository repository;
  final String accessToken;
  final String warehouseNo;
  final bool canCreate;
  final bool canUpdate;

  @override
  State<ExpiryShelfControlPage> createState() => _ExpiryShelfControlPageState();
}

class _ExpiryShelfControlPageState extends State<ExpiryShelfControlPage> {
  final TextEditingController _barcodeController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final TextEditingController _listSearchController = TextEditingController();
  final FocusNode _barcodeFocus = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final List<_BatchDraft> _batches = <_BatchDraft>[];
  BarcodeResolutionResult? _product;
  List<ExpiryShelfListItem> _latest = <ExpiryShelfListItem>[];
  bool _resolving = false;
  bool _saving = false;
  bool _loading = false;
  bool _reloadLatestQueued = false;
  String? _message;
  String? _listError;
  String _clientRequestId = generateClientRequestId();

  @override
  void initState() {
    super.initState();
    _addBatch();
    unawaited(_loadLatest());
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _barcodeFocus.requestFocus(),
    );
  }

  @override
  void dispose() {
    _barcodeController.dispose();
    _noteController.dispose();
    _listSearchController.dispose();
    _barcodeFocus.dispose();
    _scrollController.dispose();
    for (final batch in _batches) {
      batch.dispose();
    }
    super.dispose();
  }

  Future<void> _loadLatest() async {
    if (_loading) {
      _reloadLatestQueued = true;
      return;
    }
    setState(() {
      _loading = true;
      _listError = null;
    });
    try {
      final items = await widget.repository.fetchLatest(
        accessToken: widget.accessToken,
        warehouseNo: widget.warehouseNo,
        search: _listSearchController.text,
      );
      if (mounted) setState(() => _latest = items);
    } catch (error) {
      if (mounted) setState(() => _listError = _errorText(error));
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        if (_reloadLatestQueued) {
          _reloadLatestQueued = false;
          unawaited(_loadLatest());
        }
      }
    }
  }

  Future<void> _resolve([String? value]) async {
    if (_saving || !widget.canCreate) return;
    final barcode = (value ?? _barcodeController.text).trim();
    if (barcode.isEmpty || _resolving) return;
    final previousProduct = _product;
    setState(() {
      _resolving = true;
      _message = null;
    });
    try {
      final result = await widget.repository.resolveBarcode(
        accessToken: widget.accessToken,
        warehouseNo: widget.warehouseNo,
        barcode: barcode,
      );
      if (!result.isFound || result.stockCode.trim().isEmpty) {
        throw const FormatException(
          'Urun bulunamadi. Barkodu veya stok kodunu kontrol edin.',
        );
      }
      if (!result.isUsableInOperation) {
        throw FormatException(
          result.operationDecision.trim().isEmpty
              ? 'Bu urun SKT raf kontrolunde kullanilamaz.'
              : result.operationDecision.trim(),
        );
      }
      if (!mounted) return;
      setState(() {
        if (previousProduct != null &&
            previousProduct.stockCode != result.stockCode) {
          _clearProductDraft();
        }
        _product = result;
        _barcodeController.text = result.effectiveBarcode.isEmpty
            ? barcode
            : result.effectiveBarcode;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          // Hatali ikinci aramadan sonra eski urunun yeni barkodla
          // kaydedilmesini engelle.
          if (previousProduct != null) {
            _clearProductDraft();
          }
          _product = null;
          _message = _errorText(error);
        });
      }
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  Future<void> _scanCamera() async {
    final value = await openBarcodeCameraScanner(
      context,
      title: 'SKT Urunu Oku',
    );
    if (value == null || !mounted) return;
    _barcodeController.text = value;
    await _resolve(value);
  }

  void _addBatch() {
    setState(
      () => _batches.add(
        _BatchDraft(expiryDate: DateTime.now().add(const Duration(days: 7))),
      ),
    );
  }

  void _removeBatch(int index) {
    if (_saving || _batches.length == 1) return;
    setState(() {
      _batches.removeAt(index).dispose();
    });
  }

  Future<void> _pickDate(_BatchDraft batch) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: batch.expiryDate,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (picked != null && mounted) setState(() => batch.expiryDate = picked);
  }

  Future<void> _save() async {
    if (!widget.canCreate) return;
    final product = _product;
    if (product == null || _saving) {
      setState(() => _message = 'Once urun barkodunu okutun.');
      return;
    }
    final requiresInteger = isPieceQuantityUnit(_unitName(product));
    final payload = <Map<String, dynamic>>[];
    for (final batch in _batches) {
      final quantity = double.tryParse(
        batch.quantityController.text.replaceAll(',', '.'),
      );
      if (quantity == null || !quantity.isFinite || quantity < 0.001) {
        setState(
          () => _message =
              'Her SKT satirinda en az 0,001 olan gecerli bir miktar girin.',
        );
        return;
      }
      if (requiresInteger && quantity != quantity.truncateToDouble()) {
        setState(() => _message = 'ADET urunlerde kusuratli miktar girilemez.');
        return;
      }
      payload.add(<String, dynamic>{
        'expiryDate': _dateValue(batch.expiryDate),
        'quantity': quantity,
      });
    }
    if (payload.map((item) => item['expiryDate']).toSet().length !=
        payload.length) {
      setState(() => _message = 'Ayni SKT tarihi iki kez girilemez.');
      return;
    }
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await widget.repository.createCheck(
        accessToken: widget.accessToken,
        clientRequestId: _clientRequestId,
        warehouseNo: widget.warehouseNo,
        stockCode: product.stockCode,
        barcode: _barcodeController.text.trim(),
        note: _noteController.text,
        batches: payload,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('SKT raf kontrolu kaydedildi.')),
      );
      _reset();
      unawaited(_loadLatest());
    } catch (error) {
      if (mounted) setState(() => _message = _errorText(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _reset() {
    setState(() {
      _clearProductDraft();
      _product = null;
      _barcodeController.clear();
      _message = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_saving) _barcodeFocus.requestFocus();
    });
  }

  void _clearProductDraft() {
    _clientRequestId = generateClientRequestId();
    for (final batch in _batches) {
      batch.dispose();
    }
    _batches.clear();
    _batches.add(
      _BatchDraft(expiryDate: DateTime.now().add(const Duration(days: 7))),
    );
    _noteController.clear();
  }

  Future<void> _recheck(ExpiryShelfListItem item) async {
    _clearProductDraft();
    setState(() {
      _product = null;
      _barcodeController.text = item.stockCode;
    });
    await _resolve(item.stockCode);
    if (!mounted || _product?.stockCode != item.stockCode) return;
    setState(() {
      _batches.first.expiryDate = item.expiryDate;
      _batches.first.quantityController.text = _quantity(item.quantity);
      _message = null;
    });
    if (_scrollController.hasClients) {
      await _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _closeObservation(ExpiryShelfListItem item, String type) async {
    if (_saving || !widget.canUpdate) return;
    final title = type == 'TrackingClosed'
        ? 'Takibi kapat'
        : 'Kaydi sil (iptal)';
    var reason = '';
    final note = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${item.stockName}\n${_displayDate(item.expiryDate)} - ${_quantity(item.quantity)} ${item.unitName}',
                ),
                const SizedBox(height: 12),
                TextField(
                  autofocus: true,
                  maxLength: 500,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Neden (en az 5 karakter)',
                  ),
                  onChanged: (value) => updateDialog(() => reason = value),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Vazgec'),
            ),
            FilledButton(
              onPressed: reason.trim().length < 5
                  ? null
                  : () => Navigator.pop(dialogContext, reason.trim()),
              child: const Text('Onayla'),
            ),
          ],
        ),
      ),
    );
    if (note == null || !mounted) return;
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await widget.repository.addAction(
        accessToken: widget.accessToken,
        checkId: item.checkId,
        batchId: item.batchId,
        type: type,
        note: note,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            type == 'TrackingClosed'
                ? 'SKT takibi kapatildi.'
                : 'SKT kaydi iptal edildi.',
          ),
        ),
      );
      unawaited(_loadLatest());
    } catch (error) {
      if (mounted) setState(() => _message = _errorText(error));
      if (mounted &&
          error is ApiException &&
          error.errorCode == 'EXPIRY_SHELF_BATCH_CHANGED') {
        unawaited(_loadLatest());
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = _product;
    return PopScope<void>(canPop: !_saving, child: _buildPage(product));
  }

  Widget _buildPage(BarcodeResolutionResult? product) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('SKT Raf Kontrolu'),
        bottom: _saving
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              )
            : null,
        actions: <Widget>[
          IconButton(
            tooltip: 'Yenile',
            onPressed: _loading || _saving ? null : _loadLatest,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          controller: _scrollController,
          padding: const EdgeInsets.all(12),
          children: <Widget>[
            TerminalPdaLineCard(
              title: 'Giris satiri',
              isEntryLine: true,
              leading: const Icon(Icons.qr_code_scanner_rounded),
              child: TerminalResponsiveLookupRow(
                field: ProductLookupField(
                  controller: _barcodeController,
                  focusNode: _barcodeFocus,
                  autofocus: widget.canCreate,
                  enabled: widget.canCreate && !_resolving && !_saving,
                  labelText: 'Barkod / stok kodu',
                  onSubmit: _resolve,
                ),
                action: FilledButton.icon(
                  onPressed: !widget.canCreate || _resolving || _saving
                      ? null
                      : _resolve,
                  icon: _resolving
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.search_rounded),
                  label: const Text('Urun'),
                ),
                trailingAction: IconButton.filledTonal(
                  onPressed: !widget.canCreate || _resolving || _saving
                      ? null
                      : _scanCamera,
                  tooltip: 'Kamera ile oku',
                  icon: const Icon(Icons.photo_camera_back_rounded),
                ),
              ),
            ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Material(
                  color: const Color(0xffffece9),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      _message!,
                      style: const TextStyle(
                        color: Color(0xff9b251c),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            if (product != null) ...<Widget>[
              const SizedBox(height: 12),
              Material(
                color: const Color(0xffedf4ff),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.inventory_2_outlined),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              product.stockName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              '${product.stockCode} - ${_unitName(product)}',
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Degistir',
                        onPressed: _saving ? null : _reset,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              ..._batches.asMap().entries.map(
                (entry) =>
                    _batchEditor(entry.key, entry.value, _unitName(product)),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _saving ? null : _addBatch,
                  icon: const Icon(Icons.add),
                  label: const Text('Baska SKT ekle'),
                ),
              ),
              TextField(
                controller: _noteController,
                enabled: !_saving,
                maxLength: 500,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Not (istege bagli)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: !widget.canCreate || _saving || _resolving
                    ? null
                    : _save,
                icon: const Icon(Icons.save),
                label: Text(_saving ? 'Kaydediliyor...' : 'Kaydet'),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    'Aktif SKT kayitlari',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
                if (_loading)
                  const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const Divider(),
            TextField(
              controller: _listSearchController,
              enabled: !_saving,
              decoration: InputDecoration(
                labelText: 'Kayit ara (stok / urun / barkod)',
                suffixIcon: IconButton(
                  tooltip: 'Ara',
                  onPressed: _loading ? null : _loadLatest,
                  icon: const Icon(Icons.search),
                ),
              ),
              onSubmitted: (_) => _loadLatest(),
            ),
            if (_listError != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _listError!,
                  style: const TextStyle(color: Color(0xff9b251c)),
                ),
              ),
            if (_latest.isEmpty && !_loading && _listError == null)
              const Padding(
                padding: EdgeInsets.all(18),
                child: Center(child: Text('Henuz raf kontrolu yok.')),
              ),
            ..._latest.map(_latestTile),
          ],
        ),
      ),
    );
  }

  Widget _batchEditor(int index, _BatchDraft batch, String unit) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        Expanded(
          child: InkWell(
            onTap: _saving ? null : () => _pickDate(batch),
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Son kullanma tarihi',
                border: OutlineInputBorder(),
              ),
              child: Text(_displayDate(batch.expiryDate)),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: batch.quantityController,
            enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Miktar ($unit)',
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Satiri sil',
          onPressed: _batches.length == 1 ? null : () => _removeBatch(index),
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    ),
  );

  Widget _latestTile(ExpiryShelfListItem item) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    leading: CircleAvatar(child: Text('${item.daysRemaining}')),
    title: Text(item.stockName, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 2,
          children: <Widget>[
            Text(item.stockCode),
            Text(_displayDate(item.expiryDate)),
            Text(
              '${_quantity(item.quantity)} ${item.unitName}',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        if (item.movementEstimate
            case final ExpiryShelfMovementEstimate estimate)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Tooltip(
              message:
                  'Urun toplami icin yaklasik hesap; SKT partisine dagitilmaz.',
              child: Text(
                _movementEstimateText(estimate, item.unitName),
                style: const TextStyle(fontSize: 12, color: Color(0xff0f766e)),
              ),
            ),
          ),
      ],
    ),
    trailing: widget.canCreate || widget.canUpdate
        ? PopupMenuButton<String>(
            tooltip: 'SKT islemleri',
            enabled: !_saving && !_resolving,
            onSelected: (type) {
              if (type == 'Recheck') {
                unawaited(_recheck(item));
              } else {
                unawaited(_closeObservation(item, type));
              }
            },
            itemBuilder: (_) => <PopupMenuEntry<String>>[
              if (widget.canCreate)
                const PopupMenuItem(
                  value: 'Recheck',
                  child: Text('Yeniden kontrol et'),
                ),
              if (widget.canUpdate) ...const <PopupMenuEntry<String>>[
                PopupMenuItem(
                  value: 'TrackingClosed',
                  child: Text('Takibi kapat'),
                ),
                PopupMenuItem(
                  value: 'RecordCancelled',
                  child: Text('Kaydi sil (iptal)'),
                ),
              ],
            ],
          )
        : null,
  );

  static String _movementEstimateText(
    ExpiryShelfMovementEstimate estimate,
    String unit,
  ) {
    if (estimate.status == 'DifferentCheckTimes') {
      return 'Farkli zamanlarda sayildi; toplam tahmin icin yeniden kontrol edin.';
    }
    if (estimate.status == 'Unavailable' ||
        estimate.enteredQuantity == null ||
        estimate.exitedQuantity == null ||
        estimate.estimatedRemaining == null) {
      return 'Mikro hareketleri su an hesaplanamadi.';
    }
    final summary =
        'Urun toplami: Gozlenen ${_quantity(estimate.observedQuantity)}'
        ' + Giris ${_quantity(estimate.enteredQuantity!)}'
        ' - Cikis ${_quantity(estimate.exitedQuantity!)}'
        ' = Tahmini kalan ${_quantity(estimate.estimatedRemaining!)} $unit';
    return estimate.status == 'RecheckRequired'
        ? '$summary. Yeniden kontrol edin.'
        : summary;
  }

  static String _unitName(BarcodeResolutionResult product) {
    final value = product.primaryUnitName.trim().isNotEmpty
        ? product.primaryUnitName
        : product.matchedUnitName;
    return value.trim().isEmpty ? 'ADET' : value.trim().toUpperCase();
  }

  static String _dateValue(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  static String _displayDate(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year}';
  static String _quantity(double value) => value == value.truncateToDouble()
      ? value.toInt().toString()
      : value
            .toStringAsFixed(3)
            .replaceAll(RegExp(r'0+$'), '')
            .replaceAll(RegExp(r'\.$'), '');
  static String _errorText(Object error) => error is ApiException
      ? error.message
      : error.toString().replaceFirst('FormatException: ', '');
}

class _BatchDraft {
  _BatchDraft({required this.expiryDate});
  DateTime expiryDate;
  final TextEditingController quantityController = TextEditingController();
  void dispose() => quantityController.dispose();
}
