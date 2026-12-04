part of 'publisher_screens.dart';

String _languageName(String code) {
  const variants = {
    'zh-Hans': 'Chinese, simplified',
    'zh-Hant': 'Chinese, traditional',
    'zh-Hans-CN': 'Chinese, simplified (China)',
    'zh-Hant-TW': 'Chinese, traditional (Taiwan)',
    'zh-Hant-HK': 'Chinese, traditional (Hong Kong)',
    'zh-hk': 'Chinese (Hong Kong)',
    'yue-Hant-HK': 'Cantonese (Hong Kong)',
    'zh-Latn': 'Chinese, romanized',
    'yue-Latn': 'Cantonese, romanized',
    'ja-Latn': 'Japanese, romanized',
    'ko-Latn': 'Korean, romanized',
  };
  return variants[code] ?? filterLanguageLabel(LocalizationService(), code);
}

class _PublisherLanguages extends StatelessWidget {
  const _PublisherLanguages(this.languages);

  final List<String> languages;

  @override
  Widget build(BuildContext context) {
    final codes = languages
        .where(PublisherDiscoveryService.supportedLanguages.contains)
        .toSet()
        .toList();
    if (codes.isEmpty) return const SizedBox.shrink();
    final textStyle = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(color: context.colors.text);
    return Semantics(
      label: codes.map(_languageName).join(', '),
      excludeSemantics: true,
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final label in [
            ...codes.take(3).map((code) => code.toUpperCase()),
            if (codes.length > 3) '+${codes.length - 3}',
          ])
            DecoratedBox(
              decoration: BoxDecoration(
                color: context.colors.surfaceRaised,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Text(label, style: textStyle),
              ),
            ),
        ],
      ),
    );
  }
}

class _PublisherAbout extends StatelessWidget {
  const _PublisherAbout({required this.detail});

  final PublisherDetails detail;

  @override
  Widget build(BuildContext context) {
    final fields = <(String, String)>[
      if (detail.founded case final founded?) ('Founded', founded),
      if (detail.closed case final closed?) ('Closed', closed),
      if (detail.subtype case final subtype?)
        ('Publishing', _capitalized(subtype)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (fields.isNotEmpty ||
            detail.description != null ||
            detail.note != null ||
            detail.links.isNotEmpty ||
            detail.aliases.isNotEmpty)
          _InfoBlock(
            title: 'About',
            children: [
              if (detail.description case final description?) Text(description),
              if (detail.note case final note?) Text(note),
              if (fields.isNotEmpty)
                Wrap(
                  spacing: 20,
                  runSpacing: 8,
                  children: [
                    for (final (label, value) in fields)
                      _LabeledValue(label, value),
                  ],
                ),
              if (detail.aliases.isNotEmpty) ...[
                const Text('Also known as'),
                _ExpandableInfoList(
                  count: detail.aliases.length,
                  item: (_, index) => Text(detail.aliases[index]),
                ),
              ],
              if (detail.links.isNotEmpty)
                Wrap(
                  spacing: 8,
                  children: [
                    for (final url in detail.links)
                      TextButton.icon(
                        onPressed: () async {
                          final opened = await ExternalUrlLauncher.launchUri(
                            url,
                          );
                          if (!opened && context.mounted) {
                            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                              SnackBar(content: Text(_t('failed_to_load'))),
                            );
                          }
                        },
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: Text(url.host),
                      ),
                  ],
                ),
            ],
          ),
      ],
    );
  }
}

class _ExpandableInfoList extends StatefulWidget {
  const _ExpandableInfoList({
    super.key,
    required this.count,
    required this.item,
    this.onReveal,
  });

  final void Function(int from, int to)? onReveal;

  final int count;
  final IndexedWidgetBuilder item;

  @override
  State<_ExpandableInfoList> createState() => _ExpandableInfoListState();
}

class _ExpandableInfoListState extends State<_ExpandableInfoList>
    with AutomaticKeepAliveClientMixin<_ExpandableInfoList> {
  int _limit = PublisherDiscoveryService.relationshipBatchSize;

  @override
  bool get wantKeepAlive =>
      _limit > PublisherDiscoveryService.relationshipBatchSize;

  void _showMore() {
    final next = widget.onReveal == null
        ? widget.count
        : math.min(
            _limit + PublisherDiscoveryService.relationshipBatchSize,
            widget.count,
          );
    widget.onReveal?.call(_limit, next);
    setState(() => _limit = next);
    updateKeepAlive();
  }

  void _showLess() {
    setState(() => _limit = PublisherDiscoveryService.relationshipBatchSize);
    updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      spacing: 4,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < math.min(widget.count, _limit); i++)
          widget.item(context, i),
        if (widget.count > PublisherDiscoveryService.relationshipBatchSize)
          Wrap(
            spacing: 8,
            children: [
              if (_limit < widget.count)
                TextButton(onPressed: _showMore, child: Text(_t('show_more'))),
              if (wantKeepAlive)
                TextButton(onPressed: _showLess, child: Text(_t('show_less'))),
            ],
          ),
      ],
    );
  }
}

