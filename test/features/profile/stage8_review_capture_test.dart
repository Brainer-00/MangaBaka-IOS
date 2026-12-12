import 'dart:convert';
import 'dart:io' show Directory;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_presets.dart';
import 'package:mangabaka_app/features/browse/models/mix_result.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_dna_section.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_controller.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/library/import/import_review_details.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_discovery_service.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/features/library/import/library_transfer_screen.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/models/library_sync_status.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/models/mb_profile.dart';
import 'package:mangabaka_app/features/profile/screens/profile_screen.dart';
import 'package:mangabaka_app/features/profile/services/owner_profile_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_metrics.dart';
import 'package:mangabaka_app/features/profile/services/snapshot_service.dart';
import 'package:mangabaka_app/features/profile/widgets/statistics/profile_dashboard.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/library_identity.dart';
import '../../support/review_capture.dart';

class _CaptureAuth extends ProfileAuthService with WidgetLibraryIdentity {
  bool signedIn = true;
  bool anonymous = false;

  @override
  bool get isLoggedIn => signedIn;
  @override
  bool get canReadProfile => signedIn;
  @override
  bool get canWriteProfile => signedIn;
  @override
  MbProfile? get cachedProfile => signedIn
      ? MbProfile(
          id: 'synthetic-fixture',
          role: 'user',
          scopes: const ['profile', 'profile.write', 'library.read'],
          nickname: anonymous ? null : 'Evening Reader',
          preferredUsername: anonymous ? null : 'eveningreader',
          avatarUrl: _avatarUrl,
        )
      : null;
  @override
  Future<MbProfile> fetchProfile({bool forceRefresh = false}) async =>
      cachedProfile!;
  @override
  Future<String> getValidAccessToken() async => 'fixture-only';
}

final _entries = [
  for (var i = 0; i < 24; i++)
    LibraryEntry(
      id: 'e$i',
      series: Series.fromJson({
        'id': i + 1,
        'title': [
          'Paper Moons',
          'River Archive',
          'Last Tram',
          'Cedar Pavilion',
        ][i % 4],
        'state': 'active',
        'content_rating': ['safe', 'suggestive', 'erotica'][i % 3],
        'type': ['manga', 'novel', 'manhwa', 'oel'][i % 4],
        'rating': 58 + i % 35,
        'year': 1999 + i,
        'status': 'completed',
        'genres': ['Drama', if (i % 2 == 0) 'Adventure'],
        'tags': ['Found Family', if (i % 2 == 0) 'Journey'],
        'authors': ['Fixture Author ${i % 3}'],
      }),
      state: ['completed', 'reading', 'paused', 'plan_to_read'][i % 4],
      isPrivate: i % 5 == 0,
      numberOfRereads: i % 3,
      progressChapter: (i * 4 + 3) / 2,
      progressVolume: i ~/ 3,
      rating: (58 + i % 35) + [-4, 0, 7][i % 3],
      startDate: '2026-11-20',
      finishDate: i % 4 == 0 ? '2026-11-25' : null,
      createdAt: '2025-08-08T00:00:00Z',
    ),
];
final _days = {
  for (var i = 0; i < 365; i++)
    DateTime.utc(2026, 12, 6).subtract(Duration(days: i)): i % 7 < 3
        ? i % 5
        : 0,
};

class _CaptureSeriesSearch extends Fake implements SeriesSearchService {
  @override
  Future<({List<Series> items, int? count, int? nextPage})> searchCatalogue({
    required String query,
    required SearchFilters filters,
    required String sortBy,
    required int page,
    required Set<String> allowedRatings,
    String? excludeUserId,
  }) async => (items: [_entries.first.series], count: 1, nextPage: null);
}

class _CaptureLibrary extends Fake implements LibraryService {
  @override
  final syncStatus = ValueNotifier(const LibrarySyncStatus());
  @override
  Future<void> performInitialSyncIfNeeded() async {}
  @override
  Future<void> syncLibrary() async {}
  @override
  Future<bool> isLibraryIncomplete() async => false;
  @override
  Stream<List<LibraryEntry>> watchEntriesFromDb() => Stream.value(_entries);
}

