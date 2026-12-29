import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/shared/formatters/app_formatters.dart';

enum ReceiptLineFilter {
  all,
  difference,
  warehouse;

  bool matches(ReceiptLineInfo line) => switch (this) {
    all => true,
    difference => (line.dispatch - line.accepted).abs() > 0.000001,
    warehouse => line.warehouse,
  };
}

typedef ReceiptLineInfo = ({
  double dispatch,
  double accepted,
  String unit,
  bool warehouse,
});

class ReceiptLineSummary extends StatelessWidget {
  const ReceiptLineSummary({
    super.key,
    required this.customer,
    required this.document,
    required this.lines,
    required this.filter,
    required this.onFilter,
    required this.actions,
  });

  final String customer;
  final String document;
  final Iterable<ReceiptLineInfo> lines;
  final ReceiptLineFilter filter;
  final ValueChanged<ReceiptLineFilter> onFilter;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totals = <String, ({double dispatch, double accepted})>{};
    var count = 0, differences = 0, warehouse = 0;
    for (final line in lines) {
      count++;
      if (ReceiptLineFilter.difference.matches(line)) differences++;
      if (line.warehouse) warehouse++;
      final unit = line.unit.trim().toUpperCase();
      final old = totals[unit];
      totals[unit] = (
        dispatch: (old?.dispatch ?? 0) + line.dispatch,
        accepted: (old?.accepted ?? 0) + line.accepted,
      );
    }
    final labels = {
      ReceiptLineFilter.all: 'Tümü ($count)',
      ReceiptLineFilter.difference: 'Fark ($differences)',
      ReceiptLineFilter.warehouse: 'Depo ($warehouse)',
    };
    final summary = [
      if (filter != ReceiptLineFilter.all) labels[filter]! else '$count kalem',
      if (differences > 0 && filter != ReceiptLineFilter.difference)
        'Fark $differences',
      if (warehouse > 0 && filter != ReceiptLineFilter.warehouse)
        'Depo $warehouse',
      if (document.isNotEmpty) document,
      for (final entry in totals.entries)
        'Kabul ${AppFormatters.quantity(entry.value.accepted)} ${entry.key}',
    ].join(' · ');

    Future<void> chooseFilter() async {
      final result = await showDialog<ReceiptLineFilter>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(
            [customer, if (document.isNotEmpty) document].join('\n'),
            style: theme.textTheme.titleSmall,
          ),
          children: [
            for (final entry in totals.entries)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'İrs: ${AppFormatters.quantity(entry.value.dispatch)} ${entry.key} · Fiili: ${AppFormatters.quantity(entry.value.accepted)} ${entry.key}',
                ),
              ),
            for (final option in labels.entries)
              ListTile(
                title: Text(option.value),
                selected: filter == option.key,
                trailing: filter == option.key ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(context, option.key),
              ),
          ],
        ),
      );
      if (context.mounted && result != null) onFilter(result);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: filter == ReceiptLineFilter.all
              ? theme.colorScheme.outlineVariant
              : theme.colorScheme.primary,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: chooseFilter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            customer,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: filter != ReceiptLineFilter.all
                                  ? theme.colorScheme.primary
                                  : differences > 0
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      filter == ReceiptLineFilter.all
                          ? Icons.expand_more
                          : Icons.filter_alt,
                      size: 18,
                      semanticLabel: 'Kalemleri filtrele',
                    ),
                  ],
                ),
              ),
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}
