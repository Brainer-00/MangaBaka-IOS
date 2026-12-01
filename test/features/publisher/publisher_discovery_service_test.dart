import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/features/publisher/models/publisher_discovery.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_discovery_service.dart';

Map<String, Object?> publisher(int id, {String? name}) => {
  'id': id,
  'name': name ?? 'Publisher $id',
  'canonical_url': 'https://mangabaka.org/publisher/$id/Canonical-name',
  'country_of_origin': 'JP',
  'languages': ['ja'],
  'series_count': 0,
  'top_media_type': 'manga',
};

http.Response response(Object? data, {Map<String, Object?>? pagination}) =>
    http.Response(
      jsonEncode({'status': 200, 'data': data, 'pagination': ?pagination}),
      200,
      headers: {'content-type': 'application/json'},
    );

Map<String, Object?> pagination(Uri uri, {required int count, Object? next}) =>
    {
      'page': int.parse(uri.queryParameters['page']!),
      'limit': int.parse(uri.queryParameters['limit']!),
      'count': count,
      'next': next,
    };

void main() {
  test(
    'directory sends exact repeated languages, sort, query and window',
    () async {
      final requests = <http.Request>[];
      final service = PublisherDiscoveryService(
        client: MockClient((request) async {
          requests.add(request);
          return response(
            [publisher(32), publisher(32)],
            pagination: pagination(
              request.url,
              count: 250,
              next: '?page=2&languages=other&sort_by=name_desc',
            ),
          );
        }),
      );

      final result = await service.directory(
        query: '  Alias name  ',
        languages: const {'zh-Hans', 'zh-Hant-TW'},
        sort: PublisherSort.fewest,
        limit: 10,
      );
      expect(requests.single.url.path, '/v2/publishers');
      expect(requests.single.url.queryParametersAll, {
        'q': ['Alias name'],
        'languages': ['zh-Hans', 'zh-Hant-TW'],
        'sort_by': ['series_count_asc'],
        'page': ['1'],
        'limit': ['10'],
      });
      expect(requests.single.headers.containsKey('Authorization'), isFalse);
      expect(result.items.single.seriesCount, 0);
      expect(result.total, 250);
      expect(result.nextPage, 2);
      expect(
        () => service.directory(languages: {'other'}),
        throwsArgumentError,
      );
      expect(
        () => service.directory(page: 241, limit: 50),
        throwsArgumentError,
      );
      expect(() => service.directory(limit: 51), throwsArgumentError);
    },
  );

  test(
    'coalesces compatible reads and suppresses continuation past the window',
    () async {
      final gate = Completer<http.Response>();
      var calls = 0;
      late Uri uri;
      final service = PublisherDiscoveryService(
        client: MockClient((request) {
          calls++;
          uri = request.url;
          return gate.future;
        }),
      );
      final a = service.directory(page: 240, limit: 50);
      final b = service.directory(page: 240, limit: 50);
      await Future<void>.delayed(Duration.zero);
      gate.complete(
        response([
          publisher(32),
        ], pagination: pagination(uri, count: 13000, next: '?page=241')),
      );
      expect((await a).nextPage, isNull);
      expect(identical((await a).items, (await b).items), isTrue);
      expect(calls, 1);
    },
  );

  test(
    'distinguishes an empty page from malformed pagination and rejects hostile links',
    () async {
      var phase = 0;
      final service = PublisherDiscoveryService(
        client: MockClient((request) async {
          if (phase == 0) {
            return response([], pagination: pagination(request.url, count: 0));
          }
          if (phase == 1) {
            return response([], pagination: {'page': 1, 'limit': 24});
          }
          return response(
            [publisher(1)],
            pagination: pagination(
              request.url,
              count: 48,
              next: 'https://another.example/v2/publishers?page=2',
            ),
          );
        }),
      );
      final empty = await service.directory();
      expect(empty.items, isEmpty);
      expect(empty.total, 0);
      phase++;
      await expectLater(service.directory(), throwsA(anything));
      phase++;
      expect((await service.directory()).nextPage, isNull);
    },
  );

  test(
    'all shelf requests keep the immutable scope and correct server ranks',
    () async {
      final requests = <http.Request>[];
      final service = PublisherDiscoveryService(
        client: MockClient((request) async {
          requests.add(request);
          final rows = [
            {
              'id': 501,
              'state': 'active',
              'title': 'Allowed',
              'content_rating': 'safe',
              'rating': 82,
            },
            {
              'id': 502,
              'state': 'active',
              'title': 'Restricted',
              'content_rating': 'erotica',
            },
          ];
          return response(
            rows,
            pagination: request.url.path.endsWith('/search')
                ? pagination(request.url, count: 45, next: '?page=2')
                : null,
          );
        }),
      );
      for (final shelf in PublisherShelf.values) {
        final result = await service.series(
          id: 32,
          shelf: shelf,
          ratings: {'safe'},
          limit: 10,
        );
        expect(result.items.single.id, '501');
        expect(result.items.single.rating, '82');
        expect(result.nextPage, shelf.finite ? null : 2);
      }

      expect(
        requests.map((request) => request.url.queryParameters['sort_by']),
        [
          'name_asc',
          'published_start_date_desc',
          'popularity_asc',
          'score_desc',
          'trending_7d',
          null,
        ],
      );
      expect(requests.first.url.path, '/v1/series/search');
      expect(requests.last.url.path, '/v2/series/discover/hidden-gems');
      expect(requests.last.url.queryParameters, {
        'publisher_id': '32',
        'content_rating': 'safe',
        'limit': '10',
      });
      for (final request in requests) {
        expect(request.url.queryParameters['publisher_id'], '32');
        expect(request.url.queryParameters['content_rating'], 'safe');
        expect(request.headers.containsKey('Authorization'), isFalse);
      }

      await service.series(
        id: 32,
        shelf: PublisherShelf.trending,
        ratings: {'safe'},
        page: 2,
        sort: 'trending_30d',
        formats: ['manga'],
        tags: [12, 34],
        excludedTags: [56],
        tagMode: 'or',
      );
      expect(requests.last.url.queryParametersAll, {
        'publisher_id': ['32'],
        'content_rating': ['safe'],
        'limit': ['24'],
        'page': ['2'],
        'sort_by': ['trending_30d'],
        'type': ['manga'],
        'tag': ['12', '34'],
        'tag_not': ['56'],
        'tag_mode': ['or'],
      });
      expect(
        () => service.series(
          id: 32,
          shelf: PublisherShelf.trending,
          sort: 'score_desc',
          ratings: {'safe'},
        ),
        throwsArgumentError,
      );
      expect(
        () => service.series(
          id: 32,
          shelf: PublisherShelf.hiddenGems,
          page: 2,
          limit: 10,
          ratings: {'safe'},
        ),
        throwsArgumentError,
      );
      expect(
        (await service.series(
          id: 32,
          shelf: PublisherShelf.all,
          ratings: {},
        )).items,
        isEmpty,
      );
      expect(requests, hasLength(7));
    },
  );

  test('publisher data and stats preserve missing, empty, and zero', () {
    final card = PublisherCard.fromJson({
      ...publisher(32),
      'series_count': '0',
      'canonical_url': 'https://mangabaka.org/publisher/31/Wrong',
      'logo': {
        'x150': 'http://uploads.mangabaka.org/publisher-logo/invalid.svg',
      },
    });
    expect(card.seriesCount, isNull);
    expect(card.logo, isNull);
    expect(card.canonicalUrl, isNull);
    final stats = PublisherStats.fromJson({
      'series_count': 200,
      'tagged_count': 50,
      'score': {'average': 0},
      'has_anime': 0,
      'popularity': {'median_rank': null, 'ranked_count': 0},
      'media_type': [
        {'key': 'manga', 'count': 75},
      ],
      'status': [],
      'decades': [
        {'decade': 2010, 'count': 1},
        {'decade': 1990, 'count': 6},
      ],
      'genres': [
        {'name': 'Drama', 'count': 35, 'share': .7, 'catalog_share': .22},
        {'name': 'Sports', 'count': 35, 'share': .7, 'catalog_share': 0},
      ],
    });
    expect(stats.average, 0);
    expect(stats.ranked, 0);
    expect(
      PublisherStats.fromJson({
        'series_count': 13550,
        'popularity': {'ranked_count': 306691},
      }).ranked,
      isNull,
    );
    expect(stats.medianRank, isNull);
    expect(stats.first, isNull);
    expect(stats.charts[PublisherChart.rating], isNull);
    expect(stats.charts[PublisherChart.status], isEmpty);
    expect(
      stats.charts[PublisherChart.decades]!.map((bucket) => bucket.decade),
      [1990, 2010],
    );
    final media = stats.charts[PublisherChart.media]!.single;
    expect(stats.share(PublisherChart.media, media), .375);
    final genres = stats.charts[PublisherChart.genres]!;
    expect(genres.map((bucket) => stats.share(PublisherChart.genres, bucket)), [
      .7,
      .7,
    ]);
    expect(genres.map((bucket) => bucket.catalogShare), [.22, 0]);
  });
}
