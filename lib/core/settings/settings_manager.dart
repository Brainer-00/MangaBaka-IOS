import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/settings/setting_value.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_keys.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_presets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every user preference, and the only place they are persisted.
///
/// A process-wide singleton and a [ChangeNotifier]: widgets listen to it
/// directly rather than threading settings through constructors.
///
/// Each setting is declared once as a [SettingValue] — key, default and
/// storage type together — from which loading, saving and the test reset are
/// all derived. The public surface is unchanged: a getter and a
/// `set…` per preference.
class SettingsManager extends ChangeNotifier {
  static final SettingsManager _instance = SettingsManager._internal();
  factory SettingsManager() => _instance;
  SettingsManager._internal();

  SharedPreferences? _prefs;
  final _pendingWrites = <String, Future<void>>{};

  Future<SharedPreferences> _getPrefs() async =>
      _prefs ??= await SharedPreferences.getInstance();

  // ─── Declarations ────────────────────────────────────────────────────────

  final _themeMode = StringSetting(SettingsKeys.themeMode, 'dark');
  final _darkThemeId = StringSetting(SettingsKeys.darkThemeId, 'eirenyu');
  final _lightThemeId = StringSetting(SettingsKeys.lightThemeId, 'eirenyu');
  final _accentOverride = IntSetting(SettingsKeys.accentOverride, 0);
  final _matchLogoToAccent = BoolSetting(SettingsKeys.matchLogoToAccent, true);
  final _manualLogoColor = IntSetting(
    SettingsKeys.manualLogoColor,
    EirenYuPalette.crimsonMoon.toARGB32(),
  );
  final _discoveryStackStyle = EnumSetting(
    SettingsKeys.discoveryStackStyle,
    DiscoveryStackStyle.fanned,
    DiscoveryStackStyle.values,
  );
  final _currentListStyle = EnumSetting(
    SettingsKeys.listStylePref,
    AppListStyle.compactGrid,
    AppListStyle.values,
  );
  final _libraryListStyle = EnumSetting(
    SettingsKeys.libraryListStyle,
    AppListStyle.compactGrid,
    AppListStyle.values,
  );
  final _browseListStyle = EnumSetting(
    SettingsKeys.browseListStyle,
    AppListStyle.compactGrid,
    AppListStyle.values,
  );
  final _worksListStyle = EnumSetting(
    SettingsKeys.worksListStyle,
    AppListStyle.comfortable,
    AppListStyle.values,
  );
  final _similarListStyle = EnumSetting(
    SettingsKeys.similarListStyle,
    AppListStyle.compactGrid,
    AppListStyle.values,
  );
  final _defaultStartPage = EnumSetting(
    SettingsKeys.defaultStartPage,
    AppStartPage.home,
    AppStartPage.values,
  );
  final _ratingSliderStep = EnumSetting(
    SettingsKeys.ratingSliderStep,
    RatingSliderStep.step1,
    RatingSliderStep.values,
  );
  static const supportedTitlePriorities = [
    'en',
    '_romanized',
    '_native',
    'ja',
    'ko',
    'zh',
    'ja-latn',
    'ko-latn',
    'zh-latn',
  ];
  final _titlePriorities = StringListSetting(
    SettingsKeys.titlePriorities,
    const [],
  );
  final _defaultTitleLanguage = EnumSetting(
    SettingsKeys.defaultTitleLanguage,
    TitleLanguage.defaultLang,
    TitleLanguage.values,
  );
  final _libraryProgressType = EnumSetting(
    SettingsKeys.libraryProgressType,
    LibraryProgressType.chapters,
    LibraryProgressType.values,
  );
  final _landscapeAppBarPosition = EnumSetting(
    SettingsKeys.landscapeAppBarPosition,
    LandscapeAppBarPosition.left,
    LandscapeAppBarPosition.values,
  );

