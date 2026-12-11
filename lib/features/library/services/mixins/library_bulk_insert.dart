part of 'library_crud_mixin.dart';

enum LibraryBulkInsertOutcome { confirmed, rejected, uncertain }

class LibraryBulkInsertResult {
  const LibraryBulkInsertResult(
    this.outcome, {
    this.created = 0,
    this.skipped = 0,
    this.members,
    this.unconfirmedMemberships = 0,
  });

  final LibraryBulkInsertOutcome outcome;
  final int created;
  final int skipped;
  final int unconfirmedMemberships;

  /// The authoritative GET baseline, when available. Absences apply only to
  /// the exact series requested. A null value means readback did not settle.
  final Map<int, LibraryEntry>? members;
}

extension LibraryBulkInsert on LibraryCrudMixin {
  static const _sharedFields = {
    'state',
    'priority',
    'start_date',
    'finish_date',
    'is_private',
    'note',
    'lists',
  };

  Map<int, Series> _batchSeries(Iterable<Series> series) {
    final result = <int, Series>{};
    for (final title in series) {
      final id = _seriesNumber(title.id);
      if (title.state != 'active' || result.containsKey(id)) {
        throw ArgumentError('Expected distinct active Library series');
      }
      result[id] = title;
    }
    if (result.isEmpty || result.length > LibraryCrudMixin.batchLimit) {
      throw ArgumentError('Expected one to 100 Library series');
    }
    return result;
  }

  Future<Map<int, LibraryEntry>> readLibraryBatch(
    LibraryCacheLease lease,
    Iterable<Series> series,
  ) => _readBatch(lease, _batchSeries(series));

  Future<Map<int, LibraryEntry>> _readBatch(
    LibraryCacheLease lease,
    Map<int, Series> series,
  ) async {
    final response = await _read(
      lease,
      ApiClient.uri('${LibraryConstants.baseUrl}/batch', {
        'series_id': series.keys,
      }),
      retryLimit: 0,
    );
    if (response.statusCode != 200) {
      throw ApiException(
        message: 'Library batch read failed',
        statusCode: response.statusCode,
      );
    }
    final data = _editorEnvelope(response)['data'];
    if (data is! List) {
      throw const FormatException('Invalid Library batch read');
    }
    final entries = <int, LibraryEntry>{};
    final entryIds = <int>{};
    for (final row in data) {
      if (row is! Map<String, dynamic> ||
          !_validEditorId(row['series_id']) ||
          !_validEditorId(row['id']) ||
          row['user_id'] != lease.owner.id ||
          !LibraryEntryDraft.states.contains(row['state'])) {
        throw const FormatException('Invalid Library batch identity or state');
      }
      final id = row['series_id'] as int;
      final title = series[id];
      if (title == null ||
          entries.containsKey(id) ||
          !entryIds.add(row['id'] as int)) {
        throw const FormatException('Unexpected Library batch row');
      }
      entries[id] = _readTrackingFields(row, title, _readMemberships(row));
    }
    checkLease(lease);
    return Map.unmodifiable(entries);
  }

  Future<LibraryBulkInsertResult> insertLibraryBatch(
    LibraryEntryDraft template,
    Iterable<Series> selected, {
    required bool Function() canSubmit,
  }) async {
    final series = _batchSeries(selected);
    final fields = template.toJson();
    final start = template.startDate.value;
    final finish = template.finishDate.value;
    final lists = template.lists.value;
    if (!fields.keys.every(_sharedFields.contains) ||
        (start != null && finish != null && start.compareTo(finish) > 0) ||
        (lists != null && lists.toSet().length != lists.length)) {
      throw ArgumentError('Invalid shared Library tracking fields');
    }
    return _insertLibraryBatch(
      template.lease,
      series,
      {
        for (final entry in series.entries)
          entry.key: {
            ...fields,
            if (template.state.value == 'completed')
              'progress_chapter': ?LibraryEntryDraft.completionChapter(
                entry.value.totalChapters,
              ),
          },
      },
      canSubmit: canSubmit,
      verifyAbsence: false,
    );
  }

  /// Import keeps each row's supplied fields and uses server insert-only mode
  /// even after a complete conflict read, since another client may add a row.
  Future<LibraryBulkInsertResult> importLibraryBatch(
    LibraryCacheLease lease,
    List<({Series series, LibraryEntryDraft draft})> rows, {
    required bool Function() canSubmit,
    Set<int> privateListIds = const {},
  }) {
    final series = _batchSeries(rows.map((row) => row.series));
    final payload = <int, Map<String, Object?>>{};
    for (final row in rows) {
      if (!identical(row.draft.lease, lease) ||
          row.draft.seriesId != row.series.id ||
          !row.draft.state.supplied) {
        throw ArgumentError('Invalid import draft');
      }
      final start = row.draft.startDate.value;
      final finish = row.draft.finishDate.value;
      if (start != null && finish != null && start.compareTo(finish) > 0) {
        throw ArgumentError('Invalid import date range');
      }
      payload[_seriesNumber(row.series.id)] = row.draft.toJson();
    }
    return _insertLibraryBatch(
      lease,
      series,
      payload,
      canSubmit: canSubmit,
      verifyAbsence: true,
      privateListIds: privateListIds,
    );
  }

