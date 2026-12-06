import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/features/browse/services/mix_service.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/features/home/controllers/surprise_pick_controller.dart';
import 'package:mangabaka_app/features/home/services/discovery_taste.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/home/widgets/surprise_me.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/models/mb_profile.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/models/series_link.dart';
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The platform interface is needed to simulate storage failures.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../support/library_identity.dart';
import '../../support/review_capture.dart';

class _Auth extends ChangeNotifier implements ProfileAuthService {
  @override
  LibraryCacheLease? libraryLease;
  @override
  int sessionGeneration = 0;
  @override
  int get libraryAuthorizationGeneration => sessionGeneration;
  @override
  bool get isLoggedIn => libraryLease != null;
  @override
  bool get canReadLibrary => isLoggedIn;
  @override
  bool get canWriteLibrary => isLoggedIn;
  @override
  MbProfile? get cachedProfile => libraryLease == null
      ? null
      : MbProfile(id: libraryLease!.owner.id, role: 'user', scopes: const []);
  @override
  Future<String> getValidAccessToken() async => 'fixture-token';
  void bind(LibraryCacheLease? lease) {
    libraryLease = lease;
    sessionGeneration++;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Library extends Fake implements LibraryService {
  _Library(this.fixtureAuth);
  final _Auth fixtureAuth;
  OwnedLibraryDao? ownedFixture;
  @override
  OwnedLibraryDao get owned => ownedFixture!;

  final ownedIds = <String>{};
  final probes = <String>[];
  final drafts = <LibraryEntryDraft>[];
  LibrarySaveOutcome outcome = LibrarySaveOutcome.saved;
  @override
  LibraryCacheLease? get currentLease => fixtureAuth.libraryLease;
  @override
  Stream<LibraryEntry?> watchEntryFromDb(String seriesId) =>
      const Stream.empty();
  @override
  Stream<LibraryCardSnapshot?> watchCardEntryFromDb(String seriesId) =>
      const Stream.empty();
  @override
  Future<Set<String>> existingSeriesIds(
    LibraryCacheLease lease,
    Iterable<String> ids,
  ) async => ownedIds.intersection(ids.toSet());
  @override
  Future<bool> confirmLibraryEntryExists(
    LibraryCacheLease lease,
    String id,
  ) async {
    probes.add(id);
    return ownedIds.contains(id);
  }

  @override
  Future<LibrarySaveResult> createCompleteLibraryEntry(
    LibraryEntryDraft draft,
  ) async {
    drafts.add(draft);
    return LibrarySaveResult(outcome);
  }
}

const _cover = 'https://cdn.mangabaka.dev/manga/fixture-cover.jpg';

class _DetailService extends SeriesService {
  @override
  Future<Series> fetchSeries(String id, {bool refresh = false}) async =>
      Series.fromSimilarJson(
        _catalogue(id)
          ..['cover'] = {
            'raw': 'assets/branding/eirenyu/runtime/symbol_512.png',
          },
      );

  @override
  Future<List<SeriesLink>> fetchSeriesLinks(
    String id, {
    bool refresh = false,
  }) async => [];
}

class _DetailMetadata extends Fake implements SeriesSearchService {
  @override
  Future<List<Map<String, dynamic>>> getGenres() async => [];
  @override
  Future<List<Map<String, dynamic>>> getTags() async => [];
}

class _TicketRandom extends Fake implements Random {
  _TicketRandom(this.ticket);
  final int ticket;
  final bounds = <int>[];
  @override
  int nextInt(int max) {
    bounds.add(max);
    return ticket;
  }
}

http.Response _response(Object body) => http.Response(jsonEncode(body), 200);

Map<String, Object?> _catalogue(String id) => {
  'id': int.parse(id),
  'state': 'active',
  'title': 'Title $id',
  'type': 'manga',
  'status': 'completed',
  'content_rating': 'safe',
  'rating': 78.5,
  'cover': {'x250': _cover},
};

http.Response _recommendations(
  List<int> ids, {
  bool cold = false,
  int page = 1,
  String? next,
}) => _response({
  'status': 200,
  'results': [
    for (final id in ids)
      {
        'id': id,
        'score': 0.99,
        'reason': {
          'reason_type': 'similar_to',
          'top_tags': [
            {'id': 1, 'name': 'Time Loop', 'weight': 'core'},
          ],
          'suppressed_tags': [
            {'id': 2, 'name': 'Amnesia', 'weight': null},
          ],
          'reason_seeds': [
            {'id': 90, 'state': 'dropped'},
          ],
        },
      },
  ],
  'pagination': {'count': ids.length, 'page': page, 'limit': 24, 'next': next},
  'cold_start': cold,
  'profile_stale': false,
});

class _RecentStore extends InMemorySharedPreferencesStore {
  _RecentStore(super.data) : super.withData();

  Future<bool> Function()? intercept;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key.startsWith('flutter.surprise.recent.') && intercept != null) {
      final operation = intercept!;
      intercept = null;
      if (!await operation()) return false;
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  var currentCandidate = 1;
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Auth auth;
  late _Library library;
  late LibraryCacheLease other;

  setUpAll(() async {
    await prepareWidgetLibraryIdentity();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    other = await db.ownedLibraryDao.activate(
      VerifiedLibraryOwner.fromVerifiedAccountId('another-account'),
    );
    await db.close();
    SharedPreferences.setMockInitialValues({});
    await LocalizationService().init();
    await loadReviewFonts();
  });

  setUp(() async {
    await resetServiceLocator();
    SharedPreferences.setMockInitialValues({});
    SettingsManager.resetForTesting();
    auth = _Auth();
    library = _Library(auth);
    getIt.registerSingleton<ProfileAuthService>(auth);
    getIt.registerSingleton<LibraryService>(library);
  });

  tearDown(() async {
    await resetServiceLocator();
    auth.dispose();
  });

  HomeService serviceWith(
    FutureOr<http.Response> Function(http.Request) request, {
    http.Response? Function(List<String>)? batchOverride,
    bool publicCatalogue = false,
  }) {
    final home = HomeService(
      auth: auth,
      client: MockClient((req) async {
        if (req.url.path.endsWith('/series/batch')) {
          final ids = req.url.queryParametersAll['id']!;
          return batchOverride?.call(ids) ??
              _response({'status': 200, 'data': ids.map(_catalogue).toList()});
        }
        if (auth.isLoggedIn &&
            !publicCatalogue &&
            req.url.queryParameters['sort_by'] == 'random') {
          return _response({
            'status': 200,
            'pagination': {'page': 1, 'limit': 24, 'next': null},
            'data': [],
          });
        }
        return request(req);
      }),
    );
    addTearDown(home.dispose);
    return home;
  }

  for (final mode in [
    'unavailable',
    'policy',
    'unresolved',
    'continue',
    'duplicate',
    'budget',
    'invalid continuation',
    'malformed',
    'empty',
  ]) {
    test('Surprise eligibility distinguishes $mode', () async {
      auth.bind(testLibraryLease);
      await SettingsManager().setContentPreferences(['safe']);
      final pages = <int>[];
      final detailReads = <String>[];
      final home = serviceWith(
        (request) {
          if (request.url.path.endsWith('/series/1')) {
            detailReads.add('1');
            return _response({
              'status': 200,
              'data': {
                'id': 1,
                'state': mode == 'unavailable' ? 'merged' : 'active',
              },
            });
          }
          final page = int.parse(request.url.queryParameters['page']!);
          pages.add(page);
          return switch (mode) {
            'continue' when page == 1 => _recommendations([1], next: '?page=2'),
            'continue' => _recommendations([2], page: 2, next: '?page=3'),
            'budget' => _recommendations(
              [1],
              page: page,
              next: '?page=${page + 1}',
            ),
            'invalid continuation' => _recommendations(
              [2],
              cold: true,
              next: '?page=3',
            ),
            'malformed' => _recommendations([0]),
            'empty' => _recommendations([]),
            'duplicate' => _recommendations([2, 2]),
            _ => _recommendations([1, 2]),
          };
        },
        batchOverride: (ids) => _response({
          'status': 200,
          'data': [
            for (final id in ids)
              if (id != '1' || ['policy', 'continue', 'budget'].contains(mode))
                {
                  ..._catalogue(id),
                  if (id == '1') 'content_rating': 'suggestive',
                },
          ],
        }),
      );
      final picker = SurprisePickController(
        home: home,
        auth: auth,
        library: library,
        history: SurpriseHistory(),
        random: Random(2),
        explorationChance: 0,
      );
      addTearDown(picker.dispose);
      await picker.roll();
      final expected = switch (mode) {
        'malformed' ||
        'unresolved' ||
        'invalid continuation' => SurpriseStatus.failed,
        'budget' => SurpriseStatus.exhausted,
        'empty' => SurpriseStatus.exhausted,
        _ => SurpriseStatus.ready,
      };
      expect(picker.status, expected);
      expect(
        picker.pick?.series.id,
        expected == SurpriseStatus.ready ? '2' : null,
      );
      expect(pages, ['continue', 'budget'].contains(mode) ? [1, 2] : [1]);
      expect(
        detailReads,
        ['unavailable', 'unresolved'].contains(mode) ? ['1'] : isEmpty,
      );
      expect(
        library.probes,
        expected == SurpriseStatus.ready ? ['2'] : isEmpty,
      );
    });
  }

  test(
    'authenticated exploration traverses real pages with one seed',
    () async {
      auth.bind(testLibraryLease);
      await SettingsManager().setContentPreferences([
        'safe',
        'suggestive',
        'erotica',
        'pornographic',
      ]);
      final randomRequests = <Uri>[];
      final home = serviceWith((request) {
        randomRequests.add(request.url);
        final page = int.parse(request.url.queryParameters['page']!);
        return _response({
          'status': 200,
          'pagination': {
            'page': page,
            'limit': 24,
            'next': page == 1 ? '?page=2' : null,
          },
          'data': [
            if (page == 1) {..._catalogue('1'), 'content_rating': 'safe'},
            if (page == 2)
              {..._catalogue('2'), 'content_rating': 'pornographic'},
          ],
        });
      }, publicCatalogue: true);
      library.ownedIds.add('1');
      final picker = SurprisePickController(
        home: home,
        auth: auth,
        library: library,
        history: SurpriseHistory(),
        explorationChance: 1,
        random: Random(17),
      );
      addTearDown(picker.dispose);
      picker.setFilters(format: null, includeAdult: true);
      await picker.roll();
      expect(picker.pick?.series.id, '2');
      expect(picker.pick?.source, SurpriseSource.exploration);
      expect(picker.pick?.reason, isNull);
      expect(randomRequests.map((uri) => uri.queryParameters['page']), [
        '1',
        '2',
      ]);
      expect(
        randomRequests.map((uri) => uri.queryParameters['random_seed']).toSet(),
        hasLength(1),
      );
      expect(
        randomRequests.first.queryParametersAll['content_rating'],
        unorderedEquals(['safe', 'suggestive', 'erotica', 'pornographic']),
      );
    },
  );

  test(
    'confirmed add and dismissal feedback stays within the picker session',
    () async {
      auth.bind(testLibraryLease);
      var id = 1;
      final home = serviceWith(
        (_) => _recommendations([id]),
        batchOverride: (ids) => _response({
          'status': 200,
          'data': [
            for (final value in ids)
              {
                ..._catalogue(value),
                'genres': ['Mystery'],
              },
          ],
        }),
      );
      final prefs = await SharedPreferences.getInstance();
      final key = 'surprise.feedback.${testLibraryLease.owner.id}';
      SurprisePickController start(Random random) => SurprisePickController(
        home: home,
        auth: auth,
        library: library,
        history: SurpriseHistory(),
        explorationChance: 0,
        random: random,
      );
      final first = start(_TicketRandom(0));
      addTearDown(first.dispose);
      await first.roll();
      expect(first.pick?.series.genres, ['Mystery']);
      library.outcome = LibrarySaveOutcome.uncertain;
      await first.quickAdd();
      expect(prefs.getStringList(key), isNull);

      id = 2;
      await first.roll(dismiss: true);
      expect(prefs.getStringList(key), isNull);
      expect(
        prefs.getStringList('surprise.dismissed.${testLibraryLease.owner.id}'),
        isNull,
      );
      library.outcome = LibrarySaveOutcome.saved;
      await first.quickAdd();
      expect(prefs.getStringList(key), isNull);

      id = 3;
      await first.roll();
      await first.quickAdd();
      id = 4;
      final local = _TicketRandom(0);
      final reopened = start(local);
      addTearDown(reopened.dispose);
      await reopened.roll();
      expect(local.bounds, [2]);
      auth.bind(other);
      id = 5;
      final replacement = _TicketRandom(0);
      final otherPicker = start(replacement);
      addTearDown(otherPicker.dispose);
      await otherPicker.roll();
      expect(replacement.bounds, [2]);
    },
  );

  test(
    'ranked tickets favor the strongest eligible rows and keep the tail selectable',
    () async {
      auth.bind(testLibraryLease);
      library.ownedIds.add('1');
      final home = serviceWith((_) => _recommendations([1, 2, 3, 4]));
      for (final (ticket, id) in [
        (0, '2'),
        (5, '2'),
        (6, '3'),
        (10, '3'),
        (11, '4'),
        (14, '4'),
      ]) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(
          'surprise.recent.account.${testLibraryLease.owner.id}',
        );
        final random = _TicketRandom(ticket);
        final picker = SurprisePickController(
          home: home,
          auth: auth,
          library: library,
          history: SurpriseHistory(),
          random: random,
          explorationChance: 0,
        );
        await picker.roll();
        expect(random.bounds, [15]);
        expect(picker.pick?.series.id, id);
        picker.dispose();
      }
      expect(library.probes, ['2', '2', '3', '3', '4', '4']);
    },
  );

  testWidgets(
    'Surprise result is fully visible on its first reduced-motion frame',
    (tester) async {
      auth.bind(testLibraryLease);
      final home = serviceWith((_) => _recommendations([2]));
      await fixturePortraitArtwork(tester, [_cover], [94]);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            showTooltips: true,
            palette: EirenYuPalette.dark,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(
            body: SurpriseMeViewport(service: home, child: const SizedBox()),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('home-surprise-me')));
      await tester.pump();
      await tester.pump();
      final entrance = find.byType(MbEntrance);
      expect(entrance, findsOneWidget);
      expect(
        tester
            .widget<Opacity>(
              find
                  .descendant(of: entrance, matching: find.byType(Opacity))
                  .first,
            )
            .opacity,
        1,
      );
      expect(find.text('Title 2').hitTestable(), findsOneWidget);
    },
  );

