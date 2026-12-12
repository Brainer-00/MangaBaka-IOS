import 'package:mangabaka_app/features/series/services/series_service.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/network/api_client.dart';
import 'package:mangabaka_app/core/network/api_envelope.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/library/import/import_correction_memory.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

/// Resolves a pasted title to canonical series via `/v2/series/match`.
///
/// Match is deliberately strict: it returns nothing rather than guessing when a
/// title is not close to exact, which is what a bulk import wants - a wrong
/// series silently added to a library is worse than a line left unmatched.
class SeriesMatchService {
  final ApiClient _api;

  SeriesMatchService({http.Client? client, ApiClient? api})
    : _api = api ?? ApiClient(healthContext: 'series-match', client: client);

  /// Candidates for [title], best first. Not filtered by the user's content
  /// preference: they named this title, and dropping it would look like a bug.
  Future<List<Series>> match(String title, {int limit = 5}) {
    return _api.getJson(
      ApiClient.uri('${AppConstants.baseApiUrlV2}/series/match', {
        'q': title,
        'limit': limit,
      }),
      operation: 'match series',
      parse: (json) => parseDataList(
        json,
        Series.fromSimilarJson,
      ).where((s) => s.state.isEmpty || s.state == 'active').toList(),
    );
  }

  Future<List<Series>> resolve(
    ImportEntry entry, {
    bool allowExternalIds = true,
    bool allowTitleFallback = true,
  }) async {
    final reference = entry.reference;
    if (allowExternalIds && reference?.source == 'mangabaka') {
      return (await loadCanonical({reference!.id})).values.toList();
    }
    final references = [
      if (allowExternalIds) ...[?reference, ...entry.alternateReferences],
    ];
    for (final reference in references) {
      try {
        final results = await _api.getJson(
          ApiClient.uri(
            '${AppConstants.baseApiUrl}/source/${reference.source}/${reference.id}',
          ),
          operation: 'resolve import provider ID',
          parse: (json) {
            final data = json['data'];
            if (data is! Map || data['series'] is! List) {
              throw const FormatException('Invalid series lookup data');
            }
            return (data['series'] as List)
                .whereType<Map<String, dynamic>>()
                .map(Series.fromJson)
                .where(
                  (series) =>
                      series.state == 'active' && series.mergedWith == null,
                )
                .toList();
          },
        );
        if (results.isNotEmpty) return results;
      } on ApiException catch (error) {
        if (error.statusCode != 404) rethrow;
      }
    }
    return allowTitleFallback ? match(entry.title) : const [];
  }

  Future<Map<String, Series>> loadCanonical(Set<String> ids) => _api.getJson(
    ApiClient.uri('${AppConstants.baseApiUrlV2}/series/batch', {'id': ids}),
    operation: 'Resolve portable import IDs',
    parse: (json) => {
      for (final series in parseDataList(json, Series.fromSimilarJson))
        if (ids.contains(series.id) &&
            series.state == 'active' &&
            !series.isInactive)
          series.id: series,
    },
  );

  void dispose() => _api.close();
}

enum ImportRowStatus {
  /// Waiting for its turn to be matched.
  pending,

  /// A series was found and the row can be added.
  matched,

  /// Nothing matched the title.
  notFound,

  /// The series is already in the user's library, so it is left alone (adding
  /// it again would overwrite its state).
  inLibrary,

  /// No allowed candidate remains, or the previously chosen title was blocked.
  excluded,

  /// The lookup itself failed.
  failed,

  /// The user explicitly left the source row out of the import.
  skipped,

  /// Another selected row already targets this canonical series.
  duplicate,
}

enum ImportMatchOrigin { automatic, corrected, remembered }

/// One line of the pasted list and what it resolved to.
class ImportRow {
  final String query;
  final ImportTracking? tracking;
  final ImportReference? reference;
  final List<ImportReference> alternateReferences;
  final Set<String> sourceLists;

