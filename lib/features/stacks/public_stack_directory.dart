part of 'stack_ui.dart';

void _openPublicStack(
  BuildContext context,
  PublicStackReader reader,
  StackSummary stack,
  StackController controller,
) {
  Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => _StackDetailPage.public(reader, controller, stack),
    ),
  );
}

double _publicCardHeight(
  BuildContext context,
  double width,
  Iterable<StackSummary> stacks, {
  StackViewer? Function(int)? viewer,
}) => stacks.fold(
  0.0,
  (height, stack) => math.max(
    height,
    StackCardPresentation.height(
      context,
      width,
      SettingsManager().discoveryStackStyle,
      title: stack.title,
      creator: stack.ownerName,
      metadata: _stackCardMetadata(
        stack,
        viewer?.call(stack.id),
        discovery: true,
      ),
    ),
  ),
);

class PublicStackRail extends StatelessWidget {
  const PublicStackRail({
    super.key,
    required this.reader,
    required this.items,
    required this.loading,
    required this.failed,
    required this.trustedCovers,
    this.publisherId,
    this.canViewAll = true,
    this.subtitle,
    this.bottomSpacing = 24,
  });

  final PublicStackReader reader;
  final List<StackSummary> items;
  final bool loading;
  final bool failed;
  final bool trustedCovers;
  final bool canViewAll;
  final int? publisherId;
  final String? subtitle;
  final double bottomSpacing;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: SettingsManager(),
    builder: (context, _) => _buildRail(context),
  );

  Widget _buildRail(BuildContext context) {
    final controller = getIt<StackController>();
    final title = _t('collection_stacks');
    return Padding(
      padding: EdgeInsets.only(bottom: bottomSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MbSectionHeader(
            title: title,
            padding: EdgeInsets.fromLTRB(
              AppConstants.horizontalPadding,
              0,
              AppConstants.horizontalPadding,
              subtitle == null ? 12 : 4,
            ),
            onAction: !canViewAll
                ? null
                : () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => PublicStackDirectory(
                        reader: reader,
                        controller: controller,
                        publisherId: publisherId,
                      ),
                    ),
                  ),
          ),
          if (subtitle case final description?)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppConstants.horizontalPadding,
                0,
                AppConstants.horizontalPadding,
                10,
              ),
              child: Text(
                description,
                style: TextStyle(color: context.colors.textMuted),
              ),
            ),
          if (failed || items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppConstants.horizontalPadding,
              ),
              child: items.isEmpty && loading
                  ? const LinearProgressIndicator()
                  : Text(
                      _t(
                        failed
                            ? items.isEmpty
                                  ? 'failed_to_load'
                                  : 'home_showing_saved_results'
                            : 'no_results',
                      ),
                      style: TextStyle(color: context.colors.textMuted),
                    ),
            ),
          if (items.isNotEmpty)
            LayoutBuilder(
              builder: (context, bounds) {
                final width = StackCardPresentation.railWidth(
                  bounds.maxWidth,
                  AppConstants.horizontalPadding,
                );
                return SizedBox(
                  height: _publicCardHeight(context, width, items),
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppConstants.horizontalPadding,
                    ),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (context, index) {
                      final stack = items[index];
                      return _StackCard(
                        key: ValueKey(stack.id),
                        width: width,
                        stack: stack,
                        viewer: null,
                        detail: null,
                        trustedPreview: trustedCovers,
                        discovery: true,
                        onTap: () => _openPublicStack(
                          context,
                          reader,
                          stack,
                          controller,
                        ),
                      );
                    },
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class PublicStackDirectory extends StatefulWidget {
  const PublicStackDirectory({
    super.key,
    required this.reader,
    required this.controller,
    this.publisherId,
  });

  final PublicStackReader reader;
  final StackController controller;
  final int? publisherId;

  @override
  State<PublicStackDirectory> createState() => _PublicStackDirectoryState();
}

class _PublicStackDirectoryState extends State<PublicStackDirectory> {
  final _scroll = ScrollController();
  final _search = FloatingSearchController();
  final _settings = SettingsManager();
  final _items = <int, StackSummary>{};
  late final int? _publisherId;
  late Set<String> _ratings = stackPreviewRatings();
  StackAccess? _overlayAccess;
  int _generation = 0;
  int? _next = 1;
  int? _total;
  bool _loading = false;
  bool _failed = false;
  bool _settled = false;
  bool _incomplete = false;
  Timer? _debounce;
  PublicStackSort _sort = PublicStackSort.newest;

  static const _diameter = 60.0;
  static const _clearance = _diameter + FloatingSearchAction.margin * 2;

  @override
  void initState() {
    super.initState();
    _publisherId = widget.publisherId;
    _settings.addListener(_preferencesChanged);
    widget.controller.addListener(_accountChanged);
    _overlayAccess = _availableAccess;
    _search.addListener(_searchChanged);
    unawaited(_fetch());
  }

  StackAccess? get _availableAccess => widget.controller.canRead == true
      ? widget.controller.authorization
      : null;

  void _searchChanged() => setState(() {});

  void _preferencesChanged() {
    final next = stackPreviewRatings();
    if (!setEquals(_ratings, next)) {
      _ratings = next;
      _restart();
    } else {
      setState(() {});
    }
  }

  void _accountChanged() {
    final next = _availableAccess;
    final changed = next != _overlayAccess;
    _overlayAccess = next;
    if (changed) unawaited(_loadOverlays(_items.keys.toList()));
    setState(() {});
  }

  Future<void> _loadOverlays(List<int> ids) async {
    final access = _overlayAccess;
    if (access == null || ids.isEmpty) return;
    final generation = _generation;
    bool current() =>
        mounted && generation == _generation && access == _availableAccess;
    try {
      await widget.controller.refreshPublicStatuses(
        access,
        ids,
        active: current,
      );
    } catch (error) {
      if (current()) {
        LoggingService.logger.warning(
          'Public Stack viewer status failed (${error.runtimeType})',
        );
      }
    }
  }

  void _restart({bool debounce = false}) {
    _debounce?.cancel();
    setState(() {
      _generation++;
      _items.clear();
      _next = 1;
      _total = null;
      _loading = debounce;
      _failed = false;
      _settled = false;
      _incomplete = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (debounce) {
      _debounce = Timer(const Duration(milliseconds: 325), () {
        _loading = false;
        unawaited(_fetch());
      });
    } else {
      unawaited(_fetch());
    }
  }

  Future<void> _fetch() async {
    final page = _next;
    if (_loading || page == null) return;
    final generation = _generation;
    bool current() => mounted && generation == _generation;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final result = await widget.reader.search(
        ratings: _ratings,
        query: _search.query.text,
        sort: _sort,
        publisherId: _publisherId,
        page: page,
        active: current,
      );
      if (!current()) return;
      final additions = [
        for (final stack in result.items)
          if (!_items.containsKey(stack.id)) stack,
      ];
      setState(() {
        _incomplete =
            _incomplete ||
            result.total == null ||
            (_total != null && _total != result.total) ||
            additions.length != result.items.length ||
            (result.nextPage == null &&
                result.total != _items.length + additions.length);
        _total = _incomplete ? null : result.total;
        _next = result.items.isNotEmpty && additions.isEmpty
            ? null
            : result.nextPage;
        for (final item in additions) {
          _items[item.id] = item;
        }
        _loading = false;
        _settled = true;
      });
      unawaited(_loadOverlays(additions.map((item) => item.id).toList()));
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loading = false;
        _failed = true;
        _settled = true;
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _settings.removeListener(_preferencesChanged);
    widget.controller.removeListener(_accountChanged);
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _sortMenu(String label, PublicStackSort high, PublicStackSort low) {
    final active = _sort == high || _sort == low;
    final direction = _t(
      _sort == high ? 'stack_sort_highest_first' : 'stack_sort_lowest_first',
    );
    return Semantics(
      selected: active,
      value: active ? direction : null,
      child: QuickFilterMenu<PublicStackSort>(
        label: active ? '${_t(label)} ${_sort == high ? '↓' : '↑'}' : _t(label),
        active: active,
        value: active ? _sort : PublicStackSort.newest,
        options: {
          PublicStackSort.newest: _t('stack_sort_newest'),
          high: _t('stack_sort_highest_first'),
          low: _t('stack_sort_lowest_first'),
        },
        onSelected: (sort) {
          if (sort == _sort) return;
          _sort = sort;
          _restart();
        },
      ),
    );
  }

  Widget _results() {
    if (_items.isEmpty) {
      return LayoutBuilder(
        builder: (_, constraints) => SingleChildScrollView(
          controller: _scroll,
          child: SizedBox(
            height: constraints.maxHeight,
            child: Center(
              child: !_settled
                  ? const CircularProgressIndicator()
                  : Text(_t(_failed ? 'failed_to_load' : 'no_results')),
            ),
          ),
        ),
      );
    }
    final items = _items.values.toList(growable: false);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / 240).floor().clamp(1, 4);
        final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
        return GridView.builder(
          controller: _scroll,
          padding: const EdgeInsets.only(top: 8, bottom: _clearance),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            mainAxisExtent: _publicCardHeight(
              context,
              width,
              items,
              viewer: _availableAccess == null
                  ? null
                  : widget.controller.viewer,
            ),
          ),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final stack = items[index];
            return _StackCard(
              key: ValueKey(stack.id),
              width: width,
              stack: stack,
              viewer: _availableAccess == null
                  ? null
                  : widget.controller.viewer(stack.id),
              detail: null,
              discovery: true,
              trustedPreview: true,
              onTap: () {
                _search.focus.unfocus();
                _openPublicStack(
                  context,
                  widget.reader,
                  stack,
                  widget.controller,
                );
              },
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: mbScreenAppBar(title: _t('collection_stacks')),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_search.visible)
              TextField(
                controller: _search.query,
                focusNode: _search.focus,
                textInputAction: TextInputAction.search,
                onChanged: (_) => _restart(debounce: true),
                onSubmitted: (_) {
                  if (_debounce?.isActive == true) _restart();
                },
                decoration: InputDecoration(
                  hintText: _t('stack_search_public'),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  filled: true,
                  fillColor: context.colors.surfaceRaised,
                  isDense: true,
                ),
              ),
            MbPillStrip(
              padding: const EdgeInsets.symmetric(vertical: 6),
              pills: [
                _sortMenu(
                  'stack_sort_saves',
                  PublicStackSort.mostSaves,
                  PublicStackSort.fewestSaves,
                ),
                _sortMenu(
                  'stack_sort_series',
                  PublicStackSort.mostSeries,
                  PublicStackSort.fewestSeries,
                ),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ClearFiltersAction(
                active: _sort != PublicStackSort.newest,
                onPressed: () {
                  _sort = PublicStackSort.newest;
                  _restart();
                },
              ),
            ),
            if (_total case final total?)
              Text(
                _count('stack_public_total', total),
                style: TextStyle(color: context.colors.textMuted),
              ),
            if (_failed)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(onPressed: _fetch, child: Text(_t('retry'))),
              ),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ScrollToTopViewport(
                    controller: _scroll,
                    bottom: 18,
                    minimumWidth:
                        2 * _diameter + ScrollToTopAction.targetSize + 16,
                    child: NotificationListener<ScrollNotification>(
                      onNotification: _search.handleResultsScroll,
                      child: SeamlessPagination(
                        key: ValueKey(_generation),
                        controller: _scroll,
                        ready:
                            _settled && !_loading && !_failed && _next != null,
                        nextPage: _next,
                        itemCount: _items.length,
                        onNext: _fetch,
                        child: _results(),
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    end: 0,
                    bottom: FloatingSearchAction.margin,
                    child: FloatingSearchAction(
                      diameter: _diameter,
                      active: _search.visible,
                      onPressed: () {
                        if (_search.toggle()) _restart();
                      },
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
