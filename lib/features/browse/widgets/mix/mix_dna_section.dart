import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/catalogue_chart_colors.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/features/browse/models/mix_result.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_section_header.dart';

class MixDnaSection extends StatelessWidget {
  const MixDnaSection({super.key, required this.dna, required this.l10n});

  final List<MixDnaTag> dna;
  final LocalizationService l10n;

  @override
  Widget build(BuildContext context) {
    final tagsById = <int, MixDnaTag>{};
    for (final tag in dna) {
      if (tag.tagId > 0 &&
          tag.name.isNotEmpty &&
          tag.weight.isFinite &&
          tag.weight > 0 &&
          tag.weight > (tagsById[tag.tagId]?.weight ?? 0)) {
        tagsById[tag.tagId] = tag;
      }
    }
    final tags = tagsById.values.toList()
      ..sort((a, b) {
        final order = b.weight.compareTo(a.weight);
        return order == 0 ? a.tagId.compareTo(b.tagId) : order;
      });
    if (tags.isEmpty) return const SizedBox.shrink();

    // Scaling by the largest weight keeps the sum finite even for large values.
    final scale = tags.first.weight;
    const leaderCount = 6;
    final palette = CatalogueChartColors.categorical.toList();
    final leaders = tags.take(leaderCount).toList();
    // Resolve palette collisions in tag-ID order so weights cannot swap colors.
    final colorsByTag = {
      for (final tag in [
        ...leaders,
      ]..sort((a, b) => a.tagId.compareTo(b.tagId)))
        tag.tagId: palette.removeAt(tag.tagId % palette.length),
    };
    final segments = [
      for (final tag in leaders)
        (
          name: tag.name,
          weight: tag.weight / scale,
          color: _visibleColor(context, colorsByTag[tag.tagId]!),
        ),
      if (tags.length > leaderCount)
        (
          name: l10n.translate('mix_dna_other'),
          weight: tags
              .skip(leaderCount)
              .fold<double>(0, (sum, tag) => sum + tag.weight / scale),
          color: _visibleColor(context, CatalogueChartColors.unknown),
        ),
    ];
    final total = segments.fold<double>(0, (sum, tag) => sum + tag.weight);
    final shares = segments.map((tag) => 1000 * tag.weight / total).toList();
    final tenths = shares.map((share) => share.floor()).toList();
    final remainder = (List<int>.generate(shares.length, (index) => index)
      ..sort(
        (a, b) => (shares[b] - tenths[b]).compareTo(shares[a] - tenths[a]),
      ));
    final left = 1000 - tenths.fold<int>(0, (sum, share) => sum + share);
    for (final index in remainder.take(left)) {
      tenths[index]++;
    }
    final labels = [
      for (var i = 0; i < segments.length; i++)
        '${segments[i].name} ${(tenths[i] / 10).toStringAsFixed(tenths[i] % 10 == 0 ? 0 : 1)}%',
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MixSectionHeader(
            icon: Icons.biotech_outlined,
            title: l10n.translate('mix_dna'),
          ),
          const SizedBox(height: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              color: context.colors.surface,
              borderRadius: BorderRadius.circular(AppConstants.cardRadius),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.translate('mix_dna_share'),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 8),
                  ExcludeSemantics(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        key: const ValueKey('mix-dna-segments'),
                        height: 8,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < segments.length; i++)
                              if (tenths[i] > 0)
                                Expanded(
                                  flex: tenths[i],
                                  child: ColoredBox(color: segments[i].color),
                                ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 6,
                    children: [
                      for (var i = 0; i < segments.length; i++)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.circle,
                              size: 9,
                              color: segments[i].color,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                labels[i],
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Color _visibleColor(BuildContext context, Color color) =>
      MbPalette.ensureContrast(color, context.colors.surface, minimum: 3);
}
