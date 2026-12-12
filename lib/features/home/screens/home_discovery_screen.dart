import 'package:mangabaka_app/shared/widgets/seamless_pagination.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/design/mb_pill.dart';
import 'package:mangabaka_app/core/widgets/design/mb_screen_header.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/models/sort_options.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/filter_chips_row.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/quick_filter_pill.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/restricted_content_notice.dart';
import 'package:mangabaka_app/features/browse/widgets/results/browse_results_list.dart';
import 'package:mangabaka_app/features/browse/widgets/search/search_filter_sheet_launcher.dart';
import 'package:mangabaka_app/features/home/controllers/home_controller.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';

enum HomeDiscovery { topIn, trending, rising, newReleases }

String risingSubtitle(int days) => LocalizationService()
    .translate('rising_in_libraries_subtitle')
    .replaceAll('{days}', '$days');

class TopInHeader extends StatelessWidget {
  const TopInHeader({super.key, required this.home});

  final HomeController home;

  @override
  Widget build(BuildContext context) {
    final l10n = LocalizationService();
    final label = l10n.translate('home_top_in_refresh');
    final rotate = home.topInBusy ? null : home.rotateTopIn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MbSectionHeader(
          title: l10n.translate('home_top_in'),
          trailing: LayoutBuilder(
            builder: (context, _) {
              final showLabel =
                  MediaQuery.sizeOf(context).width >=
                  MediaQuery.textScalerOf(context).scale(340);
              return showLabel
                  ? TextButton.icon(
                      onPressed: rotate,
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(label),
                    )
                  : IconButton(
                      onPressed: rotate,
                      tooltip: label,
                      icon: const Icon(Icons.refresh_rounded),
                    );
            },
          ),
        ),
        if (home.topInFailed)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              l10n.translate('home_showing_saved_results'),
              style: TextStyle(color: context.colors.textMuted),
            ),
          ),
      ],
    );
  }
}

class HomeDiscoveryScreen extends StatefulWidget {
  const HomeDiscoveryScreen({
    super.key,
    required this.home,
    required this.discovery,
    this.category,
  }) : assert((discovery == HomeDiscovery.topIn) == (category != null));

  final HomeController home;
  final HomeDiscovery discovery;
  final TopGenre? category;

  @override
  State<HomeDiscoveryScreen> createState() => _HomeDiscoveryScreenState();
}

class _HomeDiscoveryScreenState extends State<HomeDiscoveryScreen> {
  final _scroll = ScrollController();
  final _items = <String, Series>{};
  final _settings = SettingsManager();
  final _l10n = LocalizationService();
  late final RecommendationOwner? _categoryOwner;
  late Set<String> _allowed;
  SearchFilters _filters = SearchFilters();
  late String _type;
  late int _days;
  static const _defaultReleaseSort = 'published_start_date_desc';
  String _sort = _defaultReleaseSort;

  bool get _hasFilters => switch (_kind) {
    HomeDiscovery.rising => widget.home.risingWindow != 7,
    HomeDiscovery.topIn =>
      !_filters
          .copyWithSortBy(
            _filters.sortBy == 'score_desc' ? null : _filters.sortBy,
          )
          .isEmpty,
    _ =>
      _type.isNotEmpty ||
          _days != _defaultDays ||
          _sort != _defaultReleaseSort ||
          !_filters.isEmpty,
  };

  int get _defaultDays => _kind == HomeDiscovery.trending ? 7 : 365;

