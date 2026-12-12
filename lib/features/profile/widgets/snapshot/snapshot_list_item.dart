import 'package:eirenyu/features/series/models/series.dart';
import 'package:eirenyu/features/series/screens/series_detail_screen.dart';
import 'package:eirenyu/core/settings/settings_manager.dart';
import 'package:flutter/material.dart';
import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:eirenyu/core/theme/theme_context.dart';
import 'package:eirenyu/core/theme/eirenyu_palette.dart';
import 'package:eirenyu/core/utils/widget_utils.dart';

class SnapshotListItem extends StatelessWidget {
  final Series series;

  const SnapshotListItem({super.key, required this.series});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: SettingsManager(),
      builder: (context, _) {
        final displayTitle = series.getDisplayTitle(
          SettingsManager().defaultTitleLanguage,
        );
        return GestureDetector(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => SeriesDetailScreen(series: series),
              ),
            );
          },
          child: SizedBox(
            width: 120,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(
                      AppConstants.denseRadius,
                    ),
                    child: WidgetUtils.networkImage(
                      url: series.coverUrl,
                      blurred: WidgetUtils.isRatingBlurred(
                        series.contentRating,
                      ),
                      fit: BoxFit.cover,
                      width: double.infinity,
                      memCacheWidth: 240,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 16, // Fixed height for title area
                  child: Text(
                    displayTitle,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: MbPalette.ensureContrast(
                        context.colors.textMuted,
                        context.colors.background,
                        minimum: 4.5,
                      ),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