  final _separateListStyles = BoolSetting(
    SettingsKeys.separateListStyles,
    false,
  );
  final _separateGridColumnCounts = BoolSetting(
    SettingsKeys.separateGridColumnCounts,
    false,
  );
  final _hideLibrarySeriesInBrowse = BoolSetting(
    SettingsKeys.hideLibrarySeriesInBrowse,
    false,
  );
  final _hasCompletedOnboarding = BoolSetting(
    SettingsKeys.onboardingCompleted,
    false,
  );
  final _pushNotifications = BoolSetting(SettingsKeys.pushNotifications, false);
  final _autoSuggestBrowse = BoolSetting(SettingsKeys.autoSuggestBrowse, true);
  final _autoSuggestLibrary = BoolSetting(
    SettingsKeys.autoSuggestLibrary,
    false,
  );
  final _showTooltips = BoolSetting(SettingsKeys.showTooltips, true);
  final _reduceMotion = BoolSetting(SettingsKeys.reduceMotion, false);
  final _haptics = BoolSetting(SettingsKeys.haptics, true);
  final _showQuickProgress = BoolSetting(SettingsKeys.showQuickProgress, true);
  final _showLibraryProgress = BoolSetting(
    SettingsKeys.showLibraryProgress,
    true,
  );
  final _showRemainingProgress = BoolSetting(
    SettingsKeys.showRemainingProgress,
    false,
  );
  final _showLibraryTabCounts = BoolSetting(
    SettingsKeys.showLibraryTabCounts,
    true,
  );

  /// 0 means "auto": fit as many columns as the available width allows.
  final _gridColumnCount = IntSetting(SettingsKeys.gridColumnCount, 0);
  final _libraryGridColumnCount = IntSetting(
    SettingsKeys.libraryGridColumnCount,
    0,
  );
  final _browseGridColumnCount = IntSetting(
    SettingsKeys.browseGridColumnCount,
    0,
  );
  final _collectionsListColumns = IntSetting(
    SettingsKeys.collectionsGridColumns,
    0,
  );
  final _newsListColumns = IntSetting(SettingsKeys.newsListColumns, 1);
  final _compactGridTitleRows = IntSetting(
    SettingsKeys.compactGridTitleRows,
    1,
    min: 1,
    max: 99,
  );

  final _addLibraryDefaultTab = StringSetting(
    SettingsKeys.addLibraryDefaultTab,
    'plan_to_read',
  );

  final _contentPreferences = StringListSetting(
    SettingsKeys.contentPreferences,
    const ['safe', 'suggestive'],
  );
  final _blurredContentRatings = StringListSetting(
    SettingsKeys.blurredContentRatings,
    const [],
  );

  /// Every declared setting, in no particular order — the list `init` and
  /// `resetForTesting` walk. Adding a setting above and here is all it takes.
  late final List<SettingValue<Object?>> _all = [
    _themeMode,
    _darkThemeId,
    _lightThemeId,
    _accentOverride,
    _matchLogoToAccent,
    _manualLogoColor,
    _discoveryStackStyle,
    _currentListStyle,
    _libraryListStyle,
    _browseListStyle,
    _worksListStyle,
    _similarListStyle,
    _defaultStartPage,
    _ratingSliderStep,
    _defaultTitleLanguage,
    _titlePriorities,
    _libraryProgressType,
    _landscapeAppBarPosition,
    _separateListStyles,
    _separateGridColumnCounts,
    _hideLibrarySeriesInBrowse,
    _hasCompletedOnboarding,
    _pushNotifications,
    _autoSuggestBrowse,
    _autoSuggestLibrary,
    _showTooltips,
    _reduceMotion,
    _haptics,
    _showQuickProgress,
    _showLibraryProgress,
    _showRemainingProgress,
    _showLibraryTabCounts,
    _gridColumnCount,
    _libraryGridColumnCount,
    _browseGridColumnCount,
    _collectionsListColumns,
    _newsListColumns,
    _compactGridTitleRows,
    _addLibraryDefaultTab,
    _contentPreferences,
    _blurredContentRatings,
  ];

  // ─── Lifecycle ───────────────────────────────────────────────────────────

