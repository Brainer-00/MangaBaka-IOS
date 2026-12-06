import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/network/backend_health_service.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/features/library/helpers/library_filter_helper.dart';
import 'package:mangabaka_app/features/library/models/library_changes_page.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/profile/services/snapshot_service.dart';
import 'package:mangabaka_app/features/profile/services/statistics_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';

class _Auth extends ProfileAuthService {
  LibraryCacheLease? signedInLease;
  bool readable = true;
  int authorization = 0;
  int recoveries = 0;

  @override
  LibraryCacheLease? get libraryLease => signedInLease;
  @override
  int get libraryAuthorizationGeneration => authorization;
  @override
  bool get canReadLibrary => readable;
  @override
  bool get canWriteLibrary => readable;

  void setSession(LibraryCacheLease lease) {
    signedInLease = lease;
    notifyListeners();
  }

  void setPermission(bool value) {
    readable = value;
    authorization++;
    notifyListeners();
  }

  @override
  Future<String> getValidAccessToken() async =>
      recoveries == 0 ? 'fake-original' : 'fake-recovered';

  @override
  Future<String> recoverAfterUnauthorized(String token) async {
    recoveries++;
    return 'fake-recovered';
  }
}

class _Service extends LibraryService {
  _Service({
    required super.auth,
    required super.database,
    required super.httpClient,
    required super.rateLimitCoordinator,
    this.maxSyncPages = 20,
  });
  @override
  final int maxSyncPages;
  DateTime now = DateTime.utc(2026, 1, 1);
  @override
  DateTime get syncNow => now;
}

class _HoldOwnedInsert extends QueryInterceptor {
  final inserted = Completer<void>();
  final release = Completer<void>();

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final result = await super.runInsert(executor, statement, args);
    if (statement.contains('owned_library_entries') && !inserted.isCompleted) {
      inserted.complete();
      await release.future;
    }
    return result;
  }
}

const _feed = '/v2/my/library/changes';
const _catalogue = '/v2/series/batch';

http.Response _json(int status, Map<String, Object?> values) =>
    http.Response(jsonEncode({'status': status, ...values}), status);

http.Response _page(
  String cursor,
  List<Object?> changes, {
  bool more = false,
  Object? limit = 250,
}) => _json(200, {
  'pagination': {'cursor': cursor, 'limit': limit, 'more': more},
  'data': changes,
});

Map<String, Object?> _change(
  String type,
  String action,
  Map<String, Object?> current,
) => {
  'type': type,
  'action': action,
  'revision': 123456789012,
  'current': current,
};

Map<String, Object?> _entry(
  int id, {
  int? recordId,
  String owner = 'synthetic-a',
  List<int> lists = const [],
  Map<String, Object?> fields = const {'state': 'reading'},
}) => _change('entry', 'upsert', {
  'id': recordId ?? id * 100,
  'series_id': id,
  'user_id': owner,
  'created_at': null,
  'updated_at': '2026-01-01T10:00:00Z',
  'list_ids': lists,
  ...fields,
});

