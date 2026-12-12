import 'package:flutter/material.dart';

import '../generated/app_version.dart';

class AppConstants {
  static const String appName = 'EirenYu';
  static const String appVersion = GeneratedAppVersion.version;
  static const String baseApiUrl = 'https://api.mangabaka.org/v1';
  static const String baseApiUrlV2 = 'https://api.mangabaka.org/v2';

  static const String githubOwner = 'Brainer-00';
  static const String githubRepo = 'EirenYu';
  static const String githubRepoUrl =
      'https://github.com/$githubOwner/$githubRepo';
  static const String githubReleasesApi =
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases';
  static const String privacyPolicyUrl = '$githubRepoUrl/blob/main/PRIVACY.md';
  static const String termsUrl = '$githubRepoUrl/blob/main/TERMS.md';
  static const String attributionUrl =
      '$githubRepoUrl/blob/main/ATTRIBUTION.md';
  static const String securityPolicyUrl =
      '$githubRepoUrl/blob/main/SECURITY.md';
  static const String mangaBakaPrivacyUrl =
      'https://mangabaka.org/about/privacy';
  static const String mangaBakaTermsUrl = 'https://mangabaka.org/about/terms';
  static const String authBaseUrl = 'https://mangabaka.org/auth/oauth2';
  static const String bundleIdentifier = 'io.github.brainer00.eirenyu';
  static const String oauthClientId = 'LgWhZIkuYlJEUmgJfCNlmtkQNRTgAGgN';
  static const String oauthRedirectUri =
      'io.github.brainer00.eirenyu://oauthredirect';
  static const String userAgent = '$appName/$appVersion ($githubRepoUrl)';
  static const int networkTimeoutSeconds = 30;
  static const int maxRetries = 3;
  static const int rateLimitRetryDelaySeconds = 5;

  static const int defaultPageLimit = 20;
  static const int libraryPageLimit = 100; // entries per page (API max)
  static const int libraryMaxPages = 10000; // API max pages
  static const double scrollThresholdPx = 100;

  // ---------------------------------------------------------------------------
  // Palette — "Ink & Emerald". Single dark theme: near-black canvas, green
  // accent. These are read in ~114 files; the names are kept from the old
  // theme system so call sites did not have to churn.
  // ---------------------------------------------------------------------------
  static const Color primaryBackground = Color(0xFF0B0B0B);
  static const Color secondaryBackground = Color(0xFF151515);
  static const Color tertiaryBackground = Color(0xFF1F1F1F);
  static const Color accentColor = Color(0xFF5BBD74);
  static const Color primaryAccent = Color(0xFF007835);

  /// Ink used on top of [accentColor] fills (buttons, active nav, badges).
  static const Color onAccent = Color(0xFF0B140D);
  static const Color semanticYellow = Color(0xFFFBD24B);
  static const Color starColor = semanticYellow;
  static const Color pausedColor = semanticYellow;

  static const Color borderColor = Color(0xFF262626);
  static const Color successColor = Color(0xFF4ADE80);
  static const Color warningColor = semanticYellow;
  static const Color errorColor = Color(0xFFF87171);
  static const Color infoColor = Color(0xFF60A5FA);
  static const Color rereadingColor = Color(0xFF4FA6C8);
  static const Color consideringColor = Color(0xFF9B8CF4);
  static const Color textColor = Color(0xFFFFFFFF);
  static const Color textMutedColor = Color(0xFF8E8E8E);

  static const double horizontalPadding = 16.0;
  static const double verticalPadding = 16.0;
  static const double cardRadius = 20.0;
  static const double largeRadius = 24.0;
  static const double denseRadius = 14.0;
  static const double pillRadius = 999.0;

  static const List<BoxShadow> softShadow = [
    BoxShadow(color: Color(0x66000000), blurRadius: 32, offset: Offset(0, 8)),
  ];

  static const Duration shortAnimationDuration = Duration(milliseconds: 200);
  static const Duration mediumAnimationDuration = Duration(milliseconds: 500);

  static const Set<String> libraryStates = {
    'reading',
    'paused',
    'completed',
    'plan_to_read',
    'dropped',
    'rereading',
    'considering',
  };

  static const List<String> oauthScopes = [
    'openid',
    'profile',
    'library.read',
    'library.write',
    'stack.read',
    'stack.write',
    'offline_access',
  ];

  static const String prefixStorageKey = 'eirenyu_';
  static const String lastSyncKey = '${prefixStorageKey}last_sync';
  static const String userPreferencesKey = '${prefixStorageKey}preferences';

  static const Duration debounceDelay = Duration(milliseconds: 500);

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  static Color getColorForState(String state) {
    switch (state) {
      case 'reading':
        return successColor;
      case 'rereading':
        return rereadingColor;
      case 'completed':
        return textColor;
      case 'paused':
        return pausedColor;
      case 'dropped':
        return errorColor;
      case 'plan_to_read':
        return infoColor;
      case 'considering':
        return consideringColor;
      default:
        return textMutedColor;
    }
  }

  static Color getOnColorForState(String state) {
    switch (state) {
      case 'reading':
        return onAccent;
      case 'rereading':
      case 'considering':
        return primaryBackground;
      case 'completed':
      case 'paused':
        return primaryBackground;
      case 'dropped':
      case 'plan_to_read':
        return textColor;
      default:
        return textColor;
    }
  }
}