  Future<void> init() async {
    final prefs = await _getPrefs();
    for (final setting in _all) {
      setting.load(prefs);
    }
    for (final setting in [
      _libraryListStyle,
      _browseListStyle,
      _worksListStyle,
      _similarListStyle,
      _currentListStyle,
    ]) {
      if (setting.value == AppListStyle.compact) {
        setting.set(AppListStyle.comfortable);
        await setting.persist(prefs, setting.value);
      }
    }
    if (_defaultStartPage.value == AppStartPage.news) {
      _defaultStartPage.set(AppStartPage.home);
      await _defaultStartPage.persist(prefs, AppStartPage.home);
    }
    // PR #31 stored the brand accent as an enum index. Preserve valid
    // selections only when no explicit v2 override exists.
    if (!prefs.containsKey(SettingsKeys.accentOverride)) {
      final legacy = prefs.get(SettingsKeys.legacyAccentTheme);
      if (legacy == 1) _accentOverride.set(0xFF8B7CF6);
      if (legacy == 2) _accentOverride.set(0xFF4CC9FF);
    }
    notifyListeners();
  }

  @visibleForTesting
  static void resetForTesting() {
    _instance._prefs = null;
    _instance._pendingWrites.clear();
    for (final setting in _instance._all) {
      setting.reset();
    }
  }

  /// Applies [value] immediately and persists each key in selection order.
  Future<void> _apply<T>(SettingValue<T> setting, T value) async {
    final key = setting.key;
    if (!setting.set(value)) {
      await _pendingWrites[key];
      return;
    }

    // Capture the validated value and reserve its place before notifying
    // listeners, which can synchronously make another selection.
    final selected = setting.value;
    final previousWrite = _pendingWrites[key] ?? Future<void>.value();
    final write = previousWrite.then((_) async {
      try {
        if (!await setting.persist(await _getPrefs(), selected)) {
          LoggingService.logger.warning('Preference write rejected for $key');
        }
      } catch (error, stackTrace) {
        LoggingService.logger.warning(
          'Could not save preference $key',
          error,
          stackTrace,
        );
      }
    });
    _pendingWrites[key] = write;
    notifyListeners();
    await write;
    if (identical(_pendingWrites[key], write)) _pendingWrites.remove(key);
  }

  // ─── Appearance ──────────────────────────────────────────────────────────

  AppThemeMode get themeMode => AppThemeMode.values.firstWhere(
    (mode) => mode.name == _themeMode.value,
    orElse: () => AppThemeMode.dark,
  );
  Future<void> setThemeMode(AppThemeMode mode) => _apply(_themeMode, mode.name);

  String get darkThemeId => _darkThemeId.value;
  Future<void> setDarkThemeId(String id) => _apply(_darkThemeId, id);
  String get lightThemeId => _lightThemeId.value;
  Future<void> setLightThemeId(String id) => _apply(_lightThemeId, id);

  int? get accentOverride => _opaqueAccent(_accentOverride.value);
  Future<void> setAccentOverride(int? argb) =>
      _apply(_accentOverride, _opaqueAccent(argb ?? 0) ?? 0);

  static int? _opaqueAccent(int argb) =>
      argb >= 0xFF000000 && argb <= 0xFFFFFFFF ? argb : null;

  bool get matchLogoToAccent => _matchLogoToAccent.value;
  Future<void> setMatchLogoToAccent(bool match) =>
      _apply(_matchLogoToAccent, match);

  int get manualLogoColor => _validatedLogoColor(_manualLogoColor.value);
  Future<void> setManualLogoColor(int argb) =>
      _apply(_manualLogoColor, _validatedLogoColor(argb));

  int _validatedLogoColor(int argb) =>
      ThemePresets.accentSwatches.any((color) => color.toARGB32() == argb)
      ? argb
      : _manualLogoColor.defaultValue;

  // ─── List styles ─────────────────────────────────────────────────────────

  DiscoveryStackStyle get discoveryStackStyle => _discoveryStackStyle.value;
  Future<void> setDiscoveryStackStyle(DiscoveryStackStyle style) =>
      _apply(_discoveryStackStyle, style);