  /// The state this row's source asked for (a MyAnimeList "On-Hold", a CSV
  /// status column), or null to use the state chosen for the whole import.
  final String? sourceState;
  ImportRowStatus status = ImportRowStatus.pending;
  List<Series> candidates = const [];
  int chosen = 0;
  bool selected = false;
  bool matchReviewed = true;
  ImportMatchOrigin matchOrigin = ImportMatchOrigin.automatic;
  bool hasSavedCorrection = false;
  int _selectionRevision = 0;

  ImportRow(
    this.query, {
    this.sourceState,
    this.tracking,
    this.reference,
    this.alternateReferences = const [],
    this.sourceLists = const {},
  });

  Series? get match =>
      candidates.elementAtOrNull(chosen < 0 ? candidates.length : chosen);

  bool get canSelect => status == ImportRowStatus.matched && matchReviewed;
}

/// State behind the bulk-import screen: parse a pasted list, match every line,
/// let the user prune, then add the chosen series in one batch.
typedef ReviewedImportRow = ({ImportRow row, Series series, String state});
typedef ImportBatchReport = ({
  int created,
  int skipped,
  int failed,
  int uncertain,
});

typedef ImportReport = ({
  int created,
  int existing,
  int skipped,
  int unresolved,
  int failed,
  int uncertain,
});

class BulkImportController extends ChangeNotifier {
  static final _logger = LoggingService.logger;

  /// Longest list accepted. Each line is a request, so an accidental paste of a
  /// whole document should not become hundreds of them.
  static const int maxTitles = ImportParser.maxTitles;

  /// Matches in flight at once - enough to be quick, few enough to stay under
  /// the API's rate limit.
  static const int _concurrency = 4;
  static const int _largeReviewWindow = 50;

  final Future<List<Series>> Function(String title) _match;
  final Future<List<Series>> Function(ImportEntry entry)? matchEntry;
  final Future<Map<String, Series>> Function(Set<String> ids)? matchCanonical;
  final Future<ImportBatchReport> Function(List<ReviewedImportRow> rows)?
  submitRows;
  final bool rejectOversized;
  ImportReport? report;
  final Future<bool> Function(String seriesId) _isInLibrary;
  final Future<Set<String>> Function(List<String> seriesIds)?
  _existingSeriesIds;
  final Future<Set<String>> Function(List<Series>, bool Function())?
  checkMembership;
  final Future<int> Function(List<String> seriesIds, String state) _addBatch;

  BulkImportController({
    required Future<List<Series>> Function(String title) match,
    required Future<bool> Function(String seriesId) isInLibrary,
    Future<Set<String>> Function(List<String> seriesIds)? existingSeriesIds,
    required Future<int> Function(List<String> seriesIds, String state)
    addBatch,
    String state = 'plan_to_read',
    this.matchEntry,
    this.matchCanonical,
    this.checkMembership,
    this.submitRows,
    this.rejectOversized = false,
    this.isCurrent,
    this.canCorrect,
    this.resolveCandidate,
    this.correctionMemory,
    Set<String>? ratings,
  }) : _match = match,
       _isInLibrary = isInLibrary,
       _existingSeriesIds = existingSeriesIds,
       _addBatch = addBatch,
       _state = state,
       _ratings = ratings == null ? null : Set.unmodifiable(ratings);

  List<ImportRow> _rows = [];
  final _queuedRows = <ImportRow>{};
  String _state;
  bool _useSourceStates = true;
  bool _matching = false;
  bool _adding = false;
  int _matchedCount = 0;
  bool _disposed = false;
  int _revision = 0;
  Set<String>? _ratings;
  final bool Function()? isCurrent;
  final bool Function()? canCorrect;
  final Future<Series> Function(String seriesId)? resolveCandidate;
  final ImportCorrectionMemory? correctionMemory;

  bool _current(int revision) =>
      !_disposed && revision == _revision && (isCurrent?.call() ?? true);

  bool eligible(Series series) {
    final catalogue = getIt.isRegistered<SeriesService>()
        ? getIt<SeriesService>()
        : null;
    final latest = catalogue == null
        ? series
        : SeriesFetchMixin.cachedFor(catalogue, series.id) ?? series;
    return !latest.isInactive &&
        (_ratings?.contains(latest.contentRating) ?? true);
  }