class _PublisherRelations extends StatefulWidget {
  const _PublisherRelations({
    super.key,
    required this.title,
    required this.publishers,
    required this.service,
  });

  final String title;
  final List<PublisherCard> publishers;
  final PublisherDiscoveryService service;

  @override
  State<_PublisherRelations> createState() => _PublisherRelationsState();
}

class _PublisherRelationsState extends State<_PublisherRelations> {
  final _cards = <int, PublisherCard>{};
  final _requested = <int>{};
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load(0, PublisherDiscoveryService.relationshipBatchSize));
  }

  @override
  void didUpdateWidget(_PublisherRelations oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service ||
        !listEquals(oldWidget.publishers, widget.publishers)) {
      _generation++;
      _cards.clear();
      _requested.clear();
      unawaited(_load(0, PublisherDiscoveryService.relationshipBatchSize));
    }
  }

  Future<void> _load(int from, int to) async {
    final generation = _generation;
    final refs = widget.publishers
        .skip(from)
        .take(to - from)
        .where((ref) => _requested.add(ref.id))
        .toList();
    if (refs.isEmpty) return;
    bool current() => mounted && _generation == generation;
    final resolved = await widget.service.relationshipCards(
      refs,
      isCurrent: current,
    );
    if (!current()) return;
    setState(() => _cards.addAll(resolved));
  }

  String? _countryFlag(String? country) {
    if (country == null ||
        !RegExp(r'^[A-Z]{2}$').hasMatch(country) ||
        country == 'ZZ') {
      return null;
    }
    return String.fromCharCodes(
      country.codeUnits.map((letter) => 0x1f1e6 + letter - 65),
    );
  }

  @override
  Widget build(BuildContext context) => _InfoBlock(
    title: widget.title,
    children: [
      _ExpandableInfoList(
        key: ValueKey(_generation),
        count: widget.publishers.length,
        onReveal: _load,
        item: (context, index) {
          final reference = widget.publishers[index];
          final publisher = _cards[reference.id] ?? reference;
          final shared = reference.sharedCount;
          final country = publisher.country ?? reference.country;
          final flag = _countryFlag(country);
          final languages = {
            ...reference.languages,
            ...publisher.languages,
          }.toList();
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            dense: true,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            leading: _PublisherLogo(publisher, width: 40, height: 40),
            title: Text(reference.name),
            subtitle: shared == null && country == null && languages.isEmpty
                ? null
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      if (shared != null || country != null)
                        Wrap(
                          spacing: 6,
                          runSpacing: 3,
                          children: [
                            if (shared != null)
                              Text('${_number(shared)} shared'),
                            if (country != null)
                              Text([?flag, country].join(' ')),
                          ],
                        ),
                      _PublisherLanguages(languages),
                    ],
                  ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openPublisher(context, publisher, widget.service),
          );
        },
      ),
    ],
  );
}

class _PublisherCharts extends StatelessWidget {
  const _PublisherCharts({required this.stats});
  final PublisherStats stats;

