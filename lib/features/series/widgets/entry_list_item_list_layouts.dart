import 'package:flutter/material.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/series/widgets/entry_list_item_layouts.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/features/series/widgets/title_card_metadata.dart';

class MinimalListItem extends StatelessWidget {
  final Series series;
  final String? heroTagPrefix;
  final Widget Function(Widget)? wrapCover;
  final String displayTitle;
  final TitleCardRating? rating;

  const MinimalListItem({
    super.key,
    required this.series,
    this.heroTagPrefix,
    this.wrapCover,
    required this.displayTitle,
    this.rating,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SizedBox(
        height: 64,
        child: Row(
          children: [
            EntryListLayoutHelper.buildCoverImage(
              series: series,
              heroTagPrefix: heroTagPrefix,
              wrapCover: wrapCover,
              width: 48,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 12, right: 110),
                child: _TitleAndRating(
                  rating: rating,
                  title: Text(
                    displayTitle,
                    style: AppTypography.sans(
                      color: context.colors.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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

class CompactListItem extends StatelessWidget {
  final Series series;
  final String? heroTagPrefix;
  final Widget Function(Widget)? wrapCover;
  final String displayTitle;
  final TitleCardRating? rating;
  final LocalizationService l10n;

  const CompactListItem({
    super.key,
    required this.series,
    this.heroTagPrefix,
    this.wrapCover,
    required this.displayTitle,
    this.rating,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SizedBox(
        height: 84,
        child: Row(
          children: [
            EntryListLayoutHelper.buildCoverImage(
              series: series,
              heroTagPrefix: heroTagPrefix,
              wrapCover: wrapCover,
              width: 60,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(
                  left: 12,
                  right: 110,
                  top: 10,
                  bottom: 10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _TitleAndRating(
                      rating: rating,
                      title: Text(
                        displayTitle,
                        style: AppTypography.sans(
                          color: context.colors.text,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${l10n.translate('type_${series.type.toLowerCase()}')} · ${l10n.translate('status_${series.status.toLowerCase()}')} · ${series.year}',
                      style: AppTypography.sans(
                        color: MbPalette.ensureContrast(
                          context.colors.textMuted,
                          context.colors.background,
                          minimum: 4.5,
                        ),
                        fontSize: 13,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ComfortableListItem extends StatelessWidget {
  final Series series;
  final String? heroTagPrefix;
  final Widget Function(Widget)? wrapCover;
  final String displayTitle;
  final TitleCardRating? rating;
  final LocalizationService l10n;

  const ComfortableListItem({
    super.key,
    required this.series,
    this.heroTagPrefix,
    this.wrapCover,
    required this.displayTitle,
    this.rating,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: SizedBox(
        height: 100,
        child: Row(
          children: [
            EntryListLayoutHelper.buildCoverImage(
              series: series,
              heroTagPrefix: heroTagPrefix,
              wrapCover: wrapCover,
              width: 72,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(
                  left: 12,
                  right: 115,
                  top: 10,
                  bottom: 10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _TitleAndRating(
                      rating: rating,
                      title: Text(
                        displayTitle,
                        style: AppTypography.sans(
                          color: context.colors.text,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${l10n.translate('type_${series.type.toLowerCase()}')} · ${l10n.translate('status_${series.status.toLowerCase()}')} · ${series.year}',
                      style: AppTypography.sans(
                        color: MbPalette.ensureContrast(
                          context.colors.textMuted,
                          context.colors.background,
                          minimum: 4.5,
                        ),
                        fontSize: 13,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TitleAndRating extends StatelessWidget {
  const _TitleAndRating({required this.title, this.rating});

  final Widget title;
  final TitleCardRating? rating;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Flexible(child: title),
      if (rating case final rating? when rating.value != null) ...[
        const SizedBox(width: 6),
        Flexible(
          child: FittedBox(fit: BoxFit.scaleDown, child: rating),
        ),
      ],
    ],
  );
}