  /// Remove prohibited artwork immediately. An allowed alternative remains
  /// available for explicit review, but never replaces an existing selection.
  void updateRatings(Set<String> ratings) {
    if (_disposed || setEquals(_ratings, ratings)) return;
    _ratings = Set.unmodifiable(ratings);
    final revision = ++_revision;
    final resume = <ImportRow>[];
    for (final row in _rows) {
      row._selectionRevision++;
      final chosenId = row.match?.id;
      final before = row.candidates.length;
      row.candidates = row.candidates.where(eligible).toList(growable: false);
      final chosen = row.candidates.indexWhere(
        (candidate) => candidate.id == chosenId,
      );
      row.chosen = chosen;
      if (row.status == ImportRowStatus.skipped) continue;
      if (chosenId != null && chosen < 0 ||
          before > 0 && row.candidates.isEmpty) {
        row.status = ImportRowStatus.excluded;
        row.matchReviewed = false;
        row.selected = false;
      } else if (row.status == ImportRowStatus.pending) {
        if (_queuedRows.contains(row)) continue;
        if (_matching) {
          resume.add(row);
        } else {
          row.status = ImportRowStatus.failed;
          row.selected = false;
          row.matchReviewed = false;
        }
      }
    }
    _matching = resume.isNotEmpty;
    _matchedCount = _rows.length - resume.length - _queuedRows.length;
    _notify();
    if (resume.isNotEmpty) unawaited(_runMatches(resume, revision));
  }

  /// Includes canonical IDs and the resolved target state for confirmation.
  List<(String, String)> get selection => [
    for (final row in _rows)
      if (row.selected && row.canSelect)
        if (row.match case final match? when eligible(match))
          (match.id, destinationState(row)),
  ];

  int get reviewRevision => _revision;

  void dismissReport() {
    report = null;
    _notify();
  }

  List<ImportRow> get rows => _rows;
  String get state => _state;
  bool get useSourceStates => _useSourceStates;
  String destinationState(ImportRow row) =>
      (_useSourceStates ? row.sourceState : null) ?? _state;

  void setUseSourceStates(bool enabled) {
    if (_adding || enabled == _useSourceStates) return;
    _useSourceStates = enabled;
    _notify();
  }

  bool get isMatching => _matching;
  bool get isAdding => _adding;
  bool get isCheckingMatch =>
      !_matching &&
      _rows.any(
        (row) =>
            row.status == ImportRowStatus.pending && !_queuedRows.contains(row),
      );
  int get remainingToMatch => _queuedRows.length;
  bool get hasRows => _rows.isNotEmpty;

  /// Progress through matching, 0..1.
  double get progress => _rows.isEmpty ? 0 : _matchedCount / _rows.length;

  int get selectedCount => _rows.where((r) => r.selected).length;
  int get notFoundCount =>
      _rows.where((r) => r.status == ImportRowStatus.notFound).length;

  void setTargetState(String state) {
    _state = state;
    _notify();
  }

  /// Splits pasted text into titles: one per line, list markers ("1.", "-",
  /// "*") and surrounding whitespace removed, blanks and repeats dropped.
  static List<String> parseTitles(String text) => [
    for (final e in ImportParser.parse(text, format: ImportFormat.plain))
      e.title,
  ];

  /// Reads [text] as [format], then matches every title.
  ///
  /// With [useStates], a state the source gave a title (a MyAnimeList status,
  /// a CSV column) overrides the state chosen for the whole import for that
  /// row.
  Future<void> start(
    String text, {
    ImportFormat format = ImportFormat.auto,
    bool useStates = true,
    String? fileName,
  }) async {
    return startEntries(
      ImportParser.parse(
        text,
        format: format,
        fileName: fileName,
        rejectOversized: rejectOversized,
        titleLimit: rejectOversized ? ImportParser.maxReviewTitles : maxTitles,
      ),
      useStates: useStates,
    );
  }

