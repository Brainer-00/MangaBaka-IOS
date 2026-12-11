import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/library/import/transfer_origin.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_controller.dart';

String _t(String key) => LocalizationService().translate(key);

String importReviewStatusKey(ImportRow row) => switch (row.status) {
  ImportRowStatus.pending => 'import_matching',
  ImportRowStatus.matched when !row.matchReviewed =>
    row.hasSavedCorrection ? 'import_correction_review' : 'transfer_ambiguous',
  ImportRowStatus.matched => switch (row.matchOrigin) {
    ImportMatchOrigin.automatic => 'import_match_automatic',
    ImportMatchOrigin.corrected => 'import_match_corrected',
    ImportMatchOrigin.remembered => 'import_match_remembered',
  },
  ImportRowStatus.excluded => 'transfer_excluded_policy',
  ImportRowStatus.notFound => 'import_no_match',
  ImportRowStatus.inLibrary => 'import_in_library',
  ImportRowStatus.failed => 'import_check_failed',
  ImportRowStatus.skipped => 'import_row_skipped',
  ImportRowStatus.duplicate => 'import_match_duplicate',
};

enum _ReviewAction { replace, skip, forget }

typedef _ImportChoice = ({_ReviewAction action, Series? series, bool remember});

Future<void> reviewImportMatch(
  BuildContext context,
  BulkImportController controller,
  ImportRow row,
) async {
  final auth = getIt<ProfileAuthService>();
  final origin = TransferOrigin(auth, context);
  if (!origin.writable || !controller.canEdit(row)) return;
  final choice = await Navigator.of(context).push<_ImportChoice>(
    AppTransitions.hierarchy<_ImportChoice>(
      context,
      _ImportMatchPicker(
        listenable: Listenable.merge([auth, SettingsManager()]),
        authorized: () => origin.authorized && auth.canWriteLibrary,
        controller: controller,
        row: row,
      ),
    ),
  );
  if (!origin.writable || choice == null) return;
  switch (choice.action) {
    case _ReviewAction.replace:
      await controller.replaceMatch(
        row,
        choice.series!,
        remember: choice.remember,
      );
    case _ReviewAction.skip:
      controller.skip(row);
    case _ReviewAction.forget:
      final forgotten = await controller.forgetCorrection(row);
      if (!forgotten && origin.writable && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_t('import_correction_forget_failed'))),
        );
      }
  }
}

class _ImportMatchPicker extends StatefulWidget {
  const _ImportMatchPicker({
    required this.listenable,
    required this.authorized,
    required this.controller,
    required this.row,
  });

  final Listenable listenable;
  final bool Function() authorized;
  final BulkImportController controller;
  final ImportRow row;

  @override
  State<_ImportMatchPicker> createState() => _ImportMatchPickerState();
}

