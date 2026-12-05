import 'package:mangabaka_app/core/localization/localization_service.dart';

/// The series types and publication statuses the filters offer, in display
/// order. Shared by the phone filter sheet and the desktop filter panel.
const List<String> filterSeriesTypes = [
  'manga',
  'manhwa',
  'manhua',
  'novel',
  'oel',
  'other',
];

const List<String> filterPublicationStatuses = [
  'releasing',
  'upcoming',
  'completed',
  'hiatus',
  'cancelled',
  'unknown',
];

/// Sort keys and their labels, in menu order.
///
/// [library] swaps the network-only popularity sorts for the library-only
/// unread-count ones: the library is sorted locally, where popularity is not
/// known but progress is.
Map<String, String> searchSortOptions(
  LocalizationService l10n, {
  bool library = false,
}) {
  return {
    if (library) ...{
      'updated_at': l10n.translate('library_sort_recently_updated'),
      'created_at': l10n.translate('library_sort_recently_added'),
    },
    'name_asc': l10n.translate('title_asc'),
    'name_desc': l10n.translate('title_desc'),
    if (!library) ...{
      'popularity_asc': l10n.translate('popularity_asc'),
      'popularity_desc': l10n.translate('popularity_desc'),
    },
    'score_desc': l10n.translate('rating_desc'),
    'score_asc': l10n.translate('rating_asc'),
    'chapters_desc': l10n.translate('chapters_desc'),
    'chapters_asc': l10n.translate('chapters_asc'),
    if (library) ...{
      'unread_desc': l10n.translate('unread_desc'),
      'unread_asc': l10n.translate('unread_asc'),
    },
    'random': l10n.translate('random_sort'),
  };
}

enum SearchFilterContext { browse, library, recommendations, topIn, mix }

Map<String, String> topInSortOptions(LocalizationService l10n) => {
  ...searchSortOptions(l10n)
    ..remove('name_asc')
    ..remove('name_desc')
    ..remove('random'),
  'score_desc': l10n.translate('home_score_high'),
  'score_asc': l10n.translate('home_score_low'),
};

Map<String, String> recommendationSortOptions(LocalizationService l10n) => {
  '': l10n.translate('recommendations_sort_default'),
  'name_asc': l10n.translate('title_asc'),
  'name_desc': l10n.translate('title_desc'),
  'score_desc': l10n.translate('recommendations_rating_desc'),
  'score_asc': l10n.translate('recommendations_rating_asc'),
};