  test(
    'picks with real reasons, verifies ownership and isolates dismissals',
    () async {
      auth.bind(testLibraryLease);
      library.ownedIds.add('1');
      final requests = <Uri>[];
      final home = serviceWith((req) {
        requests.add(req.url);
        expect(req.headers['authorization'], 'Bearer fixture-token');
        return _recommendations([1, 2, if (requests.length > 1) 3]);
      });
      final picker = SurprisePickController(
        home: home,
        auth: auth,
        library: library,
        history: SurpriseHistory(),
        random: Random(2),
        explorationChance: 0,
      );
      addTearDown(picker.dispose);
      await picker.roll();
      expect(picker.pick?.series.id, '2');
      expect(picker.pick?.series.rating, '78.5');
      expect(picker.pick?.reason?.topTags.single.name, 'Time Loop');
      expect(picker.pick?.reason?.suppressedTags.single.name, 'Amnesia');
      expect(picker.pick?.seedTitles, ['Title 90']);
      expect(library.probes, ['2']);
      library.outcome = LibrarySaveOutcome.uncertain;
      await picker.quickAdd();
      await picker.quickAdd();
      expect(picker.addStatus, SurpriseAddStatus.uncertain);
      expect(library.drafts.single.lease, testLibraryLease);
      expect(library.drafts.single.toJson(), {'state': 'plan_to_read'});
      await picker.roll(dismiss: true);
      expect(requests.last.queryParametersAll['exclude_ids'], ['2']);
      expect(picker.pick?.series.id, '3');
      expect(picker.dismissalSaved, isFalse);
      expect(picker.canAdd, isTrue);
      expect(picker.addStatus, SurpriseAddStatus.idle);
      auth.bind(other);
      expect(picker.pick, isNull);
      await picker.roll();
      expect(requests.last.queryParametersAll['exclude_ids'], isNull);
      auth.bind(testLibraryLease);
      await picker.roll();
      expect(requests.last.queryParametersAll['exclude_ids'], ['3', '2']);
    },
  );

