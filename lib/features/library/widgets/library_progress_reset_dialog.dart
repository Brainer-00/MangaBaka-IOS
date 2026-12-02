import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';

enum ProgressResetChoice { reset, keep }

Future<ProgressResetChoice?> confirmLibraryProgressReset(
  BuildContext context, {
  required String state,
  required num? chapter,
  required ProfileAuthService auth,
  required bool Function() isCurrent,
}) {
  final t = LocalizationService().translate;
  return showDialog<ProgressResetChoice>(
    context: context,
    useRootNavigator: false,
    animationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : const AnimationStyle(duration: AppMotion.base),
    builder: (context) => ListenableBuilder(
      listenable: auth,
      builder: (context, _) {
        final current = isCurrent();
        return AlertDialog(
          title: Text(t('library_reset_progress_title')),
          content: Text(
            current
                ? t(
                        chapter == null
                            ? 'library_reset_progress_unknown'
                            : 'library_reset_progress_body',
                      )
                      .replaceAll('{chapter}', '$chapter')
                      .replaceAll('{status}', t(state))
                : t('library_editor_auth_retry'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('cancel')),
            ),
            if (current) ...[
              TextButton(
                onPressed: () =>
                    Navigator.pop(context, ProgressResetChoice.keep),
                child: Text(t('library_keep_progress')),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.pop(context, ProgressResetChoice.reset),
                child: Text(t('library_reset_progress')),
              ),
            ],
          ],
        );
      },
    ),
  );
}
