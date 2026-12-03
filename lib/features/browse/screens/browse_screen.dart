import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/core/widgets/app_snack_bar.dart';
import 'package:mangabaka_app/core/widgets/mb_pull_to_refresh.dart';
import 'package:mangabaka_app/desktop/desktop_layout.dart';
import 'package:mangabaka_app/desktop/widgets/desktop_filter_panel.dart';
import 'package:mangabaka_app/desktop/widgets/desktop_list_controls.dart';
import 'package:mangabaka_app/desktop/widgets/desktop_surfaces.dart';
import 'package:mangabaka_app/features/browse/controllers/browse_controller.dart';
import 'package:mangabaka_app/features/browse/models/browse_type.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/screens/browse_results_screen.dart';
import 'package:mangabaka_app/features/browse/screens/mix_screen.dart';
import 'package:mangabaka_app/features/browse/services/camera_scan_launcher.dart';
import 'package:mangabaka_app/features/browse/utils/browse_helpers.dart';
import 'package:mangabaka_app/features/browse/widgets/browse_app_bar.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/quick_filter_pill.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/restricted_content_notice.dart';
import 'package:mangabaka_app/features/browse/widgets/results/browse_content.dart';
import 'package:mangabaka_app/features/browse/widgets/results/browse_results_list.dart';
import 'package:mangabaka_app/features/browse/widgets/search/mb_search_bar.dart';
import 'package:mangabaka_app/features/browse/widgets/search/search_filter_sheet_launcher.dart';
import 'package:mangabaka_app/features/collections/screens/collections_browse_screen.dart';
import 'package:mangabaka_app/features/home/screens/discovery_queue_screen.dart';
import 'package:mangabaka_app/features/library/widgets/library_collections_panel.dart';
import 'package:mangabaka_app/features/profile/screens/settings_screen.dart';
import 'package:mangabaka_app/features/series/models/autocomplete_series_result.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';
import 'package:mangabaka_app/features/series/widgets/series_list_skeleton.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/shared/widgets/app_shortcuts.dart';
import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';
import 'package:mangabaka_app/shared/widgets/seamless_pagination.dart';

class BrowseScreen extends StatefulWidget {
  static final browseScreenKey = GlobalKey<BrowseScreenState>();

  const BrowseScreen({super.key});

  @override
  State<BrowseScreen> createState() => BrowseScreenState();
}

enum _BrowseAction { series, publishers, staff, editions, queue, random }

class BrowseScreenState extends State<BrowseScreen> {
  late final controller = BrowseController(catalogue: true);
  final searchFocusNode = FocusNode();
  final _settings = SettingsManager();
  final _l10n = LocalizationService();
  int _section = 0;
  bool _mixOpened = false;
  String _period = 'trending_7d';
  bool _visible = true;
  bool _scanning = false;

