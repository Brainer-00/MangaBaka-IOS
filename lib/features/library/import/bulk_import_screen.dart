import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'package:mangabaka_app/features/library/import/import_review_details.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/core/widgets/design/mb_screen_header.dart';
import 'package:mangabaka_app/desktop/desktop_layout.dart';
import 'package:mangabaka_app/desktop/screens/library/desktop_import_view.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_controller.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/library/import/import_sources.dart';
import 'package:mangabaka_app/features/library/import/transfer_origin.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/core/widgets/app_snack_bar.dart';

/// Add many series to the library from a pasted list of titles.
///
/// Paste, match, prune, add: each line is matched against the catalogue
/// (strictly - see [SeriesMatchService]), the user reviews what matched, and
/// the chosen series go in with a single batch request.
class BulkImportScreen extends StatefulWidget {
  const BulkImportScreen({
    super.key,
    this.initialFormat = ImportFormat.auto,
    this.sourceLabel,
    this.directAniList = false,
    this.allowExternalIds = true,
    this.initialInput,
  });

  final ImportFormat initialFormat;
  final String? sourceLabel;
  final bool directAniList;
  final bool allowExternalIds;
  final String? initialInput;

  static void open(BuildContext context) => Navigator.of(
    context,
  ).push(AppTransitions.slideRight(const BulkImportScreen()));

  @override
  State<BulkImportScreen> createState() => _BulkImportScreenState();
}

class _BulkImportScreenState extends State<BulkImportScreen> {
  late final SeriesMatchService _matcher = SeriesMatchService();
  late final LibraryService _library = getIt<LibraryService>();
  late BulkImportController _controller;
  final _auth = getIt<ProfileAuthService>();
  LibraryCacheLease? _lease;
  late TransferIdentity _identity;
  int _sourceRevision = 0;
  final TextEditingController _text = TextEditingController();

  late ImportFormat _format = widget.initialFormat;
  bool _useStates = true;

  /// The file the text was loaded from, if it was.
  String? _fileName;

  static const List<String> _states = DesktopImportView.states;

  /// Extensions the file picker offers, one per [ImportFormat] that reads a
  /// file.
  static const List<String> _fileExtensions = [
    'txt',
    'csv',
    'json',
    'xml',
    'gz',
    'tachibk',
    'proto',
  ];