  Future<void> startEntries(
    List<ImportEntry> entries, {
    required bool useStates,
  }) async {
    if (_disposed || _adding || !(isCurrent?.call() ?? true)) return;
    _revision++;
    report = null;
    _useSourceStates = useStates;
    _rows = [
      for (final e in entries)
        ImportRow(
          e.title,
          sourceState: e.state,
          tracking: e.tracking,
          reference: e.reference,
          alternateReferences: e.alternateReferences,
          sourceLists: e.sourceLists,
        ),
    ];
    _queuedRows
      ..clear()
      ..addAll(_rows);
    _matchedCount = 0;
    _matching = false;
    _notify();
    await continueMatching();
  }

  Future<void> continueMatching() async {
    if (_matching ||
        _adding ||
        isCheckingMatch ||
        !_current(_revision) ||
        _queuedRows.isEmpty) {
      return;
    }
    final limit = _rows.length > maxTitles ? _largeReviewWindow : maxTitles;
    final batch = _rows.where(_queuedRows.contains).take(limit).toList();
    _queuedRows.removeAll(batch);
    _matching = true;
    final revision = ++_revision;
    _notify();
    await _runMatches(batch, revision);
  }

  Future<void> _runMatches(List<ImportRow> rows, int revision) async {
    var next = 0;
    var limited = false;
    var corrections = <String, String>{};
    final canonical = <String, Series>{};
    final failedCanonical = <String>{};
    Future<void> worker() async {
      while (_current(revision) && !limited) {
        final i = next++;
        if (i >= rows.length) return;
        final row = rows[i];
        try {
          if (row.candidates.isEmpty) {
            await _resolve(
              row,
              revision,
              corrections,
              canonical,
              failedCanonical,
            );
          }
        } on ApiException catch (error) {
          if (error.statusCode != 429) rethrow;
          if (!_current(revision)) return;
          _queuedRows.add(row);
          limited = true;
          return;
        }
        if (!_current(revision)) return;
        _matchedCount++;
        _notify();
      }
    }

    try {
      if (matchCanonical case final lookup?) {
        final ids = {
          for (final row in rows)
            if (row.reference case (source: 'mangabaka', :final id))
              if (row.candidates.isEmpty) id,
        }.toList();
        for (var offset = 0; offset < ids.length; offset += 50) {
          if (!_current(revision)) return;
          final batch = ids.skip(offset).take(50).toSet();
          try {
            canonical.addAll(await lookup(batch));
          } on Exception catch (error) {
            if (!_current(revision)) return;
            if (error is ApiException && error.statusCode == 429) {
              _queuedRows.addAll(rows);
              return;
            }
            failedCanonical.addAll(batch);
          }
        }
      }
      if (correctionMemory != null) {
        try {
          corrections = await correctionMemory!.load();
        } catch (error) {
          _logger.warning(
            'Could not load import corrections (${error.runtimeType})',
          );
        }
      }
      await Future.wait([
        for (var i = 0; i < min(_concurrency, rows.length); i++) worker(),
      ]);
      if (!_current(revision)) return;
      if (limited) _queuedRows.addAll(rows.skip(next));
      await _classifyMatchedRows(
        rows.where((row) => !_queuedRows.contains(row)).toList(),
        revision,
      );
    } finally {
      if (!_disposed && revision == _revision) {
        for (final row in rows) {
          if (row.status == ImportRowStatus.pending &&
              !_queuedRows.contains(row)) {
            row.status = ImportRowStatus.failed;
            row.selected = false;
            row.matchReviewed = false;
          }
        }
        _matchedCount = _rows.length - _queuedRows.length;
        _matching = false;
        _notify();
      }
    }
  }

  /// Returns to the input step, keeping nothing of the last match.
  void reset() {
    if (_adding) return;
    _revision++;
    _rows = [];
    _queuedRows.clear();
    report = null;
    _matching = false;
    _matchedCount = 0;
    _notify();
  }

