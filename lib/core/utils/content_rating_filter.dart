import 'package:mangabaka_app/core/settings/settings_manager.dart';

/// Turns the user's content-rating preference into request parameters.
///
/// [SettingsManager.contentPreferences] is an *allow-list*: the ratings the
/// user opted into. Most endpoints take that directly as `content_rating`.
/// Mix and hidden-gems also accept `not_content_rating`, the deny-list, which
/// says what the user has chosen *not* to see — so a rating the API adds later
/// is left to the server's default rather than silently ruled in or out by an
/// allow-list that predates it.
abstract final class ContentRatingFilter {
  /// Every rating, least to most explicit.
  static const List<String> all = [
    'safe',
    'suggestive',
    'erotica',
    'pornographic',
  ];

  /// Intersects the page's include/exclude lists with the global policy.
  static Set<String> allowed(
    Iterable<String> global, {
    Iterable<String> included = const [],
    Iterable<String> excluded = const [],
  }) {
    final globalChoices = global.where((value) => value.isNotEmpty).toSet();
    return {
      for (final value in all)
        if ((globalChoices.isEmpty || globalChoices.contains(value)) &&
            (included.isEmpty || included.contains(value)) &&
            !excluded.contains(value))
          value,
    };
  }

  /// The ratings the user has not opted into. Empty when no preference has
  /// been recorded (which permits everything) or when every rating is allowed.
  static List<String> excluded(Iterable<String> allowed) {
    final allow = allowed.where((r) => r.isNotEmpty).toSet();
    if (allow.isEmpty) return const [];
    return [
      for (final rating in all)
        if (!allow.contains(rating)) rating,
    ];
  }

  static Set<String> blockedExplicit(
    Iterable<String> global, {
    required Iterable<String> included,
    Iterable<String> excluded = const [],
  }) {
    final permitted = allowed(global);
    return {
      for (final rating in all)
        if (included.contains(rating) &&
            !excluded.contains(rating) &&
            !permitted.contains(rating))
          rating,
    };
  }

  /// [excluded] for the current preference.
  static List<String> excludedByPreference() =>
      excluded(SettingsManager().contentPreferences);
}