  for (final (seed, hybrid, equalSupply) in [
    for (final seed in [19, 41, 73]) (seed, false, false),
    for (final seed in [19, 41, 73]) (seed, true, false),
    (19, false, true),
    (19, true, true),
  ]) {
    test(
      'prepared discovery benchmark: 100 rolls, seed $seed, Mix $hybrid, equal supply $equalSupply',
      () async {
        auth.bind(testLibraryLease);
        library.ownedIds.addAll(['1', '25']);
        await SettingsManager().setContentPreferences([
          'safe',
          'suggestive',
          'erotica',
          'pornographic',
        ]);
        final ratings = ['safe', 'suggestive', 'erotica', 'pornographic'];
        final candidates = <String, Map<String, dynamic>>{
          for (var i = 1; i <= 48; i++)
            '$i': {
              ..._catalogue('$i'),
              'content_rating': ratings[(i - 1) % 4],
              'authors': ['Author ${i % 12}'],
              'genres': ['Theme ${i % 9}'],
              'type': ['manga', 'manhwa', 'novel'][i % 3],
            },
        };
        final seedRequests = <List<String>>[];
        var mixPages = 0;
        MixService? mix;
        if (hybrid) {
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final dao = db.ownedLibraryDao;
          library.ownedFixture = dao;
          final lease = await dao.activate(testLibraryLease.owner);
          auth.bind(lease);
          final librarySeeds = [
            for (var i = 81; i <= 85; i++)
              LibraryEntry(
                id: '$i',
                series: Series.fromSimilarJson({
                  ..._catalogue('$i'),
                  'type': i <= 82 ? 'manga' : 'novel',
                  'genres': [i <= 82 ? 'Theme 1' : 'Theme 2'],
                }),
                state: 'completed',
                progressChapter: 25,
                rating: 90,
                isPrivate: i == 85,
              ),
          ];
          await dao.finishFullImport(
            lease,
            completeSeriesIds: {'81', '82', '83', '84', '85'},
            watermark: 'fixture',
            entries: librarySeeds,
          );
          library.ownedIds.addAll(librarySeeds.map((entry) => entry.series.id));
          mix = MixService(
            client: MockClient((request) async {
              final query = request.url.queryParametersAll;
              final ids = query['series']!;
              seedRequests.add(ids);
              expect(ids, isNot(contains('85')));
              expect(
                ids.every({'81', '82'}.contains) ||
                    ids.every({'83', '84'}.contains),
                isTrue,
              );
              expect(query['content_rating'], unorderedEquals(ratings));
              final cluster = ids.every({'81', '82'}.contains) ? 1 : 2;
              mixPages++;
              // Exercise one source failure while the other real adapters work.
              if (mixPages == 2) return http.Response('unavailable', 503);
              return _response({
                'pagination': {'page': 1, 'limit': 24, 'next': null},
                'data': [
                  for (final id
                      in cluster == 1
                          ? [21, 22, 43, 44, 45]
                          : [23, 24, 46, 47, 48])
                    {'series': candidates['$id'], 'score': 0.75},
                ],
                'dna': [],
              });
            }),
          );
          addTearDown(mix.dispose);
        }
        var reads = 0;
        var metadata = 0;
        final home = serviceWith(
          (request) {
            reads++;
            if (request.url.queryParameters['sort_by'] == 'random') {
              return _response({
                'status': 200,
                'pagination': {'page': 1, 'limit': 24, 'next': null},
                'data': [
                  for (var i = 25; i <= (hybrid && !equalSupply ? 42 : 48); i++)
                    candidates['$i'],
                ],
              });
            }
            final excluded =
                request.url.queryParametersAll['exclude_ids'] ?? const [];
            return _recommendations([
              for (var i = 1; i <= (hybrid && !equalSupply ? 20 : 24); i++)
                if (!excluded.contains('$i')) i,
            ]);
          },
          publicCatalogue: true,
          batchOverride: (ids) {
            metadata++;
            return _response({
              'status': 200,
              'data': [for (final id in ids) candidates[id] ?? _catalogue(id)],
            });
          },
        );
        final picker = SurprisePickController(
          home: home,
          auth: auth,
          library: library,
          history: SurpriseHistory(),
          mix: mix,
          random: Random(seed),
        );
        addTearDown(picker.dispose);
        picker.setFilters(format: null, includeAdult: true);
        final cooldown = <String>[];
        final distinct = <String>{};
        final creatorNames = <String>{};
        final actualFormats = <String>{};
        final traits = <String>{};
        final actualRatings = <String>{};
        final sources = <SurpriseSource, int>{};
        final warm = <int>[];
        final cold = <int>[];
        for (var round = 0; round < 100; round++) {
          final prior = reads + mixPages;
          final clock = Stopwatch()..start();
          await picker.roll();
          clock.stop();
          final pick = picker.pick;
          expect(pick, isNotNull, reason: 'Roll $round');
          final series = pick!.series;
          expect(cooldown, isNot(contains(series.id)));
          expect(library.ownedIds, isNot(contains(series.id)));
          expect(ratings, contains(series.contentRating));
          expect(series.state, 'active');
          expect(series.mergedWith, isNull);
          cooldown.insert(0, series.id);
          if (cooldown.length > 10) cooldown.removeLast();
          distinct.add(series.id);
          creatorNames.addAll(series.authors);
          actualFormats.add(series.type);
          traits.addAll(series.genres);
          actualRatings.add(series.contentRating);
          sources.update(pick.source, (count) => count + 1, ifAbsent: () => 1);
          (reads + mixPages == prior ? warm : cold).add(
            clock.elapsedMicroseconds,
          );
        }
        expect(actualRatings, unorderedEquals(ratings));
        expect(
          sources.keys,
          containsAll([
            SurpriseSource.personalized,
            SurpriseSource.exploration,
          ]),
        );
        if (hybrid) {
          if (!equalSupply) {
            expect(
              sources[SurpriseSource.tasteMix] ?? 0,
              greaterThan(0),
              reason: 'Mix requests: $seedRequests',
            );
          }
          expect(seedRequests.expand((ids) => ids).toSet(), {
            '81',
            '82',
            '83',
            '84',
          });
        }
        expect(library.probes, hasLength(100));
        expect(reads, lessThan(50));
        expect(warm, hasLength(greaterThan(70)));
        final legacy = Random(seed);
        final previous = <int>[];
        final baseline = <int>{};
        var baselinePersonalized = 0;
        for (var i = 0; i < 100; i++) {
          final exploration = legacy.nextDouble() < .25;
          if (!exploration) baselinePersonalized++;
          final start = exploration ? 26 : 2;
          final count = [
            for (var id = start; id < start + 23; id++)
              if (!previous.contains(id)) id,
          ];
          var ticket = legacy.nextInt(
            exploration
                ? count.length
                : List.generate(
                    count.length,
                    (i) => 2 * count.length - i,
                  ).reduce((a, b) => a + b),
          );
          var index = 0;
          while (!exploration && ticket >= 2 * count.length - index) {
            ticket -= 2 * count.length - index;
            index++;
          }
          final id = count[exploration ? ticket : index];
          baseline.add(id);
          previous.insert(0, id);
          if (previous.length > 10) previous.removeLast();
        }
        int median(List<int> values) {
          if (values.isEmpty) return 0;
          values.sort();
          return values[values.length ~/ 2];
        }

        debugPrint(
          'STAGE8_BENCH seed=$seed hybrid=$hybrid equalSupply=$equalSupply rolls=100 unique=${distinct.length} '
          'creators=${creatorNames.length} formats=${actualFormats.length} traits=${traits.length} '
          'ratings=${actualRatings.length} sources=$sources pages=$reads mixPages=$mixPages metadata=$metadata ownership=${library.probes.length} '
          'warm=${warm.length} warmMedianUs=${median(warm)} coldMedianUs=${median(cold)} '
          'baselineUnique=${baseline.length} baselinePages=100 baselinePersonalized=$baselinePersonalized',
        );
      },
    );
  }