  String _text(String key) => _l10n.translate(key);
  bool get _isSeries => controller.currentType == BrowseType.series;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = MbRefreshVisibility.isVisible(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncVisibility();
    });
  }

  void _syncVisibility() =>
      controller.setCatalogueActive(_visible && _section == 0);

  @override
  void dispose() {
    controller.dispose();
    searchFocusNode.dispose();
    super.dispose();
  }

  void _selectSection(int index) {
    if (index == _section) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _section = index;
      if (index == 1) _mixOpened = true;
    });
    _syncVisibility();
  }

  void enterSearchMode() {
    _selectSection(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _visible && _section == 0) searchFocusNode.requestFocus();
    });
  }

  void applyExternalFilters(SearchFilters filters) {
    _selectSection(0);
    controller.startSearchWithFilters(filters);
  }

  Future<void> refresh() =>
      _section == 0 ? controller.searchSeries() : Future.value();

  Future<void> handleBarcodeScan() async {
    if (_scanning) return;
    _scanning = true;
    final generation = controller.resultsGeneration;
    try {
      final isbn = await CameraScanLauncher.scan(context);
      if (isbn == null ||
          !mounted ||
          generation != controller.resultsGeneration) {
        return;
      }
      final result = await controller.resolveCatalogueBarcode(isbn);
      if (!mounted || !_visible || _section != 0) return;
      if (result.series case final series?) {
        _openSeries(series);
      } else if (result.error case final error?) {
        AppSnackBar.show(
          context,
          _text(error).replaceAll('{title}', result.title),
          isError: true,
        );
      }
    } finally {
      _scanning = false;
    }
  }

  void handleResultSelected(AutocompleteSeriesResult result) =>
      _openSeries(BrowseHelpers.convertAutocompleteToSeries(result));

  void _openSeries(Series series) => Navigator.of(
    context,
  ).push(AppTransitions.slideUp(SeriesDetailScreen(series: series)));

  void _openResults(
    String title,
    String sort, {
    String? type,
    String? staff,
    String? publisher,
  }) => Navigator.of(context).push(
    AppTransitions.slideRight(
      BrowseResultsScreen(
        sortType: title,
        sortBy: sort,
        type: type,
        staff: staff,
        publisher: publisher,
        randomSeed: sort == 'random'
            ? BrowseController.generateRandomSeed()
            : null,
      ),
    ),
  );

  void _openQueue() => Navigator.of(
    context,
  ).push(AppTransitions.slideRight(const DiscoveryQueueScreen()));

  void _chooseAction(_BrowseAction action) {
    switch (action) {
      case _BrowseAction.series:
      case _BrowseAction.publishers:
      case _BrowseAction.staff:
        controller.setType(switch (action) {
          _BrowseAction.publishers => BrowseType.publishers,
          _BrowseAction.staff => BrowseType.staff,
          _ => BrowseType.series,
        });
        enterSearchMode();
      case _BrowseAction.editions:
        CollectionsBrowseScreen.open(context);
      case _BrowseAction.queue:
        _openQueue();
      case _BrowseAction.random:
        final types = controller.currentFilters.type;
        _openResults(
          _text('random'),
          'random',
          type: types.length == 1 ? types.single : null,
        );
    }
  }

  Widget _actions() => PopupMenuButton<_BrowseAction>(
    tooltip: _text('browse_more'),
    onSelected: _chooseAction,
    itemBuilder: (_) => [
      for (final (action, key, icon) in const [
        (_BrowseAction.series, 'series', Icons.search_rounded),
        (_BrowseAction.publishers, 'publishers', Icons.business_outlined),
        (_BrowseAction.staff, 'staff', Icons.people_outline_rounded),
        (
          _BrowseAction.editions,
          'collections_and_editions',
          Icons.collections_bookmark_outlined,
        ),
        (_BrowseAction.queue, 'discovery_queue', Icons.playlist_play_rounded),
        (_BrowseAction.random, 'random', Icons.shuffle_rounded),
      ])
        if (action != _BrowseAction.series || !_isSeries)
          PopupMenuItem(
            value: action,
            child: Row(
              spacing: 10,
              children: [
                Icon(icon, size: 19),
                Flexible(child: Text(_text(key))),
              ],
            ),
          ),
    ],
  );

  void _openFilters() {
    FocusManager.instance.primaryFocus?.unfocus();
    final binding = controller.bindingGeneration;
    SearchFilterSheetLauncher.show(
      context,
      initialFilters: controller.currentFilters,
      onApply: controller.updateFilters,
      scope: (
        changes: controller,
        isCurrent: () => mounted && controller.bindingGeneration == binding,
      ),
      exclusion: (
        selected: controller.excludeRequested,
        available: controller.canExclude,
        onApply: (value) => _settings.setHideLibrarySeriesInBrowse(value),
      ),
    );
  }

  String? _quickValue(List<String> included, List<String> excluded) =>
      excluded.isNotEmpty || included.length > 1
      ? null
      : included.firstOrNull ?? '';

  Widget _quickFilters() {
    final filters = controller.currentFilters;
    final formats = {
      '': _text('any'),
      for (final type in ['manga', 'novel', 'manhwa', 'manhua', 'oel', 'other'])
        type: _text('type_$type'),
    };
    final charts = {
      'popularity_asc': _text('most_popular'),
      'popularity_desc': _text('browse_least_popular'),
      'score_desc': _text('highest_rated'),
      'score_asc': _text('browse_lowest_rated'),
      'trending': _text('trending'),
      'latest': _text('recently_added'),
    };
    final periods = {
      'trending_7d': _text('browse_trending_7d'),
      'trending_30d': _text('browse_trending_30d'),
    };
    final format = _quickValue(filters.type, filters.typeNot);
    final trending = periods.containsKey(controller.chart);
    final selectedChart = trending ? 'trending' : controller.chart;
    final custom = _text('browse_custom_filter');
    return Row(
      children: [
        IconButton.filledTonal(
          tooltip: _text('filters'),
          onPressed: _openFilters,
          icon: const Icon(Icons.tune_rounded),
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              spacing: 6,
              children: [
                QuickFilterMenu<String>(
                  label: format == ''
                      ? _text('browse_format')
                      : formats[format] ?? custom,
                  options: formats,
                  value: format,
                  active: format != '',
                  onSelected: (value) => controller.updateFilters(
                    filters.copyWith(
                      type: [if (value.isNotEmpty) value],
                      typeNot: [],
                    ),
                  ),
                ),
                QuickFilterMenu<String>(
                  label: charts[selectedChart]!,
                  value: selectedChart,
                  options: charts,
                  icons: const {
                    'popularity_asc': Icons.trending_up_rounded,
                    'popularity_desc': Icons.trending_down_rounded,
                    'score_desc': Icons.star_outline_rounded,
                    'score_asc': Icons.star_half_rounded,
                    'trending': Icons.local_fire_department_outlined,
                    'latest': Icons.auto_awesome_outlined,
                  },
                  onSelected: (value) => controller.setChart(
                    value == 'trending' ? _period : value,
                  ),
                ),
                AnimatedSize(
                  duration: AppMotion.durationOf(context, AppMotion.fast),
                  curve: AppMotion.emphasized,
                  alignment: AlignmentDirectional.centerStart,
                  child: trending
                      ? QuickFilterMenu<String>(
                          label: periods[_period]!,
                          value: _period,
                          options: periods,
                          onSelected: (value) {
                            setState(() => _period = value);
                            controller.setChart(value);
                          },
                        )
                      : const SizedBox.shrink(),
                ),
                ContentRatingQuickMenu(
                  filters: filters,
                  onSelected: controller.updateFilters,
                ),
              ],
            ),
          ),
        ),
        if (DesktopLayout.isActive(context))
          const DesktopListStyleToggle(scope: DesktopListScope.browse),
      ],
    );
  }

  Widget _catalogueResults() {
    final items = controller.seriesResults;
    final filters = controller.currentFilters;
    final blocked = blockedContentRatings(filters);
    final empty = items.isEmpty;
    final unavailable = controller.exclusionUnavailable;
    final total = controller.matchingCount;
    final scroll = controller.scrollController;
    final retry = controller.nextPage != null
        ? controller.loadMoreResults
        : refresh;
    final Widget results;
    if (empty && controller.isLoading) {
      results = SeriesListSkeleton(
        isGrid: _settings.resolvedBrowseListStyle.isGrid,
      );
    } else if (empty) {
      results = ListView(
        controller: scroll,
        children: [
          if (controller.error == null &&
              !unavailable &&
              blocked.isEmpty &&
              controller.nextPage == null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(child: Text(_text('no_results'))),
            ),
        ],
      );
    } else {
      results = BrowseResultsList(
        results: items,
        scrollController: scroll,
        isLoading: false,
        shouldShowRanking: false,
        onSeriesTap: _openSeries,
        heroTagPrefix: 'browse_catalogue',
        extraBottomPadding: ScrollToTopViewport.clearance,
      );
    }
    return Expanded(
      child: Column(
        children: [
          if (unavailable) Text(_text('browse_exclude_unavailable')),
          if (blocked.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height / 3,
              ),
              child: SingleChildScrollView(
                child: RestrictedContentNotice(filters: filters),
              ),
            ),
          if (total != null && total > 0)
            BrowseResultCount(
              total: total,
              isCapped: false,
              typeLabel: _text('series'),
            ),
          Expanded(
            child: MbPullToRefresh(
              onRefresh: refresh,
              visible: _section == 0,
              child: SeamlessPagination(
                key: ValueKey(controller.resultsGeneration),
                controller: scroll,
                ready:
                    _visible &&
                    _section == 0 &&
                    !controller.isLoading &&
                    !controller.isLoadingMore &&
                    controller.error == null,
                nextPage: controller.nextPage,
                itemCount: items.length,
                onNext: controller.loadMoreResults,
                child: ScrollToTopViewport(controller: scroll, child: results),
              ),
            ),
          ),
          if (controller.error != null)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(child: Text(_text('catalogue_search_failed'))),
                TextButton(onPressed: retry, child: Text(_text('retry'))),
              ],
            ),
        ],
      ),
    );
  }

  Widget _search() => DesktopLayout.isActive(context)
      ? Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DesktopSidePanel(
              child: DesktopFilterPanel(
                filters: controller.currentFilters,
                onChanged: controller.updateFilters,
                enabled: _isSeries,
                disabledMessage: _text('filters_series_only'),
                header: _isSeries
                    ? SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(_text('browse_exclude_library')),
                        subtitle: controller.canExclude
                            ? null
                            : Text(_text('browse_exclude_unavailable')),
                        value: controller.excludeRequested,
                        onChanged:
                            controller.canExclude || controller.excludeRequested
                            ? _settings.setHideLibrarySeriesInBrowse
                            : null,
                      )
                    : null,
              ),
            ),
            Expanded(child: _searchContent()),
          ],
        )
      : WidgetUtils.responsiveConstraint(_searchContent());

  Widget _searchContent() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Column(
      children: [
        MBSearchBar(
          controller: controller.searchController,
          focusNode: searchFocusNode,
          onChanged: controller.updateSearchQuery,
          onSubmitted: (_) => refresh(),
          onScanTap: handleBarcodeScan,
          hintKey: switch (controller.currentType) {
            BrowseType.publishers => 'search_publishers_hint',
            BrowseType.staff => 'browse_search_staff',
            _ => 'browse_search_catalogue',
          },
          onResultSelected: handleResultSelected,
          showFilterButton: false,
          suggestionsAllowed: _isSeries,
        ),
        if (_isSeries) ...[
          const SizedBox(height: 4),
          _quickFilters(),
          _catalogueResults(),
        ] else ...[
          Text(_text(controller.currentType.name)),
          BrowseContent(
            searchResults: controller.searchResults,
            browseType: controller.currentType,
            isLoading: controller.isLoading,
            isLoadingMore: false,
            scrollController: controller.scrollController,
            error: controller.error == null
                ? null
                : _text('catalogue_search_failed'),
            onRetry: refresh,
            onNavigateToDetail: _openSeries,
            onNavigateToResults: _openResults,
            onNavigateToMix: () => _selectSection(1),
            onNavigateToDiscoveryQueue: _openQueue,
            continuation: (
              generation: controller.resultsGeneration,
              next: controller.nextPage,
              ready:
                  _visible &&
                  _section == 0 &&
                  !controller.isLoading &&
                  !controller.isLoadingMore &&
                  controller.error == null,
              onNext: controller.loadMoreResults,
            ),
          ),
          if (controller.error != null && controller.searchResults.isNotEmpty)
            TextButton(
              onPressed: controller.loadMoreResults,
              child: Text(_text('retry')),
            ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller, _settings, _l10n]),
    builder: (context, _) => Actions(
      actions: {
        SearchIntent: CallbackAction<SearchIntent>(
          onInvoke: (_) {
            enterSearchMode();
            return null;
          },
        ),
        RefreshIntent: CallbackAction<RefreshIntent>(
          onInvoke: (_) {
            refresh();
            return null;
          },
        ),
      },
      child: Scaffold(
        backgroundColor: context.colors.background,
        appBar: AppBar(
          backgroundColor: context.colors.background,
          surfaceTintColor: Colors.transparent,
          foregroundColor: context.colors.text,
          automaticallyImplyLeading: false,
          centerTitle: true,
          title: Text(
            _text('browse').toUpperCase(),
            style: AppTypography.display(
              color: context.colors.text,
              fontSize: 20,
            ),
          ),
          leading: _actions(),
          actions: [
            IconButton(
              tooltip: _text('settings'),
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => SettingsScreen.show(context),
            ),
          ],
        ),
        body: Column(
          children: [
            LibrarySectionSelector(
              labels: [_text('browse_search'), _text('mix')],
              selected: _section,
              onChanged: _selectSection,
            ),
            Expanded(
              child: IndexedStack(
                index: _section,
                children: [
                  ExcludeFocus(excluding: _section != 0, child: _search()),
                  ExcludeFocus(
                    excluding: _section != 1,
                    child: _mixOpened
                        ? const MixScreen(embedded: true)
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
