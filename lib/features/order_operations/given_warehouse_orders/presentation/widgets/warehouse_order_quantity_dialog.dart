import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_controller.dart';

Future<double?> confirmWarehouseOrderQuantity(
  BuildContext context, {
  required String product,
  required String unit,
  required double current,
  required double incoming,
  required String? Function(double) validate,
}) {
  final format = productEntryController.formatQuantity;
  final total = current + incoming;
  var editing = false;
  var input = format(current);
  String? error;
  return showDialog<double>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) {
        void confirm() {
          final value = editing
              ? productEntryController.readQuantity(input, fallback: 0)
              : total;
          final message = !value.isFinite || value <= 0
              ? 'Sıfırdan büyük bir miktar girin.'
              : validate(value);
          if (message != null) {
            refresh(() => error = message);
            return;
          }
          Navigator.of(context).pop(value);
        }

        return AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 12,
          ),
          title: const Text('Ürün siparişte var'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(product),
              const SizedBox(height: 10),
              Text('Mevcut miktar: ${format(current)} $unit'),
              if (!editing) ...[
                Text('Eklenen miktar: ${format(incoming)} $unit'),
                Text(
                  'Yeni toplam: ${format(total)} $unit',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ] else
                TextFormField(
                  autofocus: true,
                  initialValue: input,
                  decoration: InputDecoration(labelText: 'Son miktar ($unit)'),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (value) => input = value,
                  onFieldSubmitted: (_) => confirm(),
                ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Vazgeç'),
            ),
            if (!editing)
              TextButton(
                onPressed: () => refresh(() {
                  editing = true;
                  error = null;
                }),
                child: const Text('Mevcut miktarı düzenle'),
              ),
            FilledButton(
              onPressed: confirm,
              child: Text(editing ? 'Miktarı kaydet' : 'Miktarı ekle'),
            ),
          ],
        );
      },
    ),
  );
}