  Future<void> _resolve(
    ImportRow row,
    int revision,
    Map<String, String> corrections,
    Map<String, Series> canonical,
    Set<String> failedCanonical,
  ) async {
    try {
      final reference = row.reference;
      if (reference != null && resolveCandidate != null) {
        final saved = ImportCorrectionMemory.lookup(
          corrections,
          reference,
          row.query,
        );
        row.hasSavedCorrection = saved.exists;
        final savedId = saved.seriesId;
        if (savedId != null && (int.tryParse(savedId) ?? 0) > 0) {
          try {
            final verified = await resolveCandidate!(savedId);
            if (!_current(revision)) return;
            if (verified.id == savedId &&
                verified.state == 'active' &&
                eligible(verified)) {
              row.candidates = [verified];
              row.chosen = 0;
              row.matchOrigin = ImportMatchOrigin.remembered;
              return;
            }
          } catch (error) {
            if (!_current(revision)) return;
            if (error is ApiException && error.statusCode == 429) rethrow;
            _logger.fine(
              'Import correction requires review (${error.runtimeType})',
            );
          }
        }
      }
      final List<Series> found;
      if (reference?.source == 'mangabaka' && matchCanonical != null) {
        final id = reference!.id;
        if (failedCanonical.contains(id)) {
          row.status = ImportRowStatus.failed;
          return;
        }
        found = [?canonical[id]];
      } else {
        found = matchEntry == null
            ? await _match(row.query)
            : await matchEntry!(
                ImportEntry(
                  row.query,
                  state: row.sourceState,
                  tracking: row.tracking,
                  reference: row.reference,
                  alternateReferences: row.alternateReferences,
                ),
              );
      }
      if (!_current(revision)) return;
      final allowed = {
        for (final item in found.where(eligible)) item.id: item,
      }.values.toList(growable: false);
      if (allowed.isEmpty) {
        row.status = found.isEmpty
            ? ImportRowStatus.notFound
            : ImportRowStatus.excluded;
        return;
      }
      row.candidates = allowed;
      row.chosen = 0;
      row.matchReviewed =
          !row.hasSavedCorrection &&
          (submitRows == null ||
              found.map((item) => item.id).toSet().length == 1);
    } catch (e) {
      if (!_current(revision)) return;
      if (e is ApiException && e.statusCode == 429) rethrow;
      _logger.warning('Import match failed (${e.runtimeType})');
      row.status = ImportRowStatus.failed;
    }
  }

  Future<void> _classifyMatchedRows(List<ImportRow> rows, int revision) async {
    final matchedRows = rows.where((row) => row.match != null).toList();
    if (matchedRows.isEmpty) return;
    final targetCounts = <String, int>{};
    for (final row in matchedRows) {
      final id = row.match!.id;
      if (row.matchReviewed) {
        targetCounts.update(id, (count) => count + 1, ifAbsent: () => 1);
      }
    }

    void apply(ImportRow row, bool? inLibrary) {
      if (inLibrary == false &&
          row.matchOrigin == ImportMatchOrigin.remembered &&
          (targetCounts[row.match!.id] ?? 0) > 1) {
        row.status = ImportRowStatus.duplicate;
        row.selected = false;
        return;
      }
      row.status = switch (inLibrary) {
        true => ImportRowStatus.inLibrary,
        false => ImportRowStatus.matched,
        null => ImportRowStatus.failed,
      };
      row.selected = inLibrary == false && row.matchReviewed;
    }

    if (_existingSeriesIds == null && checkMembership == null) {
      for (final row in matchedRows) {
        bool? present;
        try {
          present = await _isInLibrary(row.match!.id);
        } catch (error) {
          _logger.warning(
            'Import membership check failed (${error.runtimeType})',
          );
        }
        if (!_current(revision)) return;
        apply(row, present);
      }
      return;
    }
    try {
      final existing = checkMembership == null
          ? await _existingSeriesIds!([
              for (final row in matchedRows) row.match!.id,
            ])
          : await checkMembership!([
              for (final row in matchedRows) row.match!,
            ], () => _current(revision));
      if (!_current(revision)) return;
      for (final row in matchedRows) {
        apply(row, existing.contains(row.match!.id));
      }
    } catch (error) {
      if (!_current(revision)) return;
      if (error is ApiException && error.statusCode == 429) {
        _queuedRows.addAll(matchedRows);
        return;
      }
      _logger.warning(
        'Bulk import membership check failed (${error.runtimeType})',
      );
      for (final row in matchedRows) {
        apply(row, null);
      }
    }
  }

