part of 'stack_ui.dart';

class StackCardPresentation extends StatelessWidget {
  const StackCardPresentation({
    super.key,
    required this.style,
    required this.width,
    required this.title,
    required this.creator,
    required this.metadata,
    required this.covers,
    this.catalogueCovers = false,
    this.onTap,
  });

  final DiscoveryStackStyle style;
  final double width;
  final String title;
  final String creator;
  final String metadata;
  final Iterable<StackCover> covers;
  final bool catalogueCovers;
  final VoidCallback? onTap;

  static double railWidth(double availableWidth, double inset) =>
      (availableWidth - inset * 2).clamp(48.0, 252.0);

  static double _artworkWidth(double width) => math.min(width, 304.0);
  static double _fanHeight(double width) => _artworkWidth(width) * .68;
  static String _classicMetadata(String creator, String metadata) =>
      creator.isEmpty ? metadata : '$creator · $metadata';

  static double height(
    BuildContext context,
    double width,
    DiscoveryStackStyle style, {
    required String title,
    required String creator,
    required String metadata,
  }) {
    final text = Theme.of(context).textTheme;
    final fanned = style == DiscoveryStackStyle.fanned;
    final textWidth = width - (fanned ? 8 : 24);
    final artwork = fanned ? _fanHeight(width) : (textWidth - 12) * 3 / 8;
    return artwork +
        (fanned ? 20 : 36) +
        _measureText(context, title, text.titleMedium!, textWidth, 2) +
        (!fanned || creator.isEmpty
            ? 0
            : _measureText(context, creator, text.bodySmall!, textWidth, 1)) +
        _measureText(
          context,
          fanned ? metadata : _classicMetadata(creator, metadata),
          text.bodySmall!,
          textWidth,
          4,
        );
  }

  @override
  Widget build(BuildContext context) {
    if (!catalogueCovers) return _buildCard(context, covers, const {}, false);
    return _StackCoverPolicy(
      covers: covers.toList(growable: false),
      builder: _buildCard,
    );
  }

  Widget _buildCard(
    BuildContext context,
    Iterable<StackCover> covers,
    Map<int, String> ratings,
    bool blurUnknown,
  ) {
    final valid = <String, StackCover>{};
    for (final cover in covers) {
      final url = cover.url;
      if (url != null && ExternalUrlLauncher.parseHttpsUrl(url) != null) {
        final rating = cover.rating ?? ratings[cover.seriesId];
        final visible =
            !catalogueCovers || rating == null || _showRating(rating);
        valid.putIfAbsent(
          url,
          () =>
              StackCover(cover.seriesId, visible ? url : null, rating: rating),
        );
      }
    }
    final available = valid.values.take(4).toList();
    final fanned = style == DiscoveryStackStyle.fanned;
    final theme = Theme.of(context).textTheme;
    final content = Padding(
      padding: EdgeInsets.all(fanned ? 4 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: fanned
                ? _fan(context, available, blurUnknown)
                : Row(
                    spacing: 4,
                    children: [
                      for (var i = 0; i < 4; i++)
                        Expanded(
                          child: AspectRatio(
                            aspectRatio: 2 / 3,
                            child: LayoutBuilder(
                              builder: (_, size) => _stackCover(
                                context,
                                i < available.length ? available[i] : null,
                                size.maxWidth,
                                size.maxHeight,
                                blurUnknown: blurUnknown,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 8),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.titleMedium,
          ),
          const SizedBox(height: 4),
          if (fanned && creator.isNotEmpty)
            Text(
              creator,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.bodySmall,
            ),
          Text(
            fanned ? metadata : _classicMetadata(creator, metadata),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: theme.bodySmall,
          ),
        ],
      ),
    );
    final child = InkWell(onTap: onTap, child: content);
    return SizedBox(
      width: width,
      child: fanned
          ? Material(type: MaterialType.transparency, child: child)
          : Card(
              color: context.colors.surfaceRaised,
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: child,
            ),
    );
  }

  Widget _fan(
    BuildContext context,
    List<StackCover> available,
    bool blurUnknown,
  ) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: SizedBox(
        width: _artworkWidth(width - 8),
        height: _fanHeight(width),
        child: _FannedStackArtwork(covers: available, blurUnknown: blurUnknown),
      ),
    );
  }
}

Widget _stackCover(
  BuildContext context,
  StackCover? cover,
  double width,
  double height, {
  required bool blurUnknown,
  double radius = 7,
}) {
  final url = cover?.url;
  if (url == null) return _StackCoverPlaceholder(radius: radius);
  return MbCover(
    url: url,
    width: width,
    height: height,
    radius: radius,
    backgroundColor: Colors.transparent,
    contentRating: cover?.rating ?? '',
    forceBlur: blurUnknown && cover?.rating == null,
  );
}

class _StackCoverPolicy extends StatefulWidget {
  const _StackCoverPolicy({required this.covers, required this.builder});

