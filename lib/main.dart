import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:eirenyu/core/widgets/app_keyboard.dart';
import 'package:flutter/services.dart';
import 'package:eirenyu/core/app_bootstrap.dart';
import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:eirenyu/core/di/service_locator.dart';
import 'package:eirenyu/core/settings/settings_manager.dart';
import 'package:eirenyu/core/theme/app_theme.dart';
import 'package:eirenyu/core/theme/eirenyu_palette.dart';
import 'package:eirenyu/core/theme/theme_context.dart';
import 'package:eirenyu/core/theme/theme_controller.dart';
import 'package:eirenyu/core/theme/ios_home_icon.dart';
import 'package:eirenyu/core/widgets/eirenyu_startup.dart';
import 'package:eirenyu/features/library/services/library_service.dart';
import 'package:eirenyu/features/navigation/screens/main_screen.dart';
import 'package:eirenyu/features/navigation/screens/onboarding_screen.dart';
import 'package:eirenyu/features/profile/services/profile_auth_service.dart';
import 'package:eirenyu/features/series/services/metadata_service.dart';
import 'package:eirenyu/features/updates/models/app_release.dart';
import 'package:eirenyu/features/updates/services/update_service.dart';
import 'package:eirenyu/features/updates/widgets/update_dialog.dart';
import 'package:eirenyu/shared/widgets/app_shortcuts.dart';

Future<void> main() async {
  await AppBootstrap.run();
  runApp(const EirenYuApp());
}

/// The app root: chooses between onboarding and the main shell, schedules the
/// launch update check, and owns the theme.
class EirenYuApp extends StatefulWidget {
  const EirenYuApp({super.key});

  @override
  State<EirenYuApp> createState() => _EirenYuAppState();
}

class _EirenYuAppState extends State<EirenYuApp> {
  final ThemeController _themes = ThemeController()..init();
  late final IosHomeIcon _homeIcon = IosHomeIcon(_themes);
  bool _homeIconStarted = false;

  /// The theme is rebuilt only when [SettingsManager.showTooltips] changes —
  /// it is baked into the tooltip theme — rather than on every notification
  /// from the merged listenable, which fires for every setting there is.
  final Map<Brightness, (MbPalette, bool, ThemeData)> _themeCache = {};

  AppRelease? _pendingUpdate;
  Timer? _presentationRetry;
  bool _metadataRefreshScheduled = false;
  late final Completer<void>? _startupDismissed;

  @override
  void initState() {
    super.initState();
    _startupDismissed = defaultTargetPlatform == TargetPlatform.iOS
        ? Completer<void>()
        : null;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_checkForAppUpdate());
    });
    _scheduleMetadataRefreshAfterFirstFrame();
  }

  ThemeData _themeFor(MbPalette palette, bool showTooltips) {
    final cached = _themeCache[palette.brightness];
    if (cached != null && cached.$1 == palette && cached.$2 == showTooltips) {
      return cached.$3;
    }
    final theme = AppTheme.build(showTooltips: showTooltips, palette: palette);
    _themeCache[palette.brightness] = (palette, showTooltips, theme);
    return theme;
  }

  @override
  void dispose() {
    _presentationRetry?.cancel();
    _completeStartup();
    _homeIcon.dispose();
    _themes.dispose();
    super.dispose();
  }

  void _completeStartup() {
    final startup = _startupDismissed;
    if (startup != null && !startup.isCompleted) startup.complete();
  }

  void _onStartupDismissed() {
    _completeStartup();
    if (!_homeIconStarted) {
      _homeIconStarted = true;
      _homeIcon.start();
    }
    _presentationRetry?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryPresentUpdate());
  }

  Future<void> _checkForAppUpdate() async {
    final result = await getIt<UpdateService>().checkOnLaunch();
    if (!mounted || result?.release == null) return;
    _pendingUpdate = result!.release;
    _tryPresentUpdate();
  }

  void _tryPresentUpdate() {
    final release = _pendingUpdate;
    if (!mounted || release == null) return;
    final navigator = AppConstants.navigatorKey.currentState;
    final home = MainScreen.mainScreenKey.currentState;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (navigator == null ||
        home == null ||
        _startupDismissed?.isCompleted == false ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
        navigator.canPop() ||
        home.hasOpenContentRoute ||
        getIt<ProfileAuthService>().isAuthorizing ||
        getIt<LibraryService>().hasPendingLibraryWrites) {
      _presentationRetry = Timer(
        const Duration(milliseconds: 500),
        _tryPresentUpdate,
      );
      return;
    }
    _pendingUpdate = null;
    unawaited(UpdateDialog.show(navigator.context, release));
  }

  void _scheduleMetadataRefreshAfterFirstFrame() {
    if (_metadataRefreshScheduled) return;
    _metadataRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) getIt<MetadataService>().refreshInBackground();
    });
  }

  final _keyboardRoutes = KeyboardRouteObserver();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        SettingsManager(),
        _themes,
        getIt<ProfileAuthService>(),
      ]),
      builder: (context, _) {
        final settings = SettingsManager();
        // Signing in implies onboarding is done, so a returning user who
        // cleared their settings does not get sent back through it.
        final isPastOnboarding =
            settings.hasCompletedOnboarding ||
            getIt<ProfileAuthService>().isLoggedIn;

        return MaterialApp(
          navigatorObservers: [_keyboardRoutes],
          scrollBehavior: const KeyboardScrollBehavior(),
          navigatorKey: AppConstants.navigatorKey,
          title: AppConstants.appName,
          debugShowCheckedModeBanner: false,
          theme: _themeFor(_themes.lightPalette, settings.showTooltips),
          darkTheme: _themeFor(_themes.darkPalette, settings.showTooltips),
          themeMode: _themes.materialThemeMode,
          builder: (context, child) {
            final media = MediaQuery.of(context);
            final content = AppKeyboard(child: AppShortcuts(child: child!));
            return MediaQuery(
              data: media.copyWith(
                disableAnimations:
                    media.disableAnimations || settings.reduceMotion,
              ),
              child: LogoColorScope(
                color: _themes.currentLogoColor,
                child: IosHomeIconScope(
                  icon: _homeIcon,
                  child: _startupDismissed == null
                      ? content
                      : EirenYuStartup(
                          resolveColor: () => _themes.currentLogoColor,
                          onDismissed: _onStartupDismissed,
                          child: content,
                        ),
                ),
              ),
            );
          },
          home: AnnotatedRegion<SystemUiOverlayStyle>(
            value: AppTheme.overlayFor(_themes.current),
            child: isPastOnboarding ? MainScreen() : const OnboardingScreen(),
          ),
        );
      },
    );
  }
}
