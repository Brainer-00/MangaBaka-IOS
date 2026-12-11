import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

class _Auth extends ProfileAuthService {
  @override
  LibraryCacheLease? libraryLease;
  Future<String> Function()? token;

  @override
  bool get canReadLibrary => libraryLease != null;

  @override
  bool get canWriteLibrary => libraryLease != null;

  @override
  Future<String> getValidAccessToken() async =>
      token?.call() ?? 'fixture-token';
}

Series _series(int id, {String state = 'active'}) =>
    Series.fromJson({'id': id, 'state': state, 'title': 'Series $id'});

http.Response _ok(List<Object> rows) =>
    http.Response(jsonEncode({'status': 200, 'data': rows}), 200);

Map<String, Object?> _row(
  int id, {
  String owner = 'account-a',
  bool tracked = false,
}) => {
  'id': 100 + id,
  'series_id': id,
  'user_id': owner,
  'state': tracked ? 'paused' : 'plan_to_read',
  'progress_chapter': tracked ? 7 : null,
  'progress_volume': tracked ? 2 : null,
  'priority': tracked ? 21 : 20,
  'note': tracked ? 'An existing entry' : 'A shared note',
  'rating': tracked ? 84 : null,
  'start_date': '2024-02-01T00:00:00.000Z',
  'finish_date': null,
  'is_private': tracked,
  'Entries': [
    {'library_entry_id': 100 + id, 'library_list_id': tracked ? 42 : 11},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase database;
  late _Auth auth;
  late LibraryCacheLease lease;
  late List<http.Request> requests;
  late LibraryEntryDraft draft;
  late LibraryService service;

  setUp(() async {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    lease = await database.ownedLibraryDao.activate(
      VerifiedLibraryOwner.fromVerifiedAccountId('account-a'),
    );
    auth = _Auth()..libraryLease = lease;
    draft = LibraryEntryDraft(
      lease: lease,
      seriesId: '1',
      state: const EntryField.set('plan_to_read'),
      note: const EntryField.set('A shared note'),
      priority: const EntryField.set(20),
      lists: const EntryField.set([11]),
    );
    requests = [];
  });
  tearDown(() async {
    auth.dispose();
    await database.close();
  });

  void mock(FutureOr<http.Response> Function(http.Request) respond) {
    service = LibraryService(
      auth: auth,
      database: database,
      rateLimitCoordinator: RateLimitCoordinator(),
      httpClient: MockClient((request) async {
        requests.add(request);
        return respond(request);
      }),
    );
  }

  Future<LibraryBulkInsertResult> insert({bool Function()? canSubmit}) =>
      service.insertLibraryBatch(draft, [
        _series(1),
        _series(2),
      ], canSubmit: canSubmit ?? () => true);

  test(
    'exact insert-only write preserves an externally added entry and lists',
    () async {
      await database.seriesDao.upsertSeries([
        Series.fromJson({
          'id': 2,
          'state': 'active',
          'title': 'Previously cached catalogue metadata',
        }),
      ]);
      mock((request) {
        expect(request.url.path, '/v1/my/library/batch');
        if (request.method == 'POST') {
          expect(request.url.queryParameters, {'insert_only': 'true'});
          expect(jsonDecode(request.body), [
            {
              'series_id': 1,
              'state': 'plan_to_read',
              'priority': 20,
              'note': 'A shared note',
              'lists': [11],
            },
            {
              'series_id': 2,
              'state': 'plan_to_read',
              'priority': 20,
              'note': 'A shared note',
              'lists': [11],
            },
          ]);
          return _ok([
            {'series_id': 2, 'action': 'skipped'},
            {'series_id': 1, 'action': 'created'},
          ]);
        }
        expect(request.url.queryParametersAll, {
          'series_id': ['1', '2'],
        });
        return _ok([_row(2, tracked: true), _row(1)]);
      });
      final result = await insert();
      expect(result.outcome, LibraryBulkInsertOutcome.confirmed);
      expect((result.created, result.skipped), (1, 1));
      expect(requests.map((row) => row.method), ['POST', 'GET']);
      expect(result.members?[1]?.listIds, [11]);
      final existing = (await database.ownedLibraryDao.findEntry(
        lease.owner,
        '2',
      ))!.entry;
      expect(existing.progressChapter, 7);
      expect(existing.progressVolume, 2);
      expect(existing.state, 'paused');
      expect(existing.rating, 84);
      expect(existing.priority, 21);
      expect(existing.note, 'An existing entry');
      expect(existing.isPrivate, isTrue);
      expect(existing.listIdsJson, '[42]');
      expect(
        (await database.seriesDao.findSeries('2'))?.title,
        'Previously cached catalogue metadata',
      );
    },
  );

  test(
    'reviewed import batch skips verified conflicts and keeps each draft',
    () async {
      var reads = 0;
      mock((request) {
        if (request.method == 'GET') {
          reads++;
          return _ok([
            _row(1, tracked: true),
            if (reads > 1)
              {..._row(2), 'state': 'reading', 'progress_chapter': 3.5},
            if (reads > 1) {..._row(3), 'rating': 79, 'is_private': true},
          ]);
        }
        expect(request.url.queryParameters, {'insert_only': 'true'});
        expect(jsonDecode(request.body), [
          {'series_id': 2, 'state': 'reading', 'progress_chapter': 3.5},
          {
            'series_id': 3,
            'state': 'plan_to_read',
            'rating': 79,
            'is_private': true,
          },
        ]);
        return _ok([
          {'series_id': 2, 'action': 'created'},
          {'series_id': 3, 'action': 'created'},
        ]);
      });
      final result = await service.importLibraryBatch(lease, [
        (
          series: _series(1),
          draft: LibraryEntryDraft(
            lease: lease,
            seriesId: '1',
            state: const EntryField.set('dropped'),
          ),
        ),
        (
          series: _series(2),
          draft: LibraryEntryDraft(
            lease: lease,
            seriesId: '2',
            state: const EntryField.set('reading'),
            progressChapter: const EntryField.set(3.5),
          ),
        ),
        (
          series: _series(3),
          draft: LibraryEntryDraft(
            lease: lease,
            seriesId: '3',
            state: const EntryField.set('plan_to_read'),
            rating: const EntryField.set(79),
            isPrivate: const EntryField.set(true),
          ),
        ),
      ], canSubmit: () => true);
      expect(result.outcome, LibraryBulkInsertOutcome.confirmed);
      expect((result.created, result.skipped), (2, 1));
      expect(result.members?[1]?.state, 'paused');
      expect(result.members?[2]?.progressChapter, 3.5);
      expect(result.members?[3]?.isPrivate, isTrue);
      expect(requests.map((row) => row.method), ['GET', 'POST', 'GET']);
    },
  );

  for (final fixture in ['multiple', 'privacy changed', 'already owned']) {
    test('list mapping at write time: $fixture', () async {
      var reads = 0;
      mock((request) {
        if (request.url.path.endsWith('/lists')) {
          return http.Response(
            jsonEncode({
              'status': 200,
              'pagination': {'count': 2, 'next': null},
              'data': [
                {
                  'id': 11,
                  'name': 'General',
                  'is_private': false,
                  'series_count': 0,
                  'created_at': null,
                },
                {
                  'id': 42,
                  'name': 'Imported',
                  'is_private': fixture != 'privacy changed',
                  'series_count': 0,
                  'created_at': null,
                },
              ],
            }),
            200,
          );
        }
        if (request.method == 'GET') {
          reads++;
          return _ok([
            if (reads > 1 || fixture == 'already owned')
              _row(1, tracked: fixture == 'already owned'),
          ]);
        }
        expect(fixture, 'multiple');
        expect(request.url.queryParameters, {'insert_only': 'true'});
        expect(jsonDecode(request.body), [
          {
            'series_id': 1,
            'state': 'reading',
            'lists': [11, 42],
          },
        ]);
        return _ok([
          {'series_id': 1, 'action': 'created'},
        ]);
      });
      final result = await service.importLibraryBatch(
        lease,
        [
          (
            series: _series(1),
            draft: LibraryEntryDraft(
              lease: lease,
              seriesId: '1',
              state: const EntryField.set('reading'),
              lists: const EntryField.set([11, 42]),
            ),
          ),
        ],
        canSubmit: () => true,
        privateListIds: {42},
      );
      switch (fixture) {
        case 'multiple':
          expect(result.created, 1);
          expect(result.unconfirmedMemberships, 1);
          expect(requests.map((r) => r.method), ['GET', 'GET', 'POST', 'GET']);
        case 'privacy changed':
          expect(result.outcome, LibraryBulkInsertOutcome.rejected);
          expect(requests.map((r) => r.method), ['GET', 'GET']);
        case 'already owned':
          expect(result.skipped, 1);
          expect(result.members?[1]?.listIds, [42]);
          expect(requests.map((r) => r.method), ['GET']);
      }
    });
  }

  for (final failure in ['updated', 'duplicate', 'transport']) {
    test(
      '$failure is uncertain, reads back exactly once, and never repeats POST',
      () async {
        mock((request) {
          if (request.method == 'GET') return _ok([_row(1)]);
          if (failure == 'transport') throw http.ClientException('lost reply');
          return _ok([
            {'series_id': 1, 'action': 'created'},
            {
              'series_id': failure == 'duplicate' ? 1 : 2,
              'action': failure == 'updated' ? 'updated' : 'skipped',
            },
          ]);
        });
        final result = await insert();
        expect(result.outcome, LibraryBulkInsertOutcome.uncertain);
        expect((result.created, result.skipped), (0, 0));
        expect(result.members?.keys, [1]);
        expect(requests.map((row) => row.method), ['POST', 'GET']);
        expect(
          await database.ownedLibraryDao.findEntry(lease.owner, '1'),
          isNotNull,
        );
        expect(
          await database.ownedLibraryDao.findEntry(lease.owner, '2'),
          isNull,
        );
      },
    );
  }

  test('rejected atomic write does not synthesize records', () async {
    mock((_) => http.Response('{"status":400}', 400));
    final result = await insert();
    expect(result.outcome, LibraryBulkInsertOutcome.rejected);
    expect(result.members, isNull);
    expect(requests.map((row) => row.method), ['POST']);
    expect(await database.ownedLibraryDao.listEntries(lease.owner), isEmpty);
  });

  test(
    'acknowledged write with invalid readback retains counts without cache writes',
    () async {
      mock(
        (request) => request.method == 'POST'
            ? _ok([
                {'series_id': 1, 'action': 'created'},
                {'series_id': 2, 'action': 'skipped'},
              ])
            : _ok([_row(1), _row(2, owner: 'another-account')]),
      );
      final result = await insert();
      expect(result.outcome, LibraryBulkInsertOutcome.confirmed);
      expect((result.created, result.skipped), (1, 1));
      expect(result.members, isNull);
      expect(await database.ownedLibraryDao.listEntries(lease.owner), isEmpty);
    },
  );

  for (final accountChanged in [true, false]) {
    test(
      'invalidated ${accountChanged ? 'account' : 'Stack permission'} blocks queued dispatch',
      () async {
        final tokenRequested = Completer<void>();
        final token = Completer<String>();
        auth.token = () {
          tokenRequested.complete();
          return token.future;
        };
        mock((_) => throw StateError('Network dispatch was forbidden'));
        var hasStackAccess = true;
        final pending = insert(canSubmit: () => hasStackAccess);
        final checked = expectLater(pending, throwsA(isA<AuthException>()));
        await tokenRequested.future;
        if (accountChanged) {
          auth.libraryLease = null;
        } else {
          hasStackAccess = false;
        }
        token.complete('fixture-token');
        await checked;
        expect(requests, isEmpty);
      },
    );
  }

  test(
    'invalid or duplicate series and per-title fields fail before dispatch',
    () async {
      mock((_) => throw StateError('Network dispatch was forbidden'));
      for (final selection in [
        [_series(1), _series(1)],
        [_series(1, state: 'merged')],
        [_series(0)],
        [for (var index = 1; index <= 101; index++) _series(index)],
      ]) {
        await expectLater(
          service.insertLibraryBatch(draft, selection, canSubmit: () => true),
          throwsArgumentError,
        );
      }
      final badDraft = LibraryEntryDraft(
        lease: lease,
        seriesId: '1',
        rating: const EntryField.set(50),
      );
      await expectLater(
        service.insertLibraryBatch(badDraft, [
          _series(1),
        ], canSubmit: () => true),
        throwsArgumentError,
      );
      expect(requests, isEmpty);
    },
  );
}
