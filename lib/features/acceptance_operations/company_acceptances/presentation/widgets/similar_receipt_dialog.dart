import 'package:flutter/material.dart';

Future<bool> confirmSeparateDelivery(
  BuildContext context, {
  required String documentLabel,
  required String detail,
}) async {
  if (!context.mounted) return false;

  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Benzer mal kabul bulundu'),
      content: Text(
        '$detail\n\n$documentLabel ayrı bir teslimat mı? '
        'Aynı teslimatsa vazgeçin ve belgeyi kontrol edin.',
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Vazgeç'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Ayrı teslimat, kaydet'),
        ),
      ],
    ),
  );
  return context.mounted && confirmed == true;
}
