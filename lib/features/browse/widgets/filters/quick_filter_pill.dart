import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

ButtonStyle _style(BuildContext context, bool active) {
  final colors = context.colors;
  return TextButton.styleFrom(
    foregroundColor: active ? colors.onAccent : colors.text,
    backgroundColor: active ? colors.accent : colors.surfaceRaised,
    textStyle: Theme.of(context).textTheme.labelLarge,
    minimumSize: const Size(48, 48),
    animationDuration: AppMotion.fast,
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
      style: _style(context, active).copyWith(
        animationDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : AppMotion.fast,
      ),
      child: Text(label),
    ),
  );
}

class ClearFiltersAction extends StatelessWidget {
  const ClearFiltersAction({
    super.key,
    required this.active,
    required this.onPressed,
  });

  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    alignment: AlignmentDirectional.centerStart,
    duration: AppMotion.durationOf(context, AppMotion.fast),
    curve: AppMotion.emphasized,
    child: active
        ? TextButton.icon(
            onPressed: onPressed,
            icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
            label: Text(LocalizationService().translate('clear_filters')),
          )
        : const SizedBox.shrink(),
  );
}

class QuickFilterMenu<T extends Object> extends StatelessWidget {
  const QuickFilterMenu({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onSelected,
    this.active,
    this.defaultValue,
    this.icons = const {},
  });

  final String label;
  final Map<T, String> options;
  final T? value;
  final ValueChanged<T> onSelected;
  final bool? active;
  final T? defaultValue;
  final Map<T, IconData> icons;

  @override
  Widget build(BuildContext context) {
    final active =
        this.active ?? (defaultValue != null && value != defaultValue);
    final colors = context.colors;
    final foreground = active ? colors.onAccent : colors.text;
    final media = MediaQuery.of(context);
    final motion = !MediaQuery.disableAnimationsOf(context);
    final availableWidth = math.max(
      0.0,
      media.size.width - media.padding.horizontal - 24,
    );
    final labelStyle = Theme.of(context).textTheme.labelLarge;
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: media.textScaler,
      locale: Localizations.maybeLocaleOf(context),
    );
    var labelWidth = 0.0;
    for (final label in options.values) {
      painter.text = TextSpan(text: label, style: labelStyle);
      painter.layout();
      labelWidth = math.max(labelWidth, painter.width);
    }
    painter.dispose();
    final width = (labelWidth + 50 + (icons.isEmpty ? 0 : 26))
        .ceilToDouble()
        .clamp(math.min(96.0, availableWidth), availableWidth)
        .toDouble();
    final height =
        ((media.size.height -
                    media.viewInsets.bottom -
                    media.padding.vertical) *
                .6)
            .clamp(56.0, 380.0);
    const shape = StadiumBorder();
    return Semantics(
      selected: active,
      child: AnimatedContainer(
        duration: motion ? AppMotion.fast : Duration.zero,
        decoration: ShapeDecoration(
          color: active ? colors.accent : colors.surfaceRaised,
          shape: shape,
        ),
        child: Material(
          color: Colors.transparent,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: PopupMenuButton<T>(
            tooltip: label,
            position: PopupMenuPosition.under,
            offset: const Offset(0, 4),
            color: colors.surfaceRaised,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            constraints: BoxConstraints(
              minWidth: width,
              maxWidth: width,
              maxHeight: height,
            ),
            popUpAnimationStyle: motion
                ? const AnimationStyle(
                    duration: Duration(milliseconds: 220),
                    reverseDuration: AppMotion.fast,
                    curve: AppMotion.enter,
                    reverseCurve: AppMotion.exit,
                  )
                : AnimationStyle.noAnimation,
            onSelected: onSelected,
            itemBuilder: (context) => [
              for (final option in options.entries)
                PopupMenuItem<T>(
                  value: option.key,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Semantics(
                    selected: option.key == value,
                    child: Row(
                      spacing: 8,
                      children: [
                        if (icons.isNotEmpty)
                          SizedBox(
                            width: 18,
                            child: Icon(icons[option.key], size: 18),
                          ),
                        Expanded(child: Text(option.value, style: labelStyle)),
                        SizedBox(
                          width: 18,
                          child: option.key == value
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 18,
                                  color: colors.accentOn(
                                    colors.surfaceRaised,
                                    minimum: 3,
                                  ),
                                )
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: AnimatedDefaultTextStyle(
                        duration: motion ? AppMotion.fast : Duration.zero,
                        style:
                            (Theme.of(context).textTheme.labelLarge ??
                                    const TextStyle())
                                .copyWith(color: foreground),
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    TweenAnimationBuilder<Color?>(
                      tween: ColorTween(end: foreground),
                      duration: motion ? AppMotion.fast : Duration.zero,
                      builder: (context, color, _) => Icon(
                        Icons.expand_more_rounded,
                        size: 18,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
