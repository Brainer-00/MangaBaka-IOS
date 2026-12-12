import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

/// Single selection with a sliding surface. For sibling pages, the scroll
/// position drives paint while [selected] remains the committed selection.
class MbSegmentedSelector extends StatefulWidget {
  const MbSegmentedSelector({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.icons,
    this.position,
    this.alignment = AlignmentDirectional.center,
    this.track = false,
    this.fill = false,
    this.style,
  });

  static const indicatorKey = ValueKey('mb-segmented-indicator');

  final List<String> labels;
  final int? selected;
  final ValueChanged<int>? onChanged;
  final List<IconData>? icons;
  final ValueListenable<double>? position;
  final AlignmentDirectional alignment;
  final bool track;
  final bool fill;
  final TextStyle? style;

  @override
  State<MbSegmentedSelector> createState() => _MbSegmentedSelectorState();
}

class _MbSegmentedSelectorState extends State<MbSegmentedSelector> {
  final _scroll = ScrollController();
  Rect? _lastPill;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reveal(Rect pill) {
    if (pill == _lastPill) return;
    _lastPill = pill;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _lastPill != pill) return;
      final viewport = _scroll.position;
      final leading = viewport.pixels;
      final trailing = leading + viewport.viewportDimension;
      final next = pill.left < leading
          ? pill.left
          : pill.right > trailing
          ? math.min(pill.left, pill.right - viewport.viewportDimension)
          : leading;
      final target = next.clamp(
        viewport.minScrollExtent,
        viewport.maxScrollExtent,
      );
      if ((leading - target).abs() > .5) _scroll.jumpTo(target);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style =
        widget.style ??
        Theme.of(
          context,
        ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    const gap = 4.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final widths = [
          for (final label in widget.labels)
            _width(label, style, scaler, direction, widget.icons != null),
        ];
        final naturalWidth =
            widths.reduce((a, b) => a + b) + gap * (widths.length - 1);
        if (widget.fill &&
            constraints.hasBoundedWidth &&
            constraints.maxWidth > naturalWidth) {
          final extra = (constraints.maxWidth - naturalWidth) / widths.length;
          for (var i = 0; i < widths.length; i++) {
            widths[i] += extra;
          }
        }
        final offsets = <double>[0];
        for (final width in widths) {
          offsets.add(offsets.last + width + gap);
        }
        Rect bounds(int index) =>
            Rect.fromLTWH(offsets[index], 0, widths[index], 0);

        Widget segment(int index, Rect? pill) {
          final width = widths[index];
          final offset = offsets[index];
          final start = ((pill?.left ?? offset) - offset) / width;
          final end = ((pill?.right ?? offset) - offset) / width;
          final fullySelected = start <= 0 && end >= 1;
          final crossesLabel = !fullySelected && start < 1 && end > 0;
          final label = SizedBox(
            width: width,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 6,
              children: [
                if (widget.icons case final icons?)
                  Icon(icons[index], size: 18),
                Text(widget.labels[index], maxLines: 1),
              ],
            ),
          );
          return SizedBox(
            width: width,
            child: Semantics(
              selected: index == widget.selected,
              child: TextButton(
                onPressed: widget.onChanged == null
                    ? null
                    : () => widget.onChanged!(index),
                style: TextButton.styleFrom(
                  foregroundColor: fullySelected
                      ? colors.onAccent
                      : colors.text,
                  minimumSize: const Size(48, 48),
                  padding: EdgeInsets.zero,
                  textStyle: style,
                  shape: const StadiumBorder(),
                  animationDuration: Duration.zero,
                ),
                child: crossesLabel
                    ? ShaderMask(
                        // Color each part of the label for the surface behind
                        // it while the pill passes across text and icons.
                        blendMode: BlendMode.srcIn,
                        shaderCallback: (bounds) => LinearGradient(
                          begin: AlignmentDirectional.centerStart,
                          end: AlignmentDirectional.centerEnd,
                          colors: [
                            colors.text,
                            colors.onAccent,
                            colors.onAccent,
                            colors.text,
                          ],
                          stops: [
                            start.clamp(0.0, 1.0),
                            start.clamp(0.0, 1.0),
                            end.clamp(0.0, 1.0),
                            end.clamp(0.0, 1.0),
                          ],
                        ).createShader(bounds, textDirection: direction),
                        child: label,
                      )
                    : label,
              ),
            ),
          );
        }

        Widget strip(Rect? pill) {
          if (pill != null) _reveal(pill);
          return DecoratedBox(
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              color: widget.track ? colors.surfaceRaised : Colors.transparent,
            ),
            child: Stack(
              children: [
                if (pill != null)
                  PositionedDirectional(
                    start: pill.left,
                    width: pill.width,
                    top: 3,
                    bottom: 3,
                    child: DecoratedBox(
                      key: MbSegmentedSelector.indicatorKey,
                      decoration: ShapeDecoration(
                        shape: const StadiumBorder(),
                        color: colors.accent,
                      ),
                    ),
                  ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: gap,
                  children: [
                    for (var index = 0; index < widths.length; index++)
                      segment(index, pill),
                  ],
                ),
              ],
            ),
          );
        }

        final position = widget.position;
        return Align(
          alignment: widget.alignment,
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            child: position != null
                ? ValueListenableBuilder(
                    valueListenable: position,
                    builder: (_, page, _) {
                      final value = page.clamp(0.0, widths.length - 1.0);
                      final start = value.floor();
                      return strip(
                        Rect.lerp(
                          bounds(start),
                          bounds(value.ceil()),
                          value - start,
                        ),
                      );
                    },
                  )
                : TweenAnimationBuilder<Rect?>(
                    duration: AppMotion.durationOf(context, AppMotion.base),
                    curve: AppMotion.emphasized,
                    tween: RectTween(
                      end: widget.selected == null
                          ? Rect.zero
                          : bounds(widget.selected!),
                    ),
                    builder: (_, pill, _) =>
                        strip(pill!.isEmpty && pill.width == 0 ? null : pill),
                  ),
          ),
        );
      },
    );
  }

  double _width(
    String label,
    TextStyle? style,
    TextScaler scaler,
    TextDirection direction,
    bool icon,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = math.max(
      48.0,
      painter.width.ceilToDouble() + (icon ? 50 : 26),
    );
    painter.dispose();
    return width;
  }
}
