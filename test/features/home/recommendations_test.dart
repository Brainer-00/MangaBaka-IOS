import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/database/database.dart'
    show LibraryCacheLease;
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_search_service.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/features/series/widgets/entry_list_item.dart';
import 'package:mangabaka_app/features/browse/widgets/results/browse_results_list.dart';
import 'package:mangabaka_app/features/home/screens/home_screen.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/features/home/screens/recommendations_screen.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/profile/models/mb_profile.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/metadata_service.dart';
import 'package:mangabaka_app/features/series/widgets/title_card_metadata.dart';
import 'package:mangabaka_app/shared/widgets/floating_search_action.dart';
import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends ChangeNotifier implements ProfileAuthService {
  String? owner = 'fixture-a';

  @override
  int sessionGeneration = 0;

  @override
  bool get isLoggedIn => owner != null;

  @override
  LibraryCacheLease? get libraryLease => null;

  @override
  bool get canReadLibrary => isLoggedIn && libraryReadable;

  bool libraryReadable = true;

  @override
  int libraryAuthorizationGeneration = 0;

  void setLibraryRead(bool allowed) {
    libraryReadable = allowed;
    libraryAuthorizationGeneration++;
    notifyListeners();
  }

  @override
  MbProfile? get cachedProfile => owner == null
      ? null
      : MbProfile(id: owner!, role: 'user', scopes: const []);

  @override
  Future<String> getValidAccessToken() async => 'fixture-token';

  void replace(String? value) {
    owner = value;
    sessionGeneration++;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

http.Response _page(
  List<int> ids, {
  int page = 1,
  int? count,
  bool next = false,
  bool cold = false,
}) => http.Response(
  jsonEncode({
    'status': 200,
    'results': [
      for (final id in ids) {'id': id, 'score': 0.93, 'media_type': 'manga'},
    ],
    'pagination': {
      'count': count ?? ids.length,
      'page': page,
      'limit': 50,
      'next': next ? 'https://untrusted.invalid/next?page=${page + 1}' : null,
      'previous': null,
    },
    'profile_stale': false,
    'cold_start': cold,
  }),
  200,
);

http.Response _batch(Iterable<String> ids) => http.Response(
  jsonEncode({
    'status': 200,
    'data': [
      for (final id in ids)
        {
          'id': int.parse(id),
          'title': 'Title $id',
          'content_rating': 'safe',
          'rating': 78.5,
        },
    ],
  }),
  200,
);

class _FilterMetadata extends Fake implements SeriesSearchService {
  @override
  Future<List<Map<String, dynamic>>> getGenres() async => [];

  @override
  Future<List<Map<String, dynamic>>> getTags() async => [];
}

void main() {
  late _Auth auth;

  setUp(() async {
    await resetServiceLocator();
    SharedPreferences.setMockInitialValues({});
    SettingsManager.resetForTesting();
    auth = _Auth();
    getIt.registerSingleton<ProfileAuthService>(auth);
    getIt.registerSingleton<MetadataService>(MetadataService());
  });

  tearDown(() async {
    await resetServiceLocator();
    auth.dispose();
  });

  testWidgets(
    'scrolling prefetches without changing recommendation rows or padding',
    (tester) async {
      final pages = <int>[];
      final held = Completer<http.Response>();
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          final uri = request.url;
          if (uri.path.endsWith('/batch')) {
            return _batch(uri.queryParametersAll['id']!);
          }
          final page = int.parse(uri.queryParameters['page']!);
          pages.add(page);
          return page == 1
              ? _page(List.generate(50, (i) => i + 1), count: 51, next: true)
              : held.future;
        }),
      );
      addTearDown(service.dispose);
      await tester.pumpWidget(
        MaterialApp(home: RecommendationsScreen(service: service)),
      );
      await tester.pumpAndSettle();
      BrowseResultsList grid() => tester.widget(find.byType(BrowseResultsList));
      final scroll = grid().scrollController;
      final padding = grid().extraBottomPadding;
      expect(pages, [1]);
      scroll.jumpTo(scroll.position.maxScrollExtent - 90);
      await tester.pump();
      scroll.jumpTo(scroll.position.maxScrollExtent - 24);
      await tester.pumpAndSettle();
      expect(pages, [1, 2]);
      expect(grid().isLoading, isFalse);
      expect(grid().extraBottomPadding, padding);
      expect(grid().results, hasLength(50));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final offset = scroll.offset;
      held.complete(_page([51], page: 2, count: 51));
      await tester.pumpAndSettle();
      expect(
        grid().results.map((item) => item.id),
        List.generate(51, (i) => '${i + 1}'),
      );
      expect(scroll.offset, closeTo(offset, 1));
      expect(grid().extraBottomPadding, padding);
      expect(find.text('recommendations_load_more'), findsNothing);
    },
  );

  test(
    'reads personalized pages and hydrates only deduplicated missing IDs',
    () async {
      final requests = <http.Request>[];
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          requests.add(request);
          final uri = request.url;
          if (uri.path.endsWith('/batch')) {
            return _batch(uri.queryParametersAll['id']!);
          }
          return uri.queryParameters['page'] == '1'
              ? _page([8, 7], count: 4, next: true)
              : _page([7, 6], page: 2, count: 4);
        }),
      );
      addTearDown(service.dispose);
      final filters = SearchFilters(
        contentRating: ['safe'],
        type: ['manga', 'novel'],
        staff: ['Fixture Person'],
        sortBy: 'score_asc',
      );
      final first = (await service.fetchRecommendations(
        query: 'fixture',
        filters: filters,
        page: 1,
      ))!;
      final second = (await service.fetchRecommendations(
        query: 'fixture',
        filters: filters,
        page: 2,
      ))!;
      expect(first.items.map((value) => value.id), ['8', '7']);
      expect(first.items.first.rating, '78.5');
      expect(first.count, 4);
      expect(first.hasNext, isTrue);
      expect(second.hasNext, isFalse);
      expect(requests.map((request) => request.url.host).toSet(), {
        'api.mangabaka.org',
      });
      expect(requests.first.url.queryParametersAll['type'], ['manga', 'novel']);
      expect(requests.first.url.queryParameters['staff'], 'Fixture Person');
      expect(requests.first.url.queryParameters['sort_by'], 'score_asc');
      expect(requests.first.url.queryParameters['q'], 'fixture');
      expect(requests.last.url.queryParametersAll['id'], ['6']);
      expect(requests.last.headers['authorization'], isNull);

      await service.fetchRecommendations(
        query: 'fixture',
        filters: filters,
        page: 1,
      );
      expect(requests, hasLength(4));
      auth.replace('fixture-b');
      await service.fetchRecommendations(
        query: 'fixture',
        filters: filters,
        page: 1,
      );
      expect(
        requests,
        hasLength(5),
      ); // Personalized data reloaded, catalogue reused.
      auth.replace(null);
      expect(
        await service.fetchRecommendations(
          query: '',
          filters: filters,
          page: 1,
        ),
        isNull,
      );
    },
  );

  test('empty global intersection completes without a request', () async {
    await SettingsManager().setContentPreferences(['safe']);
    final service = HomeService(
      auth: auth,
      client: MockClient((_) async {
        fail('An incompatible content filter must not hit the API');
      }),
    );
    addTearDown(service.dispose);
    final result = await service.fetchRecommendations(
      query: '',
      filters: SearchFilters(contentRating: ['pornographic']),
      page: 1,
    );
    expect(result?.count, 0);
    expect(result?.items, isEmpty);
  });

  test(
    'nullable filters clear independently and serialize verified identifiers',
    () {
      final filters = SearchFilters(
        isLicensed: true,
        hasAnime: false,
        publishedYearUpper: 2260,
        publishedEndUpper: '2025-06',
        availableLanguage: ['es-la'],
        originalLanguage: ['ja'],
        publisher: ['Publisher'],
        staff: ['Creator'],
        chaptersLower: 3.5,
        volumesUpper: 7,
        contentRatingNot: ['erotica'],
        tag: ['1', '2'],
        tagNot: ['3'],
        tagMode: 'or',
      ).copyWith(isLicensed: false, publishedYearUpper: null);
      expect(filters.toMap(), {
        'tag': ['1', '2'],
        'tag_not': ['3'],
        'staff': 'Creator',
        'publisher': 'Publisher',
        'published_end_date_upper': '2025-06',
        'chapters_lower': 3.5,
        'volumes_upper': 7,
        'available_language': ['es-la'],
        'original_language': ['ja'],
        'not_content_rating': ['erotica'],
        'is_licensed': false,
        'has_anime': false,
        'tag_mode': 'or',
      });
      expect(
        filters.copyWith(isLicensed: null, chaptersLower: null).isLicensed,
        isNull,
      );
      expect(
        filters.copyWith(publishedEndUpper: null).publishedEndUpper,
        isNull,
      );
      expect(SearchFilters().toMap(), isEmpty);
    },
  );

  test('relevance and raw source scores cannot supply a public rating', () {
    final related = Series.fromRecommendationJson({'id': 1, 'score': 0.98});
    expect(related.rating, isEmpty);
    final series = Series.fromSimilarJson({
      'id': 1,
      'rating': 79.5,
      'source': {
        'example': {'rating_normalized': 99},
      },
    });
    expect(series.rating, '79.5');
    expect(
      TitleCardRating(
        series: series,
        tracking: (entry: null, absenceVerified: false),
      ).value,
      isNull,
    );
    expect(
      TitleCardRating(
        series: series,
        tracking: (entry: null, absenceVerified: true),
      ).value,
      79.5,
    );
  });

  testWidgets(
    'floating search moves above the keyboard and clearing keeps the selected format',
    (tester) async {
      final requests = <Uri>[];
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          requests.add(request.url);
          if (request.url.path.endsWith('/batch')) {
            return _batch(request.url.queryParametersAll['id']!);
          }
          return _page(List.generate(22, (index) => index + 1));
        }),
      );
      addTearDown(service.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 735);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      tester.view.padding = const FakeViewPadding(right: 16, bottom: 28);
      addTearDown(tester.view.resetPadding);
      await tester.pumpWidget(
        MaterialApp(home: RecommendationsScreen(service: service)),
      );
      await tester.pumpAndSettle();

      final action = find.byType(FloatingSearchAction);
      expect(find.byType(TextField), findsNothing);
      expect(tester.getSize(action), const Size.square(60));
      final original = tester.getBottomRight(action);
      expect(original.dx, lessThanOrEqualTo(320 - 16));
      expect(original.dy, lessThan(735 - 28));
      final topAction = find.byType(ScrollToTopAction);
      expect(topAction, findsNothing);
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -350));
      await tester.pumpAndSettle();
      expect(tester.getBottomRight(action), original);
      expect(tester.getSize(topAction), const Size.square(48));
      expect(tester.getCenter(topAction).dx, closeTo((320 - 16) / 2, 0.01));
      expect(find.byTooltip('scroll_to_top'), findsOneWidget);
      final arrow = find.descendant(
        of: topAction,
        matching: find.byType(IconButton),
      );
      final semantics = tester.ensureSemantics();
      try {
        await tester.pump();
        expect(
          tester.getSemantics(arrow).getSemanticsData().tooltip,
          'scroll_to_top',
        );
      } finally {
        semantics.dispose();
      }
      expect(
        tester.widget<IconButton>(arrow).style?.backgroundColor?.resolve({}),
        Colors.transparent,
      );
      expect(
        tester.getRect(topAction).overlaps(tester.getRect(action)),
        isFalse,
      );
      await tester.tap(topAction);
      await tester.pumpAndSettle();
      expect(topAction, findsNothing);
      final results = tester.widget<BrowseResultsList>(
        find.byType(BrowseResultsList),
      );
      expect(
        results.scrollController.offset,
        results.scrollController.position.minScrollExtent,
      );

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      results.scrollController.jumpTo(
        results.scrollController.position.maxScrollExtent,
      );
      await tester.pumpAndSettle();
      final finalCard = find.byWidgetPredicate(
        (widget) => widget is EntryListItem && widget.series.id == '22',
      );
      expect(finalCard, findsOneWidget);
      expect(
        tester.getBottomLeft(finalCard).dy,
        lessThan(tester.getTopLeft(topAction).dy),
      );
      expect(
        tester.getBottomLeft(finalCard).dy,
        lessThan(tester.getTopLeft(action).dy),
      );
      await tester.tap(topAction);
      expect(results.scrollController.offset, 0);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('filter_format'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('filter_format'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('type_manga').last);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue,
      );
      expect(tester.testTextInput.isVisible, isTrue);
      expect(
        find.descendant(of: action, matching: find.byIcon(Icons.close_rounded)),
        findsOneWidget,
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 275);
      await tester.pumpAndSettle();
      expect(tester.getBottomRight(action).dy, lessThan(735 - 275));
      results.scrollController.jumpTo(100);
      await tester.pumpAndSettle();
      expect(topAction, findsNothing);
      await tester.enterText(find.byType(TextField), 'title');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(
        requests.where((uri) => uri.queryParameters['q'] == 'title'),
        hasLength(1),
      );
      final resultScroll = find.descendant(
        of: find.byType(BrowseResultsList),
        matching: find.byType(Scrollable),
      );
      await tester.drag(resultScroll.first, const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'title',
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isFalse,
      );
      expect(tester.widget<FloatingSearchAction>(action).active, isTrue);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(
        find.descendant(
          of: action,
          matching: find.byIcon(Icons.search_rounded),
        ),
        findsOneWidget,
      );
      expect(
        requests
            .lastWhere((uri) => uri.path.endsWith('/recommendations'))
            .queryParameters['type'],
        'manga',
      );
      tester.view.resetViewInsets();
      await tester.tap(action);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.drag(resultScroll.first, const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(tester.widget<FloatingSearchAction>(action).active, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'publisher draft only refreshes personalized results on sheet Apply',
    (tester) async {
      final recommendationQueries = <Uri>[];
      final publisherQueries = <Uri>[];
      getIt.registerSingleton<SeriesSearchService>(_FilterMetadata());
      final publishers = PublisherSearchService(
        client: MockClient((request) async {
          publisherQueries.add(request.url);
          return http.Response(
            '{"data":[{"id":17,"name":"Fixture Press"}]}',
            200,
          );
        }),
      );
      addTearDown(publishers.dispose);
      getIt.registerSingleton<PublisherSearchService>(publishers);
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          if (request.url.path.endsWith('/batch')) {
            return _batch(request.url.queryParametersAll['id']!);
          }
          recommendationQueries.add(request.url);
          return _page([1]);
        }),
      );
      addTearDown(service.dispose);
      await tester.pumpWidget(
        MaterialApp(home: RecommendationsScreen(service: service)),
      );
      await tester.pumpAndSettle();
      expect(recommendationQueries, hasLength(1));
      await tester.tap(find.byTooltip('filters'));
      await tester.pumpAndSettle();
      final publisher = find.text('FILTER_PUBLISHER_NAME');
      await tester.ensureVisible(publisher);
      await tester.pumpAndSettle();
      await tester.tap(publisher);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'fixture');
      await tester.pump(const Duration(milliseconds: 301));
      await tester.pumpAndSettle();
      expect(publisherQueries.single.queryParameters['q'], 'fixture');
      await tester.tap(find.text('Fixture Press'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('apply'));
      await tester.pumpAndSettle();
      expect(recommendationQueries, hasLength(1));
      await tester.tap(find.text('APPLY'));
      await tester.pumpAndSettle();
      expect(recommendationQueries, hasLength(2));
      final applied = recommendationQueries.last;
      expect(applied.path, endsWith('/my/series/recommendations'));
      expect(applied.queryParametersAll['publisher_id'], ['17']);
    },
  );

  testWidgets('switching accounts fences late recommendation rows', (
    tester,
  ) async {
    final old = Completer<http.Response>();
    var count = 0;
    final service = HomeService(
      auth: auth,
      client: MockClient((request) async {
        if (request.url.path.endsWith('/batch')) {
          return _batch(request.url.queryParametersAll['id']!);
        }
        if (++count == 1) return old.future;
        return _page([8]);
      }),
    );
    addTearDown(service.dispose);
    await tester.pumpWidget(
      MaterialApp(home: RecommendationsScreen(service: service)),
    );
    await tester.pump();
    auth.replace('fixture-b');
    await tester.pumpAndSettle();
    expect(find.text('Title 8'), findsOneWidget);
    old.complete(_page([9]));
    await tester.pumpAndSettle();
    expect(find.text('Title 9'), findsNothing);
    auth.replace(null);
    await tester.pumpAndSettle();
    expect(find.text('Title 8'), findsNothing);
    expect(find.text('recommendations_signed_out'), findsOneWidget);
  });

  testWidgets(
    'Home view-all opens a personalized route and retains the previews order',
    (tester) async {
      final requests = <Uri>[];
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          final uri = request.url;
          requests.add(uri);
          if (uri.path.endsWith('/recommendations/status')) {
            return http.Response(
              '{"cold_start":false,"profile_stale":false,"library_count":10}',
              200,
            );
          }
          if (uri.path.endsWith('/recommendations')) {
            return uri.queryParameters['limit'] == '20'
                ? http.Response('{"results":[{"id":7},{"id":2}]}', 200)
                : _page([7, 2]);
          }
          if (uri.path.endsWith('/batch')) {
            return _batch(uri.queryParametersAll['id']!);
          }
          if (uri.path.endsWith('/top-genres')) {
            return http.Response('{"results":[]}', 200);
          }
          return http.Response('{"data":[]}', 200);
        }),
      );
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(homeService: service)),
      );
      await tester.pumpAndSettle();
      final rail = find.byKey(const ValueKey('home-for-you-rail'));
      expect(rail, findsOneWidget);
      expect(
        requests.where((uri) => uri.path.endsWith('/recommendations')),
        hasLength(1),
      );
      await tester.tap(
        find.descendant(
          of: rail,
          matching: find.byIcon(Icons.arrow_forward_rounded),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(RecommendationsScreen), findsOneWidget);
      final results = tester.widget<BrowseResultsList>(
        find.byType(BrowseResultsList),
      );
      expect(results.results.map((item) => item.id), ['7', '2']);
      expect(
        requests.where((uri) => uri.path.endsWith('/batch')),
        hasLength(1),
      );
    },
  );

  testWidgets(
    'Home clears the preview on permission loss and fences delayed hydration',
    (tester) async {
      final lateMetadata = Completer<http.Response>();
      var previews = 0;
      var publicRequests = 0;
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          final uri = request.url;
          if (uri.path.endsWith('/recommendations/status')) {
            return http.Response(
              '{"cold_start":false,"profile_stale":false}',
              200,
            );
          }
          if (uri.path.endsWith('/recommendations')) {
            return http.Response(
              jsonEncode({
                'results': [
                  {'id': ++previews},
                ],
              }),
              200,
            );
          }
          if (uri.path.endsWith('/batch')) {
            final ids = uri.queryParametersAll['id']!;
            return ids.single == '2' ? lateMetadata.future : _batch(ids);
          }
          if (uri.path.endsWith('/top-genres')) {
            return http.Response('{"results":[]}', 200);
          }
          publicRequests++;
          return http.Response('{"data":[]}', 200);
        }),
      );
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(homeService: service)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Title 1'), findsOneWidget);
      final establishedRequests = publicRequests;

      auth.setLibraryRead(false);
      await tester.pump();
      expect(find.text('Title 1'), findsNothing);
      auth.setLibraryRead(true);
      await tester.pump();
      expect(previews, 2);
      auth.setLibraryRead(false);
      auth.setLibraryRead(true);
      await tester.pumpAndSettle();
      expect(find.text('Title 3'), findsOneWidget);
      lateMetadata.complete(_batch(['2']));
      await tester.pumpAndSettle();
      expect(find.text('Title 2'), findsNothing);
      expect(find.text('Title 3'), findsOneWidget);
      expect(publicRequests, establishedRequests);
    },
  );

  testWidgets(
    'alternate sort stops at the page cap and labels the available subset',
    (tester) async {
      final pages = <int>[];
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          final uri = request.url;
          if (uri.path.endsWith('/batch')) {
            return _batch(uri.queryParametersAll['id']!);
          }
          final page = int.parse(uri.queryParameters['page']!);
          pages.add(page);
          final first = (page - 1) * HomeService.recommendationPageSize;
          return _page(
            List.generate(
              HomeService.recommendationPageSize,
              (i) => first + i + 1,
            ),
            page: page,
            count: 2001,
            next: true,
          );
        }),
      );
      addTearDown(service.dispose);
      await tester.pumpWidget(
        MaterialApp(home: RecommendationsScreen(service: service)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('recommendations_sort_default'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('recommendations_rating_desc'));
      await tester.pumpAndSettle();
      expect(
        pages,
        List.generate(HomeService.recommendationPageLimit, (i) => i + 1),
      );
      expect(find.text('recommendations_incomplete'), findsOneWidget);
      final results = tester.widget<BrowseResultsList>(
        find.byType(BrowseResultsList),
      );
      expect(results.results, hasLength(2000));
    },
  );

  testWidgets(
    'average rating sort traverses every page and uses catalogue values',
    (tester) async {
      final requests = <Uri>[];
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          final uri = request.url;
          requests.add(uri);
          if (uri.path.endsWith('/batch')) {
            return http.Response(
              jsonEncode({
                'data': [
                  for (final id in uri.queryParametersAll['id']!)
                    {
                      'id': int.parse(id),
                      'title': 'Title $id',
                      'content_rating': 'safe',
                      'rating': {'2': 40.5, '7': null, '9': 95}[id],
                    },
                ],
              }),
              200,
            );
          }
          return uri.queryParameters['page'] == '1'
              ? _page([2, 7], count: 3, next: true)
              : _page([9], count: 3, page: 2);
        }),
      );
      addTearDown(service.dispose);
      await tester.pumpWidget(
        MaterialApp(home: RecommendationsScreen(service: service)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('recommendations_sort_default'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('recommendations_rating_desc'));
      await tester.pumpAndSettle();
      final results = tester.widget<BrowseResultsList>(
        find.byType(BrowseResultsList),
      );
      expect(results.results.map((item) => item.id), ['9', '2', '7']);
      final pages = requests.where(
        (uri) => uri.path.endsWith('/recommendations'),
      );
      expect(pages.map((uri) => uri.queryParameters['page']), ['1', '2']);
      expect(
        pages.every((uri) => !uri.queryParameters.containsKey('sort_by')),
        isTrue,
      );
    },
  );

  for (final change in ['query', 'sort', 'filter', 'account']) {
    testWidgets('$change stops an obsolete recommendation traversal', (
      tester,
    ) async {
      final delayed = Completer<http.Response>();
      final pages = <int>[];
      final batches = <String>[];
      final first = List.generate(50, (i) => i + 1);
      var replacement = false;
      final service = HomeService(
        auth: auth,
        client: MockClient((request) async {
          final uri = request.url;
          if (uri.path.endsWith('/batch')) {
            final ids = uri.queryParametersAll['id']!;
            batches.addAll(ids);
            return _batch(ids);
          }
          final page = int.parse(uri.queryParameters['page']!);
          pages.add(page);
          if (page == 2 && !replacement) return delayed.future;
          if (replacement && (change != 'sort' || page == 2)) {
            return _page([100], page: page, count: page == 2 ? 51 : 1);
          }
          return _page(first, count: 51, next: true);
        }),
      );
      addTearDown(service.dispose);
      await tester.pumpWidget(
        MaterialApp(home: RecommendationsScreen(service: service)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('recommendations_sort_default'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('recommendations_rating_desc'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(pages, [1, 2]);

      replacement = true;
      switch (change) {
        case 'query':
          await tester.tap(find.byType(FloatingSearchAction));
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField), 'new query');
          await tester.pump(const Duration(milliseconds: 400));
        case 'sort':
          await tester.tap(
            find.descendant(
              of: find.byType(PopupMenuButton<String>),
              matching: find.text('recommendations_rating_desc'),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.text('recommendations_rating_asc'));
        case 'filter':
          await tester.ensureVisible(find.text('filter_format'));
          await tester.tap(find.text('filter_format'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.text('type_manga').last);
        case 'account':
          auth.replace('fixture-b');
      }
      await tester.pumpAndSettle();
      delayed.complete(_page([999], page: 2, count: 51, next: true));
      await tester.pumpAndSettle();
      expect(pages, [1, 2, change == 'sort' ? 2 : 1]);
      expect(batches, isNot(contains('999')));
      expect(find.text('Title 999'), findsNothing);
      final results = tester.widget<BrowseResultsList>(
        find.byType(BrowseResultsList),
      );
      expect(results.results.map((series) => series.id), contains('100'));
    });
  }

  testWidgets('cold profiles show their own empty state', (tester) async {
    final service = HomeService(
      auth: auth,
      client: MockClient((_) async => _page([], cold: true)),
    );
    addTearDown(service.dispose);
    await tester.pumpWidget(
      MaterialApp(home: RecommendationsScreen(service: service)),
    );
    await tester.pumpAndSettle();
    expect(find.text('recommendations_cold'), findsOneWidget);
    expect(find.text('recommendations_empty'), findsNothing);
  });

  testWidgets(
    'rating glyphs and numeric values distinguish personal and public',
    (tester) async {
      final series = Series.fromJson({
        'id': 2,
        'title': 'Fixture',
        'rating': 86.5,
      });
      final unrated = LibraryEntry(id: '1', series: series, state: 'reading');
      final personal = LibraryEntry(
        id: '1',
        series: series,
        state: 'reading',
        rating: 0,
      );
      Future<void> show(TitleCardTrackingState tracking) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TitleCardRating(series: series, tracking: tracking),
          ),
        ),
      );
      await show((entry: null, absenceVerified: true));
      expect(find.byIcon(Icons.star_border_rounded), findsOneWidget);
      expect(find.text('87'), findsOneWidget);
      await show((entry: personal, absenceVerified: false));
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
      expect(find.text('87'), findsNothing);
      await show((entry: unrated, absenceVerified: false));
      expect(find.byIcon(Icons.star_rounded), findsNothing);
      expect(find.byIcon(Icons.star_border_rounded), findsNothing);
    },
  );

  for (final palette in [EirenYuPalette.light, EirenYuPalette.dark]) {
    testWidgets(
      'floating search uses the theme and stays legible on ${palette.brightness}',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              brightness: palette.brightness,
              extensions: [MbColors(palette)],
            ),
            home: Scaffold(
              body: FloatingSearchAction(active: false, onPressed: () {}),
            ),
          ),
        );
        final button = find.byType(FloatingSearchAction);
        final icon = tester.widget<Icon>(
          find.descendant(
            of: button,
            matching: find.byIcon(Icons.search_rounded),
          ),
        );
        final material = tester.widget<Material>(
          find.descendant(of: button, matching: find.byType(Material)),
        );
        final colors = tester.element(button).colors;
        expect(material.color, colors.surfaceRaised);
        expect(
          MbPalette.contrastRatio(icon.color!, material.color!),
          greaterThanOrEqualTo(3),
        );
      },
    );
  }
}
