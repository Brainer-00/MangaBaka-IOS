import 'dart:convert';
import 'package:mangabaka_app/features/profile/models/mb_profile.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/services/metadata_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuth extends Fake implements ProfileAuthService {
  @override
  int get sessionGeneration => 0;

  @override
  bool canReadLibrary = true;

  @override
  int libraryAuthorizationGeneration = 0;

  @override
  MbProfile get cachedProfile =>
      MbProfile(id: 'fixture', role: 'user', scopes: []);
  String accessToken = 'access-old';
  String recoveredToken = 'access-new';
  Object? recoveryError;
  int validTokenCalls = 0;
  final rejectedTokens = <String>[];

  @override
  bool get isLoggedIn => true;

  @override
  Future<String> getValidAccessToken() async {
    validTokenCalls++;
    return accessToken;
  }

  @override
  Future<String> recoverAfterUnauthorized(String rejectedAccessToken) async {
    rejectedTokens.add(rejectedAccessToken);
    final error = recoveryError;
    if (error != null) throw error;
    accessToken = recoveredToken;
    return recoveredToken;
  }
}

http.Response _readinessResponse() => http.Response(
  jsonEncode({
    'data': {'cold_start': false, 'profile_stale': false, 'library_count': 4},
  }),
  200,
);

Map<String, Object?> _row(
  int id, {
  String rating = 'safe',
  List<Object>? tags,
}) => {
  'id': id,
  'title': 'Fixture $id',
  'content_rating': rating,
  'rating': null,
  'tags': ?tags,
};

