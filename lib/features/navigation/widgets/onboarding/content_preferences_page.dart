import 'package:eirenyu/core/theme/app_typography.dart';
import 'package:flutter/material.dart';
import 'package:eirenyu/features/profile/widgets/settings/content_preferences_controls.dart';
import 'package:eirenyu/core/localization/localization_service.dart';
import 'package:eirenyu/core/theme/eirenyu_palette.dart';
import 'package:eirenyu/core/theme/theme_context.dart';

class ContentPreferencesPage extends StatelessWidget {
  const ContentPreferencesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: LocalizationService(),
      builder: (context, _) {
        final localization = LocalizationService();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24.0),
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 32),
                    Text(
                      localization
                          .translate('onboarding_content_title')
                          .toUpperCase(),
                      style: AppTypography.display(
                        fontSize: 26,
                        color: context.colors.text,
                        height: 1.1,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      localization.translate('onboarding_content_subtitle'),
                      style: AppTypography.sans(
                        fontSize: 16,
                        color: MbPalette.ensureContrast(
                          context.colors.textMuted,
                          context.colors.background,
                          minimum: 4.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
              const SliverToBoxAdapter(child: ContentPreferencesControls()),
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          ),
        );
      },
    );
  }
}
