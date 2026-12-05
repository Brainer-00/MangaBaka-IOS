import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/features/browse/controllers/mix_controller.dart';
import 'package:mangabaka_app/features/browse/models/mix_result.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/quick_filter_pill.dart';

class MixOptionsSection extends StatelessWidget {
  final MixController controller;
  final LocalizationService l10n;

  const MixOptionsSection({
    super.key,
    required this.controller,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    final canBind = controller.canBindLibrary;
    final popularity = {
      for (final value in MixPopularity.values)
        value: l10n.translate('mix_popularity_${value.name}'),
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Container(
        decoration: BoxDecoration(
          color: context.colors.surface,
          borderRadius: BorderRadius.circular(AppConstants.largeRadius),
        ),
        child: Column(
          children: [
            ListTile(
              leading: Icon(
                Icons.trending_up,
                size: 20,
                color: context.colors.accentOn(
                  context.colors.surface,
                  minimum: 3,
                ),
              ),
              title: Text(
                l10n.translate('mix_popularity'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              subtitle: Text(l10n.translate('mix_popularity_description')),
              trailing: SizedBox(
                width: 116,
                child: QuickFilterMenu<MixPopularity>(
                  label: popularity[controller.popularity]!,
                  options: popularity,
                  value: controller.popularity,
                  defaultValue: MixPopularity.balanced,
                  onSelected: controller.setPopularity,
                ),
              ),
            ),
            const _OptionDivider(),
            MixToggleRow(
              icon: Icons.visibility_off_outlined,
              title: l10n.translate('browse_exclude_library'),
              subtitle: l10n.translate('mix_exclude_description'),
              value: controller.excludeLibrary,
              onChanged: canBind || controller.excludeLibrary
                  ? controller.setExcludeLibrary
                  : null,
              requiresLogin: !canBind,
            ),
            const _OptionDivider(),
            MixToggleRow(
              icon: Icons.merge_type_rounded,
              title: l10n.translate('mix_blend_taste'),
              subtitle: l10n.translate('mix_blend_description'),
              value: controller.blendUser,
              onChanged: canBind || controller.blendUser
                  ? controller.setBlendUser
                  : null,
              requiresLogin: !canBind,
              isLast: true,
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionDivider extends StatelessWidget {
  const _OptionDivider();

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 1,
      color: context.colors.border,
      indent: 16,
      endIndent: 16,
    );
  }
}

/// A single labelled switch inside the options card.
class MixToggleRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;

  /// Null disables the switch — pass null together with [requiresLogin] so the
  /// row explains why it is inert.
  final ValueChanged<bool>? onChanged;

  final bool isFirst;
  final bool isLast;

  /// Dims the row and replaces [subtitle] with "Requires login".
  final bool requiresLogin;

  const MixToggleRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.isFirst = false,
    this.isLast = false,
    this.requiresLogin = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textColor = requiresLogin
        ? MbPalette.ensureContrast(
            colors.textMuted,
            colors.surface,
            minimum: 4.5,
          )
        : colors.text;
    final iconColor = requiresLogin
        ? MbPalette.ensureContrast(
            colors.textMuted,
            colors.surface,
            minimum: 3.0,
          )
        : colors.accentOn(colors.surface, minimum: 3.0);
    final activeTrack = colors.usesCanonicalYellow
        ? colors.accent
        : colors.accentOn(colors.surface, minimum: 3.0);

    return Padding(
      padding: EdgeInsets.only(top: isFirst ? 4 : 0, bottom: isLast ? 4 : 0),
      child: ListTile(
        leading: Icon(icon, color: iconColor, size: 20),
        title: Text(
          title,
          style: AppTypography.sans(
            color: textColor,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          requiresLogin
              ? LocalizationService().translate('mix_library_unavailable')
              : subtitle,
          style: AppTypography.sans(
            color: MbPalette.ensureContrast(
              colors.textMuted,
              colors.surface,
              minimum: 4.5,
            ),
            fontSize: 12,
          ),
        ),
        trailing: Switch.adaptive(
          value: value,
          onChanged: onChanged,
          activeThumbColor: MbPalette.readableOn(activeTrack),
          activeTrackColor: activeTrack,
        ),
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      ),
    );
  }
}
