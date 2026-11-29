import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/filter_list_dialog.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/widgets/design/detailed_editor_field.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/chapter_volume_filter_dialog.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/published_filter_dialog.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/publisher_filter_dialog.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/profile/widgets/settings/settings_components.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/search_filter_dialogs.dart';

class SearchFilterDetailsSection extends StatelessWidget {
  final SearchFilters filters;
  final ValueChanged<SearchFilters> onFiltersChanged;
  final LocalizationService l10n;
  final bool catalogueFilters;

  const SearchFilterDetailsSection({
    super.key,
    required this.filters,
    required this.onFiltersChanged,
    required this.l10n,
    this.catalogueFilters = true,
  });

  @override
  Widget build(BuildContext context) {
    final startLower =
        int.tryParse(filters.publishedStartLower?.split('-').first ?? '') ??
        filters.publishedYearLower;
    final startUpper =
        int.tryParse(filters.publishedStartUpper?.split('-').first ?? '') ??
        filters.publishedYearUpper;
    final bounds = [1950, DateTime.now().year + 1, ?startLower, ?startUpper]
      ..sort();
    final minYear = bounds.first;
    final maxYear = bounds.last;
    final lower = startLower ?? minYear;
    final upper = startUpper ?? maxYear;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSectionHeader(title: l10n.translate('details')),
        SettingsGroup(
          children: [
            SettingsItem(
              icon: Icons.verified_user_outlined,
              title: l10n.translate('licensed_status'),
              subtitle: filters.isLicensed == null
                  ? l10n.translate('any')
                  : (filters.isLicensed == true
                        ? l10n.translate('yes')
                        : l10n.translate('no')),
              isFirst: true,
              onTap: () => SearchFilterDialogs.showLicensedStatusDialog(
                context: context,
                l10n: l10n,
                currentFilters: filters,
                onStatusSelected: (val) =>
                    onFiltersChanged(filters.copyWithIsLicensed(val)),
              ),
            ),
            const SettingsDivider(indent: 54, endIndent: 14),
            SettingsItem(
              icon: Icons.live_tv_outlined,
              title: l10n.translate('has_anime'),
              subtitle: filters.hasAnime == null
                  ? l10n.translate('any')
                  : (filters.hasAnime == true
                        ? l10n.translate('yes')
                        : l10n.translate('no')),
              onTap: () => SearchFilterDialogs.showHasAnimeDialog(
                context: context,
                l10n: l10n,
                currentFilters: filters,
                onStatusSelected: (val) =>
                    onFiltersChanged(filters.copyWithHasAnime(val)),
              ),
            ),
            const SettingsDivider(indent: 54, endIndent: 14),
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          l10n.translate('rating_range').toUpperCase(),
                          style: AppTypography.display(
                            color: context.colors.text,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      Flexible(
                        child: Text(
                          '${filters.ratingLower.toInt()} - ${filters.ratingUpper.toInt()}',
                          textAlign: TextAlign.end,
                          style: AppTypography.display(
                            color: context.colors.accentForeground,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                  RangeSlider(
                    values: RangeValues(
                      filters.ratingLower,
                      filters.ratingUpper,
                    ),
                    min: 0,
                    max: 100,
                    divisions: 20,
                    activeColor: context.colors.accent,
                    inactiveColor: context.colors.border,
                    onChanged: (values) => onFiltersChanged(
                      filters.copyWith(
                        ratingLower: values.start,
                        ratingUpper: values.end,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (!catalogueFilters) ...[
              const SettingsDivider(indent: 54, endIndent: 14),
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            l10n.translate('publication_year').toUpperCase(),
                            style: AppTypography.display(
                              color: context.colors.text,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        Flexible(
                          child: Text(
                            '${filters.publishedYearLower ?? l10n.translate('any')} - ${filters.publishedYearUpper ?? l10n.translate('any')}',
                            textAlign: TextAlign.end,
                            style: AppTypography.display(
                              color: context.colors.accentForeground,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                    RangeSlider(
                      values: RangeValues(
                        (lower <= upper ? lower : upper).toDouble(),
                        upper.toDouble(),
                      ),
                      min: minYear.toDouble(),
                      max: maxYear.toDouble(),
                      divisions: maxYear - minYear,
                      activeColor: context.colors.accent,
                      inactiveColor: context.colors.border,
                      onChanged: (values) => onFiltersChanged(
                        filters.copyWith(
                          publishedYearLower: values.start.toInt() == lower
                              ? filters.publishedYearLower
                              : values.start.toInt() == minYear
                              ? null
                              : values.start.toInt(),
                          publishedYearUpper: values.end.toInt() == upper
                              ? filters.publishedYearUpper
                              : values.end.toInt() == maxYear
                              ? null
                              : values.end.toInt(),
                          publishedStartLower: values.start.toInt() == lower
                              ? filters.publishedStartLower
                              : null,
                          publishedStartUpper: values.end.toInt() == upper
                              ? filters.publishedStartUpper
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (catalogueFilters) ..._catalogueItems(context),
          ],
        ),
      ],
    );
  }

  List<Widget> _catalogueItems(BuildContext context) {
    const languages =
        'af am ar az be bg bn bs ca ce cs cv cy da de el en eo es es-la et eu fa fi fr ga gl gu ha he hi hr hu hy id ig is it ja jv ka kk km kn ko ku la lb lo lt lv mk ml mn mr ms mt my ne nl no pa pl pt pt-br ro ru si sk sl sq sr sv sw ta te th tl tg tr uk ur uz vi yo lg mi sn so st ts tn xh zu zh zh-Hans zh-Hant zh-Hans-CN zh-Hant-TW zh-Hant-HK yue-Hant-HK';
    final languageCodes = languages.split(' ');
    String summary(Iterable<String> values) =>
        values.isEmpty ? l10n.translate('any') : values.join(', ');
    return [
      const SettingsDivider(indent: 54, endIndent: 14),
      SettingsItem(
        icon: Icons.translate_rounded,
        title: l10n.translate('filter_available_language'),
        subtitle: _languageSummary(filters.availableLanguage),
        onTap: () => _languages(
          context,
          'filter_available_language',
          languageCodes,
          filters.availableLanguage,
          (value) =>
              onFiltersChanged(filters.copyWith(availableLanguage: value)),
        ),
      ),
      const SettingsDivider(indent: 54, endIndent: 14),
      SettingsItem(
        icon: Icons.language_rounded,
        title: l10n.translate('filter_original_language'),
        subtitle: _languageSummary(filters.originalLanguage),
        onTap: () => _languages(
          context,
          'filter_original_language',
          languageCodes,
          filters.originalLanguage,
          (value) =>
              onFiltersChanged(filters.copyWith(originalLanguage: value)),
        ),
      ),
      const SettingsDivider(indent: 54, endIndent: 14),
      SettingsItem(
        icon: Icons.shield_outlined,
        title: l10n.translate('content_rating'),
        subtitle:
            filters.contentRating.isEmpty && filters.contentRatingNot.isEmpty
            ? l10n.translate('any')
            : '${filters.contentRating.length} ${l10n.translate('included')}, ${filters.contentRatingNot.length} ${l10n.translate('excluded')}',
        onTap: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          builder: (_) => FilterListDialog(
            title: l10n.translate('content_rating'),
            items: [
              for (final value in ContentRatingFilter.all)
                {'id': value, 'name': l10n.translate('content_rating_$value')},
            ],
            idKey: 'id',
            nameKey: 'name',
            initialIncludes: filters.contentRating,
            initialExcludes: filters.contentRatingNot,
            showSearch: false,
            onApply: (included, excluded) => onFiltersChanged(
              filters.copyWith(
                contentRating: List.of(included),
                contentRatingNot: List.of(excluded),
              ),
            ),
          ),
        ),
      ),
      const SettingsDivider(indent: 54, endIndent: 14),
      SettingsItem(
        icon: Icons.business_outlined,
        title: l10n.translate('filter_publisher_name'),
        subtitle: summary([
          ...filters.publisher,
          ...filters.publisherSelections.values,
        ]),
        onTap: () =>
            _openEditor(context, PublisherFilterDialog(filters: filters)),
      ),
      const SettingsDivider(indent: 54, endIndent: 14),
      SettingsItem(
        icon: Icons.person_outline_rounded,
        title: l10n.translate('filter_staff_name'),
        subtitle: summary(filters.staff),
        onTap: () => _editStaff(context),
      ),
      const SettingsDivider(indent: 54, endIndent: 14),
      SettingsItem(
        icon: Icons.calendar_today_outlined,
        title: l10n.translate('filter_published'),
        subtitle: _publishedSummary(),
        onTap: () =>
            _openEditor(context, PublishedFilterDialog(filters: filters)),
      ),
      const SettingsDivider(indent: 54, endIndent: 14),
      SettingsItem(
        icon: Icons.menu_book_outlined,
        title: l10n.translate('filter_chapters_volumes'),
        subtitle: _numberSummary(),
        isLast: true,
        onTap: () =>
            _openEditor(context, ChapterVolumeFilterDialog(filters: filters)),
      ),
    ];
  }

  Future<void> _openEditor(BuildContext context, Widget editor) async {
    final result = await showDialog<SearchFilters>(
      context: context,
      builder: (_) => editor,
    );
    if (context.mounted && result != null) onFiltersChanged(result);
  }

  String _publishedSummary() {
    final any = l10n.translate('any');
    final start =
        filters.publishedStartLower ?? filters.publishedYearLower?.toString();
    final startEnd =
        filters.publishedStartUpper ?? filters.publishedYearUpper?.toString();
    final finish = filters.publishedEndLower;
    final finishEnd = filters.publishedEndUpper;
    final values = [
      if (start != null || startEnd != null)
        '${l10n.translate('filter_started_publishing')} ${start ?? any} – ${startEnd ?? any}',
      if (finish != null || finishEnd != null)
        '${l10n.translate('filter_finished_publishing')} ${finish ?? any} – ${finishEnd ?? any}',
    ];
    return values.isEmpty ? any : values.join(' · ');
  }

  String _languageSummary(List<String> codes) => codes.isEmpty
      ? l10n.translate('any')
      : codes.map((code) => filterLanguageLabel(l10n, code)).join(', ');

  String _numberSummary() {
    String range(num? min, num? max) =>
        '${min ?? l10n.translate('any')} – ${max ?? l10n.translate('any')}';
    final values = [
      if (filters.chaptersLower != null || filters.chaptersUpper != null)
        '${l10n.translate('filter_chapter_bounds')} ${range(filters.chaptersLower, filters.chaptersUpper)}',
      if (filters.volumesLower != null || filters.volumesUpper != null)
        '${l10n.translate('filter_volume_bounds')} ${range(filters.volumesLower, filters.volumesUpper)}',
    ];
    return values.isEmpty ? l10n.translate('any') : values.join(' · ');
  }

  Future<void> _languages(
    BuildContext context,
    String title,
    List<String> codes,
    List<String> initial,
    ValueChanged<List<String>> apply,
  ) async {
    final selected = initial.toSet();
    final available = {...codes, ...initial}.toList(growable: false);
    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(l10n.translate(title)),
          content: SizedBox(
            width: 320,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: available.length,
              itemBuilder: (context, index) {
                final code = available[index];
                return CheckboxListTile(
                  value: selected.contains(code),
                  title: Text(filterLanguageLabel(l10n, code)),
                  onChanged: selected.length >= 25 && !selected.contains(code)
                      ? null
                      : (value) => setState(
                          () => value == true
                              ? selected.add(code)
                              : selected.remove(code),
                        ),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.translate('cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, selected.toList()),
              child: Text(l10n.translate('apply')),
            ),
          ],
        ),
      ),
    );
    if (result != null && context.mounted) apply(result);
  }

  Future<void> _editStaff(BuildContext context) async {
    var draft = filters.staff.firstOrNull ?? '';
    final label = l10n.translate('filter_staff_name');
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        scrollable: true,
        contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        content: DetailedEditorField(
          label: label,
          child: TextFormField(
            initialValue: draft,
            decoration: detailedEditorDecoration(context),
            onChanged: (value) => draft = value,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.translate('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, draft.trim()),
            child: Text(l10n.translate('apply')),
          ),
        ],
      ),
    );
    if (context.mounted && result != null) {
      onFiltersChanged(
        filters.copyWith(staff: [if (result.isNotEmpty) result]),
      );
    }
  }
}

String filterLanguageLabel(LocalizationService l10n, String code) {
  final key = 'filter_language_$code';
  final label = l10n.translate(key);
  return label == key || label.isEmpty || label.runes.contains(0xfffd)
      ? code
      : label;
}
