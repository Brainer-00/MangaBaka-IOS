import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/widgets/results/browse_results_list.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/desktop/screens/home/desktop_home_screen.dart';
import 'package:mangabaka_app/features/home/controllers/home_controller.dart';
import 'package:mangabaka_app/features/home/screens/home_discovery_screen.dart';
import 'package:mangabaka_app/core/network/backend_health_service.dart';
import 'package:mangabaka_app/core/network/backend_health_banner.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/features/stacks/stack_service.dart';
import 'package:mangabaka_app/core/database/database.dart'
    show LibraryCacheLease;
import 'package:mangabaka_app/features/home/screens/home_screen.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/home/widgets/home_trending_section.dart';
import 'package:mangabaka_app/features/home/widgets/home_rail.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/profile/models/mb_profile.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/publisher/screens/publisher_screens.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_discovery_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import '../../support/library_identity.dart';
import '../../support/review_capture.dart';
import 'package:mangabaka_app/core/widgets/mb_pull_to_refresh.dart';

class MockProfileAuthService extends Fake implements ProfileAuthService {
  @override
  LibraryCacheLease? get libraryLease => null;
  @override
  bool get isLoggedIn => false;
  @override
  MbProfile? get cachedProfile => null;
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

class _MutableAuthService extends Fake implements ProfileAuthService {
  @override
  LibraryCacheLease? libraryLease;
  final List<VoidCallback> _listeners = [];
  bool loggedIn = true;
  String? userId = 'user-a';
  (bool, String?) _lastIdentity = (true, 'user-a');
  @override
  int sessionGeneration = 0;
  @override
  int libraryAuthorizationGeneration = 0;
  @override
  bool canReadLibrary = true;

  void setLibraryRead(bool allowed) {
    canReadLibrary = allowed;
    libraryAuthorizationGeneration++;
    notifyAuthChanged();
  }

  @override
  bool get isLoggedIn => loggedIn;

  @override
  MbProfile? get cachedProfile => userId == null
      ? null
      : MbProfile(id: userId!, role: 'user', scopes: const []);

  @override
  void addListener(VoidCallback listener) => _listeners.add(listener);

  @override
  void removeListener(VoidCallback listener) => _listeners.remove(listener);

  @override
  Future<String> getValidAccessToken() async => 'access-token';

  @override
  Future<String> recoverAfterUnauthorized(String rejectedAccessToken) async =>
      'recovered-token';

  void notifyAuthChanged() {
    final identity = (loggedIn, userId);
    if (identity != _lastIdentity) {
      _lastIdentity = identity;
      sessionGeneration++;
    }
    for (final listener in List<VoidCallback>.of(_listeners)) {
      listener();
    }
  }
}

class _HomeLibraryRefresh extends Fake implements LibraryService {
  final leases = <LibraryCacheLease>[];
  final completion = Completer<void>();

  @override
  Stream<LibraryCardSnapshot?> watchCardEntryFromDb(String seriesId) =>
      watchEntryFromDb(seriesId).map((entry) => (entry: entry));

  @override
  Stream<LibraryEntry?> watchEntryFromDb(String seriesId) =>
      const Stream.empty();

  @override
  Future<void> reconcileLibrary(LibraryCacheLease lease) {
    leases.add(lease);
    return completion.future;
  }
}

Series _series(String title) => Series(
  id: title,
  state: 'published',
  title: title,
  nativeTitle: '',
  romanizedTitle: '',
  secondaryTitles: const [],
  coverUrl: '',
  rawCoverUrl: '',
  authors: const [],
  artists: const [],
  description: '',
  year: '2024',
  status: 'ongoing',
  isLicensed: 'no',
  hasAnime: 'no',
  contentRating: 'safe',
  type: 'manga',
  rating: '',
  finalVolume: '',
  totalChapters: '',
  links: const [],
  publishers: const [],
  genres: const [],
  tags: const [],
  lastUpdated: '',
);

TopGenre _genre(int id, String name) =>
    TopGenre(tagId: id, name: name, affinity: 1);

Finder get _forYouRail => find.byKey(const ValueKey('home-for-you-rail'));

Finder _topGenreRail(int tagId) =>
    find.byKey(ValueKey('home-top-genre-$tagId'), skipOffstage: false);

Finder _homeText(String text) => find.text(text, skipOffstage: false);

class _ControlledHomeService extends Fake implements HomeService {
  final catalogueRequests =
      <
        ({
          int page,
          String sort,
          int? category,
          Map<String, String> releaseDates,
          Completer<HomeCataloguePage> completion,
        })
      >[];
  final readinessRequests = <Completer<ForYouReadiness?>>[];
  final forYouRequests = <Completer<List<Series>>>[];
  final trendingRequests = <_TrendingRequest>[];
  final risingRequests = <Completer<List<Series>>>[];
  final hiddenGemsRequests = <Completer<List<Series>>>[];
  final newReleasesRequests = <Completer<List<Series>>>[];
  final topGenreRequests = <Completer<List<TopGenre>>>[];
  final topInGenreRequests = <_GenreRequest>[];
  final readyBatchLabels = <String>[];
  List<Series> immediateTrending = const [];
  List<Series> immediateRising = const [];
  List<Series> immediateHiddenGems = const [];
  List<Series> immediateNewReleases = const [];
  List<TopGenre> immediateTopGenres = [
    _genre(1, 'Action'),
    _genre(2, 'Drama'),
    _genre(3, 'Fantasy'),
  ];
  bool holdTrending = false;
  bool holdForYou = false;
  bool holdRising = false;
  bool holdHiddenGems = false;
  bool holdNewReleases = false;
  bool holdTopGenres = false;
  bool holdTopInGenre = false;
  int trendingFetches = 0;
  int risingFetches = 0;
  int hiddenGemsFetches = 0;
  int newReleasesFetches = 0;
  int topGenreFetches = 0;
  final topGenreLimits = <int>[];
  int topInGenreFetches = 0;
  int requestCount = 0;
  int _readyBatch = -1;
  int disposeCount = 0;

  @override
  Future<ForYouReadiness?> fetchForYouReadiness() {
    requestCount++;
    final completer = Completer<ForYouReadiness?>();
    readinessRequests.add(completer);
    return completer.future;
  }

  @override
  Future<List<Series>> fetchForYou({int limit = 20}) async {
    requestCount++;
    if (holdForYou) {
      final completer = Completer<List<Series>>();
      forYouRequests.add(completer);
      return completer.future;
    }
    _readyBatch++;
    return [_series(readyBatchLabels[_readyBatch])];
  }

  @override
  Future<List<Series>> fetchTrending({
    String? type,
    int windowDays = 7,
    int limit = 20,
  }) async {
    requestCount++;
    trendingFetches++;
    if (!holdTrending) return immediateTrending;
    final completer = Completer<List<Series>>();
    trendingRequests.add(
      _TrendingRequest(type: type, window: windowDays, completer: completer),
    );
    return completer.future;
  }

  @override
  Future<List<Series>> fetchRising({int limit = 20, int windowDays = 7}) async {
    requestCount++;
    risingFetches++;
    if (!holdRising) return immediateRising;
    final completer = Completer<List<Series>>();
    risingRequests.add(completer);
    return completer.future;
  }

  @override
  Future<List<Series>> fetchHiddenGems({int limit = 20}) async {
    requestCount++;
    hiddenGemsFetches++;
    if (!holdHiddenGems) return immediateHiddenGems;
    final completer = Completer<List<Series>>();
    hiddenGemsRequests.add(completer);
    return completer.future;
  }

  @override
  Future<List<Series>> fetchNewReleases({int limit = 20}) async {
    requestCount++;
    newReleasesFetches++;
    if (!holdNewReleases) return immediateNewReleases;
    final completer = Completer<List<Series>>();
    newReleasesRequests.add(completer);
    return completer.future;
  }

  @override
  Future<List<TopGenre>> fetchTopGenres({int limit = 3}) async {
    requestCount++;
    topGenreFetches++;
    topGenreLimits.add(limit);
    if (!holdTopGenres) return immediateTopGenres;
    final completer = Completer<List<TopGenre>>();
    topGenreRequests.add(completer);
    return completer.future;
  }

