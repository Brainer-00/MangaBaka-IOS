part of 'publisher_screens.dart';

class PublisherDetailPage extends StatefulWidget {
  const PublisherDetailPage({
    super.key,
    required this.card,
    required this.service,
    this.publicStacks,
    this.share,
  });

  final PublisherCard card;
  final PublisherDiscoveryService service;
  final PublicStackReader? publicStacks;
  final Future<void> Function(Uri)? share;

  @override
  State<PublisherDetailPage> createState() => _PublisherDetailPageState();
}

class _PublisherDetailPageState extends State<PublisherDetailPage>
    with SingleTickerProviderStateMixin {
  final _settings = SettingsManager();
  final _seriesScroll = ScrollController();
  final _infoScroll = ScrollController();
  late final _tabs = MbTabController(length: 2, vsync: this);
  late final PublicStackReader? _reader;
  final _shelves = <PublisherShelf, List<Series>>{};
  final _failedShelves = <PublisherShelf>{};
  final _loadingShelves = <PublisherShelf>{};
  late Set<String> _ratings;
  late Set<String> _stackRatings;
  List<StackSummary> _stacks = const [];
  bool _stackFailed = false;
  bool _stackLoading = false;
  int _seriesGeneration = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tabs.reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  int _stackGeneration = 0;
  int _activePreviews = 0;
  final _previewQueue = <Future<void> Function()>[];
  PublisherDetails? _detail;
  PublisherStats? _stats;
  List<PublisherCard>? _similar;
  bool _detailLoading = false;
  bool _detailFailed = false;
  bool _statsLoading = false;
  bool _statsFailed = false;
  bool _similarLoading = false;
  bool _similarFailed = false;

  int get _id => _card.id;
  PublisherCard get _card => _detail?.card ?? widget.card;

  @override
  void initState() {
    super.initState();
    _reader =
        widget.publicStacks ??
        (getIt.isRegistered<StackController>()
            ? getIt<StackController>().service.publicReads
            : null);
    _ratings = ContentRatingFilter.allowed(_settings.contentPreferences);
    _stackRatings = stackPreviewRatings();
    _tabs.addListener(_tabChanged);
    _settings.addListener(_preferencesChanged);
    unawaited(_loadDetail());
    _startSeries();
    _startStacks();
  }

  void _tabChanged() {
    if (_tabs.index == 1) _loadInfo();
  }

  Future<void> _loadDetail() async {
    if (_detailLoading) return;
    setState(() {
      _detailLoading = true;
      _detailFailed = false;
    });
    try {
      final navigationId = widget.card.id;
      var detail = await widget.service.details(navigationId);
      final seen = {navigationId};
      while (detail.mergedWith != null) {
        final merged = detail.mergedWith!;
        if (!mounted) return;
        if (!seen.add(merged) || seen.length > 5) {
          throw const FormatException('Invalid publisher merge');
        }
        detail = await widget.service.details(merged);
      }
      if (!mounted) return;
      final identityChanged = detail.card.id != _id;
      setState(() {
        _detail = detail;
        if (identityChanged) {
          _stats = null;
          _similar = null;
          _statsLoading = false;
          _similarLoading = false;
          _statsFailed = false;
          _similarFailed = false;
        }
      });
      if (identityChanged) {
        _startSeries();
        _startStacks();
      }
    } catch (_) {
      if (mounted) setState(() => _detailFailed = true);
    } finally {
      if (mounted) {
        setState(() => _detailLoading = false);
        if (_tabs.index == 1) _loadInfo();
      }
    }
  }

  void _loadInfo({bool retry = false}) {
    // Wait only where the live detail might supply a replacement publisher ID.
    if (_detailLoading && _detail == null) return;
    if (_stats == null && !_statsFailed || retry && _statsFailed) {
      unawaited(_loadStats());
    }
    if (_similar == null && !_similarFailed || retry && _similarFailed) {
      unawaited(_loadSimilar());
    }
  }

  Future<void> _loadStats() async {
    if (_statsLoading) return;
    final id = _id;
    setState(() {
      _statsLoading = true;
      _statsFailed = false;
    });
    try {
      final stats = await widget.service.stats(id);
      if (mounted && _id == id) setState(() => _stats = stats);
    } catch (_) {
      if (mounted && _id == id) setState(() => _statsFailed = true);
    } finally {
      if (mounted && _id == id) setState(() => _statsLoading = false);
    }
  }

  Future<void> _loadSimilar() async {
    if (_similarLoading) return;
    final id = _id;
    setState(() {
      _similarLoading = true;
      _similarFailed = false;
    });
    try {
      final similar = await widget.service.similar(id);
      if (mounted && _id == id) setState(() => _similar = similar);
    } catch (_) {
      if (mounted && _id == id) setState(() => _similarFailed = true);
    } finally {
      if (mounted && _id == id) setState(() => _similarLoading = false);
    }
  }

  void _preferencesChanged() {
    final next = ContentRatingFilter.allowed(_settings.contentPreferences);
    if (!setEquals(_ratings, next)) {
      _ratings = next;
      _startSeries();
    }
    final stackRatings = stackPreviewRatings();
    if (!setEquals(_stackRatings, stackRatings)) {
      _stackRatings = stackRatings;
      _startStacks();
    }
  }

  void _startSeries() {
    final id = _id;
    final generation = ++_seriesGeneration;
    final ratings = _ratings;
    setState(() {
      _shelves.clear();
      _failedShelves.clear();
      _loadingShelves.addAll(PublisherShelf.values);
    });
    _previewQueue.clear();
    for (final shelf in PublisherShelf.values) {
      _queuePreview(() => _fetchShelf(shelf, id, generation, ratings));
    }
  }

  void _queuePreview(Future<void> Function() request) {
    _previewQueue.add(request);
    _drainPreviews();
  }

  void _drainPreviews() {
    while (mounted && _activePreviews < 3 && _previewQueue.isNotEmpty) {
      final request = _previewQueue.removeAt(0);
      _activePreviews++;
      unawaited(
        request().whenComplete(() {
          _activePreviews--;
          _drainPreviews();
        }),
      );
    }
  }

  Future<void> _fetchShelf(
    PublisherShelf shelf,
    int id,
    int generation,
    Set<String> ratings,
  ) async {
    bool current() => mounted && generation == _seriesGeneration;
    try {
      final page = await widget.service.series(
        id: id,
        shelf: shelf,
        ratings: ratings,
        limit: 10,
      );
      if (current()) setState(() => _shelves[shelf] = page.items);
    } catch (_) {
      if (current()) setState(() => _failedShelves.add(shelf));
    } finally {
      if (current()) setState(() => _loadingShelves.remove(shelf));
    }
  }

  void _retryShelf(PublisherShelf shelf) {
    if (_loadingShelves.contains(shelf)) return;
    final id = _id;
    final generation = _seriesGeneration;
    final ratings = _ratings;
    setState(() {
      _loadingShelves.add(shelf);
      _failedShelves.remove(shelf);
    });
    _queuePreview(() => _fetchShelf(shelf, id, generation, ratings));
  }

  void _startStacks() {
    final reader = _reader;
    if (reader == null) return;
    final id = _id;
    final generation = ++_stackGeneration;
    final ratings = _stackRatings;
    setState(() {
      _stacks = const [];
      _stackFailed = false;
      _stackLoading = true;
    });
    // Keep the scoped Stack call independent of queued series shelves.
    unawaited(() async {
      bool current() => mounted && generation == _stackGeneration;
      try {
        final result = await reader.search(
          ratings: ratings,
          publisherId: id,
          limit: 5,
          active: current,
        );
        if (current()) setState(() => _stacks = result.items);
      } catch (_) {
        if (current()) setState(() => _stackFailed = true);
      } finally {
        if (current()) setState(() => _stackLoading = false);
      }
    }());
  }

  @override
  void dispose() {
    _previewQueue.clear();
    _settings.removeListener(_preferencesChanged);
    _tabs.dispose();
    _seriesScroll.dispose();
    _infoScroll.dispose();
    super.dispose();
  }

  Future<void> _share(BuildContext context, Uri url) async {
    final box = context.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    try {
      if (widget.share case final share?) {
        await share(url);
      } else {
        await SharePlus.instance.share(
          ShareParams(uri: url, sharePositionOrigin: origin),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(_t('failed_to_load'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    final theme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: mbScreenAppBar(title: _t('publishers')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                  child: Row(
                    children: [
                      _PublisherLogo(card, width: 74, height: 64),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    card.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.titleLarge,
                                  ),
                                ),
                                if (card.canonicalUrl case final url?)
                                  Builder(
                                    builder: (context) => IconButton(
                                      tooltip: _t('publisher_share'),
                                      icon: const Icon(Icons.ios_share_rounded),
                                      onPressed: () => _share(context, url),
                                    ),
                                  ),
                              ],
                            ),
                            if (card.country case final country?)
                              Text(
                                country,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            _PublisherLanguages(card.languages),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                TabBar(
                  controller: _tabs,
                  indicatorSize: TabBarIndicatorSize.label,
                  indicatorPadding: const EdgeInsets.symmetric(vertical: 5),
                  indicator: ShapeDecoration(
                    color: context.colors.accent,
                    shape: const StadiumBorder(),
                  ),
                  labelColor: context.colors.onAccent,
                  unselectedLabelColor: context.colors.text,
                  dividerColor: Colors.transparent,
                  tabs: [
                    for (final key in ['series', 'publisher_info'])
                      Tab(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Text(
                            _t(key),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListenableBuilder(
                    listenable: _tabs,
                    builder: (context, _) => SiblingTabSwipe(
                      index: _tabs.index,
                      length: _tabs.length,
                      onChanged: _tabs.animateTo,
                      child: IndexedStack(
                        index: _tabs.index,
                        sizing: StackFit.expand,
                        children: [_buildSeries(), _buildInfo()],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openShelf(PublisherShelf shelf) {
    final id = _id;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PublisherSeriesPage(
          publisherId: id,
          shelf: shelf,
          service: widget.service,
        ),
      ),
    );
  }

  Widget _buildSeries() => ScrollToTopViewport(
    controller: _seriesScroll,
    child: ListView(
      controller: _seriesScroll,
      padding: const EdgeInsets.only(
        top: 12,
        bottom: ScrollToTopViewport.clearance,
      ),
      children: [
        if (_detailFailed) _PublisherFailure(onRetry: _loadDetail),
        _seriesShelf(PublisherShelf.all),
        _shelfDivider(),
        _seriesShelf(PublisherShelf.newest),
        _shelfDivider(),
        _stackShelf(),
        for (final shelf in PublisherShelf.values.skip(2)) ...[
          _shelfDivider(),
          _seriesShelf(shelf),
        ],
      ],
    ),
  );

  Widget _seriesShelf(PublisherShelf shelf) {
    final failed = _failedShelves.contains(shelf);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HomeRail(
          key: ValueKey(shelf),
          title: shelf.label,
          subtitle: shelf.description,
          series: [
            for (final series in _shelves[shelf] ?? const <Series>[])
              if (_ratings.contains(series.contentRating)) series,
          ],
          loading: _loadingShelves.contains(shelf),
          failed: failed,
          showWhenEmpty: true,
          emptyMessage: _t('no_results'),
          bottomSpacing: 0,
          onViewAll: _detailLoading || shelf.finite
              ? null
              : () => _openShelf(shelf),
        ),
        if (failed)
          _PublisherFailure(
            onRetry: () => _retryShelf(shelf),
            showMessage: false,
          ),
      ],
    );
  }

  Widget _stackShelf() {
    const subtitle = 'Reader lists containing series from this publisher.';
    final reader = _reader;
    if (reader == null) {
      return HomeRail(
        title: _t('collection_stacks'),
        subtitle: subtitle,
        series: const [],
        failed: true,
        bottomSpacing: 0,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PublicStackRail(
          reader: reader,
          items: _stacks,
          loading: _stackLoading,
          failed: _stackFailed,
          trustedCovers: setEquals(_stackRatings, stackPreviewRatings()),
          publisherId: _id,
          canViewAll: !_detailLoading,
          subtitle: subtitle,
          bottomSpacing: 0,
        ),
        if (_stackFailed)
          _PublisherFailure(onRetry: _startStacks, showMessage: false),
      ],
    );
  }

  Widget _shelfDivider() => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: AppConstants.horizontalPadding,
      vertical: 16,
    ),
    child: Divider(
      height: 1,
      color: context.colors.textMuted.withValues(alpha: .24),
    ),
  );

  Widget _buildInfo() => ScrollToTopViewport(
    controller: _infoScroll,
    child: ListView(
      key: ValueKey(('publisher-info', _id)),
      controller: _infoScroll,
      padding: const EdgeInsets.fromLTRB(
        16,
        16,
        16,
        ScrollToTopViewport.clearance,
      ),
      children: [
        if (_detailFailed) _PublisherFailure(onRetry: _loadDetail),
        if (_detail case final detail?) _PublisherAbout(detail: detail),
        if (_statsLoading || _detailLoading && _stats == null)
          const LinearProgressIndicator(),
        if (_statsFailed)
          _PublisherFailure(onRetry: () => _loadInfo(retry: true)),
        if (_stats case final stats?) _PublisherCharts(stats: stats),
        if (_similarFailed)
          _PublisherFailure(onRetry: () => _loadInfo(retry: true)),
        _InfoColumns(
          children: [
            if (_detail?.imprints case final imprints? when imprints.isNotEmpty)
              _PublisherRelations(
                key: const ValueKey('imprints'),
                title: 'Imprints',
                publishers: imprints,
                service: widget.service,
              ),
            if (_detail?.parent case final parent?)
              _PublisherRelations(
                key: const ValueKey('parent'),
                title: 'Parent publisher',
                publishers: [parent],
                service: widget.service,
              ),
            if (_stats?.shared case final shared? when shared.isNotEmpty)
              _PublisherRelations(
                key: const ValueKey('shared'),
                title: 'Shares series with',
                publishers: shared,
                service: widget.service,
              ),
            if (_similar case final similar? when similar.isNotEmpty)
              _PublisherRelations(
                key: const ValueKey('similar'),
                title: 'Similar publishers',
                publishers: similar,
                service: widget.service,
              ),
          ],
        ),
      ],
    ),
  );
}

class _PublisherFailure extends StatelessWidget {
  const _PublisherFailure({required this.onRetry, this.showMessage = true});
  final VoidCallback onRetry;
  final bool showMessage;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (showMessage) Text(_t('failed_to_load')),
        TextButton(onPressed: onRetry, child: Text(_t('retry'))),
      ],
    ),
  );
}