  void toggle(ImportRow row) {
    if (_adding || _matching || !row.canSelect) return;
    row.selected = !row.selected;
    _notify();
  }

  void selectAll(bool value) {
    if (_adding || _matching) return;
    for (final row in _rows) {
      if (row.canSelect && row.match != null && eligible(row.match!)) {
        row.selected = value;
      }
    }
    _notify();
  }

  bool canEdit(ImportRow row) =>
      _current(_revision) &&
      !_adding &&
      !_matching &&
      !_queuedRows.contains(row) &&
      _rows.contains(row) &&
      (canCorrect?.call() ?? true);

  bool canRemember(ImportRow row) =>
      correctionMemory != null && row.reference != null;

  void skip(ImportRow row) {
    if (!canEdit(row)) return;
    row._selectionRevision++;
    row.status = ImportRowStatus.skipped;
    row.selected = false;
    _notify();
  }

  Future<bool> forgetCorrection(ImportRow row) async {
    if (!canEdit(row) || !canRemember(row)) return false;
    final selection = row._selectionRevision;
    bool current() => canEdit(row) && selection == row._selectionRevision;
    final bool removed;
    try {
      removed = await correctionMemory!.update(
        row.reference!,
        row.query,
        null,
        current: current,
      );
    } catch (error) {
      _logger.warning(
        'Could not remove import correction (${error.runtimeType})',
      );
      return false;
    }
    if (!removed || !current()) return false;
    row.hasSavedCorrection = false;
    if (row.matchOrigin == ImportMatchOrigin.remembered) {
      row.matchOrigin = ImportMatchOrigin.corrected;
    }
    _notify();
    return true;
  }

  /// Switches [row] to another candidate the match returned. The new pick may
  /// already be in the library, in which case the row cannot be added.
  Future<void> choose(ImportRow row, int index) async {
    final candidate = row.candidates.elementAtOrNull(
      index < 0 ? row.candidates.length : index,
    );
    if (candidate != null) await chooseCandidate(row, candidate.id);
  }

  Future<void> chooseCandidate(ImportRow row, String seriesId) async {
    final index = row.candidates.indexWhere(
      (candidate) => candidate.id == seriesId,
    );
    if (index >= 0) await replaceMatch(row, row.candidates[index]);
  }

  Future<void> replaceMatch(
    ImportRow row,
    Series candidate, {
    bool remember = false,
  }) async {
    if (!canEdit(row) || !eligible(candidate)) return;
    final revision = _revision;
    final seriesId = candidate.id;
    final selection = ++row._selectionRevision;
    bool current() =>
        _current(revision) &&
        (canCorrect?.call() ?? true) &&
        _rows.contains(row) &&
        selection == row._selectionRevision;
    void choose(Series series) {
      row.candidates = [
        series,
        ...row.candidates.where((item) => item.id != series.id),
      ];
      row.chosen = 0;
    }

    if (resolveCandidate == null) {
      choose(candidate);
    } else {
      row.chosen = -1;
    }
    row.status = ImportRowStatus.pending;
    row.matchReviewed = false;
    row.selected = false;
    _notify();
    try {
      final verified =
          await (resolveCandidate?.call(seriesId) ?? Future.value(candidate));
      if (!current()) return;
      if (verified.id != seriesId ||
          !eligible(verified) ||
          (resolveCandidate != null && verified.state != 'active')) {
        row.status = ImportRowStatus.excluded;
        _notify();
        return;
      }
      choose(verified);
      final inLibrary = await _isInLibrary(seriesId);
      if (!current()) return;
      final duplicate =
          !inLibrary &&
          _rows.any(
            (item) =>
                !identical(item, row) &&
                item.selected &&
                item.canSelect &&
                item.match?.id == seriesId,
          );
      row.status = duplicate
          ? ImportRowStatus.duplicate
          : inLibrary
          ? ImportRowStatus.inLibrary
          : ImportRowStatus.matched;
      row.matchReviewed = true;
      row.selected = !inLibrary && !duplicate;
      row.matchOrigin = ImportMatchOrigin.corrected;
      if (remember && !duplicate && canRemember(row)) {
        try {
          final stored = await correctionMemory!.update(
            row.reference!,
            row.query,
            seriesId,
            current: current,
          );
          if (stored && current()) row.hasSavedCorrection = true;
        } catch (error) {
          _logger.warning(
            'Could not save import correction (${error.runtimeType})',
          );
        }
      }
    } catch (error) {
      if (!current()) return;
      _logger.warning('Import selection lookup failed (${error.runtimeType})');
      row.status = ImportRowStatus.failed;
    }
    _notify();
  }

