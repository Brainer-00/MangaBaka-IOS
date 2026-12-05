import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/features/browse/services/mix_service.dart';
import 'package:mangabaka_app/features/browse/models/mix_result.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';

class _MockHttpClient extends Fake implements http.Client {
  http.Response? response;
  Uri? lastUri;
  Map<String, String>? lastHeaders;
  Object? throwOnGet;

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    lastUri = url;
    lastHeaders = headers;
    if (throwOnGet != null) throw throwOnGet!;
    return response ?? http.Response('{"data": [], "dna": []}', 200);
  }
}

http.Response _page({
  int page = 1,
  int limit = 24,
  String? next,
  List<Object> data = const [],
  List<Object> dna = const [],
  int seedCount = 0,
}) => http.Response(
  jsonEncode({
    'data': data,
    'dna': dna,
    'seed_count': seedCount,
    'pagination': {'page': page, 'limit': limit, 'next': next},
  }),
  200,
);

void main() {
  late _MockHttpClient client;
  late MixService service;

  setUp(() async {
    await resetServiceLocator();
    getIt.registerSingleton<LoggingService>(LoggingService());
    client = _MockHttpClient();
    service = MixService(client: client);
  });

  group('MixService.fetchMix', () {
    test('builds query with multiple series ids and limit', () async {
      client.response = _page(limit: 5);
      await service.fetchMix(seriesIds: [1, 2, 3], limit: 5);
      expect(client.lastUri, isNotNull);
      expect(client.lastUri!.queryParametersAll['series'], ['1', '2', '3']);
      expect(client.lastUri!.queryParameters['limit'], '5');
    });

    test(
      'requests the real continuation and sends all popularity values',
      () async {
        for (final value in MixPopularity.values) {
          client.response = http.Response(
            jsonEncode({
              'data': [],
              'pagination': {
                'page': 2,
                'limit': 24,
                'count': 103,
                'next': '?page=3',
              },
            }),
            200,
          );
          final result = await service.fetchMix(
            seriesIds: [1],
            page: 2,
            popularity: value,
          );
          expect(
            client.lastUri!.queryParameters['popularity_influence'],
            value.name,
          );
          expect(client.lastUri!.queryParameters['strict'], 'true');
          expect(result.nextPage, 3);
          expect(result.total, 103);
        }
        expect(
          () => service.fetchMix(seriesIds: [1], page: 6),
          throwsArgumentError,
        );
      },
    );

    test(
      'only sends supported filters and retains genuine ranking data',
      () async {
        client.response = _page(
          data: [
            {
              'score': 0.88,
              'cosine': 0.64,
              'shared_tags': [
                {'id': 17, 'name': 'Mystery'},
              ],
              'matched_seed_ids': [1],
              'series': {
                'id': 2,
                'title': 'Rated title',
                'content_rating': 'safe',
                'rating': 72.5,
                'popularity': {
                  'global': {'current': 850.0},
                },
              },
            },
          ],
        );
        final result = await service.fetchMix(
          seriesIds: [1],
          filters: SearchFilters(
            type: ['novel'],
            typeNot: ['manga'],
            status: ['completed'],
            tag: ['17'],
            sortBy: 'score_desc',
          ),
        );
        expect(
          client.lastUri!.queryParametersAll,
          containsPair('type', ['novel']),
        );
        expect(
          client.lastUri!.queryParametersAll,
          containsPair('type_not', ['manga']),
        );
        expect(
          client.lastUri!.queryParametersAll,
          containsPair('status', ['completed']),
        );
        expect(client.lastUri!.queryParametersAll, containsPair('tag', ['17']));
        expect(client.lastUri!.queryParameters['sort_by'], isNull);
        expect(client.lastUri!.queryParameters['rating_lower'], isNull);
        expect(result.series.single.rating, '72.5');
        expect(result.ranking['2']?.popularityRank, 850);
        expect(result.ranking['2']?.matchedSeedIds, [1]);
        expect(result.ranking['2']?.sharedTagIds, [17]);
      },
    );

    test('stops at the window and rejects nonadvancing continuation', () async {
      client.response = _page(page: 5, next: '?page=6');
      final last = await service.fetchMix(seriesIds: [1], page: 5);
      expect(last.nextPage, isNull);
      client.response = _page(page: 2, next: '?page=2');
      await expectLater(
        service.fetchMix(seriesIds: [1], page: 2),
        throwsException,
      );
    });

    test('passes optional flags when provided', () async {
      client.response = _page();
      await service.fetchMix(
        seriesIds: [1],
        strict: true,
        blendUserId: 'user42',
        excludeUserLibrary: 'user42',
        contentRating: ['safe', 'suggestive'],
      );
      final q = client.lastUri!.queryParametersAll;
      expect(q['strict'], ['true']);
      expect(q['blend_user_id'], ['user42']);
      expect(q['exclude_user_library'], ['user42']);
      expect(q['content_rating'], ['safe', 'suggestive']);
    });

    test('parses dna sorted by weight descending', () async {
      client.response = _page(
        dna: [
          {'tag_id': 1, 'name': 'a', 'weight': 0.2},
          {'tag_id': 2, 'name': 'b', 'weight': 0.9},
          {'tag_id': 3, 'name': 'c', 'weight': 0.5},
        ],
        seedCount: 1,
      );
      final result = await service.fetchMix(seriesIds: [1]);
      expect(result.dna.map((d) => d.name), ['b', 'c', 'a']);
      expect(result.seedCount, 1);
    });

    test('drops dna entries without a name', () async {
      client.response = _page(
        dna: [
          {'tag_id': 1, 'name': '', 'weight': 0.5},
          {'tag_id': 2, 'name': 'x', 'weight': 0.4},
        ],
        seedCount: 0,
      );
      final result = await service.fetchMix(seriesIds: [1]);
      expect(result.dna, hasLength(1));
      expect(result.dna.first.name, 'x');
    });

    test('throws on non-200 status', () async {
      client.response = http.Response('boom', 500);
      expect(() => service.fetchMix(seriesIds: [1]), throwsA(isA<Exception>()));
    });

    test('sends User-Agent header', () async {
      client.response = _page();
      await service.fetchMix(seriesIds: [1]);
      expect(client.lastHeaders, containsPair('User-Agent', isA<String>()));
    });
  });

  group('MixService.fetchSeedSuggestions', () {
    test('returns empty list when seed count is below 2', () async {
      final r = await service.fetchSeedSuggestions([1]);
      expect(r, isEmpty);
      expect(client.lastUri, isNull); // no request made
    });

    test('returns parsed suggestions on success', () async {
      client.response = http.Response(
        jsonEncode({
          'data': [
            {
              'series': {'id': 10, 'title': 'A'},
            },
            {
              'series': {'id': 11, 'title': 'B'},
            },
          ],
        }),
        200,
      );
      final r = await service.fetchSeedSuggestions([1, 2]);
      expect(r.map((s) => s.id), [10, 11]);
    });

    test('returns empty list on non-200', () async {
      client.response = http.Response('error', 500);
      final r = await service.fetchSeedSuggestions([1, 2]);
      expect(r, isEmpty);
    });

    test('returns empty list on thrown error', () async {
      client.throwOnGet = Exception('boom');
      final r = await service.fetchSeedSuggestions([1, 2]);
      expect(r, isEmpty);
    });
  });
}