  @override
  Future<List<Series>> fetchTopInGenre(int tagId, {int limit = 20}) async {
    requestCount++;
    topInGenreFetches++;
    if (!holdTopInGenre) return const [];
    final completer = Completer<List<Series>>();
    topInGenreRequests.add(_GenreRequest(tagId: tagId, completer: completer));
    return completer.future;
  }

  @override
  Future<HomeCataloguePage> fetchCatalogue({
    required int page,
    required String sort,
    required SearchFilters filters,
    required Set<String> allowedContent,
    Map<String, String> releaseDates = const {},
    int? category,
  }) {
    final completion = Completer<HomeCataloguePage>();
    catalogueRequests.add((
      page: page,
      sort: sort,
      category: category,
      releaseDates: releaseDates,
      completion: completion,
    ));
    return completion.future;
  }

  @override
  void dispose() => disposeCount++;
}

class _TrendingRequest {
  const _TrendingRequest({
    required this.type,
    required this.window,
    required this.completer,
  });

  final String? type;
  final int window;
  final Completer<List<Series>> completer;
}

class _GenreRequest {
  const _GenreRequest({required this.tagId, required this.completer});

  final int tagId;
  final Completer<List<Series>> completer;
}

const _ready = ForYouReadiness(
  coldStart: false,
  profileStale: false,
  libraryCount: 10,
);

const _cold = ForYouReadiness(
  coldStart: true,
  profileStale: false,
  libraryCount: 0,
);

PublicStackReader _emptyStackReader() => PublicStackReader(
  client: MockClient(
    (_) async => http.Response(
      '{"status":200,"pagination":{"page":1,"limit":5,"count":0,"next":null},"data":[]}',
      200,
    ),
  ),
  rateLimit: RateLimitCoordinator(stackAdmissionSpacing: Duration.zero),
);

void main() {
  setUpAll(prepareWidgetLibraryIdentity);
  setUp(() async {
    await resetServiceLocator();
    setupServiceLocator();
    getIt.unregister<ProfileAuthService>();
    getIt.registerSingleton<ProfileAuthService>(MockProfileAuthService());
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('HomeScreen renders its header', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: HomeScreen(publicStacks: _emptyStackReader())),
    );
    await tester.pump();

    // Header is uppercased by the design system; 'home' is the untranslated key.
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('phone Home overlays the dice without replacing its feed', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await LocalizationService().init();
      await loadReviewFonts();
    });
    addTearDown(LocalizationService.resetForTesting);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final home = _ControlledHomeService()
      ..immediateTrending = [_series('Forest Archive')]
      ..immediateRising = [_series('Moonlit Library')];
    await tester.pumpWidget(
      RepaintBoundary(
        key: reviewCaptureKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(
            showTooltips: true,
            palette: EirenYuPalette.dark,
          ),
          home: HomeScreen(homeService: home),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Surprise me'), findsOneWidget);
    expect(find.text('Forest Archive'), findsOneWidget);
    await captureReviewWidget(tester, 'home-dice-action');
  });

  testWidgets('HomeScreen no longer shows the library-backed Now hero', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: HomeScreen(publicStacks: _emptyStackReader())),
    );
    await tester.pump();