class _CaptureRails extends Fake implements SnapshotService {
  @override
  Future<List<LibraryEntry>> fetchSnapshot({
    required String sortBy,
    int page = 1,
    int limit = 10,
  }) async => page == 1 ? _entries.take(4).toList() : [];
}

http.Response _response(Map<String, Object?> data) => http.Response(
  jsonEncode({'status': 200, ...data}),
  200,
  headers: {'content-type': 'application/json'},
);

const _bannerUrl = 'https://example.org/synthetic-profile-banner.webp';
const _avatarUrl = 'https://example.org/synthetic-profile-avatar.webp';

Future<void> _cacheBanner(WidgetTester tester) => tester.runAsync(() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const bounds = Rect.fromLTWH(0, 0, 780, 380);
  canvas.drawRect(
    bounds,
    Paint()
      ..shader = ui.Gradient.linear(bounds.topLeft, bounds.bottomRight, const [
        Color(0xff263854),
        Color(0xff181827),
      ]),
  );
  canvas.drawCircle(
    const Offset(570, 116),
    72,
    Paint()..color = const Color(0xffe8b3a1),
  );
  for (var ridge = 0; ridge < 4; ridge++) {
    final y = 162.0 + 38 * ridge;
    final path = Path()
      ..moveTo(0, y)
      ..quadraticBezierTo(150, y - 112, 315, y + 10)
      ..quadraticBezierTo(500, y + 100, 780, y - 16)
      ..lineTo(780, 380)
      ..lineTo(0, 380)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = Color.lerp(
          const Color(0xff829997),
          const Color(0xff111c2f),
          ridge / 3,
        )!,
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(780, 380);
  picture.dispose();
  final cache = PaintingBinding.instance.imageCache;
  for (final (url, widths) in [
    (_bannerUrl, <int?>[null, 480]),
    (_avatarUrl, <int?>[240, 480]),
  ]) {
    for (final width in widths) {
      final key = await ResizeImage.resizeIfNeeded(
        width,
        null,
        NetworkImage(url),
      ).obtainKey(ImageConfiguration.empty);
      cache.evict(key);
      cache.putIfAbsent(
        key,
        () => OneFrameImageStreamCompleter(
          Future.value(ImageInfo(image: image.clone())),
        ),
      );
    }
  }
  image.dispose();
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await prepareWidgetLibraryIdentity();
    await LocalizationService().init();
    await loadReviewFonts();
  });

  Widget app(Widget child, MbPalette palette) => MaterialApp(
    theme: AppTheme.build(showTooltips: true, palette: palette),
    builder: (_, navigator) =>
        RepaintBoundary(key: reviewCaptureKey, child: navigator),
    home: child,
  );

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('Stage 8 owner Profile tabs and banner editor', (tester) async {
    phone(tester);
    await resetServiceLocator();
    SharedPreferences.setMockInitialValues({});
    SettingsManager.resetForTesting();
    final auth = _CaptureAuth();
    final library = _CaptureLibrary();
    getIt.registerSingleton<ProfileAuthService>(auth);
    getIt.registerSingleton<LibraryService>(library);
    getIt.registerSingleton<SnapshotService>(_CaptureRails());
    getIt.registerSingleton<SeriesSearchService>(_CaptureSeriesSearch());
    final publisherDirectory = PublisherDiscoveryService(
      client: MockClient((request) async {
        expect(request.url.queryParameters['q'], 'Paper');
        return _response({
          'pagination': {'page': 1, 'limit': 20, 'next': null, 'count': 1},
          'data': [
            {'id': 45, 'name': 'Paper House Press'},
          ],
        });
      }),
    );
    getIt.registerSingleton<PublisherDiscoveryService>(publisherDirectory);
    var failActivityContinuation = false;
    final activityCursors = <String?>[];
    final activityEventTypes = <List<String>?>[];

    final api = OwnerProfileService(
      auth,
      client: MockClient((request) async {
        switch (request.url.path) {
          case '/v2/my/profile':
            return _response({
              'data': {
                'bio':
                    'Reading long journeys and quiet mysteries.\n\n**On my shelf** · stories worth returning to.',
                'links': ['https://example.org'],
                'banner': auth.anonymous
                    ? null
                    : {'url': _bannerUrl, 'cropped_url': _bannerUrl},
                'banner_frame': {'x': 50, 'y': 50, 'zoom': 100},
              },
            });
          case '/v2/my/profile/blocks':
            return _response({
              'data': {
                'blocks': [
                  {
                    'key': 'activity_heatmap',
                    'version': 1,
                    'state': 'ready',
                    'data': {
                      'days': [
                        for (final entry in _days.entries)
                          {
                            'date': entry.key.toIso8601String().substring(
                              0,
                              10,
                            ),
                            'count': entry.value,
                          },
                      ],
                    },
                  },
                ],
              },
            });
          case '/v2/my/activity':
            final cursor = request.url.queryParameters['cursor'];
            activityCursors.add(cursor);
            activityEventTypes.add(
              request.url.queryParametersAll['event_type'],
            );
            if (cursor == null) {
              return _response({
                'pagination': {'more': true, 'cursor': 'older'},
                'data': [],
              });
            }
            if (failActivityContinuation) {
              return http.Response('Temporary failure', 503);
            }
            return _response({
              'pagination': {'more': false, 'cursor': null},
              'data': [
                {
                  'kind': 'series',
                  'id': '3h:fixture',
                  'series': {
                    'id': 1,
                    'title': 'Paper Moons',
                    'state': 'active',
                    'type': 'manga',
                    'content_rating': 'safe',
                  },
                  'is_private': true,
                  'started_at': '2026-12-06T11:00:00Z',
                  'ended_at': '2026-12-06T11:50:00Z',
                  'update_count': 3,
                  'state': {'from': 'reading', 'to': 'completed'},
                  'progress': {
                    'chapter': {'from': 41, 'to': 52.5},
                    'volume': null,
                  },
                },
                {
                  'kind': 'bulk',
                  'id': '3h:bulk:fixture',
                  'action': 'added',
                  'series_count': 62,
                  'started_at': '2026-12-04T16:00:00Z',
                  'ended_at': '2026-12-04T16:04:00Z',
                  'update_count': 62,
                },
              ],
            });
        }
        throw StateError('Unexpected profile fixture call');
      }),
    );
    addTearDown(() async {
      api.dispose();
      auth.dispose();
      library.syncStatus.dispose();
      await resetServiceLocator();
    });
    await _cacheBanner(tester);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        app(ProfileScreen(service: api), EirenYuPalette.dark),
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await tester.pumpAndSettle();
    expect(find.text('Evening Reader'), findsOneWidget);
    expect(find.byTooltip('Copy username'), findsOneWidget);
    await captureReviewWidget(tester, 'stage8-01-overview-dark-expanded');
    final avatar = find.bySemanticsLabel('Profile photo');
    final banner = find.bySemanticsLabel('Profile banner');
    expect(tester.getCenter(avatar).dx, lessThan(tester.getCenter(banner).dx));
    await tester.tap(avatar);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await captureReviewWidget(tester, 'stage9-profile-avatar-viewer');
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(banner);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await captureReviewWidget(tester, 'stage9-profile-banner-viewer');
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit banner'));
    await tester.pumpAndSettle();
    expect(find.text('Choose photo or file'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    await captureReviewWidget(tester, 'stage8-02-banner-editor');
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Activity').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await captureReviewWidget(
      tester,
      'stage8-03-overview-to-activity-transition',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Bulk addition'), findsOneWidget);
    await captureReviewWidget(tester, 'stage8-04-owner-activity');
    expect(activityCursors.take(2), [null, 'older']);
    final state = tester.state<ProfileScreenState>(find.byType(ProfileScreen));
    final firstRefresh = state.refresh();
    final secondRefresh = state.refresh();
    expect(identical(firstRefresh, secondRefresh), isTrue);
    await tester.pumpAndSettle();
    await firstRefresh;
    expect(activityCursors, [null, 'older', null, 'older']);
    failActivityContinuation = true;
    final failedRefresh = state.refresh();
    await tester.pumpAndSettle();
    await failedRefresh;
    await tester.pumpAndSettle();
    expect(activityCursors.skip(4).take(2), [null, 'older']);
    final staleCard = find.textContaining('Bulk addition');
    expect(staleCard, findsOneWidget);
    final activityScroll = find
        .ancestor(of: staleCard, matching: find.byType(Scrollable))
        .first;
    final retry = find.widgetWithText(TextButton, 'Retry');
    await tester.scrollUntilVisible(retry, 90, scrollable: activityScroll);
    await captureReviewWidget(tester, 'stage8-activity-retained-retry');
    failActivityContinuation = false;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(activityCursors.skip(6).take(2), [null, 'older']);
    expect(find.widgetWithText(InputChip, 'Series'), findsNothing);
    expect(find.widgetWithText(InputChip, 'Publisher'), findsNothing);
    await tester.dragFrom(const Offset(175, 410), const Offset(0, 580));
    await tester.pumpAndSettle();
    final activityFilter = find.byTooltip('Update type').hitTestable();
    await tester.tap(activityFilter);
    await tester.pumpAndSettle();
    expect(find.text('Added & removed'), findsOneWidget);
    await captureReviewWidget(tester, 'stage9-activity-event-types');
    await tester.tap(find.text('Added & removed'));
    await tester.pumpAndSettle();
    expect(activityEventTypes.last, ['entry_added', 'entry_removed']);
    await tester.tap(find.text('Statistics').first);
    await tester.pumpAndSettle();
    await tester.dragFrom(const Offset(190, 420), const Offset(0, 350));
    await tester.pumpAndSettle();
    await captureReviewWidget(tester, 'stage8-05-statistics-dark');
    final expanded = tester.getTopLeft(find.byType(TabBar)).dy;
    await tester.dragFrom(const Offset(190, 620), const Offset(0, -425));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(TabBar)).dy, lessThan(expanded));
    await captureReviewWidget(tester, 'stage8-06-statistics-collapsed');
    await tester.pumpWidget(const SizedBox.shrink());
    auth.anonymous = true;
    await tester.pumpWidget(
      app(ProfileScreen(service: api), EirenYuPalette.light),
    );
    await tester.pumpAndSettle();
    expect(find.text('Anonymous reader'), findsOneWidget);
    expect(find.byTooltip('Copy username'), findsNothing);
    await captureReviewWidget(tester, 'stage8-07-anonymous-light');
    await tester.pumpWidget(const SizedBox.shrink());
    auth.signedIn = false;
    await tester.pumpWidget(
      app(ProfileScreen(service: api), EirenYuPalette.light),
    );
    await tester.pumpAndSettle();
    await captureReviewWidget(tester, 'stage8-08-signed-out-light');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Stage 8 transfer catalogue and categorical chart captures', (
    tester,
  ) async {
    phone(tester);
    const directories = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      directories,
      (_) async => Directory.systemTemp.path,
    );
    final auth = _CaptureAuth();
    final library = _CaptureLibrary();
    getIt.registerSingleton<ProfileAuthService>(auth);
    getIt.registerSingleton<LibraryService>(library);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(directories, null);
      await getIt.unregister<LibraryService>();
      await getIt.unregister<ProfileAuthService>();
    });
    await tester.pumpWidget(
      app(const LibraryTransferScreen(), EirenYuPalette.light),
    );
    await tester.pumpAndSettle();
    Future<void> ready() async {
      final context = tester.element(find.byType(LibraryTransferScreen));
      await tester.runAsync(() async {
        for (final logo in ['myanimelist', 'anilist', 'mihon']) {
          final asset = AssetImage('assets/icons/transfer_$logo.png');
          Object? failure;
          await precacheImage(
            asset,
            context,
            onError: (error, _) => failure = error,
          );
          expect(failure, isNull, reason: 'Decode service logo $logo');
        }
      });
      await tester.pumpAndSettle();
      for (final logo in ['myanimelist', 'anilist']) {
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Image &&
                widget.image is AssetImage &&
                (widget.image as AssetImage).assetName ==
                    'assets/icons/transfer_$logo.png',
          ),
          findsWidgets,
        );
      }
    }

    await ready();
    expect(find.text('IMPORT / EXPORT'), findsOneWidget);
    await captureReviewWidget(tester, 'stage8-09-transfer-catalogue-light');
    await tester.pumpWidget(
      app(const LibraryTransferScreen(), EirenYuPalette.dark),
    );
    await tester.pumpAndSettle();
    await ready();
    await captureReviewWidget(tester, 'stage8-09-transfer-catalogue-dark');
    final vertical = find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    );
    final catalogueScroll = tester
        .state<ScrollableState>(vertical.first)
        .position;
    catalogueScroll.jumpTo(catalogueScroll.maxScrollExtent);
    await tester.pumpAndSettle();
    await captureReviewWidget(tester, 'stage10-r1-transfer-catalogue-lower');
    catalogueScroll.jumpTo(0);
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    for (final (label, id) in [
      ('MangaBaka', 'mangabaka-restore'),
      ('MyAnimeList', 'myanimelist'),
      ('AniList', 'anilist'),
      ('MangaUpdates', 'mangaupdates'),
      ('ComicK', 'comick'),
      ('Universal CSV / JSON', 'universal'),
      ('Plain-text titles', 'plain-text'),
      ('Kitsu', 'kitsu'),
      ('Anime-Planet', 'anime-planet'),
      ('Mihon and compatible forks', 'mihon'),
      ('Add MangaBaka tracking to a backup', 'mihon-relink'),
    ]) {
      final choice = find.widgetWithText(ListTile, label).first;
      await tester.scrollUntilVisible(choice, 190, scrollable: vertical.first);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(navigator.canPop(), isTrue);
      await captureReviewWidget(tester, 'stage9-transfer-$id-source');
      if (id == 'anilist') {
        expect(find.text('Load public library'), findsOneWidget);
      }
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('IMPORT / EXPORT'), findsOneWidget);
    }
    tester.state<ScrollableState>(vertical.first).position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    await captureReviewWidget(tester, 'stage8-09-transfer-export-dark');
    await tester.tap(find.text('Export MyAnimeList XML'));
    await tester.pumpAndSettle();
    await captureReviewWidget(tester, 'stage9-transfer-export-options');
    navigator.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Portable JSON'));
    await tester.pumpAndSettle();
    expect(find.text('Export portable JSON'), findsOneWidget);
    await captureReviewWidget(
      tester,
      'stage9-transfer-portable-export-options',
    );
    final readLinks = find.widgetWithText(
      SwitchListTile,
      'Include reading links',
    );
    await tester.ensureVisible(readLinks);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(readLinks).value, isFalse);
    await captureReviewWidget(tester, 'stage10-r1-portable-privacy-options');
    navigator.pop();
    await tester.pumpAndSettle();
    for (final (label, palette) in [
      ('light', EirenYuPalette.light),
      ('nord', ThemePresets.byId('nord')!.dark!),
    ]) {
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ListView(
              children: [
                MixDnaSection(
                  dna: const [
                    MixDnaTag(tagId: 4, name: 'Adventure', weight: 11),
                    MixDnaTag(tagId: 6, name: 'Low fantasy', weight: 8),
                    MixDnaTag(tagId: 10, name: 'Found family', weight: 6),
                    MixDnaTag(tagId: 20, name: 'Coming of age', weight: 3),
                    MixDnaTag(tagId: 30, name: 'Travel', weight: 2),
                    MixDnaTag(tagId: 21, name: 'Slow burn', weight: 1),
                  ],
                  l10n: LocalizationService(),
                ),
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ProfileHeatmap(days: _days),
                ),
              ],
            ),
          ),
          palette,
        ),
      );
      await tester.pumpAndSettle();
      await captureReviewWidget(tester, 'stage8-10-heatmap-and-mix-dna-$label');
    }
    await tester.pumpWidget(
      app(
        Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              ProfileDashboard(
                metrics: ProfileMetrics(
                  _entries,
                  today: DateTime.utc(2026, 12, 6),
                ),
                heatmap: _days,
                open: (_) {},
              ),
            ],
          ),
        ),
        EirenYuPalette.light,
      ),
    );
    await tester.pumpAndSettle();
    await captureReviewWidget(tester, 'stage8-11-statistics-light');
    for (final (label, filename) in [
      ('Scores', 'score-histogram'),
      ('Media type', 'media-and-content-donuts'),
      ('Publication year', 'publication-histogram'),
      ('Top tags', 'themes-tags-and-creators'),
    ]) {
      await Scrollable.ensureVisible(
        tester.element(find.text(label)),
        alignment: .1,
      );
      await tester.pumpAndSettle();
      if (label == 'Scores') {
        final chart = find
            .ancestor(of: find.text(label), matching: find.byType(Card))
            .first;
        await tester.drag(
          find.descendant(
            of: chart,
            matching: find.byType(SingleChildScrollView),
          ),
          const Offset(-280, 0),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('60–<70'));
        await tester.pumpAndSettle();
        expect(find.textContaining('60–<70 · '), findsOneWidget);
      }
      await captureReviewWidget(tester, 'stage8-$filename');
    }
    await tester.ensureVisible(find.text('Score comparison'));
    await tester.pumpAndSettle();
    await tester.dragFrom(const Offset(175, 640), const Offset(0, -315));
    await tester.pumpAndSettle();
    await captureReviewWidget(tester, 'stage8-12-score-comparison-light');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('donut and scatter interrupt an in-progress dataset change', (
    tester,
  ) async {
    phone(tester);
    final data = ValueNotifier<List<LibraryEntry>>(_entries);
    addTearDown(data.dispose);
    List<LibraryEntry> revised(String status, int score) => [
      for (final (index, entry) in _entries.indexed)
        LibraryEntry(
          id: entry.id,
          series: entry.series,
          state: index.isEven ? status : 'reading',
          rating: index.isEven ? score : 40,
        ),
    ];
    await tester.pumpWidget(
      app(
        Scaffold(
          body: ListView(
            children: [
              ValueListenableBuilder(
                valueListenable: data,
                builder: (context, rows, _) => ProfileDashboard(
                  metrics: ProfileMetrics(
                    rows,
                    today: DateTime.utc(2026, 12, 6),
                  ),
                  heatmap: _days,
                  open: (_) {},
                ),
              ),
            ],
          ),
        ),
        EirenYuPalette.dark,
      ),
    );
    await tester.pumpAndSettle();

    dynamic painter(String type) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .firstWhere((painter) => painter.runtimeType.toString() == type);
    final before = (painter('_ReadingArcs').weights as List<double>).toList();
    final pointBefore =
        (painter('_ScorePlot').positions as Map<String, Offset>)['1']!;
    data.value = revised('completed', 95);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    final between = (painter('_ReadingArcs').weights as List<double>).toList();
    final pointBetween =
        (painter('_ScorePlot').positions as Map<String, Offset>)['1']!;
    expect(between, isNot(equals(before)));
    expect(pointBetween.dy, inExclusiveRange(pointBefore.dy, 95));
    await Scrollable.ensureVisible(
      tester.element(find.text('Reading state')),
      alignment: .1,
    );
    await tester.pump();
    await captureReviewWidget(tester, 'stage8-donut-dataset-transition');
    data.value = revised('paused', 10);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(
      (painter('_ScorePlot').positions as Map<String, Offset>)['1']!.dy,
      10,
    );
    expect(painter('_ReadingArcs').weights, [12.0, 12.0]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Stage 8 review shows the pending fields and invalid values', (
    tester,
  ) async {
    phone(tester);
    final row =
        ImportRow(
            'Imported Paper Moons',
            sourceLists: const {'Weekend reads'},
            tracking: ImportTracking.fromFields({
              'rating': 87.5,
              'progress_chapter': 23.5,
              'progress_volume': 2,
              'start_date': '2026-11-01',
              'finish_date': '2026-10-01',
              'number_of_rereads': 1,
              'note': 'Check the next edition.',
              'priority': 20,
              'is_private': true,
            }),
          )
          ..candidates = [_entries.first.series]
          ..status = ImportRowStatus.matched;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: ListView(
            children: [
              ImportReviewDetails(
                row,
                'reading',
                destinationLists: const ['Private weekend list'],
              ),
            ],
          ),
        ),
        EirenYuPalette.dark,
      ),
    );
    await tester.tap(find.text('Tracking details'));
    await tester.pumpAndSettle();
    expect(find.text('23.5'), findsOneWidget);
    expect(find.text('Invalid value · omitted'), findsNWidgets(2));
    expect(find.text('Weekend reads'), findsOneWidget);
    expect(find.text('Private weekend list'), findsOneWidget);
    await captureReviewWidget(tester, 'stage8-import-review-tracking');
  });
}
