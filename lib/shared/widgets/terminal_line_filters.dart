import 'package:flutter/material.dart';

/// The unselected state shows the whole document. Never filter the submit data.
class TerminalLineFilters<T extends Enum> extends StatelessWidget {
  const TerminalLineFilters({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.danger,
  });

  final Map<T, String> options;
  final T? selected;
  final ValueChanged<T?> onChanged;
  final T? danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget button(MapEntry<T, String> entry) => Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Semantics(
        selected: selected == entry.key,
        child: TextButton(
          onPressed: () => onChanged(selected == entry.key ? null : entry.key),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.standard,
            minimumSize: const Size(48, 44),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            backgroundColor: selected == entry.key
                ? (entry.key == danger ? colors.error : colors.primary)
                : (entry.key == danger
                      ? colors.errorContainer
                      : colors.surfaceContainerHigh),
            foregroundColor: selected == entry.key
                ? (entry.key == danger ? colors.onError : colors.onPrimary)
                : (entry.key == danger
                      ? colors.onErrorContainer
                      : colors.onSurface),
            textStyle: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(7),
            ),
          ),
          child: Text(entry.value, textAlign: TextAlign.center),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (options.length <= 3 && constraints.maxWidth >= 200) {
          return Row(
            children: [
              for (final entry in options.entries)
                Expanded(
                  flex: entry.value.length.clamp(7, 11),
                  child: button(entry),
                ),
            ],
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: options.entries.map(button).toList()),
        );
      },
    );
  }
}