  test('a different Library reverses affinity for the same two candidates', () {
    Series candidate(String id, String type, String genre) =>
        Series.fromSimilarJson({
          ..._catalogue(id),
          'type': type,
          'genres': [genre],
        });
    final fantasy = candidate('101', 'manga', 'Fantasy');
    final history = candidate('102', 'novel', 'History');
    DiscoveryTaste tasteFor(Series seed) => DiscoveryTaste(
      [
        LibraryEntry(
          id: seed.id,
          series: seed,
          state: 'completed',
          progressChapter: 25,
          rating: 90,
          isPrivate: false,
        ),
      ],
      {'safe'},
    );
    final fantasyTaste = tasteFor(candidate('201', 'manga', 'Fantasy'));
    final historyTaste = tasteFor(candidate('202', 'novel', 'History'));
    expect(
      fantasyTaste.affinity(fantasy),
      greaterThan(fantasyTaste.affinity(history)),
    );
    expect(
      historyTaste.affinity(history),
      greaterThan(historyTaste.affinity(fantasy)),
    );
  });

  test('coalesces a roll and ignores late account results', () async {
    auth.bind(testLibraryLease);
    final started = Completer<void>();
    final held = Completer<http.Response>();
    final home = serviceWith((_) {
      started.complete();
      return held.future;
    });
    final picker = SurprisePickController(
      home: home,
      auth: auth,
      library: library,
      history: SurpriseHistory(),
    );
    addTearDown(picker.dispose);
    final first = picker.roll();
    await started.future;
    await picker.roll();
    auth.bind(other);
    held.complete(_recommendations([2]));
    await first;
    expect(picker.status, SurpriseStatus.idle);
    expect(picker.pick, isNull);
    expect(library.probes, isEmpty);
  });

