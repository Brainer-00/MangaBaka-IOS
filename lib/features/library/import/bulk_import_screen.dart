import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'package:mangabaka_app/features/library/import/import_review_details.dart';
import 'package:mangabaka_app/features/library/import/import_options.dart';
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
import 'package:mangabaka_app/core/utils/external_url_launcher.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/core/widgets/design/mb_screen_header.dart';
import 'package:mangabaka_app/desktop/desktop_layout.dart';
import 'package:mangabaka_app/desktop/screens/library/desktop_import_view.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_controller.dart';
import 'package:mangabaka_app/features/library/import/import_correction_memory.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/library/import/import_sources.dart';
import 'package:mangabaka_app/features/library/import/transfer_origin.dart';
import 'package:mangabaka_app/features/library/import/universal_import_document.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';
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
    this.sourceInstructions,
    this.allowedExtensions,
    this.offerTitleFallback = false,
    this.acquisitionUrl,
    this.anilistSource,
    this.mappedSource,
  });

  final ImportFormat initialFormat;
  final String? sourceLabel;
  final bool directAniList;
  final bool allowExternalIds;
  final String? initialInput;
  final String? sourceInstructions;
  final List<String>? allowedExtensions;
  final bool offerTitleFallback;
  final String? acquisitionUrl;
  final AniListImportSource? anilistSource;
  final ({String label, List<ImportEntry> entries})? mappedSource;

  bool get hasPreparedSource => anilistSource != null || mappedSource != null;

  static void open(BuildContext context) => Navigator.of(
    context,
  ).push(AppTransitions.hierarchy(context, const BulkImportScreen()));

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

  late ImportFormat _format = widget.anilistSource == null
      ? widget.initialFormat
      : ImportFormat.json;
  bool _useStates = true;
  bool _titleFallback = false;
  Map<int, AccountLibraryList> _targetLists = const {};
  ImportFieldOptions _fieldOptions = const ImportFieldOptions();
  Map<String, AccountLibraryList> _sourceDestinations = const {};
  final _createdLists = <int, String>{};
  int _unconfirmedMemberships = 0;
  static const _maxListsPerEntry = 30;
  bool _loadingLists = false;
  bool _readingFile = false;
  List<ImportEntry>? _validatedEntries;
  AniListImportSource? _aniListSource;

  /// The file the text was loaded from, if it was.
  ({String name, int bytes})? _sourceFile;
  String? get _fileName => _sourceFile?.name;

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
    _aniListSource = widget.anilistSource;
    _validatedEntries = widget.mappedSource?.entries;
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
      matchCanonical: widget.allowExternalIds ? _matcher.loadCanonical : null,
      rejectOversized: true,
      ratings: ContentRatingFilter.allowed(settings.contentPreferences),
      canCorrect: () => _auth.canWriteLibrary,
      correctionMemory: lease == null || !widget.allowExternalIds
          ? null
          : ImportCorrectionMemory(lease.owner.id),
      resolveCandidate: (id) {
        current();
        return getIt<SeriesService>().fetchSeries(id, refresh: true);
      },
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
          allowTitleFallback: !widget.offerTitleFallback || _titleFallback,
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
        final targets = _targetLists;
        final destinations = _sourceDestinations;
        final options = _fieldOptions;
        final allowed = ContentRatingFilter.allowed(
          settings.contentPreferences,
        );
        bool canSubmit() =>
            mounted &&
            transferIdentity(_auth) == identity &&
            identical(controller, _controller) &&
            revision == controller.reviewRevision &&
            identical(targets, _targetLists) &&
            identical(destinations, _sourceDestinations) &&
            identical(options, _fieldOptions) &&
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
        final privateListIds = <int>{};
        for (final item in rows) {
          final match = item.series;
          if (!allowed.contains(match.contentRating)) continue;
          final tracking = item.row.tracking;
          final mapped = item.row.sourceLists
              .map((name) => destinations[name]?.id)
              .nonNulls;
          final lists = {...targets.keys, ...mapped};
          privateListIds.addAll(mapped);
          final privateEntry = options.privateEntry(tracking);
          if (privateEntry) privateListIds.addAll(targets.keys);
          drafts.add((
            series: match,
            draft: LibraryEntryDraft(
              lease: current(),
              seriesId: match.id,
              state: EntryField.set(item.state),
              progressChapter: field(
                options.value<num>(tracking, ImportTrackingField.chapter),
              ),
              progressVolume: field(
                options.value<num>(tracking, ImportTrackingField.volume),
              ),
              numberOfRereads: field(
                options.value<num>(tracking, ImportTrackingField.rereads),
              ),
              startDate: field(
                options.value<String>(tracking, ImportTrackingField.start),
              ),
              finishDate: field(
                options.value<String>(tracking, ImportTrackingField.finish),
              ),
              rating: field(
                options.value<num>(tracking, ImportTrackingField.rating),
              ),
              note: field(
                options.value<String>(tracking, ImportTrackingField.note),
              ),
              readLink: field(
                options.value<String>(tracking, ImportTrackingField.readLink),
              ),
              priority: field(
                options.value<num>(tracking, ImportTrackingField.priority),
              ),
              isPrivate: EntryField.set(privateEntry),
              lists: field(lists.isEmpty ? null : lists.toList()),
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
            privateListIds: privateListIds,
          );
          if (result.outcome == LibraryBulkInsertOutcome.rejected) {
            return (
              created: 0,
              skipped: omitted,
              failed: drafts.length,
              uncertain: 0,
            );
          }
          _unconfirmedMemberships += result.unconfirmedMemberships;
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
    setState(() {
      _sourceFile = null;
      _aniListSource = null;
      _validatedEntries = null;
      _targetLists = const {};
      _fieldOptions = const ImportFieldOptions();
      _useStates = true;
      _sourceDestinations = const {};
      _createdLists.clear();
      _loadingLists = false;
      _readingFile = false;
    });
  }

  void _onPolicy() => _controller.updateRatings(
    ContentRatingFilter.allowed(SettingsManager().contentPreferences),
  );

  void _onTextChanged() {
    _sourceRevision++;
    if (mounted) {
      setState(() {
        _sourceDestinations = const {};
        _validatedEntries = null;
        _fieldOptions = const ImportFieldOptions();
      });
    }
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
    if (!origin.current || _readingFile) return;
    bool current() => origin.current && revision == _sourceRevision;
    if (_text.text.length > ImportFileReader.maxDecompressedBytes) {
      _sourceFailed(const ImportSourceException('transfer_limit'));
      return;
    }
    try {
      final text = _text.text;
      final input = (text, _format, _fileName);
      var entries = _aniListSource?.entries ?? _validatedEntries;
      if (entries == null && text.length >= 65536) {
        setState(() => _readingFile = true);
        try {
          entries = await compute(_validateImportSource, input);
        } finally {
          if (origin.authorized) setState(() => _readingFile = false);
        }
      }
      if (!current()) return;
      if (entries == null) {
        await controller.start(
          text,
          format: _format,
          useStates: _useStates,
          fileName: _fileName,
        );
      } else {
        await controller.startEntries(entries, useStates: _useStates);
      }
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
    setState(() => _sourceFile = null);
    _text.text = pasted;
  }

  Future<void> _openFile() async {
    final origin = TransferOrigin(_auth, context);
    if (!origin.current || _readingFile) return;
    final revision = ++_sourceRevision;
    bool current() => origin.current && revision == _sourceRevision;
    final l10n = LocalizationService();
    setState(() => _readingFile = true);
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions:
            widget.allowedExtensions ??
            (widget.sourceLabel != null &&
                    widget.initialFormat == ImportFormat.plain
                ? const ['txt']
                : _fileExtensions),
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
        requireMihonBackup:
            widget.allowedExtensions != null &&
            widget.initialFormat == ImportFormat.plain,
      );
      if (!current()) return;
      List<ImportEntry>? entries;
      if (widget.allowedExtensions != null) {
        final format = widget.initialFormat;
        final source = file.name;
        final List<ImportEntry> parsed;
        if (widget.offerTitleFallback && format == ImportFormat.csv) {
          parsed = await compute(_validateComicKSource, contents);
        } else {
          parsed = await compute(_validateImportSource, (
            contents,
            format,
            source,
          ));
        }
        if (!current()) return;
        if (parsed.isEmpty) {
          _sourceFailed(const ImportSourceException('import_file_failed'));
          return;
        }
        entries = parsed;
      }
      _text.text = contents;
      setState(() {
        _sourceFile = (name: file.name, bytes: declaredSize);
        _format = widget.initialFormat;
        _validatedEntries = entries;
      });
    } on ImportSourceException catch (e) {
      if (current()) _sourceFailed(e);
    } on FormatException catch (failure) {
      if (current()) {
        _sourceFailed(
          ImportSourceException(switch (failure.message) {
            'Import title limit exceeded' ||
            'Too many CSV rows' => 'transfer_limit',
            _ => 'import_file_failed',
          }),
        );
      }
    } catch (_) {
      if (current()) {
        _sourceFailed(const ImportSourceException('import_file_failed'));
      }
    } finally {
      if (origin.authorized) setState(() => _readingFile = false);
    }
  }

  Future<void> _chooseTargetList() async {
    final origin = TransferOrigin(_auth, context);
    final lease = origin.identity.lease;
    if (lease == null || !origin.writable || _loadingLists) return;
    setState(() => _loadingLists = true);
    try {
      final lists = await _library.importTargetLists(lease);
      if (!mounted || !origin.writable) return;
      final t = LocalizationService().translate;
      final chosen = {
        for (final list in lists)
          if (_targetLists.containsKey(list.id)) list.id: list,
      };
      final accepted = await _listDialog<bool>(
        origin,
        (dialogContext) => StatefulBuilder(
          builder: (context, redraw) => AlertDialog(
            title: Text(t('transfer_target_list')),
            content: SizedBox(
              width: 380,
              child: lists.isEmpty
                  ? Text(t('transfer_no_owned_lists'))
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: lists.length,
                      itemBuilder: (context, i) {
                        final list = lists[i];
                        final selected = chosen.containsKey(list.id);
                        return CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: selected,
                          title: Text(list.name),
                          subtitle: Text(
                            t(
                              list.isPrivate
                                  ? 'collection_private'
                                  : 'collection_public',
                            ),
                          ),
                          onChanged:
                              !selected && chosen.length >= _maxListsPerEntry
                              ? null
                              : (value) => redraw(() {
                                  if (value == true) {
                                    chosen[list.id] = list;
                                  } else {
                                    chosen.remove(list.id);
                                  }
                                }),
                        );
                      },
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(t('cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(t('mix_picker_done')),
              ),
            ],
          ),
        ),
      );
      if (origin.writable && accepted == true) {
        setState(() => _targetLists = Map.unmodifiable(chosen));
      }
    } catch (_) {
      if (origin.current) {
        _sourceFailed(
          const ImportSourceException('transfer_lists_unavailable'),
        );
      }
    } finally {
      if (origin.authorized) setState(() => _loadingLists = false);
    }
  }

  Future<void> _chooseImportOptions() async {
    final origin = TransferOrigin(_auth, context);
    final controller = _controller;
    if (!origin.writable || controller.isAdding || controller.isMatching) {
      return;
    }
    final revision = controller.reviewRevision;
    final options = await _listDialog<ImportReviewOptions>(
      origin,
      (_) => ImportOptionsDialog(
        initial: (
          fields: _fieldOptions,
          useSourceStates: controller.useSourceStates,
          defaultState: controller.state,
        ),
        available: ImportTrackingField.values
            .where(
              (field) => controller.rows.any(
                (row) => row.tracking?.valueOf(field) != null,
              ),
            )
            .toSet(),
        hasSourceStates: controller.rows.any((row) => row.sourceState != null),
        hasPublicEntries: controller.rows.any(
          (row) => row.tracking?.isPrivate == false,
        ),
      ),
    );
    if (!origin.writable ||
        options == null ||
        !identical(controller, _controller) ||
        revision != controller.reviewRevision) {
      return;
    }
    setState(() {
      _fieldOptions = options.fields;
      _useStates = options.useSourceStates;
    });
    controller.setUseSourceStates(options.useSourceStates);
    controller.setTargetState(options.defaultState);
  }

  Future<void> _mapSourceList(String name) async {
    final origin = TransferOrigin(_auth, context);
    final lease = origin.identity.lease;
    final controller = _controller;
    if (lease == null ||
        !origin.writable ||
        _loadingLists ||
        controller.isAdding) {
      return;
    }
    final revision = controller.reviewRevision;
    bool current() =>
        origin.writable &&
        identical(controller, _controller) &&
        revision == controller.reviewRevision;
    final t = LocalizationService().translate;
    setState(() => _loadingLists = true);
    try {
      final ownLists = await _library.importTargetLists(lease);
      if (!current()) return;
      final normalized = LibraryCollections.normalizeListName(name);
      final key = LibraryCollections.listNameKey(normalized);
      final collision = ownLists.any(
        (list) => LibraryCollections.listNameKey(list.name) == key,
      );
      final choices = ownLists.where((list) => list.isPrivate).toList();
      final action = await _listDialog<int>(
        origin,
        (dialog) => SimpleDialog(
          title: Text(name),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
              child: Text(
                t(
                  collision
                      ? 'transfer_mapping_collision'
                      : 'transfer_mapping_privacy',
                ),
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, 0),
              child: Text(t('transfer_mapping_omit')),
            ),
            if (!collision && LibraryCollections.validListName(normalized))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog, -1),
                child: Text(t('transfer_mapping_create')),
              ),
            for (final list in choices)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog, list.id),
                child: Text(
                  t('transfer_mapping_reuse').replaceAll('{name}', list.name),
                ),
              ),
          ],
        ),
      );
      if (action == null || !current()) return;
      AccountLibraryList? destination;
      if (action == -1) {
        final confirmed = await _listDialog<bool>(
          origin,
          (dialog) => AlertDialog(
            title: Text(t('transfer_mapping_create')),
            content: Text(
              t('transfer_mapping_confirm').replaceAll('{name}', normalized),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(t('cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(t('transfer_confirm')),
              ),
            ],
          ),
        );
        if (confirmed != true || !current()) return;
        AccountLibraryList? created;
        final result = await _library.saveCollection(
          lease,
          name: normalized,
          isPrivate: true,
          canSubmit: current,
          onConfirmed: (list) => created = list,
        );
        if (!current()) return;
        if (result == CollectionWriteOutcome.uncertain) {
          _sourceFailed(
            const ImportSourceException('transfer_mapping_uncertain'),
          );
          return;
        }
        destination = created;
        if (destination == null) {
          _sourceFailed(
            const ImportSourceException('transfer_mapping_readback'),
          );
          return;
        }
        _createdLists[destination.id] = destination.name;
      } else if (action > 0) {
        destination = choices.singleWhere((list) => list.id == action);
      }
      final mappings = Map<String, AccountLibraryList>.of(_sourceDestinations);
      if (destination == null) {
        mappings.remove(name);
      } else {
        mappings[name] = destination;
      }
      setState(() => _sourceDestinations = Map.unmodifiable(mappings));
    } catch (_) {
      if (current()) {
        _sourceFailed(
          const ImportSourceException('transfer_lists_unavailable'),
        );
      }
    } finally {
      if (origin.authorized) setState(() => _loadingLists = false);
    }
  }

  Future<void> _chooseSourceList(Set<String> sourceLists) async {
    final t = LocalizationService().translate;
    final origin = TransferOrigin(_auth, context);
    final controller = _controller;
    final names = sourceLists.toList()..sort();
    final name = await _listDialog<String>(
      origin,
      (dialog) => AlertDialog(
        title: Text(t('transfer_source_lists')),
        content: SizedBox(
          width: 380,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: names.length,
            itemBuilder: (context, i) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(names[i]),
              subtitle: Text(
                _sourceDestinations[names[i]]?.name ??
                    t('transfer_mapping_omit'),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pop(dialog, names[i]),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('cancel')),
          ),
        ],
      ),
    );
    if (name != null && origin.writable && identical(controller, _controller)) {
      await _mapSourceList(name);
    }
  }

  Future<T?> _listDialog<T>(TransferOrigin origin, WidgetBuilder build) =>
      showDialog<T>(
        context: context,
        builder: (dialog) => ListenableBuilder(
          listenable: _auth,
          builder: (_, _) {
            if (origin.authorized && _auth.canWriteLibrary) {
              return build(dialog);
            }
            final t = LocalizationService().translate;
            return AlertDialog(
              content: Text(t('transfer_lists_unavailable')),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: Text(t('cancel')),
                ),
              ],
            );
          },
        ),
      );

  void _sourceFailed(ImportSourceException e) {
    if (!mounted) return;
    AppSnackBar.show(
      context,
      LocalizationService().translate(e.key),
      isError: true,
    );
  }

  /// Loads a public AniList manga list into the same review used by the hub.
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
      final source = await importer.fetch(name, current: current);
      if (!mounted || !current() || !origin.writable) return;
      Navigator.of(context).push(
        AppTransitions.hierarchy(
          context,
          BulkImportScreen(
            sourceLabel: l10n.translate('transfer_anilist'),
            anilistSource: source,
          ),
        ),
      );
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
    setState(() => _sourceFile = null);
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
    final targets = _targetLists;
    final destinations = _sourceDestinations;
    final options = _fieldOptions;
    final ratings = ContentRatingFilter.allowed(
      SettingsManager().contentPreferences,
    );
    if (!origin.writable ||
        controller.isAdding ||
        controller.isCheckingMatch ||
        controller.isMatching ||
        controller.remainingToMatch > 0 ||
        selection.isEmpty) {
      return;
    }
    final selected = selection.length;
    final selectedRows = controller.rows.where(
      (row) => row.selected && row.canSelect,
    );
    final hasPrivateRows = selectedRows.any(
      (row) => options.privateEntry(row.tracking),
    );
    if (hasPrivateRows && targets.values.any((list) => !list.isPrivate)) {
      _sourceFailed(
        const ImportSourceException('transfer_private_target_conflict'),
      );
      return;
    }
    final withTooManyLists = selectedRows.any(
      (row) =>
          {
            ...targets.keys,
            ...row.sourceLists.map((name) => destinations[name]?.id).nonNulls,
          }.length >
          _maxListsPerEntry,
    );
    if (withTooManyLists) {
      _sourceFailed(const ImportSourceException('transfer_mapping_limit'));
      return;
    }
    final usedSources = {for (final row in selectedRows) ...row.sourceLists};
    final mappedCount = usedSources.where(destinations.containsKey).length;
    final membershipSummary = l10n
        .translate('transfer_confirm_memberships')
        .replaceAll('{lists}', '${targets.length}')
        .replaceAll('{mapped}', '$mappedCount')
        .replaceAll('{omitted}', '${usedSources.length - mappedCount}');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.translate('transfer_confirm')),
        content: Text(
          [
            l10n
                .translate('transfer_confirm_detail')
                .replaceAll('{count}', '$selected'),
            if (targets.isNotEmpty || usedSources.isNotEmpty) membershipSummary,
            if (hasPrivateRows) l10n.translate('transfer_confirm_private'),
            if (selectedRows.any(
              (row) =>
                  !options.privateEntry(row.tracking) &&
                  (options.value<String>(
                            row.tracking,
                            ImportTrackingField.note,
                          ) !=
                          null ||
                      options.value<String>(
                            row.tracking,
                            ImportTrackingField.readLink,
                          ) !=
                          null),
            ))
              l10n.translate('transfer_confirm_sensitive'),
          ].join('\n\n'),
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
        !identical(targets, _targetLists) ||
        !identical(destinations, _sourceDestinations) ||
        !identical(options, _fieldOptions) ||
        reviewRevision != controller.reviewRevision ||
        !listEquals(controller.selection, selection) ||
        !setEquals(
          ratings,
          ContentRatingFilter.allowed(SettingsManager().contentPreferences),
        )) {
      return;
    }
    try {
      _unconfirmedMemberships = 0;
      await controller.addSelected();
      if (!mounted || !origin.current || !identical(controller, _controller)) {
        return;
      }
      final report = controller.report;
      if (report == null) return;
      final result = ImportResultDialog(
        report: report,
        unconfirmedMemberships: _unconfirmedMemberships,
        createdLists: _createdLists.values.toList(growable: false),
      );
      await showDialog<void>(context: context, builder: (_) => result);
      if (mounted && origin.current && identical(controller, _controller)) {
        if (controller.reviewRevision == reviewRevision &&
            !result.needsReview) {
          if (widget.initialFormat == ImportFormat.mangaUpdates) {
            _text.clear();
            setState(() {
              _sourceFile = null;
              _createdLists.clear();
            });
            controller.reset();
          } else {
            Navigator.of(context).pop();
          }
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

    if (DesktopLayout.isActive(context) &&
        widget.sourceLabel == null &&
        !widget.hasPreparedSource) {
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
                  importOptions: _reviewOptions(l10n),
                  fieldOptions: _fieldOptions,
                  destinations: _destinationNames,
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
              : widget.hasPreparedSource &&
                    _aniListSource == null &&
                    _validatedEntries == null
              ? _message(l10n.translate('import_source_cancelled'))
              : (_controller.hasRows ? _review(l10n) : _input(l10n)),
        ),
      ),
    );
  }

  Widget _review(LocalizationService l10n) {
    return ImportReviewView(
      controller: _controller,
      onConfirm: _add,
      destinations: _destinationNames,
      fieldOptions: _fieldOptions,
      listOptions: _reviewOptions(l10n),
    );
  }

  Iterable<String> _destinationNames(ImportRow row) => {
    ..._targetLists.values.map((list) => list.name),
    ...row.sourceLists.map((name) => _sourceDestinations[name]?.name).nonNulls,
  };

  Widget? _reviewOptions(LocalizationService l10n) {
    final controller = _controller;
    if (!controller.hasRows || controller.isMatching) return null;
    final enabled =
        !_loadingLists && !controller.isAdding && !controller.isCheckingMatch;
    final sourceLists = {for (final row in controller.rows) ...row.sourceLists};
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      children: [
        TextButton.icon(
          onPressed: enabled ? _chooseImportOptions : null,
          icon: const Icon(Icons.tune),
          label: Text(l10n.translate('transfer_import_options')),
        ),
        TextButton.icon(
          onPressed: enabled ? _chooseTargetList : null,
          icon: const Icon(Icons.playlist_add),
          label: Text(l10n.translate('transfer_destinations')),
        ),
        if (sourceLists.isNotEmpty)
          TextButton.icon(
            onPressed: enabled ? () => _chooseSourceList(sourceLists) : null,
            icon: const Icon(Icons.playlist_add_check),
            label: Text(l10n.translate('transfer_source_lists')),
          ),
      ],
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
    final fileSource =
        widget.allowedExtensions != null && !widget.directAniList;
    final titlesOnly =
        widget.initialFormat == ImportFormat.plain &&
        widget.sourceLabel != null &&
        !fileSource;
    final source = _aniListSource;
    final prepared = widget.hasPreparedSource;
    final entries = source?.entries ?? _validatedEntries;
    final ready = entries?.isNotEmpty ?? _text.text.trim().isNotEmpty;
    final showSourceStatuses =
        entries?.any((entry) => entry.state != null) ??
        (ready &&
            !fileSource &&
            !prepared &&
            !titlesOnly &&
            _format != ImportFormat.auto &&
            ImportParser.carriesStates(_format));
    final sourceLists = {
      for (final entry in entries ?? const <ImportEntry>[])
        ...entry.sourceLists,
    };
    final coverage = switch (widget.initialFormat) {
      ImportFormat.myAnimeList => 'transfer_xml_import_fields',
      ImportFormat.mangaUpdates => 'transfer_mu_import_fields',
      ImportFormat.csv when widget.offerTitleFallback =>
        'transfer_comick_import_fields',
      ImportFormat.plain when fileSource => 'transfer_mihon_import_fields',
      _ => null,
    };
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          l10n.translate(
            source != null
                ? 'anilist_field_coverage'
                : widget.mappedSource != null
                ? 'transfer_mapped_ready'
                : widget.sourceInstructions ?? 'import_list_subtitle',
          ),
          style: AppTypography.sans(
            color: context.colors.textMuted,
            fontSize: 14,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 16),
        if (widget.acquisitionUrl case final url?) ...[
          OutlinedButton.icon(
            onPressed: () async {
              if (!await ExternalUrlLauncher.launch(url) && mounted) {
                _sourceFailed(
                  const ImportSourceException('profile_link_failed'),
                );
              }
            },
            icon: const Icon(Icons.open_in_new),
            label: Text(
              l10n.translate(
                widget.initialFormat == ImportFormat.myAnimeList
                    ? widget.allowExternalIds
                          ? 'transfer_open_mal_export'
                          : 'transfer_open_malscraper'
                    : 'transfer_open_source',
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (prepared)
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.task_outlined),
              title: Text(source?.username ?? widget.mappedSource!.label),
              subtitle: Text(
                ready
                    ? _readyCount(l10n, entries!.length)
                    : l10n.translate('anilist_empty_collection'),
              ),
            ),
          ),
        if (widget.allowedExtensions == null && !prepared)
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
        if (fileSource) ...[
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(
                _validatedEntries == null
                    ? Icons.folder_open_rounded
                    : Icons.description_outlined,
              ),
              title: Text(_fileName ?? l10n.translate('import_open_file')),
              subtitle: Text(
                _validatedEntries == null
                    ? widget.allowedExtensions!
                          .map((type) => type.toUpperCase())
                          .join(' · ')
                    : '${_readyCount(l10n, _validatedEntries!.length)} · ${_fileSize(_sourceFile!.bytes)}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _readingFile ? null : _openFile,
            ),
          ),
          if (_readingFile) const LinearProgressIndicator(minHeight: 2),
          if (coverage != null) ...[
            const SizedBox(height: 12),
            Text(
              l10n.translate(coverage),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ] else if (!widget.directAniList && !prepared)
          LayoutBuilder(
            builder: (context, constraints) {
              final paste = OutlinedButton.icon(
                onPressed: _readingFile ? null : _paste,
                icon: const Icon(Icons.content_paste_rounded, size: 18),
                label: Text(l10n.translate('import_paste_clipboard')),
              );
              final openFile = OutlinedButton.icon(
                onPressed: _readingFile ? null : _openFile,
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
        if (!prepared &&
            !titlesOnly &&
            (widget.allowedExtensions == null || widget.directAniList))
          OutlinedButton.icon(
            onPressed: _fromAniList,
            icon: const Icon(Icons.cloud_download_outlined, size: 18),
            label: Text(l10n.translate('import_anilist')),
          ),
        const SizedBox(height: 16),
        if (widget.allowedExtensions == null && !prepared && !titlesOnly)
          _formatRow(l10n),
        if ((!fileSource && !prepared) || ready) _stateRow(l10n),
        if (widget.offerTitleFallback && ready)
          SwitchListTile(
            title: Text(l10n.translate('import_exact_title_fallback')),
            subtitle: Text(l10n.translate('import_exact_title_fallback_help')),
            value: _titleFallback,
            onChanged: (value) => setState(() => _titleFallback = value),
          ),
        if (showSourceStatuses)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _useStates,
            onChanged: (v) => setState(() => _useStates = v),
            title: Text(
              l10n.translate(
                source != null ? 'anilist_use_statuses' : 'import_use_statuses',
              ),
              style: AppTypography.sans(color: context.colors.text),
            ),
            subtitle: Text(
              l10n.translate(
                source != null
                    ? 'anilist_use_statuses_detail'
                    : 'import_use_statuses_subtitle',
              ),
              style: AppTypography.sans(
                color: context.colors.textMuted,
                fontSize: 12,
              ),
            ),
          ),
        const SizedBox(height: 20),
        if (ready)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.playlist_add),
            title: Text(l10n.translate('transfer_target_list')),
            subtitle: Text(
              _targetLists.isEmpty
                  ? l10n.translate('transfer_no_list')
                  : _targetLists.values.map((list) => list.name).join(', '),
            ),
            onTap: _loadingLists ? null : _chooseTargetList,
          ),
        if (sourceLists.isNotEmpty)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.playlist_add_check),
            title: Text(l10n.translate('transfer_source_lists')),
            subtitle: Text(
              sourceLists.length == 1
                  ? l10n.translate('anilist_one_source_list')
                  : l10n
                        .translate('anilist_source_list_count')
                        .replaceAll('{count}', '${sourceLists.length}'),
            ),
            onTap: _loadingLists ? null : () => _chooseSourceList(sourceLists),
          ),
        ElevatedButton(
          onPressed: !ready || _readingFile ? null : _match,
          child: Text(l10n.translate('import_match').toUpperCase()),
        ),
      ],
    );
  }

  String _readyCount(LocalizationService l10n, int count) => count == 1
      ? l10n.translate('transfer_one_title_ready')
      : l10n.translate('transfer_source_ready').replaceAll('{count}', '$count');

  String _fileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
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
}

