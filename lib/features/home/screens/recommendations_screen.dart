import 'package:mangabaka_app/shared/widgets/seamless_pagination.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/design/mb_screen_header.dart';
import 'package:mangabaka_app/desktop/desktop_layout.dart';
import 'package:mangabaka_app/desktop/widgets/desktop_list_controls.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/models/sort_options.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/filter_chips_row.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/quick_filter_pill.dart';
import 'package:mangabaka_app/core/widgets/design/mb_pill.dart';
import 'package:mangabaka_app/features/browse/widgets/results/browse_results_list.dart';
import 'package:mangabaka_app/features/browse/widgets/search/search_filter_sheet_launcher.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/shared/widgets/floating_search_action.dart';
import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';

class RecommendationsScreen extends StatefulWidget {
  const RecommendationsScreen({
    super.key,
    required this.service,
    this.preview = const [],
    this.previewOwner,
  });

  final HomeService service;
  final List<Series> preview;
  final RecommendationOwner? previewOwner;

  @override
  State<RecommendationsScreen> createState() => _RecommendationsScreenState();
}

class _RecommendationsScreenState extends State<RecommendationsScreen> {
  final _search = FloatingSearchController();
  TextEditingController get _query => _search.query;
  FocusNode get _focus => _search.focus;
  final _scroll = ScrollController();
  static const _searchDiameter = 60.0;
  static const _bottomClearance =
      _searchDiameter + FloatingSearchAction.margin * 2;
  final _settings = SettingsManager();
  final _l10n = LocalizationService();
  late final ProfileAuthService _auth;
  SearchFilters _filters = SearchFilters();
  final _items = <String, Series>{};
  RecommendationOwner? _owner;
  late Set<String> _allowed;
  Timer? _debounce;
  int _generation = 0;
  int _page = 0;
  int? _nextPage;
  bool _sortingInitially = false;
  int _seenRows = 0;
  int? _total;
  bool _loading = false;
  bool _error = false;
  bool _incomplete = false;
  bool _cold = false;
  bool _stale = false;
  bool _hasNext = false;
  bool _previewOnly = false;

  @override
  void initState() {
    super.initState();
    _auth = getIt<ProfileAuthService>()..addListener(_onContextChange);
    _settings.addListener(_onContextChange);
    _search.addListener(_onSearchChange);
    _owner = widget.service.recommendationOwner;
    _allowed = _filters.allowedContent(_settings.contentPreferences);
    if (_owner != null) {
      if (_owner == widget.previewOwner) {
        _items.addEntries(
          widget.preview
              .where((series) => _allowed.contains(series.contentRating))
              .map((series) => MapEntry(series.id, series)),
        );
      }
      _previewOnly = _items.isNotEmpty;
      unawaited(_fetch());
    }
  }

