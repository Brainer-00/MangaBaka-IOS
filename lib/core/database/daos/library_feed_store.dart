part of '../database.dart';

extension LibraryFeedStore on OwnedLibraryDao {
  Future<LibraryCacheState> beginFeedBootstrap(
    LibraryCacheLease lease, {
    required void Function() beforeCommit,
  }) => _write(lease, () async {
    final state = (await readState(lease.owner))!;
    await _removeStaging(lease.owner);
    await _updateFeedState(
      lease,
      LibraryCacheStatesCompanion(
        bootstrapGeneration: Value(state.bootstrapGeneration + 1),
        bootstrapPending: const Value(true),
        bootstrapCursor: const Value(null),
      ),
    );
    return (await readState(lease.owner))!;
  }, beforeCommit: beforeCommit);

  /// Run before a write can reach the server, including an ambiguous write.
  /// Neither a process restart nor cancellation can revive that snapshot.
  Future<void> invalidateFeedBootstrap(
    LibraryCacheLease lease, {
    required void Function() beforeCommit,
  }) => _write(lease, () async {
    final state = (await readState(lease.owner))!;
    if (!state.bootstrapPending) return;
    await _removeStaging(lease.owner);
    await _updateFeedState(
      lease,
      LibraryCacheStatesCompanion(
        bootstrapGeneration: Value(state.bootstrapGeneration + 1),
        bootstrapCursor: const Value(null),
      ),
    );
  }, beforeCommit: beforeCommit);

  Future<void> applyFeedPage(
    LibraryCacheLease lease,
    LibraryCacheState expected,
    LibraryChangesPage page, {
    required void Function() beforeCommit,
  }) => _write(lease, () async {
    final actual = (await readState(lease.owner))!;
    if (actual.feedCursor != expected.feedCursor ||
        actual.feedNeedsCatchUp != expected.feedNeedsCatchUp ||
        actual.bootstrapGeneration != expected.bootstrapGeneration ||
        actual.bootstrapPending != expected.bootstrapPending ||
        actual.bootstrapCursor != expected.bootstrapCursor) {
      throw StateError('Library feed checkpoint changed');
    }
    final owner = lease.owner;
    if (actual.bootstrapPending) {
      for (final change in page.changes) {
        await _stageChange(owner, actual.bootstrapGeneration, change);
      }
      if (page.more) {
        await _updateFeedState(
          lease,
          LibraryCacheStatesCompanion(
            bootstrapCursor: Value(page.cursor.value),
          ),
        );
        return;
      }
      await _activateStaging(owner, actual.bootstrapGeneration);
    } else {
      for (final change in page.changes) {
        await _applyChange(owner, change);
      }
    }
    await _updateFeedState(
      lease,
      LibraryCacheStatesCompanion(
        feedCursor: Value(page.cursor.value),
        feedNeedsCatchUp: Value(actual.bootstrapPending || page.more),
        initialized: const Value(true),
        bootstrapPending: const Value(false),
        bootstrapCursor: const Value(null),
      ),
    );
  }, beforeCommit: beforeCommit);

  Future<void> _updateFeedState(
    LibraryCacheLease lease,
    LibraryCacheStatesCompanion changes,
  ) async {
    final changed = await (update(
      libraryCacheStates,
    )..where((row) => _activeLease(row, lease))).write(changes);
    if (changed != 1) throw StateError('Library cache lease is inactive');
  }

  Future<void> _removeStaging(VerifiedLibraryOwner owner) async {
    await (delete(
      db.libraryBootstrapRecords,
    )..where((row) => row.ownerId.equals(owner.id))).go();
  }

  Future<void> _stageChange(
    VerifiedLibraryOwner owner,
    int generation,
    LibraryChange change,
  ) async {
    final (isList, key, record) = switch (change) {
      LibraryEntryUpsert(:final entry) => (
        false,
        entry.seriesId,
        entry.toJson(owner.id),
      ),
      LibraryEntryDelete(:final seriesId) => (false, seriesId, null),
      LibraryListUpsert(:final id, :final name, :final isPrivate) => (
        true,
        id,
        {'id': id, 'name': name, 'is_private': isPrivate},
      ),
      LibraryListDelete(:final id) => (true, id, null),
      UnknownLibraryChange() => (false, 0, null),
    };
    if (change is UnknownLibraryChange) return;
    final table = db.libraryBootstrapRecords;
    Expression<bool> matches(LibraryBootstrapRecords row) =>
        row.ownerId.equals(owner.id) &
        row.generation.equals(generation) &
        row.isList.equals(isList) &
        row.recordKey.equals(key);
    if (record == null) {
      await (delete(table)..where(matches)).go();
    } else {
      await into(table).insertOnConflictUpdate(
        LibraryBootstrapRecordsCompanion.insert(
          ownerId: owner.id,
          generation: generation,
          isList: isList,
          recordKey: key,
          payload: jsonEncode(record),
        ),
      );
    }
  }

