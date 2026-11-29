import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

const detailedEditorFieldInset = EdgeInsetsDirectional.symmetric(
  horizontal: 12,
);

class DetailedEditorLabel extends StatelessWidget {
  const DetailedEditorLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: detailedEditorFieldInset,
    child: Text(
      label,
      style: AppTypography.sans(
        color: MbPalette.ensureContrast(
          context.colors.textMuted,
          context.colors.surface,
          minimum: 4.5,
        ),
        fontSize: 14,
      ),
    ),
  );
}

class DetailedEditorField extends StatelessWidget {
  const DetailedEditorField({
    super.key,
    required this.label,
    required this.child,
  });

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      ExcludeSemantics(child: DetailedEditorLabel(label)),
      Semantics(label: label, child: child),
    ],
  );
}

InputDecoration detailedEditorDecoration(BuildContext context) {
  final colors = context.colors;
  final outline = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide.none,
    gapPadding: 0,
  );
  return InputDecoration(
    border: outline,
    enabledBorder: outline,
    disabledBorder: outline,
    focusedBorder: outline.copyWith(
      borderSide: BorderSide(
        color: colors.usesCanonicalYellow
            ? colors.accentOn(colors.surfaceRaised, minimum: 3)
            : colors.accent,
      ),
    ),
    errorBorder: outline.copyWith(borderSide: BorderSide(color: colors.error)),
    focusedErrorBorder: outline.copyWith(
      borderSide: BorderSide(color: colors.error, width: 2),
    ),
    fillColor: colors.surfaceRaised,
    filled: true,
    contentPadding: const EdgeInsets.all(12),
    helperStyle: TextStyle(
      color: MbPalette.ensureContrast(
        colors.textMuted,
        colors.surface,
        minimum: 4.5,
      ),
    ),
    errorMaxLines: 4,
  );
}
