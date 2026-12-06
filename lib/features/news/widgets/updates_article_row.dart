import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/utils/external_url_launcher.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/features/news/models/news.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';

class UpdatesArticleRow extends StatefulWidget {
  const UpdatesArticleRow({
    super.key,
    required this.article,
    required this.typeLabel,
  });

  final News article;
  final String typeLabel;

  @override
  State<UpdatesArticleRow> createState() => _UpdatesArticleRowState();
}

class _UpdatesArticleRowState extends State<UpdatesArticleRow> {
  bool _expanded = false;

  void _openSeries(Series series) => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => SeriesDetailScreen(series: series)),
  );

  @override
  Widget build(BuildContext context) {
    final article = widget.article;
    final related = article.series;
    final first = related.firstOrNull;
    final label = [
      widget.typeLabel,
      article.source,
    ].where((part) => part.isNotEmpty).toSet().join(' · ');
    final theme = Theme.of(context);
    final t = LocalizationService().translate;
    final hasMore = related.length > 1;
    final duration = AppMotion.durationOf(context, AppMotion.base);
    final additional = _expanded && hasMore
        ? Column(
            children: [
              for (final series in related.skip(1))
                CatalogueSeriesView(
                  series: series,
                  builder: (context, current) => ListTile(
                    dense: true,
                    onTap: () => _openSeries(current),
                    title: Text(current.preferredTitle),
                    trailing: const Icon(Icons.chevron_right),
                  ),
                ),
            ],
          )
        : const SizedBox.shrink();
    Widget buildArticle(Series? first) => Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (first != null)
                  Tooltip(
                    message: first.preferredTitle,
                    child: InkWell(
                      onTap: () => _openSeries(first),
                      borderRadius: BorderRadius.circular(6),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: WidgetUtils.networkImage(
                          url: first.coverUrl,
                          width: 50,
                          height: 75,
                          memCacheWidth: 150,
                          blurred: WidgetUtils.isRatingBlurred(
                            first.contentRating,
                          ),
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkWell(
                        onTap: () => ExternalUrlLauncher.launch(article.url),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 4, 4, 2),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (label.isNotEmpty)
                                      Text(
                                        label,
                                        style: theme.textTheme.labelSmall,
                                      ),
                                    Text(
                                      article.title,
                                      style: theme.textTheme.titleSmall,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.open_in_new, size: 16),
                            ],
                          ),
                        ),
                      ),
                      if (first != null)
                        InkWell(
                          onTap: () => _openSeries(first),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
                            child: Text(
                              first.preferredTitle,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (hasMore)
                  IconButton(
                    tooltip: t(
                      _expanded
                          ? 'series_show_less_titles'
                          : 'series_show_more_titles',
                    ),
                    onPressed: () => setState(() => _expanded = !_expanded),
                    icon: AnimatedRotation(
                      duration: AppMotion.durationOf(context, AppMotion.base),
                      turns: _expanded ? .5 : 0,
                      child: const Icon(Icons.expand_more),
                    ),
                  ),
              ],
            ),
            if (duration == Duration.zero)
              additional
            else
              AnimatedSize(
                alignment: Alignment.topCenter,
                duration: duration,
                curve: AppMotion.enter,
                child: additional,
              ),
          ],
        ),
      ),
    );
    return first == null
        ? buildArticle(null)
        : CatalogueSeriesView(
            series: first,
            builder: (context, series) => buildArticle(series),
          );
  }
}
