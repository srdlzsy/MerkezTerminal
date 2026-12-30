import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';

class TerminalSaveSummary {
  const TerminalSaveSummary({
    required this.operation,
    required this.lineCount,
    required this.details,
    this.localOnly = false,
  });

  final String operation;
  final int lineCount;
  final Map<String, String> details;
  final bool localOnly;

  static String quantities(Iterable<(double, String?)> values) {
    final totals = <String, double>{};
    var unknown = 0;
    for (final (amount, unit) in values) {
      final name = unit?.trim().toUpperCase() ?? '';
      if (name.isEmpty) {
        unknown++;
        continue;
      }
      final key = name == 'AD' ? 'ADET' : name;
      totals[key] = (totals[key] ?? 0) + amount;
    }
    return [
      for (final entry in totals.entries)
        '${AppFormatters.quantity(entry.value)} ${entry.key}',
      if (unknown > 0) '$unknown kalemde birim yok',
    ].join(' · ');
  }

  factory TerminalSaveSummary.receiving({
    required String customer,
    required String document,
    required List<({double dispatch, double accepted, String? unit})> lines,
    bool localOnly = false,
  }) {
    final missing = quantities([
      for (final row in lines)
        if (row.dispatch - row.accepted > 0.000001)
          (row.dispatch - row.accepted, row.unit),
    ]);
    final excess = quantities([
      for (final row in lines)
        if (row.accepted - row.dispatch > 0.000001)
          (row.accepted - row.dispatch, row.unit),
    ]);
    return TerminalSaveSummary(
      operation: 'Firma Mal Kabul',
      lineCount: lines.length,
      localOnly: localOnly,
      details: {
        'Cari': customer,
        'Belge': document,
        'İrsaliye': quantities(lines.map((l) => (l.dispatch, l.unit))),
        'Fiili': quantities(lines.map((l) => (l.accepted, l.unit))),
        if (missing.isNotEmpty) 'Eksik': missing,
        if (excess.isNotEmpty) 'Fazla': excess,
      },
    );
  }

  Future<bool> confirm(BuildContext context) async {
    if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    final approved = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (context) {
        final theme = Theme.of(context);
        void close(bool result) {
          if (ModalRoute.of(context)?.isCurrent == true) {
            Navigator.pop(context, result);
          }
        }

        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: Focus(
            autofocus: true,
            // A scanner suffix must never activate the primary action.
            onKeyEvent: (_, event) {
              final key = event.logicalKey;
              if (key == LogicalKeyboardKey.enter ||
                  key == LogicalKeyboardKey.numpadEnter ||
                  key == LogicalKeyboardKey.tab) {
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Kayıt Özeti',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '$operation · $lineCount kalem',
                              style: theme.textTheme.labelLarge,
                            ),
                            if (localOnly) const Text('Cihaza kaydedilecek'),
                            const Divider(),
                            for (final entry in details.entries)
                              if (entry.value.trim().isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 3,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        flex: 2,
                                        child: Text(
                                          entry.key,
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        flex: 3,
                                        child: Text(
                                          entry.value,
                                          textAlign: TextAlign.end,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.bold,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              padding: EdgeInsets.zero,
                            ),
                            onPressed: () => close(false),
                            child: const Text('Geri Dön'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('confirm-document-save'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              padding: EdgeInsets.zero,
                            ),
                            onPressed: () => close(true),
                            child: const Text('Kaydet'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    return approved == true && context.mounted;
  }
}
