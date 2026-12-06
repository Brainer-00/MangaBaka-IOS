import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';

enum DiscoveryStackStyle { fanned, classic }

enum AppListStyle {
  comfortable,
  compact, // Legacy persisted index. Migrate to Comfortable.
  minimalList,
  coverOnlyGrid,
  compactGrid,
}

extension AppListStyleExtension on AppListStyle {
  bool get isGrid =>
      this == AppListStyle.coverOnlyGrid || this == AppListStyle.compactGrid;

  double get childAspectRatio {
    if (this == AppListStyle.compactGrid) {
      final rows = SettingsManager().compactGridTitleRows;
      final effectiveRows = rows.clamp(1, 3);
      return 120.0 / (196.3 + 18.0 * effectiveRows);
    }
    return 0.65;
  }

  static const selectable = [
    AppListStyle.comfortable,
    AppListStyle.minimalList,
    AppListStyle.coverOnlyGrid,
    AppListStyle.compactGrid,
  ];

  AppListStyle get current =>
      this == AppListStyle.compact ? AppListStyle.comfortable : this;

  AppListStyle get next =>
      selectable[(selectable.indexOf(current) + 1) % selectable.length];

  IconData get icon {
    switch (this) {
      case AppListStyle.comfortable:
        return Icons.view_day_outlined;
      case AppListStyle.compact:
        return Icons.view_headline_rounded;
      case AppListStyle.minimalList:
        return Icons.reorder_rounded;
      case AppListStyle.coverOnlyGrid:
        return Icons.grid_view_rounded;
      case AppListStyle.compactGrid:
        return Icons.apps_rounded;
    }
  }
}

enum AppThemeMode { system, light, dark }

enum AppStartPage { home, library, browse, news, profile }

enum RatingSliderStep { step1, step5, step10, step20, step25 }

enum TitleLanguage { defaultLang, native, romanized }

enum LibraryProgressType { chapters, volumes }

enum LandscapeAppBarPosition { top, bottom, left, right }