  Future<LibraryBulkInsertResult> _insertLibraryBatch(
    LibraryCacheLease lease,
    Map<int, Series> series,
    Map<int, Map<String, Object?>> payload, {
    required bool Function() canSubmit,
    required bool verifyAbsence,
    Set<int> privateListIds = const {},
  }) {
    return _enqueue(
      [
        ...series.keys.map((id) => '$id'),
        if (payload.values.any((fields) => fields.containsKey('lists')))
          LibraryCrudMixin._collectionsKey,
      ],
      (lease) async {
        void requireAccess() {
          checkLease(lease);
          if (!auth.canReadLibrary || !auth.canWriteLibrary || !canSubmit()) {
            throw AuthException(
              message: 'Library write access changed',
              code: 'STACK_ACCESS_CHANGED',
            );
          }
        }

        requireAccess();
        await rateLimitCoordinator.waitForCooldown();
        requireAccess();
        final existing = verifyAbsence
            ? await _readBatch(lease, series)
            : const <int, LibraryEntry>{};
        requireAccess();
        final pending = series.keys
            .where((id) => !existing.containsKey(id))
            .toList();
        if (pending.isEmpty) {
          return LibraryBulkInsertResult(
            LibraryBulkInsertOutcome.confirmed,
            skipped: existing.length,
            members: existing,
          );
        }
        if (verifyAbsence) {
          final requestedLists = <int>{
            for (final id in pending) ...?payload[id]?['lists'] as List<int>?,
          };
          if (requestedLists.isNotEmpty) {
            final lists = await _fetchAccountLibraryLists(lease, strict: true);
            requireAccess();
            final owned = {for (final list in lists) list.id: list};
            if (requestedLists.any(
              (id) =>
                  owned[id] == null ||
                  privateListIds.contains(id) && owned[id]?.isPrivate != true,
            )) {
              return const LibraryBulkInsertResult(
                LibraryBulkInsertOutcome.rejected,
              );
            }
          }
        }
        final acknowledged = <int, String>{};
        var outcome = LibraryBulkInsertOutcome.confirmed;
        var sent = false;
        try {
          final response = await _send(
            lease,
            'batch',
            method: 'POST',
            success: {200},
            failureCode: 'BATCH_INSERT_FAILED',
            uri: Uri.parse(
              '${LibraryConstants.baseUrl}/batch?insert_only=true',
            ),
            body: [
              for (final id in pending) {...payload[id]!, 'series_id': id},
            ],
            beforeSend: () {
              requireAccess();
              sent = true;
            },
          );
          final data = _editorEnvelope(response)['data'];
          if (data is! List || data.length != pending.length) {
            throw const FormatException('Incomplete Library batch results');
          }
          for (final row in data) {
            if (row is! Map ||
                row['series_id'] is! int ||
                !pending.contains(row['series_id']) ||
                acknowledged.containsKey(row['series_id']) ||
                (row['action'] != 'created' && row['action'] != 'skipped')) {
              throw const FormatException('Invalid insert-only Library result');
            }
            acknowledged[row['series_id'] as int] = row['action'] as String;
          }
        } on Exception catch (error) {
          checkLease(lease);
          if (!sent) rethrow;
          acknowledged.clear();
          final rejected =
              error is AuthException ||
              (error is ApiException &&
                  error.statusCode >= 400 &&
                  error.statusCode < 500 &&
                  error.statusCode != 408);
          outcome = rejected
              ? LibraryBulkInsertOutcome.rejected
              : LibraryBulkInsertOutcome.uncertain;
        }
        if (outcome == LibraryBulkInsertOutcome.rejected) {
          return const LibraryBulkInsertResult(
            LibraryBulkInsertOutcome.rejected,
          );
        }
        Map<int, LibraryEntry>? members;
        final resume = pauseSyncForReconciliation(lease);
        try {
          final authored = await _readBatch(lease, series);
          if (outcome == LibraryBulkInsertOutcome.confirmed &&
              !acknowledged.keys.every(authored.containsKey)) {
            throw const FormatException('Library batch readback is incomplete');
          }
          await owned.upsertEntries(
            lease,
            authored.values.toList(),
            beforeCommit: () => checkLease(lease),
            preserveSeries: true,
          );
          checkLease(lease);
          members = authored;
          collectionsRevision.value++;
        } catch (_) {
          checkLease(lease);
        } finally {
          resume();
        }
        return LibraryBulkInsertResult(
          outcome,
          created: acknowledged.values
              .where((action) => action == 'created')
              .length,
          skipped:
              existing.length +
              acknowledged.values.where((action) => action == 'skipped').length,
          members: members,
          unconfirmedMemberships: acknowledged.entries.where((row) {
            final expected = payload[row.key]?['lists'] as List<int>?;
            final observed = members?[row.key]?.listIds;
            return row.value == 'created' &&
                expected != null &&
                (observed == null || !expected.every(observed.contains));
          }).length,
        );
      },
      originalLease: lease,
    );
  }
}
