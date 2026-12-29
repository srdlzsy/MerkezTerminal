import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/core/update/app_update_service.dart';

class UpdateStorageDialog extends StatefulWidget {
  const UpdateStorageDialog({
    super.key,
    required this.service,
    required this.details,
  });

  final AppUpdateService service;
  final Map<Object?, Object?> details;

  @override
  State<UpdateStorageDialog> createState() => _UpdateStorageDialogState();
}

class _UpdateStorageDialogState extends State<UpdateStorageDialog> {
  bool _busy = false;
  String? _message;
  late int _available = widget.details['availableBytes'] as int? ?? 0;

  String _size(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Future<void> _manage({required bool clean}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (clean) {
        final result = await widget.service.cleanUpdateCache();
        _available = result.available;
        _message = result.removed == 0
            ? 'Silinecek eski APK yok.'
            : 'Temizlenen: ${_size(result.removed)}';
      } else {
        final opened = await widget.service.openStorageSettings();
        _message = opened
            ? 'Alan açtıktan sonra tekrar deneyin.'
            : 'Cihazın depolama ayarlarını açın.';
      }
    } catch (_) {
      _message = 'İşlem yapılamadı. Depolama ayarlarını kontrol edin.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final requiredBytes = widget.details['requiredBytes'] as int? ?? 0;
    final allocatable = widget.details['allocatableBytes'] as int?;
    final missing = requiredBytes - _available;
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Güncelleme için alan yetersiz',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text('Boş alan: ${_size(_available)}'),
            if (requiredBytes > 0) Text('Gerekli: ${_size(requiredBytes)}'),
            if (missing > 0)
              Text(
                'Eksik: ${_size(missing)}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (missing > 0 &&
                allocatable != null &&
                allocatable >= requiredBytes)
              const Text('Android önbellekten yer açabilir.'),
            const SizedBox(height: 8),
            const Text('Taslakları korumak için uygulama verilerini silmeyin.'),
            if (_message != null) Text(_message!),
            if (_busy) const LinearProgressIndicator(),
            TextButton(
              onPressed: _busy ? null : () => _manage(clean: true),
              child: const Text('Eski APK’ları temizle'),
            ),
            TextButton(
              onPressed: _busy ? null : () => _manage(clean: false),
              child: const Text('Depolama ayarları'),
            ),
            FilledButton(
              onPressed: _busy ? null : () => Navigator.pop(context, true),
              child: const Text('Tekrar dene'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Daha sonra'),
            ),
          ],
        ),
      ),
    );
  }
}