  Future<void> _activateStaging(
    VerifiedLibraryOwner owner,
    int generation,
  ) async {
    final dates = {
      for (final list in await readFeedLists(owner))
        if (list.createdAt != null) list.id: list.createdAt!,
    };
    await (delete(
      ownedLibraryEntries,
    )..where((row) => row.ownerId.equals(owner.id))).go();
    await (delete(
      db.ownedLibraryLists,
    )..where((row) => row.ownerId.equals(owner.id))).go();
    final records = db.libraryBootstrapRecords;
    // Read by primary key in bounded chunks within the activation transaction.
    for (final isList in [false, true]) {
      var after = 0;
      while (true) {
        final rows =
            await (select(records)
                  ..where(
                    (row) =>
                        row.ownerId.equals(owner.id) &
                        row.generation.equals(generation) &
                        row.isList.equals(isList) &
                        row.recordKey.isBiggerThanValue(after),
                  )
                  ..orderBy([(row) => OrderingTerm.asc(row.recordKey)])
                  ..limit(250))
                .get();
        if (rows.isEmpty) break;
        for (final row in rows) {
          final payload = jsonDecode(row.payload) as Map<String, dynamic>;
          final change = LibraryChange.parse({
            'type': isList ? 'list' : 'entry',
            'action': 'upsert',
            'revision': 0,
            'current': payload,
          }, ownerId: owner.id);
          await _applyChange(owner, change, knownListDates: dates);
        }
        after = rows.last.recordKey;
      }
    }
    await _removeStaging(owner);
  }

  Future<void> _applyChange(
    VerifiedLibraryOwner owner,
    LibraryChange change, {
    Map<int, String> knownListDates = const {},
  }) async {
    final lists = db.ownedLibraryLists;
    final entries = ownedLibraryEntries;
    switch (change) {
      case LibraryEntryUpsert(:final entry):
        final id = entry.id.toString();
        final seriesId = entry.seriesId.toString();
        final changes = OwnedLibraryEntriesCompanion(
          id: Value(id),
          // A feed upsert is a complete record. Unreported fields become
          // unknown; unlike an editor PATCH they never inherit old values.
          state: Value(entry.state.value ?? ''),
          note: Value(entry.note.value),
          readLink: Value(entry.readLink.value),
          rating: Value(entry.rating.value?.toDouble()),
          priority: Value(entry.priority.value?.toDouble()),
          isPrivate: Value(entry.isPrivate.value),
          numberOfRereads: Value(entry.rereads.value?.toDouble()),
          progressChapter: Value(entry.chapter.value?.toDouble()),
          progressVolume: Value(entry.volume.value?.toDouble()),
          startDate: Value(entry.startDate.value),
          finishDate: Value(entry.finishDate.value),
          listIdsJson: Value(jsonEncode(entry.listIds)),
          createdAt: Value(entry.createdAt),
          updatedAt: Value(entry.updatedAt),
        );
        await into(entries).insert(
          changes.copyWith(ownerId: Value(owner.id), seriesId: Value(seriesId)),
          onConflict: DoUpdate(
            (_) => changes,
            target: [entries.ownerId, entries.seriesId],
          ),
        );
      case LibraryEntryDelete(:final seriesId):
        await (delete(entries)..where(
              (row) =>
                  row.ownerId.equals(owner.id) &
                  row.seriesId.equals('$seriesId'),
            ))
            .go();
      case LibraryListUpsert(:final id, :final name, :final isPrivate):
        await into(lists).insertOnConflictUpdate(
          OwnedLibraryListsCompanion.insert(
            ownerId: owner.id,
            id: id,
            name: name,
            isPrivate: isPrivate,
            createdAt: Value.absentIfNull(knownListDates[id]),
          ),
        );
      case LibraryListDelete(:final id):
        await (delete(
              lists,
            )..where((row) => row.ownerId.equals(owner.id) & row.id.equals(id)))
            .go();
      case UnknownLibraryChange():
        break;
    }
  }

  Future<List<OwnedLibraryList>> readFeedLists(VerifiedLibraryOwner owner) =>
      (select(db.ownedLibraryLists)
            ..where((row) => row.ownerId.equals(owner.id))
            ..orderBy([
              (row) => OrderingTerm.asc(row.name),
              (row) => OrderingTerm.asc(row.id),
            ]))
          .get();

