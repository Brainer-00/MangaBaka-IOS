part of '../database.dart';

@DriftAccessor(tables: [SeriesTable])
class SeriesDao extends DatabaseAccessor<AppDatabase> with _$SeriesDaoMixin {
  final _logger = LoggingService.logger;
  SeriesDao(super.db);

  Future<SeriesTableData?> findSeries(String id) => (select(
    seriesTable,
  )..where((row) => row.id.equals(id))).getSingleOrNull();

  Future<SeriesTableData?> getLatestUpdatedSeries() async {
    try {
      return await (select(seriesTable)
            ..orderBy([
              (t) => OrderingTerm(
                expression: t.lastUpdated,
                mode: OrderingMode.desc,
              ),
            ])
            ..limit(1))
          .getSingleOrNull();
    } catch (e) {
      _logger.severe('Failed to get latest updated series (${e.runtimeType})');
      throw exc.DatabaseException(
        message: 'Failed to get latest updated series',
        originalError: e,
      );
    }
  }

  Future<Map<String, api.Series>> _existingCatalogue(
    Iterable<String> ids,
  ) async {
    final keys = ids.toSet().toList();
    final result = <String, api.Series>{};
    for (var offset = 0; offset < keys.length; offset += 400) {
      final rows = await (select(
        seriesTable,
      )..where((table) => table.id.isIn(keys.skip(offset).take(400)))).get();
      for (final row in rows) {
        result[row.id] = DbToApiMapper.seriesFromDb(row);
      }
    }
    return result;
  }

  Future<void> upsertSeries(
    List<api.Series> series, {
    bool preserveExisting = false,
  }) async {
    if (series.isEmpty) return;
    try {
      await db.transaction(() async {
        final existing = await _existingCatalogue(
          series.map((item) => item.id),
        );
        final changes = <String, api.Series>{};
        for (final item in series) {
          final prior = changes[item.id] ?? existing[item.id];
          if (preserveExisting && prior != null) continue;
          changes[item.id] = prior?.reconcile(item) ?? item;
        }
        await db.batch((batch) {
          batch.insertAllOnConflictUpdate(
            seriesTable,
            changes.values.map(_seriesValues),
          );
        });
      });
    } catch (e) {
      _logger.severe('Failed to upsert series (${e.runtimeType})');
      throw exc.DatabaseException(
        message: 'Failed to upsert series',
        originalError: e,
      );
    }
  }

  // Only fields represented in the batch may replace cached metadata.
  // Stack inserts continue to use the existing preserveExisting behavior.
  Future<void> reconcileLibraryCatalogue(
    Map<api.Series, Set<String>> records,
  ) async {
    if (records.isEmpty) return;
    final table = seriesTable;
    final oldMetadata = await _existingCatalogue(
      records.keys.map((series) => series.id),
    );
    final columnsByField = <String, List<GeneratedColumn>>{
      'state': [table.state],
      'merged_with': [table.mergedWith],
      'title': [table.title],
      'titles': [
        table.title,
        table.nativeTitle,
        table.romanizedTitle,
        table.secondaryTitles,
      ],
      'cover': [table.coverUrl],
      'authors': [table.authors],
      'artists': [table.artists],
      'description': [table.description],
      'published': [table.published],
      'status': [table.status],
      'is_licensed': [table.isLicensed],
      'anime': [table.hasAnime, table.anime],
      'content_rating': [table.contentRating],
      'type': [table.type],
      'rating': [table.rating],
      'final_volume': [table.finalVolume],
      'total_chapters': [table.totalChapters],
      'links': [table.links],
      'publishers': [table.publishers],
      'tags': [table.genres, table.tags],
      'last_updated_at': [table.lastUpdated],
      'relationships': [table.relationships],
      'source': [table.source],
    };
    await db.batch((batch) {
      for (final MapEntry(key: series, value: fields) in records.entries) {
        final prior = oldMetadata[series.id];
        final merged = prior?.reconcile(series) ?? series;
        if (identical(prior, merged)) continue;
        final companion = _seriesValues(merged);
        final columns = companion.toColumns(false);
        final verified = <String, Expression>{
          for (final field in fields)
            for (final column in columnsByField[field] ?? const [])
              column.name: columns[column.name]!,
        };
        if (prior != null && merged.coverUrl != prior.coverUrl) {
          verified[table.coverUrl.name] = columns[table.coverUrl.name]!;
        }
        if (verified.isEmpty) continue;
        batch.insert(
          seriesTable,
          companion,
          onConflict: DoUpdate(
            (_) => RawValuesInsertable<SeriesTableData>(verified),
          ),
        );
      }
    });
  }

