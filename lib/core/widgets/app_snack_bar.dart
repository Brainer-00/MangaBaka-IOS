import 'package:flutter/material.dart';
import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:eirenyu/core/theme/app_typography.dart';
import 'package:eirenyu/core/theme/eirenyu_palette.dart';
import 'package:eirenyu/core/theme/theme_context.dart';

/// Centralized SnackBar and Toast presenter.
///
/// On desktop platforms, displays messages as compact floating toasts in the
/// bottom-right corner of the window. On mobile platforms, displays them as
/// floating snackbars.
class AppSnackBar {
  AppSnackBar._();

  /// Displays a message toast or snackbar.
  static void show(
    BuildContext context,
    String message, {
    SnackBarAction? action,
    bool isError = false,
    Duration duration = const Duration(seconds: 3),
  }) {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    messenger.hideCurrentSnackBar();

    final media = MediaQuery.of(context);
    final bottomClearance =
        (media.size.height -
                media.viewInsets.bottom -
                media.padding.vertical -
                210)
            .clamp(10.0, 86.0);
    final colors = context.colors;
    final background = colors.surfaceRaised;
    final iconColor = MbPalette.ensureContrast(
      isError ? colors.error : colors.success,
      background,
      minimum: 3,
    );
    final actionColor = MbPalette.ensureContrast(
      action?.textColor ?? colors.accent,
      background,
      minimum: 4.5,
    );

    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(16, 0, 16, bottomClearance),
        backgroundColor: background,
        duration: duration,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConstants.denseRadius),
          side: BorderSide(color: colors.border),
        ),
        content: Row(
          children: [
            Icon(
              isError
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              size: 18,
              color: iconColor,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: AppTypography.sans(color: colors.text, fontSize: 13.5),
              ),
            ),
          ],
        ),
        action: action == null
            ? null
            : SnackBarAction(
                label: action.label,
                onPressed: action.onPressed,
                textColor: actionColor,
              ),
      ),
    );
  }
}