  test(
    'authority invalidates a revealed pick without another roll or reveal',
    () async {
      auth.bind(testLibraryLease);
      final catalogue = SeriesService();
      getIt.registerSingleton<SeriesService>(catalogue);
      var requests = 0;
      final home = serviceWith((_) {
        requests++;
        return _recommendations([2]);
      });
      final history = SurpriseHistory();
      final picker = SurprisePickController(
        home: home,
        auth: auth,
        library: library,
        history: history,
        explorationChance: 0,
      );
      await picker.roll();
      expect(picker.pick?.series.id, '2');
      final count = requests;
      catalogue.precacheSeries(
        Series.fromJson({
          'id': 2,
          'state': 'active',
          'content_rating': 'erotica',
          'last_updated_at': '2026-12-07T00:00:00Z',
        }),
        lean: true,
      );
      expect(picker.pick, isNull);
      expect(picker.status, SurpriseStatus.unavailable);
      await picker.quickAdd();
      expect(requests, count);
      expect(library.drafts, isEmpty);
      picker.dispose();
      catalogue.precacheSeries(
        Series.fromJson({
          'id': 2,
          'state': 'merged',
          'merged_with': 3,
          'last_updated_at': '2026-12-08T00:00:00Z',
        }),
        lean: true,
      );
    },
  );

