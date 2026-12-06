import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/profile/widgets/settings/content_preferences_controls.dart';

class ContentPreferencesDialogs {
  static String getContentPreferencesText(List<String> prefs) {
    final l10n = LocalizationService();
    if (prefs.isEmpty) {
      return l10n.translate('no_results');
    }
    if (prefs.length == 4) {
      return l10n.translate('all_ratings_hint');
    }
    return prefs.map((s) => l10n.translate(s)).join(', ');
  }

  static void showContentPreferencesDialog(BuildContext context) {
    final l10n = LocalizationService();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext dialogContext) {
        return ListenableBuilder(
          listenable: SettingsManager(),
          builder: (context, _) {
            final colors = context.colors;
            final mutedOnSheet = MbPalette.ensureContrast(
              colors.textMuted,
              colors.surface,
              minimum: 4.5,
            );

            return SingleChildScrollView(
              child: Container(
                decoration: BoxDecoration(
                  color: context.colors.surface,
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(AppConstants.largeRadius),
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 60),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 32,
                        height: 4,
                        decoration: BoxDecoration(
                          color: context.colors.surfaceRaised,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      l10n.translate('content_preferences').toUpperCase(),
                      style: AppTypography.display(
                        color: context.colors.text,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.translate('content_preferences_subtitle'),
                      style: AppTypography.sans(
                        color: mutedOnSheet,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 24),
                    const ContentPreferencesControls(),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
