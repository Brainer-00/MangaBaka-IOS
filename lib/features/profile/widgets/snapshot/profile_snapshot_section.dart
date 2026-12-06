import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/profile/widgets/snapshot/snapshot_list.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';

class ProfileSnapshotSection extends StatelessWidget {
  final List<LibraryEntry> recentlyChanged;
  final bool hasMoreChanged;
  final VoidCallback onFetchMoreChanged;
  final List<LibraryEntry> recentlyAdded;
  final bool hasMoreAdded;
  final VoidCallback onFetchMoreAdded;
  final VoidCallback? onRetryChanged, onRetryAdded;

  const ProfileSnapshotSection({
    super.key,
    required this.recentlyChanged,
    required this.hasMoreChanged,
    required this.onFetchMoreChanged,
    required this.recentlyAdded,
    required this.hasMoreAdded,
    required this.onFetchMoreAdded,
    this.onRetryChanged,
    this.onRetryAdded,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = LocalizationService();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.translate('library_snapshot').toUpperCase(),
          style: AppTypography.display(
            color: context.colors.text,
            fontSize: 20,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.translate('snapshot_desc'),
          style: AppTypography.sans(
            color: MbPalette.ensureContrast(
              context.colors.textMuted,
              context.colors.background,
              minimum: 4.5,
            ),
          ),
        ),
        const SizedBox(height: 16),
        SnapshotList(
          title: l10n.translate('recently_changed'),
          entries: recentlyChanged,
          hasMore: hasMoreChanged,
          onFetchMore: onFetchMoreChanged,
          onRetry: onRetryChanged,
        ),
        const SizedBox(height: 16),
        SnapshotList(
          title: l10n.translate('recently_added'),
          entries: recentlyAdded,
          hasMore: hasMoreAdded,
          onFetchMore: onFetchMoreAdded,
          onRetry: onRetryAdded,
        ),
      ],
    );
  }
}