  AppListStyle get currentListStyle => _currentListStyle.value;
  Future<void> setListStyle(AppListStyle style) =>
      _apply(_currentListStyle, style.current);

  AppListStyle get libraryListStyle => _libraryListStyle.value;
  Future<void> setLibraryListStyle(AppListStyle style) =>
      _apply(_libraryListStyle, style.current);

  AppListStyle get browseListStyle => _browseListStyle.value;
  Future<void> setBrowseListStyle(AppListStyle style) =>
      _apply(_browseListStyle, style.current);

  AppListStyle get worksListStyle => _worksListStyle.value;
  Future<void> setWorksListStyle(AppListStyle style) =>
      _apply(_worksListStyle, style.current);

  AppListStyle get similarListStyle => _similarListStyle.value;
  Future<void> setSimilarListStyle(AppListStyle style) =>
      _apply(_similarListStyle, style.current);

  bool get separateListStyles => _separateListStyles.value;
  Future<void> setSeparateListStyles(bool value) =>
      _apply(_separateListStyles, value);

  /// The style the Library list actually uses, resolving the shared-versus-
  /// separate switch so callers do not each re-derive it.
  AppListStyle get resolvedLibraryListStyle =>
      separateListStyles ? libraryListStyle : currentListStyle;

  /// The style the Browse list actually uses.
  AppListStyle get resolvedBrowseListStyle =>
      separateListStyles ? browseListStyle : currentListStyle;

  // ─── Grid columns ────────────────────────────────────────────────────────

  bool get separateGridColumnCounts => _separateGridColumnCounts.value;
  Future<void> setSeparateGridColumnCounts(bool value) =>
      _apply(_separateGridColumnCounts, value);

  int get gridColumnCount => _gridColumnCount.value;
  Future<void> setGridColumnCount(int value) => _apply(_gridColumnCount, value);

  int get libraryGridColumnCount => _libraryGridColumnCount.value;
  Future<void> setLibraryGridColumnCount(int value) =>
      _apply(_libraryGridColumnCount, value);

  int get browseGridColumnCount => _browseGridColumnCount.value;
  Future<void> setBrowseGridColumnCount(int value) =>
      _apply(_browseGridColumnCount, value);

  /// The column count the Library grid actually uses.
  int get resolvedLibraryGridColumnCount =>
      separateGridColumnCounts ? libraryGridColumnCount : gridColumnCount;

  /// The column count the Browse grid actually uses.
  int get resolvedBrowseGridColumnCount =>
      separateGridColumnCounts ? browseGridColumnCount : gridColumnCount;

  int get collectionsListColumns => _collectionsListColumns.value;
  Future<void> setCollectionsListColumns(int value) =>
      _apply(_collectionsListColumns, value);

  int get newsListColumns => _newsListColumns.value;
  Future<void> setNewsListColumns(int columns) =>
      _apply(_newsListColumns, columns);

  int get compactGridTitleRows => _compactGridTitleRows.value;
  Future<void> setCompactGridTitleRows(int value) =>
      _apply(_compactGridTitleRows, value);

  // ─── Content ─────────────────────────────────────────────────────────────

  List<String> get contentPreferences => _contentPreferences.value;
  Future<void> setContentPreferences(List<String> prefsList) =>
      _apply(_contentPreferences, prefsList);

  List<String> get blurredContentRatings => _blurredContentRatings.value;
  Future<void> setBlurredContentRatings(List<String> ratings) =>
      _apply(_blurredContentRatings, ratings);

  bool get hideLibrarySeriesInBrowse => _hideLibrarySeriesInBrowse.value;
  Future<void> setHideLibrarySeriesInBrowse(bool value) =>
      _apply(_hideLibrarySeriesInBrowse, value);

  // ─── Progress ────────────────────────────────────────────────────────────

  bool get reduceMotion => _reduceMotion.value;
  Future<void> setReduceMotion(bool value) => _apply(_reduceMotion, value);
  bool get haptics => _haptics.value;
  Future<void> setHaptics(bool value) => _apply(_haptics, value);

