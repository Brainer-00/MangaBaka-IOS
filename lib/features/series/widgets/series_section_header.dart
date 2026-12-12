import 'package:flutter/material.dart';
import 'package:eirenyu/core/theme/app_typography.dart';
import 'package:eirenyu/core/theme/eirenyu_palette.dart';
import 'package:eirenyu/core/theme/theme_context.dart';

class SeriesSectionHeader extends StatelessWidget {
  final String title;
  final double bottomPadding;

  const SeriesSectionHeader({
    super.key,
    required this.title,
    this.bottomPadding = 14,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // Signature design-system label: uppercase, letter-spaced monospace.
    return Padding(
      padding: EdgeInsets.only(bottom: bottomPadding),
      child: Text(
        title.toUpperCase(),
        style: AppTypography.monoLabel(
          color: MbPalette.ensureContrast(colors.textMuted, colors.background),
          fontSize: 11.5,
        ),
      ),
    );
  }
}