  test('a foreground roll promotes a failing background refill', () async {
    auth.bind(testLibraryLease);
    final refillStarted = Completer<void>();
    final refill = Completer<http.Response>();
    var recommendationReads = 0;
    var catalogueReads = 0;
    final home = serviceWith((request) {
      if (request.url.queryParameters['sort_by'] == 'random') {
        catalogueReads++;
        return _response({
          'status': 200,
          'pagination': {'page': 1, 'limit': 24, 'next': null},
          'data': [if (catalogueReads > 1) _catalogue('40')],
        });
      }
      recommendationReads++;
      if (recommendationReads == 1) return _recommendations([11, 12, 13]);
      if (!refillStarted.isCompleted) refillStarted.complete();
      return refill.future;
    }, publicCatalogue: true);
    final picker = SurprisePickController(
      home: home,
      auth: auth,
      library: library,
      history: SurpriseHistory(),
    );
    addTearDown(picker.dispose);
    final revealed = <String>{};
    for (var roll = 0; roll < 3; roll++) {
      await picker.roll(dismiss: roll > 0);
      expect(picker.status, SurpriseStatus.ready);
      expect(revealed.add(picker.pick!.series.id), isTrue);
      await Future<void>.delayed(Duration.zero);
    }
    await refillStarted.future.timeout(const Duration(seconds: 2));
    expect(catalogueReads, 1);
    final foreground = picker.roll(dismiss: true);
    await Future<void>.delayed(Duration.zero);
    expect(picker.status, SurpriseStatus.pending);
    refill.complete(http.Response('{}', 503));
    await foreground;
    expect(picker.status, SurpriseStatus.ready);
    expect(picker.pick?.series.id, '40');
    expect(recommendationReads, 2);
    expect(catalogueReads, 2);
  });

  test(
    'distinguishes signed-out, cold-start, failure and exhaustion',
    () async {
      var fail = false;
      var publicReads = 0;
      final home = serviceWith((req) {
        if (req.url.queryParameters['sort_by'] == 'random') {
          publicReads++;
          return _response({
            'status': 200,
            'pagination': {'page': 1, 'limit': 24, 'next': null},
            'data': [_catalogue('10')],
          });
        }
        return fail
            ? http.Response('{}', 403)
            : _recommendations([], cold: true);
      }, publicCatalogue: true);
      final picker = SurprisePickController(
        home: home,
        auth: auth,
        library: library,
        history: SurpriseHistory(),
        explorationChance: 0,
      );
      addTearDown(picker.dispose);
      await picker.roll();
      expect(picker.pick?.source, SurpriseSource.signedOut);
      await picker.roll(dismiss: true);
      expect(picker.status, SurpriseStatus.exhausted);
      auth.bind(testLibraryLease);
      await picker.roll();
      expect(picker.pick?.source, SurpriseSource.coldStart);
      expect(picker.pick?.reason, isNull);
      fail = true;
      await picker.roll();
      expect(picker.status, SurpriseStatus.failed);
      expect(publicReads, 3);
    },
  );

  test(
    'guest cooldown persists across recreated controllers and mixed formats',
    () async {
      final home = serviceWith((request) {
        expect(request.url.queryParameters['sort_by'], 'random');
        final id = currentCandidate;
        return _response({
          'status': 200,
          'pagination': {'page': 1, 'limit': 24, 'next': null},
          'data': [_catalogue('$id')],
        });
      }, publicCatalogue: true);
      SurprisePickController start() => SurprisePickController(
        home: home,
        auth: auth,
        library: library,
        history: SurpriseHistory(),
        random: Random(12),
      );
      var picker = start();
      currentCandidate = 1;
      await picker.roll();
      expect(picker.pick?.series.id, '1');
      picker.dispose();
      picker = start();
      addTearDown(picker.dispose);
      picker.setFilters(format: 'manga', includeAdult: false);
      for (var id = 2; id <= 11; id++) {
        currentCandidate = 1;
        await picker.roll();
        expect(picker.status, SurpriseStatus.exhausted);
        currentCandidate = id;
        await picker.roll();
        expect(picker.pick?.series.id, '$id');
      }
      picker.setFilters(format: null, includeAdult: false);
      currentCandidate = 1;
      await picker.roll();
      expect(picker.pick?.series.id, '1');
    },
  );

