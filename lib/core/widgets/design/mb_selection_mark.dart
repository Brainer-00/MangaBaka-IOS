import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

/// The cover marker shared by collection and Stack selection modes.
class MbSelectionMark extends StatelessWidget {
  const MbSelectionMark({
    super.key,
    required this.visible,
    required this.selected,
  });

  final bool visible;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final duration = AppMotion.durationOf(context, AppMotion.fast);
    return ExcludeSemantics(
      child: IgnorePointer(
        child: AnimatedOpacity(
          duration: duration,
          opacity: visible ? 1 : 0,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: selected ? 1 : 0),
            duration: duration,
            curve: AppMotion.enter,
            builder: (context, value, _) => Transform.scale(
              scale: lerpDouble(.94, 1, value)!,
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: Color.lerp(colors.surfaceRaised, colors.accent, value),
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.accentForeground),
                ),
                child: value == 0
                    ? null
                    : Opacity(
                        opacity: value,
                        child: Icon(
                          Icons.check_rounded,
                          size: 17,
                          color: colors.onAccent,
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
