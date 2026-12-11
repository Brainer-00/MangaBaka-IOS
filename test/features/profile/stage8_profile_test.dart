import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/profile/services/owner_profile_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_metrics.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/features/profile/widgets/profile_editors.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends ProfileAuthService {
  int generation = 0;
  @override
  int get sessionGeneration => generation;
  @override
  bool get isLoggedIn => true;
  @override
  bool get canReadProfile => true;
  @override
  bool get canWriteProfile => true;
  @override
  bool get canReadLibrary => true;
  @override
  Future<String> getValidAccessToken() async => 'fixture-token';
}

http.Response _ok(Map<String, Object?> payload) =>
    http.Response(jsonEncode({'status': 200, ...payload}), 200);

Map<String, Object?> _card(String id, {String content = 'safe'}) => {
  'kind': 'series',
  'id': id,
  'series': {
    'id': 80,
    'title': 'Fixture',
    'state': 'active',
    'content_rating': content,
  },
  'started_at': '2026-12-03T10:00:00Z',
  'ended_at': '2026-12-03T11:00:00Z',
  'update_count': 4,
  'is_private': true,
  'state': {'from': 'reading', 'to': 'completed'},
  'rating': {'from': 75, 'to': 80},
  'progress': {
    'chapter': {'from': 12, 'to': 17.5},
    'volume': {'from': 1, 'to': 2},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalizationService().init();
  });
  ProfileDetails details(
    Object? banner,
    Object? frame, {
    bool missing = false,
  }) => ProfileDetails.fromJson({
    if (!missing) 'banner': banner,
    'banner_frame': frame,
  });

  test(
    'banner upload receipts require the same original URL and exact frame',
    () async {
      final auth = _Auth();
      addTearDown(auth.dispose);
      final requests = <String>[];
      const upload = {
        'source': 'upload',
        'url': 'https://example.org/verified.webp',
      };
      final api = OwnerProfileService(
        auth,
        client: MockClient((request) async {
          requests.add(request.method);
          if (request.method == 'PUT') return _ok({'data': upload});
          expect(jsonDecode(request.body), {
            'banner_frame': {'x': 74, 'y': 20, 'zoom': 200},
          });
          return _ok({'data': {}});
        }),
      );
      addTearDown(api.dispose);
      const frame = BannerFrame(x: 73.8, y: 20.1, zoom: 200);
      final baseline = details(null, frame.toJson());
      final bytes = Uint8List.fromList([1, 2, 3]);
      final partial = await api.saveBanner(
        baseline: baseline,
        frame: frame,
        current: () => true,
        readback: () async => details(upload, {'x': 50, 'y': 50, 'zoom': 100}),
        upload: (bytes, 'png'),
      );
      expect(partial.state, BannerSaveState.partial);
      expect(partial.discardUpload, isTrue);
      expect(partial.requiresReload, isFalse);
      final verified = await api.saveBanner(
        baseline: partial.confirmed!,
        frame: frame,
        current: () => true,
        readback: () async => details(upload, frame.toJson()),
      );
      expect(verified.state, BannerSaveState.verified);
      expect(requests, ['PUT', 'PATCH', 'PATCH']);
      final unrelated = await api.saveBanner(
        baseline: baseline,
        frame: frame,
        current: () => true,
        readback: () async => details({
          'source': 'upload',
          'url': 'https://example.org/other.webp',
        }, frame.toJson()),
        upload: (bytes, 'png'),
      );
      expect(unrelated.state, BannerSaveState.uncertain);
      expect(unrelated.requiresReload, isTrue);
      expect(details(null, null, missing: true).bannerAbsent, isFalse);
      expect(details(null, null).bannerAbsent, isTrue);
    },
  );

  test(
    'an uncertain upload does not patch an unknown banner or resend the file',
    () async {
      final auth = _Auth();
      addTearDown(auth.dispose);
      var requests = 0;
      final api = OwnerProfileService(
        auth,
        client: MockClient((request) async {
          expect(request.method, 'PUT');
          requests++;
          return http.Response('unavailable', 503);
        }),
      );
      addTearDown(api.dispose);
      const frame = BannerFrame();
      final baseline = details(null, frame.toJson());
      final result = await api.saveBanner(
        baseline: baseline,
        frame: frame,
        current: () => true,
        readback: () async => baseline,
        upload: (Uint8List.fromList([1]), 'png'),
      );
      expect(result.state, BannerSaveState.uncertain);
      expect(result.discardUpload, isTrue);
      expect(result.requiresReload, isTrue);
      expect(requests, 1);
    },
  );

  test('owner activity preserves the cursor and grouped changes', () async {
    final auth = _Auth();
    addTearDown(auth.dispose);
    final queries = <Map<String, String>>[];
    final api = OwnerProfileService(
      auth,
      client: MockClient((request) async {
        queries.add(request.url.queryParameters);
        expect(request.url.path, '/v2/my/activity');
        return _ok({
          'pagination': {'cursor': 'opaque?+/', 'more': queries.length == 1},
          'data': [
            _card('3h:s:opaque'),
            _card('3h:s:blocked', content: 'erotica'),
            {..._card('3h:future'), 'kind': 'future'},
            {
              ..._card('3h:bulk'),
              'kind': 'bulk',
              'action': 'added',
              'series_count': 80,
            },
          ],
        });
      }),
    );
    addTearDown(api.dispose);
    final first = await api.activity(
      ratings: {'safe'},
      filters: {'window': '3h', 'type': 'manga'},
      cursor: null,
      current: () => true,
    );
    final second = await api.activity(
      ratings: {'safe'},
      filters: {'window': '3h', 'type': 'manga'},
      cursor: first.cursor,
      current: () => true,
    );
    expect(first.cursor, 'opaque?+/');
    expect(second.cursor, isNull);
    expect(queries.last, {...queries.first, 'cursor': 'opaque?+/'});
    final card = first.cards.first as SeriesActivityCard;
    expect(card.started, DateTime.utc(2026, 12, 3, 10));
    expect(card.isPrivate, isTrue);
    expect(card.state, (from: 'reading', to: 'completed'));
    expect(card.rating, (from: 75, to: 80));
    expect(card.chapter, (from: 12, to: 17.5));
    expect(card.volume, (from: 1, to: 2));
    expect((first.cards.last as BulkActivityCard).count, 80);
    expect(first.cards, hasLength(2));
  });

  test('profile response from a replaced account never returns', () async {
    final auth = _Auth();
    addTearDown(auth.dispose);
    final api = OwnerProfileService(
      auth,
      client: MockClient((request) async {
        auth.generation += 2;
        return _ok({
          'data': {'bio': 'Old owner fixture', 'banner': null},
        });
      }),
    );
    addTearDown(api.dispose);
    await expectLater(api.profile(() => true), throwsA(isA<Exception>()));
  });

  test(
    'profile writes use the documented partial fields and never retry',
    () async {
      final auth = _Auth();
      addTearDown(auth.dispose);
      var requests = 0;
      final api = OwnerProfileService(
        auth,
        client: MockClient((request) async {
          requests++;
          expect(request.method, 'PATCH');
          expect(request.url.path, '/v2/my/profile');
          expect(jsonDecode(request.body), {
            'bio': '**Hello**',
            'links': ['https://example.org'],
          });
          return http.Response('unavailable', 503);
        }),
      );
      addTearDown(api.dispose);
      await expectLater(
        api.updateAbout('', ['javascript:bad'], () => true),
        throwsFormatException,
      );
      expect(requests, 0);
      await expectLater(
        api.updateAbout('**Hello**', ['https://example.org'], () => true),
        throwsA(isA<Exception>()),
      );
      expect(requests, 1);
      expect(BannerFrame.fromJson({'x': -1, 'y': 500, 'zoom': 4}).toJson(), {
        'x': 0,
        'y': 100,
        'zoom': 10,
      });
    },
  );

  test('pace and zero progress use eligible measured rows', () {
    final series = Series.fromJson({'id': 1, 'title': 'Fixture'});
    final rows = [
      LibraryEntry(
        id: '1',
        series: series,
        state: 'plan_to_read',
        progressChapter: 0,
      ),
      LibraryEntry(
        id: '2',
        series: series,
        state: 'considering',
        progressVolume: 0,
      ),
      LibraryEntry(
        id: '3',
        series: series,
        state: 'reading',
        progressChapter: 0,
      ),
      LibraryEntry(id: '4', series: series, state: 'paused'),
      LibraryEntry(
        id: '5',
        series: series,
        state: 'reading',
        progressChapter: 100,
        startDate: '2026-12-01',
        finishDate: '2026-12-02',
      ),
      LibraryEntry(
        id: '6',
        series: series,
        state: 'completed',
        progressChapter: 8.5,
        startDate: '2026-12-01',
        finishDate: '2026-12-02',
      ),
      LibraryEntry(
        id: '7',
        series: series,
        state: 'completed',
        progressChapter: 30,
        startDate: '2026-12-04',
        finishDate: '2026-12-02',
      ),
      LibraryEntry(
        id: '8',
        series: series,
        state: 'completed',
        startDate: '2026-12-05',
        finishDate: '2026-12-05',
      ),
    ];
    final metrics = ProfileMetrics(rows, today: DateTime.utc(2026, 12, 6));
    expect(metrics.zeroProgress, 1);
    expect(metrics.finishedRate, 75);
    expect(metrics.averageDays, .5);
    expect(metrics.chaptersPerDay, 4.25);
    expect(metrics.datedCompletions, 2);
  });

  test(
    'metrics distinguish empty denominators and preserve fractional progress',
    () {
      final today = DateTime.utc(2026, 12, 6);
      final series = Series.fromJson({'id': 1, 'title': 'Fixture'});
      final metrics = ProfileMetrics([
        LibraryEntry(
          id: '1',
          series: series,
          state: 'completed',
          progressChapter: 17.5,
          createdAt: '2026-12-01T00:00:00Z',
          startDate: '2026-12-01',
          finishDate: '2026-12-01',
          rating: 80,
          isPrivate: true,
        ),
        LibraryEntry(id: '2', series: series, state: 'plan_to_read'),
      ], today: today);
      expect(metrics.chapters, 17.5);
      expect(metrics.meanScore, 80);
      expect(metrics.completionRate, 50);
      expect(metrics.finishedRate, 100);
      expect(metrics.averageDays, 0);
      expect(metrics.chaptersPerDay, 17.5);
      expect(metrics.libraryAge, 5);
      expect(metrics.knownPercentage((entry) => entry.series.hasAnime), isNull);
      final empty = ProfileMetrics(const [], today: today);
      expect(empty.meanScore, isNull);
      expect(empty.chapters, 0);
      expect(empty.completionRate, isNull);
    },
  );

  test('unrated scores and invalid progress do not become measurements', () {
    final series = Series.fromJson({'id': 1, 'title': 'Fixture'});
    final rows = [
      LibraryEntry(id: '1', series: series, state: 'reading', rating: 0),
      LibraryEntry(
        id: '2',
        series: series,
        state: 'reading',
        rating: 101,
        progressChapter: 0,
        progressVolume: -1,
      ),
      LibraryEntry(
        id: '3',
        series: series,
        state: 'reading',
        rating: -1,
        progressVolume: 0,
      ),
      LibraryEntry(
        id: '4',
        series: series,
        state: 'reading',
        rating: 80,
        progressChapter: 1.5,
      ),
    ];
    final metrics = ProfileMetrics(rows, today: DateTime.utc(2026, 12, 6));
    expect(metrics.zeroProgress, 1);
    expect(metrics.chapters, 1.5);
    expect(metrics.meanScore, 80);
    expect(metrics.highest?.id, '4');
    expect(
      ProfileMetrics([rows.first], today: DateTime.utc(2026, 12, 6)).meanScore,
      isNull,
    );
  });

  for (final outcome in ['partial', 'uncertain', 'replaced owner']) {
    testWidgets('bio editor keeps a verified draft boundary after $outcome', (
      tester,
    ) async {
      final readback = Completer<({ProfileDetails? latest, bool accepted})>();
      var current = true;
      var writes = 0;
      final initial = ProfileDetails.fromJson({
        'bio': 'Original',
        'links': ['https://example.org/old'],
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            showTooltips: true,
            palette: EirenYuPalette.dark,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ProfileAboutEditor(
                      initial: initial,
                      current: () => current,
                      save: (bio, links) {
                        writes++;
                        expect(bio, 'Edited biography');
                        expect(links, ['https://example.org/new']);
                        return readback.future;
                      },
                    ),
                  ),
                ),
                child: const Text('Open editor'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open editor'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.first, 'Edited biography');
      await tester.enterText(fields.at(1), 'https://example.org/new');
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(writes, 1);
      if (outcome == 'replaced owner') current = false;
      readback.complete((
        latest: outcome == 'uncertain'
            ? null
            : ProfileDetails.fromJson({
                'bio': 'Edited biography',
                'links': ['https://example.org/old'],
              }),
        accepted: true,
      ));
      await tester.pumpAndSettle();
      if (outcome == 'partial') {
        expect(find.textContaining('Some changes were saved'), findsOneWidget);
      } else if (outcome == 'uncertain') {
        expect(
          find.textContaining('Could not verify the save'),
          findsOneWidget,
        );
      } else {
        expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, 'Save'))
              .onPressed,
          isNull,
        );
      }
      expect(find.text('Edited biography'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Open editor'), findsOneWidget);
      expect(writes, 1);
    });
  }
}