  final List<StackCover> covers;
  final Widget Function(
    BuildContext,
    Iterable<StackCover>,
    Map<int, String>,
    bool,
  )
  builder;

  @override
  State<_StackCoverPolicy> createState() => _StackCoverPolicyState();
}

class _StackCoverPolicyState extends State<_StackCoverPolicy> {
  final _settings = SettingsManager();
  Set<int> _ids = const {};
  Map<int, String> _ratings = const {};
  final _observed = <int, Series>{};
  final _unwatch = <int, VoidCallback>{};

  void _watchCovers() {
    final ids = widget.covers.map((cover) => cover.seriesId).toSet();
    for (final id in _unwatch.keys.where((id) => !ids.contains(id)).toList()) {
      _unwatch.remove(id)?.call();
      _observed.remove(id);
    }
    if (!getIt.isRegistered<SeriesService>()) return;
    final catalogue = getIt<SeriesService>();
    for (final id in ids.difference(_unwatch.keys.toSet())) {
      final cached = SeriesFetchMixin.cachedFor(catalogue, '$id');
      if (cached != null) _observed[id] = cached;
      _unwatch[id] = SeriesFetchMixin.watch(catalogue, '$id', (current) {
        if (mounted) setState(() => _observed[id] = current);
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _settings.addListener(_settingsChanged);
    _watchCovers();
    _resolve();
  }

  @override
  void didUpdateWidget(_StackCoverPolicy oldWidget) {
    super.didUpdateWidget(oldWidget);
    _watchCovers();
    _resolve();
  }

  void _settingsChanged() {
    _resolve();
    setState(() {});
  }

  bool get _blurUnknown => _settings.blurredContentRatings.any(_showRating);

  Future<void> _resolve() async {
    final ids = {
      if (_blurUnknown)
        for (final cover in widget.covers)
          if (cover.rating == null && cover.url != null) cover.seriesId,
    };
    if (setEquals(ids, _ids)) return;
    _ids = ids;
    _ratings = const {};
    if (ids.isEmpty || !getIt.isRegistered<StackController>()) return;
    final ratings = await getIt<StackController>().service.coverRatings(ids);
    if (mounted && identical(ids, _ids)) setState(() => _ratings = ratings);
  }

  @override
  void dispose() {
    _settings.removeListener(_settingsChanged);
    for (final unwatch in _unwatch.values) {
      unwatch();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final covers = <StackCover>[];
    for (final cover in widget.covers) {
      final current = _observed[cover.seriesId];
      if (current == null) {
        covers.add(cover);
      } else if (!current.isInactive) {
        covers.add(
          StackCover(
            cover.seriesId,
            current.coverUrl.isEmpty ? null : current.coverUrl,
            rating: current.contentRating.isEmpty
                ? cover.rating
                : current.contentRating,
          ),
        );
      }
    }
    return widget.builder(context, covers, _ratings, _blurUnknown);
  }
}

class _FannedStackArtwork extends StatelessWidget {
  const _FannedStackArtwork({required this.covers, required this.blurUnknown});

  final List<StackCover> covers;
  final bool blurUnknown;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final height = bounds.maxHeight;
      final width = bounds.maxWidth;
      final coverWidth = math.min(width * .56, height * .59);
      final coverHeight = coverWidth * 1.5;
      final count = covers.isEmpty ? 4 : math.min(4, covers.length);
      final step = (width - coverWidth) * .28;
      final radius = math.min(7.0, coverWidth * .11);
      final shape = BorderRadius.circular(radius);
      final color = context.colors.text.withValues(alpha: .18);
      return Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = count - 1; i >= 0; i--)
            PositionedDirectional(
              start: width * .055 + step * (count - 1 - i),
              top: (height - coverHeight) * (.25 + i * .14),
              width: coverWidth,
              height: coverHeight,
              child: Transform.rotate(
                angle:
                    (i == 0 ? .025 : -i * .065) *
                    (Directionality.of(context) == TextDirection.rtl ? -1 : 1),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: shape,
                    boxShadow: [
                      BoxShadow(
                        color: color,
                        blurRadius: 3,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                  child: _stackCover(
                    context,
                    covers.isEmpty ? null : covers[i],
                    coverWidth,
                    coverHeight,
                    radius: radius,
                    blurUnknown: blurUnknown,
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _StackCoverPlaceholder extends StatelessWidget {
  const _StackCoverPlaceholder({this.radius = 7});

  final double radius;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Color.alphaBlend(
        context.colors.text.withValues(alpha: .055),
        context.colors.surfaceRaised,
      ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: context.colors.border),
    ),
    child: const SizedBox.expand(),
  );
}

class DiscoveryStackSettings extends StatelessWidget {
  const DiscoveryStackSettings({super.key});

  // MangaBaka 4024, Japanese front covers for the original volumes 1-4.
  static const previewUrls = [
    'https://cdn.mangabaka.dev/imgproxy/plain/x350@1/aHR0cHM6Ly9pbWFnZXMubWFuZ2FiYWthLmRldi9mL2YvYS84LzkvZi8zLzIvZmUwNi80NTg1L2JiMjcvZjc1YzBiYjQ0ZDg3',
    'https://cdn.mangabaka.dev/imgproxy/plain/x350@1/aHR0cHM6Ly9pbWFnZXMubWFuZ2FiYWthLmRldi85L2UvYy84LzEvYi9jL2IvMzZhNS80M2IwLzhlOWQvMjVjZjFiMDI2MWE2',
    'https://cdn.mangabaka.dev/imgproxy/plain/x350@1/aHR0cHM6Ly9pbWFnZXMubWFuZ2FiYWthLmRldi9kL2UvNi83L2YvMS9mLzUvM2YwNy80MjFlLzhjYTUvYmNjZDhhN2QyMDU2',
    'https://cdn.mangabaka.dev/imgproxy/plain/x350@1/aHR0cHM6Ly9pbWFnZXMubWFuZ2FiYWthLmRldi8zL2YvMS80L2EvOC9lL2QvODExNi80NWE2L2IwNjMvZDBjOTFlYmQ2NDFj',
  ];

  @override
  Widget build(BuildContext context) {
    final settings = SettingsManager();
    final colors = context.colors;
    final theme = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => LayoutBuilder(
        builder: (context, size) {
          final sideBySide =
              size.maxWidth >= 300 &&
              MediaQuery.textScalerOf(context).scale(14) <= 22;
          final width = sideBySide
              ? math.min(222.0, (size.maxWidth - 12) / 2)
              : math.min(250.0, size.maxWidth);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _t('collection_stacks').toUpperCase(),
                style: theme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                _t('discovery_stack_style_description'),
                style: theme.bodyMedium,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final style in DiscoveryStackStyle.values)
                    SizedBox(
                      width: width,
                      child: Semantics(
                        button: true,
                        selected: settings.discoveryStackStyle == style,
                        inMutuallyExclusiveGroup: true,
                        child: Material(
                          color: colors.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: settings.discoveryStackStyle == style
                                  ? colors.accentOn(colors.surface, minimum: 3)
                                  : context.colors.textMuted.withValues(
                                      alpha: .35,
                                    ),
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => settings.setDiscoveryStackStyle(style),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          _t(
                                            'discovery_stack_style_${style.name}',
                                          ),
                                          style: theme.titleSmall,
                                        ),
                                      ),
                                      if (settings.discoveryStackStyle == style)
                                        const Icon(
                                          Icons.check_rounded,
                                          size: 20,
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  ExcludeSemantics(
                                    child: StackCardPresentation(
                                      style: style,
                                      width: width - 16,
                                      title: 'Attack on Titan',
                                      creator: _t(
                                        'discovery_stack_style_sample',
                                      ),
                                      metadata:
                                          '4 volumes · ${_count('stack_one_save', 1)}',
                                      covers: [
                                        for (final (index, url)
                                            in previewUrls.indexed)
                                          StackCover(index + 1, url),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
