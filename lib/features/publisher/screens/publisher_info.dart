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

class _PublisherAbout extends StatelessWidget {
  const _PublisherAbout({required this.detail, required this.service});

  final PublisherDetails detail;
  final PublisherDiscoveryService service;

  @override
  Widget build(BuildContext context) {
    final publisher = detail.card;
    final fields = <(String, String)>[
      if (publisher.country case final country?) ('Country', country),
      if (publisher.languages.isNotEmpty)
        (
          'Publication languages',
          publisher.languages.map(_languageName).join(', '),
        ),
      if (detail.aliases.isNotEmpty) ('Aliases', detail.aliases.join(', ')),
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
            detail.links.isNotEmpty)
          _InfoBlock(
            title: 'About',
            children: [
              if (detail.description case final description?) Text(description),
              if (detail.note case final note?) Text(note),
              for (final (label, value) in fields) _LabeledValue(label, value),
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
        if (detail.parent case final parent?)
          _PublisherRelations(
            title: 'Parent publisher',
            publishers: [parent],
            service: service,
          ),
        if (detail.imprints.isNotEmpty)
          _PublisherRelations(
            title: 'Imprints',
            publishers: detail.imprints,
            service: service,
          ),
      ],
    );
  }
}

class _PublisherRelations extends StatelessWidget {
  const _PublisherRelations({
    required this.title,
    required this.publishers,
    required this.service,
  });

  final String title;
  final List<PublisherCard> publishers;
  final PublisherDiscoveryService service;

  @override
  Widget build(BuildContext context) => _InfoBlock(
    title: title,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final publisher in publishers)
            ActionChip(
              label: Text(
                publisher.sharedCount == null
                    ? publisher.name
                    : '${publisher.name} · ${_number(publisher.sharedCount!)} shared',
              ),
              onPressed: () => _openPublisher(context, publisher, service),
            ),
        ],
      ),
    ],
  );
}

class _PublisherCharts extends StatelessWidget {
  const _PublisherCharts({required this.stats, required this.service});
  final PublisherStats stats;
  final PublisherDiscoveryService service;

  @override
  Widget build(BuildContext context) {
    final values = <(String, String)>[
      (
        'Total series',
        stats.total == null ? 'Unavailable' : _number(stats.total!),
      ),
      if (stats.tagged case final tagged?) ('Tagged series', _number(tagged)),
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
      if (stats.adaptations case final count?)
        ('Series with anime adaptations', _number(count)),
      if (stats.first case final first?)
        ('Earliest publication start', '$first'),
      if (stats.last case final last?) ('Latest publication start', '$last'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _InfoBlock(
          title: 'Catalogue overview',
          children: [
            const Text(
              'Statistics cover the whole publisher catalogue. Series shelves follow your content preferences.',
            ),
            Wrap(
              spacing: 22,
              runSpacing: 10,
              children: [
                for (final (label, value) in values)
                  SizedBox(width: 182, child: _LabeledValue(label, value)),
              ],
            ),
          ],
        ),
        LayoutBuilder(
          builder: (context, bounds) {
            final width = bounds.maxWidth >= 730
                ? (bounds.maxWidth - 16) / 2
                : bounds.maxWidth;
            return Wrap(
              spacing: 16,
              runSpacing: 0,
              children: [
                for (final chart in PublisherChart.values)
                  SizedBox(
                    width: width,
                    child: _PublisherChart(stats: stats, chart: chart),
                  ),
              ],
            );
          },
        ),
        if (stats.shared.isNotEmpty)
          _PublisherRelations(
            title: 'Shared catalogue',
            publishers: stats.shared,
            service: service,
          ),
      ],
    );
  }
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
    final isDecades = chart == PublisherChart.decades;
    return _InfoBlock(
      title: chart.label,
      children: [
        if (buckets == null)
          const Text('Unavailable')
        else if (buckets.isEmpty)
          const Text('No data')
        else ...[
          if (chart.tagged)
            const Text(
              'Percent of tagged series. A series may have multiple tags.',
            ),
          if (isDecades)
            _DecadeBars(stats: stats, buckets: buckets)
          else
            for (final bucket in buckets) _bar(context, bucket, buckets),
        ],
      ],
    );
  }

  Widget _bar(
    BuildContext context,
    PublisherStatBucket bucket,
    List<PublisherStatBucket> buckets,
  ) {
    final share = stats.share(chart, bucket);
    final catalog = chart.tagged ? bucket.catalogShare : null;
    final maxCount = buckets.map((item) => item.count).fold(0, math.max);
    final proportion = share ?? (maxCount == 0 ? 0.0 : bucket.count / maxCount);
    final label = _label(bucket);
    final values = [
      _number(bucket.count),
      if (share != null) _percent(share),
      if (catalog != null) '${_percent(catalog)} across MangaBaka',
    ].join(' · ');
    final colors = context.colors;
    return Semantics(
      label: '$label, $values',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text(label),
              Text(values, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              minHeight: 6,
              value: proportion,
              color: colors.accentOn(colors.surfaceRaised, minimum: 3),
              backgroundColor: colors.surfaceRaised,
            ),
          ),
        ],
      ),
    );
  }
}

class _DecadeBars extends StatelessWidget {
  const _DecadeBars({required this.stats, required this.buckets});
  final PublisherStats stats;
  final List<PublisherStatBucket> buckets;

  String _decadeShare(PublisherStatBucket bucket) {
    final share = stats.share(PublisherChart.decades, bucket);
    return share == null ? '' : ', ${_percent(share)}';
  }

  @override
  Widget build(BuildContext context) {
    final max = buckets.map((bucket) => bucket.count).fold(0, math.max);
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final bucket in buckets)
                Semantics(
                  label:
                      '${bucket.label}, ${_number(bucket.count)} series${_decadeShare(bucket)}',
                  excludeSemantics: true,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: Column(
                      children: [
                        Text(
                          _number(bucket.count),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 4),
                        Container(
                          width: 23,
                          height: max == 0 ? 0 : bucket.count / max * 86,
                          decoration: BoxDecoration(
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4),
                            ),
                            color: colors.accentOn(
                              colors.surfaceRaised,
                              minimum: 3,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          bucket.label,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _InfoBlock extends StatelessWidget {
  const _InfoBlock({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ...children,
          ],
        ),
      ),
    ),
  );
}

class _LabeledValue extends StatelessWidget {
  const _LabeledValue(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      Text(value, style: Theme.of(context).textTheme.titleSmall),
    ],
  );
}
