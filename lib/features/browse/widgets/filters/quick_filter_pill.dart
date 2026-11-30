import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

ButtonStyle _style(BuildContext context, bool active) {
  final colors = context.colors;
  return TextButton.styleFrom(
    foregroundColor: active ? colors.onAccent : colors.text,
    backgroundColor: active ? colors.accent : colors.surfaceRaised,
    minimumSize: const Size(48, 48),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    shape: const StadiumBorder(),
  );
}

class QuickFilterPill extends StatelessWidget {
  const QuickFilterPill({
    super.key,
    required this.label,
    required this.onPressed,
    this.active = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: active,
    child: TextButton(
      onPressed: onPressed,
      style: _style(context, active),
      child: Text(label),
    ),
  );
}

class QuickFilterMenu<T extends Object> extends StatelessWidget {
  const QuickFilterMenu({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onSelected,
    this.active = false,
  });

  final String label;
  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onSelected;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final foreground = active ? colors.onAccent : colors.text;
    const shape = StadiumBorder();
    return Material(
      color: active ? colors.accent : colors.surfaceRaised,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: PopupMenuButton<T>(
        tooltip: label,
        initialValue: value,
        onSelected: onSelected,
        itemBuilder: (context) => [
          for (final option in options.entries)
            PopupMenuItem<T>(value: option.key, child: Text(option.value)),
        ],
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: TextStyle(color: foreground)),
                const SizedBox(width: 4),
                Icon(Icons.expand_more_rounded, size: 18, color: foreground),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
