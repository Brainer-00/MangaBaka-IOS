import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'package:mangabaka_app/features/series/widgets/entry_list_item_layouts.dart';
import 'package:mangabaka_app/features/series/widgets/entry_list_item_list_layouts.dart';
import 'package:mangabaka_app/features/series/widgets/series_quick_action_button.dart';
import 'package:mangabaka_app/features/series/widgets/series_cover_actions.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/series/widgets/title_card_metadata.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/desktop/desktop_layout.dart';
import 'package:mangabaka_app/desktop/widgets/desktop_series_row.dart';
import 'package:mangabaka_app/desktop/widgets/series_hover_preview.dart';

class EntryListItem extends StatefulWidget {
  final Series series;
  final int? ranking;
  final bool isLibrary;
  final String? heroTagPrefix;
  final VoidCallback? onCoverDetails;
  final AppListStyle? listStyle;
  final LibraryEntry? previewEntry;
  final (LibraryCardBinding, LibraryEntry)? fallbackEntry;

  const EntryListItem({
    super.key,
    required this.series,
    this.ranking,
    this.isLibrary = false,
    this.heroTagPrefix,
    this.onCoverDetails,
    this.listStyle,
    this.previewEntry,
    this.fallbackEntry,
  });

  @override
  State<EntryListItem> createState() => _EntryListItemState();
}

class _EntryListItemState extends State<EntryListItem> {
  num? _optimisticProgress;

  final _auth = getIt<ProfileAuthService>();
  LibraryCardBinding? _binding;