  bool get showQuickProgress => _showQuickProgress.value;
  Future<void> setShowQuickProgress(bool value) =>
      _apply(_showQuickProgress, value);

  bool get showLibraryProgress => _showLibraryProgress.value;
  Future<void> setShowLibraryProgress(bool value) =>
      _apply(_showLibraryProgress, value);

  LibraryProgressType get libraryProgressType => _libraryProgressType.value;
  Future<void> setLibraryProgressType(LibraryProgressType type) =>
      _apply(_libraryProgressType, type);

  bool get showRemainingProgress => _showRemainingProgress.value;
  Future<void> setShowRemainingProgress(bool value) =>
      _apply(_showRemainingProgress, value);

  bool get showLibraryTabCounts => _showLibraryTabCounts.value;
  Future<void> setShowLibraryTabCounts(bool value) =>
      _apply(_showLibraryTabCounts, value);

  RatingSliderStep get ratingSliderStep => _ratingSliderStep.value;
  Future<void> setRatingSliderStep(RatingSliderStep step) =>
      _apply(_ratingSliderStep, step);

  String get addLibraryDefaultTab => _addLibraryDefaultTab.value;
  Future<void> setAddLibraryDefaultTab(String tabKey) =>
      _apply(_addLibraryDefaultTab, tabKey);

  // ─── App ─────────────────────────────────────────────────────────────────

  bool get hasCompletedOnboarding => _hasCompletedOnboarding.value;
  Future<void> setHasCompletedOnboarding(bool value) =>
      _apply(_hasCompletedOnboarding, value);

  AppStartPage get defaultStartPage => _defaultStartPage.value;
  Future<void> setDefaultStartPage(AppStartPage page) => _apply(
    _defaultStartPage,
    page == AppStartPage.news ? AppStartPage.home : page,
  );

  TitleLanguage get defaultTitleLanguage => _defaultTitleLanguage.value;
  Future<void> setDefaultTitleLanguage(TitleLanguage lang) async {
    await _apply(_titlePriorities, const <String>[]);
    await _apply(_defaultTitleLanguage, lang);
  }

  List<String> get titlePriorities {
    final chosen = _titlePriorities.value
        .where(supportedTitlePriorities.contains)
        .toSet();
    if (chosen.isNotEmpty) return List<String>.unmodifiable(chosen);
    return switch (defaultTitleLanguage) {
      TitleLanguage.defaultLang => const ['en', '_romanized', '_native'],
      TitleLanguage.native => const ['_native', 'en', '_romanized'],
      TitleLanguage.romanized => const ['_romanized', 'en', '_native'],
    };
  }

  bool get hasCustomTitlePriorities => _titlePriorities.value.isNotEmpty;

  Future<void> setTitlePriorities(List<String> priorities) {
    final valid = priorities.where(supportedTitlePriorities.contains).toSet();
    if (valid.isEmpty) return Future.value();
    return _apply(_titlePriorities, List<String>.unmodifiable(valid));
  }

  LandscapeAppBarPosition get landscapeAppBarPosition =>
      _landscapeAppBarPosition.value;
  Future<void> setLandscapeAppBarPosition(LandscapeAppBarPosition position) =>
      _apply(_landscapeAppBarPosition, position);

  bool get pushNotifications => _pushNotifications.value;
  Future<void> setPushNotifications(bool value) =>
      _apply(_pushNotifications, value);

  bool get autoSuggestBrowse => _autoSuggestBrowse.value;
  Future<void> setAutoSuggestBrowse(bool value) =>
      _apply(_autoSuggestBrowse, value);

  bool get autoSuggestLibrary => _autoSuggestLibrary.value;
  Future<void> setAutoSuggestLibrary(bool value) =>
      _apply(_autoSuggestLibrary, value);

  bool get showTooltips => _showTooltips.value;
  Future<void> setShowTooltips(bool value) => _apply(_showTooltips, value);
}
