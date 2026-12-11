import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:shimmer/shimmer.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/series/widgets/entry_progress_overlay.dart';
import 'package:mangabaka_app/features/series/widgets/title_card_metadata.dart';
import 'package:mangabaka_app/core/widgets/design/mb_screen_header.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';
import 'package:mangabaka_app/features/series/widgets/series_cover_actions.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';

/// One horizontally scrolling discovery rail on the Home feed: a display-caps
/// section header over a row of cover cards.
class HomeRail extends StatelessWidget {
  final String title;
  final List<Series> series;
  final bool loading;
  final bool failed;
  final bool showWhenEmpty;
  final String? subtitle;
  final String? emptyMessage;
  final double bottomSpacing;
  final double coverWidth;

  /// Optional trailing arrow on the section header (e.g. "see the full list").
  final VoidCallback? onViewAll;

  /// When false the section header is omitted — for callers (like the Trending
  /// section) that render their own header and controls above the row.
  final bool showHeader;

  /// Placeholder count shown while [loading] is true.
  static const int _skeletonCount = 5;

  const HomeRail({
    super.key,
    required this.title,
    required this.series,
    this.loading = false,
    this.failed = false,
    this.showWhenEmpty = false,
    this.subtitle,
    this.emptyMessage,
    this.bottomSpacing = 24,
    this.coverWidth = 118,
    this.onViewAll,
    this.showHeader = true,
  });

  @override
  Widget build(BuildContext context) {
    // A rail that resolved to nothing is dropped rather than shown empty.
    if (!loading && !failed && !showWhenEmpty && series.isEmpty) {
      return const SizedBox.shrink();
    }

    final itemCount = loading ? _skeletonCount : series.length;
    final scaler = MediaQuery.textScalerOf(context);
    final metadataGrowth =
        (scaler.scale(13) - 13) * 2.5 + (scaler.scale(11) - 11) * 1.6;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showHeader)
          MbSectionHeader(
            title: title,
            onAction: onViewAll,
            padding: EdgeInsets.fromLTRB(
              AppConstants.horizontalPadding,
              0,
              AppConstants.horizontalPadding,
              subtitle == null ? 12 : 4,
            ),
          ),
        if (subtitle != null ||
            failed ||
            (itemCount == 0 && emptyMessage != null))
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppConstants.horizontalPadding,
              0,
              AppConstants.horizontalPadding,
              12,
            ),
            child: Text(
              [
                ?subtitle,
                if (!failed && itemCount == 0) ?emptyMessage,
                if (failed)
                  LocalizationService().translate(
                    series.isEmpty
                        ? 'failed_to_load'
                        : 'home_showing_saved_results',
                  ),
              ].join('\n'),
              style: TextStyle(color: context.colors.textMuted),
            ),
          ),
        if (itemCount > 0)
          SizedBox(
            height:
                coverWidth * 1.5 +
                62 +
                metadataGrowth.clamp(0, double.infinity),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: AppConstants.horizontalPadding,
              ),
              itemCount: itemCount,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, i) {
                if (loading) {
                  return _RailSkeleton(width: coverWidth);
                }
                return MbEntrance(
                  index: i,
                  child: _RailCard(
                    key: ValueKey((series[i].id, i)),
                    series: series[i],
                    width: coverWidth,
                  ),
                );
              },
            ),
          ),
        SizedBox(height: bottomSpacing),
      ],
    );
  }
}

class _RailCard extends StatefulWidget {
  final Series series;
  final double width;

  const _RailCard({super.key, required this.series, required this.width});

  @override
  State<_RailCard> createState() => _RailCardState();
}

class _RailCardState extends State<_RailCard> {
  static int _nextOccurrence = 0;
  late final _heroPrefix = 'home-rail-${_nextOccurrence++}';

  @override
  Widget build(BuildContext context) =>
      CatalogueSeriesView(series: widget.series, builder: _buildSeries);

  Widget _buildSeries(BuildContext context, Series series) {
    final width = widget.width;
    void open() => Navigator.of(context).push(
      AppTransitions.hierarchy(
        context,
        SeriesDetailScreen(series: series, heroTagPrefix: _heroPrefix),
      ),
    );
    Widget cover(Series current) => MbCover(
      url: current.coverUrl,
      width: width,
      memCacheWidth: 300,
      radius: 14,
      contentRating: current.contentRating,
    );
    return SizedBox(
      width: width,
      child: MbTappable(
        pressedScale: 0.95,
        onTap: open,
        child: TitleCardTracking(
          seriesId: series.id,
          builder: (context, tracking) => ListenableBuilder(
            listenable: SettingsManager(),
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EntryCoverFrame(
                  width: width,
                  height: width * 1.5,
                  children: [
                    Positioned.fill(
                      child: HeroMode(
                        enabled: !MediaQuery.disableAnimationsOf(context),
                        child: Hero(
                          tag: '${_heroPrefix}_${series.id}',
                          transitionOnUserGestures: true,
                          flightShuttleBuilder: (_, _, _, _, _) =>
                              CatalogueSeriesView(
                                series: series,
                                builder: (_, current) => cover(current),
                              ),
                          child: SeriesCoverActions(
                            series: series,
                            entry: tracking.entry,
                            openDetails: open,
                            cover: CatalogueSeriesView(
                              series: series,
                              builder: (_, current) => cover(current),
                            ),
                          ),
                        ),
                      ),
                    ),
                    EntryProgressOverlay(
                      series: series,
                      entry: tracking.entry,
                      cardWidth: width,
                      progressOverride: null,
                      settings: SettingsManager(),
                      l10n: LocalizationService(),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  series.preferredTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.sans(
                    color: context.colors.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 4),
                TitleCardRating(series: series, tracking: tracking),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RailSkeleton extends StatelessWidget {
  final double width;

  const _RailSkeleton({required this.width});

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: context.colors.surfaceRaised,
      highlightColor: context.colors.surface,
      period: const Duration(milliseconds: 1400),
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: width,
              height: width * 1.5,
              decoration: BoxDecoration(
                color: context.colors.surfaceRaised,
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: width * 0.8,
              height: 12,
              decoration: BoxDecoration(
                color: context.colors.surfaceRaised,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
