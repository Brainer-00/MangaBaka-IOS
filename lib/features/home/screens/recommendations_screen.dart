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
  final _query = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  static const _searchDiameter = 60.0;
  static const _bottomClearance =
      _searchDiameter + FloatingSearchAction.margin * 2;
  bool _showScrollToTop = false;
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
  int _seenRows = 0;
  int? _total;
  bool _loading = false;
  bool _error = false;
  bool _incomplete = false;
  bool _cold = false;
  bool _stale = false;
  bool _hasNext = false;
  bool _previewOnly = false;

  bool get _searchActive => _focus.hasFocus || _query.text.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _auth = getIt<ProfileAuthService>()..addListener(_onContextChange);
    _settings.addListener(_onContextChange);
    _focus.addListener(_onFocusChange);
    _scroll.addListener(_onScroll);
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
    _focus.dispose();
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onFocusChange() => setState(() {});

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
      _query.clear();
      _focus.unfocus();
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
      _showScrollToTop = false;
      _page = 0;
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

  void _onScroll() {
    final show = _scroll.offset > (_showScrollToTop ? 16 : 48);
    if (show != _showScrollToTop) setState(() => _showScrollToTop = show);
    if (_scroll.position.extentAfter < 240 &&
        _hasNext &&
        !_loading &&
        !_error) {
      unawaited(_fetch());
    }
  }

  void _scrollToTop() {
    if (!_scroll.hasClients) return;
    final start = _scroll.position.minScrollExtent;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(start);
      return;
    }
    unawaited(
      _scroll.animateTo(
        start,
        duration: const Duration(milliseconds: 270),
        curve: Curves.easeOutCubic,
      ),
    );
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
    });
    try {
      // The recommendation contract advertises catalogue sort keys but also
      // describes MMR ranking. Sort explicit alternatives after traversing the
      // same filtered recommendation set, using only hydrated catalogue scores.
      for (
        var page = _page + 1;
        page <= HomeService.recommendationPageLimit;
        page++
      ) {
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
            result.hasNext && page < HomeService.recommendationPageLimit;
        final continueSorting = sort != null && hasNext && result.rawSize > 0;
        setState(() {
          if (page == 1) _items.clear();
          _page = page;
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
          _hasNext = hasNext && result.rawSize > 0;
          if (!_hasNext && (result.hasNext || _seenRows != result.count)) {
            _incomplete = true;
          }
          _loading = continueSorting;
        });
        if (!continueSorting) break;
      }
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loading = false;
        _error = true;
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
    if (!_searchActive) {
      _focus.requestFocus();
      return;
    }
    final hadQuery = _query.text.isNotEmpty;
    _query.clear();
    _focus.unfocus();
    if (hadQuery) {
      _restart();
    } else {
      setState(() {});
    }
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

  Widget _dropdown(
    String label,
    Map<String, String> choices,
    ValueChanged<String> onSelected,
  ) => PopupMenuButton<String>(
    tooltip: label,
    onSelected: onSelected,
    itemBuilder: (context) => [
      for (final choice in choices.entries)
        PopupMenuItem(value: choice.key, child: Text(choice.value)),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          const SizedBox(width: 4),
          const Icon(Icons.expand_more_rounded, size: 18),
        ],
      ),
    ),
  );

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
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          IconButton(
            tooltip: _text('filters'),
            icon: Badge(
              isLabelVisible: _filters.activeFiltersCount > 0,
              label: Text('${_filters.activeFiltersCount}'),
              child: const Icon(Icons.tune_rounded),
            ),
            onPressed: _openFilters,
          ),
          _dropdown(
            sorts[_filters.sortBy ?? '']!,
            sorts,
            (value) => _applyFilters(
              _filters.copyWithSortBy(value.isEmpty ? null : value),
            ),
          ),
          _dropdown(
            _filters.type.length == 1 && _filters.typeNot.isEmpty
                ? formats[_filters.type.single] ?? _text('filter_format')
                : _text('filter_format'),
            formats,
            (value) => _applyFilters(
              _filters.copyWith(
                type: value.isEmpty ? [] : [value],
                typeNot: [],
              ),
            ),
          ),
          _dropdown(
            _filters.contentRating.length == 1 &&
                    _filters.contentRatingNot.isEmpty
                ? ratings[_filters.contentRating.single] ??
                      _text('content_rating')
                : _text('content_rating'),
            ratings,
            (value) => _applyFilters(
              _filters.copyWith(
                contentRating: value.isEmpty ? [] : [value],
                contentRatingNot: [],
              ),
            ),
          ),
          TextButton(
            onPressed: () => _openFilters(categoriesOnly: true),
            child: Text(_text('genres_and_tags')),
          ),
        ],
      ),
    );
  }

  Widget _results() {
    if (_loading && _filters.sortBy != null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      if (_loading) return const Center(child: CircularProgressIndicator());
      final key = _error
          ? 'failed_to_load'
          : _cold
          ? 'recommendations_cold'
          : _incomplete
          ? 'recommendations_incomplete'
          : 'recommendations_empty';
      return Center(
        child: SingleChildScrollView(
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
              if (_hasNext && !_error)
                TextButton(
                  onPressed: _fetch,
                  child: Text(_text('recommendations_load_more')),
                ),
            ],
          ),
        ),
      );
    }
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients) _onScroll();
        });
        return false;
      },
      child: BrowseResultsList(
        results: _orderedItems(),
        scrollController: _scroll,
        isLoading: _loading && _page > 0,
        shouldShowRanking: false,
        heroTagPrefix: 'recommendations',
        extraBottomPadding: _bottomClearance,
        onSeriesTap: (item) {
          _focus.unfocus();
          Navigator.of(context).push(
            AppTransitions.slideUp(
              SeriesDetailScreen(
                series: item,
                heroTagPrefix: 'recommendations',
              ),
            ),
          );
        },
      ),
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
                          _results(),
                          if (_showScrollToTop &&
                              MediaQuery.viewInsetsOf(context).bottom == 0)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom:
                                  FloatingSearchAction.margin +
                                  (_searchDiameter -
                                          ScrollToTopAction.targetSize) /
                                      2,
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  const minimumWidth =
                                      2 * _searchDiameter +
                                      ScrollToTopAction.targetSize +
                                      16;
                                  if (constraints.maxWidth < minimumWidth) {
                                    return const SizedBox.shrink();
                                  }
                                  return Center(
                                    child: ScrollToTopAction(
                                      onPressed: _scrollToTop,
                                    ),
                                  );
                                },
                              ),
                            ),
                          Positioned(
                            right: 0,
                            bottom: FloatingSearchAction.margin,
                            child: FloatingSearchAction(
                              diameter: _searchDiameter,
                              active: _searchActive,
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
