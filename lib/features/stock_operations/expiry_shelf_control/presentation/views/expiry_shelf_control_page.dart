import 'dart:async';

import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/expiry_shelf_control/data/expiry_shelf_control_repository.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';
import 'package:furpa_merkez_terminal/shared/utils/client_request_id.dart';
import 'package:furpa_merkez_terminal/shared/widgets/barcode_camera_scan_page.dart';

class ExpiryShelfControlPage extends StatefulWidget {
  const ExpiryShelfControlPage({
    super.key,
    required this.repository,
    required this.accessToken,
    required this.warehouseNo,
    required this.canCreate,
  });

  final ExpiryShelfControlRepository repository;
  final String accessToken;
  final String warehouseNo;
  final bool canCreate;

  @override
  State<ExpiryShelfControlPage> createState() => _ExpiryShelfControlPageState();
}

class _ExpiryShelfControlPageState extends State<ExpiryShelfControlPage> {
  final TextEditingController _barcodeController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final FocusNode _barcodeFocus = FocusNode();
  final List<_BatchDraft> _batches = <_BatchDraft>[];
  BarcodeResolutionResult? _product;
  List<ExpiryShelfListItem> _latest = <ExpiryShelfListItem>[];
  bool _resolving = false;
  bool _saving = false;
  bool _loading = false;
  String? _message;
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
    _barcodeFocus.dispose();
    for (final batch in _batches) {
      batch.dispose();
    }
    super.dispose();
  }

  Future<void> _loadLatest() async {
    setState(() => _loading = true);
    try {
      final items = await widget.repository.fetchLatest(
        accessToken: widget.accessToken,
        warehouseNo: widget.warehouseNo,
      );
      if (mounted) setState(() => _latest = items);
    } catch (_) {
      // Kayit ekrani liste hatasi yuzunden kapanmamalidir.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resolve([String? value]) async {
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
    if (_batches.length == 1) return;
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
    final product = _product;
    if (product == null || _saving) {
      setState(() => _message = 'Once urun barkodunu okutun.');
      return;
    }
    final requiresInteger = _unitName(product) == 'ADET';
    final payload = <Map<String, dynamic>>[];
    for (final batch in _batches) {
      final quantity = double.tryParse(
        batch.quantityController.text.replaceAll(',', '.'),
      );
      if (quantity == null || quantity <= 0) {
        setState(
          () => _message = 'Her SKT satirinda sifirdan buyuk miktar girin.',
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
      await _loadLatest();
    } catch (error) {
      if (mounted) setState(() => _message = _errorText(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _reset() {
    _clearProductDraft();
    _product = null;
    _barcodeController.clear();
    _message = null;
    _barcodeFocus.requestFocus();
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

  @override
  Widget build(BuildContext context) {
    final product = _product;
    return Scaffold(
      appBar: AppBar(
        title: const Text('SKT Raf Kontrolu'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Yenile',
            onPressed: _loading ? null : _loadLatest,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: <Widget>[
            ProductLookupField(
              controller: _barcodeController,
              focusNode: _barcodeFocus,
              autofocus: true,
              enabled: !_resolving && !_saving,
              labelText: 'Barkod / stok kodu',
              onSubmit: _resolve,
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (_resolving)
                    const Padding(
                      padding: EdgeInsets.all(10),
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  IconButton(
                    tooltip: 'Kamera',
                    onPressed: _resolving || _saving ? null : _scanCamera,
                    icon: const Icon(Icons.qr_code_scanner),
                  ),
                  IconButton(
                    tooltip: 'Urunu bul',
                    onPressed: _resolving || _saving ? null : _resolve,
                    icon: const Icon(Icons.search),
                  ),
                ],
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
                        onPressed: _reset,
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
                  onPressed: _addBatch,
                  icon: const Icon(Icons.add),
                  label: const Text('Baska SKT ekle'),
                ),
              ),
              TextField(
                controller: _noteController,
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
                    'Son raf kontrolleri',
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
            if (_latest.isEmpty && !_loading)
              const Padding(
                padding: EdgeInsets.all(18),
                child: Center(child: Text('Henuz raf kontrolu yok.')),
              ),
            ..._latest.take(30).map(_latestTile),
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
            onTap: () => _pickDate(batch),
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
    title: Text(item.stockName, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text('${item.stockCode} - ${_displayDate(item.expiryDate)}'),
    trailing: Text(
      '${_quantity(item.quantity)} ${item.unitName}',
      style: const TextStyle(fontWeight: FontWeight.w800),
    ),
  );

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
