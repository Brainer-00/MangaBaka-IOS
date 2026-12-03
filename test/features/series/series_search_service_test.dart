import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/features/series/services/metadata_service.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockHttpClient extends Fake implements http.Client {
  http.Response? response;
  Uri? lastUri;

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    lastUri = url;
    if (response != null) return response!;
    return http.Response('{"data": []}', 200);
  }
}

class FakeMetadataService extends Fake implements MetadataService {
  @override
  bool isInitialized = true;
  @override
  List<Map<String, dynamic>> genres = [
    {'id': '1', 'name': 'Action'},
  ];
  @override
  List<Map<String, dynamic>> tags = [
    {'id': '2', 'name': 'Magic'},
  ];
}

class FakeSeriesService extends Fake implements SeriesService {
  int precacheCount = 0;
  @override
  void precacheSeries(dynamic series) {
    precacheCount++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SeriesSearchService service;
  late MockHttpClient mockClient;
  late FakeSeriesService fakeSeriesService;

  setUp(() async {
    await resetServiceLocator();
    getIt.registerSingleton<LoggingService>(LoggingService());
    getIt.registerSingleton<MetadataService>(FakeMetadataService());
    fakeSeriesService = FakeSeriesService();
    getIt.registerSingleton<SeriesService>(fakeSeriesService);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async {
            return '.';
          },
        );
    SharedPreferences.setMockInitialValues({});
    await SettingsManager().init();

    mockClient = MockHttpClient();
    service = SeriesSearchService(client: mockClient);
  });

  group('SeriesSearchService', () {
    test(
      'catalogue preserves whole-query server order and filtered continuation',
      () async {
        mockClient.response = http.Response(
          jsonEncode({
            'data': [
              for (final (id, rating, rank) in [
                (12, 'safe', 4000),
                (17, 'erotica', 3000),
                (18, 'safe', 2000),
              ])
                {
                  'id': id,
                  'title': 'Matching title $id',
                  'state': 'active',
                  'content_rating': rating,
                  'popularity': {
                    'global': {'current': rank},
                  },
                },
            ],
            'pagination': {
              'count': 25,
              'page': 1,
              'limit': 20,
              'next': '?page=2',
            },
          }),
          200,
        );
        final result = await service.searchCatalogue(
          query: 'matching',
          filters: SearchFilters(
            type: ['manga', 'novel'],
            genreNot: ['horror'],
          ),
          sortBy: 'popularity_desc',
          page: 1,
          allowedRatings: {'safe'},
          excludeUserId: '11111111111111111111111111111111',
        );
        expect(result.items.map((item) => item.id), ['12', '18']);
        expect(result.nextPage, 2);
        expect(result.count, isNull);
        expect(mockClient.lastUri?.queryParametersAll, {
          'q': ['matching'],
          'type': ['manga', 'novel'],
          'genre_not': ['horror'],
          'sort_by': ['popularity_desc'],
          'content_rating': ['safe'],
          'exclude_user_library': ['11111111111111111111111111111111'],
          'page': ['1'],
          'limit': ['20'],
        });
      },
    );

    test('catalogue skips HTTP for an empty effective content set', () async {
      final result = await service.searchCatalogue(
        query: '',
        filters: SearchFilters(),
        sortBy: 'latest',
        page: 1,
        allowedRatings: {},
      );
      expect(result.items, isEmpty);
      expect(result.nextPage, isNull);
      expect(mockClient.lastUri, isNull);
    });
    test(
      'searchSeriesByName sends correct request and parses response',
      () async {
        mockClient.response = http.Response(
          jsonEncode({
            'data': [
              {
                'id': '123',
                'title': 'Test Manga',
                'state': 'safe',
                'native_title': 'N',
                'romanized_title': 'R',
                'cover_url': 'C',
                'authors': [],
                'artists': [],
                'description': 'D',
                'year': '2021',
                'status': 'S',
                'is_licensed': 'false',
                'has_anime': 'false',
                'content_rating': 'safe',
                'type': 'manga',
                'rating': '5',
                'final_volume': '',
                'total_chapters': '10',
                'links': [],
                'publishers': [],
                'genres': [],
                'tags': [],
                'last_updated_at': '2021-01-01',
              },
            ],
          }),
          200,
        );

        final results = await service.searchSeriesByName('one piece');

        expect(results, hasLength(1));
        expect(results[0].id, '123');
        expect(results[0].title, 'Test Manga');
        expect(mockClient.lastUri.toString(), contains('q=one+piece'));
        expect(fakeSeriesService.precacheCount, 1);
      },
    );

    test('searchSeriesByName handles API errors', () async {
      mockClient.response = http.Response('Error', 500);

      expect(
        () => service.searchSeriesByName('test'),
        throwsA(isA<Exception>()),
      );
    });
  });
}