    // The "Now / Continue Reading" hero was removed — MangaBaka tracks reading
    // rather than hosting it, so Home leads with discovery instead.
    expect(find.text('NOW'), findsNothing);
    expect(find.text('CONTINUE READING'), findsNothing);
  });

  group('Home load concurrency', () {
    late _MutableAuthService auth;
    late _ControlledHomeService home;

    setUp(() {
      auth = _MutableAuthService();
      home = _ControlledHomeService();
      getIt.unregister<ProfileAuthService>();
      getIt.registerSingleton<ProfileAuthService>(auth);
    });

    for (final (layout, width) in [
      ('phone', 390.0),
      ('iPad', 834.0),
      ('desktop', 1080.0),
    ]) {
      for (final signedIn in [true, false]) {
        testWidgets(
          '$layout Home orders Publishers during loading and after settlement (signed in $signedIn)',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(width, 4500);
            addTearDown(tester.view.resetDevicePixelRatio);
            addTearDown(tester.view.resetPhysicalSize);

            auth.loggedIn = signedIn;
            auth.notifyAuthChanged();
            home
              ..readyBatchLabels.add('Recommendation fixture')
              ..immediateTrending = [_series('Trending fixture')]
              ..immediateRising = [_series('Rising fixture')]
              ..immediateHiddenGems = [_series('Gems fixture')]
              ..immediateNewReleases = [_series('New release fixture')];
            final publisherResponse = Completer<http.Response>();
            final requests = <http.Request>[];
            final discovery = PublisherDiscoveryService(
              client: MockClient((request) {
                requests.add(request);
                return publisherResponse.future;
              }),
            );
            final reader = _emptyStackReader();
            final desktop = layout == 'desktop';
            await tester.pumpWidget(
              MaterialApp(
                home: desktop
                    ? DesktopHomeScreen(
                        homeService: home,
                        publicStacks: reader,
                        publisherDiscovery: discovery,
                      )
                    : HomeScreen(
                        homeService: home,
                        publicStacks: reader,
                        publisherDiscovery: discovery,
                      ),
              ),
            );
            if (signedIn) home.readinessRequests.single.complete(_ready);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 250));

            expect(requests.single.url.queryParameters, {
              'page': '1',
              'limit': '10',
              'sort_by': 'series_count_desc',
            });
            expect(
              requests.single.headers.containsKey('Authorization'),
              isFalse,
            );
            final publishers = find.byKey(
              const ValueKey('home-publishers-rail'),
            );
            expect(
              tester.widget<PublisherHomeRail>(publishers).loading,
              isTrue,
            );
            final translation = LocalizationService();
            Finder heading(String key) => find.byWidgetPredicate(
              (widget) =>
                  widget is Text &&
                  widget.data?.toUpperCase() ==
                      translation.translate(key).toUpperCase(),
            );

            void verifyOrder() {
              final ordered = [
                if (signedIn) heading('recommendations_for_you'),
                publishers,
                if (signedIn) find.byType(TopInHeader),
                heading('trending'),
                heading('collection_stacks'),
                heading('rising_in_libraries'),
                heading('hidden_gems'),
                heading('new_releases'),
              ];
              if (!signedIn) {
                expect(heading('recommendations_for_you'), findsNothing);
                expect(find.byType(TopInHeader), findsNothing);
              }
              for (var index = 1; index < ordered.length; index++) {
                expect(
                  tester.getTopLeft(ordered[index - 1].first).dy,
                  lessThan(tester.getTopLeft(ordered[index].first).dy),
                  reason: '${ordered[index - 1]} before ${ordered[index]}',
                );
              }
            }

            verifyOrder();
            publisherResponse.complete(
              http.Response(
                jsonEncode({
                  'data': [
                    {'id': 32, 'name': 'Publisher fixture', 'series_count': 23},
                  ],
                  'pagination': {
                    'page': 1,
                    'limit': 10,
                    'count': 1,
                    'next': null,
                  },
                }),
                200,
              ),
            );
            await tester.pumpAndSettle();
            verifyOrder();
            expect(find.text('Publisher fixture'), findsOneWidget);
            expect(
              tester
                  .widget<PublisherHomeRail>(publishers)
                  .items
                  .single
                  .seriesCount,
              23,
            );
            expect(requests, hasLength(1));
          },
        );
      }
    }

    testWidgets(
      'Home retains public publishers through refresh failure and reloads on recovery',
      (tester) async {
        auth.loggedIn = false;
        auth.notifyAuthChanged();
        final backend = getIt<BackendHealthService>();
        final requests = <Completer<http.Response>>[];
        final discovery = PublisherDiscoveryService(
          client: MockClient((_) {
            final completion = Completer<http.Response>();
            requests.add(completion);
            return completion.future;
          }),
        );
        final controller = HomeController(
          home,
          auth,
          publisherDiscovery: discovery,
        );
        addTearDown(controller.dispose);

        http.Response result(String name) => http.Response(
          jsonEncode({
            'data': [
              {'id': 32, 'name': name},
            ],
            'pagination': {'page': 1, 'limit': 10, 'count': 1, 'next': null},
          }),
          200,
        );

        await tester.pump();
        requests.single.complete(result('Saved fixture'));
        await tester.pump();
        expect(controller.publishers.value!.single.name, 'Saved fixture');

        unawaited(controller.refresh());
        await tester.pump();
        expect(requests, hasLength(2));
        expect(controller.publishers.value!.single.name, 'Saved fixture');
        requests.last.complete(http.Response('Service unavailable', 503));
        await tester.pump();
        expect(controller.publishers.failed, isTrue);
        expect(controller.publishers.value!.single.name, 'Saved fixture');

        backend.reportServerFailure(
          context: 'fixture',
          statusCode: 503,
          immediate: true,
        );
        await controller.refresh();
        await tester.pump();
        expect(requests, hasLength(2));
        backend.reportSuccess();
        await tester.pump();
        expect(requests, hasLength(3));
        requests.last.complete(result('Recovered fixture'));
        await tester.pump();
        expect(controller.publishers.value!.single.name, 'Recovered fixture');
        expect(controller.publishers.failed, isFalse);
      },
    );

    testWidgets(
      'malformed category and partial hydration retain the cache until authoritative empty',
      (tester) async {
        var phase = 0;
        var now = DateTime(2026, 11, 30);
        final probes = <String>[];
        String body(Object data) => jsonEncode({'data': data});
        Map<String, Object> title(int id) => {
          'id': id,
          'title': 'Fixture $id',
          'content_rating': 'safe',
        };
        final service = HomeService(
          auth: auth,
          client: MockClient((request) async {
            final path = request.url.path;
            if (path.endsWith('/status')) {
              return http.Response(
                '{"cold_start":false,"profile_stale":false}',
                200,
              );
            }
            if (path.endsWith('/top-genres')) {
              final results = switch (phase) {
                0 => [
                  {
                    'tag_id': 11,
                    'tag_name': 'Fixture genre',
                    'affinity_score': 1,
                  },
                ],
                1 => [
                  {'tag_id': 14, 'tag_name': 'Incomplete'},
                ],
                _ => [],
              };
              return http.Response(jsonEncode({'results': results}), 200);
            }
            if (path.endsWith('/recommendations')) {
              return http.Response(
                jsonEncode({
                  'results': [
                    if (phase == 0) {'id': 1},
                    if (phase == 1) ...[
                      {'id': 2},
                      {'id': 3},
                    ],
                  ],
                }),
                200,
              );
            }
            if (path.endsWith('/batch')) {
              return http.Response(body([title(phase == 0 ? 1 : 2)]), 200);
            }
            if (path.endsWith('/series/3')) {
              probes.add(path);
              return http.Response(body({...title(3), 'state': 'active'}), 200);
            }
            return http.Response(body([]), 200);
          }),
        );
        final controller = HomeController(service, auth, now: () => now);
        addTearDown(controller.dispose);
        await tester.pump();
        expect(controller.selection.single.tagId, 11);
        expect(controller.preview.single.id, '1');

        phase = 1;
        now = now.add(const Duration(minutes: 6));
        await controller.refresh();
        expect(controller.topInFailed, isTrue);
        expect(controller.selection.single.tagId, 11);
        expect(controller.forYou.failed, isTrue);
        expect(controller.preview.single.id, '1');
        expect(probes, ['/v2/series/3']);

        phase = 2;
        await controller.refresh();
        expect(controller.topInFailed, isFalse);
        expect(controller.selection, isEmpty);
        expect(controller.forYou.failed, isFalse);
        expect(controller.preview, isEmpty);
      },
    );

    testWidgets(
      'expanded Rising retries the selected duration and labels stale results',
      (tester) async {
        await tester.runAsync(() => LocalizationService().init());
        addTearDown(LocalizationService.resetForTesting);
        auth.loggedIn = false;
        final requested = <Uri>[];
        var fail = false;
        final service = HomeService(
          auth: auth,
          client: MockClient((request) async {
            requested.add(request.url);
            if (!request.url.path.endsWith('/rising')) {
              return http.Response('{"data":[]}', 200);
            }
            if (fail) return http.Response('{}', 503);
            return http.Response(
              '{"data":[{"id":17,"title":"Still Rising","content_rating":"safe"}]}',
              200,
            );
          }),
        );
        final controller = HomeController(service, auth);
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: HomeDiscoveryScreen(
              home: controller,
              discovery: HomeDiscovery.rising,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('30 days'));
        await tester.pumpAndSettle();
        fail = true;
        await controller.refresh();
        await tester.pumpAndSettle();
        final calls = requested.length;
        final retry = find.text(LocalizationService().translate('retry'));
        expect(find.text('Still Rising'), findsOneWidget);
        expect(
          find.text(
            LocalizationService().translate('home_showing_saved_results'),
          ),
          findsOneWidget,
        );
        expect(retry, findsOneWidget);
        fail = false;
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(
          requested.skip(calls).single.queryParameters['window_days'],
          '30',
        );
        expect(requested.last.path, '/v2/series/discover/rising');
        expect(
          find.text('Most added to libraries over the last 30 days'),
          findsOneWidget,
        );
        expect(retry, findsNothing);

        fail = true;
        await tester.tap(find.text('90 days'));
        await tester.pumpAndSettle();
        expect(find.text('Still Rising'), findsNothing);
        expect(retry, findsOneWidget);
        fail = false;
        final emptyCalls = requested.length;
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(
          requested.skip(emptyCalls).single.queryParameters['window_days'],
          '90',
        );
        expect(find.text('Still Rising'), findsOneWidget);
      },
    );

    testWidgets('offline Home reloads public rails after backend recovery', (
      tester,
    ) async {
      var online = false;
      var risingCalls = 0;
      final health = getIt<BackendHealthService>();
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          if (request.url.path.endsWith('/rising')) {
            risingCalls++;
            if (online) {
              return http.Response(
                '{"data":[{"id":17,"title":"Recovered Rising","content_rating":"safe"}]}',
                200,
              );
            }
          }
          return online
              ? http.Response('{"data":[],"results":[]}', 200)
              : throw http.ClientException('offline');
        }),
      );
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(homeService: service)),
      );
      await tester.pumpAndSettle();
      expect(health.status.value, BackendHealthStatus.down);
      final beforeRecovery = risingCalls;

      online = true;
      health.reportSuccess();
      await tester.pumpAndSettle();

      expect(risingCalls, beforeRecovery + 1);
      expect(_homeText('Recovered Rising'), findsOneWidget);
    });

    testWidgets('manual refresh repairs a failed real readiness probe', (
      tester,
    ) async {
      var ready = false;
      var previewCalls = 0;
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/recommendations/status')) {
            return ready
                ? http.Response(
                    '{"data":{"cold_start":false,"profile_stale":false,"library_count":10}}',
                    200,
                  )
                : http.Response('{}', 503);
          }
          if (path.endsWith('/top-genres')) {
            return ready
                ? http.Response('{"results":[]}', 200)
                : http.Response('{}', 503);
          }
          if (path.endsWith('/recommendations')) previewCalls++;
          return http.Response('{"data":[],"results":[]}', 200);
        }),
      );
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(homeService: service)),
      );
      await tester.pumpAndSettle();
      expect(previewCalls, 0);

      ready = true;
      final refreshed = tester
          .widget<MbPullToRefresh>(find.byType(MbPullToRefresh))
          .onRefresh();
      await tester.pumpAndSettle();
      await refreshed;

      expect(previewCalls, 1);
      expect(_forYouRail, findsOneWidget);
    });

    testWidgets(
      'distinct recoveries retry the failing rail once per generation',
      (tester) async {
        home
          ..immediateRising = [_series('Cached Rising')]
          ..immediateHiddenGems = [_series('Current Gem')];
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        home.readinessRequests.single.complete(_cold);
        await tester.pumpAndSettle();
        final health = getIt<BackendHealthService>();
        home.holdRising = true;
        final refresh = tester
            .widget<MbPullToRefresh>(find.byType(MbPullToRefresh))
            .onRefresh();
        final joined = tester
            .widget<MbPullToRefresh>(find.byType(MbPullToRefresh))
            .onRefresh();
        await tester.pump();
        expect(home.risingRequests, hasLength(1));
        expect(_homeText('Cached Rising'), findsOneWidget);

        health.reportServerFailure(context: 'test', immediate: true);
        health.reportSuccess();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        home.risingRequests[0].completeError(
          StateError('first request was offline'),
        );
        await tester.pump();
        expect(home.risingRequests, hasLength(2));
        expect(_homeText('Cached Rising'), findsOneWidget);
        expect(_homeText('Current Gem'), findsOneWidget);

        health.reportServerFailure(context: 'test', immediate: true);
        health.reportSuccess();
        await tester.pump();
        home.risingRequests[1].completeError(StateError('retry was offline'));
        await tester.pump();
        expect(home.risingRequests, hasLength(3));
        // With no further recovery, a failure stays stale and stops retrying.
        home.risingRequests[2].completeError(StateError('still unavailable'));
        home.readinessRequests.last.complete(_cold);
        await Future.wait([refresh, joined]);
        await tester.pumpAndSettle();
        expect(_homeText('Cached Rising'), findsOneWidget);
        expect(home.risingRequests, hasLength(3));
        expect(home.hiddenGemsFetches, 2);
        final emptyRefresh = tester
            .widget<MbPullToRefresh>(find.byType(MbPullToRefresh))
            .onRefresh();
        home.risingRequests.last.complete([]);
        home.readinessRequests.last.complete(null);
        await emptyRefresh;
        await tester.pumpAndSettle();
        expect(_homeText('Cached Rising'), findsNothing);
      },
    );

    testWidgets('desktop settles public results before readiness and recovers', (
      tester,
    ) async {
      var online = false;
      final readiness = Completer<http.Response>();
      var risingCalls = 0;
      final health = getIt<BackendHealthService>();
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          if (request.url.path.endsWith('/recommendations/status')) {
            return readiness.future;
          }
          if (request.url.path.endsWith('/rising')) risingCalls++;
          if (!online) throw http.ClientException('offline');
          if (request.url.path.endsWith('/rising')) {
            return http.Response(
              '{"data":[{"id":12,"title":"Desktop recovered","content_rating":"safe"}]}',
              200,
            );
          }
          return http.Response('{"data":[],"results":[]}', 200);
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DesktopHomeScreen(homeService: service)),
        ),
      );
      await tester.pump();
      expect(health.isDown, isTrue);
      online = true;
      health.reportSuccess();
      await tester.pumpAndSettle();
      expect(readiness.isCompleted, isFalse);
      expect(risingCalls, 2);
      expect(_homeText('Desktop recovered'), findsOneWidget);
      readiness.complete(
        http.Response(
          '{"cold_start":true,"profile_stale":false,"library_count":0}',
          200,
        ),
      );
      await tester.pumpAndSettle();
    });

    testWidgets('Top In rotates only the three newly selected previews', (
      tester,
    ) async {
      home.immediateTopGenres = [
        for (var id = 1; id <= 10; id++) _genre(id, 'Category $id'),
        _genre(2, 'Duplicate'),
        _genre(0, 'Invalid'),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(homeService: home, random: Random(5)),
        ),
      );
      home.readinessRequests.single.complete(null);
      await tester.pumpAndSettle();
      final controller = tester
          .widget<TopInHeader>(find.byType(TopInHeader))
          .home;
      Set<int> selection() =>
          controller.selection.map((tag) => tag.tagId).toSet();
      final original = selection();
      expect(original, hasLength(3));
      expect(original, isNot(contains(0)));
      expect(home.topGenreLimits, [10]);
      expect(home.topInGenreFetches, 3);

      final regular = controller.refresh();
      home.readinessRequests.last.complete(null);
      await regular;
      await tester.pumpAndSettle();
      expect(selection(), original);
      expect(home.topGenreLimits, [10]);

      home.holdTopInGenre = true;
      final rotation = controller.rotateTopIn();
      final repeatedTap = controller.rotateTopIn();
      await tester.pump();
      expect(home.topInGenreRequests, hasLength(3));
      expect(selection(), original);
      expect(home.risingFetches, 2);
      for (final request in home.topInGenreRequests) {
        request.completer.complete([_series('Preview ${request.tagId}')]);
      }
      await Future.wait([rotation, repeatedTap]);
      await tester.pumpAndSettle();
      expect(selection().intersection(original), isEmpty);
      expect(
        selection(),
        home.topInGenreRequests.map((row) => row.tagId).toSet(),
      );
      for (final tag in selection()) {
        expect(controller.genre(tag).value!.single.title, 'Preview $tag');
      }
    });

    test(
      'Top In minimizes unavoidable overlap and deduplicates canonical IDs',
      () {
        final pool = [
          for (var id = 1; id <= 5; id++) _genre(id, 'Tag $id'),
          _genre(2, 'Duplicate'),
          _genre(-1, 'Invalid'),
        ];
        final previous = pool.take(3).toList();
        final next = HomeController.chooseTopGenres(pool, previous, Random(9));
        final ids = next.map((tag) => tag.tagId).toSet();
        expect(ids, hasLength(3));
        expect(ids.intersection({1, 2, 3}), hasLength(1));
        expect(ids, containsAll([4, 5]));
      },
    );

    testWidgets(
      'permission loss invalidates category previews and recommendations',
      (tester) async {
        home
          ..holdTopInGenre = true
          ..holdForYou = true;
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        home.readinessRequests.single.complete(_ready);
        await tester.pump();
        final oldPreviews = home.topInGenreRequests.toList();
        final oldForYou = home.forYouRequests.single;
        expect(oldPreviews, hasLength(3));
        auth.setLibraryRead(false);
        await tester.pump();
        expect(find.byType(TopInHeader), findsNothing);
        expect(_forYouRail, findsNothing);

        home.immediateTopGenres = [_genre(9, 'Authorized category')];
        auth.setLibraryRead(true);
        home.readinessRequests.last.complete(_ready);
        await tester.pump();
        home.forYouRequests.last.complete([_series('Authorized result')]);
        home.topInGenreRequests.last.completer.complete([
          _series('Authorized category result'),
        ]);
        for (final request in oldPreviews) {
          request.completer.complete([_series('Obsolete category result')]);
        }
        oldForYou.complete([_series('Obsolete recommendation')]);
        await tester.pumpAndSettle();
        expect(_topGenreRail(9), findsOneWidget);
        expect(_homeText('Authorized result'), findsOneWidget);
        expect(_homeText('Obsolete category result'), findsNothing);
        expect(_homeText('Obsolete recommendation'), findsNothing);
        expect(home.risingFetches, 1);
      },
    );

    testWidgets(
      'Rising period stays synchronized with Home and discards a late duration',
      (tester) async {
        await tester.runAsync(() => LocalizationService().init());
        addTearDown(LocalizationService.resetForTesting);
        auth.loggedIn = false;
        final dialogs = <int, Completer<http.Response>>{};
        final requests = <int>[];
        http.Response response(int days) => http.Response(
          jsonEncode({
            'data': [
              {'id': days, 'title': 'Rising $days', 'content_rating': 'safe'},
            ],
          }),
          200,
        );
        final service = HomeService(
          auth: auth,
          client: MockClient((request) async {
            if (!request.url.path.endsWith('/rising')) {
              return http.Response('{"data":[]}', 200);
            }
            expect(request.url.queryParameters['page'], isNull);
            final days = int.parse(request.url.queryParameters['window_days']!);
            requests.add(days);
            if (days == 7) return response(days);
            return (dialogs[days] = Completer<http.Response>()).future;
          }),
        );
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: service)),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Most added to libraries over the last 7 days'),
          findsOneWidget,
        );
        final rising = tester.widget<HomeRail>(
          find.byWidgetPredicate(
            (widget) =>
                widget is HomeRail && widget.title == 'Rising in Libraries',
          ),
        );
        rising.onViewAll!();
        await tester.pumpAndSettle();
        expect(find.byType(HomeDiscoveryScreen), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        await tester.tap(find.text('30 days'));
        await tester.pump();
        await tester.tap(find.text('90 days'));
        await tester.pump();
        dialogs[90]!.complete(response(90));
        await tester.pumpAndSettle();
        dialogs[30]!.complete(response(30));
        await tester.pumpAndSettle();
        expect(requests, [7, 30, 90]);
        expect(find.text('Rising 90'), findsOneWidget);
        expect(find.text('Rising 30'), findsNothing);
        expect(
          find.text('Most added to libraries over the last 90 days'),
          findsOneWidget,
        );
        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        await tester.pumpAndSettle();
        expect(
          find.text('Most added to libraries over the last 90 days'),
          findsOneWidget,
        );
        expect(requests, [7, 30, 90]);
      },
    );

    testWidgets(
      'rapid same-context triggers coalesce one actual ten-request fan-out',
      (tester) async {
        var actualRequests = 0;
        final heldReadiness = Completer<http.Response>();
        final client = MockClient((request) async {
          actualRequests++;
          if (request.url.path.endsWith('/recommendations/status')) {
            return heldReadiness.future;
          }
          if (request.url.path.endsWith('/discover/top-genres')) {
            return http.Response(
              jsonEncode({
                'results': [
                  {'tag_id': 1, 'tag_name': 'Action', 'affinity_score': 1},
                  {'tag_id': 2, 'tag_name': 'Drama', 'affinity_score': 1},
                  {'tag_id': 3, 'tag_name': 'Fantasy', 'affinity_score': 1},
                ],
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/recommendations')) {
            return http.Response('{"results":[]}', 200);
          }
          return http.Response('{"data":[]}', 200);
        });
        final realHome = HomeService(client: client, auth: auth);
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: realHome)),
        );

        auth.notifyAuthChanged();
        auth.notifyAuthChanged();
        await tester.pump();

        // The four public rails and three resolved category previews are
        // independent of the held readiness probe.
        expect(actualRequests, 9);

        heldReadiness.complete(
          http.Response(
            jsonEncode({
              'data': {
                'cold_start': false,
                'profile_stale': false,
                'library_count': 10,
              },
            }),
            200,
          ),
        );
        await tester.pumpAndSettle();

        expect(actualRequests, 10);
      },
    );

    testWidgets(
      'A/B/A rejects readiness and category results from obsolete generations',
      (tester) async {
        home
          ..holdTopGenres = true
          ..readyBatchLabels.addAll(['New Result', 'Old Result']);
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );

        auth.userId = 'user-b';
        auth.notifyAuthChanged();
        auth.userId = 'user-a';
        auth.notifyAuthChanged();
        await tester.pump();
        expect(home.readinessRequests, hasLength(3));
        expect(home.topGenreRequests, hasLength(3));

        home.readinessRequests.last.complete(_ready);
        home.topGenreRequests.last.complete([_genre(3, 'Current')]);
        await tester.pumpAndSettle();
        expect(find.text('New Result'), findsOneWidget);
        expect(_topGenreRail(3), findsOneWidget);

        home.readinessRequests[0].complete(_ready);
        home.readinessRequests[1].complete(_ready);
        home.topGenreRequests[0].complete([_genre(1, 'Stale first A')]);
        home.topGenreRequests[1].complete([_genre(2, 'Stale B')]);
        await tester.pumpAndSettle();

        expect(home.risingFetches, 1);
        expect(home.forYouRequests, isEmpty);
        expect(home._readyBatch, 0);
        expect(find.text('New Result'), findsOneWidget);
        expect(find.text('Old Result'), findsNothing);
        expect(_topGenreRail(1), findsNothing);
        expect(_topGenreRail(2), findsNothing);
      },
    );

    testWidgets('auth generation changes discard stale personalized data', (
      tester,
    ) async {
      home.readyBatchLabels.addAll(['New Account', 'Old Account']);
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));

      auth
        ..loggedIn = false
        ..userId = null
        ..notifyAuthChanged();
      auth
        ..loggedIn = true
        ..userId = 'user-b'
        ..notifyAuthChanged();
      await tester.pump();
      expect(home.readinessRequests, hasLength(2));

      home.readinessRequests[1].complete(_ready);
      await tester.pumpAndSettle();
      expect(find.text('New Account'), findsOneWidget);

      home.readinessRequests[0].complete(_ready);
      await tester.pumpAndSettle();

      expect(find.text('New Account'), findsOneWidget);
      expect(find.text('Old Account'), findsNothing);
    });

    testWidgets('failed generation does not poison a later load', (
      tester,
    ) async {
      home.readyBatchLabels.add('Recovered Result');
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));

      home.readinessRequests.single.completeError(StateError('held failure'));
      await tester.pump();
      await tester.pump();

      auth.userId = 'user-b';
      auth.notifyAuthChanged();
      await tester.pump();
      expect(home.readinessRequests, hasLength(2));
      home.readinessRequests[1].complete(_ready);
      await tester.pumpAndSettle();

      expect(_homeText('Recovered Result'), findsOneWidget);
    });

    testWidgets('disposal owns the service and ignores a late completion', (
      tester,
    ) async {
      home.readyBatchLabels.add('Too Late');
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      final held = home.readinessRequests.single;

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      expect(home.disposeCount, 1);

      held.complete(_ready);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Too Late'), findsNothing);
    });

    testWidgets('public rails start before For-You readiness completes', (
      tester,
    ) async {
      home
        ..holdRising = true
        ..holdHiddenGems = true
        ..holdNewReleases = true
        ..holdTopGenres = true
        ..holdTrending = true;
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      await tester.pump();

      expect(home.readinessRequests, hasLength(1));
      expect(home.trendingFetches, 1);
      expect(home.risingFetches, 1);
      expect(home.hiddenGemsFetches, 1);
      expect(home.newReleasesFetches, 1);
      expect(home.topGenreFetches, 1);
      expect(find.byKey(const ValueKey('home-initial-shell')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('home-established-content')),
        findsNothing,
      );
    });

    testWidgets('held readiness does not display the For You rail', (
      tester,
    ) async {
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      await tester.pump();

      expect(home.readinessRequests.single.isCompleted, isFalse);
      expect(_forYouRail, findsNothing);
    });

    testWidgets('readiness failure keeps public data available', (
      tester,
    ) async {
      home.immediateRising = [_series('Public Rising')];
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      await tester.pump();

      home.readinessRequests.single.completeError(StateError('readiness'));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const ValueKey('home-initial-shell')), findsNothing);
      expect(
        find.byKey(const ValueKey('home-established-content')),
        findsOneWidget,
      );
      expect(_forYouRail, findsNothing);
      expect(_homeText('Public Rising'), findsOneWidget);
    });

    testWidgets('refresh retries failed readiness and category metadata', (
      tester,
    ) async {
      home
        ..immediateRising = [_series('Public Rising')]
        ..holdTopGenres = true;
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      await tester.pump();

      home.topGenreRequests.single.completeError(StateError('category pool'));
      home.readinessRequests.single.completeError(StateError('readiness'));
      await tester.pump();
      await tester.pump();
      expect(_homeText('Public Rising'), findsOneWidget);
      expect(find.byKey(const ValueKey('home-initial-shell')), findsNothing);

      home
        ..holdTopGenres = true
        ..holdForYou = true
        ..holdTopInGenre = true;
      final refresh = tester
          .widget<MbPullToRefresh>(find.byType(MbPullToRefresh))
          .onRefresh();
      await tester.pump();

      expect(find.byKey(const ValueKey('home-initial-shell')), findsNothing);
      expect(_homeText('Public Rising'), findsOneWidget);
      expect(home.readinessRequests, hasLength(2));
      expect(home.topGenreRequests, hasLength(2));

      home.readinessRequests[1].complete(_ready);
      home.topGenreRequests.last.complete([_genre(7, 'Upgraded Genre')]);
      await tester.pump();
      await tester.pump();

      expect(_forYouRail, findsOneWidget);
      expect(_topGenreRail(7), findsOneWidget);
      expect(home.forYouRequests, hasLength(1));
      expect(home.topInGenreRequests, hasLength(1));

      home.forYouRequests.single.complete([_series('Upgraded For You')]);
      home.topInGenreRequests.single.completer.complete(const []);
      await refresh;
    });

    testWidgets('auth context change clears previous For You content', (
      tester,
    ) async {
      home.readyBatchLabels.add('Account A For You');
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      home.readinessRequests.single.complete(_ready);
      await tester.pumpAndSettle();
      expect(_homeText('Account A For You'), findsOneWidget);

      home.holdForYou = true;
      auth.userId = 'user-b';
      auth.notifyAuthChanged();
      await tester.pump();
      home.readinessRequests[1].complete(_ready);
      await tester.pump();
      await tester.pump();

      expect(_homeText('Account A For You'), findsNothing);
      expect(_forYouRail, findsOneWidget);
      expect(home.forYouRequests, hasLength(1));

      home.forYouRequests.single.complete([_series('Account B For You')]);
      await tester.pump();
      expect(_homeText('Account A For You'), findsNothing);
      expect(_homeText('Account B For You'), findsOneWidget);
    });

    testWidgets(
      'public content renders while readiness and category metadata are pending',
      (tester) async {
        home
          ..immediateRising = [_series('Fast Rising')]
          ..holdTopGenres = true
          ..readyBatchLabels.add('For You');
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        await tester.pump();

        expect(find.byKey(const ValueKey('home-initial-shell')), findsNothing);
        expect(
          find.byKey(const ValueKey('home-established-content')),
          findsOneWidget,
        );
        expect(_homeText('Fast Rising'), findsOneWidget);
        expect(_forYouRail, findsNothing);
        home.readinessRequests.single.complete(_ready);
        home.topGenreRequests.single.complete([_genre(1, 'Action')]);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('home-initial-shell')), findsNothing);
        expect(
          find.byKey(const ValueKey('home-established-content')),
          findsOneWidget,
        );
        expect(_forYouRail, findsOneWidget);
        expect(find.text('Fast Rising'), findsOneWidget);
      },
    );

    testWidgets(
      'a fast public rail renders once structure is ready while another is pending',
      (tester) async {
        home
          ..immediateHiddenGems = [_series('Fast Hidden Gem')]
          ..holdRising = true
          ..readyBatchLabels.add('For You');
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        home.readinessRequests.single.complete(_ready);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        expect(home.risingRequests.single.isCompleted, isFalse);
        expect(_homeText('Fast Hidden Gem'), findsOneWidget);
      },
    );

    testWidgets('confirmed cold profile keeps For You absent', (tester) async {
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      home.readinessRequests.single.complete(
        const ForYouReadiness(
          coldStart: true,
          profileStale: false,
          libraryCount: 0,
        ),
      );
      await tester.pumpAndSettle();

      expect(_forYouRail, findsNothing);
    });

    testWidgets(
      'ready For You occupies its final location before its content resolves',
      (tester) async {
        home
          ..holdForYou = true
          ..holdTopInGenre = true;
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        home.readinessRequests.single.complete(_ready);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(home.forYouRequests, hasLength(1));
        expect(_forYouRail, findsOneWidget);
        expect(_topGenreRail(1), findsOneWidget);
      },
    );

    testWidgets(
      'top genre names and positions establish before their series complete',
      (tester) async {
        home
          ..holdTopInGenre = true
          ..readyBatchLabels.add('For You');
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        home.readinessRequests.single.complete(_ready);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(home.topInGenreRequests, hasLength(3));
        expect(
          home.topInGenreRequests.map((request) => request.tagId),
          unorderedEquals([1, 2, 3]),
        );
        expect(_topGenreRail(1), findsOneWidget);
        expect(_topGenreRail(2), findsOneWidget);
      },
    );

    testWidgets('stale structure metadata cannot affect a newer generation', (
      tester,
    ) async {
      home
        ..holdTopGenres = true
        ..holdTopInGenre = true
        ..readyBatchLabels.add('Current For You');
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      await tester.pump();

      auth.userId = 'user-b';
      auth.notifyAuthChanged();
      await tester.pump();
      expect(home.readinessRequests, hasLength(2));
      expect(home.topGenreRequests, hasLength(2));

      home.readinessRequests[1].complete(_ready);
      home.topGenreRequests[1].complete([_genre(2, 'Current Genre')]);
      await tester.pump();
      await tester.pump();
      expect(_topGenreRail(2), findsOneWidget);
      expect(find.text('Current For You'), findsOneWidget);

      home.readinessRequests[0].complete(_ready);
      home.topGenreRequests[0].complete([_genre(1, 'Stale Genre')]);
      await tester.pump();
      await tester.pump();
      expect(find.text('Stale Genre'), findsNothing);
      expect(find.text('Current For You'), findsOneWidget);
    });

    testWidgets(
      'settled Trending is visible while readiness and Rising are pending',
      (tester) async {
        home
          ..immediateTrending = [_series('Fast Trending')]
          ..holdRising = true;
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(home.readinessRequests.single.isCompleted, isFalse);
        expect(home.risingRequests.single.isCompleted, isFalse);
        expect(_homeText('Fast Trending'), findsOneWidget);
      },
    );

    testWidgets('top-genre content latency does not hold public rail results', (
      tester,
    ) async {
      home
        ..immediateHiddenGems = [_series('Fast Hidden Gem')]
        ..immediateTopGenres = [_genre(1, 'Action')]
        ..holdTopInGenre = true
        ..readyBatchLabels.add('Unused');
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      home.readinessRequests.single.complete(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      expect(home.topInGenreRequests, hasLength(1));
      expect(_homeText('Fast Hidden Gem'), findsOneWidget);
    });

    testWidgets(
      'Home refresh reconciles the captured Library alongside its rails',
      (tester) async {
        final library = _HomeLibraryRefresh();
        await getIt.unregister<LibraryService>();
        getIt.registerSingleton<LibraryService>(library);
        auth.libraryLease = testLibraryLease;
        home.immediateRising = [_series('Before')];
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        home.readinessRequests.single.complete(null);
        await tester.pumpAndSettle();
        home.immediateRising = [_series('After')];
        var completed = false;
        final refresh = tester
            .widget<MbPullToRefresh>(find.byType(MbPullToRefresh))
            .onRefresh()
            .then((_) => completed = true);
        expect(library.leases, [testLibraryLease]);
        home.readinessRequests[1].complete(null);
        await tester.pumpAndSettle();
        expect(find.text('After'), findsOneWidget);
        expect(completed, isFalse);
        library.completion.complete();
        await refresh;
        expect(completed, isTrue);
      },
    );

    for (final (discovery, expectedSort) in [
      (HomeDiscovery.topIn, 'score_desc'),
      (HomeDiscovery.trending, 'trending_7d'),
      (HomeDiscovery.newReleases, 'published_start_date_desc'),
    ]) {
      testWidgets(
        '${discovery.name} prefetch preserves its query and appends rows',
        (tester) async {
          final controller = HomeController(home, auth);
          addTearDown(controller.dispose);
          home.readinessRequests.single.complete(_cold);
          final topIn = discovery == HomeDiscovery.topIn;
          await tester.pumpWidget(
            MaterialApp(
              home: HomeDiscoveryScreen(
                home: controller,
                discovery: discovery,
                category: topIn ? _genre(1, 'Action') : null,
              ),
            ),
          );
          expect(home.catalogueRequests, hasLength(1));
          final first = home.catalogueRequests.single;
          expect(first.sort, expectedSort);
          expect(first.category, topIn ? 1 : null);
          expect(
            first.releaseDates.isNotEmpty,
            discovery == HomeDiscovery.newReleases,
          );
          first.completion.complete(
            HomeCataloguePage([_series('Original release')], true, nextPage: 2),
          );
          await tester.pump();
          await tester.pump();
          expect(home.catalogueRequests, hasLength(2));
          final next = home.catalogueRequests.last;
          expect(next.page, 2);
          expect(next.sort, first.sort);
          expect(next.category, first.category);
          expect(next.releaseDates, first.releaseDates);
          BrowseResultsList grid() =>
              tester.widget(find.byType(BrowseResultsList));
          final padding = grid().extraBottomPadding;
          expect(grid().isLoading, isFalse);
          expect(find.byType(CircularProgressIndicator), findsNothing);
          next.completion.complete(
            HomeCataloguePage([
              _series('Original release'),
              _series('Following release'),
            ], false),
          );
          await tester.pumpAndSettle();
          expect(grid().results.map((item) => item.id), [
            'Original release',
            'Following release',
          ]);
          expect(grid().extraBottomPadding, padding);
          expect(find.text('recommendations_load_more'), findsNothing);
          expect(home.catalogueRequests, hasLength(2));
        },
      );
    }

    testWidgets(
      'short offline Home pulls and shares the existing Retry probe',
      (tester) async {
        auth
          ..loggedIn = false
          ..userId = null;
        await tester.binding.setSurfaceSize(const Size(800, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        var risingRequests = 0;
        var probes = 0;
        var online = false;
        final health = BackendHealthService(
          client: MockClient((_) async {
            probes++;
            return http.Response('', online ? 404 : 503);
          }),
          failureThreshold: 1,
        );
        await getIt.unregister<BackendHealthService>();
        getIt.registerSingleton(
          health,
          dispose: (service) => service.dispose(),
        );
        final service = HomeService(
          auth: auth,
          client: MockClient((request) async {
            if (request.url.path.endsWith('/rising')) {
              risingRequests++;
              return http.Response('{"data":[]}', 200);
            }
            if (!online) throw http.ClientException('offline');
            return http.Response('{"data":[]}', 200);
          }),
        );
        await tester.pumpWidget(
          MaterialApp(
            builder: (_, child) => Column(
              children: [
                const BackendHealthBanner(),
                Expanded(child: child!),
              ],
            ),
            home: HomeScreen(homeService: service),
          ),
        );
        await tester.pumpAndSettle();
        health.reportServerFailure(context: 'mock offline', immediate: true);
        await tester.pumpAndSettle();
        expect(health.isDown, isTrue);
        bool risingFailed() => tester
            .widgetList<HomeRail>(find.byType(HomeRail))
            .singleWhere((rail) => rail.title == 'rising_in_libraries')
            .failed;
        expect(risingFailed(), isFalse);
        final feed = find.byKey(const PageStorageKey('home-feed'));
        final position = tester.widget<ListView>(feed).controller!.position;
        expect(position.maxScrollExtent, 0);
        expect(position.physics.shouldAcceptUserOffset(position), isTrue);
        final before = risingRequests;
        await tester.drag(feed, const Offset(0, 430));
        await tester.pumpAndSettle();
        expect(risingFailed(), isTrue);
        expect(risingRequests, before);
        expect(probes, 0);

        online = true;
        await tester.tap(find.text('RETRY'));
        await tester.pumpAndSettle();
        expect(probes, 1);
        expect(risingRequests, before + 1);
        expect(health.isDown, isFalse);
      },
    );

    testWidgets(
      'disconnect releases the gesture while held work remains coalesced',
      (tester) async {
        final library = _HomeLibraryRefresh();
        await getIt.unregister<LibraryService>();
        getIt.registerSingleton<LibraryService>(library);
        auth.libraryLease = testLibraryLease;
        home.immediateRising = [_series('Cached during disconnect')];
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        home.readinessRequests.single.complete(_cold);
        await tester.pumpAndSettle();
        home.holdRising = true;
        final refresh = tester.widget<MbPullToRefresh>(
          find.byType(MbPullToRefresh),
        );
        var settled = false;
        final first = refresh.onRefresh().then((_) => settled = true);
        final joined = refresh.onRefresh();
        await tester.pump();
        expect(settled, isFalse);
        expect(home.risingRequests, hasLength(1));

        final health = getIt<BackendHealthService>();
        health.reportServerFailure(context: 'mock disconnect', immediate: true);
        await tester.pump();
        expect(settled, isTrue);
        await Future.wait([first, joined]);
        expect(find.text('Cached during disconnect'), findsOneWidget);
        expect(library.leases, [testLibraryLease]);
        expect(find.text('home_refresh_pending'), findsOneWidget);

        health.reportSuccess();
        final recovered = refresh.onRefresh();
        home.risingRequests.single.completeError(
          StateError('offline response'),
        );
        await tester.pump();
        expect(home.risingRequests, hasLength(2));
        home.risingRequests.last.complete([
          _series('Recovered after disconnect'),
        ]);
        home.readinessRequests.last.complete(_cold);
        await tester.pump();
        expect(library.leases, [testLibraryLease]);
        library.completion.complete();
        await recovered;
        await tester.pumpAndSettle();
        expect(find.text('Recovered after disconnect'), findsOneWidget);
        expect(find.text('home_refresh_pending'), findsNothing);
      },
    );

    testWidgets(
      'held reconciliation reaches the deadline and a second refresh joins',
      (tester) async {
        final library = _HomeLibraryRefresh();
        await getIt.unregister<LibraryService>();
        getIt.registerSingleton<LibraryService>(library);
        auth.libraryLease = testLibraryLease;
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        home.readinessRequests.single.complete(_cold);
        await tester.pumpAndSettle();

        final refresh = tester.widget<MbPullToRefresh>(
          find.byType(MbPullToRefresh),
        );
        var active = true;
        final first = refresh.onRefresh().then((_) => active = false);
        home.readinessRequests.last.complete(_cold);
        await tester.pump(const Duration(seconds: 7));
        expect(active, isTrue);
        await tester.pump(const Duration(seconds: 1));
        expect(active, isFalse);
        await first;
        expect(find.text('home_refresh_pending'), findsOneWidget);

        final readinessCalls = home.readinessRequests.length;
        final second = refresh.onRefresh();
        await tester.pump();
        expect(home.readinessRequests, hasLength(readinessCalls));
        expect(library.leases, [testLibraryLease]);
        library.completion.complete();
        await second;
        await tester.pumpAndSettle();
        expect(find.text('home_refresh_pending'), findsNothing);
      },
    );

    for (final signedIn in [false, true]) {
      testWidgets(
        'Home requests five public Stacks and keeps their section order (signed in: $signedIn)',
        (tester) async {
          auth
            ..loggedIn = signedIn
            ..userId = signedIn ? 'user-a' : null;
          final requests = <http.Request>[];
          final reader = PublicStackReader(
            rateLimit: RateLimitCoordinator(
              stackAdmissionSpacing: Duration.zero,
            ),
            client: MockClient((request) async {
              requests.add(request);
              return http.Response(
                jsonEncode({
                  'status': 200,
                  'pagination': {
                    'page': 1,
                    'limit': 5,
                    'count': 1,
                    'next': null,
                  },
                  'data': [
                    {
                      'id': 77,
                      'title': 'Public Stack fixture',
                      'owner': {'id': 'reader', 'name': 'Fixture Reader'},
                      'visibility': 'public',
                      'content_rating': 'safe',
                      'is_spoiler': false,
                      'entry_count': 6,
                      'save_count': 3,
                      'vote_count': 1,
                      'covers': [],
                    },
                  ],
                }),
                200,
              );
            }),
          );
          await tester.pumpWidget(
            MaterialApp(
              home: HomeScreen(homeService: home, publicStacks: reader),
            ),
          );
          if (signedIn) home.readinessRequests.single.complete(_cold);
          await tester.pumpAndSettle();

          final request = requests.single;
          expect(request.url.path, '/v2/stacks/search');
          expect(request.url.queryParameters['limit'], '5');
          expect(
            request.url.queryParameters['sort_by'],
            'first_published_at_desc',
          );
          expect(request.headers, isNot(contains('authorization')));
          expect(find.text('Public Stack fixture'), findsOneWidget);
          expect(find.text('Fixture Reader'), findsOneWidget);
          expect(
            tester.getTopLeft(find.text('TRENDING')).dy,
            lessThan(
              tester
                  .getTopLeft(
                    find.text(
                      LocalizationService()
                          .translate('collection_stacks')
                          .toUpperCase(),
                    ),
                  )
                  .dy,
            ),
          );
          expect(
            tester
                .getTopLeft(
                  find.text(
                    LocalizationService()
                        .translate('collection_stacks')
                        .toUpperCase(),
                  ),
                )
                .dy,
            lessThan(tester.getTopLeft(find.text('RISING_IN_LIBRARIES')).dy),
          );
        },
      );
    }

    testWidgets('refresh keeps existing rail content while replacement loads', (
      tester,
    ) async {
      home
        ..immediateRising = [_series('Existing Rising')]
        ..readyBatchLabels.add('For You');
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      home.readinessRequests.single.complete(_ready);
      await tester.pumpAndSettle();
      expect(find.text('Existing Rising'), findsOneWidget);

      home.holdRising = true;
      final refresh = tester
          .widget<MbPullToRefresh>(find.byType(MbPullToRefresh))
          .onRefresh();
      await tester.pump();

      expect(find.text('Existing Rising'), findsOneWidget);
      expect(home.risingRequests.single.isCompleted, isFalse);

      home.risingRequests.single.complete([_series('Replacement Rising')]);
      home.readinessRequests[1].complete(_ready);
      await refresh;
      await tester.pumpAndSettle();
      expect(find.text('Replacement Rising'), findsOneWidget);
    });

    testWidgets('refresh preserves the established section structure', (
      tester,
    ) async {
      home
        ..holdTopInGenre = true
        ..readyBatchLabels.addAll(['For You', 'Refreshed For You']);
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      home.readinessRequests.single.complete(_ready);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_topGenreRail(1), findsOneWidget);

      for (final request in home.topInGenreRequests) {
        request.completer.complete(const []);
      }
      await tester.pumpAndSettle();
      home.immediateTopGenres = [_genre(99, 'Science')];
      final refresh = tester
          .widget<MbPullToRefresh>(find.byType(MbPullToRefresh))
          .onRefresh();
      await tester.pump();

      expect(_topGenreRail(1), findsOneWidget);
      expect(_topGenreRail(99), findsNothing);

      home.readinessRequests[1].complete(_ready);
      await tester.pump();
      for (final request in home.topInGenreRequests.skip(3)) {
        request.completer.complete(const []);
      }
      await refresh;
    });

    testWidgets(
      'stale public results cannot overwrite newer content preferences',
      (tester) async {
        home.holdRising = true;
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        await tester.pump();
        expect(home.risingRequests, hasLength(1));

        final previous = List<String>.of(SettingsManager().contentPreferences);
        await SettingsManager().setContentPreferences(['safe']);
        addTearDown(() => SettingsManager().setContentPreferences(previous));
        await tester.pump();
        expect(home.risingRequests, hasLength(2));

        home.readinessRequests.single.complete(null);
        await tester.pump();
        home.risingRequests[1].complete([_series('Current Rising')]);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Current Rising'), findsOneWidget);

        home.risingRequests[0].complete([_series('Stale Rising')]);
        await tester.pumpAndSettle();
        expect(find.text('Current Rising'), findsOneWidget);
        expect(find.text('Stale Rising'), findsNothing);
      },
    );

    testWidgets('rapid Trending changes apply only request B', (tester) async {
      home
        ..readyBatchLabels.add('For You')
        ..immediateTrending = [_series('Initial Trending')];
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      home.readinessRequests.single.complete(_ready);
      await tester.pumpAndSettle();

      home.holdTrending = true;
      var section = tester.widget<HomeTrendingSection>(
        find.byType(HomeTrendingSection),
      );
      section.onTypeChanged('manga');
      await tester.pump();
      section = tester.widget<HomeTrendingSection>(
        find.byType(HomeTrendingSection),
      );
      section.onWindowChanged(30);
      await tester.pump();

      expect(home.trendingRequests, hasLength(2));
      expect(home.trendingRequests[0].type, 'manga');
      expect(home.trendingRequests[0].window, 7);
      expect(home.trendingRequests[1].type, 'manga');
      expect(home.trendingRequests[1].window, 30);

      home.trendingRequests[1].completer.complete([_series('Trending B')]);
      await tester.pumpAndSettle();
      home.trendingRequests[0].completer.complete([_series('Trending A')]);
      await tester.pumpAndSettle();

      expect(find.text('Trending B'), findsOneWidget);
      expect(find.text('Trending A'), findsNothing);
    });

    testWidgets('targeted Trending reload supersedes older full-load result', (
      tester,
    ) async {
      home
        ..readyBatchLabels.add('For You')
        ..holdTrending = true;
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      home.readinessRequests.single.complete(_ready);
      await tester.pump();
      expect(home.trendingRequests, hasLength(1));

      final section = tester.widget<HomeTrendingSection>(
        find.byType(HomeTrendingSection),
      );
      section.onTypeChanged('manga');
      await tester.pump();
      expect(home.trendingRequests, hasLength(2));

      home.trendingRequests[1].completer.complete([
        _series('Targeted Trending'),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Targeted Trending'), findsOneWidget);

      home.trendingRequests[0].completer.complete([_series('Full Trending')]);
      await tester.pumpAndSettle();
      expect(find.text('Targeted Trending'), findsOneWidget);
      expect(find.text('Full Trending'), findsNothing);
    });

    testWidgets(
      'manual refresh coalesces with the current Trending selection',
      (tester) async {
        home
          ..readyBatchLabels.addAll(['Initial For You', 'New For You'])
          ..immediateTrending = [_series('Initial Trending')];
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(homeService: home)),
        );
        home.readinessRequests.single.complete(_ready);
        await tester.pumpAndSettle();

        home.holdTrending = true;
        final section = tester.widget<HomeTrendingSection>(
          find.byType(HomeTrendingSection),
        );
        section.onTypeChanged('manga');
        await tester.pump();
        expect(home.trendingRequests, hasLength(1));

        final refresh = tester
            .widget<MbPullToRefresh>(find.byType(MbPullToRefresh))
            .onRefresh();
        await tester.pump();
        expect(home.readinessRequests, hasLength(2));
        expect(home.trendingRequests, hasLength(1));

        home.trendingRequests.single.completer.complete([
          _series('Selected Trending'),
        ]);
        home.readinessRequests.last.complete(_ready);
        await refresh;
        await tester.pumpAndSettle();
        expect(find.text('Selected Trending'), findsOneWidget);
      },
    );

    testWidgets('stale Trending failure cannot clear newer loading or data', (
      tester,
    ) async {
      home
        ..readyBatchLabels.add('For You')
        ..immediateTrending = [_series('Initial Trending')];
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      home.readinessRequests.single.complete(_ready);
      await tester.pumpAndSettle();

      home.holdTrending = true;
      var section = tester.widget<HomeTrendingSection>(
        find.byType(HomeTrendingSection),
      );
      section.onTypeChanged('manga');
      await tester.pump();
      section = tester.widget<HomeTrendingSection>(
        find.byType(HomeTrendingSection),
      );
      section.onWindowChanged(30);
      await tester.pump();

      home.trendingRequests[0].completer.completeError(
        StateError('stale failure'),
      );
      await tester.pump();
      section = tester.widget<HomeTrendingSection>(
        find.byType(HomeTrendingSection),
      );
      expect(section.loading, isTrue);

      home.trendingRequests[1].completer.complete([
        _series('Current Trending'),
      ]);
      await tester.pumpAndSettle();
      section = tester.widget<HomeTrendingSection>(
        find.byType(HomeTrendingSection),
      );
      expect(section.loading, isFalse);
      expect(find.text('Current Trending'), findsOneWidget);
    });

    testWidgets('current Trending failure clears loading and later succeeds', (
      tester,
    ) async {
      home
        ..readyBatchLabels.add('For You')
        ..immediateTrending = [_series('Initial Trending')];
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      home.readinessRequests.single.complete(_ready);
      await tester.pumpAndSettle();

      home.holdTrending = true;
      var section = tester.widget<HomeTrendingSection>(
        find.byType(HomeTrendingSection),
      );
      section.onTypeChanged('manga');
      await tester.pump();
      home.trendingRequests.single.completer.completeError(
        StateError('current failure'),
      );
      await tester.pumpAndSettle();
      section = tester.widget<HomeTrendingSection>(
        find.byType(HomeTrendingSection),
      );
      expect(section.loading, isFalse);
      expect(find.text('Initial Trending'), findsNothing);
      expect(section.failed, isTrue);

      section.onWindowChanged(30);
      await tester.pump();
      home.trendingRequests[1].completer.complete([
        _series('Recovered Trending'),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Recovered Trending'), findsOneWidget);
    });

    testWidgets('disposal ignores late targeted Trending completion', (
      tester,
    ) async {
      home
        ..readyBatchLabels.add('For You')
        ..immediateTrending = [_series('Initial Trending')];
      await tester.pumpWidget(MaterialApp(home: HomeScreen(homeService: home)));
      home.readinessRequests.single.complete(_ready);
      await tester.pumpAndSettle();

      home.holdTrending = true;
      final section = tester.widget<HomeTrendingSection>(
        find.byType(HomeTrendingSection),
      );
      section.onTypeChanged('manga');
      await tester.pump();
      final held = home.trendingRequests.single.completer;

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      held.complete([_series('Too Late Trending')]);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Too Late Trending'), findsNothing);
    });
  });
}
