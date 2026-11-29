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

  Future<void> upsertSeries(
    List<api.Series> series, {
    bool preserveExisting = false,
  }) async {
    if (series.isEmpty) return;
    try {
      await db.batch((batch) {
        batch.insertAll(
          db.seriesTable,
          series.map(_seriesValues),
          onConflict: DoUpdate(
            (old) => SeriesTableCompanion.custom(
              state: const CustomExpression<String>('excluded.state'),
              mergedWith: const CustomExpression<String>(
                'excluded.merged_with',
              ),
              title: const CustomExpression<String>('excluded.title'),
              nativeTitle: const CustomExpression<String>(
                'excluded.native_title',
              ),
              romanizedTitle: const CustomExpression<String>(
                'excluded.romanized_title',
              ),
              secondaryTitles: const CustomExpression<String>(
                'excluded.secondary_titles',
              ),
              coverUrl: const CustomExpression<String>('excluded.cover_url'),
              authors: const CustomExpression<String>('excluded.authors'),
              artists: const CustomExpression<String>('excluded.artists'),
              description: const CustomExpression<String>(
                'excluded.description',
              ),
              year: const CustomExpression<String>('excluded.year'),
              published: const CustomExpression<String>('excluded.published'),
              status: const CustomExpression<String>('excluded.status'),
              isLicensed: const CustomExpression<String>(
                'excluded.is_licensed',
              ),
              hasAnime: const CustomExpression<String>('excluded.has_anime'),
              anime: const CustomExpression<String>('excluded.anime'),
              contentRating: const CustomExpression<String>(
                'excluded.content_rating',
              ),
              type: const CustomExpression<String>('excluded.type'),
              rating: const CustomExpression<String>('excluded.rating'),
              finalVolume: const CustomExpression<String>(
                'excluded.final_volume',
              ),
              totalChapters: const CustomExpression<String>(
                'excluded.total_chapters',
              ),
              links: const CustomExpression<String>('excluded.links'),
              publishers: const CustomExpression<String>('excluded.publishers'),
              genres: const CustomExpression<String>('excluded.genres'),
              tags: const CustomExpression<String>('excluded.tags'),
              lastUpdated: const CustomExpression<String>(
                'excluded.last_updated',
              ),
              relationships: const CustomExpression<String>(
                'excluded.relationships',
              ),
              source: const CustomExpression<String>('excluded.source'),
            ),
            // Stack catalogue rows have fewer fields than full Series data.
            where: preserveExisting ? (_) => const Constant(false) : null,
          ),
        );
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
    final oldRatings = {
      for (final row
          in await (selectOnly(table)
                ..addColumns([table.id, table.contentRating])
                ..where(table.id.isIn(records.keys.map((series) => series.id))))
              .get())
        row.read(table.id)!: row.read(table.contentRating),
    };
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
        final companion = _seriesValues(series);
        final columns = companion.toColumns(false);
        final verified = <String, Expression>{
          for (final field in fields)
            for (final column in columnsByField[field] ?? const [])
              column.name: columns[column.name]!,
        };
        if (!fields.contains('cover') &&
            oldRatings.containsKey(series.id) &&
            oldRatings[series.id] != series.contentRating) {
          // A cover verified under a different rating cannot inherit the new
          // rating when the response supplies no current cover.
          verified[seriesTable.coverUrl.name] = const Constant('');
        }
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
        secondaryTitles: Value(json.encode(s.secondaryTitles)),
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
        rating: Value(s.rating),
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