  SeriesTableCompanion _seriesValues(api.Series s) =>
      SeriesTableCompanion.insert(
        id: s.id,
        state: Value(s.state),
        mergedWith: Value(s.mergedWith),
        title: s.title,
        nativeTitle: Value(s.nativeTitle),
        romanizedTitle: Value(s.romanizedTitle),
        secondaryTitles: Value(
          json.encode(
            s.titles.isEmpty &&
                    !s.completeTitles &&
                    !(s.coverProvided && s.coverUrl.isEmpty)
                ? s.secondaryTitles
                : {
                    'aliases': s.secondaryTitles,
                    'titles': s.titles.map((title) => title.toJson()).toList(),
                    'canonical_url': s.canonicalUrl,
                    'complete_titles': s.completeTitles,
                    'cover_provided': s.coverProvided,
                  },
          ),
        ),
        coverUrl: s.coverUrl,
        authors: Value(json.encode(s.authors)),
        artists: Value(json.encode(s.artists)),
        description: s.description,
        year: Value(s.year),
        published: Value(s.published != null ? json.encode(s.published) : null),
        status: Value(s.status),
        isLicensed: Value(s.isLicensed),
        hasAnime: Value(s.hasAnime),
        anime: Value(s.anime != null ? json.encode(s.anime) : null),
        contentRating: Value(s.contentRating),
        type: Value(s.type),
        rating: Value(
          s.ratingProvided || s.rating.isNotEmpty ? s.rating : null,
        ),
        finalVolume: Value(s.finalVolume),
        totalChapters: Value(s.totalChapters),
        links: Value(json.encode(s.links)),
        publishers: Value(json.encode(s.publishers)),
        genres: Value(json.encode(s.genres)),
        tags: Value(json.encode(s.tags)),
        lastUpdated: Value(s.lastUpdated),
        relationships: Value(
          s.relationships != null ? json.encode(s.relationships) : null,
        ),
        source: Value(s.source != null ? json.encode(s.source) : null),
      );

  Future<void> deleteStaleSeries() async {
    try {
      final sevenDaysAgo = DateTime.now()
          .subtract(const Duration(days: 7))
          .toIso8601String();

      // Select series that are NOT in the library and were last updated > 7 days ago
      // Keep public Series parents of both quarantined and owned rows.
      final ownedSeriesIds = selectOnly(db.ownedLibraryEntries)
        ..addColumns([db.ownedLibraryEntries.seriesId]);
      final librarySeriesIds = selectOnly(db.libraryEntriesTable)
        ..addColumns([db.libraryEntriesTable.seriesId]);

      final query = delete(seriesTable)
        ..where((t) {
          return t.id.isInQuery(librarySeriesIds).not() &
              t.id.isInQuery(ownedSeriesIds).not() &
              t.lastUpdated.isSmallerThanValue(sevenDaysAgo);
        });

      final deletedCount = await query.go();
      _logger.info(
        'Database Maintenance: Cleaned up $deletedCount stale series entries.',
      );
    } catch (e) {
      _logger.warning('Failed to clean up stale series (${e.runtimeType})');
    }
  }
}
