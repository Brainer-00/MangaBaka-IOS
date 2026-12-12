import 'package:mangabaka_app/features/series/widgets/series_alternative_titles.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/series/widgets/series_section_header.dart';
import 'package:mangabaka_app/features/series/widgets/description_section.dart';
import 'package:mangabaka_app/features/series/widgets/series_genres_section.dart';
import 'package:mangabaka_app/features/series/widgets/series_segmented_control.dart';
import 'package:mangabaka_app/features/series/widgets/series_detail_skeleton.dart';
import 'package:mangabaka_app/features/series/widgets/series_my_list_card.dart';
import 'package:mangabaka_app/features/series/widgets/series_information_card.dart';
import 'package:mangabaka_app/features/series/widgets/external_ratings_section.dart';

class SeriesDetailMobileLayout extends StatelessWidget {
  final Series series;
  final String title;
  final LibraryEntry? entry;
  final LocalizationService l10n;
  final bool isDataLoaded;
  final String selectedTab;
  final bool showTabs;
  final ValueChanged<String> onTabChanged;
  final Function(String) onStateChanged;
  final VoidCallback onUpdateChapter;
  final VoidCallback onUpdateVolume;
  final VoidCallback onUpdateRating;
  final VoidCallback? onEditEntry;
  final Function(String)? onAuthorTap;
  final Function(String)? onPublisherTap;
  final Widget Function(double hPadding) buildTabContent;

  const SeriesDetailMobileLayout({
    super.key,
    required this.series,
    required this.title,
    required this.entry,
    required this.l10n,
    required this.isDataLoaded,
    required this.selectedTab,
    this.showTabs = true,
    required this.onTabChanged,
    required this.onStateChanged,
    required this.onUpdateChapter,
    required this.onUpdateVolume,
    required this.onUpdateRating,
    this.onEditEntry,
    this.onAuthorTap,
    this.onPublisherTap,
    required this.buildTabContent,
  });

  @override
  Widget build(BuildContext context) {
    const hPadding = 16.0;

    return AnimatedSwitcher(
      duration: AppMotion.durationOf(context, AppMotion.slow),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (Widget child, Animation<double> animation) {
        return FadeTransition(opacity: animation, child: child);
      },
      child: isDataLoaded
          ? Column(
              key: const ValueKey('mobile_content'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showTabs) ...[
                  SeriesSegmentedControl(
                    selectedTab: selectedTab,
                    onTabChanged: onTabChanged,
                    horizontalPadding: hPadding,
                  ),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: context.colors.border,
                  ),
                ],
                if (selectedTab == 'Info') ...[
                  const SizedBox(height: 22),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: hPadding),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (entry != null) ...[
                          SeriesMyListCard(
                            series: series,
                            entry: entry!,
                            l10n: l10n,
                            onStateChanged: onStateChanged,
                            onUpdateChapter: onUpdateChapter,
                            onUpdateVolume: onUpdateVolume,
                            onUpdateRating: onUpdateRating,
                            onEdit: onEditEntry,
                          ),
                          const SizedBox(height: 22),
                        ],
                        SeriesAlternativeTitles(
                          key: ValueKey(series.id),
                          series: series,
                          currentTitle: title,
                        ),
                        ExternalRatingsSection(series: series),
                        if (series.description.isNotEmpty) ...[
                          SeriesSectionHeader(
                            title: l10n.translate('description'),
                          ),
                          DescriptionSection(description: series.description),
                          const SizedBox(height: 28),
                        ],
                        SeriesGenresSection(series: series, l10n: l10n),
                        const SizedBox(height: 4),
                        SeriesInformationCard(
                          series: series,
                          l10n: l10n,
                          onAuthorTap: onAuthorTap,
                          onPublisherTap: onPublisherTap,
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 32),
                buildTabContent(hPadding),
              ],
            )
          : Padding(
              key: const ValueKey('mobile_skeleton'),
              padding: const EdgeInsets.symmetric(horizontal: hPadding),
              child: const SeriesDetailSkeleton(),
            ),
    );
  }
}
