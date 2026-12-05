import 'package:mangabaka_app/core/widgets/design/mb_badge.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/models/sort_options.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';

import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/search_filter_details_section.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/search_filter_categories_section.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/search_filter_type_status_section.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/search_filter_sort_section.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/restricted_content_notice.dart';

class SearchFilterBottomSheet extends StatefulWidget {
  final SearchFilters initialFilters;
  final ValueChanged<SearchFilters> onApply;
  final bool isDialog;
  final bool showLibrarySorts;
  final SearchFilterContext filterContext;
  final bool categoriesOnly;
  final ({List<Map<String, dynamic>> genres, List<Map<String, dynamic>> tags})?
  localCategories;
  final ({Listenable changes, bool Function() isCurrent})? scope;
  final ({bool selected, bool available, ValueChanged<bool> onApply})?
  exclusion;

  const SearchFilterBottomSheet({
    super.key,
    required this.initialFilters,
    required this.onApply,
    this.isDialog = false,
    this.showLibrarySorts = false,
    this.filterContext = SearchFilterContext.browse,
    this.categoriesOnly = false,
    this.localCategories,
    this.scope,
    this.exclusion,
  });

  @override
  State<SearchFilterBottomSheet> createState() =>
      _SearchFilterBottomSheetState();
}

class _SearchFilterBottomSheetState extends State<SearchFilterBottomSheet> {
  late SearchFilters _filters;
  late final SeriesSearchService _searchService;
  late bool _excludeLibrary = widget.exclusion?.selected ?? false;
  bool _applying = false;
  bool get _mix => widget.filterContext == SearchFilterContext.mix;

  final List<String> _types = filterSeriesTypes;
  final List<String> _statuses = filterPublicationStatuses;

  Map<String, String> _getSortOptions(LocalizationService l10n) =>
      widget.filterContext == SearchFilterContext.topIn
      ? topInSortOptions(l10n)
      : widget.filterContext == SearchFilterContext.recommendations
      ? recommendationSortOptions(l10n)
      : searchSortOptions(
          l10n,
          library:
              widget.showLibrarySorts ||
              widget.filterContext == SearchFilterContext.library,
        );

  List<Map<String, dynamic>> _genres = [];
  List<Map<String, dynamic>> _tags = [];
  bool _isLoadingMetadata = true;

  @override
  void initState() {
    super.initState();
    _filters = widget.initialFilters;
    if (widget.localCategories case final local?) {
      _genres = local.genres;
      _tags = local.tags;
      _isLoadingMetadata = false;
      return;
    }
    _searchService = getIt<SeriesSearchService>();
    _loadMetadata();
  }

