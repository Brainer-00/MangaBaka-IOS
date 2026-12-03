part of 'stack_ui.dart';

class StackOverview extends StatefulWidget {
  const StackOverview({
    super.key,
    required this.controller,
    required this.search,
    required this.active,
  });

  final StackController controller;
  final FloatingSearchController search;
  final bool active;

  @override
  State<StackOverview> createState() => StackOverviewState();
}

class StackOverviewState extends State<StackOverview> {
  StackController get _controller => widget.controller;
  StackAccess? _loadedFor;
  StackAccess? _searchAccess;
  String? _loadedRatings;
  bool _refreshScheduled = false;
  late int _observedRecovery = _controller.recoveries.value;
  bool _recovering = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_check);
    _controller.recoveries.addListener(_recover);
    _observedRecovery = _controller.recoveries.value;
    SettingsManager().addListener(_check);
    _check();
  }

  @override
  void didUpdateWidget(StackOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    _check();
    if (widget.active && !oldWidget.active) unawaited(_recover());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) != false) unawaited(_recover());
  }

  @override
  void dispose() {
    _controller.removeListener(_check);
    _controller.recoveries.removeListener(_recover);
    SettingsManager().removeListener(_check);
    super.dispose();
  }

  Future<void> _recover() async {
    if (_recovering || !widget.active) return;
    _recovering = true;
    try {
      while (mounted &&
          widget.active &&
          _observedRecovery != _controller.recoveries.value) {
        await _controller.overviewRefresh;
        if (!mounted ||
            !widget.active ||
            ModalRoute.isCurrentOf(context) == false) {
          return;
        }
        _observedRecovery = _controller.recoveries.value;
        if (_controller.overviewNeedsRecovery) await refresh();
      }
    } finally {
      _recovering = false;
    }
  }

  void _check() {
    final access = _controller.authorization;
    final searchAccess = _controller.canRead ? access : null;
    if (searchAccess != _searchAccess) {
      _searchAccess = searchAccess;
      widget.search.close();
    }
    if (!_controller.canRead) _loadedFor = null;
    final ratings = _previewRatings().join(',');
    if (!widget.active ||
        access == null ||
        !_controller.canRead ||
        _refreshScheduled ||
        (access == _loadedFor && ratings == _loadedRatings)) {
      return;
    }
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      if (mounted && widget.active) unawaited(refresh());
    });
  }

  Future<void> refresh() async {
    final access = _controller.authorization;
    if (access == null || !_controller.canRead) return;
    final ratings = _previewRatings();
    _loadedFor = access;
    _loadedRatings = ratings.join(',');
    await _controller.refresh(access, ratings);
  }

  Future<void> _open(StackAccess access, StackSummary stack) async {
    if (!_controller.liveAccess(access)) return;
    widget.search.focus.unfocus();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _StackDetailPage(_controller, access, stack),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _controller,
      widget.search.query,
      SettingsManager(),
      LocalizationService(),
    ]),
    builder: (context, _) {
      final owner = _controller.lease;
      final access = _controller.authorization;
      if (owner == null) {
        return Center(child: Text(_t('stack_session_changed')));
      }
      final query = widget.search.query.text.trim().toLowerCase();
      if (access != null &&
          _controller.canRead &&
          _controller.overviewInitialPending) {
        return _StackLoading(
          caption: _t('stack_overview_loading'),
          visible: widget.active,
          artworkKey: const ValueKey('stack-overview-eren'),
        );
      }
      return FloatingSearchViewport(
        controller: widget.search,
        label: _t('stack_search'),
        enabled: widget.active && access != null && _controller.canRead,
        child: ScrollToTopViewport(
          enabled: widget.active,
          child: MbPullToRefresh(
            visible: widget.active,
            onRefresh: refresh,
            child: ListView(
              key: const PageStorageKey('stack_overview'),
              padding: const EdgeInsets.only(
                top: 8,
                bottom: FloatingSearchAction.clearance,
              ),
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (access == null || !_controller.canRead)
                  _StackPermission(_controller, owner)
                else ...[
                  if (_controller.hasGatewayLimit)
                    _StackNotice(_t('stack_rate_limited'), retry: refresh),
                  if (_controller.statusError case final error?
                      when error != 'stack_rate_limited')
                    _StackNotice(_t(error), retry: refresh),
                  if (!_controller.canWrite)
                    _StackPermission(_controller, owner, write: true),
                  for (final section in StackSection.values)
                    _section(context, access, section, query),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _section(
    BuildContext context,
    StackAccess access,
    StackSection kind,
    String query,
  ) {
    final section = _controller.section(kind);
    final items = section.items
        .where((stack) {
          if (query.isEmpty || stack.title.toLowerCase().contains(query)) {
            return true;
          }
          if (!_showRating(stack.rating.name) || stack.spoiler) return false;
          return _controller.detail(stack.id)?.entries.any((entry) {
                final series = entry.series;
                return series != null &&
                    _showRating(series.contentRating) &&
                    [
                      series.title,
                      series.nativeTitle,
                      series.romanizedTitle,
                    ].any((title) => title.toLowerCase().contains(query));
              }) ??
              false;
        })
        .toList(growable: false);
    final heading = _t('stack_${kind.name}');
    final more = section.next != null && !section.loading && !section.stale;
    Future<void> load({bool more = false}) =>
        _controller.loadSection(access, kind, _previewRatings(), more: more);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      heading,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
                if (kind == StackSection.created)
                  IconButton(
                    tooltip: _t('stack_create_title'),
                    color: context.colors.accentForeground,
                    onPressed:
                        !_controller.canWrite || _controller.createUncertain
                        ? null
                        : () async {
                            widget.search.focus.unfocus();
                            final draft = await _sheet<StackDetail>(
                              context,
                              _StackEditor(_controller, access),
                            );
                            if (draft != null && mounted) {
                              await _open(access, draft.summary);
                            }
                          },
                    icon: const Icon(Icons.add),
                  ),
              ],
            ),
          ),
          if (section.stale && section.error != 'stack_rate_limited')
            _StackNotice(_t('stack_stale')),
          if (section.error case final error?
              when error != 'stack_rate_limited')
            _StackNotice(_t(error), retry: () => load()),
          if (items.isEmpty && section.loaded && !section.stale)
            _StackNotice(
              _t(query.isEmpty ? 'stack_no_${kind.name}' : 'stack_no_matches'),
            ),
          if (items.isNotEmpty)
            LayoutBuilder(
              builder: (context, constraints) {
                final width = StackCardPresentation.railWidth(
                  constraints.maxWidth,
                  16,
                );
                final style = SettingsManager().discoveryStackStyle;
                final height = items.fold(
                  0.0,
                  (height, stack) => math.max(
                    height,
                    StackCardPresentation.height(
                      context,
                      width,
                      style,
                      title: stack.title,
                      creator: '',
                      metadata: _stackCardMetadata(
                        stack,
                        _controller.viewer(stack.id),
                      ),
                    ),
                  ),
                );
                return SizedBox(
                  height: height,
                  child: ListView.separated(
                    key: PageStorageKey('stack_section_${kind.name}'),
                    scrollDirection: Axis.horizontal,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.manual,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: items.length + (more ? 1 : 0),
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (context, index) => index == items.length
                        ? Center(
                            child: OutlinedButton(
                              onPressed: () => load(more: true),
                              child: Text(_t('stack_load_more')),
                            ),
                          )
                        : _StackCard(
                            width: width,
                            stack: items[index],
                            viewer: _controller.viewer(items[index].id),
                            detail: _controller.detail(items[index].id),
                            trustedPreview: _controller.hasVerifiedCovers(
                              items[index],
                              _previewRatings(),
                            ),
                            onTap: () => _open(access, items[index]),
                          ),
                  ),
                );
              },
            ),
          if (items.isEmpty && more)
            _StackNotice(
              '',
              retry: () => load(more: true),
              label: 'stack_load_more',
            ),
        ],
      ),
    );
  }
}

