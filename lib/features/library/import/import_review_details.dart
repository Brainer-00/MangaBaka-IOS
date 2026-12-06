import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/library/import/transfer_origin.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_controller.dart';

String _t(String key) => LocalizationService().translate(key);

Future<void> reviewImportMatch(
  BuildContext context,
  BulkImportController controller,
  ImportRow row,
) async {
  final auth = getIt<ProfileAuthService>();
  final origin = TransferOrigin(auth, context);
  if (!origin.writable || controller.isMatching || controller.isAdding) return;
  final settings = SettingsManager();
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: Listenable.merge([auth, settings]),
      builder: (context, _) {
        final candidates = !origin.authorized || !controller.rows.contains(row)
            ? <Series>[]
            : row.candidates.where(controller.eligible).toList();
        return SimpleDialog(
          title: Text(_t('import_change_match')),
          children: [
            if (candidates.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
                child: Text(_t('transfer_no_available_matches')),
              ),
            for (final candidate in candidates)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, candidate.id),
                child: Text(
                  candidate.getDisplayTitle(settings.defaultTitleLanguage),
                ),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context),
              child: Text(_t('cancel')),
            ),
          ],
        );
      },
    ),
  );
  if (origin.writable && choice != null) {
    await controller.chooseCandidate(row, choice);
  }
}

class ImportReviewSummary extends StatelessWidget {
  const ImportReviewSummary(this.controller, {super.key});

  final BulkImportController controller;

  @override
  Widget build(BuildContext context) {
    final rows = controller.rows;
    final counts = <String, int>{
      'transfer_review_matched': rows.where((row) => row.canSelect).length,
      'import_no_match': rows
          .where((row) => row.status == ImportRowStatus.notFound)
          .length,
      'transfer_ambiguous': rows
          .where(
            (row) =>
                row.status == ImportRowStatus.matched && !row.matchReviewed,
          )
          .length,
      'import_in_library': rows
          .where((row) => row.status == ImportRowStatus.inLibrary)
          .length,
      'transfer_excluded_policy': rows
          .where((row) => row.status == ImportRowStatus.excluded)
          .length,
      'import_check_failed': rows
          .where((row) => row.status == ImportRowStatus.failed)
          .length,
      'transfer_review_invalid': rows
          .where((row) => row.tracking?.invalid.isNotEmpty == true)
          .length,
    };
    final ids = <String>{};
    counts['transfer_review_duplicates'] = rows
        .where((row) => row.canSelect && !ids.add(row.match!.id))
        .length;
    return Wrap(
      spacing: 12,
      runSpacing: 6,
      children: [
        for (final count in counts.entries)
          if (count.value > 0)
            Text(
              '${_t(count.key)} · ${count.value}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
      ],
    );
  }
}

class ImportReviewDetails extends StatelessWidget {
  const ImportReviewDetails(this.row, this.defaultState, {super.key});

  final ImportRow row;
  final String defaultState;

  @override
  Widget build(BuildContext context) {
    final series = row.match;
    if (series == null || !row.canSelect) return const SizedBox.shrink();
    return CatalogueSeriesView(series: series, builder: _buildDetails);
  }

  Widget _buildDetails(BuildContext context, Series series) {
    final tracking = row.tracking;
    final state = _t(row.sourceState ?? defaultState);
    final missing = _t('transfer_review_missing');
    final invalid = _t('transfer_review_invalid_value');
    String field(String key, Object? value) =>
        tracking?.invalid.contains(key) == true
        ? invalid
        : value?.toString() ?? missing;
    final privacy = switch (tracking?.isPrivate) {
      true => _t('collection_private'),
      false => _t('collection_public'),
      null => null,
    };
    return ExpansionTile(
      key: ValueKey(('import-review', series.id, row.query)),
      tilePadding: const EdgeInsets.symmetric(horizontal: 14),
      childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
      title: Text(_t('transfer_review_details')),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (label, value) in [
          (
            'transfer_review_series',
            '${series.preferredTitle} · #${series.id}',
          ),
          (
            'transfer_review_state',
            row.sourceState == null
                ? '$state · ${_t('transfer_review_defaulted')}'
                : state,
          ),
          ('transfer_review_rating', field('rating', tracking?.rating)),
          ('chapters', field('progress_chapter', tracking?.chapter)),
          ('volumes', field('progress_volume', tracking?.volume)),
          ('transfer_map_start', field('start_date', tracking?.start)),
          ('transfer_map_finish', field('finish_date', tracking?.finish)),
          ('rereads', field('number_of_rereads', tracking?.rereads)),
          ('transfer_review_notes', field('note', tracking?.note)),
          ('transfer_map_priority', field('priority', tracking?.priority)),
          ('transfer_review_privacy', field('is_private', privacy)),
          ('transfer_review_lists', _t('transfer_review_unsupported')),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text(_t(label))),
                const SizedBox(width: 12),
                Expanded(child: Text(value, textAlign: TextAlign.end)),
              ],
            ),
          ),
      ],
    );
  }
}