http.Response _catalogue(
  int page,
  List<Map<String, Object?>> rows, {
  bool hasNext = false,
}) => http.Response(
  jsonEncode({
    'data': rows,
    'pagination': {
      'count': rows.length,
      'limit': HomeService.cataloguePageSize,
      'page': page,
      'next': hasNext ? 'https://unused.invalid/notice?page=${page + 1}' : null,
    },
  }),
  200,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SettingsManager.resetForTesting();
    await SettingsManager().init();
  });

  test(
    'For You separates unavailable, excluded and unresolved metadata',
    () async {
      await SettingsManager().setContentPreferences(['safe']);
      var scenario = 'unavailable';
      var probes = 0;
      final service = HomeService(
        auth: _FakeAuth(),
        client: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/recommendations')) {
            final rows = switch (scenario) {
              'malformed source' => [false],
              'too many omissions' => [
                {'id': 1},
                {'id': 2},
                {'id': 3},
              ],
              _ => [
                {'id': 1},
              ],
            };
            return http.Response(jsonEncode({'results': rows}), 200);
          }
          if (path.endsWith('/batch')) {
            final rows = switch (scenario) {
              'excluded' => [_row(1, rating: 'suggestive')],
              'unknown rating' => [_row(1, rating: '')],
              _ => [],
            };
            return http.Response(jsonEncode({'data': rows}), 200);
          }
          expect(path, '/v2/series/1');
          probes++;
          return switch (scenario) {
            'unavailable' => http.Response('{}', 404),
            'merged' => http.Response(
              '{"data":{"id":1,"state":"merged","merged_with":2}}',
              200,
            ),
            _ => http.Response('{}', 503),
          };
        }),
      );
      addTearDown(service.dispose);
      expect(await service.fetchForYou(), isEmpty);
      scenario = 'merged';
      expect(await service.fetchForYou(), isEmpty);
      scenario = 'temporarily unavailable';
      expect(await service.fetchForYou(), isNull);
      scenario = 'too many omissions';
      expect(await service.fetchForYou(), isNull);
      scenario = 'malformed source';
      expect(await service.fetchForYou(), isNull);
      scenario = 'unknown rating';
      expect(await service.fetchForYou(), isNull);
      scenario = 'excluded';
      expect(await service.fetchForYou(), isEmpty);
      expect(probes, 3);
    },
  );

  test(
    'New Releases keeps inclusive dates across V2 and V1 sorts and pages',
    () async {
      await SettingsManager().setContentPreferences(['safe']);
      final requests = <Uri>[];
      final service = HomeService(
        client: MockClient((request) async {
          requests.add(request.url);
          final query = request.url.queryParameters;
          if (!query.containsKey('page')) {
            return http.Response(
              jsonEncode({
                'data': [_row(1)],
              }),
              200,
            );
          }
          final page = int.parse(query['page']!);
          return _catalogue(page, [
            _row(page),
            _row(3, rating: 'suggestive'),
          ], hasNext: page == 1);
        }),
      );
      addTearDown(service.dispose);

      final home = await service.fetchNewReleases();
      expect(home!.single.rating, isEmpty);
      final dates = HomeService.releaseDates(DateTime(2026, 11, 30, 23), 7);
      expect(dates, {
        'published_start_date_lower': '2026-11-24',
        'published_start_date_upper': '2026-11-30',
      });
      const allowed = {'safe'};
      final filters = SearchFilters(type: ['oel']);
      final first = await service.fetchCatalogue(
        page: 1,
        sort: 'chapters_desc',
        filters: filters,
        allowedContent: allowed,
        releaseDates: dates,
      );
      final second = await service.fetchCatalogue(
        page: 2,
        sort: 'chapters_desc',
        filters: filters,
        allowedContent: allowed,
        releaseDates: dates,
      );
      final alphabetical = await service.fetchCatalogue(
        page: 1,
        sort: 'name_desc',
        filters: filters,
        allowedContent: allowed,
        releaseDates: dates,
      );
      expect(first.hasNext, isTrue);
      expect(first.items.map((item) => item.id), ['1']);
      expect(second.hasNext, isFalse);
      expect(second.items.map((item) => item.id), ['2']);
      expect(alphabetical.items.single.title, 'Fixture 1');
      expect(requests.map((uri) => uri.path), [
        '/v2/series/search',
        '/v2/series/search',
        '/v2/series/search',
        '/v1/series/search',
      ]);
      for (final uri in requests) {
        expect(uri.queryParameters, isNot(contains('rating_lower')));
        expect(uri.queryParametersAll['content_rating'], ['safe']);
        expect(uri.queryParameters['published_start_date_upper'], isNotNull);
      }
      for (final uri in requests.skip(1)) {
        expect(
          uri.queryParameters,
          containsPair('published_start_date_lower', '2026-11-24'),
        );
        expect(
          uri.queryParameters,
          containsPair('published_start_date_upper', '2026-11-30'),
        );
        expect(uri.queryParameters['type'], 'oel');
      }
    },
  );

  test(
    'Top In retains required tag through AND, OR, exclusions and Reset',
    () async {
      final metadata = MetadataService(
        client: MockClient(
          (request) async => http.Response(
            jsonEncode({
              'data': [
                {'id': 2, 'name': 'Action'},
                {'id': 6, 'name': 'Subcategory', 'parent_id': 4},
              ],
            }),
            200,
          ),
        ),
      );
      getIt.registerSingleton<MetadataService>(metadata);
      addTearDown(() async {
        metadata.dispose();
        await getIt.unregister<MetadataService>();
      });
      await metadata.fetchTags();
      final requests = <Uri>[];
      final service = HomeService(
        client: MockClient((request) async {
          requests.add(request.url);
          return _catalogue(1, [
            _row(
              1,
              tags: [
                {'id': 7, 'parent_id': 6, 'name': 'Nested option'},
              ],
            ),
            _row(
              2,
              tags: [
                {'id': 8, 'parent_id': null, 'name': 'Unrelated tag'},
              ],
            ),
          ]);
        }),
      );
      addTearDown(service.dispose);
      final filters = SearchFilters(
        genre: ['action'],
        tag: ['4', '5'],
        tagNot: ['99'],
      );
      Future<HomeCataloguePage> load(SearchFilters value) =>
          service.fetchCatalogue(
            page: 1,
            sort: 'score_desc',
            filters: value,
            category: 42,
            allowedContent: {'safe'},
          );
      await load(filters);
      final or = await load(filters.copyWith(tagMode: 'or'));
      await load(SearchFilters());
      expect(requests[0].queryParametersAll['tag'], ['42', '2', '4', '5']);
      expect(requests[1].queryParametersAll['tag'], ['42', '2']);
      expect(requests[1].queryParameters['schema'], 'full');
      expect(or.items.map((item) => item.id), ['1']);
      expect(requests[2].queryParametersAll['tag'], ['42']);
      expect(requests.first.queryParametersAll['tag_not'], ['99']);
      expect(requests[1].queryParametersAll['tag_not'], ['99']);
      for (final uri in requests) {
        expect(uri.queryParameters['tag_mode'], isNull);
        expect(double.parse(uri.queryParameters['rating_lower']!), 1);
      }
    },
  );

  test('discovery windows honor the endpoint caps and public policy', () async {
    await SettingsManager().setContentPreferences(['safe']);
    final uris = <Uri>[];
    final service = HomeService(
      client: MockClient((request) async {
        uris.add(request.url);
        return http.Response(
          jsonEncode({
            'data': [for (var id = 1; id <= 21; id++) _row(id)],
          }),
          200,
        );
      }),
    );
    addTearDown(service.dispose);
    expect(await service.fetchRising(windowDays: 90), hasLength(20));
    expect(await service.fetchHiddenGems(), hasLength(20));
    await service
        .fetchCatalogue(
          page: 1,
          sort: 'trending_30d',
          filters: SearchFilters(type: ['other']),
          allowedContent: {'safe'},
        )
        .catchError((Object _) => const HomeCataloguePage([], false));
    expect(uris[0].path, '/v2/series/discover/rising');
    expect(uris[0].queryParameters['window_days'], '90');
    expect(uris[0].queryParametersAll['content_rating'], ['safe']);
    expect(uris[1].path, '/v2/series/discover/hidden-gems');
    expect(
      uris[1].queryParametersAll['not_content_rating'],
      unorderedEquals(['suggestive', 'erotica', 'pornographic']),
    );
    expect(uris[2].queryParameters['sort_by'], 'trending_30d');
    expect(uris[2].queryParameters['type'], 'other');
    for (final uri in uris.take(2)) {
      expect(uri.queryParameters['page'], isNull);
      expect(uri.queryParameters['limit'], '20');
    }
  });

  test(
    'malformed or offline rails are distinct from a successful empty result',
    () async {
      var calls = 0;
      final service = HomeService(
        client: MockClient((_) async {
          return switch (calls++) {
            0 => http.Response('{"data":[]}', 200),
            1 => http.Response('{"data":"incomplete"}', 200),
            _ => throw http.ClientException('offline'),
          };
        }),
      );
      addTearDown(service.dispose);
      expect(await service.fetchRising(), isEmpty);
      expect(await service.fetchRising(), isNull);
      expect(await service.fetchRising(), isNull);
    },
  );

  group('HomeService authenticated GET recovery', () {
    test(
      'successful authenticated GET sends the initial bearer token',
      () async {
        final auth = _FakeAuth();
        String? authorization;
        final service = HomeService(
          auth: auth,
          client: MockClient((request) async {
            authorization = request.headers['Authorization'];
            return _readinessResponse();
          }),
        );

        final result = await service.fetchForYouReadiness();

        expect(result, isNotNull);
        expect(authorization, 'Bearer access-old');
        expect(auth.rejectedTokens, isEmpty);
      },
    );

    test(
      'first 401 recovers once and retries with the recovered token',
      () async {
        final auth = _FakeAuth();
        final authorizationHeaders = <String?>[];
        final service = HomeService(
          auth: auth,
          client: MockClient((request) async {
            authorizationHeaders.add(request.headers['Authorization']);
            return authorizationHeaders.length == 1
                ? http.Response('', 401)
                : _readinessResponse();
          }),
        );

        final result = await service.fetchForYouReadiness();

        expect(result, isNotNull);
        expect(authorizationHeaders, [
          'Bearer access-old',
          'Bearer access-new',
        ]);
        expect(auth.rejectedTokens, ['access-old']);
      },
    );

    test('second consecutive 401 stops without another recovery', () async {
      final auth = _FakeAuth();
      var requests = 0;
      final service = HomeService(
        auth: auth,
        client: MockClient((_) async {
          requests++;
          return http.Response('', 401);
        }),
      );

      expect(await service.fetchForYouReadiness(), isNull);
      expect(requests, 2);
      expect(auth.rejectedTokens, ['access-old']);
    });

    for (final statusCode in [403, 500]) {
      test('HTTP $statusCode does not trigger auth recovery', () async {
        final auth = _FakeAuth();
        var requests = 0;
        final service = HomeService(
          auth: auth,
          client: MockClient((_) async {
            requests++;
            return http.Response('', statusCode);
          }),
        );

        expect(await service.fetchForYouReadiness(), isNull);
        expect(requests, 1);
        expect(auth.rejectedTokens, isEmpty);
      });
    }

    test(
      'session expiry during recovery does not issue another request',
      () async {
        final auth = _FakeAuth()..recoveryError = SessionExpiredException();
        var requests = 0;
        final service = HomeService(
          auth: auth,
          client: MockClient((_) async {
            requests++;
            return http.Response('', 401);
          }),
        );

        expect(await service.fetchForYouReadiness(), isNull);
        expect(requests, 1);
        expect(auth.rejectedTokens, ['access-old']);
      },
    );

    test(
      'transient refresh failure during recovery does not retry or loop',
      () async {
        final auth = _FakeAuth()
          ..recoveryError = AuthException(
            message: 'Refresh temporarily failed',
            code: 'TOKEN_REFRESH_FAILED',
          );
        var requests = 0;
        final service = HomeService(
          auth: auth,
          client: MockClient((_) async {
            requests++;
            return http.Response('', 401);
          }),
        );

        expect(await service.fetchForYouReadiness(), isNull);
        expect(requests, 1);
        expect(auth.rejectedTokens, ['access-old']);
      },
    );

    test('public rails work without auth registration or injection', () async {
      final service = HomeService(
        client: MockClient((request) async {
          expect(request.headers['Authorization'], isNull);
          return http.Response(jsonEncode({'data': <Object>[]}), 200);
        }),
      );

      expect(await service.fetchRising(), isEmpty);
    });

    test(
      'personalized rail reports failure when auth recovery ultimately fails',
      () async {
        final auth = _FakeAuth();
        var requests = 0;
        final service = HomeService(
          auth: auth,
          client: MockClient((_) async {
            requests++;
            return http.Response('', 401);
          }),
        );

        expect(await service.fetchForYou(), isNull);
        expect(requests, 2);
        expect(auth.rejectedTokens, ['access-old']);
      },
    );
  });
}
