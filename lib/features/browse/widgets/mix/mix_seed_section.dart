import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/browse/controllers/mix_controller.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_section_header.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_seed_chip.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

class MixSeedSection extends StatelessWidget {
  const MixSeedSection({
    super.key,
    required this.controller,
    required this.l10n,
    required this.onSeedTap,
    required this.onPickSeeds,
  });

  final MixController controller;
  final LocalizationService l10n;
  final ValueChanged<Series> onSeedTap;
  final VoidCallback onPickSeeds;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MixSectionHeader(
            icon: Icons.grass_rounded,
            title: l10n.translate('mix_seeds'),
          ),
          const SizedBox(height: 8),
          if (controller.seeds.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final seed in controller.seeds)
                    MixSeedChip(
                      key: ValueKey('mix_seed_${seed.id}'),
                      seed: seed,
                      onTap: () => onSeedTap(seed),
                      onRemove: () => controller.removeSeed(seed),
                    ),
                ],
              ),
            ),
          TextButton.icon(
            onPressed: controller.atSeedLimit ? null : onPickSeeds,
            icon: const Icon(Icons.add),
            label: Text(l10n.translate('mix_add_seed')),
          ),
        ],
      ),
    );
  }
}
