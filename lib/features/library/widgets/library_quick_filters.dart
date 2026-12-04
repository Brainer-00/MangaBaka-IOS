import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/models/sort_options.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/filter_chips_row.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/quick_filter_pill.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/restricted_content_notice.dart';
import 'package:mangabaka_app/features/browse/widgets/search/search_filter_sheet_launcher.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';

class LibraryQuickFilters extends StatelessWidget {
  const LibraryQuickFilters({
    super.key,
    required this.filters,
    required this.entries,
    required this.onChanged,
    required this.isCurrent,
    required this.auth,
    this.padding = 16,
  });

  final SearchFilters filters;
  final List<LibraryEntry> entries;
  final ValueChanged<SearchFilters> onChanged;
  final bool Function() isCurrent;
  final ProfileAuthService auth;
  final double padding;

  void _openCategories(BuildContext context, Set<String> allowed) {
    final authorization = auth.libraryAuthorizationGeneration;
    bool current() =>
        isCurrent() &&
        authorization == auth.libraryAuthorizationGeneration &&
        setEquals(
          allowed,
          ContentRatingFilter.allowed(SettingsManager().contentPreferences),
        );
    final genres = <String, String>{};
    final tags = <String, String>{};
    for (final entry in entries) {
      if (!allowed.contains(entry.series.contentRating)) continue;
      for (final genre in entry.series.genres) {
        if (genre.trim().isNotEmpty) genres[genre.toLowerCase()] = genre;
      }
      for (final tag in entry.series.tags) {
        if (tag.trim().isNotEmpty) tags[tag.toLowerCase()] = tag;
      }
    }
    for (final genre in [...filters.genre, ...filters.genreNot]) {
      genres.putIfAbsent(genre.toLowerCase(), () => genre);
    }
    for (final tag in [...filters.tag, ...filters.tagNot]) {
      tags.putIfAbsent(tag.toLowerCase(), () => tag);
    }
    List<Map<String, dynamic>> choices(
      Map<String, String> values,
      String key,
      String name,
    ) {
      final sorted = values.keys.toList()..sort();
      return [
        for (final value in sorted) {key: value, name: values[value]},
      ];
    }

    SearchFilterSheetLauncher.show(
      context,
      initialFilters: filters,
      filterContext: SearchFilterContext.library,
      categoriesOnly: true,
      localCategories: (
        genres: choices(genres, 'value', 'label'),
        tags: choices(tags, 'id', 'name'),
      ),
      scope: (
        changes: Listenable.merge([auth, SettingsManager()]),
        isCurrent: current,
      ),
      onApply: (value) {
        if (current()) onChanged(value);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final localization = LocalizationService();
    final t = localization.translate;
    final allowed = ContentRatingFilter.allowed(
      SettingsManager().contentPreferences,
    );
    final sorts = searchSortOptions(localization, library: true);
    final sort = filters.sortBy ?? 'updated_at';
    final format = filters.type.length == 1 && filters.typeNot.isEmpty
        ? filters.type.single
        : filters.type.isEmpty && filters.typeNot.isEmpty
        ? ''
        : null;
    final hasCategories =
        filters.genre.isNotEmpty ||
        filters.genreNot.isNotEmpty ||
        filters.tag.isNotEmpty ||
        filters.tagNot.isNotEmpty;
    final legacy = filters.copyWith(
      sortBy: null,
      type: [],
      typeNot: [],
      contentRating: [],
      contentRatingNot: [],
      genre: [],
      genreNot: [],
      tag: [],
      tagNot: [],
      tagMode: 'and',
    );
    void apply(SearchFilters value) {
      if (isCurrent()) onChanged(value);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: padding),
          child: Row(
            spacing: 8,
            children: [
              QuickFilterMenu(
                label: sorts[sort] ?? t('sort_by'),
                value: sort,
                options: sorts,
                defaultValue: 'updated_at',
                onSelected: (value) => apply(
                  filters.copyWithSortBy(value == 'updated_at' ? null : value),
                ),
              ),
              ContentRatingQuickMenu(filters: filters, onSelected: apply),
              QuickFilterMenu(
                label: format == null
                    ? t('browse_custom_filter')
                    : format.isEmpty
                    ? t('library_filter_format')
                    : t('type_$format'),
                value: format,
                defaultValue: '',
                options: {
                  '': t('any'),
                  for (final value in filterSeriesTypes)
                    value: t('type_$value'),
                },
                onSelected: (value) => apply(
                  filters.copyWith(
                    type: value.isEmpty ? [] : [value],
                    typeNot: [],
                  ),
                ),
              ),
              QuickFilterPill(
                label: t('genres_and_tags'),
                active: hasCategories,
                onPressed: () => _openCategories(context, allowed),
              ),
            ],
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: padding),
            child: ClearFiltersAction(
              active: !filters
                  .copyWithSortBy(sort == 'updated_at' ? null : sort)
                  .isEmpty,
              onPressed: () => apply(SearchFilters()),
            ),
          ),
        ),
        if (!legacy.isEmpty)
          FilterChipsRow(
            filters: filters,
            onFiltersChanged: apply,
            horizontal: true,
            showClear: false,
          ),
      ],
    );
  }
}
