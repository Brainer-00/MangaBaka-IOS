import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

/// Place within the results viewport after applying its safe-area insets.
class FloatingSearchAction extends StatelessWidget {
  const FloatingSearchAction({
    super.key,
    required this.active,
    required this.onPressed,
  });

  static const double diameter = 54;
  static const double margin = 12;
  static const double scrollClearance = diameter + margin * 2;

  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = LocalizationService().translate(
      active ? 'floating_search_clear' : 'floating_search_focus',
    );
    return TextFieldTapRegion(
      child: Tooltip(
        message: label,
        child: Material(
          color: colors.surfaceRaised,
          elevation: 3,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox.square(
              dimension: diameter,
              child: Center(
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  child: Icon(
                    active ? Icons.close_rounded : Icons.search_rounded,
                    key: ValueKey(active),
                    size: 27,
                    color: colors.accentOn(colors.surfaceRaised, minimum: 3),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
