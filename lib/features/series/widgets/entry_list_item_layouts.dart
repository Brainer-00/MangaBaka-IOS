import 'package:mangabaka_app/features/series/widgets/title_card_metadata.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/series/widgets/entry_progress_overlay.dart';
import 'package:mangabaka_app/features/series/widgets/series_hero_cover.dart';

class EntryListLayoutHelper {
  static Widget buildCoverImage({
    required Series series,
    required String? heroTagPrefix,
    required double width,
    double? height,
    Widget Function(Widget)? wrapCover,
    BorderRadiusGeometry borderRadius = const BorderRadius.all(
      Radius.circular(12),
    ),
  }) {
    final heroTag = heroTagPrefix != null
        ? '${heroTagPrefix}_${series.id}'
        : 'series_cover_${series.id}';

    final cover = Hero(
      tag: heroTag,
      transitionOnUserGestures: true,
      flightShuttleBuilder: (_, _, _, _, _) =>
          SeriesCoverFlight(series: series),
      child: ListenableBuilder(
        listenable: SettingsManager(),
        builder: (context, _) {
          final isBlurred = SettingsManager().blurredContentRatings.contains(
            series.contentRating.toLowerCase(),
          );
          return ClipRRect(
            borderRadius: borderRadius,
            child: WidgetUtils.networkImage(
              url: series.coverUrl,
              width: width,
              height: height ?? double.infinity,
              fit: BoxFit.cover,
              memCacheWidth: 300,
              blurred: isBlurred,
            ),
          );
        },
      ),
    );
    final animatedCover = Builder(
      builder: (context) => HeroMode(
        enabled: !MediaQuery.disableAnimationsOf(context),
        child: cover,
      ),
    );
    return wrapCover?.call(animatedCover) ?? animatedCover;
  }

  static Widget buildPlaceholder(double width, double? height) {
    return Builder(
      builder: (context) {
        final colors = context.colors;
        return Container(
          width: width,
          height: height ?? double.infinity,
          color: colors.surfaceRaised,
          child: Icon(
            Icons.broken_image,
            color: MbPalette.ensureContrast(
              colors.textMuted,
              colors.surfaceRaised,
              minimum: 3,
            ),
            size: width > 50 ? 40 : 24,
          ),
        );
      },
    );
  }

  /// The progress badges laid over a grid cover.
  ///
  /// Kept as a delegate so the grid layouts below read the same as they did;
  /// the badges themselves are [EntryProgressOverlay].
  static Widget buildTopOverlays({
    required BuildContext context,
    required double cardWidth,
    required Series series,
    required LibraryEntry? entry,
    required num? progressOverride,
    required SettingsManager settings,
    required LocalizationService l10n,
  }) {
    return EntryProgressOverlay(
      series: series,
      entry: entry,
      cardWidth: cardWidth,
      progressOverride: progressOverride,
      settings: settings,
      l10n: l10n,
    );
  }
}

class CoverOnlyGridItem extends StatelessWidget {
  final Series series;
  final String? heroTagPrefix;
  final LibraryEntry? entry;
  final num? progressOverride;
  final TitleCardRating? rating;
  final Widget Function(Widget)? wrapCover;

  const CoverOnlyGridItem({
    super.key,
    required this.series,
    this.heroTagPrefix,
    this.entry,
    this.progressOverride,
    this.rating,
    this.wrapCover,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      color: context.colors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final l10n = LocalizationService();
          final settings = SettingsManager();

          return Stack(
            fit: StackFit.expand,
            children: [
              EntryListLayoutHelper.buildCoverImage(
                series: series,
                heroTagPrefix: heroTagPrefix,
                wrapCover: wrapCover,
                width: double.infinity,
                borderRadius: BorderRadius.zero,
              ),
              EntryListLayoutHelper.buildTopOverlays(
                context: context,
                cardWidth: constraints.maxWidth,
                series: series,
                entry: entry,
                progressOverride: progressOverride,
                settings: settings,
                l10n: l10n,
              ),
              if (rating case final rating?)
                PositionedDirectional(
                  bottom: 6,
                  start: 6,
                  end: 6,
                  child: Align(
                    alignment: AlignmentDirectional.bottomStart,
                    child: TitleCardRatingBadge(rating: rating),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class CompactGridItem extends StatelessWidget {
  final Series series;
  final String? heroTagPrefix;
  final String displayTitle;
  final LibraryEntry? entry;
  final num? progressOverride;
  final TitleCardRating? rating;
  final Widget Function(Widget)? wrapCover;

  const CompactGridItem({
    super.key,
    required this.series,
    this.heroTagPrefix,
    required this.displayTitle,
    this.entry,
    this.progressOverride,
    this.rating,
    this.wrapCover,
  });

  @override
  Widget build(BuildContext context) {
    final settings = SettingsManager();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 0.65,
          child: Card(
            color: context.colors.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            margin: EdgeInsets.zero,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final l10n = LocalizationService();

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    EntryListLayoutHelper.buildCoverImage(
                      series: series,
                      heroTagPrefix: heroTagPrefix,
                      wrapCover: wrapCover,
                      width: double.infinity,
                      borderRadius: BorderRadius.zero,
                    ),
                    EntryListLayoutHelper.buildTopOverlays(
                      context: context,
                      cardWidth: constraints.maxWidth,
                      series: series,
                      entry: entry,
                      progressOverride: progressOverride,
                      settings: settings,
                      l10n: l10n,
                    ),
                    if (rating case final rating?)
                      PositionedDirectional(
                        bottom: 6,
                        start: 6,
                        end: 6,
                        child: Align(
                          alignment: AlignmentDirectional.bottomStart,
                          child: TitleCardRatingBadge(rating: rating),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Text(
              displayTitle,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: context.colors.text,
                fontSize: 12,
              ),
              maxLines: settings.compactGridTitleRows,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }
}