  test('eight specific successes and Any retains the longer history', () async {
    final home = serviceWith(
      (request) => _response({
        'status': 200,
        'pagination': {'page': 1, 'limit': 24, 'next': null},
        'data': [_catalogue('$currentCandidate')],
      }),
    );
    final picker = SurprisePickController(
      home: home,
      auth: auth,
      library: library,
      history: SurpriseHistory(),
    );
    addTearDown(picker.dispose);
    picker.setFilters(format: 'manga', includeAdult: false);
    currentCandidate = 1;
    await picker.roll();
    for (var id = 2; id <= 9; id++) {
      currentCandidate = 1;
      await picker.roll();
      expect(picker.status, SurpriseStatus.exhausted);
      currentCandidate = id;
      await picker.roll();
    }
    currentCandidate = 1;
    picker.setFilters(format: null, includeAdult: false);
    await picker.roll();
    expect(picker.status, SurpriseStatus.exhausted);
    picker.setFilters(format: 'manga', includeAdult: false);
    await picker.roll();
    expect(picker.pick?.series.id, '1');
  });

  test(
    'same account refresh and sheet recreation retain the last reveal',
    () async {
      auth.bind(testLibraryLease);
      final home = serviceWith((_) => _recommendations([1]));
      SurprisePickController start() => SurprisePickController(
        home: home,
        auth: auth,
        library: library,
        history: SurpriseHistory(),
      );
      final first = start();
      await first.roll();
      expect(first.pick?.series.id, '1');
      first.dispose();
      auth.bind(testLibraryLease);
      final second = start();
      addTearDown(second.dispose);
      await second.roll();
      expect(second.status, SurpriseStatus.exhausted);
      auth.bind(other);
      await second.roll();
      expect(second.pick?.series.id, '1');
    },
  );

  test(
    'a cancelled roll holds the account reservation and leaves no history',
    () async {
      final held = Completer<http.Response>();
      final started = Completer<void>();
      var reads = 0;
      http.Response page() => _response({
        'status': 200,
        'pagination': {'page': 1, 'limit': 24, 'next': null},
        'data': [_catalogue('1')],
      });
      final home = serviceWith((_) {
        if (reads++ == 0) {
          started.complete();
          return held.future;
        }
        return page();
      });
      var active = true;
      final first = SurprisePickController(
        home: home,
        auth: auth,
        library: library,
        history: SurpriseHistory(),
        routeActive: () => active,
      );
      final second = SurprisePickController(
        home: home,
        auth: auth,
        library: library,
        history: SurpriseHistory(),
      );
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final roll = first.roll();
      await started.future;
      await second.roll();
      expect(reads, 1);
      expect(second.pick, isNull);
      active = false;
      held.complete(page());
      await roll;
      expect(first.pick, isNull);
      await second.roll();
      expect(reads, 2);
      expect(second.pick?.series.id, '1');
    },
  );

  for (final throws in [false, true]) {
    test(
      'history storage failure blocks reveal and preserves cooldown (throws: $throws)',
      () async {
        final original = SharedPreferencesStorePlatform.instance;
        final store = _RecentStore(await original.getAll());
        SharedPreferencesStorePlatform.instance = store;
        addTearDown(() => SharedPreferencesStorePlatform.instance = original);
        var id = 1;
        final home = serviceWith(
          (_) => _response({
            'status': 200,
            'pagination': {'page': 1, 'limit': 24, 'next': null},
            'data': [_catalogue('$id')],
          }),
        );
        SurprisePickController create() {
          final picker = SurprisePickController(
            home: home,
            auth: auth,
            library: library,
            history: SurpriseHistory(),
          );
          addTearDown(picker.dispose);
          return picker;
        }

        final first = create();
        await first.roll();
        expect(first.pick?.series.id, '1');
        id = 2;
        store.intercept = () async {
          if (throws) throw StateError('fixture storage failure');
          return false;
        };
        await first.roll();
        expect(first.status, SurpriseStatus.historyUnavailable);
        expect(first.pick, isNull);
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        final second = create();
        id = 1;
        await second.roll();
        expect(second.status, SurpriseStatus.exhausted);
        id = 2;
        await second.roll();
        expect(second.pick?.series.id, '2');
      },
    );
  }

