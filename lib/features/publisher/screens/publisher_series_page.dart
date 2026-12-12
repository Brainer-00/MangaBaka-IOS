part of 'publisher_screens.dart';

class PublisherSeriesPage extends StatefulWidget {
  const PublisherSeriesPage({
    super.key,
    required this.publisherId,
    required this.shelf,
    required this.service,
  });

  final int publisherId;
  final PublisherShelf shelf;
  final PublisherDiscoveryService service;

  @override
  State<PublisherSeriesPage> createState() => _PublisherSeriesPageState();
}

class _PublisherSeriesPageState extends State<PublisherSeriesPage> {
  final _settings = SettingsManager();
  final _scroll = ScrollController();
  final _results = _PublisherResults<Series>();
  late final int _id;
  late final PublisherShelf _shelf;
  late Set<String> _ratings;
  var _filters = SearchFilters();

  @override
  void initState() {
    super.initState();
    _id = widget.publisherId;
    _shelf = widget.shelf;
    _ratings = _filters.allowedContent(_settings.contentPreferences);
    _settings.addListener(_preferencesChanged);
    unawaited(_fetch());
  }

  void _preferencesChanged() {
    final ratings = _filters.allowedContent(_settings.contentPreferences);
    if (setEquals(_ratings, ratings)) return;
    _ratings = ratings;
    _restart();
  }

  void _restart() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _results.restart(_fetch);
  }

  void _apply(SearchFilters filters) {
    if (!mounted) return;
    _filters = filters;
    _ratings = _filters.allowedContent(_settings.contentPreferences);
    _restart();
  }

  List<int> _tagIds(List<String> tags, List<String> genres) {
    final ids = <int>{};
    final metadata = genres.isEmpty ? null : getIt<MetadataService>();
    for (final value in [
      ...tags,
      for (final genre in genres)
        metadata!.getTagId(metadata.getGenreLabel(genre)) ??
            metadata.getTagId(genre) ??
            '',
    ]) {
      final id = publisherId(int.tryParse(value));
      if (id == null) {
        throw const FormatException('Invalid publisher genre or tag');
      }
      ids.add(id);
    }
    return ids.toList();
  }

  Future<void> _fetch() => _results.fetch(
    (page) => widget.service.series(
      id: _id,
      shelf: _shelf,
      ratings: _ratings,
      page: page,
      limit: _shelf.finite ? 20 : PublisherDiscoveryService.pageSize,
      sort: _filters.sortBy,
      formats: _filters.type,
      excludedFormats: _filters.typeNot,
      tags: _tagIds(_filters.tag, _filters.genre),
      excludedTags: _tagIds(_filters.tagNot, _filters.genreNot),
      tagMode: _filters.tagMode,
    ),
    (item) => item.id,
  );

  @override
  void dispose() {
    _settings.removeListener(_preferencesChanged);
    _results.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _controls() {
    final formats = {
      '': _t('any'),
      for (final type in filterSeriesTypes) type: _t('type_$type'),
    };
    final format = _filters.typeNot.isNotEmpty || _filters.type.length > 1
        ? null
        : _filters.type.firstOrNull ?? '';
    final sorts = _shelf == PublisherShelf.trending
        ? {'trending_7d': '7 days', 'trending_30d': '30 days'}
        : {
            'name_asc': _t('title_asc'),
            'name_desc': _t('title_desc'),
            'published_start_date_desc': _t('home_publication_newest'),
            'published_start_date_asc': _t('home_publication_oldest'),
            'score_desc': _t('home_score_high'),
            'score_asc': _t('home_score_low'),
            'popularity_asc': _t('popularity_asc'),
            'popularity_desc': _t('popularity_desc'),
          };
    final sort = _filters.sortBy ?? _shelf.ranking;
    return MbPillStrip(
      padding: const EdgeInsets.symmetric(vertical: 6),
      pills: [
        if (!_shelf.finite)
          QuickFilterMenu(
            label: format == null
                ? _t('browse_custom_filter')
                : format.isEmpty
                ? _t('filter_format')
                : formats[format]!,

            value: format,
            options: formats,
            defaultValue: '',
            onSelected: (value) => _apply(
              _filters.copyWith(
                type: value.isEmpty ? [] : [value],
                typeNot: [],
              ),
            ),
          ),
        if (!_shelf.finite)
          QuickFilterMenu(
            label: sorts[sort]!,
            value: sort,
            options: sorts,
            defaultValue: _shelf.ranking,
            onSelected: (value) => _apply(
              _filters.copyWithSortBy(value == _shelf.ranking ? null : value),
            ),
          ),
        ContentRatingQuickMenu(filters: _filters, onSelected: _apply),
        if (!_shelf.finite)
          QuickFilterPill(
            label: _t('genres_and_tags'),
            active:
                _filters.tag.isNotEmpty ||
                _filters.tagNot.isNotEmpty ||
                _filters.genre.isNotEmpty ||
                _filters.genreNot.isNotEmpty,
            onPressed: () => SearchFilterSheetLauncher.show(
              context,
              initialFilters: _filters,
              onApply: _apply,
              filterContext: SearchFilterContext.topIn,
              categoriesOnly: true,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: mbScreenAppBar(title: _shelf.label),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge([_results, _settings]),
        builder: (context, _) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _controls(),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ClearFiltersAction(
                      active: !_filters.isEmpty,
                      onPressed: () => _apply(SearchFilters()),
                    ),
                  ),
                  RestrictedContentNotice(filters: _filters),
                  if (_results.failed) _PublisherFailure(onRetry: _fetch),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ScrollToTopViewport(
                      controller: _scroll,
                      child: _shelf.finite
                          ? _grid()
                          : SeamlessPagination(
                              key: ValueKey(_results.generation),
                              controller: _scroll,
                              ready:
                                  !_results.loading &&
                                  !_results.failed &&
                                  _results.next != null,
                              nextPage: _results.next,
                              itemCount: _results.items.length,
                              onNext: _fetch,
                              child: _grid(),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _grid() {
    if (allRequestedRatingsBlocked(_filters)) {
      return ListView(controller: _scroll);
    }
    final items = [
      for (final series in _results.items.values)
        if (_ratings.contains(series.contentRating)) series,
    ];
    if (items.isEmpty) return _emptyResults(_scroll, _results);
    final hero = 'publisher_${_id}_${_shelf.name}';
    return BrowseResultsList(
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
    );
  }
}