  @override
  void didUpdateWidget(EntryListItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.series.id != widget.series.id) _optimisticProgress = null;
  }

  late Series _series;

  @override
  Widget build(BuildContext context) => widget.previewEntry != null
      ? _buildSeries(context, widget.series)
      : CatalogueSeriesView(series: widget.series, builder: _buildSeries);

  Widget _buildSeries(BuildContext context, Series series) {
    _series = series;
    final l10n = LocalizationService();
    final settings = SettingsManager();
    final displayTitle = _series.getDisplayTitle(settings.defaultTitleLanguage);
    final style =
        widget.listStyle ??
        (widget.isLibrary
            ? settings.resolvedLibraryListStyle
            : settings.resolvedBrowseListStyle);
    if (_series.isCatalogueReference) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(l10n.translate('library_catalogue_unavailable')),
      );
    }

    if (widget.previewEntry != null) {
      return ExcludeFocus(
        child: IgnorePointer(
          child: _buildStack(context, style, l10n, displayTitle, settings, (
            entry: widget.previewEntry,
            absenceVerified: false,
          )),
        ),
      );
    }

    return TitleCardTracking(
      seriesId: _series.id,
      fallbackEntry: widget.fallbackEntry,
      builder: (context, tracking) {
        final binding = libraryCardBinding(_auth);
        if (_binding != binding || tracking.entry == null) {
          _optimisticProgress = null;
          _binding = binding;
        }
        final entry = tracking.entry;
        if (entry != null &&
            _optimisticProgress != null &&
            entry.progressChapter == _optimisticProgress) {
          _optimisticProgress = null;
        }
        return _buildStack(
          context,
          style,
          l10n,
          displayTitle,
          settings,
          tracking,
        );
      },
    );
  }

  Widget _buildStack(
    BuildContext context,
    AppListStyle style,
    LocalizationService l10n,
    String displayTitle,
    SettingsManager settings,
    TitleCardTrackingState tracking,
  ) {
    final entry = tracking.entry;
    final rating = TitleCardRating(series: _series, tracking: tracking);
    final openDetails = widget.onCoverDetails;
    final series = _series;
    final wrapCover = openDetails == null || widget.previewEntry != null
        ? null
        : (Widget cover) => SeriesCoverActions(
            series: series,
            entry: entry,
            openDetails: openDetails,
            cover: cover,
            compactMenu: widget.isLibrary,
          );
    final isInLibrary = entry != null;
    final binding = _binding;
    bool isCurrent() => binding != null && binding == libraryCardBinding(_auth);

    // On desktop the list styles are table rows, not the phone's cards: the
    // row lays out its own progress bar and quick-progress control in columns
    // instead of having them stacked over it.
    if (!style.isGrid && DesktopLayout.isActive(context)) {
      return SeriesHoverPreview(
        series: _series,
        child: Stack(
          children: [
            DesktopSeriesRow(
              series: _series,
              style: style,
              displayTitle: displayTitle,
              heroTagPrefix: widget.heroTagPrefix,
              wrapCover: wrapCover,
              rating: rating,
              progress:
                  isInLibrary &&
                      (settings.showLibraryProgress ||
                          settings.showRemainingProgress)
                  ? _buildProgressBar(context, entry)
                  : null,
              trailing: settings.showQuickProgress
                  ? SeriesQuickActionButton(
                      series: _series,
                      entry: entry,
                      isTrackingSessionCurrent: isCurrent,
                      onOptimisticProgressChanged: (val) {
                        setState(() {
                          _optimisticProgress = val;
                        });
                      },
                    )
                  : null,
            ),
            if (widget.ranking != null) _rankingBadge(context),
          ],
        ),
      );
    }

    return SeriesHoverPreview(
      series: _series,
      child: Stack(
        children: [
          _buildContent(
            context,
            style,
            l10n,
            displayTitle,
            entry,
            rating,
            wrapCover,
          ),

          if (!style.isGrid &&
              isInLibrary &&
              (settings.showLibraryProgress || settings.showRemainingProgress))
            Positioned(
              bottom: style == AppListStyle.comfortable ? 6 : 4,
              left:
                  (style == AppListStyle.minimalList
                      ? 48.0
                      : (style == AppListStyle.compact ? 60.0 : 72.0)) +
                  12,
              right: 12,
              child: _buildProgressBar(context, entry),
            ),

          if (!style.isGrid && settings.showQuickProgress)
            Positioned(
              bottom: style == AppListStyle.comfortable ? 12 : 8,
              right: style == AppListStyle.comfortable ? 12 : 10,
              child: SeriesQuickActionButton(
                series: _series,
                entry: entry,
                isTrackingSessionCurrent: isCurrent,
                onOptimisticProgressChanged: (val) {
                  setState(() {
                    _optimisticProgress = val;
                  });
                },
              ),
            ),

          if (widget.ranking != null) _rankingBadge(context),
        ],
      ),
    );
  }

  Widget _rankingBadge(BuildContext context) {
    final colors = context.colors;
    return Positioned(
      top: 0,
      left: 0,
      child: Container(
        decoration: BoxDecoration(
          color: colors.accent,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(12),
            bottomRight: Radius.circular(12),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          '${widget.ranking}',
          style: AppTypography.display(
            color: colors.accentOn(colors.accent),
            fontSize: 15,
          ),
        ),
      ),
    );
  }

  Widget _buildProgressBar(BuildContext context, LibraryEntry entry) {
    final colors = context.colors;
    final chapters =
        SettingsManager().libraryProgressType == LibraryProgressType.chapters;
    final total =
        num.tryParse(chapters ? _series.totalChapters : _series.finalVolume) ??
        0;
    if (total <= 0) return const SizedBox.shrink();

    final progress = chapters
        ? _optimisticProgress ?? entry.progressChapter ?? 0
        : entry.progressVolume ?? 0;
    final percentage = (progress / total).clamp(0.0, 1.0);

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: LinearProgressIndicator(
        value: percentage,
        backgroundColor: colors.surfaceRaised,
        valueColor: AlwaysStoppedAnimation<Color>(colors.progressIndicator),
        minHeight: 3,
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    AppListStyle style,
    LocalizationService l10n,
    String displayTitle,
    LibraryEntry? entry,
    TitleCardRating rating,
    Widget Function(Widget)? wrapCover,
  ) {
    switch (style) {
      case AppListStyle.coverOnlyGrid:
        return CoverOnlyGridItem(
          series: _series,
          rating: rating,
          heroTagPrefix: widget.heroTagPrefix,
          wrapCover: wrapCover,
          entry: entry,
          progressOverride:
              SettingsManager().libraryProgressType ==
                  LibraryProgressType.chapters
              ? _optimisticProgress
              : null,
        );
      case AppListStyle.compactGrid:
        return CompactGridItem(
          series: _series,
          rating: rating,
          heroTagPrefix: widget.heroTagPrefix,
          wrapCover: wrapCover,
          displayTitle: displayTitle,
          entry: entry,
          progressOverride:
              SettingsManager().libraryProgressType ==
                  LibraryProgressType.chapters
              ? _optimisticProgress
              : null,
        );
      case AppListStyle.minimalList:
        return MinimalListItem(
          series: _series,
          rating: rating,
          heroTagPrefix: widget.heroTagPrefix,
          wrapCover: wrapCover,
          displayTitle: displayTitle,
        );
      case AppListStyle.compact:
        return CompactListItem(
          series: _series,
          rating: rating,
          heroTagPrefix: widget.heroTagPrefix,
          wrapCover: wrapCover,
          displayTitle: displayTitle,
          l10n: l10n,
        );
      case AppListStyle.comfortable:
        return ComfortableListItem(
          series: _series,
          rating: rating,
          heroTagPrefix: widget.heroTagPrefix,
          wrapCover: wrapCover,
          displayTitle: displayTitle,
          l10n: l10n,
        );
    }
  }
}
