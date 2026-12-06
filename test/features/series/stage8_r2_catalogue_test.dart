import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/network/api_client.dart';
import 'package:mangabaka_app/features/library/services/mappers/db_to_api_mapper.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';

class _SeriesService extends SeriesService {
  _SeriesService(this.seriesApi);

  @override
  final ApiClient seriesApi;
}

void main() {
  const data = [
    {
      'language': 'en',
      'title': 'I Alone Level Up',
      'traits': ['alternative'],
    },
    {'language': 'ja', 'title': 'Japanese title', 'is_primary': true},
    {'language': 'en', 'title': 'Solo Leveling', 'is_primary': true},
    {
      'language': 'ko',
      'title': '나 혼자만 레벨업',
      'traits': ['native'],
      'is_primary': true,
    },
    {
      'language': 'ko-Latn',
      'title': 'Na Honjaman Rebeleop',
      'is_primary': true,
    },
    {'language': 'en', 'title': ' ', 'is_primary': true},
  ];

  Series series({required Object titles, Object? rating = 81.275}) =>
      Series.fromJson({
        'id': 123,
        'state': 'active',
        'type': 'manhwa',
        'title': 'Legacy',
        'titles': titles,
        'rating': ?rating,
        'source': {
          'anilist': {'rating_normalized': 97},
          'kitsu': {'rating_normalized': 90},
        },
      });

  test(
    'primary, native and romanized titles are stable under shuffled metadata',
    () {
      for (final titles in [data, data.reversed.toList()]) {
        final value = series(titles: titles);
        expect(value.title, 'Solo Leveling');
        expect(value.nativeTitle, '나 혼자만 레벨업');
        expect(value.romanizedTitle, 'Na Honjaman Rebeleop');
        expect(
          value.matchesAlias(normalizeSeriesAlias('I ALONE – LEVEL UP')),
          isTrue,
        );
        expect(value.matchesAlias(normalizeSeriesAlias('나 혼자만')), isTrue);
        expect(value.id, '123');
        expect(value.communityRating, 81.275);
      }
    },
  );

  test(
    'ordinary Drift refresh repairs legacy titles and preserves richer and authoritative data',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final lean = series(titles: [], rating: null);
      await db.seriesDao.upsertSeries([lean]);
      expect((await db.seriesDao.findSeries('123'))!.title, 'Legacy');
      await db.seriesDao.upsertSeries([series(titles: data)]);
      await db.seriesDao.upsertSeries([lean]);
      final cached = DbToApiMapper.seriesFromDb(
        (await db.seriesDao.findSeries('123'))!,
      );
      expect(cached.title, 'Solo Leveling');
      expect(cached.titles.length, 5);
      expect(cached.aliases, contains('I Alone Level Up'));
      expect(cached.communityRating, 81.275);
      expect(lean.communityRating, isNull);
    },
  );

  test(
    'smaller structured refresh preserves aliases and uses newer authority',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final full = Series.fromJson({
        'id': 123,
        'state': 'active',
        'type': 'manhwa',
        'titles': data,
        'content_rating': 'safe',
        'last_updated_at': '2026-12-01T00:00:00Z',
        'cover': {'x350': 'https://example.com/old.webp'},
        'rating': 81.275,
      }, full: true);
      final lean = Series.fromJson({
        'id': 123,
        'state': 'active',
        'type': 'manhwa',
        'content_rating': 'erotica',
        'last_updated_at': '2026-12-02T00:00:00Z',
        'rating': null,
        'titles': [
          {'title': 'Corrected English', 'language': 'en', 'is_primary': true},
          {
            'title': 'Corrected English',
            'language': 'en',
            'traits': ['official'],
          },
        ],
      });
      await db.seriesDao.upsertSeries([full, lean, full]);
      Future<Series> read() async =>
          DbToApiMapper.seriesFromDb((await db.seriesDao.findSeries('123'))!);
      final current = await read();
      expect(current.title, 'Corrected English');
      expect(current.nativeTitle, full.nativeTitle);
      expect(current.romanizedTitle, full.romanizedTitle);
      expect(
        current.matchesAlias(normalizeSeriesAlias('I Alone Level Up')),
        isTrue,
      );
      expect(
        current.titles
            .where((name) => name.primary && name.language == 'en')
            .map((name) => name.text),
        ['Corrected English'],
      );
      expect(current.contentRating, 'erotica');
      expect(current.coverUrl, isEmpty);
      expect(current.communityRating, isNull);
      await db.seriesDao.upsertSeries([
        Series.fromJson({
          'id': 123,
          'state': 'merged',
          'merged_with': 321,
          'last_updated_at': '2026-12-03T00:00:00Z',
          'titles': [
            {'title': 'Corrected English', 'language': 'en'},
          ],
        }, full: true),
      ]);
      final replaced = await read();
      expect(replaced.titles, hasLength(1));
      expect(
        replaced.matchesAlias(normalizeSeriesAlias('I Alone Level Up')),
        isFalse,
      );
      expect(replaced.mergedWith, '321');
      expect(replaced.canonicalWebsiteUri, isNull);
    },
  );

  test(
    'a delayed full read cannot restore a newly restricted cached cover',
    () async {
      final entered = Completer<void>();
      final response = Completer<http.Response>();
      final api = ApiClient(
        client: MockClient((request) {
          expect(request.url.path, '/v2/series/123');
          expect(request.url.queryParameters['schema'], 'full');
          entered.complete();
          return response.future;
        }),
      );
      addTearDown(api.close);
      final service = _SeriesService(api);
      final old = {
        'id': 123,
        'type': 'manhwa',
        'state': 'active',
        'titles': data,
        'content_rating': 'safe',
        'rating': 75.25,
        'cover': {'x350': 'https://example.com/old.webp'},
        'last_updated_at': '2026-12-01T00:00:00Z',
      };
      service.precacheSeries(Series.fromJson(old, full: true));
      final pending = service.fetchSeries('123', refresh: true);
      final blocked = expectLater(
        pending,
        throwsA(
          isA<ApiException>().having(
            (error) => error.code,
            'code',
            'CONTENT_FILTERED',
          ),
        ),
      );
      await entered.future;
      service.precacheSeries(
        Series.fromJson({
          'id': 123,
          'state': 'active',
          'content_rating': 'erotica',
          'rating': 85.75,
          'last_updated_at': '2026-12-02T00:00:00Z',
        }),
        lean: true,
      );
      response.complete(
        http.Response.bytes(utf8.encode(jsonEncode({'data': old})), 200),
      );
      await blocked;
      final current = service.cache['123']!;
      expect(current.coverUrl, isEmpty);
      expect(current.contentRating, 'erotica');
      expect(current.communityRating, 85.75);
      expect(current.aliases, contains('I Alone Level Up'));
      await expectLater(
        service.fetchSeries('123'),
        throwsA(isA<ApiException>()),
      );
      expect(service.cache['123'], same(current));
    },
  );

  test('canonical MangaBaka links use the active series identity', () {
    final valid = Series.fromJson({
      'id': 123,
      'state': 'active',
      'type': 'manga',
      'canonical_url': 'https://mangabaka.org/manga/123/Attack-on-Titan',
    });
    expect(
      valid.canonicalWebsiteUri.toString(),
      'https://mangabaka.org/manga/123/Attack-on-Titan',
    );
    final merged = Series.fromJson({
      'id': 123,
      'state': 'merged',
      'type': 'manga',
      'merged_with': 321,
    });
    expect(merged.canonicalWebsiteUri, isNull);
  });
}
