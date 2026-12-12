import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:eirenyu/core/logging/logging_service.dart';
import 'package:eirenyu/features/library/import/anilist_connection.dart';
import 'package:eirenyu/features/profile/services/auth/auth_storage.dart';

typedef PreferencesLoader = Future<SharedPreferences> Function();

/// Prevents iOS Keychain credentials from being restored after an uninstall.
///
/// iOS may retain Keychain values when an app is deleted, while the app's
/// SharedPreferences are removed. A dedicated preference therefore marks the
/// current installation independently of onboarding and other preferences.
class InstallationSessionGuard {
  InstallationSessionGuard({
    bool? isIOS,
    AuthStorage? authStorage,
    PreferencesLoader? loadPreferences,
    Future<void> Function()? clearAniListCredentials,
  }) : _isIOS = isIOS ?? Platform.isIOS,
       _authStorage = authStorage ?? AuthStorage(),
       _clearAniListCredentials =
           clearAniListCredentials ??
           AniListConnection.clearInstallationCredentials,
       _loadPreferences = loadPreferences ?? SharedPreferences.getInstance;

  static const installationSentinelKey =
      '${AppConstants.prefixStorageKey}installation_session_sentinel_v1';

  final bool _isIOS;
  final AuthStorage _authStorage;
  final Future<void> Function() _clearAniListCredentials;
  final PreferencesLoader _loadPreferences;
  final _logger = LoggingService.logger;

  /// Restores the session only when doing so is safe for this installation.
  ///
  /// Returns false when fresh-install cleanup or sentinel persistence fails.
  /// The caller must then leave the in-memory auth state logged out. Because
  /// the sentinel remains absent, the cleanup is retried on the next launch.
  Future<bool> restoreSessionIfSafe(
    Future<void> Function() restoreSession,
  ) async {
    if (_isIOS && !await _prepareIOSInstallation()) {
      return false;
    }

    await restoreSession();
    return true;
  }

  Future<bool> _prepareIOSInstallation() async {
    try {
      final preferences = await _loadPreferences();
      if (preferences.getBool(installationSentinelKey) == true) {
        return true;
      }

      _logger.info(
        'Fresh iOS installation detected; clearing retained auth data',
      );
      await _authStorage.clearAuthenticationData();
      await _clearAniListCredentials();
      return await _persistSentinel(preferences);
    } catch (error) {
      _logger.severe(
        'Installation session preparation failed (${error.runtimeType}); '
        'session restoration blocked',
      );
      return false;
    }
  }

  Future<bool> _persistSentinel(SharedPreferences preferences) async {
    final saved = await preferences.setBool(installationSentinelKey, true);
    if (!saved) {
      throw StateError('Installation sentinel was not persisted');
    }
    return true;
  }
}