  /// Adds every selected row, one batch per state (rows whose source named a
  /// state go in that state, the rest in the chosen one). Returns how many were
  /// newly created; throws whatever a batch call throws, leaving the rows intact
  /// so the user can retry.
  Future<int> addSelected() async {
    if (_adding ||
        _matching ||
        isCheckingMatch ||
        _queuedRows.isNotEmpty ||
        !_current(_revision) ||
        report != null) {
      return 0;
    }
    if (submitRows != null) return _submitReviewedRows();
    final byState = <String, List<String>>{};
    for (final row in _rows) {
      final match = row.match;
      if (!row.selected || match == null) continue;
      byState.putIfAbsent(destinationState(row), () => []).add(match.id);
    }
    if (byState.isEmpty) return 0;

    _adding = true;
    _notify();
    try {
      var created = 0;
      for (final entry in byState.entries) {
        created += await _addBatch(entry.value, entry.key);
      }
      return created;
    } finally {
      _adding = false;
      _notify();
    }
  }

  Future<int> _submitReviewedRows() async {
    var created = 0;
    final existing = _rows
        .where((row) => row.status == ImportRowStatus.inLibrary)
        .length;
    var skipped = _rows
        .where((row) => row.status == ImportRowStatus.skipped)
        .length;
    var failed = 0;
    var uncertain = 0;
    final unresolved = _rows
        .where(
          (row) =>
              row.status == ImportRowStatus.notFound ||
              row.status == ImportRowStatus.failed ||
              row.status == ImportRowStatus.excluded ||
              row.status == ImportRowStatus.duplicate ||
              (row.status == ImportRowStatus.matched && !row.matchReviewed),
        )
        .length;
    final used = <String>{};
    final pending = <ReviewedImportRow>[];
    for (final row in _rows) {
      final match = row.match;
      if (!row.selected ||
          match == null ||
          !row.canSelect ||
          !eligible(match)) {
        continue;
      }
      if (!used.add(match.id)) {
        skipped++;
        continue;
      }
      pending.add((row: row, series: match, state: destinationState(row)));
    }
    final revision = _revision;
    _adding = true;
    _notify();
    try {
      for (
        var start = 0;
        start < pending.length && _current(revision);
        start += 100
      ) {
        final batch = pending.skip(start).take(100).toList(growable: false);
        final result = await submitRows!(batch);
        created += result.created;
        skipped += result.skipped;
        failed += result.failed;
        uncertain += result.uncertain;
        if (!_current(revision) &&
            result.created == 0 &&
            result.uncertain == 0) {
          // A policy change before dispatch can leave legal rows ready for
          // a new confirmation. An accepted or uncertain write is settled
          // through the authoritative insert reconciliation.
          break;
        }
        for (final item in batch) {
          item.row.selected = false;
        }
        _notify();
      }
      if (!_current(revision)) {
        if (_disposed || !(isCurrent?.call() ?? true)) return 0;
        skipped += pending.where((item) => item.row.selected).length;
      }
      report = (
        created: created,
        existing: existing,
        skipped: skipped,
        unresolved: unresolved,
        failed: failed,
        uncertain: uncertain,
      );
      return created;
    } finally {
      _adding = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
