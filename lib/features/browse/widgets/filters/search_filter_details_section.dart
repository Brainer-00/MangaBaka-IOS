import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/filter_list_dialog.dart';
import 'package:flutter/material.dart';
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
            const SettingsDivider(),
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
            const SettingsDivider(),
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        l10n.translate('rating_range').toUpperCase(),
                        style: AppTypography.display(
                          color: context.colors.text,
                          fontSize: 14,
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
            const SettingsDivider(),
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        l10n.translate('publication_year').toUpperCase(),
                        style: AppTypography.display(
                          color: context.colors.text,
                          fontSize: 14,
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
    SettingsItem input(
      String key,
      IconData icon,
      String? first,
      String? last,
      void Function(String?, String?) apply, {
      bool range = false,
      String? hint,
    }) => SettingsItem(
      icon: icon,
      title: l10n.translate(key),
      subtitle: [first, last].whereType<String>().join(' – '),
      onTap: () =>
          _edit(context, key, first, last, apply, range: range, hint: hint),
    );
    return [
      const SettingsDivider(),
      SettingsItem(
        icon: Icons.translate_rounded,
        title: l10n.translate('filter_available_language'),
        subtitle: filters.availableLanguage.join(', '),
        onTap: () => _languages(
          context,
          'filter_available_language',
          languageCodes,
          filters.availableLanguage,
          (value) =>
              onFiltersChanged(filters.copyWith(availableLanguage: value)),
        ),
      ),
      const SettingsDivider(),
      SettingsItem(
        icon: Icons.language_rounded,
        title: l10n.translate('filter_original_language'),
        subtitle: filters.originalLanguage.join(', '),
        onTap: () => _languages(
          context,
          'filter_original_language',
          languageCodes,
          filters.originalLanguage,
          (value) =>
              onFiltersChanged(filters.copyWith(originalLanguage: value)),
        ),
      ),
      const SettingsDivider(),
      SettingsItem(
        icon: Icons.shield_outlined,
        title: l10n.translate('content_rating'),
        subtitle:
            (filters.contentRating.length + filters.contentRatingNot.length)
                .toString(),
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
      const SettingsDivider(),
      input(
        'filter_publisher_name',
        Icons.business_outlined,
        filters.publisher.firstOrNull,
        null,
        (value, _) => onFiltersChanged(filters.copyWith(publisher: [?value])),
      ),
      const SettingsDivider(),
      input(
        'filter_staff_name',
        Icons.person_outline,
        filters.staff.firstOrNull,
        null,
        (value, _) => onFiltersChanged(filters.copyWith(staff: [?value])),
      ),
      const SettingsDivider(),
      input(
        'filter_started_publishing',
        Icons.event_outlined,
        filters.publishedStartLower ?? filters.publishedYearLower?.toString(),
        filters.publishedStartUpper ?? filters.publishedYearUpper?.toString(),
        (first, last) => onFiltersChanged(
          filters.copyWith(
            publishedYearLower: null,
            publishedYearUpper: null,
            publishedStartLower: first,
            publishedStartUpper: last,
          ),
        ),
        range: true,
        hint: 'YYYY-MM-DD',
      ),
      const SettingsDivider(),
      input(
        'filter_finished_publishing',
        Icons.event_available_outlined,
        filters.publishedEndLower,
        filters.publishedEndUpper,
        (first, last) => onFiltersChanged(
          filters.copyWith(publishedEndLower: first, publishedEndUpper: last),
        ),
        range: true,
        hint: 'YYYY-MM-DD',
      ),
      const SettingsDivider(),
      input(
        'filter_chapter_bounds',
        Icons.menu_book_outlined,
        filters.chaptersLower?.toString(),
        filters.chaptersUpper?.toString(),
        (first, last) => onFiltersChanged(
          filters.copyWith(
            chaptersLower: num.tryParse(first ?? ''),
            chaptersUpper: num.tryParse(last ?? ''),
          ),
        ),
        range: true,
      ),
      const SettingsDivider(),
      input(
        'filter_volume_bounds',
        Icons.book_outlined,
        filters.volumesLower?.toString(),
        filters.volumesUpper?.toString(),
        (first, last) => onFiltersChanged(
          filters.copyWith(
            volumesLower: num.tryParse(first ?? ''),
            volumesUpper: num.tryParse(last ?? ''),
          ),
        ),
        range: true,
      ),
    ];
  }

  Future<void> _languages(
    BuildContext context,
    String title,
    List<String> codes,
    List<String> initial,
    ValueChanged<List<String>> apply,
  ) async {
    final selected = initial.toSet();
    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(l10n.translate(title)),
          content: SizedBox(
            width: 320,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: codes.length,
              itemBuilder: (context, index) {
                final code = codes[index];
                return CheckboxListTile(
                  value: selected.contains(code),
                  title: Text(
                    l10n.translate('filter_language_$code') ==
                            'filter_language_$code'
                        ? code
                        : l10n.translate('filter_language_$code'),
                  ),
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

  Future<void> _edit(
    BuildContext context,
    String key,
    String? first,
    String? last,
    void Function(String?, String?) apply, {
    required bool range,
    String? hint,
  }) async {
    var lower = first ?? '';
    var upper = last ?? '';
    final form = GlobalKey<FormState>();
    String? validate(String? input) {
      final value = input?.trim() ?? '';
      if (value.isEmpty || !range) return null;
      if (hint == null &&
          RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(value) &&
          num.tryParse(value)?.isFinite == true) {
        return null;
      }
      if (hint != null && _parseDate(value) != null) return null;
      return l10n.translate('filter_invalid_bound');
    }

    final result = await showDialog<(String?, String?)>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.translate(key)),
        scrollable: true,
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: lower,
                decoration: InputDecoration(
                  labelText: l10n.translate(range ? 'filter_minimum' : key),
                  hintText: hint,
                ),
                keyboardType: range && hint == null
                    ? const TextInputType.numberWithOptions(decimal: true)
                    : TextInputType.text,
                onChanged: (value) => lower = value,
                validator: validate,
              ),
              if (range)
                TextFormField(
                  initialValue: upper,
                  decoration: InputDecoration(
                    labelText: l10n.translate('filter_maximum'),
                    hintText: hint,
                  ),
                  keyboardType: hint == null
                      ? const TextInputType.numberWithOptions(decimal: true)
                      : TextInputType.datetime,
                  onChanged: (value) => upper = value,
                  validator: (value) {
                    final error = validate(value);
                    if (error != null) return error;
                    if (lower.trim().isEmpty || upper.trim().isEmpty) {
                      return null;
                    }
                    final reversed = hint == null
                        ? (num.tryParse(lower.trim()) ?? 0) >
                              (num.tryParse(upper.trim()) ?? 0)
                        : (_parseDate(lower.trim())?.isAfter(
                                _parseDate(upper.trim(), upper: true) ??
                                    DateTime(2263),
                              ) ??
                              false);
                    return reversed
                        ? l10n.translate('filter_reversed_bounds')
                        : null;
                  },
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.translate('cancel')),
          ),
          TextButton(
            onPressed: () {
              if (form.currentState?.validate() != true) return;
              Navigator.pop(context, (
                lower.trim().isEmpty ? null : lower.trim(),
                upper.trim().isEmpty ? null : upper.trim(),
              ));
            },
            child: Text(l10n.translate('apply')),
          ),
        ],
      ),
    );
    if (result != null && context.mounted) apply(result.$1, result.$2);
  }

  static DateTime? _parseDate(String value, {bool upper = false}) {
    if (!RegExp(r'^\d{4}(-\d{2}){0,2}$').hasMatch(value)) return null;
    final parts = value.split('-').map(int.parse).toList();
    final year = parts.first;
    if (year < 1679 || year > 2262) return null;
    final month = parts.length >= 2 ? parts[1] : (upper ? 12 : 1);
    if (month < 1 || month > 12) return null;
    final lastDay = DateTime(year, month + 1, 0).day;
    final day = parts.length == 3 ? parts[2] : (upper ? lastDay : 1);
    return day >= 1 && day <= lastDay ? DateTime(year, month, day) : null;
  }
}
