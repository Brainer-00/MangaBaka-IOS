import 'package:eirenyu/core/theme/app_typography.dart';
import 'package:flutter/material.dart';
import 'package:eirenyu/features/library/models/library_sync_status.dart';
import 'package:eirenyu/features/library/services/library_service.dart';
import 'package:eirenyu/core/di/service_locator.dart';
import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:eirenyu/core/theme/eirenyu_palette.dart';
import 'package:eirenyu/core/theme/theme_context.dart';
import 'package:eirenyu/core/localization/localization_service.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:eirenyu/features/navigation/screens/main_screen.dart';

class SyncProgressOverlay extends StatelessWidget {
  const SyncProgressOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final libraryService = getIt<LibraryService>();

    return ValueListenableBuilder<LibrarySyncStatus>(
      valueListenable: libraryService.syncStatus,
      builder: (context, status, child) {
        if (status.isServerDown ||
            (status.pageLimitReached &&
                !status.isSyncing &&
                status.error == null) ||
            (status.currentEntries == 0 && status.error == null)) {
          return const SizedBox.shrink();
        }

        return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: _buildCard(context, libraryService, status),
              ),
            )
            .animate(target: status.isSyncing ? 1 : 0)
            .slideY(
              begin: 1,
              end: 0,
              curve: Curves.easeOutBack,
              duration: 400.ms,
            )
            .fadeIn(duration: 400.ms);
      },
    );
  }

  Widget _buildCard(
    BuildContext context,
    LibraryService libraryService,
    LibrarySyncStatus status,
  ) {
    final errorKey = status.error;
    final hasError = errorKey != null;
    final l10n = LocalizationService();
    final detail = errorKey == null
        ? l10n.translate('keep_app_open')
        : l10n.translate(errorKey);
    final colors = context.colors;
    final errorText = MbPalette.ensureContrast(
      colors.error,
      colors.surface,
      minimum: 4.5,
    );
    final stopBackground = Color.alphaBlend(
      colors.error.withValues(alpha: 0.12),
      colors.surface,
    );
    final stopForeground = MbPalette.ensureContrast(
      colors.error,
      stopBackground,
      minimum: 4.5,
    );

    return Container(
      constraints: null,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppConstants.largeRadius),
        border: Border.all(color: colors.border),
        boxShadow: AppConstants.softShadow,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Main tap area for navigation
          Expanded(
            child: GestureDetector(
              onTap: () => MainScreen.setTabIndex(1), // Library is index 1
              behavior: HitTestBehavior.opaque,
              child: Row(
                children: [
                  // Icon / spinner
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: colors.accent.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: Icon(
                            hasError ? Icons.warning_amber_rounded : Icons.sync,
                            color: hasError
                                ? errorText
                                : colors.accentForeground,
                            size: 20,
                          ),
                        ),
                      ),
                      if (!hasError && status.isSyncing)
                        SizedBox(
                          width: 42,
                          height: 42,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              colors.progressIndicator,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 14),

                  // Text
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          hasError
                              ? l10n.translate('sync_interrupted')
                              : l10n
                                    .translate('entries_synced')
                                    .replaceAll(
                                      '{count}',
                                      status.currentEntries.toString(),
                                    ),
                          style: AppTypography.sans(
                            color: hasError ? errorText : colors.text,
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          detail == errorKey
                              ? l10n.translate('an_error_occurred')
                              : detail,
                          style: AppTypography.sans(
                            color: hasError
                                ? errorText
                                : MbPalette.ensureContrast(
                                    colors.textMuted,
                                    colors.surface,
                                    minimum: 4.5,
                                  ),
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),

          // Action area
          if (status.isSyncing)
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => libraryService.cancelSync(),
                borderRadius: BorderRadius.circular(AppConstants.pillRadius),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: stopBackground,
                    borderRadius: BorderRadius.circular(
                      AppConstants.pillRadius,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        l10n.translate('stop'),
                        style: AppTypography.sans(
                          color: stopForeground,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.close, color: stopForeground, size: 14),
                    ],
                  ),
                ),
              ),
            )
          else
            Icon(Icons.chevron_right, color: colors.textMuted, size: 20),
        ],
      ),
    );
  }
}
