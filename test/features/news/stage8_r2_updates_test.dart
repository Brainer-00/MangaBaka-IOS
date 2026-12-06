import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/features/news/services/news_service.dart';

void main() {
  test(
    'Updates uses v2 article types, coalesces and follows verified continuation',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      var requests = 0;
      final service = NewsService(
        client: MockClient((request) async {
          requests++;
          expect(request.url.path, '/v2/news');
          expect(request.url.queryParametersAll['type'], ['review']);
          final page = int.parse(request.url.queryParameters['page']!);
          if (page == 1) {
            entered.complete();
            await release.future;
          }
          return http.Response(
            jsonEncode({
              'status': 200,
              'pagination': {
                'page': page,
                'limit': 24,
                'next': page == 1 ? '?page=2' : null,
              },
              'data': [
                {
                  'id': page,
                  'title': 'Fixture review',
                  'type': 'review',
                  'source_name': 'ann',
                  'url': 'https://www.animenewsnetwork.com/review/fixture',
                  'published_at': null,
                  'created_at': '2026-01-01T10:00:00Z',
                  'series': [
                    {
                      'id': 9,
                      'title': 'Old name',
                      'type': 'manga',
                      'state': 'active',
                      'content_rating': 'safe',
                      'titles': [
                        {
                          'title': 'Preferred title',
                          'language': 'en',
                          'is_primary': true,
                        },
                      ],
                    },
                  ],
                },
                {
                  'id': 200,
                  'title': 'Foreign article',
                  'type': 'review',
                  'url': 'https://other.example',
                },
              ],
            }),
            200,
          );
        }),
      );
      addTearDown(service.dispose);

      final first = service.fetchUpdates(type: 'review', page: 1);
      await entered.future;
      final same = service.fetchUpdates(type: 'review', page: 1, refresh: true);
      expect(identical(first, same), isTrue);
      release.complete();
      final result = await first;
      expect(result.articles.single.publishedAt, isEmpty);
      expect(result.articles.single.series.single.title, 'Preferred title');
      expect(result.nextPage, 2);
      expect(
        (await service.fetchUpdates(
          type: 'review',
          page: 1,
        )).articles.single.id,
        '1',
      );
      expect(
        (await service.fetchUpdates(type: 'review', page: 2)).nextPage,
        isNull,
      );
      expect(requests, 2);
    },
  );
}