Map<String, Object?> _list(int id, String name, {bool private = true}) =>
    _change('list', 'upsert', {'id': id, 'name': name, 'is_private': private});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late OwnedLibraryDao dao;
  late LibraryCacheLease lease;
  late _Auth auth;
  late RateLimitCoordinator rate;
  late List<Duration> delays;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SettingsManager.resetForTesting();
    if (!getIt.isRegistered<LoggingService>()) {
      getIt.registerSingleton<LoggingService>(LoggingService());
    }
    db = AppDatabase.forTesting(NativeDatabase.memory());
    dao = db.ownedLibraryDao;
    lease = await dao.activate(
      VerifiedLibraryOwner.fromVerifiedAccountId('synthetic-a'),
    );
    auth = _Auth()..setSession(lease);
    delays = [];
    var now = DateTime.utc(2026);
    rate = RateLimitCoordinator(
      clock: () => now,
      delay: (value) async {
        delays.add(value);
        now = now.add(value);
      },
    );
  });

  tearDown(() async {
    auth.dispose();
    await db.close();
  });

  _Service create(
    FutureOr<http.Response> Function(http.Request) respond, {
    int maxPages = 20,
  }) {
    final service = _Service(
      auth: auth,
      database: db,
      httpClient: MockClient((request) async => respond(request)),
      rateLimitCoordinator: rate,
      maxSyncPages: maxPages,
    );
    addTearDown(service.dispose);
    return service;
  }

  Future<void> seed({String cursor = 'baseline', int seriesId = 1}) async {
    final started = await dao.beginFeedBootstrap(lease, beforeCommit: () {});
    await dao.applyFeedPage(
      lease,
      started,
      LibraryChangesPage.decode(
        _page(cursor, [_entry(seriesId)]).body,
        ownerId: lease.owner.id,
      ),
      beforeCommit: () {},
    );
  }

  Future<LibraryCacheState> checkpoint() async =>
      (await dao.readState(lease.owner))!;

  test(
    'card watch distinguishes invalidation, fresh absence and owned progress',
    () async {
      final service = create((_) => fail('Card tracking is local'));
      final events = StreamIterator(service.watchCardEntryFromDb('1'));
      addTearDown(events.cancel);
      expect(await events.moveNext(), isTrue);
      expect(events.current, isNull); // Active lease, incomplete baseline.

      Future<LibraryCardSnapshot> resolved() async {
        do {
          expect(await events.moveNext(), isTrue);
        } while (events.current == null);
        return events.current!;
      }

      await seed(seriesId: 2);
      expect(await resolved(), (entry: null));
      auth.setPermission(false);
      expect(await events.moveNext(), isTrue);
      expect(events.current, isNull);
      auth.setPermission(true);
      expect(await resolved(), (entry: null));

      final previous = (await dao.readState(lease.owner))!;
      await dao.applyFeedPage(
        lease,
        previous,
        LibraryChangesPage.decode(
          _page('owned', [
            _entry(
              1,
              fields: {
                'state': 'reading',
                'progress_chapter': 4.5,
                'rating': 73,
              },
            ),
          ]).body,
          ownerId: lease.owner.id,
        ),
        beforeCommit: () {},
      );
      expect(await events.moveNext(), isTrue);
      expect(events.current?.entry?.rating, 73);
      expect(events.current?.entry?.progressChapter, 4.5);

      final other = await dao.activate(
        VerifiedLibraryOwner.fromVerifiedAccountId('synthetic-b'),
      );
      auth.setSession(other);
      expect(await events.moveNext(), isTrue);
      expect(events.current, isNull);
      // A gets a fresh lease, even though its identifier and rows are the same.
      lease = await dao.activate(lease.owner);
      auth.setSession(lease);
      do {
        expect(await events.moveNext(), isTrue);
      } while (events.current == null);
      expect(events.current?.entry?.rating, 73);
    },
  );

  test(
    'typed boundary preserves optional nulls, decimals and calendar days',
    () {
      final page = LibraryChangesPage.decode(
        _page('synthetic/+?=%', [
          _entry(
            1,
            fields: {
              'progress_chapter': 3.5,
              'progress_volume': 2.25,
              'number_of_rereads': 1.5,
              'rating': 71.25,
              'start_date': '2024-02-29',
              'note': null,
            },
          ),
          {'type': 'future', 'action': 'upsert'},
          {'type': 'entry', 'action': 'future'},
        ]).body,
        ownerId: lease.owner.id,
      );
      final entry = (page.changes.first as LibraryEntryUpsert).entry;
      expect(entry.chapter.value, 3.5);
      expect(entry.volume.value, 2.25);
      expect(entry.rereads.value, 1.5);
      expect(entry.rating.value, 71.25);
      expect(entry.startDate.value, '2024-02-29');
      expect(entry.note.supplied, isTrue);
      expect(entry.note.value, isNull);
      expect(entry.finishDate.supplied, isFalse);
      expect(page.cursor.value, 'synthetic/+?=%');
      expect(page.changes.skip(1), everyElement(isA<UnknownLibraryChange>()));
      for (final data in [
        _entry(1, owner: 'synthetic-b'),
        _entry(1, fields: {'start_date': '2025-02-29'}),
        _entry(1, fields: {'progress_chapter': '1'}),
        _change('entry', 'delete', {'series_id': 0}),
        _change('list', 'upsert', {'id': 1, 'name': 'missing visibility'}),
      ]) {
        expect(
          () => LibraryChangesPage.decode(
            _page('next', [data]).body,
            ownerId: lease.owner.id,
          ),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'bootstrap stages across restart, activates atomically, then catches up',
    () async {
      await seed(seriesId: 9);
      final calls = <String?>[];
      final first = create((request) async {
        final cursor = request.url.queryParameters['cursor'];
        calls.add(cursor);
        expect(request.url.path, _feed);
        if (cursor == null) {
          return _page('stage/+?=%', [
            _list(7, 'Private'),
            _entry(1, lists: [7]),
          ], more: true);
        }
        expect((await checkpoint()).bootstrapCursor, 'stage/+?=%');
        expect(await dao.findEntry(lease.owner, '9'), isNotNull);
        expect(await dao.findEntry(lease.owner, '1'), isNull);
        throw http.ClientException('synthetic offline');
      });
      await expectLater(
        first.importFullLibrary(),
        throwsA(isA<NetworkException>()),
      );
      expect(calls, [null, 'stage/+?=%']);
      final initialGeneration = (await checkpoint()).bootstrapGeneration;
      lease = await dao.activate(lease.owner);
      auth.setSession(lease);

      final resumed = create((request) async {
        if (request.url.path == _catalogue) {
          expect(request.headers['Authorization'], isNull);
          expect(request.url.queryParametersAll['id']!.toSet(), {'1', '2'});
          return _json(200, {'data': []});
        }
        final cursor = request.url.queryParameters['cursor'];
        calls.add(cursor);
        if (cursor == 'stage/+?=%') {
          expect(request.url.query, contains('stage%2F%2B%3F%3D%25'));
          expect((await checkpoint()).bootstrapGeneration, initialGeneration);
          return _page('active', [_entry(2)]);
        }
        expect(cursor, 'active');
        expect(await dao.findEntry(lease.owner, '9'), isNull);
        expect((await checkpoint()).feedNeedsCatchUp, isTrue);
        expect(await dao.findEntry(lease.owner, '1'), isNotNull);
        return _page('settled', []);
      });
      await resumed.reconcileLibrary(lease);
      expect(calls, [null, 'stage/+?=%', 'stage/+?=%', 'active']);
      expect((await checkpoint()).feedCursor, 'settled');
      expect((await checkpoint()).feedNeedsCatchUp, isFalse);
      expect(await resumed.isLibraryIncomplete(), isFalse);
      expect(
        (await resumed.fetchCollections(
          lease,
        )).collections.single.list.seriesCount,
        0,
      );
      expect((await dao.findEntry(lease.owner, '1'))!.series, isNull);
      expect(
        (await resumed.watchEntryFromDb('1').first)!
            .series
            .isCatalogueReference,
        isTrue,
      );
    },
  );

  test(
    'ordered incremental writes handle same revisions, replacement IDs and membership',
    () async {
      await seed();
      final requests = <String>[];
      final service = create((request) {
        requests.add(request.url.path);
        if (request.url.path == _catalogue) {
          expect(request.url.queryParametersAll['id'], ['1', '2']);
          return _json(200, {
            'data': [
              {
                'id': 1,
                'state': 'active',
                'content_rating': 'safe',
                'title': 'Public title',
              },
            ],
          });
        }
        expect(request.url.queryParameters['cursor'], 'baseline');
        return _page('next', [
          _list(2, 'Removed'),
          _entry(1, lists: [2]),
          _list(3, 'Created'),
          _change('list', 'delete', {'id': 2}),
          _list(3, 'Renamed', private: false),
          _entry(
            1,
            recordId: 101,
            lists: [3, 999],
            fields: {'progress_volume': 2.25},
          ),
          _change('entry', 'delete', {'series_id': 1}),
          _entry(
            1,
            recordId: 102,
            lists: [3, 999],
            fields: {
              'state': 'paused',
              'progress_chapter': 5.75,
              'finish_date': '2025-01-14',
            },
          ),
          _entry(2, lists: [3]),
        ]);
      });
      await service.reconcileLibrary(lease);
      final row = (await dao.findEntry(lease.owner, '1'))!;
      expect(row.entry.id, '102');
      expect(row.entry.state, 'paused');
      expect(row.entry.progressChapter, 5.75);
      expect(row.entry.progressVolume, isNull);
      expect(row.entry.finishDate, '2025-01-14');
      expect(jsonDecode(row.entry.listIdsJson!), [3, 999]);
      final list = (await service.fetchCollections(lease)).collections.single;
      expect(list.list.name, 'Renamed');
      expect(list.list.isPrivate, isFalse);
      expect(list.list.seriesCount, 1);
      expect(list.members!.single.series.title, 'Public title');
      expect(await dao.existingSeriesIds(lease.owner, ['1', '2', '3']), {
        '1',
        '2',
      });
      expect(requests, [_feed, _catalogue]);
    },
  );

  test(
    'malformed records and failed transactions leave rows and cursor intact',
    () async {
      await seed();
      final service = create(
        (request) => _page('malformed', [
          _change('entry', 'delete', {'series_id': 1}),
          _change('entry', 'upsert', {'series_id': 2}),
        ]),
      );
      await expectLater(service.reconcileLibrary(lease), throwsFormatException);
      expect((await checkpoint()).feedCursor, 'baseline');
      expect(await dao.findEntry(lease.owner, '1'), isNotNull);
      final ready = await checkpoint();
      final valid = LibraryChangesPage.decode(
        _page('rollback', [
          _change('entry', 'delete', {'series_id': 1}),
        ]).body,
        ownerId: lease.owner.id,
      );
      await expectLater(
        dao.applyFeedPage(
          lease,
          ready,
          valid,
          beforeCommit: () {
            throw StateError('forced commit fence');
          },
        ),
        throwsStateError,
      );
      expect(await dao.findEntry(lease.owner, '1'), isNotNull);
      expect((await checkpoint()).feedCursor, 'baseline');
    },
  );

  test(
    'pagination limits preserve progress and no-progress continuations fail',
    () async {
      final service = create((request) {
        return _page('continued', [_entry(1)], more: true);
      }, maxPages: 1);
      await expectLater(
        service.reconcileLibrary(lease),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            'LIBRARY_PAGE_LIMIT',
          ),
        ),
      );
      expect((await checkpoint()).bootstrapCursor, 'continued');
      expect((await checkpoint()).feedCursor, isNull);
      expect(await service.isLibraryIncomplete(), isTrue);
      expect(await dao.findEntry(lease.owner, '1'), isNull);
      await expectLater(service.reconcileLibrary(lease), throwsFormatException);
      expect((await checkpoint()).bootstrapCursor, 'continued');
    },
  );

  test(
    'only exact documented invalid cursor starts bounded recovery',
    () async {
      await seed();
      final invalid = create((request) async {
        switch (request.url.queryParameters['cursor']) {
          case 'baseline':
            return _json(400, {
              'message': 'Invalid cursor: bootstrap again without one',
            });
          case null:
            expect(await dao.findEntry(lease.owner, '1'), isNotNull);
            return _page('new', []);
          case 'new':
            expect((await checkpoint()).feedNeedsCatchUp, isTrue);
            return _page('new', []);
        }
        throw StateError('Unexpected request');
      });
      await invalid.reconcileLibrary(lease);
      expect(await dao.findEntry(lease.owner, '1'), isNull);
      expect((await checkpoint()).feedCursor, 'new');
      final generation = (await checkpoint()).bootstrapGeneration;
      final other = create(
        (request) => _json(400, {'message': 'Validation failure'}),
      );
      await expectLater(
        other.reconcileLibrary(lease),
        throwsA(isA<ApiException>()),
      );
      expect((await checkpoint()).bootstrapGeneration, generation);
      expect((await checkpoint()).feedCursor, 'new');
    },
  );

  test(
    'manual, startup and recovery share one logical poll and cooldown',
    () async {
      await seed();
      final gate = Completer<void>();
      final admitted = Completer<void>();
      var requests = 0;
      final service = create((request) async {
        if (request.url.path == _catalogue) return _json(200, {'data': []});
        if (++requests == 1) {
          admitted.complete();
          await gate.future;
        }
        return _page('baseline', []);
      });
      final first = service.performInitialSyncIfNeeded();
      await admitted.future;
      final manual = service.reconcileLibrary(lease);
      final resumed = service.performInitialSyncIfNeeded();
      expect(requests, 1);
      gate.complete();
      await Future.wait([first, manual, resumed]);
      await service.performInitialSyncIfNeeded();
      expect(requests, 1);
      await service.reconcileLibrary(lease);
      expect(requests, 2);
      service.now = service.now.add(const Duration(seconds: 31));
      await service.performInitialSyncIfNeeded();
      expect(requests, 3);
    },
  );

  test(
    'backend recovery resumes the existing cursor and preserves offline tracking',
    () async {
      await seed();
      final health = BackendHealthService(
        client: MockClient((_) async => http.Response('', 200)),
      );
      getIt.registerSingleton(health, dispose: (health) => health.dispose());
      addTearDown(() => getIt.unregister<BackendHealthService>());
      var offline = true;
      final requests = <String?>[];
      final service = create((request) {
        if (request.url.path == _catalogue) return _json(200, {'data': []});
        requests.add(request.url.queryParameters['cursor']);
        if (offline) throw http.ClientException('synthetic offline');
        return _page('recovered', [
          _entry(1, fields: {'state': 'paused', 'progress_chapter': 5}),
          _entry(2),
        ]);
      });
      final before = await checkpoint();
      await expectLater(
        service.reconcileLibrary(lease),
        throwsA(isA<NetworkException>()),
      );
      expect(health.isDown, isTrue);
      expect(service.syncStatus.value.isServerDown, isTrue);
      expect(service.syncStatus.value.error, isNull);
      expect(await checkpoint(), before);
      expect((await service.watchEntriesFromDb().first).single.series.id, '1');

      final settled = Completer<void>();
      service.syncStatus.addListener(() {
        final status = service.syncStatus.value;
        if (!status.isSyncing && !status.isServerDown && !settled.isCompleted) {
          settled.complete();
        }
      });
      offline = false;
      await health.checkNow();
      await settled.future.timeout(const Duration(seconds: 10));
      expect(requests, ['baseline', 'baseline']);
      expect((await checkpoint()).feedCursor, 'recovered');
      expect((await dao.findEntry(lease.owner, '1'))!.entry.state, 'paused');
      expect(await dao.listEntries(lease.owner), hasLength(2));
    },
  );

  test(
    'revocation after SQLite insert rolls back snapshot activation',
    () async {
      final hold = _HoldOwnedInsert();
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(hold));
      dao = db.ownedLibraryDao;
      lease = await dao.activate(lease.owner);
      auth.setSession(lease);
      final service = create((request) {
        expect(request.url.queryParameters['cursor'], isNull);
        return _page('should-roll-back', [_entry(1)]);
      });
      final poll = service.reconcileLibrary(lease);
      try {
        await hold.inserted.future.timeout(const Duration(seconds: 10));
        auth.setPermission(false);
        final revoked = dao.invalidate(lease);
        hold.release.complete();
        await poll;
        await revoked;
      } finally {
        if (!hold.release.isCompleted) hold.release.complete();
      }
      expect(await dao.listEntries(lease.owner), isEmpty);
      final state = await checkpoint();
      expect(state.feedCursor, isNull);
      expect(state.bootstrapCursor, isNull);
      expect(state.initialized, isFalse);
      expect(state.active, isFalse);
    },
  );

  test(
    'auth recovery and Retry-After use one transport without mutation replay',
    () async {
      await seed();
      var feedRequests = 0;
      final service = create((request) {
        if (request.url.path == _catalogue) return _json(200, {'data': []});
        switch (++feedRequests) {
          case 1:
            expect(request.headers['Authorization'], 'Bearer fake-original');
            return _json(403, {'message': 'synthetic forbidden'});
          case 2:
            expect(request.headers['Authorization'], 'Bearer fake-recovered');
            return http.Response(
              'fake rate limit',
              429,
              headers: {'Retry-After': '2'},
            );
          default:
            return _page('baseline', []);
        }
      });
      await service.reconcileLibrary(lease);
      expect(auth.recoveries, 1);
      expect(feedRequests, 3);
      expect(delays, contains(const Duration(seconds: 2)));
      expect((await checkpoint()).feedCursor, 'baseline');
    },
  );

  test(
    'mutation invalidates durable staging before dispatch and fences a stale page',
    () async {
      await seed();
      final entered = Completer<void>();
      final obsolete = Completer<http.Response>();
      final previous = await dao.beginFeedBootstrap(lease, beforeCommit: () {});
      await dao.applyFeedPage(
        lease,
        previous,
        LibraryChangesPage.decode(
          _page('staged-old', [_entry(9)], more: true).body,
          ownerId: lease.owner.id,
        ),
        beforeCommit: () {},
      );
      final requests = <String?>[];
      var writes = 0;
      final service = create((request) async {
        if (request.url.path == _catalogue) return _json(200, {'data': []});
        if (request.method == 'PUT') {
          writes++;
          expect((await checkpoint()).bootstrapCursor, isNull);
          expect(
            (await checkpoint()).bootstrapGeneration,
            previous.bootstrapGeneration + 1,
          );
          expect(await db.select(db.libraryBootstrapRecords).get(), isEmpty);
          return _json(200, {});
        }
        final cursor = request.url.queryParameters['cursor'];
        requests.add(cursor);
        if (cursor == 'staged-old') {
          entered.complete();
          return obsolete.future;
        }
        if (cursor == null) {
          return _page('rebuilt', [
            _entry(1, fields: {'state': 'paused'}),
          ]);
        }
        return _page('rebuilt', []);
      });
      final running = service.reconcileLibrary(lease);
      await entered.future;
      await service.updateLibraryEntryState('1', 'paused');
      obsolete.complete(
        _page('obsolete', [
          _entry(1, fields: {'state': 'reading'}),
        ]),
      );
      await running;
      expect(writes, 1);
      expect(requests, ['staged-old', null, 'rebuilt']);
      expect((await dao.findEntry(lease.owner, '1'))!.entry.state, 'paused');
      expect(await dao.findEntry(lease.owner, '9'), isNull);
      expect((await checkpoint()).feedCursor, 'rebuilt');
    },
  );

  test(
    'same-lease permission loss fences the abandoned page and cleanup',
    () async {
      await seed();
      final entered = Completer<void>();
      final obsolete = Completer<http.Response>();
      var requests = 0;
      final service = create((request) async {
        if (request.url.path == _catalogue) return _json(200, {'data': []});
        if (++requests == 1) {
          entered.complete();
          return obsolete.future;
        }
        return _page('current', [
          _entry(1, fields: {'state': 'completed'}),
        ]);
      });
      final running = service.reconcileLibrary(lease);
      await entered.future;
      auth.setPermission(false);
      auth.setPermission(true);
      await service.reconcileLibrary(lease);
      obsolete.complete(
        _page('old', [
          _change('entry', 'delete', {'series_id': 1}),
        ]),
      );
      await running;
      await Future<void>.delayed(Duration.zero);
      expect(requests, 2);
      expect((await checkpoint()).feedCursor, 'current');
      expect((await dao.findEntry(lease.owner, '1'))!.entry.state, 'completed');
    },
  );
  for (final staging in [false, true]) {
    for (final newId in [false, true]) {
      test(
        'full replacement clears omitted fields (staging: $staging, new ID: $newId)',
        () async {
          final old = _entry(
            1,
            lists: [4],
            fields: {
              'state': 'paused',
              'note': 'old note',
              'rating': 90,
              'progress_chapter': 22,
              'start_date': '2025-02-01',
              'priority': 20,
              'is_private': true,
            },
          );
          final replacement = _entry(
            1,
            recordId: newId ? 101 : 100,
            fields: {'note': null, 'progress_volume': 2.25},
          );
          final previous = await dao.beginFeedBootstrap(
            lease,
            beforeCommit: () {},
          );
          await dao.applyFeedPage(
            lease,
            previous,
            LibraryChangesPage.decode(
              _page('old-page', [old], more: staging).body,
              ownerId: lease.owner.id,
            ),
            beforeCommit: () {},
          );
          final before = await checkpoint();
          await dao.applyFeedPage(
            lease,
            before,
            LibraryChangesPage.decode(
              _page('replacement', [replacement]).body,
              ownerId: lease.owner.id,
            ),
            beforeCommit: () {},
          );
          final entry = (await dao.findEntry(lease.owner, '1'))!.entry;
          expect(entry.id, newId ? '101' : '100');
          expect(entry.state, isEmpty);
          expect(entry.note, isNull);
          expect(entry.rating, isNull);
          expect(entry.progressChapter, isNull);
          expect(entry.startDate, isNull);
          expect(entry.priority, isNull);
          expect(entry.isPrivate, isNull);
          expect(entry.progressVolume, 2.25);
          expect(entry.listIdsJson, '[]');
          expect((await checkpoint()).feedCursor, 'replacement');
        },
      );
    }
  }

  test(
    'malformed limits reject the whole response before any update',
    () async {
      await seed();
      final before = await checkpoint();
      for (final limit in [null, '250', 0, -1, 1.25, 1001]) {
        final service = create(
          (request) => _page('invalid', [
            _change('entry', 'delete', {'series_id': 1}),
          ], limit: limit),
        );
        await expectLater(
          service.reconcileLibrary(lease),
          throwsFormatException,
        );
        expect(await checkpoint(), before);
        expect(await dao.findEntry(lease.owner, '1'), isNotNull);
      }
      for (final limit in [1, 250.0, 1000]) {
        expect(
          LibraryChangesPage.decode(
            _page('valid', [], limit: limit).body,
            ownerId: lease.owner.id,
          ).changes,
          isEmpty,
        );
      }
    },
  );

  test(
    'known envelope enforces published ID and revision bounds atomically',
    () async {
      await seed();
      final before = await checkpoint();
      final delete = _change('entry', 'delete', {'series_id': 1});
      for (final malformed in [
        for (final revision in [-1, 1.25, '1', 9007199254740992])
          {...delete, 'revision': revision},
        for (final id in [0, -1, 1.25, '1', 2147483648])
          _change('list', 'delete', {'id': id}),
      ]) {
        final service = create((_) => _page('invalid', [delete, malformed]));
        await expectLater(
          service.reconcileLibrary(lease),
          throwsFormatException,
        );
        expect(await checkpoint(), before);
        expect(await dao.findEntry(lease.owner, '1'), isNotNull);
      }
      final service = create(
        (_) => _page('bounds', [
          {...delete, 'revision': 0.0},
          {..._list(2147483647, 'Upper bound'), 'revision': 9007199254740991},
        ]),
      );
      await service.reconcileLibrary(lease);
      expect(await dao.findEntry(lease.owner, '1'), isNull);
      expect((await dao.readFeedLists(lease.owner)).single.id, 2147483647);
      expect((await checkpoint()).feedCursor, 'bounds');
    },
  );

  test(
    'a SQLite failure rolls back preceding replacement and the checkpoint',
    () async {
      await seed();
      final before = await checkpoint();
      await db.customStatement(
        "CREATE TRIGGER fail_replacement BEFORE INSERT ON owned_library_entries "
        "WHEN NEW.series_id = '2' BEGIN SELECT RAISE(ABORT, 'synthetic failure'); END",
      );
      final service = create(
        (request) => _page('uncommitted', [
          _entry(1, recordId: 101, fields: {'state': 'completed'}),
          _entry(2),
        ]),
      );
      await expectLater(service.reconcileLibrary(lease), throwsException);
      expect((await dao.findEntry(lease.owner, '1'))!.entry.id, '100');
      expect(await dao.findEntry(lease.owner, '2'), isNull);
      expect(await checkpoint(), before);
    },
  );

  test(
    'catalogue updates ratings and artwork safely and retries omitted IDs',
    () async {
      await db
          .into(db.seriesTable)
          .insert(
            SeriesTableCompanion.insert(
              id: '1',
              title: 'Old safe title',
              coverUrl: 'old-safe-cover',
              description: 'Keep richer cached description',
            ),
          );
      await db
          .into(db.seriesTable)
          .insert(
            SeriesTableCompanion.insert(
              id: '2',
              title: '',
              coverUrl: '',
              description: '',
            ),
          );
      await db.customStatement(
        "UPDATE series_table SET content_rating = 'safe', state = "
        "CASE WHEN id = '2' THEN 'deleted' ELSE 'active' END, "
        "last_updated = CASE WHEN id = '2' THEN '2026-01-01T00:00:00Z' END",
      );
      var round = 0;
      final service = create((request) {
        if (request.url.path == _feed) {
          if (request.url.queryParameters['cursor'] != null) {
            return _page('ready', []);
          }
          return _page('ready', [_entry(1), _entry(2)]);
        }
        expect(request.url.queryParametersAll['id'], ['1', '2']);
        return _json(200, {
          'data': [
            {
              'id': 1,
              'state': 'active',
              'content_rating': 'erotica',
              'titles': [
                {'title': 'Current restricted title', 'language': 'en'},
              ],
              'tags': [
                {'name': 'Drama', 'is_genre': true},
              ],
              'relationships': [
                {'to_series_id': 2, 'relation_type': 'sequel'},
              ],
            },
            if (++round == 2)
              {
                'id': 2,
                'state': 'active',
                'content_rating': 'safe',
                'last_updated_at': '2026-01-02T00:00:00Z',
                'titles': [
                  {'title': 'Recovered active title', 'language': 'en'},
                ],
                'cover': {'raw': 'https://example.test/current.jpg'},
              },
          ],
        });
      });
      await service.reconcileLibrary(lease);
      final first = (await service.watchEntryFromDb('1').first)!;
      expect(first.series.contentRating, 'erotica');
      expect(first.series.title, 'Current restricted title');
      expect(first.series.coverUrl, isEmpty);
      expect(first.series.description, 'Keep richer cached description');
      expect(first.series.genres, ['Drama']);
      expect(
        LibraryFilterHelper(
          allEntries: [first],
          query: '',
          contentPreferences: ['safe'],
        ).getFilteredAndSorted(),
        isEmpty,
      );
      expect(
        (await service.watchEntryFromDb('2').first)!
            .series
            .isCatalogueReference,
        isTrue,
      );
      expect(await service.existingSeriesIds(lease, ['1', '2']), {'1', '2'});
      service.now = service.now.add(const Duration(days: 8));
      await service.reconcileLibrary(lease);
      final recovered = (await service.watchEntryFromDb('2').first)!.series;
      expect(recovered.isCatalogueReference, isFalse);
      expect(recovered.state, 'active');
      expect(recovered.title, 'Recovered active title');
      expect(recovered.coverUrl, 'https://example.test/current.jpg');
      expect(round, 2);
    },
  );

  test(
    'large bootstrap keeps every row and caps optional catalogue requests',
    () async {
      var feedPages = 0;
      var batches = 0;
      final requested = <String>{};
      final service = create((request) {
        if (request.url.path == _catalogue) {
          batches++;
          final ids = request.url.queryParametersAll['id']!;
          expect(ids, hasLength(50));
          for (final id in ids) {
            expect(requested.add(id), isTrue);
          }
          return _json(200, {'data': []});
        }
        final incoming = request.url.queryParameters['cursor'];
        expect(request.url.queryParameters.containsKey('limit'), isFalse);
        if (++feedPages == 9) return _page('page-8', []);
        expect(incoming, feedPages == 1 ? null : 'page-${feedPages - 1}');
        return _page('page-$feedPages', [
          if (feedPages == 1) _list(1, 'First-page list'),
          for (var id = (feedPages - 1) * 250 + 1; id <= feedPages * 250; id++)
            _entry(id, lists: id == 1 ? [1] : const []),
        ], more: feedPages != 8);
      });
      await service.reconcileLibrary(lease);
      expect(await dao.listEntries(lease.owner), hasLength(2000));
      expect((await dao.readFeedLists(lease.owner)).single.id, 1);
      expect((feedPages, batches, requested.length), (9, 10, 500));
      expect((await checkpoint()).feedCursor, 'page-8');
      expect(await service.isLibraryIncomplete(), isFalse);
    },
  );

  test(
    'account A/B/A switches reject late rows and keep both checkpoints owner-scoped',
    () async {
      await seed();
      final oldA = lease;
      final arrived = Completer<void>();
      final latePage = Completer<http.Response>();
      var feedRequests = 0;
      final service = create((request) {
        if (request.url.path == _catalogue) return _json(200, {'data': []});
        switch (++feedRequests) {
          case 1:
            arrived.complete();
            return latePage.future;
          case 2:
            expect(request.url.queryParameters['cursor'], isNull);
            return _page('b-ready', [_entry(2, owner: 'synthetic-b')]);
          case 3:
            expect(request.url.queryParameters['cursor'], 'b-ready');
            return _page('b-ready', []);
          default:
            expect(request.url.queryParameters['cursor'], 'baseline');
            return _page('a-reconnected', [
              _entry(1, fields: {'state': 'paused'}),
            ]);
        }
      });
      final old = service.reconcileLibrary(oldA);
      await arrived.future;
      final b = await dao.activate(
        VerifiedLibraryOwner.fromVerifiedAccountId('synthetic-b'),
      );
      auth.setSession(b);
      await service.reconcileLibrary(b);
      lease = await dao.activate(oldA.owner);
      auth.setSession(lease);
      await service.reconcileLibrary(lease);
      latePage.complete(
        _page('stale-a', [
          _change('entry', 'delete', {'series_id': 1}),
        ]),
      );
      await old;
      expect(lease.generation, greaterThan(oldA.generation));
      expect((await checkpoint()).feedCursor, 'a-reconnected');
      expect((await dao.readState(b.owner))!.feedCursor, 'b-ready');
      expect((await dao.findEntry(lease.owner, '1'))!.entry.state, 'paused');
      expect(await dao.findEntry(lease.owner, '2'), isNull);
      expect(await dao.findEntry(b.owner, '1'), isNull);
      expect(await dao.findEntry(b.owner, '2'), isNotNull);
    },
  );

  test(
    'batch unavailability never erases a tracked ID or replaces richer cache',
    () async {
      await db
          .into(db.seriesTable)
          .insert(
            SeriesTableCompanion.insert(
              id: '1',
              title: 'Rich cached title',
              coverUrl: 'cached-cover',
              description: 'Rich cached description',
            ),
          );
      var failBatch = true;
      var feedRequests = 0;
      final service = create((request) {
        if (request.url.path == _catalogue) {
          if (failBatch) return _json(503, {'message': 'synthetic outage'});
          return _json(200, {
            'data': [
              {
                'id': 1,
                'state': 'active',
                'content_rating': 'safe',
                'title': 'Lean title',
                'last_updated_at': '2026-01-02T00:00:00Z',
              },
            ],
          });
        }
        final cursor = 'next-${++feedRequests}';
        return _page(cursor, [
          _list(10, 'Finished reading'),
          _entry(1, lists: [10]),
          _entry(2, lists: [10]),
        ]);
      });
      await service.reconcileLibrary(lease);
      final pending = (await service.fetchCollections(
        lease,
      )).collections.single;
      expect(pending.list.seriesCount, isNull);
      expect(pending.members, isNull);
      expect((await checkpoint()).feedCursor, 'next-2');

      failBatch = false;
      await service.reconcileLibrary(lease);
      final loaded = (await service.fetchCollections(lease)).collections.single;
      expect(loaded.list.seriesCount, 1);
      expect(loaded.members!.single.series.title, 'Lean title');
      expect(
        loaded.members!.single.series.description,
        'Rich cached description',
      );
      expect(await service.existingSeriesIds(lease, ['1', '2', '3']), {
        '1',
        '2',
      });
      expect(
        (await service.watchEntryFromDb('2').first)!
            .series
            .isCatalogueReference,
        isTrue,
      );
      expect(await StatisticsService(db, auth).getTotalSeries(), 2);
    },
  );

  test(
    'profile history uses the activated owner feed and server calendar ordering',
    () async {
      await SettingsManager().init();
      final service = create((request) {
        if (request.url.path == _catalogue) {
          return _json(200, {
            'data': [
              for (final raw in request.url.queryParametersAll['id']!)
                {
                  'id': int.parse(raw),
                  'state': 'active',
                  'content_rating': 'safe',
                  'title': 'Series $raw',
                },
            ],
          });
        }
        final previous = request.url.queryParameters['cursor'];
        if (previous != null) return _page(previous, []);
        return _page('profile-cache', [
          _entry(
            1,
            fields: {
              'state': 'reading',
              'progress_chapter': 7.25,
              'created_at': '2026-01-02T04:30:00+08:00',
            },
          ),
          _entry(
            2,
            fields: {
              'state': 'reading',
              'progress_chapter': 3.5,
              'created_at': '2026-01-01T23:00:00Z',
            },
          ),
        ]);
      });
      await service.reconcileLibrary(lease);
      final recent = SnapshotService(auth: auth, database: db);
      final newest = await recent.fetchSnapshot(
        sortBy: 'created_at_desc',
        limit: 1,
      );
      final next = await recent.fetchSnapshot(
        sortBy: 'created_at_desc',
        limit: 1,
        page: 2,
      );
      expect(newest.single.series.id, '2');
      expect(next.single.series.id, '1');
      expect(await StatisticsService(db, auth).getChaptersRead(), 10.75);
      auth.setPermission(false);
      expect(await recent.fetchSnapshot(sortBy: 'created_at_desc'), isEmpty);
    },
  );

  test(
    'a second authorized page uses the recovered token for either pagination mode',
    () async {
      await seed();
      final headers = <String?>[];
      final cursors = <String?>[];
      final service = create((request) {
        if (request.url.path == _catalogue) return _json(200, {'data': []});
        headers.add(request.headers['Authorization']);
        cursors.add(request.url.queryParameters['cursor']);
        return switch (headers.length) {
          1 => _json(401, {'message': 'synthetic invalid token'}),
          2 => _page('new-page', [], more: true),
          _ => _page('new-page', []),
        };
      });
      await service.reconcileLibrary(lease);
      expect(headers, [
        'Bearer fake-original',
        'Bearer fake-recovered',
        'Bearer fake-recovered',
      ]);
      expect(cursors, ['baseline', 'baseline', 'new-page']);
      expect((await checkpoint()).feedCursor, 'new-page');
    },
  );

  test(
    'an uncertain write cannot revive a staged snapshot after reopening storage',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'eirenyu-feed-test-',
      );
      final file = File(path.join(folder.path, 'library.sqlite'));
      addTearDown(() async {
        await db.close();
        await file.delete();
        await folder.delete();
      });
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase(file));
      dao = db.ownedLibraryDao;
      lease = await dao.activate(lease.owner);
      auth.setSession(lease);
      await seed();
      final stage = await dao.beginFeedBootstrap(lease, beforeCommit: () {});
      await dao.applyFeedPage(
        lease,
        stage,
        LibraryChangesPage.decode(
          _page('stale-snapshot', [_entry(9)], more: true).body,
          ownerId: lease.owner.id,
        ),
        beforeCommit: () {},
      );
      var writes = 0;
      final service = create((request) {
        expect(request.method, 'PUT');
        writes++;
        return _json(503, {'message': 'uncertain'});
      });
      await expectLater(
        service.updateLibraryEntryState('1', 'paused'),
        throwsA(isA<ApiException>()),
      );
      service.cancelSync();
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase(file));
      dao = db.ownedLibraryDao;
      lease = await dao.activate(lease.owner);
      auth.setSession(lease);
      expect((await checkpoint()).bootstrapPending, isTrue);
      expect((await checkpoint()).bootstrapCursor, isNull);
      expect(await db.select(db.libraryBootstrapRecords).get(), isEmpty);
      expect(await dao.findEntry(lease.owner, '1'), isNotNull);
      final settled = create((request) {
        expect(request.method, 'GET');
        if (request.url.path == _catalogue) return _json(200, {'data': []});
        final previous = request.url.queryParameters['cursor'];
        return previous == null
            ? _page('fresh', [
                _entry(1, fields: {'state': 'paused'}),
              ])
            : _page('fresh', []);
      });
      await settled.reconcileLibrary(lease);
      expect(writes, 1);
      expect((await dao.findEntry(lease.owner, '1'))!.entry.state, 'paused');
      expect(await dao.findEntry(lease.owner, '9'), isNull);
    },
  );
}
