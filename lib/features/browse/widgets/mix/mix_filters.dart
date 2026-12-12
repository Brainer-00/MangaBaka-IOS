import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/browse/controllers/mix_controller.dart';
import 'package:mangabaka_app/features/browse/models/mix_result.dart';
import 'package:mangabaka_app/features/browse/models/sort_options.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/quick_filter_pill.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/restricted_content_notice.dart';
import 'package:mangabaka_app/features/browse/widgets/search/search_filter_sheet_launcher.dart';

class MixFilters extends StatelessWidget {
  const MixFilters({super.key, required this.controller});

  final MixController controller;

  @override
  Widget build(BuildContext context) {
    final text = LocalizationService().translate;
    final filters = controller.filters;
    final account = controller.accountRevision;
    final options = {
      '': text('any'),
      for (final type in filterSeriesTypes) type: text('type_$type'),
    };
    final format = filters.typeNot.isEmpty && filters.type.length <= 1
        ? filters.type.firstOrNull ?? ''
        : null;
    final sorts = {
      MixSort.bestMatch: text('mix_sort_best_match'),
      MixSort.mostPopular: text('mix_sort_most_popular'),
      MixSort.leastPopular: text('mix_sort_least_popular'),
      MixSort.highestRated: text('mix_sort_highest_rated'),
      MixSort.lowestRated: text('mix_sort_lowest_rated'),
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () => SearchFilterSheetLauncher.show(
                    context,
                    initialFilters: filters,
                    onApply: controller.setFilters,
                    filterContext: SearchFilterContext.mix,
                    scope: (
                      changes: controller,
                      isCurrent: () => account == controller.accountRevision,
                    ),
                  ),
                  icon: const Icon(Icons.tune_rounded),
                  label: Text(text('filters')),
                ),
                QuickFilterMenu<String>(
                  label: format == ''
                      ? text('browse_format')
                      : options[format] ?? text('browse_custom_filter'),
                  options: options,
                  value: format,
                  defaultValue: '',
                  onSelected: (value) => controller.setFilters(
                    filters.copyWith(
                      type: [if (value.isNotEmpty) value],
                      typeNot: [],
                    ),
                  ),
                ),
                QuickFilterMenu<MixSort>(
                  label: sorts[controller.sort]!,
                  options: sorts,
                  value: controller.sort,
                  defaultValue: MixSort.bestMatch,
                  onSelected: controller.setSort,
                ),
                ContentRatingQuickMenu(
                  filters: filters,
                  onSelected: (next) async {
                    bool isCurrent() =>
                        context.mounted &&
                        !controller.isDisposed &&
                        ModalRoute.isCurrentOf(context) != false &&
                        account == controller.accountRevision &&
                        identical(controller.filters, filters);

                    if (isCurrent() &&
                        await confirmRestrictedContent(
                          context,
                          next,
                          isCurrent: isCurrent,
                        ) &&
                        isCurrent()) {
                      controller.setFilters(next);
                    }
                  },
                ),
                if (controller.hasFilters)
                  ClearFiltersAction(
                    active: true,
                    onPressed: controller.clearFilters,
                  ),
              ],
            ),
          ),
          RestrictedContentNotice(filters: filters),
        ],
      ),
    );
  }
}