class _ImportMatchPickerState extends State<_ImportMatchPicker> {
  Timer? _debounce;
  int _generation = 0;
  String _query = '';
  List<Series> _results = const [];
  bool _loading = false;
  bool _failed = false;
  late bool _remember = widget.row.hasSavedCorrection;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _search(String query) {
    _debounce?.cancel();
    final generation = ++_generation;
    final trimmed = query.trim();
    setState(() {
      _query = trimmed;
      _results = const [];
      _loading = trimmed.length >= 2;
      _failed = false;
    });
    if (!_loading) return;
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      if (!widget.authorized()) return;
      try {
        final result = await getIt<SeriesSearchService>().searchSeriesByName(
          trimmed,
        );
        if (!mounted || generation != _generation || !widget.authorized()) {
          return;
        }
        setState(() {
          _results = result;
          _loading = false;
        });
      } catch (_) {
        if (!mounted || generation != _generation || !widget.authorized()) {
          return;
        }
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    });
  }

  void _finish(_ReviewAction action, [Series? series]) => Navigator.pop(
    context,
    (action: action, series: series, remember: _remember),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.listenable,
    builder: (context, _) {
      final row = widget.row;
      final allowed =
          widget.authorized() && widget.controller.rows.contains(row);
      final series = allowed
          ? (_query.isEmpty ? row.candidates : _results)
                .where(widget.controller.eligible)
                .toList()
          : <Series>[];
      return Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: Text(_t('import_change_match')),
            leading: CloseButton(onPressed: () => Navigator.pop(context)),
          ),
          body: !allowed
              ? const SizedBox.shrink()
              : SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  row.query,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  onChanged: _search,
                                  textInputAction: TextInputAction.search,
                                  decoration: InputDecoration(
                                    hintText: _t('import_search_catalogue'),
                                    prefixIcon: const Icon(
                                      Icons.search_rounded,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: _loading
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : _failed
                                ? Center(
                                    child: TextButton(
                                      onPressed: () => _search(_query),
                                      child: Text(_t('retry')),
                                    ),
                                  )
                                : series.isEmpty
                                ? Center(
                                    child: Text(
                                      _t(
                                        _query.length >= 2
                                            ? 'no_results'
                                            : 'import_search_hint',
                                      ),
                                    ),
                                  )
                                : ListView.separated(
                                    keyboardDismissBehavior:
                                        ScrollViewKeyboardDismissBehavior
                                            .onDrag,
                                    itemCount: series.length,
                                    separatorBuilder: (_, _) =>
                                        const Divider(height: 1),
                                    itemBuilder: (context, index) =>
                                        CatalogueSeriesView(
                                          series: series[index],
                                          builder: (context, candidate) =>
                                              !widget.controller.eligible(
                                                candidate,
                                              )
                                              ? const SizedBox.shrink()
                                              : _candidateTile(
                                                  context,
                                                  candidate,
                                                ),
                                        ),
                                  ),
                          ),
                          LayoutBuilder(
                            builder: (context, _) => Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (widget.controller.canRemember(row))
                                    CheckboxListTile(
                                      title: Text(
                                        _t('import_remember_correction'),
                                      ),
                                      subtitle: Text(
                                        _t('import_local_corrections'),
                                      ),
                                      value: _remember,
                                      onChanged: (value) => setState(
                                        () => _remember = value ?? false,
                                      ),
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    children: [
                                      TextButton(
                                        onPressed: () =>
                                            _finish(_ReviewAction.skip),
                                        child: Text(_t('import_skip_row')),
                                      ),
                                      if (row.hasSavedCorrection)
                                        TextButton(
                                          onPressed: () =>
                                              _finish(_ReviewAction.forget),
                                          child: Text(
                                            _t('import_forget_correction'),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      );
    },
  );

  Widget _candidateTile(BuildContext context, Series candidate) {
    final title = candidate.preferredTitle;
    final aliases = candidate.aliases
        .where((item) => item != title)
        .toSet()
        .take(2);
    final metadata = [
      if (candidate.type.isNotEmpty) _t('type_${candidate.type}'),
      if (candidate.year.isNotEmpty) candidate.year,
      if (candidate.authors.isNotEmpty) candidate.authors.first,
      '#${candidate.id}',
    ].join(' · ');
    return ListTile(
      leading: MbCover(
        url: candidate.coverUrl,
        contentRating: candidate.contentRating,
        width: 40,
        height: 58,
        radius: 6,
        memCacheWidth: 120,
      ),
      title: Text(title),
      subtitle: Text(
        [if (aliases.isNotEmpty) aliases.join(' / '), metadata].join('\n'),
        style: TextStyle(color: context.colors.textMuted),
      ),
      trailing: Icon(
        widget.row.matchReviewed && candidate.id == widget.row.match?.id
            ? Icons.check
            : Icons.chevron_right,
      ),
      onTap: () => _finish(_ReviewAction.replace, candidate),
    );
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
      'import_row_skipped': rows
          .where((row) => row.status == ImportRowStatus.skipped)
          .length,
    };
    final ids = <String>{};
    counts['transfer_review_duplicates'] = rows
        .where(
          (row) =>
              row.status == ImportRowStatus.duplicate ||
              (row.canSelect && !ids.add(row.match!.id)),
        )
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
  const ImportReviewDetails(
    this.row,
    this.defaultState, {
    super.key,
    this.destinationLists = const [],
  });

  final ImportRow row;
  final String defaultState;
  final Iterable<String> destinationLists;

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
          if (row.sourceLists.isNotEmpty)
            ('transfer_source_lists_detail', row.sourceLists.join(', ')),
          (
            'transfer_review_lists',
            destinationLists.isEmpty ? missing : destinationLists.join(', '),
          ),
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