  @override
  Widget build(BuildContext context) {
    final values = <(String, String)>[
      (
        'Total series',
        stats.total == null ? 'Unavailable' : _number(stats.total!),
      ),
      (
        'Average community score',
        stats.average == null
            ? 'Unavailable'
            : '${stats.average!.toStringAsFixed(1)} / 100',
      ),
      (
        'Approximate median popularity rank',
        stats.medianRank == null
            ? 'Unavailable'
            : '#${_number(stats.medianRank!.round())}',
      ),
      (
        'Ranked series',
        stats.ranked == null ? 'Unavailable' : _number(stats.ranked!),
      ),
      (
        'Series with anime adaptations',
        stats.adaptations == null ? 'Unavailable' : _number(stats.adaptations!),
      ),
      (
        'Publication start years',
        switch ((stats.first, stats.last)) {
          (final int first, final int last) when first == last => '$first',
          (final int first, final int last) => '$first–$last',
          (final int first, _) => 'From $first',
          (_, final int last) => 'Through $last',
          _ => 'Unavailable',
        },
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _InfoBlock(
          title: 'Catalogue overview',
          children: [
            LayoutBuilder(
              builder: (context, bounds) {
                final count = (bounds.maxWidth / 142).floor().clamp(1, 3);
                const gutter = 14.0;
                final width = (bounds.maxWidth - gutter * (count - 1)) / count;
                return Wrap(
                  spacing: gutter,
                  runSpacing: 14,
                  children: [
                    for (final (label, value) in values)
                      SizedBox(
                        width: width,
                        child: _LabeledValue(label, value, headline: true),
                      ),
                  ],
                );
              },
            ),
            Text(
              'Statistics cover the whole publisher catalogue. Series shelves follow your content preferences.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (stats.tagged case final tagged?)
              Text(
                '${_number(tagged)} tagged series',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
        _InfoColumns(
          children: [
            for (final chart in [
              PublisherChart.knownFor,
              PublisherChart.decades,
              PublisherChart.genres,
              PublisherChart.audience,
              PublisherChart.rating,
              PublisherChart.media,
              PublisherChart.status,
            ])
              _PublisherChart(stats: stats, chart: chart),
          ],
        ),
      ],
    );
  }
}

class _InfoColumns extends StatelessWidget {
  const _InfoColumns({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final largeText = MediaQuery.textScalerOf(context).scale(14) > 21;
      const gap = 24.0;
      final width = !largeText && bounds.maxWidth >= 750
          ? (bounds.maxWidth - gap) / 2
          : bounds.maxWidth;
      return Wrap(
        spacing: gap,
        children: [
          for (final child in children)
            SizedBox(key: child.key, width: width, child: child),
        ],
      );
    },
  );
}

String _capitalized(String value) => value.isEmpty
    ? value
    : '${value[0].toUpperCase()}${value.substring(1).replaceAll('_', ' ')}';

String _percent(double value) => NumberFormat('0.#%').format(value);

class _PublisherChart extends StatelessWidget {
  const _PublisherChart({required this.stats, required this.chart});
  final PublisherStats stats;
  final PublisherChart chart;

  String _label(PublisherStatBucket bucket) {
    if (chart.tagged || chart == PublisherChart.decades) return bucket.label;
    final key = switch (chart) {
      PublisherChart.media => 'type_${bucket.label}',
      PublisherChart.status => 'status_${bucket.label}',
      PublisherChart.rating => 'content_rating_${bucket.label}',
      _ => bucket.label,
    };
    final translated = _t(key);
    return translated == key ? _capitalized(bucket.label) : translated;
  }

  @override
  Widget build(BuildContext context) {
    final buckets = stats.charts[chart];
    return _InfoBlock(
      title: chart.label,
      children: [
        if (buckets == null)
          const Text('Unavailable')
        else if (buckets.isEmpty)
          const Text('No data')
        else if (chart == PublisherChart.decades)
          _DecadeBars(buckets: buckets)
        else if (chart.tagged) ...[
          const Text(
            'Share of tagged series. A series can have multiple tags.',
          ),
          if (buckets.any((bucket) => bucket.catalogShare != null))
            const Text('Marker shows the MangaBaka catalogue share.'),
          _ExpandableInfoList(
            count: buckets.length,
            item: (context, index) => _tagRow(context, buckets[index]),
          ),
        ] else
          _distribution(context, buckets),
      ],
    );
  }

  Widget _distribution(
    BuildContext context,
    List<PublisherStatBucket> buckets,
  ) {
    final total = stats.total;
    final reported = buckets.fold(0, (sum, bucket) => sum + bucket.count);
    final distinct =
        buckets.map((bucket) => bucket.label).toSet().length == buckets.length;
    final valid = distinct && total != null && reported <= total;
    final remaining = valid ? total - reported : 0;
    final track = context.colors.surfaceRaised;
    final colors = [
      for (final bucket in buckets)
        MbPalette.ensureContrast(
          _categoryColor(bucket.label),
          track,
          minimum: 3,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (valid && total > 0)
          ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 10,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, bucket) in buckets.indexed)
                      if (bucket.count > 0)
                        Expanded(
                          flex: bucket.count,
                          child: ColoredBox(color: colors[index]),
                        ),
                    if (remaining > 0)
                      Expanded(
                        flex: remaining,
                        child: ColoredBox(color: track),
                      ),
                  ],
                ),
              ),
            ),
          )
        else
          Text(
            valid
                ? 'No series'
                : 'Reported counts · catalogue share unavailable',
          ),
        _ExpandableInfoList(
          count: buckets.length,
          item: (context, index) {
            final bucket = buckets[index];
            final share = valid ? stats.share(chart, bucket) : null;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors[index],
                      shape: BoxShape.circle,
                    ),
                    child: const SizedBox.square(dimension: 8),
                  ),
                ),
                Expanded(
                  child: _ChartLabel(
                    _label(bucket),
                    [
                      _number(bucket.count),
                      if (share != null) _percent(share),
                    ].join(' · '),
                  ),
                ),
              ],
            );
          },
        ),
        if (remaining > 0)
          _ChartLabel('Not classified in this response', _number(remaining)),
      ],
    );
  }

  Color _categoryColor(String key) {
    final value = switch (chart) {
      PublisherChart.rating => switch (key) {
        'safe' => 0xFF22C55E,
        'suggestive' => 0xFFFACC15,
        'erotica' => 0xFFF97316,
        'pornographic' => 0xFFEF4444,
        _ => 0xFF64748B,
      },
      PublisherChart.media => switch (key) {
        'manga' => 0xFF5360D8,
        'manhua' => 0xFF13845C,
        'manhwa' => 0xFFD88A0C,
        'novel' => 0xFFE55398,
        'oel' => 0xFF169AB3,
        'other' => 0xFF9952CF,
        _ => 0xFF64748B,
      },
      _ => switch (key) {
        'completed' => 0xFF299465,
        'releasing' => 0xFF3185D3,
        'upcoming' => 0xFF9460CE,
        'hiatus' => 0xFFD98B17,
        'cancelled' => 0xFFDC4D56,
        _ => 0xFF64748B,
      },
    };
    return Color(value);
  }

  Widget _tagRow(BuildContext context, PublisherStatBucket bucket) {
    final share = stats.share(chart, bucket);
    final catalogue = bucket.catalogShare;
    final value = share == null
        ? '${_number(bucket.count)} series'
        : _percent(share);
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: [
        bucket.label,
        '${_number(bucket.count)} series',
        if (share != null) '${_percent(share)} of publisher tagged series',
        if (catalogue != null)
          '${_percent(catalogue)} of catalogue tagged series',
      ].join(', '),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            _ChartLabel(bucket.label, value),
            if (share != null || catalogue != null)
              SizedBox(
                height: 12,
                child: Stack(
                  alignment: AlignmentDirectional.centerStart,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: share ?? 0,
                        minHeight: 6,
                        backgroundColor: context.colors.surfaceRaised,
                        color: context.colors.accentOn(
                          context.colors.surfaceRaised,
                          minimum: 3,
                        ),
                      ),
                    ),
                    if (catalogue != null)
                      Align(
                        alignment: AlignmentDirectional(catalogue * 2 - 1, 0),
                        child: Container(
                          width: 4,
                          height: 12,
                          decoration: BoxDecoration(
                            color: context.colors.text,
                            border: Border.all(color: context.colors.surface),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ChartLabel extends StatelessWidget {
  const _ChartLabel(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    spacing: 10,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(label),
      Text(value, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

class _DecadeBars extends StatelessWidget {
  const _DecadeBars({required this.buckets});
  final List<PublisherStatBucket> buckets;

  @override
  Widget build(BuildContext context) {
    final max = buckets.map((bucket) => bucket.count).fold(0, math.max);
    final colors = context.colors;
    final style = Theme.of(context).textTheme.bodySmall;
    return LayoutBuilder(
      builder: (context, bounds) {
        final minWidth = MediaQuery.textScalerOf(context).scale(46);
        final width = math.max(minWidth, bounds.maxWidth / buckets.length);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final bucket in buckets)
                Semantics(
                  label: '${bucket.label}, ${_number(bucket.count)} series',
                  excludeSemantics: true,
                  child: SizedBox(
                    width: width,
                    child: Column(
                      spacing: 4,
                      children: [
                        Text(
                          _number(bucket.count),
                          style: style,
                          textAlign: TextAlign.center,
                        ),
                        Container(
                          width: math.min(width * .64, 50),
                          height: max == 0 ? 0 : bucket.count / max * 108,
                          decoration: BoxDecoration(
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4),
                            ),
                            color: colors.accentOn(colors.surface, minimum: 3),
                          ),
                        ),
                        Text(
                          bucket.label,
                          style: style,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _InfoBlock extends StatelessWidget {
  const _InfoBlock({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Divider(
          height: 1,
          color: context.colors.textMuted.withValues(alpha: .24),
        ),
        Semantics(
          header: true,
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        ...children,
      ],
    ),
  );
}

class _LabeledValue extends StatelessWidget {
  const _LabeledValue(this.label, this.value, {this.headline = false});
  final String label;
  final String value;
  final bool headline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: headline ? theme.titleLarge : theme.titleSmall),
        Text(label, style: theme.bodySmall),
      ],
    );
  }
}
