import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/widgets/design/mb_segmented_selector.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/database/database.dart'
    show LibraryCacheLease;
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_keys.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/widgets/design/mb_screen_header.dart';
import 'package:mangabaka_app/features/home/widgets/home_rail.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/publisher/models/publisher_discovery.dart';
import 'package:mangabaka_app/features/publisher/screens/publisher_screens.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_discovery_service.dart';
import 'package:mangabaka_app/features/stacks/stack_controller.dart';
import 'package:mangabaka_app/features/stacks/stack_models.dart';
import 'package:mangabaka_app/features/stacks/stack_service.dart';
import 'package:mangabaka_app/features/stacks/stack_ui.dart';
import 'package:mangabaka_app/shared/widgets/floating_search_action.dart';
import 'package:mangabaka_app/shared/widgets/seamless_pagination.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/review_capture.dart' show fixturePortraitArtwork;

import 'publisher_discovery_service_test.dart'
    show pagination, publisher, response;

class _SignedOut extends Fake implements ProfileAuthService {
  @override
  LibraryCacheLease? get libraryLease => null;
  @override
  bool get isLoggedIn => false;
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

const _captureKey = ValueKey('stage-63c-capture');

Future<void> _size(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _pump(WidgetTester tester, Widget child, {MbPalette? palette}) =>
    tester.pumpWidget(
      RepaintBoundary(
        key: _captureKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(
            showTooltips: true,
            palette: palette ?? EirenYuPalette.dark,
          ),
          home: child,
        ),
      ),
    );

Future<void> _capture(WidgetTester tester, String name) async {
  final output =
      Platform.environment['EIRENYU_STAGE63D_SCREENSHOTS'] ??
      Platform.environment['EIRENYU_STAGE63C_SCREENSHOTS'];
  if (output == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    await File('$output/$name.png').writeAsBytes(bytes.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (Platform.environment['EIRENYU_STAGE63D_SCREENSHOTS'] == null &&
        Platform.environment['EIRENYU_STAGE63C_SCREENSHOTS'] == null) {
      return;
    }
    for (final (family, paths) in [
      ('BakbakOne', ['assets/fonts/BakbakOne-Regular.ttf']),
      (
        'Outfit',
        [
          'assets/fonts/Outfit-Regular.ttf',
          'assets/fonts/Outfit-Medium.ttf',
          'assets/fonts/Outfit-SemiBold.ttf',
          'assets/fonts/Outfit-Bold.ttf',
        ],
      ),
      ('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']),
    ]) {
      final loader = FontLoader(family);
      for (final path in paths) {
        loader.addFont(rootBundle.load(path));
      }
      await loader.load();
    }
    AppTypography.setTestMode(false);
  });
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => Directory.systemTemp.path,
        );
    await resetServiceLocator();
    SharedPreferences.setMockInitialValues({});
    SettingsManager.resetForTesting();
    await SettingsManager().init();
    await LocalizationService().init();
  });

  testWidgets(
    'directory debounces alias searches, rejects stale results and retains filters',
    (tester) async {
      await _size(tester, const Size(390, 844));
      final requests = <Uri>[];
      final old = Completer<http.Response>();
      final service = PublisherDiscoveryService(
        client: MockClient((request) async {
          final uri = request.url;
          requests.add(uri);
          final query = uri.queryParameters['q'];
          if (query == 'old alias') return old.future;
          final name = query == 'current alias'
              ? 'Current match'
              : 'Example publisher';
          return response([
            {
              ...publisher(32, name: name),
              'series_count': 23,
              'logo': {
                'x150':
                    'https://uploads.mangabaka.org/publisher-logo/example.svg',
              },
            },
            publisher(21, name: 'Publisher without a logo'),
          ], pagination: pagination(uri, count: 2));
        }),
      );
      await fixturePortraitArtwork(
        tester,
        [
          'https://cdn.mangabaka.dev/imgproxy/plain/x150@1/${base64Url.encode(utf8.encode('https://uploads.mangabaka.org/publisher-logo/example.svg')).replaceAll('=', '')}.webp',
        ],
        [null],
        size: const Size(140, 74),
      );
      await _pump(tester, PublisherDirectory(service: service));
      await tester.pumpAndSettle();
      expect(find.text('23 series'), findsOneWidget);
      expect(find.byIcon(Icons.business_outlined), findsWidgets);
      final image = tester.widget<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      );
      expect(image.imageUrl, startsWith('https://cdn.mangabaka.dev/imgproxy/'));
      await _capture(tester, 'publisher-directory-phone');
      expect(requests.single.queryParameters['sort_by'], 'series_count_desc');

      await tester.tap(find.text('Most series'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fewest series').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Language'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Other').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'French');
      await tester.pumpAndSettle();
      await tester.tap(find.text('French').last);
      await tester.pump();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(requests.last.queryParametersAll['languages'], ['fr']);

      await tester.tap(find.byType(FloatingSearchAction));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      await tester.enterText(field, 'old alias');
      await tester.pump(const Duration(milliseconds: 200));
      expect(requests.last.queryParameters['q'], isNull);
      await tester.pump(const Duration(milliseconds: 140));
      expect(requests.last.queryParameters['q'], 'old alias');
      await tester.enterText(field, 'current alias');
      await tester.pump(const Duration(milliseconds: 340));
      await tester.pumpAndSettle();
      expect(find.text('Current match'), findsOneWidget);
      old.complete(
        response([
          publisher(32, name: 'Obsolete match'),
        ], pagination: pagination(requests[requests.length - 2], count: 1)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Obsolete match'), findsNothing);
      expect(requests.last.queryParameters['sort_by'], 'series_count_asc');
      expect(requests.last.queryParametersAll['languages'], ['fr']);
      expect(find.textContaining('Load more'), findsNothing);

      await tester.tap(find.byType(FloatingSearchAction));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(requests.last.queryParameters['q'], isNull);
      expect(requests.last.queryParametersAll['languages'], ['fr']);
      expect(requests.last.queryParameters['sort_by'], 'series_count_asc');
    },
  );

  testWidgets(
    'detail keeps bounded publisher shelves, lazy statistics and genuine sharing',
    (tester) async {
      await _size(tester, const Size(834, 1440));
      const hiddenCover = 'https://covers.example.test/literary-gem.jpg';
      await fixturePortraitArtwork(tester, [hiddenCover], [300]);
      final pending = <({Uri uri, Completer<http.Response> completion})>[];
      final requests = <Uri>[];
      final stats = Completer<http.Response>();
      final stackRequests = <http.Request>[];
      final sharing = <Uri>[];
      final stackClient = MockClient((request) async {
        stackRequests.add(request);
        return response([], pagination: pagination(request.url, count: 0));
      });
      final stackController = StackController(
        StackService(
          _SignedOut(),
          client: stackClient,
          rateLimit: RateLimitCoordinator(stackAdmissionSpacing: Duration.zero),
        ),
      );
      getIt.registerSingleton<StackController>(
        stackController,
        dispose: (value) => value.dispose(),
      );
      final service = PublisherDiscoveryService(
        client: MockClient((request) async {
          expect(request.headers.containsKey('Authorization'), isFalse);
          final uri = request.url;
          requests.add(uri);
          if (uri.path.endsWith('/stats')) return stats.future;
          if (uri.path.endsWith('/similar')) return response([]);
          if (uri.path.contains('/publishers/')) {
            return response({
              ...publisher(32, name: 'Example publisher'),
              'description': 'A publisher from the regression fixture.',
              'aliases': [
                {'title': 'Example imprint'},
              ],
            });
          }
          final gate = Completer<http.Response>();
          pending.add((uri: uri, completion: gate));
          return gate.future;
        }),
      );
      await _pump(
        tester,
        PublisherDetailPage(
          card: PublisherCard.fromJson(
            publisher(32, name: 'Example publisher'),
          ),
          service: service,
          share: (url) async => sharing.add(url),
        ),
      );
      await tester.pump();
      final selector = tester.widget<MbSegmentedSelector>(
        find.byType(MbSegmentedSelector),
      );
      expect(selector.labels, hasLength(2));
      expect(selector.selected, 0);
      expect(pending, hasLength(3));
      expect(requests.where((uri) => uri.path.endsWith('/stats')), isEmpty);
      expect(stackRequests.single.url.queryParameters['publisher_id'], '32');

      for (var round = 0; round < 2; round++) {
        for (final request
            in pending.where((row) => !row.completion.isCompleted).toList()) {
          final hidden = request.uri.path.endsWith('hidden-gems');
          expect(request.uri.queryParameters['publisher_id'], '32');
          request.completion.complete(
            response(
              hidden
                  ? [
                      {
                        'id': 70721,
                        'state': 'active',
                        'title': 'Moonlit Archive',
                        'content_rating': 'safe',
                        'cover': {'x350': hiddenCover},
                      },
                    ]
                  : [],
              pagination: hidden ? null : pagination(request.uri, count: 0),
            ),
          );
        }
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(pending, hasLength(6));
      expect(
        requests.where((uri) => uri.path == '/v2/publishers/32'),
        hasLength(1),
      );
      final headings = tester
          .widgetList<MbSectionHeader>(find.byType(MbSectionHeader))
          .toList();
      expect(headings.map((heading) => heading.title), [
        'All Series',
        'Newest publications',
        'Stacks',
        'Popular',
        'Highest Rated',
        'Trending',
        'Hidden Gems',
      ]);
      expect(
        headings.take(6).every((heading) => heading.onAction != null),
        isTrue,
      );
      expect(headings.last.onAction, isNull);
      expect(find.text('Moonlit Archive'), findsOneWidget);
      expect(find.byType(Divider), findsNWidgets(6));
      expect(
        find.text('Reader lists containing series from this publisher.'),
        findsOneWidget,
      );
      for (final shelf in PublisherShelf.values) {
        expect(find.textContaining(shelf.description), findsOneWidget);
      }
      await _capture(tester, 'publisher-series-ipad');

      final stacks = find.widgetWithText(MbSectionHeader, 'STACKS');
      await tester.ensureVisible(stacks);
      await tester.tap(
        find.descendant(of: stacks, matching: find.byType(IconButton)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PublicStackDirectory), findsOneWidget);
      await tester.tap(find.byType(FloatingSearchAction));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'scoped');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(stackRequests.last.url.queryParameters['q'], 'scoped');
      expect(stackRequests, hasLength(3));
      for (final request in stackRequests) {
        expect(request.url.queryParameters['publisher_id'], '32');
        expect(request.headers.containsKey('Authorization'), isFalse);
      }
      Navigator.of(tester.element(find.byType(PublicStackDirectory))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Share publisher'));
      expect(
        sharing.single.toString(),
        'https://mangabaka.org/publisher/32/Canonical-name',
      );
      await tester.tap(find.text('Info'));
      await tester.pump();
      expect(
        requests.where((uri) => uri.path.endsWith('/stats')),
        hasLength(1),
      );
      await tester.tap(find.widgetWithText(TextButton, 'Series'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Info'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        requests.where((uri) => uri.path.endsWith('/stats')),
        hasLength(1),
      );
      stats.complete(
        response({
          'series_count': 200,
          'tagged_count': 100,
          'score': {'average': 70},
          'popularity': {'median_rank': 11.4, 'ranked_count': 175},
          'media_type': [
            {'key': 'manga', 'count': 150},
          ],
          'status': [
            {'key': 'completed', 'count': 155},
          ],
          'content_rating': [
            {'key': 'safe', 'count': 160},
          ],
          'decades': [
            {'decade': 1990, 'count': 40},
            {'decade': 2010, 'count': 60},
          ],
          'genres': [
            {'name': 'Drama', 'count': 80, 'share': .8, 'catalog_share': .25},
            {'name': 'Mystery', 'count': 80, 'share': .8, 'catalog_share': .15},
          ],
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('Approximate median popularity rank'), findsOneWidget);
      expect(find.text('150 · 75%'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'publisher-info-ipad');
    },
  );

  for (final (name, palette) in [
    ('light', EirenYuPalette.light),
    ('dark', EirenYuPalette.dark),
  ]) {
    testWidgets(
      'Info shows exact distributions and expandable relationships in $name',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _size(tester, const Size(1024, 1140));
        final requests = <Uri>[];
        final logoUrls = {
          for (final id in [101, 103, 105, 106, 108, 111])
            id: 'https://cdn.mangabaka.dev/stage71-fixture/logo-$id.webp',
        };
        await fixturePortraitArtwork(tester, logoUrls.values.toList(), [
          null,
        ], size: const Size.square(80));
        final service = PublisherDiscoveryService(
          client: MockClient((request) async {
            final uri = request.url;
            requests.add(uri);
            if (uri.path.endsWith('/stats')) {
              if (uri.path == '/v2/publishers/105/stats') {
                return response({
                  'series_count': null,
                  'media_type': [
                    {'key': 'novel', 'count': 0},
                    {'key': 'unclassified', 'count': 7},
                  ],
                });
              }
              return response({
                'series_count': 200,
                'tagged_count': 100,
                'has_anime': 0,
                'score': {'average': null},
                'popularity': {'median_rank': 123.4, 'ranked_count': 201},
                'years': {'first': 1975, 'last': 2025},
                'media_type': [
                  {'key': 'manga', 'count': 145},
                  {'key': 'manhua', 'count': 20},
                  {'key': 'novel', 'count': 10},
                  {'key': 'other', 'count': 0},
                ],
                'status': [
                  {'key': 'completed', 'count': 139},
                  {'key': 'releasing', 'count': 50},
                  {'key': 'hiatus', 'count': 9},
                  {'key': 'unknown', 'count': 2},
                ],
                'content_rating': [
                  {'key': 'safe', 'count': 140},
                  {'key': 'suggestive', 'count': 34},
                  {'key': 'erotica', 'count': 19},
                  {'key': 'pornographic', 'count': 7},
                ],
                'decades': [
                  {'decade': 2010, 'count': 50},
                  {'decade': 1990, 'count': 24},
                  {'decade': 2020, 'count': 72},
                  {'decade': 1970, 'count': 5},
                  {'decade': 2000, 'count': 31},
                ],
                'known_for': [
                  {
                    'name': 'Coming of age',
                    'count': 35,
                    'share': .35,
                    'catalog_share': .14,
                  },
                  {
                    'name': 'City life',
                    'count': 26,
                    'share': .26,
                    'catalog_share': .09,
                  },
                ],
                'genres': [
                  {
                    'name': 'Drama',
                    'count': 78,
                    'share': .78,
                    'catalog_share': .45,
                  },
                  {
                    'name': 'Mystery',
                    'count': 49,
                    'share': .49,
                    'catalog_share': .18,
                  },
                ],
                'audience': [
                  {
                    'name': 'Seinen',
                    'count': 59,
                    'share': .59,
                    'catalog_share': .35,
                  },
                  {
                    'name': 'Josei',
                    'count': 23,
                    'share': .23,
                    'catalog_share': .16,
                  },
                ],
                'shares_with': [
                  for (var i = 1; i <= 13; i++)
                    {
                      'id': 100 + i,
                      'name': 'Related publisher $i',
                      'languages': ['en'],
                      'shared_count': 16 - i,
                    },
                ],
              });
            }
            if (uri.path.endsWith('/similar')) return response([]);
            if (uri.path.startsWith('/v2/publishers/')) {
              final id = int.parse(uri.pathSegments.last);
              return response({
                ...publisher(
                  id,
                  name: id == 32
                      ? 'Aurora Press'
                      : 'Related publisher ${id - 100}',
                ),
                if (logoUrls[id] case final url?) 'logo': {'x150': url},
              });
            }
            return response(
              [],
              pagination: uri.path.endsWith('hidden-gems')
                  ? null
                  : pagination(uri, count: 0),
            );
          }),
        );
        await _pump(
          tester,
          PublisherDetailPage(
            card: PublisherCard.fromJson(publisher(32, name: 'Aurora Press')),
            service: service,
          ),
          palette: palette,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Info'));
        await tester.pumpAndSettle();
        expect(find.text('1975–2025'), findsOneWidget);
        expect(find.text('Unavailable'), findsNWidgets(2));
        expect(find.text('0'), findsWidgets);
        expect(find.text('78%'), findsOneWidget);
        expect(find.text('49%'), findsOneWidget);
        expect(find.text('72.5%'), findsNothing);
        expect(find.text('145 · 72.5%'), findsOneWidget);
        expect(find.text('Not classified in this response'), findsOneWidget);
        expect(find.text('70%'), findsNothing);
        expect(
          find.bySemanticsLabel(
            'Drama, 78 series, 78% of publisher tagged series, 45% of catalogue tagged series',
          ),
          findsOneWidget,
        );
        semantics.dispose();
        expect(
          tester.getTopLeft(find.text('1970s')).dx,
          lessThan(tester.getTopLeft(find.text('1990s')).dx),
        );
        final ratingColors = [
          for (final color in [0xFF22C55E, 0xFFFACC15, 0xFFF97316, 0xFFEF4444])
            MbPalette.ensureContrast(Color(color), palette.surfaceRaised),
        ];
        expect(ratingColors.toSet(), hasLength(4));
        for (final color in ratingColors) {
          expect(
            MbPalette.contrastRatio(color, palette.surfaceRaised),
            greaterThanOrEqualTo(3),
          );
          final segment = find.byWidgetPredicate(
            (widget) => widget is ColoredBox && widget.color == color,
          );
          expect(segment, findsWidgets);
          expect(tester.getSize(segment.first).height, 10);
        }
        final firstSegment = find
            .byWidgetPredicate(
              (widget) =>
                  widget is ColoredBox && widget.color == ratingColors.first,
            )
            .first;
        final ratingBar = find
            .ancestor(of: firstSegment, matching: find.byType(Row))
            .first;
        expect(
          tester.getSize(firstSegment).width / tester.getSize(ratingBar).width,
          closeTo(.70, .001),
        );
        await _capture(tester, 'publisher-info-$name');

        final more = find.widgetWithText(TextButton, 'Show More');
        final info = find.byKey(const ValueKey(('publisher-info', 32)));
        final vertical = find
            .descendant(
              of: info,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Scrollable &&
                    widget.axisDirection == AxisDirection.down,
              ),
            )
            .first;
        await tester.scrollUntilVisible(more, 256, scrollable: vertical);
        await tester.pumpAndSettle();
        expect(find.text('Shares series with'), findsOneWidget);
        expect(find.text('Related publisher 5'), findsOneWidget);
        expect(find.text('Related publisher 6'), findsNothing);
        expect(find.text('15 shared'), findsOneWidget);
        expect(find.text('EN'), findsWidgets);
        await _capture(tester, 'publisher-relationships-$name-collapsed');
        final before = requests.length;
        await tester.tap(more);
        await tester.pumpAndSettle();
        final less = find.widgetWithText(TextButton, 'Show Less');
        await tester.ensureVisible(less);
        await tester.pumpAndSettle();
        expect(find.text('Related publisher 8'), findsOneWidget);
        expect(requests.skip(before).map((uri) => uri.path), [
          '/v2/publishers/106',
          '/v2/publishers/107',
          '/v2/publishers/108',
          '/v2/publishers/109',
          '/v2/publishers/110',
        ]);
        final hydrated = find.widgetWithText(ListTile, 'Related publisher 8');
        expect(
          tester
              .widgetList<RawImage>(
                find.descendant(of: hydrated, matching: find.byType(RawImage)),
              )
              .any((image) => image.image != null),
          isTrue,
        );
        await _capture(tester, 's71-publisher-relationships-$name-expanded');
        await tester.tap(more);
        await tester.pumpAndSettle();
        expect(find.text('Related publisher 13'), findsOneWidget);
        expect(requests.skip(before + 5).map((uri) => uri.path), [
          '/v2/publishers/111',
          '/v2/publishers/112',
          '/v2/publishers/113',
        ]);
        await tester.ensureVisible(less);
        await tester.pumpAndSettle();
        await tester.tap(less);
        await tester.pumpAndSettle();
        expect(find.text('Related publisher 8'), findsNothing);
        final related = find.widgetWithText(ListTile, 'Related publisher 5');
        await tester.ensureVisible(related);
        await tester.tap(related);
        await tester.pumpAndSettle();
        expect(requests.any((uri) => uri.path == '/v2/publishers/105'), isTrue);
        tester.view.physicalSize = const Size(350, 780);
        tester.platformDispatcher.textScaleFactorTestValue = 1.8;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Info'));
        await tester.pumpAndSettle();
        final relatedInfo = find.byKey(const ValueKey(('publisher-info', 105)));
        final relatedScroll = find
            .descendant(of: relatedInfo, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(
          find.text('Reported counts · catalogue share unavailable'),
          200,
          scrollable: relatedScroll,
        );
        expect(find.text('Unclassified'), findsOneWidget);
        expect(find.text('0'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'merged publisher scopes previews and expanded navigation to the replacement',
    (tester) async {
      await _size(tester, const Size(834, 4000));
      final merge = Completer<http.Response>();
      final originalSeries = <({Uri uri, Completer<http.Response> reply})>[];
      final originalStacks = <({Uri uri, Completer<http.Response> reply})>[];
      final replacement = <Uri>[];
      final sharing = <Uri>[];
      final stackClient = MockClient((request) async {
        final uri = request.url;
        if (uri.queryParameters['publisher_id'] == '32') {
          final reply = Completer<http.Response>();
          originalStacks.add((uri: uri, reply: reply));
          return reply.future;
        }
        replacement.add(uri);
        return response([], pagination: pagination(uri, count: 0));
      });
      final stackController = StackController(
        StackService(
          _SignedOut(),
          client: stackClient,
          rateLimit: RateLimitCoordinator(stackAdmissionSpacing: Duration.zero),
        ),
      );
      getIt.registerSingleton<StackController>(
        stackController,
        dispose: (value) => value.dispose(),
      );
      final service = PublisherDiscoveryService(
        client: MockClient((request) async {
          final uri = request.url;
          if (uri.path == '/v2/publishers/32') {
            return response({...publisher(32), 'merged_with': 33});
          }
          if (uri.path == '/v2/publishers/33') return merge.future;
          if (uri.queryParameters['publisher_id'] == '32') {
            final reply = Completer<http.Response>();
            originalSeries.add((uri: uri, reply: reply));
            return reply.future;
          }
          replacement.add(uri);
          if (uri.path.endsWith('hidden-gems')) return response([]);
          final next =
              uri.queryParameters['limit'] == '24' &&
                  uri.queryParameters['page'] == '1'
              ? '?page=2'
              : null;
          return response(
            [],
            pagination: pagination(
              uri,
              count: next == null ? 0 : 48,
              next: next,
            ),
          );
        }),
      );

      await _pump(
        tester,
        PublisherDetailPage(
          card: PublisherCard.fromJson(publisher(32)),
          service: service,
          share: (url) async => sharing.add(url),
        ),
      );
      await tester.pump();
      expect(originalSeries, hasLength(3));
      expect(originalStacks, hasLength(1));
      final rail = find.byType(HomeRail).first;
      expect(tester.widget<HomeRail>(rail).onViewAll, isNull);
      await SettingsManager().setContentPreferences(['suggestive']);
      await tester.pump();
      expect(originalSeries, hasLength(3));
      expect(originalStacks, hasLength(2));

      merge.complete(response(publisher(33, name: 'Replacement publisher')));
      await tester.pump();
      expect(find.text('Replacement publisher'), findsOneWidget);
      final stackRail = find.byType(PublicStackRail, skipOffstage: false);
      expect(tester.widget<PublicStackRail>(stackRail).publisherId, 33);
      expect(replacement.single.path, '/v2/stacks/search');

      // Let replacement work start before settling two older responses.
      originalSeries.first.reply.complete(
        response(
          [],
          pagination: pagination(originalSeries.first.uri, count: 0),
        ),
      );
      await tester.pump();
      expect(replacement, hasLength(7));
      for (final old in originalSeries.skip(1)) {
        old.reply.complete(
          response([
            {
              'id': 801,
              'state': 'active',
              'title': 'Obsolete result',
              'content_rating': 'suggestive',
            },
          ], pagination: pagination(old.uri, count: 1)),
        );
      }
      for (final old in originalStacks) {
        old.reply.complete(
          response([
            {
              'id': 91,
              'title': 'Obsolete stack',
              'owner': {'id': 'owner', 'name': 'Reader'},
              'visibility': 'public',
              'content_rating': 'suggestive',
              'is_spoiler': false,
              'entry_count': 1,
              'save_count': 0,
              'vote_count': 0,
              'covers': [],
            },
          ], pagination: pagination(old.uri, count: 1)),
        );
      }
      await tester.pumpAndSettle();
      expect(originalSeries, hasLength(3));
      expect(tester.widget<PublicStackRail>(stackRail).items, isEmpty);
      expect(
        tester
            .widgetList<HomeRail>(find.byType(HomeRail))
            .expand((rail) => rail.series),
        isEmpty,
      );
      expect(
        replacement.where((uri) => uri.path.endsWith('hidden-gems')),
        hasLength(1),
      );
      await tester.tap(find.byTooltip('Share publisher'));
      expect(sharing.single.path, '/publisher/33/Canonical-name');

      final allSeries = find.widgetWithText(MbSectionHeader, 'ALL SERIES');
      await tester.tap(
        find.descendant(of: allSeries, matching: find.byType(IconButton)),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PublisherSeriesPage>(find.byType(PublisherSeriesPage))
            .publisherId,
        33,
      );
      await tester.tap(find.text('Format'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manga').last);
      await tester.pumpAndSettle();
      expect(
        replacement
            .where((uri) => uri.queryParameters['type'] == 'manga')
            .map((uri) => uri.queryParameters['page']),
        ['1', '2'],
      );
      Navigator.of(tester.element(find.byType(PublisherSeriesPage))).pop();
      await tester.pumpAndSettle();

      final stacks = find.widgetWithText(
        MbSectionHeader,
        'STACKS',
        skipOffstage: false,
      );
      await tester.ensureVisible(stacks);
      await tester.tap(
        find.descendant(of: stacks, matching: find.byType(IconButton)),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PublicStackDirectory>(find.byType(PublicStackDirectory))
            .publisherId,
        33,
      );
      await tester.tap(find.byType(FloatingSearchAction));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'replacement');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(replacement.last.queryParameters['q'], 'replacement');
      for (final uri in replacement) {
        expect(uri.queryParameters['publisher_id'], '33');
        expect(uri.queryParametersAll['content_rating'], ['suggestive']);
      }
    },
  );

  for (final pendingInfo in [null, 'stats', 'similar']) {
    testWidgets(
      'detail retry replaces fallback Info (pending original: $pendingInfo)',
      (tester) async {
        await _size(tester, const Size(834, 1194));
        final originalInfo = Completer<http.Response>();
        final replacementStats = Completer<http.Response>();
        final replacementSimilar = Completer<http.Response>();
        final reads = <String>[];
        var detailAttempts = 0;
        http.Response info(String kind, {required bool old}) => kind == 'stats'
            ? response({'series_count': old ? 192 : 277})
            : response([
                publisher(
                  old ? 52 : 53,
                  name: old ? 'Old relative' : 'New relative',
                ),
              ]);

        final service = PublisherDiscoveryService(
          client: MockClient((request) async {
            final uri = request.url;
            reads.add(uri.path);
            if (uri.path == '/v2/publishers/32') {
              if (++detailAttempts == 1) {
                return http.Response('Unavailable', 503);
              }
              return response({...publisher(32), 'merged_with': 33});
            }
            if (uri.path == '/v2/publishers/33') {
              return response(publisher(33, name: 'Replacement publisher'));
            }
            if (uri.path.startsWith('/v2/publishers/32/')) {
              final kind = uri.pathSegments.last;
              if (kind == pendingInfo) return originalInfo.future;
              return info(kind, old: true);
            }
            if (uri.path.endsWith('/stats')) return replacementStats.future;
            if (uri.path.endsWith('/similar')) return replacementSimilar.future;
            if (uri.path.endsWith('hidden-gems')) return response([]);
            return response([], pagination: pagination(uri, count: 0));
          }),
        );
        await _pump(
          tester,
          PublisherDetailPage(
            card: PublisherCard.fromJson(publisher(32)),
            service: service,
          ),
        );
        await tester.pump();
        await tester.tap(find.text('Info'));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(
          reads.where((path) => path == '/v2/publishers/32/stats'),
          hasLength(1),
        );
        expect(
          reads.where((path) => path == '/v2/publishers/32/similar'),
          hasLength(1),
        );
        if (pendingInfo != 'stats') expect(find.text('192'), findsOneWidget);
        if (pendingInfo != 'similar') {
          expect(find.text('Old relative'), findsOneWidget);
        }

        await tester.tap(find.text('Retry'));
        await tester.pump();
        expect(find.text('Replacement publisher'), findsOneWidget);
        expect(find.text('192'), findsNothing);
        expect(find.text('Old relative'), findsNothing);
        expect(
          reads.where((path) => path == '/v2/publishers/33/stats'),
          hasLength(1),
        );
        expect(
          reads.where((path) => path == '/v2/publishers/33/similar'),
          hasLength(1),
        );

        if (pendingInfo != null) {
          originalInfo.complete(info(pendingInfo, old: true));
          await tester.pump();
          expect(find.text('192'), findsNothing);
          expect(find.text('Old relative'), findsNothing);
        }
        replacementStats.complete(info('stats', old: false));
        replacementSimilar.complete(info('similar', old: false));
        await tester.pumpAndSettle();
        expect(find.text('277'), findsOneWidget);
        expect(find.text('New relative'), findsOneWidget);
        expect(find.text('192'), findsNothing);
        expect(find.text('Old relative'), findsNothing);
      },
    );
  }

  testWidgets(
    'expanded Trending filters and continues under the same publisher',
    (tester) async {
      await _size(tester, const Size(390, 844));
      final requests = <Uri>[];
      final service = PublisherDiscoveryService(
        client: MockClient((request) async {
          final uri = request.url;
          requests.add(uri);
          final next = uri.queryParameters['page'] == '1' ? '?page=2' : null;
          return response(
            [],
            pagination: pagination(uri, count: 50, next: next),
          );
        }),
      );
      await _pump(
        tester,
        PublisherSeriesPage(
          publisherId: 32,
          shelf: PublisherShelf.trending,
          service: service,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(SeamlessPagination), findsOneWidget);
      expect(requests.map((uri) => uri.queryParameters['page']), ['1', '2']);
      await tester.tap(find.text('7 days'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 days').last);
      await tester.pumpAndSettle();
      expect(requests.last.queryParameters['sort_by'], 'trending_30d');
      await tester.tap(find.text('Format'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manga').last);
      await tester.pumpAndSettle();
      expect(requests.last.queryParameters['type'], 'manga');
      await SettingsManager().setContentPreferences(['safe']);
      await tester.pumpAndSettle();
      expect(requests.last.queryParametersAll['content_rating'], ['safe']);
      expect(requests.last.queryParameters['sort_by'], 'trending_30d');
      for (final uri in requests) {
        expect(uri.queryParameters['publisher_id'], '32');
      }
    },
  );

  testWidgets(
    'fanned layout handles one through four covers and excludes duplicates and unsafe URLs',
    (tester) async {
      await _size(tester, const Size(340, 620));
      final fixtureUrls = [
        for (var index = 0; index < 4; index++)
          'https://covers.example.test/$index.jpg',
      ];
      await fixturePortraitArtwork(tester, fixtureUrls, [
        58,
      ], size: const Size(88, 132));
      await fixturePortraitArtwork(
        tester,
        [fixtureUrls.last],
        [58],
        size: const Size(96, 116),
      );
      for (var count = 0; count <= 4; count++) {
        final covers = [
          for (var index = 0; index < count; index++)
            StackCover(index + 1, 'https://covers.example.test/$index.jpg'),
          if (count > 0)
            const StackCover(9, 'https://covers.example.test/0.jpg'),
          const StackCover(12, 'http://covers.example.test/invalid.jpg'),
          const StackCover(13, null),
        ];
        await _pump(
          tester,
          Scaffold(
            body: StackCardPresentation(
              style: DiscoveryStackStyle.fanned,
              width: 144,
              title: 'Fixture Stack with a longer name',
              creator: 'Reader',
              metadata: '$count series · 1 save',
              covers: covers,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CachedNetworkImage), findsNWidgets(count));
        for (final image in tester.widgetList<CachedNetworkImage>(
          find.byType(CachedNetworkImage),
        )) {
          expect(image.fit, BoxFit.cover);
          expect(image.height! / image.width!, closeTo(1.5, .01));
          expect(
            find.ancestor(
              of: find.byWidget(image),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is ClipRRect &&
                    widget.borderRadius != BorderRadius.zero,
              ),
            ),
            findsWidgets,
          );
          final raw = tester.widgetList<RawImage>(
            find.descendant(
              of: find.byWidget(image),
              matching: find.byType(RawImage),
            ),
          );
          expect(raw.any((widget) => widget.image != null), isTrue);
        }
        expect(tester.takeException(), isNull);
      }
      await _capture(tester, 'stack-fanned-compact');
    },
  );

  testWidgets(
    'public Stack cards update immediately and fence restricted art in both styles',
    (tester) async {
      final client = MockClient((_) async => response([]));
      final controller = StackController(
        StackService(_SignedOut(), client: client),
      );
      getIt.registerSingleton<StackController>(
        controller,
        dispose: (value) => value.dispose(),
      );
      final stack = StackSummary.fromJson({
        'id': 42,
        'title': 'Fixture Stack',
        'owner': {'id': 'reader', 'name': 'Fixture Reader'},
        'visibility': 'public',
        'content_rating': 'safe',
        'is_spoiler': false,
        'entry_count': 1,
        'save_count': 1,
        'vote_count': 0,
        'covers': [
          {
            'series_id': 1,
            'cover': {'x250': 'https://covers.example.test/public.jpg'},
          },
        ],
      });
      await fixturePortraitArtwork(
        tester,
        [stack.covers.single.url!],
        [54, 101],
      );
      final rail = PublicStackRail(
        reader: controller.service.publicReads,
        items: [stack],
        loading: false,
        failed: false,
        trustedCovers: true,
        publisherId: 32,
      );
      await _pump(tester, Scaffold(body: rail));
      await tester.pumpAndSettle();
      final card = find.byType(StackCardPresentation);
      expect(
        tester.widget<StackCardPresentation>(card).style,
        DiscoveryStackStyle.fanned,
      );
      expect(find.text('1 series · 1 save'), findsOneWidget);
      expect(find.byType(CachedNetworkImage), findsOneWidget);

      await SettingsManager().setDiscoveryStackStyle(
        DiscoveryStackStyle.classic,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<StackCardPresentation>(card).style,
        DiscoveryStackStyle.classic,
      );
      expect(find.byType(CachedNetworkImage), findsOneWidget);

      await SettingsManager().setBlurredContentRatings(['safe']);
      await tester.pumpAndSettle();
      expect(find.byType(CachedNetworkImage), findsOneWidget);
      expect(find.byType(ImageFiltered), findsOneWidget);
      await SettingsManager().setDiscoveryStackStyle(
        DiscoveryStackStyle.fanned,
      );
      await tester.pumpAndSettle();
      expect(find.byType(ImageFiltered), findsOneWidget);
      await SettingsManager().setContentPreferences(['suggestive']);
      await tester.pumpAndSettle();
      expect(find.byType(CachedNetworkImage), findsNothing);
    },
  );

  testWidgets(
    'settings show two live previews with reused covers and persist the choice',
    (tester) async {
      await _size(tester, const Size(390, 844));
      SharedPreferences.setMockInitialValues({
        SettingsKeys.discoveryStackStyle: 84,
      });
      SettingsManager.resetForTesting();
      await SettingsManager().init();
      final settings = SettingsManager();
      await fixturePortraitArtwork(tester, DiscoveryStackSettings.previewUrls, [
        30,
        63,
      ]);
      await _pump(
        tester,
        const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: DiscoveryStackSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final previews = tester
          .widgetList<StackCardPresentation>(find.byType(StackCardPresentation))
          .toList();
      expect(previews.map((card) => card.style), DiscoveryStackStyle.values);
      expect(
        previews.first.covers.map((cover) => cover.url).toSet(),
        hasLength(4),
      );
      expect(
        previews.first.covers.map((cover) => cover.url),
        previews.last.covers.map((cover) => cover.url),
      );
      expect(settings.discoveryStackStyle, DiscoveryStackStyle.fanned);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      await _capture(tester, 'stack-settings-phone');
      await tester.tap(find.text('Classic cards'));
      await tester.pumpAndSettle();
      expect(settings.discoveryStackStyle, DiscoveryStackStyle.classic);
      SettingsManager.resetForTesting();
      await SettingsManager().init();
      expect(settings.discoveryStackStyle, DiscoveryStackStyle.classic);
    },
  );
}