class _StackCard extends StatelessWidget {
  const _StackCard({
    super.key,
    required this.width,
    required this.stack,
    required this.viewer,
    required this.detail,
    required this.trustedPreview,
    required this.onTap,
    this.discovery = false,
  });

  final bool discovery;
  final StackSummary stack;
  final double width;
  final StackViewer? viewer;
  final StackDetail? detail;
  final bool trustedPreview;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ratings = _previewRatings();
    final showCovers = ratings.contains(stack.rating.name) && !stack.spoiler;
    final detailRatings = <int, String>{
      for (final entry in detail?.entries ?? const <StackEntry>[])
        if (entry.id != null && entry.series != null)
          entry.id!: entry.series!.contentRating,
    };
    return StackCardPresentation(
      style: SettingsManager().discoveryStackStyle,
      width: width,
      title: stack.title,
      creator: discovery ? stack.ownerName : '',
      metadata: _stackCardMetadata(stack, viewer, discovery: discovery),
      catalogueCovers: true,
      covers: [
        if (showCovers)
          for (final cover in stack.covers)
            if (trustedPreview ||
                ratings.contains(detailRatings[cover.seriesId]))
              StackCover(
                cover.seriesId,
                cover.url,
                rating: detailRatings[cover.seriesId],
              ),
      ],
      onTap: onTap,
    );
  }
}

String _stackCardMetadata(
  StackSummary stack,
  StackViewer? viewer, {
  bool discovery = false,
}) => [
  if (!discovery) _t('stack_${stack.visibility.name}'),
  _count('stack_series_count', stack.entryCount),
  _stackSaves(viewer?.saveCount ?? stack.saveCount),
  if (!discovery)
    if (viewer?.libraryCount case final count?)
      _count('stack_in_library', count),
].join(' · ');

double _measureText(
  BuildContext context,
  String value,
  TextStyle style,
  double width,
  int maxLines,
) {
  final painter = TextPainter(
    text: TextSpan(text: value, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: maxLines,
    ellipsis: '…',
  )..layout(maxWidth: width);
  final height = painter.height.ceilToDouble();
  painter.dispose();
  return height;
}

Widget _cover(
  BuildContext context,
  String? url,
  double width,
  double height, {
  String rating = '',
  bool neutralPlaceholder = false,
}) => url != null && url.isNotEmpty
    ? MbCover(
        url: url,
        width: width,
        height: height,
        radius: 7,
        contentRating: rating,
      )
    : neutralPlaceholder
    ? const _StackCoverPlaceholder()
    : DecoratedBox(
        decoration: BoxDecoration(
          color: context.colors.surface,
          borderRadius: BorderRadius.circular(7),
        ),
        child: SizedBox(
          width: width,
          height: height,
          child: Icon(Icons.photo_outlined, color: context.colors.textMuted),
        ),
      );