  void _clearFilters() {
    if (_kind == HomeDiscovery.rising) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
      widget.home.selectRising(7);
      return;
    }
    _type = '';
    _days = _defaultDays;
    _sort = _defaultReleaseSort;
    _apply(SearchFilters());
  }

  late Map<String, String> _releaseDates;
  int _generation = 0;
  int _page = 1;
  bool _loading = false;
  bool _hasNext = true;
  bool _failed = false;

  HomeDiscovery get _kind => widget.discovery;
  bool get _authorized =>
      _kind != HomeDiscovery.topIn ||
      _categoryOwner != null && _categoryOwner == widget.home.owner;

  @override
  void initState() {
    super.initState();
    _categoryOwner = widget.home.owner;
    _type = _kind == HomeDiscovery.trending
        ? widget.home.trendingType ?? ''
        : '';
    _days = _kind == HomeDiscovery.trending ? widget.home.trendingWindow : 365;
    _releaseDates = HomeService.releaseDates(DateTime.now(), _days);
    _allowed = _filters.allowedContent(_settings.contentPreferences);
    _settings.addListener(_preferencesChanged);
    widget.home.addListener(_homeChanged);
    if (_kind != HomeDiscovery.rising && _authorized) unawaited(_fetch());
  }

  @override
  void dispose() {
    _settings.removeListener(_preferencesChanged);
    widget.home.removeListener(_homeChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _homeChanged() {
    if (!_authorized) {
      _generation++;
      _items.clear();
      _loading = false;
    }
    if (_kind == HomeDiscovery.rising || !_authorized) setState(() {});
  }

  void _preferencesChanged() {
    final next = _filters.allowedContent(_settings.contentPreferences);
    if (setEquals(_allowed, next)) return;
    if (_kind == HomeDiscovery.rising) {
      _allowed = next;
    } else {
      _restart();
    }
  }

  void _restart() {
    _generation++;
    _allowed = _filters.allowedContent(_settings.contentPreferences);
    _releaseDates = HomeService.releaseDates(DateTime.now(), _days);
    setState(() {
      _page = 1;
      _items.clear();
      _hasNext = true;
      _loading = false;
      _failed = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (_authorized) unawaited(_fetch());
  }

  Future<void> _fetch() async {
    if (_loading || !_hasNext || !_authorized || _allowed.isEmpty) return;
    final generation = _generation;
    bool current() => mounted && _authorized && generation == _generation;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final sort = switch (_kind) {
        HomeDiscovery.topIn => _filters.sortBy ?? 'score_desc',
        HomeDiscovery.trending => _days == 30 ? 'trending_30d' : 'trending_7d',
        HomeDiscovery.newReleases => _sort,
        HomeDiscovery.rising => throw StateError('Rising is a single rail'),
      };
      final response = await widget.home.service.fetchCatalogue(
        page: _page,
        sort: sort,
        filters: _filters.copyWith(
          type: [
            if (_kind == HomeDiscovery.topIn)
              ..._filters.type
            else if (_type.isNotEmpty)
              _type,
          ],
        ),
        allowedContent: _allowed,
        releaseDates: _kind == HomeDiscovery.newReleases
            ? _releaseDates
            : const {},
        category: widget.category?.tagId,
      );
      if (!current()) return;
      setState(() {
        final previousSize = _items.length;
        for (final item in response.items) {
          _items.putIfAbsent(item.id, () => item);
        }
        _page = response.nextPage ?? _page + 1;
        _hasNext =
            response.hasNext &&
            (response.items.isEmpty || _items.length > previousSize);
        _loading = false;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  String _t(String key) => _l10n.translate(key);

  String _period(int days) => days == 365
      ? _t('home_one_year')
      : _t('home_days').replaceAll('{days}', '$days');

  void _apply(SearchFilters value) {
    if (!mounted || !_authorized) return;
    _filters = value;
    _restart();
  }

  void _openFilters({bool categoriesOnly = false}) =>
      SearchFilterSheetLauncher.show(
        context,
        initialFilters: _filters,
        onApply: _apply,
        filterContext: SearchFilterContext.topIn,
        categoriesOnly: categoriesOnly,
      );

  Widget _controls() {
    final format = _kind == HomeDiscovery.topIn
        ? _filters.type.length == 1 && _filters.typeNot.isEmpty
              ? _filters.type.single
              : ''
        : _type;
    final formatActive =
        format.isNotEmpty ||
        _kind == HomeDiscovery.topIn &&
            (_filters.type.isNotEmpty || _filters.typeNot.isNotEmpty);
    final sorts = _kind == HomeDiscovery.topIn
        ? topInSortOptions(_l10n)
        : {
            'published_start_date_desc': _t('home_publication_newest'),
            'published_start_date_asc': _t('home_publication_oldest'),
            'score_desc': _t('home_score_high'),
            'score_asc': _t('home_score_low'),
            'name_asc': _t('title_asc'),
            'name_desc': _t('title_desc'),
            'chapters_desc': _t('chapters_desc'),
            'chapters_asc': _t('chapters_asc'),
          };
    final selectedSort = _kind == HomeDiscovery.topIn
        ? _filters.sortBy ?? 'score_desc'
        : _sort;
    final formats = {
      '': _t('any'),
      for (final type in filterSeriesTypes) type: _t('type_$type'),
    };
    return MbPillStrip(
      padding: const EdgeInsets.symmetric(vertical: 6),
      pills: [
        if (_kind == HomeDiscovery.topIn)
          IconButton(
            tooltip: _t('filters'),
            onPressed: _openFilters,
            icon: const Icon(Icons.tune_rounded),
          ),
        if (_kind == HomeDiscovery.rising)
          for (final days in [7, 30, 90])
            QuickFilterPill(
              label: _period(days),
              active: widget.home.risingWindow == days,
              onPressed: () {
                if (_scroll.hasClients) _scroll.jumpTo(0);
                widget.home.selectRising(days);
              },
            )
        else ...[
          QuickFilterMenu(
            label: format.isEmpty
                ? (formatActive
                      ? _t('browse_custom_filter')
                      : _t('filter_format'))
                : formats[format]!,
            value: format,
            options: formats,
            active: formatActive,
            onSelected: (type) {
              if (_kind == HomeDiscovery.topIn) {
                _apply(
                  _filters.copyWith(
                    type: type.isEmpty ? [] : [type],
                    typeNot: [],
                  ),
                );
              } else if (type != _type) {
                _type = type;
                _restart();
              }
            },
          ),
          if (_kind != HomeDiscovery.topIn)
            QuickFilterMenu(
              label: _period(_days),
              value: _days,
              options: {
                for (final days in [
                  7,
                  30,
                  if (_kind == HomeDiscovery.newReleases) ...[90, 365],
                ])
                  days: _period(days),
              },
              defaultValue: _defaultDays,
              onSelected: (days) {
                if (days == _days) return;
                _days = days;
                _restart();
              },
            ),
          if (_kind != HomeDiscovery.trending) ...[
            QuickFilterMenu(
              label: sorts[selectedSort]!,
              value: selectedSort,
              options: sorts,
              active:
                  selectedSort !=
                  (_kind == HomeDiscovery.topIn
                      ? 'score_desc'
                      : 'published_start_date_desc'),
              onSelected: (sort) {
                if (sort == selectedSort) return;
                if (_kind == HomeDiscovery.topIn) {
                  _apply(_filters.copyWithSortBy(sort));
                } else {
                  _sort = sort;
                  _restart();
                }
              },
            ),
            ContentRatingQuickMenu(filters: _filters, onSelected: _apply),
          ],
          if (_kind == HomeDiscovery.topIn)
            QuickFilterPill(
              label: _t('genres_and_tags'),
              active:
                  _filters.tag.isNotEmpty ||
                  _filters.tagNot.isNotEmpty ||
                  _filters.genre.isNotEmpty ||
                  _filters.genreNot.isNotEmpty,
              onPressed: () => _openFilters(categoriesOnly: true),
            ),
        ],
      ],
    );
  }

  Widget _grid(List<Series> items, {required bool loading}) {
    if (items.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          controller: _scroll,
          child: SizedBox(
            height: constraints.maxHeight,
            child: Center(
              child: loading
                  ? const CircularProgressIndicator()
                  : Text(
                      _t(
                        _failed ||
                                _kind == HomeDiscovery.rising &&
                                    widget.home.rising.failed
                            ? 'failed_to_load'
                            : 'no_results',
                      ),
                    ),
            ),
          ),
        ),
      );
    }
    final hero = 'home_discovery_${_kind.name}_${widget.category?.tagId ?? ''}';
    return ScrollToTopViewport(
      controller: _scroll,
      child: BrowseResultsList(
        forceGrid: true,
        results: items,
        scrollController: _scroll,
        isLoading: false,
        shouldShowRanking: false,
        heroTagPrefix: hero,
        extraBottomPadding: ScrollToTopViewport.clearance,
        onSeriesTap: (series) => Navigator.of(context).push(
          AppTransitions.detail(
            context,
            SeriesDetailScreen(series: series, heroTagPrefix: hero),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rising = _kind == HomeDiscovery.rising;
    final risingItems = rising
        ? widget.home.items(widget.home.rising)
        : const <Series>[];
    final risingFailed =
        rising && widget.home.rising.failed && !widget.home.rising.loading;
    final title = switch (_kind) {
      HomeDiscovery.topIn =>
        _authorized ? widget.category!.name : _t('home_top_in'),
      HomeDiscovery.trending => _t('trending'),
      HomeDiscovery.rising => _t('rising_in_libraries'),
      HomeDiscovery.newReleases => _t('new_releases'),
    };
    return Scaffold(
      appBar: mbScreenAppBar(title: title),
      body: SafeArea(
        child: !_authorized
            ? Center(child: Text(_t('recommendations_unavailable')))
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (rising) Text(risingSubtitle(widget.home.risingWindow)),
                    _controls(),
                    RestrictedContentNotice(filters: _filters),
                    if (risingFailed)
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (risingItems.isNotEmpty)
                            Text(_t('home_showing_saved_results')),
                          TextButton(
                            onPressed: widget.home.retryRising,
                            child: Text(_t('retry')),
                          ),
                        ],
                      ),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ClearFiltersAction(
                        active: _hasFilters,
                        onPressed: _clearFilters,
                      ),
                    ),
                    if (_kind == HomeDiscovery.topIn && !_filters.isEmpty)
                      FilterChipsRow(
                        filters: _filters,
                        onFiltersChanged: _apply,
                        horizontal: true,
                        showClear: false,
                      ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: rising
                          ? _grid(
                              risingItems,
                              loading: widget.home.rising.loading,
                            )
                          : SeamlessPagination(
                              key: ValueKey(_generation),
                              controller: _scroll,
                              ready:
                                  _hasNext &&
                                  !_loading &&
                                  !_failed &&
                                  _allowed.isNotEmpty,
                              nextPage: _page,
                              itemCount: _items.length,
                              onNext: _fetch,
                              child: allRequestedRatingsBlocked(_filters)
                                  ? ListView(controller: _scroll)
                                  : _grid(
                                      _items.values.toList(),
                                      loading: _page == 1 && _loading,
                                    ),
                            ),
                    ),
                    if (!rising && _failed)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _fetch,
                          child: Text(_t('retry')),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}