  @override
  void dispose() {
    _auth.removeListener(_onContextChange);
    _settings.removeListener(_onContextChange);
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSearchChange() => setState(() {});

  void _onContextChange() {
    final owner = widget.service.recommendationOwner;
    if (owner == null && _owner == null) {
      setState(() {});
      return;
    }
    final allowed = _filters.allowedContent(_settings.contentPreferences);
    if (owner == _owner &&
        allowed.length == _allowed.length &&
        allowed.containsAll(_allowed)) {
      return;
    }
    if (owner != _owner) {
      _search.close();
      _filters = SearchFilters();
    }
    _owner = owner;
    _restart();
  }

  void _applyFilters(SearchFilters filters) {
    if (!mounted) return;
    _filters = filters;
    _restart();
  }

  void _restart({bool debounce = false, bool refresh = false}) {
    _debounce?.cancel();
    _generation++;
    _allowed = _filters.allowedContent(_settings.contentPreferences);
    setState(() {
      _items.clear();
      _page = 0;
      _nextPage = null;
      _sortingInitially = false;
      _seenRows = 0;
      _total = null;
      _loading = _owner != null;
      _error = false;
      _incomplete = false;
      _cold = false;
      _stale = false;
      _hasNext = false;
      _previewOnly = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (_owner == null) return;
    if (debounce) {
      _debounce = Timer(const Duration(milliseconds: 325), () => _fetch());
    } else {
      unawaited(_fetch(refresh: refresh));
    }
  }

  Future<void> _fetch({bool refresh = false}) async {
    final owner = _owner;
    final generation = _generation;
    final sort = _filters.sortBy;
    final query = _query.text.trim();
    final filters = _filters.copyWithSortBy(null);
    if (owner == null || _page >= HomeService.recommendationPageLimit) return;
    bool current() =>
        mounted &&
        generation == _generation &&
        owner == widget.service.recommendationOwner;
    setState(() {
      _loading = true;
      _error = false;
      _sortingInitially = _page == 0 && sort != null;
    });
    try {
      // The recommendation contract advertises catalogue sort keys but also
      // describes MMR ranking. Sort explicit alternatives after traversing the
      // same filtered recommendation set, using only hydrated catalogue scores.
      var page = _nextPage ?? _page + 1;
      while (page <= HomeService.recommendationPageLimit) {
        final result = await widget.service.fetchRecommendations(
          query: query,
          filters: filters,
          page: page,
          refresh: refresh,
          isCurrent: current,
        );
        if (!current()) return;
        if (result == null) {
          throw const FormatException('No recommendation response');
        }
        final hasNext =
            result.hasNext &&
            (result.nextPage ?? page + 1) <=
                HomeService.recommendationPageLimit;
        final addsItems =
            page == 1 ||
            result.items.isEmpty ||
            result.items.any((item) => !_items.containsKey(item.id));
        final continueSorting =
            sort != null && hasNext && result.rawSize > 0 && addsItems;
        setState(() {
          if (page == 1) _items.clear();
          _page = page;
          _nextPage = result.nextPage;
          _previewOnly = false;
          _seenRows += result.rawSize;
          _incomplete =
              _incomplete ||
              result.incomplete ||
              (_total != null && _total != result.count) ||
              (result.hasNext && result.rawSize == 0);
          _total = result.count;
          _cold = result.coldStart;
          _stale = result.profileStale;
          for (final item in result.items) {
            if (_items.containsKey(item.id)) _incomplete = true;
            if (_allowed.contains(item.contentRating)) {
              _items.putIfAbsent(item.id, () => item);
            } else {
              _incomplete = true;
            }
          }
          _hasNext = hasNext && result.rawSize > 0 && addsItems;
          if (!_hasNext && (result.hasNext || _seenRows != result.count)) {
            _incomplete = true;
          }
          _loading = continueSorting;
          if (!continueSorting) _sortingInitially = false;
        });
        if (!continueSorting) break;
        page = _nextPage ?? page + 1;
      }
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loading = false;
        _error = true;
        _sortingInitially = false;
      });
    }
  }

  List<Series> _orderedItems() {
    final items = _items.values.toList(growable: false);
    final sort = _filters.sortBy;
    if (sort == null) return items;
    final byRating = sort.startsWith('score_');
    final direction = sort.endsWith('_desc') ? -1 : 1;
    final positions = {for (var i = 0; i < items.length; i++) items[i].id: i};
    final ratings = {
      if (byRating)
        for (final item in items) item.id: double.tryParse(item.rating),
    };
    final titles = {
      if (!byRating)
        for (final item in items)
          item.id: item
              .getDisplayTitle(_settings.defaultTitleLanguage)
              .toLowerCase(),
    };
    items.sort((a, b) {
      int comparison;
      if (byRating) {
        final left = ratings[a.id];
        final right = ratings[b.id];
        if (left == null) {
          comparison = right == null ? 0 : 1;
        } else if (right == null) {
          comparison = -1;
        } else {
          comparison = left.compareTo(right) * direction;
        }
      } else {
        comparison = titles[a.id]!.compareTo(titles[b.id]!) * direction;
      }
      return comparison == 0
          ? positions[a.id]!.compareTo(positions[b.id]!)
          : comparison;
    });
    return items;
  }

  void _toggleSearch() {
    if (_search.toggle()) _restart();
  }

  void _openFilters({bool categoriesOnly = false}) {
    final owner = _owner;
    SearchFilterSheetLauncher.show(
      context,
      initialFilters: _filters,
      onApply: (filters) {
        if (mounted && owner == _owner) _applyFilters(filters);
      },
      filterContext: SearchFilterContext.recommendations,
      categoriesOnly: categoriesOnly,
    );
  }

  String _text(String key) => _l10n.translate(key);

  Widget _quickFilters() {
    final sorts = recommendationSortOptions(_l10n);
    final formats = {
      '': _text('any'),
      for (final type in filterSeriesTypes) type: _text('type_$type'),
    };
    final ratings = {
      '': _text('any'),
      for (final rating in SearchFilters().allowedContent(
        _settings.contentPreferences,
      ))
        rating: _text('content_rating_$rating'),
    };
    final format = _filters.type.length == 1 && _filters.typeNot.isEmpty
        ? _filters.type.single
        : '';
    final rating =
        _filters.contentRating.length == 1 && _filters.contentRatingNot.isEmpty
        ? _filters.contentRating.single
        : '';
    return MbPillStrip(
      padding: const EdgeInsets.symmetric(vertical: 6),
      pills: [
        IconButton(
          tooltip: _text('filters'),
          icon: Badge(
            isLabelVisible: _filters.activeFiltersCount > 0,
            label: Text('${_filters.activeFiltersCount}'),
            child: const Icon(Icons.tune_rounded),
          ),
          onPressed: _openFilters,
        ),
        QuickFilterMenu(
          label: sorts[_filters.sortBy ?? '']!,
          value: _filters.sortBy ?? '',
          options: sorts,
          active: _filters.sortBy != null,
          onSelected: (value) => _applyFilters(
            _filters.copyWithSortBy(value.isEmpty ? null : value),
          ),
        ),
        QuickFilterMenu(
          label: format.isEmpty ? _text('filter_format') : formats[format]!,
          value: format,
          options: formats,
          active: _filters.type.isNotEmpty || _filters.typeNot.isNotEmpty,
          onSelected: (value) => _applyFilters(
            _filters.copyWith(type: value.isEmpty ? [] : [value], typeNot: []),
          ),
        ),
        QuickFilterMenu(
          label: rating.isEmpty
              ? _text('content_rating')
              : ratings[rating] ?? _text('content_rating'),
          value: ratings.containsKey(rating) ? rating : '',
          options: ratings,
          active:
              _filters.contentRating.isNotEmpty ||
              _filters.contentRatingNot.isNotEmpty,
          onSelected: (value) => _applyFilters(
            _filters.copyWith(
              contentRating: value.isEmpty ? [] : [value],
              contentRatingNot: [],
            ),
          ),
        ),
        QuickFilterPill(
          label: _text('genres_and_tags'),
          active:
              _filters.genre.isNotEmpty ||
              _filters.genreNot.isNotEmpty ||
              _filters.tag.isNotEmpty ||
              _filters.tagNot.isNotEmpty,
          onPressed: () => _openFilters(categoriesOnly: true),
        ),
      ],
    );
  }

  Widget _results() {
    if (_sortingInitially) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      if (_loading && _page == 0) {
        return const Center(child: CircularProgressIndicator());
      }
      final key = _error
          ? 'failed_to_load'
          : _cold
          ? 'recommendations_cold'
          : _incomplete
          ? 'recommendations_incomplete'
          : 'recommendations_empty';
      return Center(
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.only(bottom: _bottomClearance),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_text(key), textAlign: TextAlign.center),
              if (_error || _incomplete || _cold)
                TextButton(
                  onPressed: () => _restart(refresh: true),
                  child: Text(_text('retry')),
                ),
            ],
          ),
        ),
      );
    }
    return BrowseResultsList(
      results: _orderedItems(),
      scrollController: _scroll,
      isLoading: false,
      shouldShowRanking: false,
      heroTagPrefix: 'recommendations',
      extraBottomPadding: _bottomClearance,
      onSeriesTap: (item) {
        _focus.unfocus();
        Navigator.of(context).push(
          AppTransitions.slideUp(
            SeriesDetailScreen(series: item, heroTagPrefix: 'recommendations'),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final desktop = DesktopLayout.isActive(context);
    return Scaffold(
      appBar: mbScreenAppBar(
        title: _text('recommendations_for_you'),
        fontSize: 17,
        actions: [
          if (desktop)
            const DesktopListStyleToggle(scope: DesktopListScope.browse),
        ],
      ),
      body: SafeArea(
        child: _owner == null
            ? Center(
                child: Text(
                  _text(
                    _auth.isLoggedIn
                        ? 'recommendations_unavailable'
                        : 'recommendations_signed_out',
                  ),
                  textAlign: TextAlign.center,
                ),
              )
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_search.visible)
                      TextField(
                        controller: _query,
                        focusNode: _focus,
                        textInputAction: TextInputAction.search,
                        onChanged: (_) => _restart(debounce: true),
                        onSubmitted: (_) {
                          if (_debounce?.isActive ?? false) _restart();
                        },
                        decoration: InputDecoration(
                          hintText: _text('recommendations_search_hint'),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          filled: true,
                          fillColor: context.colors.surfaceRaised,
                          isDense: true,
                        ),
                      ),
                    _quickFilters(),
                    if (!_filters.isEmpty &&
                        MediaQuery.viewInsetsOf(context).bottom == 0)
                      FilterChipsRow(
                        filters: _filters,
                        onFiltersChanged: _applyFilters,
                        horizontal: true,
                      ),
                    if (_total != null || _previewOnly)
                      Text(
                        _previewOnly
                            ? _text(
                                _error
                                    ? 'recommendations_preview_offline'
                                    : 'recommendations_loading',
                              )
                            : _text(
                                _incomplete
                                    ? 'recommendations_available_count'
                                    : 'recommendations_title_count',
                              ).replaceAll(
                                '{count}',
                                '${_incomplete ? _items.length : _total}',
                              ),
                        style: AppTypography.sans(
                          color: context.colors.textMuted,
                          fontSize: 13,
                        ),
                      ),
                    if (_items.isNotEmpty && (_error || _incomplete || _stale))
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            _text(
                              _error
                                  ? 'failed_to_load'
                                  : _incomplete
                                  ? 'recommendations_incomplete'
                                  : 'recommendations_stale',
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              if (_error && _page > 0) {
                                unawaited(_fetch(refresh: true));
                              } else {
                                _restart(refresh: true);
                              }
                            },
                            child: Text(_text('retry')),
                          ),
                        ],
                      ),
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ScrollToTopViewport(
                            controller: _scroll,
                            bottom:
                                FloatingSearchAction.margin +
                                (_searchDiameter -
                                        ScrollToTopAction.targetSize) /
                                    2,
                            minimumWidth:
                                2 * _searchDiameter +
                                ScrollToTopAction.targetSize +
                                16,
                            child: NotificationListener<ScrollNotification>(
                              onNotification: _search.handleResultsScroll,
                              child: SeamlessPagination(
                                key: ValueKey(_generation),
                                controller: _scroll,
                                ready: _hasNext && !_loading && !_error,
                                nextPage: _nextPage ?? _page + 1,
                                itemCount: _items.length,
                                onNext: _fetch,
                                child: _results(),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 0,
                            bottom: FloatingSearchAction.margin,
                            child: FloatingSearchAction(
                              diameter: _searchDiameter,
                              active: _search.visible,
                              onPressed: _toggleSearch,
                            ),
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
}