  @override
  void initState() {
    super.initState();
    _lease = _auth.libraryLease;
    _identity = transferIdentity(_auth);
    _controller = _makeController(_lease);
    _auth.addListener(_onSession);
    SettingsManager().addListener(_onPolicy);
    _text.text = widget.initialInput ?? '';
    _text.addListener(_onTextChanged);
    final initialIdentity = _identity;
    if (widget.initialInput != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _identity == initialIdentity && _lease != null) _match();
      });
    }
    if (widget.directAniList) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _identity == initialIdentity && _lease != null) {
          _fromAniList();
        }
      });
    }
  }

  BulkImportController _makeController(LibraryCacheLease? lease) {
    LibraryCacheLease current() {
      if (lease == null) {
        throw AuthException(
          message: 'Library account unavailable',
          code: 'LIBRARY_OWNER_REQUIRED',
        );
      }
      _library.checkLease(lease);
      return lease;
    }

    final identity = _identity;
    final settings = SettingsManager();
    return BulkImportController(
      match: _matcher.match,
      rejectOversized: true,
      ratings: ContentRatingFilter.allowed(settings.contentPreferences),
      isCurrent: () =>
          mounted &&
          transferIdentity(_auth) == identity &&
          _auth.canReadLibrary &&
          ModalRoute.isCurrentOf(context) == true,
      matchEntry: (entry) async {
        final original = current();
        final matches = await _matcher.resolve(
          entry,
          allowExternalIds: widget.allowExternalIds,
        );
        _library.checkLease(original);
        if (!mounted || transferIdentity(_auth) != identity) return [];
        return matches
            .where(
              (series) =>
                  series.mergedWith == null &&
                  series.state == 'active' &&
                  (int.tryParse(series.id) ?? 0) > 0,
            )
            .toList();
      },
      submitRows: (rows) async {
        final controller = _controller;
        final revision = controller.reviewRevision;
        final allowed = ContentRatingFilter.allowed(
          settings.contentPreferences,
        );
        bool canSubmit() =>
            mounted &&
            transferIdentity(_auth) == identity &&
            identical(controller, _controller) &&
            revision == controller.reviewRevision &&
            _auth.canReadLibrary &&
            _auth.canWriteLibrary &&
            ModalRoute.of(context)?.isCurrent == true &&
            setEquals(
              allowed,
              ContentRatingFilter.allowed(settings.contentPreferences),
            );
        if (!canSubmit()) {
          return (created: 0, skipped: rows.length, failed: 0, uncertain: 0);
        }
        EntryField<T> field<T>(T? value) =>
            value == null ? const EntryField.omitted() : EntryField.set(value);
        final drafts = <({Series series, LibraryEntryDraft draft})>[];
        for (final item in rows) {
          final match = item.series;
          if (!allowed.contains(match.contentRating)) continue;
          final tracking = item.row.tracking;
          drafts.add((
            series: match,
            draft: LibraryEntryDraft(
              lease: current(),
              seriesId: match.id,
              state: EntryField.set(item.state),
              progressChapter: field(tracking?.chapter),
              progressVolume: field(tracking?.volume),
              numberOfRereads: field(tracking?.rereads),
              startDate: field(tracking?.start),
              finishDate: field(tracking?.finish),
              rating: field(tracking?.rating),
              note: field(tracking?.note),
              priority: field(tracking?.priority),
              isPrivate: field(tracking?.isPrivate),
            ),
          ));
        }
        final omitted = rows.length - drafts.length;
        if (drafts.isEmpty) {
          return (created: 0, skipped: omitted, failed: 0, uncertain: 0);
        }
        try {
          final result = await _library.importLibraryBatch(
            current(),
            drafts,
            canSubmit: canSubmit,
          );
          if (result.outcome == LibraryBulkInsertOutcome.rejected) {
            return (
              created: 0,
              skipped: omitted,
              failed: drafts.length,
              uncertain: 0,
            );
          }
          if (result.outcome != LibraryBulkInsertOutcome.confirmed ||
              result.members == null) {
            return (
              created: 0,
              skipped: omitted + result.skipped,
              failed: 0,
              uncertain: drafts.length - result.skipped,
            );
          }
          return (
            created: result.created,
            skipped: omitted + result.skipped,
            failed: 0,
            uncertain: 0,
          );
        } catch (_) {
          return (
            created: 0,
            skipped: omitted,
            failed: drafts.length,
            uncertain: 0,
          );
        }
      },
      isInLibrary: (id) => _library.confirmLibraryEntryExists(current(), id),
      checkMembership: (series, stillReviewing) async {
        final distinct = {
          for (final item in series) item.id: item,
        }.values.toList();
        final existing = <String>{};
        for (var start = 0; start < distinct.length; start += 100) {
          if (!stillReviewing()) throw StateError('Import review changed');
          final result = await _library.readLibraryBatch(
            current(),
            distinct.skip(start).take(100),
          );
          existing.addAll(result.keys.map((id) => '$id'));
        }
        return existing;
      },
      addBatch: (_, _) =>
          throw StateError('Import requires the reviewed batch path'),
      state: SettingsManager().addLibraryDefaultTab,
    );
  }

  void _onSession() {
    final identity = transferIdentity(_auth);
    if (_identity == identity) return;
    _identity = identity;
    _lease = identity.lease;
    _sourceRevision++;
    _controller.dispose();
    _controller = _makeController(_lease);
    _text.clear();
    setState(() => _fileName = null);
  }

  void _onPolicy() => _controller.updateRatings(
    ContentRatingFilter.allowed(SettingsManager().contentPreferences),
  );

  void _onTextChanged() {
    _sourceRevision++;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _auth.removeListener(_onSession);
    SettingsManager().removeListener(_onPolicy);
    _text.removeListener(_onTextChanged);
    _controller.dispose();
    _matcher.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _match() async {
    final origin = TransferOrigin(_auth, context);
    final controller = _controller;
    final revision = ++_sourceRevision;
    if (!origin.current) return;
    bool current() => origin.current && revision == _sourceRevision;
    if (_text.text.length > ImportFileReader.maxDecompressedBytes) {
      _sourceFailed(const ImportSourceException('transfer_limit'));
      return;
    }
    try {
      await controller.start(
        _text.text,
        format: _format,
        useStates: _useStates,
        fileName: _fileName,
      );
      if (current() && !controller.hasRows) {
        _sourceFailed(const ImportSourceException('import_file_failed'));
      }
    } on FormatException {
      if (!current()) return;
      _sourceFailed(const ImportSourceException('transfer_limit'));
    }
  }

  Future<void> _paste() async {
    final origin = TransferOrigin(_auth, context);
    final revision = ++_sourceRevision;
    if (!origin.current) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final pasted = data?.text;
    if (pasted == null ||
        pasted.trim().isEmpty ||
        !origin.current ||
        revision != _sourceRevision) {
      return;
    }
    setState(() => _fileName = null);
    _text.text = pasted;
  }

  Future<void> _openFile() async {
    final origin = TransferOrigin(_auth, context);
    final revision = ++_sourceRevision;
    bool current() => origin.current && revision == _sourceRevision;
    if (!current()) return;
    final l10n = LocalizationService();
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: _fileExtensions,
        dialogTitle: l10n.translate('import_open_file'),
      );
      if (file == null || !current()) return;
      final declaredSize = file.lengthSync() ?? await file.length();
      if (!current()) return;
      if (declaredSize == null) {
        throw const ImportSourceException('import_file_failed');
      }
      final contents = await readBoundedImportFile(
        declaredSize: declaredSize,
        readBytes: file.readAsBytes,
      );
      if (!current()) return;
      setState(() {
        _fileName = file.name;
        _format = widget.initialFormat;
      });
      _text.text = contents;
    } on ImportSourceException catch (e) {
      if (current()) _sourceFailed(e);
    } catch (_) {
      if (current()) {
        _sourceFailed(const ImportSourceException('import_file_failed'));
      }
    }
  }

  void _sourceFailed(ImportSourceException e) {
    if (!mounted) return;
    AppSnackBar.show(
      context,
      LocalizationService().translate(e.key),
      isError: true,
    );
  }

  /// Loads a public AniList manga list by username into the text box.
  Future<void> _fromAniList() async {
    final origin = TransferOrigin(_auth, context);
    final revision = ++_sourceRevision;
    bool current() => origin.current && revision == _sourceRevision;
    if (!current()) return;
    final l10n = LocalizationService();
    final name = await _askUsername(
      title: l10n.translate('import_anilist'),
      label: l10n.translate('import_username'),
    );
    if (name == null || name.trim().isEmpty || !current()) {
      return;
    }

    final importer = AniListImporter();
    try {
      final json = await importer.fetch(name);
      if (!current()) return;
      setState(() {
        _fileName = 'AniList · ${name.trim()}';
        _format = ImportFormat.auto;
      });
      _text.text = json;
    } on ImportSourceException catch (e) {
      if (current()) _sourceFailed(e);
    } finally {
      importer.dispose();
    }
  }

  Future<String?> _askUsername({required String title, required String label}) {
    var username = '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.colors.surface,
        title: Text(
          title.toUpperCase(),
          style: AppTypography.display(
            color: context.colors.text,
            fontSize: 18,
          ),
        ),
        content: TextField(
          autofocus: true,
          onChanged: (value) => username = value,
          onSubmitted: (v) => Navigator.pop(context, v),
          style: AppTypography.sans(color: context.colors.text),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: AppTypography.sans(
              color: MbPalette.ensureContrast(
                context.colors.textMuted,
                context.colors.surfaceRaised,
                minimum: 4.5,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(LocalizationService().translate('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, username),
            child: Text(LocalizationService().translate('import_fetch')),
          ),
        ],
      ),
    );
  }

  void _clearText() {
    _sourceRevision++;
    setState(() => _fileName = null);
    _text.clear();
  }

  /// Back from the review step returns to the paste step; back from the paste
  /// step leaves the screen.
  void _back() {
    _sourceRevision++;
    if (_controller.hasRows) {
      _controller.reset();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _add() async {
    final origin = TransferOrigin(_auth, context);
    final controller = _controller;
    final l10n = LocalizationService();
    final selection = controller.selection;
    final reviewRevision = controller.reviewRevision;
    final ratings = ContentRatingFilter.allowed(
      SettingsManager().contentPreferences,
    );
    if (!origin.writable || controller.isAdding || selection.isEmpty) return;
    final selected = selection.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.translate('transfer_confirm')),
        content: Text(
          l10n
              .translate('transfer_confirm_detail')
              .replaceAll('{count}', '$selected'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.translate('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.translate('transfer_confirm')),
          ),
        ],
      ),
    );
    if (!origin.writable ||
        confirmed != true ||
        !identical(controller, _controller) ||
        reviewRevision != controller.reviewRevision ||
        !listEquals(controller.selection, selection) ||
        !setEquals(
          ratings,
          ContentRatingFilter.allowed(SettingsManager().contentPreferences),
        )) {
      return;
    }
    try {
      await controller.addSelected();
      if (!mounted || !origin.current || !identical(controller, _controller)) {
        return;
      }
      final report = controller.report;
      if (report == null) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.translate('transfer_report')),
          content: Text(
            l10n
                .translate('transfer_report_detail')
                .replaceAll('{created}', '${report.created}')
                .replaceAll('{skipped}', '${report.skipped}')
                .replaceAll('{unresolved}', '${report.unresolved}')
                .replaceAll('{failed}', '${report.failed}')
                .replaceAll('{uncertain}', '${report.uncertain}'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.translate('mix_picker_done')),
            ),
          ],
        ),
      );
      if (mounted && origin.current && identical(controller, _controller)) {
        if (controller.reviewRevision == reviewRevision) {
          Navigator.of(context).pop();
        } else {
          controller.dismissReport();
        }
      }
    } catch (_) {
      if (mounted && origin.current && identical(controller, _controller)) {
        AppSnackBar.show(
          context,
          l10n.translate('failed_to_add'),
          isError: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = LocalizationService();

    if (DesktopLayout.isActive(context)) {
      return Scaffold(
        backgroundColor: context.colors.background,
        body: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => _lease == null
              ? _message(l10n.translate('import_login_required'))
              : DesktopImportView(
                  controller: _controller,
                  text: _text,
                  format: _format,
                  onFormatChanged: (f) => setState(() => _format = f),
                  useStates: _useStates,
                  onUseStatesChanged: (v) => setState(() => _useStates = v),
                  fileName: _fileName,
                  onBack: _back,
                  onPaste: _paste,
                  onOpenFile: _openFile,
                  onAniList: _fromAniList,
                  onClear: _clearText,
                  onMatch: _match,
                  onAdd: _add,
                ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: mbScreenAppBar(
        title: widget.sourceLabel ?? l10n.translate('import_list'),
      ),
      body: WidgetUtils.responsiveConstraint(
        maxWidth: 760,
        ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => _lease == null
              ? _message(l10n.translate('import_login_required'))
              : (_controller.hasRows ? _results(l10n) : _input(l10n)),
        ),
      ),
    );
  }

  Widget _message(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: AppTypography.sans(color: context.colors.textMuted),
      ),
    ),
  );

  // ─── Paste ─────────────────────────────────────────────────────────────────

  Widget _input(LocalizationService l10n) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          l10n.translate('import_list_subtitle'),
          style: AppTypography.sans(
            color: context.colors.textMuted,
            fontSize: 14,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _text,
          minLines: 10,
          maxLines: 16,
          textAlign: TextAlign.left,
          textAlignVertical: TextAlignVertical.top,
          style: AppTypography.sans(color: context.colors.text),
          decoration: InputDecoration(
            hintText: l10n.translate('import_paste_hint'),
            hintStyle: AppTypography.sans(
              color: MbPalette.ensureContrast(
                context.colors.textMuted,
                context.colors.surfaceRaised,
                minimum: 4.5,
              ),
            ),
            fillColor: context.colors.surfaceRaised,
            contentPadding: const EdgeInsets.all(18),
            // The global input theme is intentionally pill-shaped for compact
            // fields. This tall editor needs the standard card geometry.
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppConstants.cardRadius),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppConstants.cardRadius),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppConstants.cardRadius),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final paste = OutlinedButton.icon(
              onPressed: _paste,
              icon: const Icon(Icons.content_paste_rounded, size: 18),
              label: Text(l10n.translate('import_paste_clipboard')),
            );
            final openFile = OutlinedButton.icon(
              onPressed: _openFile,
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: Text(l10n.translate('import_open_file')),
            );

            if (constraints.maxWidth < 420) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [paste, const SizedBox(height: 8), openFile],
              );
            }

            return Row(
              children: [
                Expanded(child: paste),
                const SizedBox(width: 12),
                Expanded(child: openFile),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _fromAniList,
          icon: const Icon(Icons.cloud_download_outlined, size: 18),
          label: Text(l10n.translate('import_anilist')),
        ),
        const SizedBox(height: 16),
        _formatRow(l10n),
        _stateRow(l10n),
        if (ImportParser.carriesStates(
          _format == ImportFormat.auto
              ? ImportParser.detect(_text.text, fileName: _fileName)
              : _format,
        ))
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _useStates,
            onChanged: (v) => setState(() => _useStates = v),
            title: Text(
              l10n.translate('import_use_statuses'),
              style: AppTypography.sans(color: context.colors.text),
            ),
            subtitle: Text(
              l10n.translate('import_use_statuses_subtitle'),
              style: AppTypography.sans(
                color: context.colors.textMuted,
                fontSize: 12,
              ),
            ),
          ),
        const SizedBox(height: 20),
        ElevatedButton(
          onPressed: _text.text.trim().isEmpty ? null : _match,
          child: Text(l10n.translate('import_match').toUpperCase()),
        ),
      ],
    );
  }

  Widget _formatRow(LocalizationService l10n) {
    return Row(
      children: [
        Expanded(
          child: Text(
            l10n.translate('import_format').toUpperCase(),
            style: AppTypography.monoLabel(
              color: context.colors.textMuted,
              fontSize: 11.5,
            ),
          ),
        ),
        DropdownButton<ImportFormat>(
          value: _format,
          dropdownColor: context.colors.surface,
          underline: const SizedBox.shrink(),
          style: AppTypography.sans(color: context.colors.text),
          items: [
            for (final f in ImportFormat.values)
              DropdownMenuItem(
                value: f,
                child: Text(l10n.translate(DesktopImportView.formatKey(f))),
              ),
          ],
          onChanged: (v) {
            if (v != null) setState(() => _format = v);
          },
        ),
      ],
    );
  }

  Widget _stateRow(LocalizationService l10n) {
    return Row(
      children: [
        Expanded(
          child: Text(
            l10n.translate('import_add_as').toUpperCase(),
            style: AppTypography.monoLabel(
              color: context.colors.textMuted,
              fontSize: 11.5,
            ),
          ),
        ),
        DropdownButton<String>(
          value: _controller.state,
          dropdownColor: context.colors.surface,
          underline: const SizedBox.shrink(),
          style: AppTypography.sans(color: context.colors.text),
          items: [
            for (final s in _states)
              DropdownMenuItem(value: s, child: Text(l10n.translate(s))),
          ],
          onChanged: (v) {
            if (v != null) _controller.setTargetState(v);
          },
        ),
      ],
    );
  }

  // ─── Review ────────────────────────────────────────────────────────────────

  Widget _results(LocalizationService l10n) {
    final c = _controller;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: ImportReviewSummary(c),
        ),
        if (c.isMatching)
          LinearProgressIndicator(
            value: c.progress,
            color: context.colors.progressIndicator,
            backgroundColor: context.colors.surfaceRaised,
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n
                      .translate('import_summary')
                      .replaceAll('{selected}', '${c.selectedCount}')
                      .replaceAll('{total}', '${c.rows.length}'),
                  style: AppTypography.monoLabel(
                    color: context.colors.textMuted,
                    fontSize: 11.5,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => c.selectAll(c.selectedCount == 0),
                child: Text(
                  l10n
                      .translate(c.selectedCount == 0 ? 'select_all' : 'clear')
                      .toUpperCase(),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            itemCount: c.rows.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final row = c.rows[i];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _RowTile(
                    row: row,
                    l10n: l10n,
                    onToggle: () => c.toggle(row),
                    onChange: () => reviewImportMatch(context, c, row),
                  ),
                  ImportReviewDetails(row, c.state),
                ],
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: c.selectedCount == 0 || c.isAdding || c.isMatching
                    ? null
                    : _add,
                style: c.isAdding
                    ? ElevatedButton.styleFrom(
                        disabledBackgroundColor: context.colors.accent,
                        disabledForegroundColor: context.colors.onAccent,
                      )
                    : null,
                child: c.isAdding
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.colors.onAccent,
                        ),
                      )
                    : Text(
                        l10n
                            .translate('import_add_n')
                            .replaceAll('{count}', '${c.selectedCount}')
                            .toUpperCase(),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RowTile extends StatelessWidget {
  final ImportRow row;
  final LocalizationService l10n;
  final VoidCallback onToggle;
  final VoidCallback onChange;

  const _RowTile({
    required this.row,
    required this.l10n,
    required this.onToggle,
    required this.onChange,
  });

  String get _status => switch (row.status) {
    ImportRowStatus.pending => l10n.translate('import_matching'),
    ImportRowStatus.matched =>
      row.matchReviewed ? '' : l10n.translate('transfer_ambiguous'),
    ImportRowStatus.excluded => l10n.translate('transfer_excluded_policy'),
    ImportRowStatus.notFound => l10n.translate('import_no_match'),
    ImportRowStatus.inLibrary => l10n.translate('import_in_library'),
    ImportRowStatus.failed => l10n.translate('import_check_failed'),
  };

  @override
  Widget build(BuildContext context) {
    final match = row.match;
    return match == null
        ? _buildMatch(context, null)
        : CatalogueSeriesView(series: match, builder: _buildMatch);
  }

  Widget _buildMatch(BuildContext context, Series? match) {
    final muted = !row.canSelect;
    final colors = context.colors;
    final title = match?.getDisplayTitle(
      SettingsManager().defaultTitleLanguage,
    );

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(AppConstants.cardRadius),
      child: InkWell(
        onTap: row.canSelect ? onToggle : null,
        borderRadius: BorderRadius.circular(AppConstants.cardRadius),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                height: 58,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: match != null && match.coverUrl.isNotEmpty
                      ? MbCover(
                          url: match.coverUrl,
                          width: 40,
                          height: 58,
                          radius: 6,
                          memCacheWidth: 120,
                          contentRating: match.contentRating,
                        )
                      : Container(color: colors.surfaceRaised),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title ?? row.query,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.sans(
                        color: muted
                            ? MbPalette.ensureContrast(
                                colors.textMuted,
                                colors.surface,
                                minimum: 4.5,
                              )
                            : colors.text,
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                      ),
                    ),
                    if (match != null && title != row.query)
                      Text(
                        row.query,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.sans(
                          color: MbPalette.ensureContrast(
                            colors.textMuted,
                            colors.surface,
                            minimum: 4.5,
                          ),
                          fontSize: 12,
                        ),
                      ),
                    if (_status.isNotEmpty)
                      Text(
                        _status.toUpperCase(),
                        style: AppTypography.monoLabel(
                          color: row.status == ImportRowStatus.inLibrary
                              ? colors.accentOn(colors.surface)
                              : MbPalette.ensureContrast(
                                  colors.textMuted,
                                  colors.surface,
                                  minimum: 4.5,
                                ),
                          fontSize: 10.5,
                        ),
                      ),
                  ],
                ),
              ),
              if (row.candidates.isNotEmpty &&
                  (row.candidates.length > 1 || !row.matchReviewed))
                IconButton(
                  tooltip: l10n.translate('import_change_match'),
                  icon: const Icon(Icons.swap_horiz_rounded),
                  onPressed: onChange,
                ),
              if (row.canSelect)
                Checkbox(
                  value: row.selected,
                  onChanged: (_) => onToggle(),
                  side: BorderSide(
                    color: MbPalette.ensureContrast(
                      colors.border,
                      colors.surface,
                      minimum: 3.0,
                    ),
                    width: 1.5,
                  ),
                  fillColor: WidgetStateProperty.resolveWith(
                    (states) => states.contains(WidgetState.selected)
                        ? colors.accentOn(colors.surface, minimum: 3.0)
                        : Colors.transparent,
                  ),
                  checkColor: MbPalette.readableOn(
                    colors.accentOn(colors.surface, minimum: 3.0),
                  ),
                )
              else
                const SizedBox(width: 48),
            ],
          ),
        ),
      ),
    );
  }
}