List<ImportEntry> _validateImportSource(
  (String, ImportFormat, String?) input,
) => ImportParser.parse(
  input.$1,
  format: input.$2,
  fileName: input.$3,
  rejectOversized: true,
  titleLimit: ImportParser.maxReviewTitles,
);

List<ImportEntry> _validateComicKSource(String text) =>
    UniversalImportDocument.parse(text).comicKEntries();

class ImportReviewView extends StatelessWidget {
  const ImportReviewView({
    super.key,
    required this.controller,
    required this.onConfirm,
    this.listOptions,
    this.destinations,
    this.fieldOptions = const ImportFieldOptions(),
  });

  final BulkImportController controller;
  final VoidCallback onConfirm;
  final Widget? listOptions;
  final Iterable<String> Function(ImportRow)? destinations;
  final ImportFieldOptions fieldOptions;

  @override
  Widget build(BuildContext context) {
    final l10n = LocalizationService();
    final c = controller;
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
        if (!c.isMatching && c.remainingToMatch > 0)
          TextButton.icon(
            onPressed: c.isAdding || c.isCheckingMatch
                ? null
                : c.continueMatching,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(
              l10n
                  .translate('transfer_continue_matching')
                  .replaceAll('{count}', '${c.remainingToMatch}'),
            ),
          ),
        ?listOptions,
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
                    onChange: c.canEdit(row)
                        ? () => reviewImportMatch(context, c, row)
                        : null,
                  ),
                  ImportReviewDetails(
                    row,
                    c.state,
                    useSourceState: c.useSourceStates,
                    fieldOptions: fieldOptions,
                    destinationLists: destinations?.call(row) ?? const [],
                  ),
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
                onPressed:
                    c.selectedCount == 0 ||
                        c.isAdding ||
                        c.isMatching ||
                        c.isCheckingMatch ||
                        c.remainingToMatch > 0
                    ? null
                    : onConfirm,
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
  final VoidCallback? onChange;

  const _RowTile({
    required this.row,
    required this.l10n,
    required this.onToggle,
    required this.onChange,
  });

  String get _status => l10n.translate(importReviewStatusKey(row));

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
              if (onChange != null)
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
