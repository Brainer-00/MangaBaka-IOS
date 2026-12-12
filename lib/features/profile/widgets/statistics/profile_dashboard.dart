import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/theme/catalogue_chart_colors.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/profile/services/profile_metrics.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

String _t(String key) => LocalizationService().translate(key);
String _value(num? value, [String suffix = '']) => value == null
    ? '—'
    : '${NumberFormat.decimalPatternDigits(decimalDigits: value == value.round() ? 0 : 1).format(value)}$suffix';

class ProfileSectionTitle extends StatelessWidget {
  const ProfileSectionTitle(this.label, {this.action, super.key});

  final String label;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(_t(label), style: Theme.of(context).textTheme.titleLarge),
      ),
      ?action,
    ],
  );
}

class ProfileNumbers extends StatelessWidget {
  const ProfileNumbers(this.metrics, {super.key});

  final ProfileMetrics? metrics;

  @override
  Widget build(BuildContext context) {
    final m = metrics;
    final values = <(String, String, IconData)>[
      (
        'profile_total_series',
        _value(m?.entries.length),
        Icons.auto_stories_outlined,
      ),
      ('profile_chapters', _value(m?.chapters), Icons.menu_book_outlined),
      (
        'profile_volumes',
        _value(m?.volumes),
        Icons.collections_bookmark_outlined,
      ),
      ('profile_mean_score', _value(m?.meanScore), Icons.star_rounded),
      ('profile_completion', _value(m?.completionRate, '%'), Icons.task_alt),
      ('profile_finished', _value(m?.finishedRate, '%'), Icons.flag_outlined),
      ('profile_rereads', _value(m?.rereads), Icons.repeat),
      (
        'profile_library_age',
        _value(m?.libraryAge),
        Icons.calendar_today_outlined,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
        final columns = constraints.maxWidth >= 660 && !largeText
            ? 4
            : constraints.maxWidth >= 305 && !largeText
            ? 2
            : 1;
        const gap = 8.0;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (label, value, icon) in values)
              SizedBox(
                width: (constraints.maxWidth - gap * (columns - 1)) / columns,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.colors.surface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      spacing: 9,
                      children: [
                        Icon(
                          icon,
                          size: 19,
                          color: icon == Icons.star_rounded
                              ? const Color(0xFFFBD24B)
                              : context.colors.textMuted,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _t(label),
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                              Text(
                                value,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class ProfileHeatmap extends StatefulWidget {
  const ProfileHeatmap({super.key, required this.days});
  final Map<DateTime, int>? days;

  @override
  State<ProfileHeatmap> createState() => _ProfileHeatmapState();
}

class _ProfileHeatmapState extends State<ProfileHeatmap> {
  DateTime? _selection;

  @override
  void didUpdateWidget(ProfileHeatmap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.days != widget.days) _selection = null;
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.days;
    if (days == null || days.isEmpty) {
      return Text(_t('profile_heatmap_unavailable'));
    }
    // Render reported dates only. A missing day is not silently classified as zero.
    final sorted = days.keys.toList()..sort();
    final last = sorted.last;
    final beginning = last.subtract(const Duration(days: 365));
    final start = beginning.isAfter(sorted.first) ? beginning : sorted.first;
    final firstMonday = start.subtract(Duration(days: start.weekday - 1));
    final weeks = last.difference(firstMonday).inDays ~/ 7 + 1;
    final maximum = days.values.fold(1, math.max);
    final levels = [
      context.colors.surfaceRaised,
      if (Theme.of(context).brightness == Brightness.dark) ...const [
        Color(0xFF1E5B37),
        Color(0xFF28864C),
        Color(0xFF49AF6D),
        Color(0xFF79DA98),
      ] else ...const [
        Color(0xFFACD9B8),
        Color(0xFF69B885),
        Color(0xFF328650),
        Color(0xFF17603A),
      ],
    ];
    final dateLabel = MaterialLocalizations.of(context);
    String label(DateTime date) => dateLabel.formatFullDate(date);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(
          _t('profile_heatmap_public'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Row(
          children: [
            Column(
              children: [
                const SizedBox(height: 20),
                for (var day = 0; day < 7; day++)
                  SizedBox(
                    height: 20,
                    child: Text(
                      day.isEven ? dateLabel.narrowWeekdays[(day + 1) % 7] : '',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Row(
                  children: [
                    for (var week = 0; week < weeks; week++)
                      _week(
                        context,
                        firstMonday.add(Duration(days: 7 * week)),
                        week,
                        days,
                        levels,
                        maximum,
                        label,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 5,
          children: [
            Text(_t('profile_heatmap_less')),
            for (final color in levels)
              Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            Text(_t('profile_heatmap_more')),
          ],
        ),
        if (_selection case final date?)
          Text(
            '${label(date)} · ${_t('profile_updates').replaceAll('{count}', '${days[date]}')}',
          ),
      ],
    );
  }

  Widget _week(
    BuildContext context,
    DateTime monday,
    int index,
    Map<DateTime, int> days,
    List<Color> colors,
    int maximum,
    String Function(DateTime) dateLabel,
  ) {
    final before = monday.subtract(const Duration(days: 7));
    final showMonth = index == 0 || before.month != monday.month;
    return SizedBox(
      width: 21,
      child: Column(
        children: [
          SizedBox(
            height: 20,
            child: showMonth
                ? OverflowBox(
                    minWidth: 0,
                    maxWidth: 58,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      DateFormat.MMM().format(monday),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  )
                : null,
          ),
          for (var i = 0; i < 7; i++)
            Builder(
              builder: (context) {
                final date = monday.add(Duration(days: i));
                final count = days[date];
                final level = count == null || count == 0
                    ? 0
                    : (4 * count / maximum).ceil();
                return SizedBox(
                  height: 20,
                  child: count == null
                      ? null
                      : Semantics(
                          button: true,
                          label: '${dateLabel(date)} · $count',
                          child: InkWell(
                            onTap: () => setState(() => _selection = date),
                            child: Container(
                              width: 16,
                              margin: const EdgeInsets.symmetric(vertical: 2),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(3),
                                color: colors[level],
                                border: _selection == date
                                    ? Border.all(
                                        color: context.colors.text,
                                        width: 2,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                        ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class ProfileDashboard extends StatelessWidget {
  const ProfileDashboard({
    super.key,
    required this.metrics,
    required this.heatmap,
    required this.open,
  });
  final ProfileMetrics metrics;
  final Map<DateTime, int>? heatmap;
  final ValueChanged<Series> open;

  @override
  Widget build(BuildContext context) {
    final m = metrics;
    String key(String prefix, String value) =>
        value.isEmpty ? _t('status_unknown') : _t('$prefix$value');
    final scores = m.count(
      (entry) => [
        if (entry.rating case final rating? when ProfileMetrics.isRated(rating))
          '${rating ~/ 10 * 10}',
      ],
    );
    final data = [
      (
        'profile_reading_state',
        m.count((e) => [e.state]),
        AppConstants.getColorForState,
        (String v) => key('', v),
      ),
      (
        'profile_score_distribution',
        <String, int>{
          if (scores.isNotEmpty)
            for (var lower = 0; lower <= 100; lower += 10)
              '$lower': scores['$lower'] ?? 0,
        },
        (String _) => const Color(0xFFFBD24B),
        (String v) => v == '100' ? v : '$v–<${int.parse(v) + 10}',
      ),
      (
        'profile_media_type',
        m.count((e) => [e.series.type.isEmpty ? 'unknown' : e.series.type]),
        (String v) => CatalogueChartColors.media[v],
        (String v) => key('type_', v),
      ),
      (
        'profile_content_rating',
        m.count((e) => [e.series.contentRating]),
        (String v) => CatalogueChartColors.contentRatings[v],
        (String v) => key('content_rating_', v),
      ),
      (
        'profile_publication_status',
        m.count((e) => [e.series.status.isEmpty ? 'unknown' : e.series.status]),
        (String v) => key('status_', v) == 'status_unknown'
            ? CatalogueChartColors.unknown
            : CatalogueChartColors.publication[v],
        (String v) => key('status_', v),
      ),
      (
        'profile_publication_year',
        m.count(
          (e) => [
            if (int.tryParse(e.series.year) case final y? when y > 0)
              '$y'
            else
              'unknown',
          ],
        ),
        (String _) => null,
        (String v) => v == 'unknown' ? _t('status_unknown') : v,
      ),
      (
        'profile_top_themes',
        m.count((e) => e.series.genres),
        (String _) => null,
        (String v) => v,
      ),
      (
        'profile_top_tags',
        m.count((e) => e.series.tags),
        (String _) => null,
        (String v) => v,
      ),
      (
        'profile_top_authors',
        m.count((e) => e.series.authors),
        (String _) => null,
        (String v) => v,
      ),
      (
        'profile_top_artists',
        m.count((e) => e.series.artists),
        (String _) => null,
        (String v) => v,
      ),
      (
        'profile_top_publishers',
        m.count((e) => e.series.publishers),
        (String _) => null,
        (String v) => v,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        const ProfileSectionTitle('profile_at_a_glance'),
        ProfileNumbers(m),
        _CategoryDonut(
          title: data[0].$1,
          counts: data[0].$2,
          color: data[0].$3,
          label: data[0].$4,
          order: AppConstants.libraryStates,
        ),
        const ProfileSectionTitle('profile_standouts'),
        for (final (label, entry, value) in [
          ('profile_highest', m.highest, _value(m.highest?.rating)),
          (
            'profile_most_reread',
            m.mostReread,
            _value(m.mostReread?.numberOfRereads),
          ),
          ('profile_longest', m.longest?.entry, _value(m.longest?.days)),
          ('profile_fastest', m.fastest?.entry, _value(m.fastest?.days)),
        ])
          if (entry == null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_t(label)),
              trailing: Text(value),
            )
          else
            CatalogueSeriesView(
              series: entry.series,
              builder: (context, series) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: MbCover(
                  url: series.coverUrl,
                  contentRating: series.contentRating,
                  width: 32,
                  height: 44,
                  radius: 4,
                  memCacheWidth: 70,
                ),
                title: Text(_t(label)),
                subtitle: Text(series.preferredTitle),
                trailing: Text(value),
                onTap: () => open(series),
              ),
            ),
        _line('profile_plan_count', m.planned),
        _line('profile_zero_progress', m.zeroProgress),
        _line(
          'profile_anime_share',
          m.knownPercentage((e) => e.series.hasAnime),
          '%',
        ),
        _line(
          'profile_licensed_share',
          m.knownPercentage((e) => e.series.isLicensed),
          '%',
        ),
        const ProfileSectionTitle('profile_rhythm'),
        _line('profile_average_days', m.averageDays),
        _line('profile_chapters_per_day', m.chaptersPerDay),
        ProfileHeatmap(days: heatmap),
        const ProfileSectionTitle('profile_growth'),
        Text(_t('profile_growth_unavailable')),
        for (var i = 1; i < data.length; i++) ...[
          if (i == 1) const ProfileSectionTitle('profile_distributions'),
          if (i == 6) const ProfileSectionTitle('profile_themes_and_tags'),
          if (i == 8) const ProfileSectionTitle('profile_familiar_names'),
          if (i == 2 || i == 3)
            _CategoryDonut(
              title: data[i].$1,
              counts: data[i].$2,
              color: data[i].$3,
              label: data[i].$4,
              order: i == 2
                  ? CatalogueChartColors.media.keys
                  : CatalogueChartColors.contentRatings.keys,
            )
          else
            _Distribution(
              key: ValueKey(data[i].$1),
              title: data[i].$1,
              values: data[i].$2,
              color: data[i].$3,
              label: data[i].$4,
              chronological: i == 1 || i == 5,
            ),
        ],
        Row(
          children: [
            const Expanded(
              child: ProfileSectionTitle('profile_score_comparison'),
            ),
            IconButton(
              tooltip: _t('profile_metrics_info'),
              icon: const Icon(Icons.info_outline),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (dialog) => AlertDialog(
                  title: Text(_t('profile_metrics_info')),
                  content: SingleChildScrollView(
                    child: Text(_t('profile_metric_definitions')),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: Text(_t('mix_picker_done')),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        Text(
          _t('profile_score_comparison_detail'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        _ScoreComparison(entries: m.entries, open: open),
      ],
    );
  }

  Widget _line(String label, num? value, [String suffix = '']) => Row(
    children: [
      Expanded(child: Text(_t(label))),
      Text(_value(value, suffix)),
    ],
  );
}

class _Distribution extends StatefulWidget {
  const _Distribution({
    super.key,
    required this.title,
    required this.values,
    required this.color,
    required this.label,
    required this.chronological,
  });

  final String title;
  final Map<String, int> values;
  final Color? Function(String) color;
  final String Function(String) label;
  final bool chronological;

  @override
  State<_Distribution> createState() => _DistributionState();
}

class _DistributionState extends State<_Distribution> {
  String? _selected;

  Color _color(BuildContext context, String key) {
    final palette = CatalogueChartColors.categorical;
    final value =
        widget.color(key) ??
        (widget.chronological
            ? const Color(0xFF5360D8)
            : palette[key.toLowerCase().codeUnits.fold(
                0,
                (sum, unit) => (31 * sum + unit) % palette.length,
              )]);
    if (widget.title == 'profile_score_distribution') return value;
    return MbPalette.ensureContrast(value, context.colors.surface, minimum: 3);
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.values.entries.toList()
      ..sort((a, b) {
        if (widget.chronological) {
          int lower(String key) => int.tryParse(key.split('–').first) ?? 9999;
          return lower(a.key).compareTo(lower(b.key));
        }
        final count = b.value.compareTo(a.value);
        return count == 0 ? a.key.compareTo(b.key) : count;
      });
    final maximum = widget.values.values.fold(1, math.max);
    final selected = widget.values.containsKey(_selected) ? _selected : null;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Text(
              _t(widget.title),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (rows.isEmpty)
              Text(_t('profile_no_measurements'))
            else if (widget.chronological)
              _histogram(context, rows, maximum)
            else
              for (final row in rows.take(10))
                _horizontalBar(context, row, maximum),
            if (!widget.chronological && rows.length > 10)
              Text(
                _t('profile_chart_top').replaceAll('{count}', '${rows.length}'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (selected != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  '${widget.label(selected)} · ${_seriesCount(widget.values[selected]!)}',
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _seriesCount(int count) =>
      _t('profile_chart_series_count').replaceAll('{count}', _value(count));

  void _select(String key) =>
      setState(() => _selected = _selected == key ? null : key);

  Widget _histogram(
    BuildContext context,
    List<MapEntry<String, int>> rows,
    int maximum,
  ) {
    final step = (maximum / 4).ceil();
    final top = step * math.min(4, (maximum / step).ceil());
    final ticks = [for (var value = top; value >= 0; value -= step) value];
    final textStyle = Theme.of(context).textTheme.labelSmall;
    final width = MediaQuery.textScalerOf(context).scale(52).clamp(48.0, 130.0);
    const height = 132.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Text(_t('profile_chart_series'), style: textStyle),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: SizedBox(
                height: height,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final tick in ticks)
                      Text(_value(tick), style: textStyle),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Stack(
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: height,
                      child: ExcludeSemantics(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            for (final _ in ticks)
                              Divider(
                                height: 1,
                                thickness: 1,
                                color: context.colors.border,
                              ),
                          ],
                        ),
                      ),
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final row in rows)
                          Semantics(
                            button: true,
                            selected: _selected == row.key,
                            label:
                                '${widget.label(row.key)}, ${_seriesCount(row.value)}',
                            child: InkWell(
                              key: ValueKey(row.key),
                              onTap: () => _select(row.key),
                              child: ExcludeSemantics(
                                child: SizedBox(
                                  width: width,
                                  child: Column(
                                    children: [
                                      SizedBox(
                                        height: height,
                                        child: Align(
                                          alignment: Alignment.bottomCenter,
                                          child: TweenAnimationBuilder<double>(
                                            tween: Tween(
                                              begin: 0,
                                              end: row.value / top,
                                            ),
                                            duration: AppMotion.durationOf(
                                              context,
                                              AppMotion.base,
                                            ),
                                            builder: (context, fraction, _) =>
                                                Container(
                                                  width: width * .65,
                                                  height: height * fraction,
                                                  decoration: BoxDecoration(
                                                    color: _color(
                                                      context,
                                                      row.key,
                                                    ),
                                                    borderRadius:
                                                        const BorderRadius.vertical(
                                                          top: Radius.circular(
                                                            4,
                                                          ),
                                                        ),
                                                    border: _selected == row.key
                                                        ? Border.all(
                                                            color: context
                                                                .colors
                                                                .text,
                                                            width: 2,
                                                          )
                                                        : null,
                                                  ),
                                                ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 2,
                                        ),
                                        child: Text(
                                          widget.label(row.key),
                                          style: textStyle,
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _horizontalBar(
    BuildContext context,
    MapEntry<String, int> row,
    int maximum,
  ) {
    return Semantics(
      button: true,
      selected: _selected == row.key,
      child: InkWell(
        key: ValueKey(row.key),
        onTap: () => _select(row.key),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 5,
            children: [
              Row(
                children: [
                  Expanded(child: Text(widget.label(row.key))),
                  Text(_value(row.value)),
                ],
              ),
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: row.value / maximum),
                duration: AppMotion.durationOf(context, AppMotion.base),
                builder: (context, value, _) => FractionallySizedBox(
                  widthFactor: value,
                  child: Container(
                    height: 12,
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(5),
                      ),
                      color: _color(context, row.key),
                      border: _selected == row.key
                          ? Border.all(color: context.colors.text, width: 2)
                          : null,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChartValuesTween<T> extends Tween<Map<String, T>> {
  _ChartValuesTween({
    required Map<String, T> end,
    required this.interpolate,
    this.keepDepartures = false,
  }) : super(end: end);

  final T Function(T?, T?, double) interpolate;
  final bool keepDepartures;

  @override
  Map<String, T> lerp(double t) {
    final first = begin ?? <String, T>{};
    final last = end!;
    if (t >= 1) return last;
    return {
      for (final key in {if (keepDepartures) ...first.keys, ...last.keys})
        key: interpolate(first[key], last[key], t),
    };
  }
}

typedef _ScorePoint = ({LibraryEntry entry, double personal, double community});

class _ScoreComparison extends StatefulWidget {
  const _ScoreComparison({required this.entries, required this.open});

  final List<LibraryEntry> entries;
  final ValueChanged<Series> open;

  @override
  State<_ScoreComparison> createState() => _ScoreComparisonState();
}

class _ScoreComparisonState extends State<_ScoreComparison> {
  String? _selectedId;
  late List<_ScorePoint> _points;
  late Map<String, _ScorePoint> _byId;
  late Map<String, Offset> _positions;
  late ScoreDomain _domain;

  @override
  void initState() {
    super.initState();
    _readScores();
  }

  @override
  void didUpdateWidget(_ScoreComparison oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.entries, widget.entries)) _readScores();
  }

  void _readScores() {
    final points = <_ScorePoint>[];
    for (final entry in widget.entries) {
      final personal = entry.rating?.toDouble();
      final community = entry.series.communityRating;
      if (personal != null &&
          ProfileMetrics.isRated(personal) &&
          community != null &&
          community >= 0 &&
          community <= 100) {
        points.add((entry: entry, personal: personal, community: community));
      }
    }
    _points = points;
    _byId = {for (final point in points) point.entry.series.id: point};
    _positions = {
      for (final point in points)
        point.entry.series.id: Offset(point.community, point.personal),
    };
    _domain = ScoreDomain.fit(
      _positions.values.expand((pair) => [pair.dx, pair.dy]),
    );
  }

  Future<void> _chooseScore() async {
    final points = _points;
    final auth = getIt.isRegistered<ProfileAuthService>()
        ? getIt<ProfileAuthService>()
        : null;
    final generation = auth?.libraryAuthorizationGeneration;
    bool current() =>
        mounted &&
        (auth == null ||
            (auth.canReadLibrary &&
                auth.libraryAuthorizationGeneration == generation));
    if (!current()) return;
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => ListenableBuilder(
        listenable: auth ?? const AlwaysStoppedAnimation(null),
        builder: (context, _) => !current()
            ? const SizedBox.shrink()
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                itemCount: points.length,
                itemBuilder: (context, index) => CatalogueSeriesView(
                  series: points[index].entry.series,
                  builder: (context, series) => ListTile(
                    leading: MbCover(
                      url: series.coverUrl,
                      contentRating: series.contentRating,
                      width: 32,
                      radius: 4,
                      memCacheWidth: 96,
                    ),
                    title: Text(series.preferredTitle),
                    onTap: () => Navigator.pop(sheet, series.id),
                  ),
                ),
              ),
      ),
    );
    if (current() && id != null && _byId.containsKey(id)) {
      setState(() => _selectedId = id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final points = _points;
    if (points.isEmpty) return Text(_t('profile_no_measurements'));
    final selected = _byId[_selectedId];
    final domain = _domain;
    final background = context.colors.surface;
    final groups = [
      for (final color in const [
        Color(0xFFDC4D56),
        Color(0xFF64748B),
        Color(0xFF299465),
      ])
        MbPalette.ensureContrast(color, background, minimum: 3),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(_t('profile_score_personal_axis')),
        ColoredBox(
          color: background,
          child: ExcludeSemantics(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(constraints.maxWidth, 208);
                return TweenAnimationBuilder<Map<String, Offset>>(
                  tween: _ChartValuesTween<Offset>(
                    end: _positions,
                    interpolate: (from, to, fraction) => Offset.lerp(
                      from ?? Offset(to!.dx, to.dx),
                      to,
                      fraction,
                    )!,
                  ),
                  duration: AppMotion.durationOf(context, AppMotion.base),
                  curve: AppMotion.enter,
                  builder: (context, animated, _) {
                    final shown = MediaQuery.disableAnimationsOf(context)
                        ? _positions
                        : animated;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (tap) {
                        _ScorePoint? nearest;
                        var distance = 24.0;
                        for (final point in points) {
                          final d =
                              (tap.localPosition -
                                      _ScorePlot.position(
                                        shown[point.entry.series.id]!,
                                        size,
                                        domain,
                                      ))
                                  .distance;
                          if (d < distance) {
                            nearest = point;
                            distance = d;
                          }
                        }
                        setState(() => _selectedId = nearest?.entry.series.id);
                      },
                      child: RepaintBoundary(
                        child: CustomPaint(
                          size: size,
                          painter: _ScorePlot(
                            points,
                            shown,
                            domain,
                            groups,
                            context.colors.textMuted,
                            _selectedId,
                            MediaQuery.textScalerOf(context),
                            Theme.of(context).textTheme.labelSmall,
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
        Align(
          alignment: Alignment.center,
          child: Text(_t('profile_score_community_axis')),
        ),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: [
            for (final (i, label) in const [
              'profile_score_lower',
              'profile_score_equal',
              'profile_score_higher',
            ].indexed)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  Icon(Icons.circle, size: 10, color: groups[i]),
                  Text(_t(label)),
                ],
              ),
          ],
        ),
        TextButton(
          onPressed: _chooseScore,
          child: Text(_t('profile_inspect_score')),
        ),
        if (selected != null)
          CatalogueSeriesView(
            series: selected.entry.series,
            builder: (context, current) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(current.preferredTitle),
              subtitle: Text(
                _t('profile_score_pair')
                    .replaceAll('{personal}', selected.entry.rating.toString())
                    .replaceAll(
                      '{community}',
                      selected.community.toStringAsFixed(1),
                    ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => widget.open(current),
            ),
          ),
      ],
    );
  }
}

class _ScorePlot extends CustomPainter {
  const _ScorePlot(
    this.points,
    this.positions,
    this.domain,
    this.groups,
    this.axes,
    this.selected,
    this.scale,
    this.labelStyle,
  );

  final List<_ScorePoint> points;
  final Map<String, Offset> positions;
  final ScoreDomain domain;
  final List<Color> groups;
  final Color axes;
  final String? selected;
  final TextScaler scale;
  final TextStyle? labelStyle;
  static const left = 48.0;
  static const right = 22.0;
  static const vertical = 26.0;

  static Offset position(Offset score, Size size, ScoreDomain domain) => Offset(
    left + (size.width - left - right) * domain.fraction(score.dx),
    size.height -
        vertical -
        (size.height - vertical * 2) * domain.fraction(score.dy),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final start = Offset(left, size.height - vertical);
    final end = Offset(size.width - right, vertical);
    final paint = Paint()..color = axes;
    final grid = Paint()..color = axes.withValues(alpha: .22);
    void label(int value, Offset at, {required bool side}) {
      final text = TextPainter(
        text: TextSpan(
          text: '$value',
          style: (labelStyle ?? const TextStyle()).copyWith(
            color: axes,
            fontSize: 10,
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scale,
      )..layout();
      text.paint(
        canvas,
        side
            ? at.translate(-text.width - 5, -text.height / 2)
            : at.translate(-text.width / 2, 3),
      );
      text.dispose();
    }

    for (final value in domain.ticks) {
      final fraction = domain.fraction(value.toDouble());
      final x = start.dx + (end.dx - start.dx) * fraction;
      final y = start.dy + (end.dy - start.dy) * fraction;
      canvas.drawLine(Offset(x, start.dy), Offset(x, end.dy), grid);
      canvas.drawLine(Offset(start.dx, y), Offset(end.dx, y), grid);
      label(value, Offset(start.dx, y), side: true);
      label(value, Offset(x, start.dy), side: false);
    }
    canvas.drawLine(start, Offset(start.dx, end.dy), paint);
    canvas.drawLine(start, Offset(end.dx, start.dy), paint);
    canvas.drawLine(start, end, paint..color = axes.withValues(alpha: .65));
    canvas.save();
    canvas.clipRect(Rect.fromPoints(start, end).inflate(7));
    for (final point in points) {
      final p = position(positions[point.entry.series.id]!, size, domain);
      final gap = point.personal - point.community;
      final color = groups[gap.sign.toInt() + 1].withValues(
        alpha: gap == 0 ? 1 : .68 + .32 * (gap.abs() / 25).clamp(0, 1),
      );
      canvas.drawCircle(
        p,
        point.entry.series.id == selected ? 6 : 3.5,
        paint..color = color,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ScorePlot oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.positions != positions ||
      oldDelegate.domain.minimum != domain.minimum ||
      oldDelegate.domain.maximum != domain.maximum ||
      oldDelegate.selected != selected ||
      oldDelegate.axes != axes ||
      oldDelegate.groups != groups ||
      oldDelegate.scale != scale ||
      oldDelegate.labelStyle != labelStyle;
}

class _CategoryDonut extends StatefulWidget {
  const _CategoryDonut({
    required this.title,
    required this.counts,
    required this.color,
    required this.label,
    required this.order,
  });

  final String title;
  final Map<String, int> counts;
  final Color? Function(String) color;
  final String Function(String) label;
  final Iterable<String> order;

  @override
  State<_CategoryDonut> createState() => _CategoryDonutState();
}

class _CategoryDonutState extends State<_CategoryDonut> {
  String? _selected;
  Map<String, double> _weights = const {};

  @override
  Widget build(BuildContext context) {
    final counts = widget.counts;
    if (counts.isEmpty) return Text(_t(widget.title));
    final keys = [
      for (final key in widget.order)
        if (counts.containsKey(key)) key,
      ...counts.keys.where((key) => !widget.order.contains(key)),
    ];
    final nextWeights = {for (final key in keys) key: counts[key]!.toDouble()};
    if (!mapEquals(_weights, nextWeights)) _weights = nextWeights;
    Color pigment(String key) => key == 'paused'
        ? const Color(0xFFFBD24B)
        : MbPalette.ensureContrast(
            widget.color(key) ?? CatalogueChartColors.unknown,
            context.colors.surface,
            minimum: 3,
          );
    final colorByKey = {for (final key in keys) key: pigment(key)};
    final count = keys.fold(0, (sum, key) => sum + counts[key]!);
    final selected = _selected;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text(
              _t(widget.title),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Center(
              child: TweenAnimationBuilder<Map<String, double>>(
                tween: _ChartValuesTween<double>(
                  end: _weights,
                  keepDepartures: true,
                  interpolate: (from, to, fraction) =>
                      (from ?? 0) + ((to ?? 0) - (from ?? 0)) * fraction,
                ),
                duration: AppMotion.durationOf(context, AppMotion.base),
                curve: AppMotion.enter,
                builder: (context, animated, _) {
                  final shown = MediaQuery.disableAnimationsOf(context)
                      ? _weights
                      : animated;
                  final chartKeys = [
                    for (final key in widget.order)
                      if (shown.containsKey(key)) key,
                    ...shown.keys.where((key) => !widget.order.contains(key)),
                  ];
                  final total = shown.values.fold<double>(
                    0,
                    (sum, count) => sum + count,
                  );
                  return SizedBox.square(
                    dimension: 144,
                    child: GestureDetector(
                      onTapUp: (event) {
                        final point =
                            event.localPosition - const Offset(72, 72);
                        if (point.distance < 45 || point.distance > 72) return;
                        final angle =
                            (math.atan2(point.dy, point.dx) + math.pi / 2) %
                            (math.pi * 2);
                        final position = total * angle / (math.pi * 2);
                        var start = 0.0;
                        for (final key in chartKeys) {
                          start += shown[key]!;
                          if (position < start) {
                            if (counts.containsKey(key)) {
                              setState(() => _selected = key);
                            }
                            break;
                          }
                        }
                      },
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _ReadingArcs(
                                weights: [
                                  for (final key in chartKeys) shown[key]!,
                                ],
                                colors: [
                                  for (final key in chartKeys) pigment(key),
                                ],
                                selected: selected == null
                                    ? -1
                                    : chartKeys.indexOf(selected),
                              ),
                            ),
                          ),
                          Text(
                            _value(counts[selected] ?? count),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final key in keys)
                  ChoiceChip(
                    avatar: Icon(
                      Icons.circle,
                      color: colorByKey[key],
                      size: 12,
                    ),
                    label: Text(
                      '${widget.label(key)} · ${counts[key]} · ${_value(counts[key]! * 100 / count, '%')}',
                    ),
                    selected: key == selected,
                    onSelected: (value) =>
                        setState(() => _selected = value ? key : null),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ReadingArcs extends CustomPainter {
  const _ReadingArcs({
    required this.weights,
    required this.colors,
    required this.selected,
  });
  final List<double> weights;
  final List<Color> colors;
  final int selected;

  @override
  void paint(Canvas canvas, Size size) {
    final total = weights.fold<double>(0, (sum, count) => sum + count);
    final ring = (Offset.zero & size).deflate(13);
    var angle = -math.pi / 2;
    for (final (index, count) in weights.indexed) {
      if (count <= 0 || total <= 0) continue;
      final sweep = math.pi * 2 * count / total;
      final gap = weights.length == 1 ? 0.0 : math.min(.035, sweep / 4);
      canvas.drawArc(
        ring,
        angle + gap,
        sweep - 2 * gap,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = index == selected ? 22 : 15
          ..color = colors[index],
      );
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(_ReadingArcs oldDelegate) =>
      oldDelegate.selected != selected ||
      oldDelegate.weights != weights ||
      oldDelegate.colors != colors;
}
