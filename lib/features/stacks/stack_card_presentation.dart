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
    this.onTap,
  });

  final DiscoveryStackStyle style;
  final double width;
  final String title;
  final String creator;
  final String metadata;
  final Iterable<StackCover> covers;
  final VoidCallback? onTap;

  static double height(
    BuildContext context,
    double width,
    DiscoveryStackStyle style,
  ) {
    final text = Theme.of(context).textTheme;
    final artwork = style == DiscoveryStackStyle.fanned
        ? _fanHeight(width)
        : (width - 36) * 3 / 8;
    return artwork +
        (style == DiscoveryStackStyle.fanned ? 24 : 45) +
        _lineHeight(context, text.titleMedium!) * 2 +
        _lineHeight(context, text.bodySmall!) * 3;
  }

  static double _fanHeight(double width) => (width * .57).clamp(66.0, 128.0);

  @override
  Widget build(BuildContext context) {
    final valid = <String, StackCover>{};
    for (final cover in covers) {
      final url = cover.url;
      if (url != null && ExternalUrlLauncher.parseHttpsUrl(url) != null) {
        valid.putIfAbsent(url, () => cover);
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
                ? _fan(context, available)
                : Row(
                    spacing: 4,
                    children: [
                      for (var i = 0; i < 4; i++)
                        Expanded(
                          child: AspectRatio(
                            aspectRatio: 2 / 3,
                            child: LayoutBuilder(
                              builder: (_, size) => _cover(
                                context,
                                i < available.length ? available[i].url : null,
                                size.maxWidth,
                                size.maxHeight,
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
          if (creator.isNotEmpty)
            Text(
              creator,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.bodySmall,
            ),
          Text(
            metadata,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.bodySmall,
          ),
        ],
      ),
    );
    return SizedBox(
      width: width,
      child: Material(
        color: fanned ? Colors.transparent : context.colors.surfaceRaised,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: content),
      ),
    );
  }

  Widget _fan(BuildContext context, List<StackCover> available) {
    final height = _fanHeight(width);
    final baseHeight = height - 14;
    final baseWidth = baseHeight / 1.5;
    if (available.isEmpty) {
      return SizedBox(
        height: height,
        child: Center(child: _cover(context, null, baseWidth, baseHeight)),
      );
    }

    final step = math
        .min(baseWidth * .48, (width - baseWidth - 24) / 3)
        .clamp(0.0, baseWidth);
    final count = available.length;
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, bounds) => Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            for (var i = count - 1; i >= 0; i--)
              Positioned(
                left:
                    (bounds.maxWidth - baseWidth + step * (count - 1)) / 2 -
                    step * i,
                top: 5 + i * 1.4,
                width: baseWidth,
                height: baseHeight,
                child: Transform.rotate(
                  angle: -i * .055,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      boxShadow: [
                        BoxShadow(
                          color: context.colors.text.withValues(alpha: .18),
                          blurRadius: 3,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    child: MbCover(
                      url: available[i].url!,
                      width: baseWidth,
                      height: baseHeight,
                      radius: 7,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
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