  Future<List<OwnedEntryWithSeries>?> readFeedHistory(
    LibraryCacheLease lease, {
    required bool changesFirst,
    required int limit,
    required int offset,
    required List<String> ratings,
  }) => db.transaction(() async {
    final state = await readState(lease.owner);
    if (state == null ||
        state.feedCursor == null ||
        !state.active ||
        state.generation != lease.generation) {
      return null;
    }
    final entries = ownedLibraryEntries;
    final date = changesFirst ? entries.updatedAt : entries.createdAt;
    final checks = db.libraryCatalogueChecks;
    final query = _query(lease.owner)
      ..where(
        date.isNotNull() &
            seriesTable.contentRating.isIn(ratings) &
            seriesTable.title.equals('').not() &
            (seriesTable.state.isNull() |
                seriesTable.state.isIn(['merged', 'deleted']).not()) &
            (checks.active.isNull() | checks.active.equals(true)),
      )
      ..orderBy([
        OrderingTerm.desc(FunctionCallExpression<double>('julianday', [date])),
        OrderingTerm.asc(entries.seriesId),
      ])
      ..limit(limit, offset: offset);
    return query.map(_withSeries).get();
  });

  Future<void> upsertConfirmedList(
    LibraryCacheLease lease,
    AccountLibraryList list, {
    required void Function() beforeCommit,
  }) => _write(
    lease,
    () => _applyChange(
      lease.owner,
      LibraryListUpsert(list.id, list.name, list.isPrivate),
      knownListDates: {
        if (list.createdAt case final date?) list.id: date.toIso8601String(),
      },
    ),
    beforeCommit: beforeCommit,
  );

  Future<List<String>> pendingCatalogueIds(
    VerifiedLibraryOwner owner,
    DateTime retryBefore,
  ) {
    final checks = db.libraryCatalogueChecks;
    final entries = ownedLibraryEntries;
    return (selectOnly(entries)
          ..addColumns([entries.seriesId])
          ..join([
            leftOuterJoin(checks, checks.seriesId.equalsExp(entries.seriesId)),
          ])
          ..where(
            entries.ownerId.equals(owner.id) &
                (checks.seriesId.isNull() |
                    checks.checkedAt.isSmallerThanValue(retryBefore)),
          )
          // New IDs go first, followed by the oldest checks. Unchecked IDs
          // must keep moving through the queue when the poll cap is reached.
          ..orderBy([
            OrderingTerm.asc(checks.checkedAt),
            OrderingTerm.asc(entries.seriesId),
          ])
          ..limit(50))
        .map((row) => row.read(entries.seriesId)!)
        .get();
  }

  Future<void> resolveCatalogueBatch(
    LibraryCacheLease lease,
    Map<api.Series, Set<String>> resolved,
    Set<String> omitted,
    DateTime checkedAt, {
    required void Function() beforeCommit,
  }) => _write(lease, () async {
    await db.seriesDao.reconcileLibraryCatalogue(resolved);
    final table = db.libraryCatalogueChecks;
    await batch((batch) {
      batch.insertAllOnConflictUpdate(table, [
        for (final series in resolved.keys)
          LibraryCatalogueChecksCompanion.insert(
            seriesId: series.id,
            active: true,
            checkedAt: checkedAt,
          ),
        for (final id in omitted)
          LibraryCatalogueChecksCompanion.insert(
            seriesId: id,
            active: false,
            checkedAt: checkedAt,
          ),
      ]);
    });
  }, beforeCommit: beforeCommit);

  Future<
    ({
      List<OwnedLibraryList> lists,
      List<OwnedEntryWithSeries> entries,
      Map<String, bool> catalogueChecks,
      bool caughtUp,
    })?
  >
  readFeedCollectionSnapshot(
    LibraryCacheLease lease,
  ) => db.transaction(() async {
    final state = await readState(lease.owner);
    if (state == null ||
        state.feedCursor == null ||
        !state.active ||
        state.generation != lease.generation) {
      return null;
    }
    final table = db.libraryCatalogueChecks;
    final entries = ownedLibraryEntries;
    final checks =
        await (selectOnly(table)
              ..addColumns([table.seriesId, table.active])
              ..join([
                innerJoin(entries, entries.seriesId.equalsExp(table.seriesId)),
              ])
              ..where(entries.ownerId.equals(lease.owner.id)))
            .map((row) => (row.read(table.seriesId)!, row.read(table.active)!))
            .get();
    return (
      lists: await readFeedLists(lease.owner),
      entries: await listEntries(lease.owner),
      catalogueChecks: {for (final (id, active) in checks) id: active},
      caughtUp: !state.bootstrapPending && !state.feedNeedsCatchUp,
    );
  });
}