  for (final replaceAccount in [false, true]) {
    test(
      'held history write cannot publish after invalidation (account: $replaceAccount)',
      () async {
        final original = SharedPreferencesStorePlatform.instance;
        final store = _RecentStore(await original.getAll());
        SharedPreferencesStorePlatform.instance = store;
        addTearDown(() => SharedPreferencesStorePlatform.instance = original);
        auth.bind(testLibraryLease);
        final home = serviceWith((_) => _recommendations([1]));
        var active = true;
        final first = SurprisePickController(
          home: home,
          auth: auth,
          library: library,
          history: SurpriseHistory(),
          routeActive: () => active,
        );
        addTearDown(first.dispose);
        final writing = Completer<void>();
        final held = Completer<bool>();
        store.intercept = () {
          writing.complete();
          return held.future;
        };
        final roll = first.roll();
        await writing.future;
        expect(first.status, SurpriseStatus.pending);
        expect(first.pick, isNull);
        if (replaceAccount) {
          auth.bind(other);
        } else {
          active = false;
        }
        held.complete(true);
        await roll;
        expect(first.pick, isNull);
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        auth.bind(testLibraryLease);
        final replacement = SurprisePickController(
          home: home,
          auth: auth,
          library: library,
          history: SurpriseHistory(),
        );
        addTearDown(replacement.dispose);
        await replacement.roll();
        expect(replacement.pick?.series.id, '1');
      },
    );
  }

  testWidgets(
    'adult inclusion confirms eligibility and invalidates the result',
    (tester) async {
      await tester.runAsync(
        () => SettingsManager().setContentPreferences(['safe']),
      );
      final ratings = <List<String>>[];
      final home = serviceWith((request) {
        ratings.add(request.url.queryParametersAll['content_rating']!);
        final adult = ratings.last.contains('erotica');
        return _response({
          'status': 200,
          'pagination': {'page': 1, 'limit': 24, 'next': null},
          'data': [
            {
              ..._catalogue(adult ? '2' : '1'),
              'content_rating': adult ? 'erotica' : 'safe',
            },
          ],
        });
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SurpriseMeViewport(service: home, child: const SizedBox()),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('home-surprise-me')));
      await tester.pumpAndSettle();
      expect(find.text('Title 1'), findsOneWidget);
      expect(ratings.single, ['safe']);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      final decline = LocalizationService().translate(
        'content_restricted_decline',
      );
      final enable = LocalizationService().translate(
        'content_restricted_enable',
      );
      await tester.tap(find.widgetWithText(TextButton, decline));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, enable));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(find.text('Title 1'), findsNothing);
      await tester.tap(
        find.text(LocalizationService().translate('surprise_roll_again')),
      );
      await tester.pumpAndSettle();
      expect(ratings.last, containsAll(['safe', 'erotica', 'pornographic']));
      expect(find.text('Title 2'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('Title 2'), findsNothing);
      expect(SettingsManager().contentPreferences, contains('erotica'));
    },
  );

  testWidgets('Home dice, roll frames, recommendation and confirmed add', (
    tester,
  ) async {
    auth.bind(testLibraryLease);
    getIt.registerSingleton<SeriesService>(_DetailService());
    getIt.registerSingleton<SeriesSearchService>(_DetailMetadata());
    var rolls = 0;
    final pending = Completer<http.Response>();
    final home = serviceWith((_) {
      rolls++;
      return pending.future;
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await fixturePortraitArtwork(tester, [_cover], [94]);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(showTooltips: true, palette: EirenYuPalette.dark),
        builder: (_, child) =>
            RepaintBoundary(key: reviewCaptureKey, child: child),
        home: Scaffold(
          body: SurpriseMeViewport(
            service: home,
            child: const Column(
              children: [
                ListTile(title: Text('Home')),
                ListTile(title: Text('Hidden Gems')),
              ],
            ),
          ),
        ),
      ),
    );
    final dice = find.byKey(const ValueKey('home-surprise-me'));
    expect(tester.getSize(dice), const Size.square(60));
    expect(tester.getBottomRight(dice), const Offset(378, 832));
    expect(find.byTooltip('Surprise me'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('surprise-stationary-dice')),
      findsOneWidget,
    );
    await captureReviewWidget(tester, 's71-surprise-stationary');
    await tester.tap(dice);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
    expect(find.byKey(const ValueKey('surprise-rounded-dice')), findsOneWidget);
    expect(find.text('Include 18+'), findsOneWidget);
    await captureReviewWidget(tester, 's71-surprise-roll-360ms');
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.byKey(const ValueKey('surprise-rounded-dice')), findsOneWidget);
    await captureReviewWidget(tester, 's71-surprise-roll-540ms');
    pending.complete(_recommendations([2]));
    await tester.pumpAndSettle();
    expect(find.text('Title 2'), findsOneWidget);
    expect(find.textContaining('78.5/100'), findsOneWidget);
    expect(find.text('Core themes: Time Loop'), findsOneWidget);
    expect(
      find.text('Tags that lowered this recommendation: Amnesia'),
      findsOneWidget,
    );
    await captureReviewWidget(tester, 'surprise-result-reasons');
    await tester.tap(find.text('Quick add to Library'));
    await tester.pumpAndSettle();
    expect(library.drafts.single.toJson(), {'state': 'plan_to_read'});
    expect(find.text('Added to Library'), findsOneWidget);
    await captureReviewWidget(tester, 'surprise-confirmed-add');
    await tester.tap(find.text('Title 2'));
    await tester.pumpAndSettle();
    final detail = find.byType(SeriesDetailScreen);
    expect(tester.widget<SeriesDetailScreen>(detail).series.id, '2');
    Navigator.of(tester.element(detail)).pop();
    await tester.pumpAndSettle();
    expect(find.text('Added to Library'), findsOneWidget);
    expect(rolls, 1);
  });
}