  Future<void> _loadMetadata() async {
    try {
      final results = await Future.wait([
        _searchService.getGenres(),
        _searchService.getTags(),
      ]);
      if (mounted) {
        setState(() {
          _genres = results[0];
          _tags = results[1];
          _isLoadingMetadata = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingMetadata = false);
      }
    }
  }

  Future<void> _apply() async {
    if (_applying) return;
    final original = widget.initialFilters;
    final next = _filters;
    final previousBlocked = blockedContentRatings(original);
    final newlyBlocked = blockedContentRatings(
      next,
    ).difference(previousBlocked);
    if (!widget.categoriesOnly && newlyBlocked.isNotEmpty) {
      setState(() => _applying = true);
      final accepted = await confirmRestrictedContent(
        context,
        next,
        isCurrent: widget.scope?.isCurrent,
      );
      if (!mounted) return;
      setState(() => _applying = false);
      if (!accepted || !identical(next, _filters)) return;
    }
    if (widget.scope?.isCurrent() == false) return;
    widget.onApply(next);
    widget.exclusion?.onApply(_excludeLibrary);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: LocalizationService(),
      builder: (context, _) {
        final l10n = LocalizationService();
        final sortOptions = _getSortOptions(l10n);

        return Container(
          height: widget.isDialog
              ? null
              : MediaQuery.of(context).size.height * 0.9,
          decoration: BoxDecoration(
            color: widget.isDialog
                ? context.colors.surface
                : context.colors.background,
            borderRadius: widget.isDialog
                ? BorderRadius.circular(24)
                : const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.isDialog) ...[
                const SizedBox(height: 12),
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: context.colors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 16, 16),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final resetButton = TextButton(
                      onPressed: () => setState(() {
                        _filters = widget.categoriesOnly
                            ? _filters.copyWith(
                                genre: [],
                                genreNot: [],
                                tag: [],
                                tagNot: [],
                                tagMode: 'and',
                              )
                            : SearchFilters();
                        _excludeLibrary = false;
                      }),
                      style: TextButton.styleFrom(
                        foregroundColor: MbPalette.ensureContrast(
                          context.colors.textMuted,
                          widget.isDialog
                              ? context.colors.surface
                              : context.colors.background,
                          minimum: 4.5,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                      ),
                      child: Text(l10n.translate('reset').toUpperCase()),
                    );
                    final title = Wrap(
                      spacing: 8,
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          l10n
                              .translate(
                                widget.categoriesOnly
                                    ? 'genres_and_tags'
                                    : 'filters',
                              )
                              .toUpperCase(),
                          style: AppTypography.display(
                            color: context.colors.text,
                            fontSize: 18,
                          ),
                        ),
                        // Keep the active-filter count beside the title.
                        if (_filters.activeFiltersCount > 0) ...[
                          MbBadge.accent(
                            label: '${_filters.activeFiltersCount}',
                          ),
                        ],
                      ],
                    );
                    final cancelButton = TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(l10n.translate('cancel')),
                    );
                    final applyButton = MbTappable(
                      pressedScale: 0.95,
                      onTap: _applying ? null : _apply,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: context.colors.accent,
                          borderRadius: BorderRadius.circular(
                            AppConstants.pillRadius,
                          ),
                        ),
                        child: Text(
                          l10n.translate('apply').toUpperCase(),
                          style: AppTypography.display(
                            color: context.colors.onAccent,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    );

                    if (constraints.maxWidth <
                        MediaQuery.textScalerOf(context).scale(510)) {
                      return Column(
                        children: [
                          title,
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: OverflowBar(
                              alignment: MainAxisAlignment.spaceBetween,
                              overflowSpacing: 4,
                              children: [
                                resetButton,
                                cancelButton,
                                applyButton,
                              ],
                            ),
                          ),
                        ],
                      );
                    }
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        resetButton,
                        Flexible(child: title),
                        cancelButton,
                        applyButton,
                      ],
                    );
                  },
                ),
              ),
              Flexible(
                child: _isLoadingMetadata
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : ListView(
                        shrinkWrap: widget.isDialog,
                        padding: EdgeInsets.only(
                          left: 20,
                          right: 20,
                          top: 8,
                          bottom: 40,
                        ),
                        children: [
                          if (!_mix &&
                              !widget.categoriesOnly &&
                              widget.exclusion == null)
                            SearchFilterSortSection(
                              filters: _filters,
                              onFiltersChanged: (newFilters) =>
                                  setState(() => _filters = newFilters),
                              l10n: l10n,
                              sortOptions: sortOptions,
                            ),
                          const SizedBox(height: 8),
                          SearchFilterCategoriesSection(
                            filters: _filters,
                            onFiltersChanged: (newFilters) =>
                                setState(() => _filters = newFilters),
                            l10n: l10n,
                            genres: _genres,
                            tags: _tags,
                            scope: widget.scope,
                          ),
                          const SizedBox(height: 8),
                          if (!widget.categoriesOnly)
                            SearchFilterTypeStatusSection(
                              filters: _filters,
                              onFiltersChanged: (newFilters) =>
                                  setState(() => _filters = newFilters),
                              l10n: l10n,
                              types: _types,
                              statuses: _statuses,
                            ),
                          const SizedBox(height: 8),
                          if (!widget.categoriesOnly)
                            SearchFilterDetailsSection(
                              filters: _filters,
                              onFiltersChanged: (newFilters) =>
                                  setState(() => _filters = newFilters),
                              l10n: l10n,
                              catalogueFilters:
                                  !widget.showLibrarySorts &&
                                  widget.filterContext !=
                                      SearchFilterContext.library,
                            ),
                          if (widget.exclusion case final exclusion?)
                            Material(
                              type: MaterialType.transparency,
                              child: SwitchListTile(
                                secondary: const Icon(
                                  Icons.library_books_outlined,
                                ),
                                title: Text(
                                  l10n.translate('browse_exclude_library'),
                                ),
                                subtitle: exclusion.available
                                    ? null
                                    : Text(
                                        l10n.translate(
                                          'browse_exclude_unavailable',
                                        ),
                                      ),
                                value: _excludeLibrary,
                                onChanged:
                                    exclusion.available || _excludeLibrary
                                    ? (value) => setState(
                                        () => _excludeLibrary = value,
                                      )
                                    : null,
                              ),
                            ),
                          const SizedBox(height: 32),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
