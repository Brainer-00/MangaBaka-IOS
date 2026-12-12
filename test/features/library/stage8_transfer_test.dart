import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_controller.dart';
import 'package:mangabaka_app/features/library/import/mal_export.dart';
import 'package:mangabaka_app/features/library/import/universal_import_document.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

void main() {
  Series series(int id, String rating) => Series.fromJson({
    'id': id,
    'title': 'Fixture $id',
    'state': 'active',
    'content_rating': rating,
  });

  test(
    'policy contraction drops the obsolete match without selecting its safe alternative',
    () async {
      final controller = BulkImportController(
        ratings: {'safe', 'suggestive'},
        match: (title) async => title == 'First'
            ? [series(1, 'suggestive'), series(2, 'safe')]
            : [series(3, 'safe')],
        isInLibrary: (_) async => false,
        addBatch: (_, _) async => throw StateError('Use the reviewed insert'),
        submitRows: (rows) async {
          expect(rows.map((row) => row.series.id), ['3']);
          return (created: rows.length, skipped: 0, failed: 0, uncertain: 0);
        },
      );
      addTearDown(controller.dispose);
      await controller.start('First\nSecond', format: ImportFormat.plain);
      final first = controller.rows.first;
      await controller.chooseCandidate(first, '1');
      expect(first.selected, isTrue);
      controller.updateRatings({'safe'});
      expect(first.status, ImportRowStatus.excluded);
      expect(first.match, isNull);
      expect(first.candidates.single.id, '2');
      expect(controller.selection, [('3', 'plan_to_read')]);
      await controller.chooseCandidate(first, '1');
      expect(first.match, isNull);
      expect(await controller.addSelected(), 1);
    },
  );

  test(
    'a late older ownership result cannot replace the latest manual choice',
    () async {
      final lookups = <String, Completer<bool>>{
        '1': Completer<bool>(),
        '2': Completer<bool>(),
      };
      final controller = BulkImportController(
        ratings: {'safe'},
        match: (_) async => [series(1, 'safe'), series(2, 'safe')],
        isInLibrary: (id) => lookups[id]!.future,
        existingSeriesIds: (_) async => {},
        addBatch: (_, _) async => 0,
      );
      addTearDown(controller.dispose);
      await controller.start('First', format: ImportFormat.plain);
      final row = controller.rows.single;
      final older = controller.chooseCandidate(row, '1');
      final latest = controller.chooseCandidate(row, '2');
      lookups['2']!.completeError(StateError('Membership unknown'));
      await latest;
      lookups['1']!.complete(false);
      await older;
      expect(row.match?.id, '2');
      expect(row.status, ImportRowStatus.failed);
      expect(row.selected, isFalse);
      expect(await controller.addSelected(), 0);
    },
  );

  test('route or grant invalidation discards an in-flight lookup', () async {
    var current = true;
    final entered = Completer<void>();
    final held = Completer<List<Series>>();
    final controller = BulkImportController(
      ratings: {'safe'},
      isCurrent: () => current,
      match: (_) {
        entered.complete();
        return held.future;
      },
      isInLibrary: (_) async => throw StateError('obsolete membership request'),
      addBatch: (_, _) async => 0,
    );
    addTearDown(controller.dispose);
    final job = controller.start('First', format: ImportFormat.plain);
    await entered.future;
    current = false;
    held.complete([series(1, 'safe')]);
    await job;
    expect(controller.rows.single.match, isNull);
    expect(controller.rows.single.status, ImportRowStatus.failed);
    expect(controller.isMatching, isFalse);
  });

  test(
    'invalid tracking is reported separately from missing and explicit zero',
    () {
      final tracking = ImportTracking.fromFields({
        'progress_chapter': 0,
        'rating': 110,
        'start_date': '2026-12-01',
        'finish_date': '2026-11-05',
        'note': false,
      });
      expect(tracking.invalid, {'rating', 'finish_date', 'note'});
      expect(tracking.chapter, 0);
      expect(tracking.volume, isNull);
    },
  );

  test(
    'a contracted policy cancels dispatch and keeps unrelated selections',
    () async {
      final entered = Completer<void>();
      final finish = Completer<ImportBatchReport>();
      final controller = BulkImportController(
        ratings: {'safe', 'suggestive'},
        match: (title) async => title == 'Restricted'
            ? [series(1, 'suggestive')]
            : [series(2, 'safe')],
        isInLibrary: (_) async => false,
        submitRows: (rows) {
          expect(rows.map((row) => row.series.id), ['1', '2']);
          entered.complete();
          return finish.future;
        },
        addBatch: (_, _) async => 0,
      );
      addTearDown(controller.dispose);
      await controller.start('Restricted\nKept', format: ImportFormat.plain);
      final operation = controller.addSelected();
      await entered.future;
      controller.updateRatings({'safe'});
      finish.complete((created: 0, skipped: 0, failed: 2, uncertain: 0));
      expect(await operation, 0);
      expect(controller.rows.first.match, isNull);
      expect(controller.selection, [('2', 'plan_to_read')]);
    },
  );

  test(
    'an old match that completes after contraction cannot restore a cover',
    () async {
      final obsolete = Completer<List<Series>>();
      final current = Completer<List<Series>>();
      var requests = 0;
      final controller = BulkImportController(
        ratings: {'safe', 'suggestive'},
        match: (_) => ++requests == 1 ? obsolete.future : current.future,
        isInLibrary: (_) async => false,
        addBatch: (_, _) async => 0,
      );
      addTearDown(controller.dispose);
      final oldOperation = controller.start(
        'Fixture',
        format: ImportFormat.plain,
      );
      controller.updateRatings({'safe'});
      current.complete([series(1, 'suggestive')]);
      obsolete.complete([series(9, 'suggestive')]);
      await oldOperation;
      expect(requests, 2);
      expect(controller.rows.single.candidates, isEmpty);
      expect(controller.rows.single.status, ImportRowStatus.excluded);
    },
  );

  test(
    'Universal CSV mapping preserves delimiters, line breaks and privacy',
    () {
      final source = UniversalImportDocument.parse(
        'Work;Read;Note;Hidden\n"Winter; Later";3.5;"line one\nline two";true',
      );
      final rows = source.normalize({
        'title': 'Work',
        'progress_chapter': 'Read',
        'note': 'Note',
        'is_private': 'Hidden',
      });
      final result = ImportParser.parse(
        jsonEncode(rows),
        format: ImportFormat.json,
      ).single;
      expect(result.title, 'Winter; Later');
      expect(result.tracking?.chapter, 3.5);
      expect(result.tracking?.note, 'line one\nline two');
      expect(result.tracking?.isPrivate, isTrue);
      expect(
        () => UniversalImportDocument.parse('title,score\n"Broke,1'),
        throwsFormatException,
      );
    },
  );

  test('MAL XML preserves supported fields and makes loss explicit', () {
    final series = Series.fromJson({
      'id': 2,
      'title': 'This & That <3',
      'source': {
        'my_anime_list': {'id': 700},
      },
    });
    final result = encodeMyAnimeList([
      LibraryEntry(
        id: '1',
        series: series,
        state: 'rereading',
        isPrivate: false,
        progressChapter: 42.5,
        progressVolume: 2,
        rating: 72,
        numberOfRereads: 3,
        startDate: '2026-12-03',
        finishDate: '2026-12-05',
        note: 'Fixture note',
      ),
      LibraryEntry(id: '2', series: series, state: 'reading', isPrivate: true),
    ], includePrivate: false);
    expect(result.exported, 1);
    expect(result.excluded, 1);
    expect(result.omittedFields, 3);
    expect(result.fieldLoss, {
      'chapters': 1,
      'transfer_review_rating': 1,
      'transfer_review_notes': 1,
    });
    final contents = utf8.decode(result.bytes);
    expect(contents, isNot(contains('Fixture note')));
    final row = ImportParser.parse(
      contents,
      format: ImportFormat.myAnimeList,
    ).single;
    expect(row.title, 'This & That <3');
    expect(row.state, 'rereading');
    expect(row.reference, (source: 'my-anime-list', id: '700'));
    expect(row.tracking?.chapter, 42);
    expect(row.tracking?.volume, 2);
    expect(row.tracking?.rating, 70);
    expect(row.tracking?.rereads, 3);
    expect(row.tracking?.start, '2026-12-03');
  });

  test(
    'ComicK CSV reads provider IDs and quoted fields and preserves privacy',
    () {
      final rows = UniversalImportDocument.parse('''
Title,AniList ID,MyAnimeList ID,Chapter,Status,Notes,Private,Score 100,MangaUpdates ID
"Two, Titles",42,117,5.5,Reading,"First line
Second line",yes,82,ab123
Another title,bad,7,,2,,,68,
''').comicKEntries();
      expect(rows.first.reference, (source: 'anilist', id: '42'));
      expect(rows.first.alternateReferences, [
        (source: 'my-anime-list', id: '117'),
        (source: 'manga-updates', id: 'ab123'),
      ]);
      expect(rows.first.state, 'reading');
      expect(rows.first.tracking?.chapter, 5.5);
      expect(rows.first.tracking?.note, 'First line\nSecond line');
      expect(rows.first.tracking?.isPrivate, isTrue);
      expect(rows.first.tracking?.rating, 82);
      expect(rows.last.reference, (source: 'my-anime-list', id: '7'));
      expect(rows.last.state, isNull);
    },
  );

  test(
    'ComicK tries available provider IDs in order before any title lookup',
    () async {
      final row = UniversalImportDocument.parse('''
Title,AniList ID,MyAnimeList ID,MangaUpdates ID
Fixture,42,117,ab123
''').comicKEntries().single;
      final paths = <String>[];
      final service = SeriesMatchService(
        client: MockClient((request) async {
          final path = request.url.path;
          paths.add(path);
          if (path.endsWith('/manga-updates/ab123')) {
            return http.Response(
              '{"data":{"series":[{"id":17,"title":"Fixture","state":"active"}]}}',
              200,
            );
          }
          return http.Response('{"status":404}', 404);
        }),
      );
      addTearDown(service.dispose);
      final matches = await service.resolve(row, allowTitleFallback: false);
      expect(matches.single.id, '17');
      expect(paths, [
        '/v1/source/anilist/42',
        '/v1/source/my-anime-list/117',
        '/v1/source/manga-updates/ab123',
      ]);
    },
  );

  test('portable export round-trips calendar days and scoped list names', () {
    final series = Series.fromJson({
      'id': 2,
      'title': 'Fixture',
      'state': 'active',
      'source': {
        'anilist': {'id': 46},
      },
    });
    final export = encodePortableLibrary(
      [
        LibraryEntry(
          id: '1',
          series: series,
          state: 'reading',
          isPrivate: true,
          listIds: const [4, 5],
          startDate: '2026-12-03T00:00:00.000Z',
          progressChapter: 6.5,
          readLink: 'https://example.test/book/6',
        ),
      ],
      includePrivate: true,
      includeReadLinks: true,
      listNames: const {4: 'Favorites'},
    );
    final text = utf8.decode(export.bytes);
    final raw = (jsonDecode(text) as List).single as Map;
    expect(raw['source'], 'anilist');
    expect(raw['source_id'], 46);
    final row = ImportParser.parse(text).single;
    expect(row.reference, (source: 'mangabaka', id: '2'));
    expect(row.sourceLists, {'Favorites'});
    expect(export.fieldLoss['transfer_review_lists'], 1);
    expect(row.tracking?.start, '2026-12-03');
    expect(row.tracking?.chapter, 6.5);
    expect(row.tracking?.readLink, 'https://example.test/book/6');
    expect(row.tracking?.isPrivate, isTrue);
  });

  test('portable read links are opt-in and only safe web URLs transfer', () {
    final series = Series.fromJson({
      'id': 2,
      'title': 'Fixture',
      'state': 'active',
    });
    final entries = [
      for (final (i, url) in [
        (1, 'https://example.test/read'),
        (2, 'https://name:password@example.test/read'),
        (3, 'javascript:foo'),
      ])
        LibraryEntry(
          id: '$i',
          series: series,
          state: 'reading',
          isPrivate: false,
          readLink: url,
        ),
    ];
    final defaults = encodePortableLibrary(entries, includePrivate: false);
    final optedIn = encodePortableLibrary(
      entries,
      includePrivate: false,
      includeReadLinks: true,
    );
    expect(defaults.fieldLoss['transfer_read_link'], 3);
    expect(optedIn.fieldLoss['transfer_read_link'], 2);
    expect(
      (jsonDecode(utf8.decode(optedIn.bytes)) as List).map(
        (row) => row['read_link'],
      ),
      ['https://example.test/read', null, null],
    );
    final unsafe = ImportParser.parse(
      '[{"title":"Fixture","read_link":"https://name:password@example.test/read"}]',
    ).single;
    expect(unsafe.tracking?.readLink, isNull);
    expect(unsafe.tracking?.invalid, contains('read_link'));
  });

  test(
    'native import refuses oversize lists and XML with entity declarations',
    () {
      expect(
        () => ImportParser.parse(
          List.generate(201, (i) => 'Series $i').join('\n'),
          rejectOversized: true,
        ),
        throwsFormatException,
      );
      expect(
        ImportParser.parse('''
<!DOCTYPE myanimelist [<!ENTITY x "unexpected">]>
<myanimelist><manga><manga_title>&x;</manga_title></manga></myanimelist>
''', format: ImportFormat.myAnimeList),
        isEmpty,
      );
    },
  );
}
