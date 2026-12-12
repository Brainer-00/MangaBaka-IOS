import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:eirenyu/core/di/service_locator.dart';
import 'package:eirenyu/core/localization/localization_service.dart';
import 'package:eirenyu/core/logging/logging_service.dart';
import 'package:eirenyu/core/settings/settings_manager.dart';
import 'package:eirenyu/core/theme/app_theme.dart';
import 'package:eirenyu/features/profile/services/auth/installation_session_guard.dart';
import 'package:eirenyu/features/profile/services/profile_auth_service.dart';
import 'package:eirenyu/features/series/services/metadata_service.dart';

/// Everything that has to happen before the first frame.
///
/// Kept apart from `main.dart` so the entry point reads as a sequence rather
/// than as three hundred lines of setup, and so the order — which genuinely
/// matters, since error handling has to be installed before anything that can
/// throw — is visible in one place.
class AppBootstrap {
  AppBootstrap._();

  static Future<void> run() async {
    WidgetsFlutterBinding.ensureInitialized();

    await LoggingService.setup();
    _installErrorHandlers();

    await dotenv.load();
    setupServiceLocator();

    // Cached metadata, settings and translations load independently from
    // session restoration. Still resolve all four before mounting a route,
    // and let the iOS install guard run before auth can read Keychain state.
    await Future.wait<void>([
      InstallationSessionGuard().restoreSessionIfSafe(
        getIt<ProfileAuthService>().init,
      ),
      getIt<MetadataService>().init(),
      SettingsManager().init(),
      LocalizationService().init(),
    ]);

    AppTheme.applySystemOverlay();
  }

  /// Routes both error channels into the log.
  ///
  /// Without these, an error in a callback or an unawaited future is printed
  /// to the console and lost — the log is the only diagnostic available from
  /// a user's device.
  static void _installErrorHandlers() {
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      LoggingService.logger.severe(
        'Flutter error (${details.exception.runtimeType})',
      );
    };

    PlatformDispatcher.instance.onError = (error, stack) {
      LoggingService.logger.severe(
        'Unhandled platform error (${error.runtimeType})',
      );
      // Handled: reported to the log rather than crashing the app.
      return true;
    };
  }
}
