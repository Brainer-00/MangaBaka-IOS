import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/network/backend_health_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/widgets/mb_pull_to_refresh.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/widgets/guarded_draggable_sheet.dart';
import 'package:mangabaka_app/core/widgets/design/detailed_editor_field.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/stacks/stack_controller.dart';
import 'package:mangabaka_app/features/stacks/stack_models.dart';
import 'package:mangabaka_app/features/stacks/stack_service.dart';
import 'package:mangabaka_app/features/stacks/stack_ui.dart';
import 'package:mangabaka_app/shared/widgets/floating_search_action.dart';
import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/features/series/widgets/progress_update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/review_capture.dart';

class _Auth extends ProfileAuthService {
  LibraryCacheLease? owner;
  bool read = true;
  bool write = true;
  bool libraryAccess = false;
  bool libraryWrite = true;
  int generation = 0;
  @override
  LibraryCacheLease? get libraryLease => owner;
  @override
  bool get isLoggedIn => owner != null;
  @override
  bool get canReadStacks => owner != null && read;
  @override
  bool get canWriteStacks => owner != null && write;
  @override
  bool get canReadLibrary => owner != null && libraryAccess;
  @override
  bool get canWriteLibrary => canReadLibrary && libraryWrite;

  void setLibraryPermissions({required bool read, required bool write}) {
    libraryAccess = read;
    libraryWrite = write;
    notifyListeners();
  }

  @override
  int get stackAuthorizationGeneration => generation;
  @override
  Future<String> getValidAccessToken() async => 'test-token';

  void switchTo(LibraryCacheLease? lease) {
    owner = lease;
    notifyListeners();
  }

  void replaceGrant({required bool read, required bool write}) {
    this.read = read;
    this.write = write;
    generation++;
    notifyListeners();
  }
}

class _Catalogue extends Fake implements SeriesSearchService {
  final queries = <String>[];

  @override
  Future<List<Series>> searchSeriesByName(
    String query, {
    String? sortBy,
    String? type,
    Map<String, dynamic>? extraParams,
  }) async {
    queries.add(query);
    return [
      Series.fromJson({
        'id': 9,
        'title': 'Stack member',
        'state': 'active',
        'content_rating': 'safe',
        'cover': {'x250': 'assets/branding/eirenyu/runtime/symbol_512.png'},
      }),
      Series.fromJson({
        'id': 10,
        'title': 'Catalogue match',
        'state': 'active',
        'content_rating': 'safe',
        'cover': {'x250': 'assets/branding/eirenyu/runtime/symbol_512.png'},
      }),
    ];
  }
}

StackJson _status(StackRelationship relation) => {
  'id': 1,
  'has_voted': false,
  'has_saved': relation != StackRelationship.none,
  'has_followed': relation == StackRelationship.following,
  'save_count': relation == StackRelationship.none ? 0 : 1,
  'follow_count': relation == StackRelationship.following ? 1 : 0,
  'vote_count': 0,
  'library_count': 0,
};

StackJson _stack({
  int id = 1,
  String title = 'Manga from the 1970s',
  String owner = 'other',
  String visibility = 'public',
  int count = 5,
}) => {
  'id': id,
  'title': title,
  'owner': {'id': owner, 'name': 'Reader'},
  'visibility': visibility,
  'content_rating': 'safe',
  'is_spoiler': false,
  'entry_count': count,
  'save_count': 0,
  'vote_count': 0,
  'covers': [],
};

final _summary = StackSummary.fromJson(_stack());

StackJson _publicDetail({String description = 'A private description'}) => {
  ..._stack(count: 1),
  'description': description,
  'is_comments_enabled': true,
  'entries': <StackJson>[
    {
      'rank': 1,
      'kind': 'series',
      'note': 'A private note',
      'series': {
        'id': 9,
        'title': 'Stack member',
        'state': 'active',
        'content_rating': 'safe',
      },
    },
  ],
};

http.Response _page(List<StackJson> data) => http.Response(
  jsonEncode({
    'status': 200,
    'data': data,
    'pagination': {'next': null},
  }),
  200,
);

http.Response _response(dynamic data) =>
    http.Response(jsonEncode({'status': 200, 'data': data}), 200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReviewFonts);
  late AppDatabase database;
  late _Auth auth;
  late LibraryCacheLease owner;
  late StackRelationship serverState;
  late StackController controller;
  late BackendHealthService health;
  late List<http.Request> requests;
  Future<http.Response?> Function(http.Request)? intercept;
  StackAccess access() => controller.authorization!;

  setUp(() async {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    auth = _Auth();
    owner = await database.ownedLibraryDao.activate(
      VerifiedLibraryOwner.fromVerifiedAccountId('reader'),
    );
    auth.switchTo(owner);
    serverState = StackRelationship.none;
    requests = [];
    intercept = null;
    health = BackendHealthService();
    controller = StackController(
      StackService(
        auth,
        rateLimit: RateLimitCoordinator(stackAdmissionSpacing: Duration.zero),
        client: MockClient((request) async {
          requests.add(request);
          expect(
            request.headers['authorization'],
            request.url.path.startsWith('/v2/my/') ? 'Bearer test-token' : null,
          );
          final response = await intercept?.call(request);
          if (response != null) return response;
          final path = request.url.path;
          if (path.endsWith('/status')) {
            expect(request.url.queryParametersAll['id'], ['1']);
            return _response([_status(serverState)]);
          }
          serverState = switch ((request.method, path.split('/')[4])) {
            ('PUT', 'saved') when serverState == StackRelationship.none =>
              StackRelationship.saved,
            ('PUT', 'saved') => serverState,
            ('PUT', 'followed') => StackRelationship.following,
            ('DELETE', 'saved') => StackRelationship.none,
            ('DELETE', 'followed')
                when serverState == StackRelationship.following =>
              StackRelationship.saved,
            _ => serverState,
          };
          return _response(_status(serverState));
        }),
      ),
      health: health,
    );
  });

  tearDown(() async {
    controller.dispose();
    health.dispose();
    auth.dispose();
    await database.close();
  });

  Future<StackWriteResult> mutate(StackAction action, {bool confirm = false}) =>
      controller.changeRelationship(
        access(),
        _summary,
        controller.viewer(1)!,
        action,
        confirmCoupledRemoval: () async => confirm,
      );

  http.Response publicPage(
    http.Request request,
    List<StackJson> items, {
    String? next,
    int? count,
  }) => http.Response(
    jsonEncode({
      'status': 200,
      'pagination': {
        'page': int.parse(request.url.queryParameters['page']!),
        'limit': int.parse(request.url.queryParameters['limit']!),
        'count': count ?? items.length,
        'next': next,
      },
      'data': items,
    }),
    200,
  );

  Future<void> loadStrings() async {
    SharedPreferences.setMockInitialValues({});
    SettingsManager.resetForTesting();
    await SettingsManager().init();
    LocalizationService.resetForTesting();
    await LocalizationService().init();
  }

  for (final count in [0, 1, 4, 24, 600]) {
    testWidgets('Add to Stack sizes a catalogue of $count entries', (
      tester,
    ) async {
      await tester.runAsync(loadStrings);
      tester.view.physicalSize = const Size(350, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      getIt.registerSingleton<StackController>(controller);
      addTearDown(() => getIt.unregister<StackController>());
      final catalogue = Completer<http.Response>();
      intercept = (request) async => switch (request.url.path) {
        '/v2/my/series/9/stacks' => catalogue.future,
        '/v2/my/stacks' => _page([]),
        _ => null,
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            showTooltips: true,
            palette: count.isEven ? EirenYuPalette.dark : EirenYuPalette.light,
          ),
          builder: (_, child) =>
              RepaintBoundary(key: reviewCaptureKey, child: child),
          home: Scaffold(
            body: AddToStackAction(
              series: Series.fromJson({
                'id': 9,
                'title': 'Preview fixture',
                'state': 'active',
                'content_rating': 'safe',
              }),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Add to Stack'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 360));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      catalogue.complete(
        _response([
          for (var i = 0; i < count; i++)
            {
              'id': i + 1,
              'title': i == 0
                  ? 'Une longue collection de romans graphiques'
                  : 'Fixture Stack ${i + 1}',
              'can_add': true,
              if (i == 2) 'rank': 1,
            },
        ]),
      );
      await tester.pumpAndSettle();
      final sheet = find.byType(GuardedDraggableSheet);
      final viewport = find.descendant(
        of: sheet,
        matching: find.byType(CustomScrollView),
      );
      expect(tester.getSize(sheet).height, lessThan(620));
      expect(
        find.widgetWithText(TextButton, 'Close').hitTestable(),
        findsOneWidget,
      );
      if (count <= 4) {
        expect(tester.getSize(sheet).height, lessThan(415));
        expect(find.byType(ListTile), findsNWidgets(count));
      } else {
        expect(find.byType(ListTile).evaluate().length, lessThan(24));
        await tester.drag(viewport, const Offset(0, -360));
        await tester.pumpAndSettle();
        expect(find.text('Fixture Stack 10').hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      if (count == 1 || count == 4 || count == 600) {
        await captureReviewWidget(tester, 'stage11-stack-picker-$count');
      }
    });
  }

  Widget directory({int? publisherId, MbPalette? palette}) => MaterialApp(
    theme: palette == null
        ? null
        : AppTheme.build(showTooltips: true, palette: palette),
    builder: (_, child) => RepaintBoundary(key: reviewCaptureKey, child: child),
    home: PublicStackDirectory(
      reader: controller.service.publicReads,
      controller: controller,
      publisherId: publisherId,
    ),
  );

  test(
    'public requests retain the publisher scope and fail closed on empty ratings',
    () async {
      auth.switchTo(null);
      final reader = controller.service.publicReads;
      final none = await reader.search(ratings: {});
      expect(none.items, isEmpty);
      expect(requests, isEmpty);
      intercept = (request) async => publicPage(request, [
        _stack(id: 1),
        _stack(id: 2, visibility: 'draft'),
        _stack(id: 3, visibility: 'unlisted'),
        _stack(id: 4)..['is_spoiler'] = true,
        _stack(id: 5)..['content_rating'] = 'pornographic',
        _stack(id: 1),
      ], next: '?page=1');
      final result = await reader.search(
        ratings: {'safe'},
        query: ' fixture ',
        publisherId: 31,
        sort: PublicStackSort.fewestSeries,
      );
      expect(result.items.map((item) => item.id), [1]);
      expect(result.nextPage, isNull);
      expect(result.total, isNull);
      expect(requests.single.url.queryParameters, containsPair('q', 'fixture'));
      expect(
        requests.single.url.queryParameters,
        containsPair('spoilers', 'exclude'),
      );
      expect(
        requests.single.url.queryParameters,
        containsPair('sort_by', 'entry_count_asc'),
      );
      expect(requests.single.url.queryParametersAll['content_rating'], [
        'safe',
      ]);
      expect(requests.single.url.queryParametersAll['publisher_id'], ['31']);
      await expectLater(
        reader.search(ratings: {'safe'}, page: 601),
        throwsArgumentError,
      );
    },
  );

  test(
    'public detail does not read owner revisions or accept private visibility',
    () async {
      auth.switchTo(null);
      intercept = (_) async =>
          _response(_publicDetail()..['token'] = 'private-token');
      final reader = controller.service.publicReads;
      final detail = await reader.detail(1);
      expect(detail.revision, isNull);
      expect(detail.entries.single.id, 9);
      expect(controller.detail(1), isNull);
      intercept = (_) async =>
          _response(_publicDetail()..['visibility'] = 'unlisted');
      await expectLater(
        reader.detail(1),
        throwsA(
          isA<StackFailure>().having(
            (e) => e.verifiedDetailDenial,
            'verified denial',
            isTrue,
          ),
        ),
      );
      expect(requests.map((r) => r.url.path), ['/v2/stacks/1', '/v2/stacks/1']);
    },
  );

  testWidgets(
    'public detail stays visible while private overlays switch and scopes change',
    (tester) async {
      auth.switchTo(null);
      final held = Completer<http.Response>();
      var statuses = 0;
      intercept = (request) async {
        if (request.url.path.endsWith('/search')) {
          return publicPage(request, [_stack(count: 2)]);
        }
        if (request.url.path == '/v2/stacks/1') {
          final detail = _publicDetail(description: 'Public description');
          detail['entries'] = [
            ...(detail['entries'] as List),
            {
              'rank': 2,
              'kind': 'series',
              'note': 'Restricted note',
              'series': {
                'id': 10,
                'title': 'Restricted title',
                'state': 'active',
                'content_rating': 'pornographic',
              },
            },
          ];
          detail['entry_count'] = 2;
          return _response(detail);
        }
        if (request.url.path.endsWith('/status')) {
          statuses++;
          return statuses == 1
              ? held.future
              : _response([_status(StackRelationship.none)]);
        }
        throw StateError('Unexpected visitor request');
      };

      await tester.pumpWidget(directory());
      await tester.pumpAndSettle();
      expect(statuses, 0);
      expect(requests.map((r) => r.url.path), ['/v2/stacks/search']);
      await tester.tap(find.text('Manga from the 1970s'));
      await tester.pumpAndSettle();
      expect(find.text('Public description'), findsOneWidget);
      expect(find.text('Stack member'), findsOneWidget);
      expect(find.text('Restricted title'), findsNothing);
      expect(find.text('Restricted note'), findsNothing);
      expect(
        find.byTooltip(LocalizationService().translate('save')),
        findsNothing,
      );

      auth.switchTo(owner);
      await tester.pump();
      await tester.pump();
      expect(statuses, 1);
      auth.replaceGrant(read: false, write: false);
      await tester.pump();
      held.complete(_response([_status(StackRelationship.following)]));
      await tester.pumpAndSettle();
      expect(find.text('Public description'), findsOneWidget);
      expect(find.text('stack_authorize'), findsNothing);
      expect(find.text('stack_following'), findsNothing);
      expect(controller.viewer(1), isNull);

      auth.replaceGrant(read: true, write: true);
      await tester.pumpAndSettle();
      expect(controller.viewer(1)?.relationship, StackRelationship.none);
      expect(
        find.byTooltip(LocalizationService().translate('save')),
        findsOneWidget,
      );
      expect(controller.detail(1), isNull);
      expect(requests.where((r) => r.method != 'GET'), isEmpty);
    },
  );

  testWidgets(
    'cold public detail waits for viewer status before revealing any controls',
    (tester) async {
      await tester.runAsync(loadStrings);
      addTearDown(LocalizationService.resetForTesting);
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final held = Completer<http.Response>();
      var opened = false;
      intercept = (request) async {
        if (request.url.path.endsWith('/search')) {
          return publicPage(request, [_stack()]);
        }
        if (request.url.path == '/v2/stacks/1') {
          opened = true;
          return _response(_publicDetail(description: 'Public description'));
        }
        if (request.url.path.endsWith('/status')) {
          return opened
              ? held.future
              : _response([_status(StackRelationship.none)]);
        }
        throw StateError('Unexpected fixture path');
      };
      await tester.pumpWidget(directory(palette: EirenYuPalette.dark));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => precacheImage(
          const ExactAssetImage(
            'assets/branding/eirenyu/runtime/eren_refresh.webp',
          ),
          tester.element(find.byType(PublicStackDirectory)),
        ),
      );
      await tester.tap(find.text('Manga from the 1970s'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      final sort = find.byTooltip(
        LocalizationService().translate('stack_sort'),
      );
      final save = find.descendant(
        of: find.byTooltip(LocalizationService().translate('save')),
        matching: find.byType(TextButton),
      );
      expect(opened, isTrue);
      expect(find.text('Public description'), findsNothing);
      expect(
        find.text(LocalizationService().translate('stack_detail_loading')),
        findsOneWidget,
      );
      expect(find.byType(ErenSprite), findsOneWidget);
      expect(sort, findsNothing);
      expect(save, findsNothing);
      await captureReviewWidget(tester, 's72-public-stack-viewer-held');
      held.complete(_response([_status(StackRelationship.none)]));
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(save).onPressed, isNotNull);
      expect(find.text('Public description'), findsOneWidget);
      expect(sort, findsOneWidget);
      await captureReviewWidget(tester, 's72-public-stack-viewer-ready');
    },
  );

  testWidgets(
    'timed-out public viewer data stays hidden until an explicit retry',
    (tester) async {
      await tester.runAsync(loadStrings);
      addTearDown(LocalizationService.resetForTesting);
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final held = Completer<http.Response>();
      var statusReads = 0;
      var opened = false;
      intercept = (request) async {
        final path = request.url.path;
        if (path.endsWith('/search')) return publicPage(request, [_stack()]);
        if (path == '/v2/stacks/1') {
          opened = true;
          return _response(_publicDetail(description: 'Verified content'));
        }
        if (path.endsWith('/status')) {
          if (opened && ++statusReads == 1) return held.future;
          return _response([_status(StackRelationship.none)]);
        }
        throw StateError('Unexpected fixture path');
      };
      await tester.pumpWidget(directory(palette: EirenYuPalette.dark));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manga from the 1970s'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const ValueKey('stack-detail-eren')), findsOneWidget);
      expect(statusReads, 1);
      await tester.pump(const Duration(seconds: 8));
      await tester.pump();
      final retry = find.widgetWithText(
        TextButton,
        LocalizationService().translate('retry'),
      );
      expect(retry, findsOneWidget);
      expect(find.text('Verified content'), findsNothing);
      await captureReviewWidget(tester, 's72-stack-bounded-failure');
      held.complete(_response([_status(StackRelationship.following)]));
      await tester.pumpAndSettle();
      expect(retry, findsOneWidget);
      expect(find.text('Verified content'), findsNothing);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(retry, findsNothing);
      expect(find.text('Verified content'), findsOneWidget);
      expect(controller.viewer(1)?.relationship, StackRelationship.none);
      expect(statusReads, 2);
    },
  );

  testWidgets(
    'public sorting and floating search keep the pinned publisher scope',
    (tester) async {
      auth.switchTo(null);
      final obsolete = Completer<http.Response>();
      intercept = (request) async {
        if (request.url.queryParameters['q'] == 'old') return obsolete.future;
        return publicPage(request, [_stack(title: 'New results')]);
      };
      await tester.pumpWidget(directory(publisherId: 71));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(
        requests.single.url.queryParameters['sort_by'],
        'first_published_at_desc',
      );

      await tester.tap(find.text('stack_sort_saves'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('stack_sort_highest_first'));
      await tester.pumpAndSettle();
      expect(requests.last.url.queryParameters['sort_by'], 'save_count_desc');

      await tester.ensureVisible(find.text('stack_sort_series'));
      await tester.tap(find.text('stack_sort_series'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('stack_sort_lowest_first'));
      await tester.pumpAndSettle();
      expect(find.text('stack_sort_saves'), findsOneWidget);
      expect(requests.last.url.queryParameters['sort_by'], 'entry_count_asc');
      await tester.tap(find.byType(FloatingSearchAction));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'old');
      await tester.pump(const Duration(milliseconds: 325));
      await tester.pump();
      final oldRequest = requests.last;
      expect(oldRequest.url.queryParameters['q'], 'old');
      await tester.enterText(find.byType(TextField), 'new');
      await tester.pump(const Duration(milliseconds: 325));
      await tester.pumpAndSettle();
      expect(requests.last.url.queryParameters['q'], 'new');
      obsolete.complete(
        publicPage(oldRequest, [_stack(title: 'Obsolete results')]),
      );
      await tester.pumpAndSettle();
      expect(find.text('Obsolete results'), findsNothing);

      await tester.tap(find.byType(FloatingSearchAction));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(requests.last.url.queryParameters['q'], isNull);
      expect(requests.last.url.queryParameters['sort_by'], 'entry_count_asc');
      expect(
        requests.every((r) => r.url.queryParameters['publisher_id'] == '71'),
        isTrue,
      );
    },
  );

  testWidgets(
    'public directory appends deduplicated pages and only shows Retry on failure',
    (tester) async {
      auth.switchTo(null);
      var nextPageAttempts = 0;
      final held = Completer<http.Response>();
      intercept = (request) async {
        final page = request.url.queryParameters['page'];
        if (page == '1') {
          return publicPage(
            request,
            [_stack(id: 1, title: 'First card')],
            next: '?page=2',
            count: 2,
          );
        }
        nextPageAttempts++;
        if (nextPageAttempts == 1) return held.future;
        return publicPage(request, [
          _stack(id: 1, title: 'Duplicate card'),
          _stack(id: 2, title: 'Second card'),
        ], count: 2);
      };
      await tester.pumpWidget(directory());
      await tester.pump();
      await tester.pump();
      expect(nextPageAttempts, 1);
      expect(find.text('First card'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('retry'), findsNothing);
      held.complete(
        http.Response('{"status":500,"message":"fixture failure"}', 500),
      );
      await tester.pumpAndSettle();
      expect(find.text('First card'), findsOneWidget);
      await tester.drag(find.byType(GridView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(nextPageAttempts, 1);
      await tester.tap(find.text('retry'));
      await tester.pumpAndSettle();
      expect(nextPageAttempts, 2);
      expect(find.text('First card'), findsOneWidget);
      expect(find.text('Second card'), findsOneWidget);
      expect(find.text('Duplicate card'), findsNothing);
      expect(find.text('retry'), findsNothing);
      expect(find.byType(ScrollToTopViewport), findsOneWidget);
    },
  );

  testWidgets(
    'underfilled public directory auto-fills at most two extra pages',
    (tester) async {
      auth.switchTo(null);
      await tester.binding.setSurfaceSize(const Size(760, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      intercept = (request) async {
        final page = int.parse(request.url.queryParameters['page']!);
        return publicPage(
          request,
          [_stack(id: page, title: 'Fixture stack $page')],
          next: '?page=${page + 1}',
          count: 400,
        );
      };
      await tester.pumpWidget(directory());
      await tester.pumpAndSettle();
      expect(requests.map((r) => r.url.queryParameters['page']), [
        '1',
        '2',
        '3',
      ]);
      expect(find.text('Fixture stack 3'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.drag(find.byType(GridView), const Offset(0, -140));
      await tester.pumpAndSettle();
      expect(requests.map((r) => r.url.queryParameters['page']), [
        '1',
        '2',
        '3',
        '4',
        '5',
        '6',
      ]);
    },
  );

  testWidgets(
    'signed-in public page batches viewer reads without detail fan-out',
    (tester) async {
      intercept = (request) async {
        if (request.url.path.endsWith('/search')) {
          return publicPage(request, [_stack(id: 1), _stack(id: 2)]);
        }
        if (request.url.path.endsWith('/status')) {
          expect(request.url.queryParametersAll['id'], ['1', '2']);
          return _response([
            _status(StackRelationship.none),
            _status(StackRelationship.saved)..['id'] = 2,
          ]);
        }
        throw StateError('Unexpected per-card detail request');
      };
      await tester.pumpWidget(directory());
      await tester.pumpAndSettle();
      expect(requests.map((r) => r.url.path), [
        '/v2/stacks/search',
        '/v2/my/stacks/status',
      ]);
      expect(controller.viewer(2)?.saved, isTrue);
      expect(controller.detail(2), isNull);
    },
  );

  test(
    'refresh coalesces, deduplicates status, and keeps list freshness',
    () async {
      final firstPage = Completer<http.Response>();
      intercept = (request) async => switch (request.url.path) {
        '/v2/my/stacks' => firstPage.future,
        '/v2/my/stacks/saved' || '/v2/my/stacks/followed' => _page([_stack()]),
        '/v2/my/stacks/status' => http.Response(
          '{"status":429,"message":"Slow down"}',
          429,
          headers: {'retry-after': '0'},
        ),
        _ => null,
      };
      final first = controller.refresh(access(), ['safe']);
      final second = controller.refresh(access(), ['safe']);
      expect(identical(first, second), isTrue);
      firstPage.complete(_page([_stack(owner: 'reader')]));
      await Future.wait([first, second]);
      expect(requests.map((row) => row.url.path), [
        '/v2/my/stacks',
        '/v2/my/stacks/saved',
        '/v2/my/stacks/followed',
        '/v2/my/stacks/status',
      ]);
      expect(requests.last.url.queryParametersAll['id'], ['1']);
      expect(controller.statusError, 'stack_rate_limited');
      for (final kind in StackSection.values) {
        expect(controller.section(kind).loaded, isTrue);
        expect(controller.section(kind).stale, isFalse);
        expect(controller.section(kind).items.single.id, 1);
      }
    },
  );

  test(
    'combined refresh uses distinct status batches of at most 50 ids',
    () async {
      intercept = (request) async {
        final path = request.url.path;
        if (path.endsWith('/status')) {
          return _response([
            for (final id in request.url.queryParametersAll['id']!)
              {..._status(StackRelationship.following), 'id': int.parse(id)},
          ]);
        }
        final offset = switch (path) {
          '/v2/my/stacks' => 0,
          '/v2/my/stacks/saved' => 20,
          _ => 45,
        };
        return _page([
          for (var id = offset + 1; id <= offset + 24; id++)
            _stack(id: id, owner: offset == 0 ? 'reader' : 'other'),
        ]);
      };
      await controller.refresh(access(), ['safe']);
      final batches = requests
          .where((row) => row.url.path.endsWith('/status'))
          .map((row) => row.url.queryParametersAll['id']!)
          .toList();
      expect(batches.map((batch) => batch.length), [50, 18]);
      expect(batches.expand((batch) => batch).toSet().length, 68);
    },
  );

  test('paging Saved leaves Created and Following unchanged', () async {
    intercept = (request) async {
      final uri = request.url;
      if (uri.path.endsWith('/status')) {
        return _response([
          for (final id in uri.queryParametersAll['id']!)
            {..._status(StackRelationship.following), 'id': int.parse(id)},
        ]);
      }
      if (!uri.path.endsWith('/saved')) return _page([]);
      if (uri.queryParameters['page'] == '2') return _page([_stack(id: 2)]);
      return http.Response(
        jsonEncode({
          'status': 200,
          'data': [_stack()],
          'pagination': {'next': '${uri.path}?page=2'},
        }),
        200,
      );
    };
    await controller.refresh(access(), ['safe']);
    requests.clear();
    await controller.loadSection(access(), StackSection.saved, [
      'safe',
    ], more: true);
    expect(requests.map((request) => request.url.path), [
      '/v2/my/stacks/saved',
      '/v2/my/stacks/status',
    ]);
    expect(requests.last.url.queryParametersAll['id'], ['2']);
    expect(
      controller.section(StackSection.saved).items.map((item) => item.id),
      [1, 2],
    );
    expect(controller.section(StackSection.created).items, isEmpty);
    expect(controller.section(StackSection.following).items, isEmpty);
  });

  test('hourly write limit leaves the gateway cooldown clear', () async {
    final liveRate = RateLimitCoordinator(stackAdmissionSpacing: Duration.zero);
    final service = StackService(
      auth,
      rateLimit: liveRate,
      client: MockClient((request) async {
        requests.add(request);
        return request.method == 'GET'
            ? _page([])
            : http.Response(
                '{"status":429,"code":"rate_limited","message":"Hourly limit"}',
                429,
                headers: {'retry-after': '120'},
              );
      }),
    );
    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        service.relationship(access(), 1, StackAction.save),
        throwsA(
          isA<StackFailure>().having(
            (error) => error.code,
            'code',
            'stack_hourly_limit',
          ),
        ),
      );
    }
    expect(liveRate.isCoolingDown, isFalse);
    await service.list(access(), StackSection.created, ['safe']);
    expect(requests.map((request) => request.method), ['PUT', 'GET']);
  });

  test('Stack dispatch is paced and shares gateway Retry-After', () async {
    var clock = DateTime.utc(2025);
    final started = <DateTime>[];
    final delays = <Duration>[];
    final rate = RateLimitCoordinator(
      clock: () => clock,
      delay: (duration) async {
        delays.add(duration);
        clock = clock.add(duration);
      },
    );
    final service = StackService(
      auth,
      rateLimit: rate,
      client: MockClient((request) async {
        started.add(clock);
        if (started.length == 2) {
          return http.Response(
            '{"status":429,"message":"Slow down"}',
            429,
            headers: {'retry-after': '3'},
          );
        }
        return _page([]);
      }),
    );
    Future<StackPage> read() =>
        service.list(access(), StackSection.created, ['safe']);
    await read();
    await expectLater(read(), throwsA(isA<StackFailure>()));
    expect(service.isGatewayCoolingDown, isTrue);
    await read();
    expect(delays, [
      const Duration(milliseconds: 400),
      const Duration(seconds: 3),
    ]);
    expect(started.last.difference(started[1]), const Duration(seconds: 3));
  });

  void expectMembership(StackRelationship expected) {
    expect(controller.viewer(1)?.relationship, expected);
    expect(controller.section(StackSection.created).items, isEmpty);
    expect(
      controller.section(StackSection.saved).items.map((item) => item.id),
      expected == StackRelationship.none ? [] : [1],
    );
    expect(
      controller.section(StackSection.following).items.map((item) => item.id),
      expected == StackRelationship.following ? [1] : [],
    );
  }

  for (final (before, action, after) in [
    (StackRelationship.none, StackAction.save, StackRelationship.saved),
    (StackRelationship.none, StackAction.follow, StackRelationship.following),
    (StackRelationship.saved, StackAction.follow, StackRelationship.following),
    (StackRelationship.saved, StackAction.unsave, StackRelationship.none),
    (
      StackRelationship.following,
      StackAction.unfollow,
      StackRelationship.saved,
    ),
    (StackRelationship.following, StackAction.unsave, StackRelationship.none),
  ]) {
    test('${before.name} → ${action.name} → ${after.name}', () async {
      serverState = before;
      await controller.refreshStatus(access(), 1);
      if (before == StackRelationship.following &&
          action == StackAction.unsave) {
        expect(await mutate(action), StackWriteResult.cancelled);
        expect(requests.map((r) => r.method), ['GET', 'GET']);
      }
      final priorRequests = requests.length;
      expect(await mutate(action, confirm: true), StackWriteResult.confirmed);
      expectMembership(after);
      expect(requests.skip(priorRequests).map((r) => r.method), [
        if (action == StackAction.unsave) 'GET',
        if (action == StackAction.unsave &&
            before == StackRelationship.following)
          'GET',
        action.method,
      ]);
      expect(requests.last.method, action.method);
      expect(requests.last.url.path, '/v2/my/stacks/${action.path}/1');
      expect(requests.last.body, isEmpty);
    });
  }

  test('external follow stops an originally save-only Unsave', () async {
    serverState = StackRelationship.saved;
    await controller.refreshStatus(access(), 1);
    serverState = StackRelationship.following;
    expect(await mutate(StackAction.unsave), StackWriteResult.rejected);
    expectMembership(StackRelationship.following);
    expect(controller.writeError(1), 'stack_relationship_changed');
    expect(requests.map((request) => request.method), ['GET', 'GET']);
  });

  test(
    'late writes under a replaced grant cannot unlock a new reservation',
    () async {
      await controller.refreshStatus(access(), 1);
      final olderStarted = Completer<void>();
      final older = Completer<http.Response>();
      final newerStarted = Completer<void>();
      final newer = Completer<http.Response>();
      intercept = (request) async {
        if (request.method != 'PUT') return null;
        if (request.url.path.endsWith('/followed/1')) {
          olderStarted.complete();
          return older.future;
        }
        newerStarted.complete();
        return newer.future;
      };
      final obsolete = mutate(StackAction.follow);
      await olderStarted.future;
      auth.replaceGrant(read: false, write: false);
      auth.replaceGrant(read: true, write: true);
      expect(controller.lease, same(owner));
      await controller.refreshStatus(access(), 1);
      final current = mutate(StackAction.save);
      await newerStarted.future;
      older.complete(_response(_status(StackRelationship.following)));
      expect(await obsolete, StackWriteResult.invalidated);
      expect(controller.busy(1), isTrue);
      expect(await mutate(StackAction.follow), StackWriteResult.rejected);
      expectMembership(StackRelationship.none);
      newer.complete(_response(_status(StackRelationship.saved)));
      expect(await current, StackWriteResult.confirmed);
      expectMembership(StackRelationship.saved);
      expect(controller.busy(1), isFalse);
      expect(requests.map((request) => request.method), [
        'GET',
        'PUT',
        'GET',
        'PUT',
      ]);
    },
  );

  test(
    'grant restoration rejects old catalogue, detail, status, draft and picker results',
    () async {
      const responses = {
        '/v2/my/stacks/saved',
        '/v2/stacks/1',
        '/v2/my/stacks/status',
        '/v2/my/stacks',
        '/v2/my/series/9/stacks',
      };
      final started = Completer<void>();
      final replies = {
        for (final path in responses) path: Completer<http.Response>(),
      };
      var received = 0;
      intercept = (request) async {
        final reply = replies[request.url.path];
        if (reply == null) return null;
        if (++received == responses.length) started.complete();
        return reply.future;
      };
      final obsolete = access();
      final catalog = controller.loadSection(obsolete, StackSection.saved, [
        'safe',
      ]);
      final detail = controller.readDetail(obsolete, 1, owned: false);
      final status = controller.refreshStatus(obsolete, 1);
      final draft = controller.create(obsolete, 'Obsolete draft');
      final picker = expectLater(
        controller.service.forSeries(obsolete, 9),
        throwsA(
          isA<StackFailure>().having(
            (e) => e.code,
            'code',
            'stack_session_changed',
          ),
        ),
      );
      await started.future;
      auth.replaceGrant(read: false, write: false);
      auth.replaceGrant(read: true, write: true);
      expect(access().lease, same(owner));
      expect(controller.liveAccess(obsolete), isFalse);
      // Release one transport slot while the old detail and status remain held.
      replies['/v2/my/series/9/stacks']!.complete(_response([]));
      await picker;
      intercept = (request) async {
        if (request.url.path == '/v2/stacks/1') {
          return _response(_publicDetail(description: 'Fresh description'));
        }
        return null;
      };
      await controller.readDetail(access(), 1, owned: false);
      serverState = StackRelationship.saved;
      await controller.refreshStatus(access(), 1);
      replies['/v2/my/stacks/saved']!.complete(_page([_stack()]));
      replies['/v2/stacks/1']!.complete(_response(_publicDetail()));
      replies['/v2/my/stacks/status']!.complete(
        _response([_status(StackRelationship.following)]),
      );
      replies['/v2/my/stacks']!.complete(_response({}));
      await catalog;
      expect(await detail, isNull);
      expect(await status, isNull);
      expect(await draft, isNull);
      expect(controller.detail(1)?.description, 'Fresh description');
      expectMembership(StackRelationship.saved);
      expect(controller.section(StackSection.saved).loaded, isFalse);
    },
  );

  test('grant replacement fences uncertain-write readback', () async {
    await controller.refreshStatus(access(), 1);
    final reading = Completer<void>();
    final readback = Completer<http.Response>();
    intercept = (request) async {
      if (request.method == 'PUT') return http.Response('{}', 503);
      reading.complete();
      return readback.future;
    };
    final follow = mutate(StackAction.follow);
    await reading.future;
    auth.replaceGrant(read: true, write: true);
    readback.complete(_response([_status(StackRelationship.following)]));
    expect(await follow, StackWriteResult.invalidated);
    expect(controller.viewer(1), isNull);
    expect(controller.uncertain(1), isFalse);
    expect(controller.section(StackSection.following).items, isEmpty);
    expect(requests.map((request) => request.method), ['GET', 'PUT', 'GET']);
  });

  for (final denial in [403, 404]) {
    test(
      'verified detail denial clears private data and permits later recovery ($denial)',
      () async {
        serverState = StackRelationship.saved;
        intercept = (request) async => request.url.path == '/v2/stacks/1'
            ? _response(_publicDetail())
            : null;
        await controller.readDetail(access(), 1, owned: false);
        final expected = (await controller.refreshStatus(access(), 1))!;
        expect(controller.detail(1)?.entries.single.note, 'A private note');
        expectMembership(StackRelationship.saved);

        intercept = (_) async =>
            http.Response('{"status":$denial,"message":"Unavailable"}', denial);
        await expectLater(
          controller.readDetail(access(), 1, owned: false),
          throwsA(
            isA<StackFailure>().having(
              (error) => error.verifiedDetailDenial,
              'verified',
              true,
            ),
          ),
        );
        expect(controller.detail(1), isNull);
        expect(controller.viewer(1), isNull);
        expect(controller.isDetailUnavailable(1), isTrue);
        expect(controller.wasDeleted(1), isFalse);
        expect(controller.section(StackSection.saved).items.single.id, 1);
        expect(
          await controller.changeRelationship(
            access(),
            _summary,
            expected,
            StackAction.unsave,
          ),
          StackWriteResult.rejected,
        );
        expect(requests.where((r) => r.method != 'GET'), isEmpty);

        intercept = (request) async => request.url.path == '/v2/stacks/1'
            ? _response(_publicDetail(description: 'Verified again'))
            : null;
        await controller.readDetail(access(), 1, owned: false);
        await controller.refreshStatus(access(), 1);
        expect(controller.detail(1)?.description, 'Verified again');
        expect(controller.isDetailUnavailable(1), isFalse);
        expectMembership(StackRelationship.saved);
      },
    );
  }

  test(
    'temporary and malformed detail errors retain stale content until recovery',
    () async {
      intercept = (_) async => _response(_publicDetail());
      final detail = await controller.readDetail(access(), 1, owned: false);
      for (final code in [503, 404, 403]) {
        intercept = (_) async =>
            http.Response('<html>Unexpected error</html>', code);
        await expectLater(
          controller.readDetail(access(), 1, owned: false),
          throwsA(isA<StackFailure>()),
        );
        expect(controller.detail(1), same(detail));
        expect(controller.isDetailStale(1), isTrue);
        expect(controller.isDetailUnavailable(1), isFalse);
      }
      intercept = (_) async =>
          _response(_publicDetail(description: 'New detail'));
      await controller.readDetail(access(), 1, owned: false);
      expect(controller.detail(1)?.description, 'New detail');
      expect(controller.isDetailStale(1), isFalse);
    },
  );

  test(
    'a late detail response cannot restore content after a verified denial',
    () async {
      final started = Completer<void>();
      final delayed = Completer<http.Response>();
      intercept = (_) {
        started.complete();
        return delayed.future;
      };
      final reading = controller.readDetail(access(), 1, owned: false);
      await started.future;
      intercept = (_) async =>
          http.Response('{"status":404,"message":"Unavailable"}', 404);
      await expectLater(
        controller.readDetail(access(), 1, owned: false),
        throwsA(isA<StackFailure>()),
      );
      delayed.complete(_response(_publicDetail()));
      expect(await reading, isNull);
      expect(controller.detail(1), isNull);
      expect(controller.isDetailUnavailable(1), isTrue);
      intercept = (_) async =>
          _response(_publicDetail(description: 'Reverified detail'));
      expect(
        (await controller.readDetail(access(), 1, owned: false))?.description,
        'Reverified detail',
      );
    },
  );

  test(
    'an old edit response cannot restore detail after a verified denial',
    () async {
      final original = {
        ..._stack(owner: 'reader', visibility: 'draft', count: 0),
        'description': 'Original description',
        'is_comments_enabled': true,
        'token': 'revision',
        'is_spoiler_locked': false,
        'min_content_rating': null,
        'entries': [],
      };
      intercept = (_) async => _response(original);
      final base = (await controller.readDetail(access(), 1, owned: true))!;
      final reading = Completer<void>();
      final denied = Completer<http.Response>();
      final writing = Completer<void>();
      final edited = Completer<http.Response>();
      intercept = (request) {
        if (request.method == 'PUT') {
          writing.complete();
          return edited.future;
        }
        reading.complete();
        return denied.future;
      };
      final denial = expectLater(
        controller.readDetail(access(), 1, owned: true),
        throwsA(isA<StackFailure>()),
      );
      await reading.future;
      final edit = controller.update(
        access(),
        StackDraft.fromDetail(base)..description = 'Edited',
      );
      await writing.future;
      denied.complete(
        http.Response('{"status":403,"message":"Unavailable"}', 403),
      );
      await denial;
      edited.complete(
        _response({
          ...original,
          'description': 'Edited',
          'token': 'another-revision',
        }),
      );
      expect(await edit, isNull);
      expect(controller.detail(1), isNull);
      expect(controller.isDetailUnavailable(1), isTrue);
      expect(controller.busy(1), isFalse);
      expect(requests.map((request) => request.method), ['GET', 'GET', 'PUT']);
    },
  );

  test(
    'inaccessible readback after uncertain delete does not prove deletion',
    () async {
      final original = {
        ..._stack(owner: 'reader', visibility: 'draft', count: 0),
        'description': 'A private description',
        'is_comments_enabled': true,
        'token': 'revision',
        'is_spoiler_locked': false,
        'min_content_rating': null,
        'entries': [],
      };
      var sentDelete = false;
      intercept = (request) async {
        if (request.method == 'DELETE') {
          sentDelete = true;
          return http.Response('{}', 503);
        }
        return sentDelete
            ? http.Response('{"status":404,"message":"Unavailable"}', 404)
            : _response(original);
      };
      final base = (await controller.readDetail(access(), 1, owned: true))!;
      await expectLater(
        controller.delete(access(), base),
        throwsA(
          isA<StackFailure>().having(
            (error) => error.uncertain,
            'uncertain',
            true,
          ),
        ),
      );
      expect(controller.isDetailUnavailable(1), isTrue);
      expect(controller.wasDeleted(1), isFalse);
      expect(controller.detail(1), isNull);
      expect(requests.map((request) => request.method), [
        'GET',
        'GET',
        'DELETE',
        'GET',
      ]);
    },
  );

  test(
    'Unsave rechecks after confirmation while holding the reservation',
    () async {
      serverState = StackRelationship.following;
      final expected = (await controller.refreshStatus(access(), 1))!;
      final dialog = Completer<void>();
      final confirm = Completer<bool>();
      final removal = controller.changeRelationship(
        access(),
        _summary,
        expected,
        StackAction.unsave,
        confirmCoupledRemoval: () {
          dialog.complete();
          return confirm.future;
        },
      );
      await dialog.future;
      expect(controller.busy(1), isTrue);
      expect(await mutate(StackAction.unfollow), StackWriteResult.rejected);
      serverState = StackRelationship.saved;
      confirm.complete(true);
      expect(await removal, StackWriteResult.rejected);
      expectMembership(StackRelationship.saved);
      expect(controller.writeError(1), 'stack_relationship_changed');
      expect(requests.map((request) => request.method), ['GET', 'GET', 'GET']);
    },
  );

  for (final afterConfirmation in [false, true]) {
    test(
      'failed authoritative Unsave read sends no deletion ($afterConfirmation)',
      () async {
        serverState = StackRelationship.following;
        final expected = (await controller.refreshStatus(access(), 1))!;
        bool showConfirmation = false;
        intercept = (request) async {
          if (showConfirmation || !afterConfirmation) {
            return http.Response('{}', 503);
          }
          return null;
        };
        final result = await controller.changeRelationship(
          access(),
          _summary,
          expected,
          StackAction.unsave,
          confirmCoupledRemoval: () async {
            showConfirmation = true;
            return true;
          },
        );
        expect(result, StackWriteResult.rejected);
        expect(showConfirmation, afterConfirmation);
        expect(controller.viewer(1)?.relationship, StackRelationship.following);
        expect(requests.map((request) => request.method), [
          'GET',
          'GET',
          if (afterConfirmation) 'GET',
        ]);
        expect(controller.busy(1), isFalse);
      },
    );
  }

  test(
    'rejected write keeps verified state and issues no second write',
    () async {
      await controller.refreshStatus(access(), 1);
      intercept = (request) async =>
          request.method == 'PUT' ? http.Response('{}', 403) : null;
      expect(await mutate(StackAction.follow), StackWriteResult.rejected);
      expectMembership(StackRelationship.none);
      expect(requests, hasLength(2));
    },
  );

  test(
    'uncertain write reads status once and reconciles both sections',
    () async {
      await controller.refreshStatus(access(), 1);
      intercept = (request) async {
        if (request.method != 'PUT') return null;
        serverState = StackRelationship.following;
        return http.Response('{}', 503);
      };
      expect(await mutate(StackAction.follow), StackWriteResult.confirmed);
      expectMembership(StackRelationship.following);
      expect(requests.map((request) => request.method), ['GET', 'PUT', 'GET']);
    },
  );

  test('unverified uncertain write blocks further writes', () async {
    await controller.refreshStatus(access(), 1);
    intercept = (_) async => http.Response('{}', 503);
    expect(await mutate(StackAction.follow), StackWriteResult.uncertain);
    expect(controller.uncertain(1), isTrue);
    expect(await mutate(StackAction.save), StackWriteResult.rejected);
    expect(requests.map((request) => request.method), ['GET', 'PUT', 'GET']);
  });

  test(
    'late status cannot revert a write confirmed while it was pending',
    () async {
      await controller.refreshStatus(access(), 1);
      final reading = Completer<void>();
      final response = Completer<http.Response>();
      intercept = (request) async {
        if (request.method != 'GET') return null;
        reading.complete();
        return response.future;
      };
      final stale = controller.refreshStatus(access(), 1);
      await reading.future;
      expect(await mutate(StackAction.follow), StackWriteResult.confirmed);
      response.complete(_response([_status(StackRelationship.none)]));
      await stale;
      expectMembership(StackRelationship.following);
    },
  );

  test('overlapping writes and stale confirmations are rejected', () async {
    final expected = (await controller.refreshStatus(access(), 1))!;
    final sending = Completer<void>();
    final response = Completer<http.Response>();
    intercept = (request) async {
      if (request.method != 'PUT') return null;
      sending.complete();
      return response.future;
    };
    final follow = mutate(StackAction.follow);
    await sending.future;
    expect(await mutate(StackAction.save), StackWriteResult.rejected);
    response.complete(_response(_status(StackRelationship.following)));
    expect(await follow, StackWriteResult.confirmed);
    expect(
      await controller.changeRelationship(
        access(),
        _summary,
        expected,
        StackAction.unsave,
        confirmCoupledRemoval: () async => true,
      ),
      StackWriteResult.rejected,
    );
    expect(requests, hasLength(2));
    expectMembership(StackRelationship.following);
  });

  test(
    'account switch drops cached state and a pending write response',
    () async {
      await controller.refreshStatus(access(), 1);
      final sending = Completer<void>();
      final response = Completer<http.Response>();
      intercept = (request) async {
        if (request.method != 'PUT') return null;
        sending.complete();
        return response.future;
      };
      final follow = mutate(StackAction.follow);
      await sending.future;
      auth.switchTo(
        await database.ownedLibraryDao.activate(
          VerifiedLibraryOwner.fromVerifiedAccountId('next-reader'),
        ),
      );
      response.complete(_response(_status(StackRelationship.following)));
      expect(await follow, StackWriteResult.invalidated);
      expect(controller.viewer(1), isNull);
      expect(controller.section(StackSection.saved).items, isEmpty);
      expect(controller.section(StackSection.following).items, isEmpty);
    },
  );

  test(
    'foreign pagination URL is rejected before any follow-up request',
    () async {
      intercept = (_) async => http.Response(
        jsonEncode({
          'status': 200,
          'data': [],
          'pagination': {
            'next': 'https://example.com/v2/my/stacks/followed?page=2',
          },
        }),
        200,
      );
      await controller.loadSection(access(), StackSection.following, ['safe']);
      expect(
        controller.section(StackSection.following).error,
        'stack_invalid_pagination',
      );
      expect(requests, hasLength(1));
    },
  );

  test('the parser rejects a followed-but-unsaved response', () {
    expect(
      () => StackViewer.fromJson({
        ..._status(StackRelationship.following),
        'has_saved': false,
      }),
      throwsFormatException,
    );
  });

  test('create, revise and delete use only Stack endpoints', () async {
    StackJson server = {
      ..._stack(owner: 'reader', visibility: 'draft', count: 0),
      'description': null,
      'is_comments_enabled': true,
      'token': 'r1',
      'is_spoiler_locked': false,
      'min_content_rating': null,
      'entries': [],
    };
    intercept = (request) async {
      switch (request.method) {
        case 'POST':
          expect(request.url.path, '/v2/my/stacks');
          expect(jsonDecode(request.body), {'title': 'A new draft'});
          server['title'] = 'A new draft';
          return _response(server);
        case 'PUT':
          expect(request.url.path, '/v2/my/stacks/1');
          final data = jsonDecode(request.body) as StackJson;
          expect(data['token'], 'r1');
          expect(data['visibility'], 'draft');
          expect(data['entries'], isEmpty);
          server = {...server, ...data, 'token': 'r2'};
          return _response(server);
        case 'GET':
          expect(request.url.path, '/v2/my/stacks/1');
          return _response(server);
        case 'DELETE':
          expect(request.url.path, '/v2/my/stacks/1');
          expect(request.body, isEmpty);
          return http.Response('{"status":200}', 200);
      }
      return null;
    };
    final created = (await controller.create(access(), ' A new draft '))!;
    expect(created.summary.visibility, StackVisibility.draft);
    expect(
      controller.section(StackSection.created).items.single.title,
      'A new draft',
    );
    final draft = StackDraft.fromDetail(created)..description = 'Revised';
    final updated = (await controller.update(access(), draft))!;
    expect(updated.revision, 'r2');
    expect(updated.description, 'Revised');
    expect(await controller.delete(access(), updated), isTrue);
    expect(requests.map((request) => request.method), [
      'POST',
      'PUT',
      'GET',
      'DELETE',
    ]);
    expect(controller.section(StackSection.created).items, isEmpty);
    expect(controller.detail(1), isNull);
  });

  test(
    'a revision conflict reads back once and rejects a stale retry',
    () async {
      StackJson detail(String revision) => {
        ..._stack(owner: 'reader', visibility: 'draft', count: 0),
        'description': null,
        'is_comments_enabled': true,
        'token': revision,
        'is_spoiler_locked': false,
        'min_content_rating': null,
        'entries': [],
      };
      var revision = 'old';
      intercept = (request) async {
        if (request.method == 'PUT') {
          revision = 'new';
          return http.Response(
            '{"status":409,"message":"Stack changed","code":"stale_token"}',
            409,
          );
        }
        return _response(detail(revision));
      };
      final base = (await controller.readDetail(access(), 1, owned: true))!;
      final draft = StackDraft.fromDetail(base)..description = 'Local edit';
      await expectLater(
        controller.update(access(), draft),
        throwsA(
          isA<StackFailure>().having(
            (failure) => failure.status,
            'status',
            409,
          ),
        ),
      );
      expect(controller.detail(1)?.revision, 'new');
      await expectLater(
        controller.update(access(), draft),
        throwsA(
          isA<StackFailure>().having(
            (failure) => failure.code,
            'code',
            'stack_refresh_required',
          ),
        ),
      );
      expect(requests.map((request) => request.method), ['GET', 'PUT', 'GET']);
    },
  );

  test(
    'full edits preserve order, notes, fields and the original revision',
    () {
      StackJson entry(int id, String note) => {
        'rank': id,
        'series_id': id,
        'note': note,
        'issue': null,
        'series': {'id': id, 'state': 'active', 'content_rating': 'safe'},
      };
      final original = StackDetail.fromJson({
        ..._stack(owner: 'reader', visibility: 'unlisted'),
        'description': 'Original description',
        'is_comments_enabled': false,
        'token': 'old-revision',
        'is_spoiler_locked': false,
        'min_content_rating': null,
        'entries': [for (var id = 1; id <= 5; id++) entry(id, 'Note $id')],
      }, owned: true);
      final draft = StackDraft.fromDetail(original);
      draft.entries.insert(0, draft.entries.removeLast());
      expect(draft.validationError, isNull);
      expect(draft.toJson(), {
        'title': 'Manga from the 1970s',
        'description': 'Original description',
        'visibility': 'unlisted',
        'content_rating': 'safe',
        'is_spoiler': false,
        'is_comments_enabled': false,
        'token': 'old-revision',
        'entries': [
          {'series_id': 5, 'note': 'Note 5'},
          for (var id = 1; id < 5; id++) {'series_id': id, 'note': 'Note $id'},
        ],
      });
      draft.entries.removeLast();
      expect(draft.validationError, 'stack_publication_minimum');
      expect(draft.visibility, StackVisibility.unlisted);
      draft.visibility = StackVisibility.draft;
      expect(draft.validationError, isNull);
      draft.entries.add(draft.entries.first);
      expect(draft.validationError, 'stack_entry_limit');
    },
  );

  for (final replaceGrant in [false, true]) {
    test(
      'superseded overview cannot request later sections (grant: $replaceGrant)',
      () async {
        final oldStarted = Completer<void>();
        final oldResponse = Completer<http.Response>();
        final newStarted = Completer<void>();
        final newResponse = Completer<http.Response>();
        intercept = (request) async {
          final uri = request.url;
          if (uri.path.endsWith('/status')) {
            return _response([
              for (final id in uri.queryParametersAll['id']!)
                {..._status(StackRelationship.following), 'id': int.parse(id)},
            ]);
          }
          final created = uri.path == '/v2/my/stacks';
          if (created &&
              uri.queryParametersAll['content_rating']!.contains('safe')) {
            oldStarted.complete();
            return oldResponse.future;
          }
          if (created) {
            newStarted.complete();
            return newResponse.future;
          }
          if (!uri.path.endsWith('/saved')) return _page([]);
          if (uri.queryParameters['page'] == '2') return _page([_stack(id: 3)]);
          return http.Response(
            jsonEncode({
              'status': 200,
              'data': [_stack(id: 2)],
              'pagination': {'next': '${uri.path}?page=2'},
            }),
            200,
          );
        };
        final old = controller.refresh(access(), ['safe']);
        await oldStarted.future;
        if (replaceGrant) auth.replaceGrant(read: true, write: true);
        final latest = controller.refresh(access(), ['suggestive']);
        await newStarted.future;
        oldResponse.complete(http.Response('{}', 500));
        await old;
        expect(controller.refresh(access(), ['suggestive']), same(latest));
        newResponse.complete(_page([]));
        await latest;
        expect(
          requests.where(
            (request) =>
                request.url.queryParametersAll['content_rating']?.contains(
                  'safe',
                ) ==
                true,
          ),
          hasLength(1),
        );
        expect(controller.section(StackSection.created).error, isNull);
        await controller.loadSection(access(), StackSection.saved, [
          'suggestive',
        ], more: true);
        expect(
          controller.section(StackSection.saved).items.map((item) => item.id),
          [2, 3],
        );
        expect(controller.section(StackSection.following).items, isEmpty);
      },
    );
  }

  Future<FloatingSearchController> mountOverview(
    WidgetTester tester, {
    Size size = const Size(430, 1200),
    double scale = 1,
    TargetPlatform? platform,
    StackSummary? publicCard,
    bool settle = true,
  }) async {
    await tester.runAsync(loadStrings);
    final search = FloatingSearchController();
    addTearDown(search.dispose);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: reviewCaptureKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(
            showTooltips: true,
            palette: EirenYuPalette.dark,
          ).copyWith(platform: platform),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Column(
              children: [
                if (publicCard != null)
                  PublicStackRail(
                    reader: controller.service.publicReads,
                    items: [publicCard],
                    loading: false,
                    failed: false,
                    trustedCovers: true,
                  ),
                Expanded(
                  child: StackOverview(
                    controller: controller,
                    search: search,
                    active: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
    return search;
  }

  testWidgets(
    'Stack overview recovers Created, Saved and Following without Retry',
    (tester) async {
      final stack = _stack(owner: owner.owner.id, title: 'Recovered fixture');
      intercept = (_) async => http.Response('{"status":503}', 503);
      health.reportServerFailure(context: 'fixture', immediate: true);
      await mountOverview(tester);
      expect(controller.section(StackSection.created).error, isNotNull);
      expect(find.text('Recovered fixture'), findsNothing);
      intercept = (request) async => switch (request.url.path) {
        '/v2/my/stacks' => _page([stack]),
        '/v2/my/stacks/saved' || '/v2/my/stacks/followed' => _page([]),
        _ => null,
      };
      await tester.runAsync(() async {
        health.reportSuccess();
        await Future<void>.delayed(Duration.zero);
        await controller.overviewRefresh;
      });
      expect(controller.recoveries.value, 1);
      await tester.pumpAndSettle();
      for (final section in StackSection.values) {
        expect(
          controller.section(section).loaded,
          isTrue,
          reason:
              '${section.name}: ${controller.section(section).error}, reads: ${requests.map((request) => request.url.path).toList()}',
        );
        expect(controller.section(section).error, isNull);
        expect(
          requests.where(
            (request) => request.url.path == '/v2/my/stacks${section.path}',
          ),
          hasLength(2),
        );
      }
      expect(find.text('Recovered fixture'), findsOneWidget);
      final settled = requests.length;
      health.reportServerFailure(context: 'fixture', immediate: true);
      health.reportSuccess();
      await tester.pumpAndSettle();
      expect(requests, hasLength(settled));
    },
  );

  testWidgets(
    'Stack initial loads use one sprite and empty art follows style',
    (tester) async {
      final overviewRead = Completer<http.Response>();
      final detailRead = Completer<http.Response>();
      final stack = _stack(
        title: 'Empty draft',
        count: 0,
        visibility: 'draft',
        owner: owner.owner.id,
      );
      intercept = (request) async => switch (request.url.path) {
        '/v2/my/stacks' => overviewRead.future,
        '/v2/my/stacks/saved' || '/v2/my/stacks/followed' => _page([]),
        '/v2/my/stacks/1' || '/v2/stacks/1' => detailRead.future,
        _ => null,
      };
      await mountOverview(tester, size: const Size(390, 844), settle: false);
      await tester.pump(const Duration(milliseconds: 220));
      await tester.runAsync(
        () async => precacheImage(
          const ExactAssetImage(
            'assets/branding/eirenyu/runtime/eren_refresh.webp',
          ),
          tester.element(find.byType(StackOverview)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 140));
      expect(find.text('Stacking things up…'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await captureReviewWidget(tester, 'stack-overview-eren');
      overviewRead.complete(_page([stack]));
      await tester.pumpAndSettle();
      final empty = find.byType(StackCardPresentation);
      expect(empty, findsOneWidget);
      expect(
        find.descendant(of: empty, matching: find.byIcon(Icons.photo_outlined)),
        findsNothing,
      );
      await captureReviewWidget(tester, 'stack-empty-fanned');
      final before = requests.length;
      await SettingsManager().setDiscoveryStackStyle(
        DiscoveryStackStyle.classic,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<StackCardPresentation>(empty).style,
        DiscoveryStackStyle.classic,
      );
      expect(requests, hasLength(before));
      await captureReviewWidget(tester, 'stack-empty-classic');
      await tester.ensureVisible(find.text('Empty draft'));
      await tester.tap(find.text('Empty draft'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 360));
      expect(find.text('Unstacking the good stuff…'), findsOneWidget);
      await captureReviewWidget(tester, 'stack-detail-eren');
      detailRead.complete(http.Response('{}', 404));
      await tester.pumpAndSettle();
      expect(find.text('Unstacking the good stuff…'), findsNothing);
    },
  );

  testWidgets(
    'Stack style updates mounted Library and public rails without reloading',
    (tester) async {
      getIt.registerSingleton<StackController>(controller);
      addTearDown(() => getIt.unregister<StackController>());
      serverState = StackRelationship.saved;
      final urls = [
        for (var index = 0; index < 4; index++)
          'https://covers.example.test/decades-$index.jpg',
      ];
      await fixturePortraitArtwork(tester, urls, [54, 101]);
      final stack = _stack(title: 'Manga decades')
        ..['covers'] = [
          for (final (index, url) in urls.indexed)
            {
              'series_id': index + 1,
              'cover': {'x250': url},
            },
        ];
      intercept = (request) async => switch (request.url.path) {
        '/v2/my/stacks/saved' => _page([stack]),
        '/v2/my/stacks' || '/v2/my/stacks/followed' => _page([]),
        '/v2/stacks/1' => _response(_publicDetail()),
        _ => null,
      };
      await mountOverview(
        tester,
        size: const Size(430, 900),
        publicCard: StackSummary.fromJson(stack),
      );
      final overview = find.byType(StackOverview);
      Finder cardIn(Finder parent) => find.descendant(
        of: parent,
        matching: find.byType(StackCardPresentation),
      );
      final library = cardIn(overview);
      final discovery = cardIn(find.byType(PublicStackRail));
      expect(
        tester.widget<StackCardPresentation>(library).style,
        DiscoveryStackStyle.fanned,
      );
      expect(
        tester.widget<StackCardPresentation>(discovery).style,
        DiscoveryStackStyle.fanned,
      );
      expect(
        tester.widget<StackCardPresentation>(library).metadata,
        contains('in Library'),
      );
      expect(
        tester.widget<StackCardPresentation>(discovery).metadata,
        isNot(contains('in Library')),
      );
      final height = tester.getSize(library).height;
      final before = requests.length;
      await SettingsManager().setDiscoveryStackStyle(
        DiscoveryStackStyle.classic,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<StackCardPresentation>(library).style,
        DiscoveryStackStyle.classic,
      );
      expect(
        tester.widget<StackCardPresentation>(discovery).style,
        DiscoveryStackStyle.classic,
      );
      expect(tester.getSize(library).width, 252);
      expect(tester.getSize(library).width, tester.getSize(discovery).width);
      List<Size> coversIn(Finder card) => find
          .descendant(of: card, matching: find.byType(MbCover))
          .evaluate()
          .map((element) => (element.findRenderObject()! as RenderBox).size)
          .toList();
      expect(coversIn(library), List.filled(4, const Size(54, 81)));
      expect(coversIn(discovery), coversIn(library));
      // The authorized Library metadata may occupy one extra line in the
      // test font, while both cards keep the same artwork and padding.
      expect(
        (tester.getSize(library).height - tester.getSize(discovery).height)
            .abs(),
        lessThanOrEqualTo(17),
      );
      expect(tester.getSize(library).height, lessThan(height));
      expect(requests, hasLength(before));
      await captureReviewWidget(tester, 'stack-classic-matched-rails');
    },
  );

  for (final permissionCycle in [false, true]) {
    testWidgets(
      'delayed coverage cannot override newer Library state (permission cycle: $permissionCycle)',
      (tester) async {
        auth.libraryAccess = true;
        serverState = StackRelationship.saved;
        final held = Completer<http.Response>();
        var reads = 0;
        final detail = _publicDetail(description: '');
        final library = LibraryService(
          auth: auth,
          database: database,
          rateLimitCoordinator: RateLimitCoordinator(),
          httpClient: MockClient((request) async {
            expectSync(request.method, 'GET');
            return ++reads == 1
                ? held.future
                : _response(
                    permissionCycle
                        ? [
                            {
                              'id': 109,
                              'series_id': 9,
                              'user_id': 'reader',
                              'state': 'paused',
                            },
                          ]
                        : [],
                  );
          }),
        );
        await tester.runAsync(
          () => database.ownedLibraryDao.finishFullImport(
            owner,
            completeSeriesIds: {},
            watermark: null,
          ),
        );
        getIt.registerSingleton<LibraryService>(library);
        addTearDown(() => getIt.unregister<LibraryService>());
        intercept = (request) async => switch (request.url.path) {
          '/v2/my/stacks/saved' => _page([_stack()]),
          '/v2/my/stacks' || '/v2/my/stacks/followed' => _page([]),
          '/v2/stacks/1' => _response(detail),
          _ => null,
        };
        await mountOverview(tester);
        try {
          await tester.tap(find.text('Manga from the 1970s'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(reads, 1);
          await tester.pump(const Duration(milliseconds: 475));
          final sort = find.byTooltip('Sort Stack series');
          expect(sort, findsNothing);
          expect(
            find.byKey(const ValueKey('stack-detail-eren')),
            findsOneWidget,
          );
          expect(find.text('Library verification is pending.'), findsNothing);
          expect(
            find.textContaining(RegExp(r'^· \d+ in Library$')),
            findsNothing,
          );
          if (permissionCycle) {
            auth.setLibraryPermissions(read: false, write: false);
            auth.setLibraryPermissions(read: true, write: true);
            await tester.pump(const Duration(milliseconds: 400));
            await tester.pump();
            expect(reads, 2);
            expect(find.text('Paused 1'), findsOneWidget);
          } else {
            // Flush the initialized empty watch before performing the tracking edit.
            for (var i = 0; i < 5; i++) {
              await tester.pump();
              await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            }
            await tester.runAsync(
              () => database.ownedLibraryDao.upsertEntries(owner, [
                LibraryEntry(
                  id: '109',
                  state: 'paused',
                  series: Series.fromJson({
                    'id': 9,
                    'title': 'Stack member',
                    'state': 'active',
                    'content_rating': 'safe',
                  }),
                ),
              ]),
            );
            for (var i = 0; i < 5; i++) {
              await tester.pump();
              await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            }
            await tester.pump(const Duration(milliseconds: 450));
            await tester.pump();
            expect(find.text('Paused 1'), findsNothing);
          }
          held.complete(_response([]));
          await tester.pumpAndSettle();
          await tester.pumpAndSettle();
          expect(find.text('Paused 1'), findsOneWidget);
          expect(find.text('Not in Library 1'), findsNothing);
          expect(find.textContaining('1 in Library'), findsOneWidget);
          expect(sort, findsOneWidget);
          expect(reads, permissionCycle ? 2 : 1);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
    );
  }

  for (final failure in [false, true]) {
    testWidgets(
      'non-owner detail sorts and selects only verified untracked rows (batch fails: $failure)',
      (tester) async {
        auth.libraryAccess = true;
        auth.write = false;
        serverState = StackRelationship.saved;
        var denyStack = false;
        final libraryReads = <Uri>[];
        final detail = _publicDetail(description: '');
        detail['entry_count'] = 4;
        detail['canonical_url'] = 'https://mangabaka.org/stacks/1-fixture';
        final entries = detail['entries'] as List<StackJson>;
        (entries.first['series'] as Map)['rating'] = 65;
        entries.addAll([
          {
            'kind': 'series',
            'rank': 2,
            'note': null,
            'series': {
              'id': 10,
              'title': 'Eligible title',
              'state': 'active',
              'content_rating': 'safe',
              'rating': 91,
            },
          },
          {
            'kind': 'series',
            'rank': 3,
            'note': null,
            'series': {
              'id': 11,
              'title': 'Restricted title',
              'state': 'active',
              'content_rating': 'pornographic',
              'rating': 100,
            },
          },
          {'kind': 'deleted', 'rank': 4},
        ]);
        final library = LibraryService(
          auth: auth,
          database: database,
          rateLimitCoordinator: RateLimitCoordinator(),
          httpClient: MockClient((request) async {
            libraryReads.add(request.url);
            expect(request.method, 'GET');
            if (request.url.path.endsWith('/batch')) {
              expect(request.url.queryParametersAll['series_id'], ['9', '10']);
              return failure
                  ? http.Response('{}', 500)
                  : _response([
                      {
                        'id': 109,
                        'series_id': 9,
                        'user_id': 'reader',
                        'state': 'paused',
                        'progress_chapter': 3,
                        'Entries': [],
                      },
                    ]);
            }
            return _response([]);
          }),
        );
        getIt.registerSingleton<LibraryService>(library);
        addTearDown(() => getIt.unregister<LibraryService>());
        intercept = (request) async => switch (request.url.path) {
          '/v2/my/stacks/saved' => _page([_stack()]),
          '/v2/my/stacks' || '/v2/my/stacks/followed' => _page([]),
          '/v2/stacks/1' =>
            denyStack
                ? http.Response('{"status":404,"message":"Unavailable"}', 404)
                : _response(detail),
          _ => null,
        };
        getIt.registerSingleton<ProfileAuthService>(auth);
        addTearDown(() => getIt.unregister<ProfileAuthService>());
        await mountOverview(tester);
        await tester.tap(find.text('Manga from the 1970s'));
        await tester.pumpAndSettle();
        try {
          expect(tester.takeException(), isNull);
          expect(find.text('Restricted title'), findsNothing);
          expect(find.text('Select'), findsNothing);
          expect(
            libraryReads.where((uri) => uri.path.endsWith('/batch')),
            hasLength(1),
          );
          final add = find.widgetWithText(FilledButton, 'Add to Library');
          if (failure) {
            expect(find.text('Stack member'), findsNothing);
            expect(find.text('Not in Library 1'), findsNothing);
            expect(add, findsNothing);
            expect(find.text('Retry'), findsOneWidget);
            return;
          }
          expect(find.text('Stack member'), findsOneWidget);
          expect(find.text('Eligible title'), findsOneWidget);
          await SettingsManager().setShowLibraryProgress(true);
          await tester.pumpAndSettle();
          final badge = find.text('Ch. 3');
          await tester.ensureVisible(badge);
          await tester.tap(badge);
          await tester.pumpAndSettle();
          expect(find.byType(ProgressUpdateDialog), findsOneWidget);
          expect(
            tester
                .widget<GuardedDraggableSheet>(
                  find.byType(GuardedDraggableSheet),
                )
                .fitContent,
            isTrue,
          );
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(find.text('Not in Library 1'), findsOneWidget);
          final sort = find.byTooltip('Sort Stack series');
          expect(
            tester.getTopRight(find.widgetWithIcon(IconButton, Icons.sort)).dx,
            430 - 16,
          );
          expect(tester.getCenter(add).dx, lessThan(tester.getCenter(sort).dx));
          await tester.tap(sort);
          await tester.pumpAndSettle();
          expect(find.text('Sort by'), findsOneWidget);
          expect(find.text('Stack order'), findsOneWidget);
          expect(find.text('Series rating'), findsOneWidget);
          final groups = find.byWidgetPredicate(
            (widget) => widget is SegmentedButton,
          );
          final defaultOrder = tester.widget<SegmentedButton>(groups.first);
          expect(defaultOrder.selected.single.toString(), endsWith('.first'));
          expect(
            defaultOrder.style!.backgroundColor!.resolve({
              WidgetState.selected,
            }),
            EirenYuPalette.dark.accent,
          );
          await tester.tap(find.text('Highest'));
          await tester.pumpAndSettle();
          expect(
            tester.getTopLeft(find.text('Eligible title')).dx,
            lessThan(tester.getTopLeft(find.text('Stack member')).dx),
          );
          expect(controller.detail(1)!.entries.map((entry) => entry.id), [
            9,
            10,
            11,
            null,
          ]);
          await tester.tap(sort);
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<SegmentedButton>(groups.last)
                .selected
                .single
                .toString(),
            endsWith('.highest'),
          );
          await tester.tapAt(const Offset(8, 90));
          await tester.pumpAndSettle();
          expect(find.text('Sort by'), findsNothing);
          final untracked = find.widgetWithText(FilterChip, 'Not in Library 1');
          await tester.ensureVisible(untracked);
          await tester.pumpAndSettle();
          await tester.tap(untracked);
          await tester.pumpAndSettle();
          expect(find.text('Stack member'), findsNothing);
          expect(find.text('#2'), findsOneWidget);
          await tester.tap(add);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Select all displayed'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Add 1 to Library'));
          await tester.pumpAndSettle();
          expect(find.text('PLAN TO READ'), findsOneWidget);
          expect(find.text('Medium'), findsOneWidget);
          expect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is TextField &&
                  (widget.controller?.text.contains(
                        'https://mangabaka.org/stacks/1-fixture',
                      ) ??
                      false),
            ),
            findsOneWidget,
          );
          final start = find.descendant(
            of: find.widgetWithText(DetailedEditorField, 'Start date'),
            matching: find.byType(TextFormField),
          );
          final finish = find.descendant(
            of: find.widgetWithText(DetailedEditorField, 'Finish date'),
            matching: find.byType(TextFormField),
          );
          await tester.enterText(start, '2025-01-03');
          await tester.enterText(finish, '2025-01-02');
          final save = find.widgetWithText(FilledButton, 'Save').last;
          await tester.ensureVisible(save);
          await tester.tap(save);
          await tester.pumpAndSettle();
          expect(
            find.text('Finish date must be on or after the start date.'),
            findsOneWidget,
          );
          denyStack = true;
          await tester.ensureVisible(finish);
          await tester.enterText(finish, '2025-01-04');
          await tester.ensureVisible(save);
          await tester.tap(save);
          await tester.pumpAndSettle();
          expect(controller.isDetailUnavailable(1), isTrue);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
    );
  }

  testWidgets(
    'Library write revocation exits add mode and pending readback supports read-only recovery',
    (tester) async {
      auth.libraryAccess = true;
      serverState = StackRelationship.saved;
      var batches = 0;
      var writes = 0;
      final library = LibraryService(
        auth: auth,
        database: database,
        rateLimitCoordinator: RateLimitCoordinator(),
        httpClient: MockClient((request) async {
          if (!request.url.path.endsWith('/batch')) return _response([]);
          if (request.method == 'POST') {
            writes++;
            expect(request.url.queryParameters['insert_only'], 'true');
            return _response([
              {'series_id': 9, 'action': 'created'},
            ]);
          }
          return switch (++batches) {
            1 => _response([]),
            2 => http.Response('{}', 500),
            _ => _response([
              {
                'id': 109,
                'series_id': 9,
                'user_id': 'reader',
                'state': 'plan_to_read',
              },
            ]),
          };
        }),
      );
      getIt.registerSingleton<LibraryService>(library);
      addTearDown(() => getIt.unregister<LibraryService>());
      intercept = (request) async => switch (request.url.path) {
        '/v2/my/stacks/saved' => _page([_stack()]),
        '/v2/my/stacks' || '/v2/my/stacks/followed' => _page([]),
        '/v2/stacks/1' => _response(_publicDetail(description: '')),
        _ => null,
      };
      await mountOverview(tester);
      try {
        await tester.tap(find.text('Manga from the 1970s'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add to Library'));
        await tester.pumpAndSettle();
        expect(find.text('Select all displayed'), findsOneWidget);
        auth.setLibraryPermissions(read: true, write: false);
        await tester.pumpAndSettle();
        expect(find.text('Select all displayed'), findsNothing);
        expect(find.text('Remove'), findsNothing);
        auth.setLibraryPermissions(read: true, write: true);
        await tester.pumpAndSettle();
        expect(find.text('Select all displayed'), findsNothing);
        await tester.tap(find.text('Add to Library'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select all displayed'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add 1 to Library'));
        await tester.pumpAndSettle();
        final save = find.widgetWithText(FilledButton, 'Save').last;
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(find.text('Library verification is pending.'), findsOneWidget);
        expect(find.text('Not in Library 1'), findsNothing);
        await tester.tap(find.widgetWithText(TextButton, 'Retry'));
        await tester.pumpAndSettle();
        expect(find.text('Plan to Read 1'), findsOneWidget);
        expect((batches, writes), (3, 1));
      } finally {
        library.cancelSync();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'compact scaled overview clears search focus and uses measured cards',
    (tester) async {
      serverState = StackRelationship.saved;
      intercept = (request) async => switch (request.url.path) {
        '/v2/my/stacks/saved' => _page([_stack()]),
        '/v2/my/stacks' || '/v2/my/stacks/followed' => _page([]),
        '/v2/stacks/1' => _response(_publicDetail()),
        _ => null,
      };
      final search = await mountOverview(
        tester,
        size: const Size(320, 740),
        scale: 2,
      );
      expect(find.byType(TextField), findsNothing);
      await captureReviewWidget(tester, 'stack-overview-search-closed');
      await tester.tap(find.byType(FloatingSearchAction));
      await tester.pumpAndSettle();
      expect(search.focus.hasFocus, isTrue);
      final row = find.byKey(const PageStorageKey('stack_section_saved'));
      final metadata = find.textContaining('5 series');
      expect(
        tester.getBottomLeft(row).dy - tester.getBottomLeft(metadata).dy,
        inInclusiveRange(3.0, 8.0),
      );
      final vertical = find
          .descendant(
            of: find.byKey(const PageStorageKey('stack_overview')),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = tester.state<ScrollableState>(vertical).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manga from the 1970s'));
      await tester.pumpAndSettle();
      expect(search.focus.hasFocus, isFalse);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.byTooltip('Focus search'));
      await tester.pumpAndSettle();
      final field = find.byType(EditableText);
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      await tester.enterText(field, 'Stack');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Clear search'), findsOneWidget);
      expect(find.byTooltip('Sort Stack series'), findsOneWidget);
      await captureReviewWidget(tester, 'stack-detail-search-filtered');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(find.byTooltip('Sort Stack series'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'owned Stack status failure offers Retry before showing detail controls',
    (tester) async {
      final pending = Completer<http.Response>();
      final summary = _stack(owner: 'reader', visibility: 'draft', count: 1);
      final detail = {
        ..._publicDetail(),
        ...summary,
        'token': 'fixture',
        'is_spoiler_locked': false,
        'min_content_rating': null,
        'entries': [
          {
            'rank': 1,
            'series_id': 9,
            'issue': null,
            'note': null,
            'series': {
              'id': 9,
              'title': 'Stack member',
              'state': 'active',
              'content_rating': 'safe',
            },
          },
        ],
      };
      var detailReads = 0;
      var statusReads = 0;
      intercept = (request) async {
        switch (request.url.path) {
          case '/v2/my/stacks':
            return _page([summary]);
          case '/v2/my/stacks/saved':
          case '/v2/my/stacks/followed':
            return _page([]);
          case '/v2/my/stacks/1':
            detailReads++;
            return _response(detail);
        }
        if (request.url.path.endsWith('/status') && detailReads > 0) {
          statusReads++;
          return statusReads == 1
              ? pending.future
              : _response([_status(StackRelationship.none)]);
        }
        return null;
      };
      await mountOverview(tester);
      await tester.tap(find.text('Manga from the 1970s'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      final sort = find.byTooltip(
        LocalizationService().translate('stack_sort'),
      );
      final retry = find.widgetWithText(
        TextButton,
        LocalizationService().translate('retry'),
      );
      final edit = find.byTooltip(
        LocalizationService().translate('stack_edit'),
      );
      expect(statusReads, 1);
      expect(edit, findsNothing);
      expect(retry, findsNothing);
      expect(sort, findsNothing);

      pending.complete(http.Response('{}', 500));
      await tester.pumpAndSettle();
      expect(retry, findsOneWidget);
      expect(edit, findsNothing);
      expect(sort, findsNothing);

      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(statusReads, 2);
      expect(detailReads, 2);
      expect(retry, findsNothing);
      expect(edit, findsOneWidget);
      expect(sort, findsOneWidget);
      expect(requests.where((request) => request.method != 'GET'), isEmpty);
    },
  );

  testWidgets(
    'large editor aligns its fields and debounces search with posters',
    (tester) async {
      final catalogue = _Catalogue();
      getIt.registerSingleton<SeriesSearchService>(catalogue);
      addTearDown(() => getIt.unregister<SeriesSearchService>());
      final ownerDetail = {
        ..._stack(owner: 'reader', visibility: 'draft', count: 1),
        'description': null,
        'is_comments_enabled': true,
        'token': 'fixture',
        'is_spoiler_locked': false,
        'min_content_rating': null,
        'entries': [
          {
            'rank': 1,
            'series_id': 9,
            'issue': null,
            'note': null,
            'series': {
              'id': 9,
              'state': 'active',
              'content_rating': 'safe',
              'title': 'Stack member',
              'cover': {
                'x250': 'assets/branding/eirenyu/runtime/symbol_512.png',
              },
            },
          },
        ],
      };
      intercept = (request) async => switch (request.url.path) {
        '/v2/my/stacks' => _page([
          _stack(owner: 'reader', visibility: 'draft', count: 1),
        ]),
        '/v2/my/stacks/saved' || '/v2/my/stacks/followed' => _page([]),
        '/v2/my/stacks/1' => _response(ownerDetail),
        _ => null,
      };
      await mountOverview(tester, size: const Size(820, 1150));
      await tester.tap(find.text('Manga from the 1970s'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add series'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField).first;
      final heading = find.text('Edit stack').last;
      expect(tester.getTopLeft(field).dx, tester.getTopLeft(heading).dx);
      await tester.enterText(field, 'c');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(field, 'catalogue');
      await tester.pump(const Duration(milliseconds: 360));
      await tester.pumpAndSettle();
      expect(catalogue.queries, ['catalogue']);
      final result = find.widgetWithText(ListTile, 'Catalogue match');
      expect(
        find.descendant(of: result, matching: find.byType(MbCover)),
        findsOneWidget,
      );
      final previouslyAdded = find.widgetWithText(ListTile, 'Stack member');
      expect(
        find.descendant(of: previouslyAdded, matching: find.byType(MbCover)),
        findsWidgets,
      );
      await captureReviewWidget(tester, 'stack-editor-clear');
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
      expect(find.text('Stack member'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'trailing sort opens a bounded scrollable menu at large text sizes',
    (tester) async {
      serverState = StackRelationship.saved;
      intercept = (request) async => switch (request.url.path) {
        '/v2/my/stacks/saved' => _page([_stack()]),
        '/v2/my/stacks' || '/v2/my/stacks/followed' => _page([]),
        '/v2/stacks/1' => _response(_publicDetail(description: '')),
        _ => null,
      };
      await mountOverview(tester, size: const Size(320, 650), scale: 2);
      final overviewTitle = find.text('Manga from the 1970s');
      final vertical = find
          .descendant(
            of: find.byKey(const PageStorageKey('stack_overview')),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = tester.state<ScrollableState>(vertical).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.tap(overviewTitle);
      await tester.pumpAndSettle();
      final sort = find.byTooltip('Sort Stack series');
      await tester.ensureVisible(sort);
      final icon = find.widgetWithIcon(IconButton, Icons.sort);
      expect(tester.getTopRight(icon).dx, 304);
      tester.widget<IconButton>(icon).focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final title = find.text('Sort by');
      expect(title, findsOneWidget);
      final groups = find.byWidgetPredicate(
        (widget) => widget is SegmentedButton,
      );
      expect(
        tester.widget<SegmentedButton>(groups.first).direction,
        Axis.vertical,
      );
      final status = find.widgetWithText(MenuItemButton, 'My Status');
      await tester.ensureVisible(status);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(status).overlaps(const Rect.fromLTWH(0, 0, 320, 650)),
        isTrue,
      );
      await tester.tap(status);
      await tester.pumpAndSettle();
      expect(title, findsNothing);
      await tester.tap(sort);
      await tester.pumpAndSettle();
      await tester.ensureVisible(status);
      final selected = tester.widget<MenuItemButton>(status);
      final colors = tester.element(status).colors;
      expect(selected.style?.shape?.resolve({}), isA<StadiumBorder>());
      expect(selected.style?.backgroundColor?.resolve({}), colors.accent);
      expect(selected.style?.foregroundColor?.resolve({}), colors.onAccent);
      expect(selected.trailingIcon, isA<Icon>());
      expect(controller.detail(1)!.entries.single.rank, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final outcome in ['save', 'discard', 'grant']) {
    testWidgets('iOS handles reorder the editor draft ($outcome)', (
      tester,
    ) async {
      final count = outcome == 'save' ? 24 : 4;
      final summary = _stack(
        owner: 'reader',
        visibility: 'draft',
        count: count,
      );
      final entries = <StackJson>[
        for (var id = 1; id <= count; id++)
          {
            'rank': id,
            'series_id': id,
            'issue': null,
            'note': 'Note for $id',
            'series': {
              'id': id,
              'state': 'active',
              'content_rating': 'safe',
              'title': 'Entry title $id',
            },
          },
      ];
      final detail = {
        ...summary,
        'description': null,
        'is_comments_enabled': true,
        'token': 'original-revision',
        'is_spoiler_locked': false,
        'min_content_rating': null,
        'entries': entries,
      };
      List<dynamic>? submitted;
      intercept = (request) async {
        if (request.url.path == '/v2/my/stacks/1' && request.method == 'PUT') {
          final payload = jsonDecode(request.body) as StackJson;
          expectSync(payload['token'], 'original-revision');
          submitted = payload['entries'] as List;
          return _response({
            ...detail,
            'token': 'saved-revision',
            'entries': [
              for (final (index, item) in submitted!.indexed)
                {...entries[(item['series_id'] as int) - 1], 'rank': index + 1},
            ],
          });
        }
        return switch (request.url.path) {
          '/v2/my/stacks' => _page([summary]),
          '/v2/my/stacks/saved' || '/v2/my/stacks/followed' => _page([]),
          '/v2/my/stacks/1' => _response(detail),
          _ => null,
        };
      };
      await mountOverview(
        tester,
        size: const Size(390, 760),
        platform: TargetPlatform.iOS,
      );
      await tester.tap(find.text('Manga from the 1970s'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit stack'));
      await tester.pumpAndSettle();

      final editor = find.byType(ReorderableListView);
      final scrollable = find
          .descendant(of: editor, matching: find.byType(Scrollable))
          .first;
      final first = find.byKey(const ValueKey('stack_drag_1'));
      await tester.scrollUntilVisible(first, 230, scrollable: scrollable);
      await tester.ensureVisible(first);
      await tester.pumpAndSettle();
      expect(tester.getSize(first), const Size(48, 48));
      final position = tester.state<ScrollableState>(scrollable).position;
      final initialOffset = position.pixels;
      final gesture = await tester.startGesture(tester.getCenter(first));
      await tester.pump();
      await gesture.moveBy(const Offset(0, 28));
      await tester.pump(const Duration(milliseconds: 100));
      if (outcome == 'grant') {
        auth.replaceGrant(read: false, write: false);
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(first, findsNothing);
        expect(
          find.text(
            'Stack permissions changed. Close this window and try again.',
          ),
          findsOneWidget,
        );
        expect(requests.where((request) => request.method == 'PUT'), isEmpty);
        return;
      }
      final edge = tester.getBottomLeft(scrollable).dy - 12;
      await gesture.moveTo(
        Offset(tester.getCenter(find.byType(GuardedDraggableSheet)).dx, edge),
      );
      for (var step = 0; step < 24; step++) {
        await tester.pump(const Duration(milliseconds: 80));
      }
      if (outcome == 'save') {
        expect(position.pixels, greaterThan(initialOffset + 180));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(requests.where((request) => request.method == 'PUT'), isEmpty);
      expect(find.byType(ReorderableListView), findsOneWidget);
      if (outcome == 'discard') {
        final originalSecond = find.widgetWithText(ListTile, 'Entry title 2');
        await tester.scrollUntilVisible(
          originalSecond,
          -130,
          scrollable: scrollable,
        );
        expect(
          find.descendant(of: originalSecond, matching: find.text('#1')),
          findsOneWidget,
        );
        final handle = find.byKey(const ValueKey('editor_sheet_drag_handle'));
        await tester.drag(handle, const Offset(0, 400));
        await tester.pumpAndSettle();
        expect(find.text('Discard changes?'), findsOneWidget);
        await tester.tap(find.text('Discard'));
        await tester.pumpAndSettle();
        expect(controller.detail(1)!.entries.first.id, 1);
        expect(submitted, isNull);
      } else {
        final save = find.widgetWithText(FilledButton, 'Save');
        await tester.scrollUntilVisible(save, 280, scrollable: scrollable);
        await tester.ensureVisible(save);
        await tester.pumpAndSettle();
        await tester.tap(save);
        await tester.pumpAndSettle();
        final order = submitted!
            .map((entry) => entry['series_id'] as int)
            .toList();
        expect(order.first, 2);
        expect(order.indexOf(1), greaterThan(4));
        expect(
          submitted,
          containsAll([
            for (final id in order) {'series_id': id, 'note': 'Note for $id'},
          ]),
        );
        expect(controller.detail(1)!.revision, 'saved-revision');
        expect(
          requests.where((request) => request.method == 'PUT'),
          hasLength(1),
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final outcome in [
    'denial',
    'replacement',
    'rating',
    'spoiler',
    'transient',
  ]) {
    testWidgets(
      'open public note revalidates after a held refresh ($outcome)',
      (tester) async {
        await tester.runAsync(loadStrings);
        auth.switchTo(null);
        tester.view.physicalSize = const Size(430, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        late Completer<http.Response> held;
        late Completer<void> started;
        var detailReads = 0;
        intercept = (request) async {
          if (request.url.path.endsWith('/search')) {
            return publicPage(request, [_stack(count: 1)]);
          }
          if (request.url.path == '/v2/stacks/1') {
            if (detailReads++ == 0) return _response(_publicDetail());
            started.complete();
            return held.future;
          }
          throw StateError('Unexpected visitor request');
        };
        await tester.pumpWidget(directory());
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manga from the 1970s'));
        await tester.pumpAndSettle();
        final refresh = tester.widget<MbPullToRefresh>(
          find.byType(MbPullToRefresh),
        );
        expect(find.widgetWithText(TextButton, 'Entry note'), findsOneWidget);
        late Future<void> refreshDone;
        await tester.runAsync(() async {
          held = Completer<http.Response>();
          started = Completer<void>();
          refreshDone = refresh.onRefresh();
          await started.future.timeout(const Duration(seconds: 3));
        });
        await tester.pump();
        expect(detailReads, 2);
        await tester.tap(find.widgetWithText(TextButton, 'Entry note'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        Finder note(String text) => find.descendant(
          of: dialog,
          matching: find.text(text, findRichText: true),
        );
        expect(note('A private note'), findsOneWidget);

        final detail = _publicDetail();
        final entry = (detail['entries'] as List<StackJson>).single;
        entry['note'] = 'Replacement note';
        if (outcome == 'rating') {
          (entry['series'] as StackJson)['content_rating'] = 'pornographic';
        }
        if (outcome == 'spoiler') detail['is_spoiler'] = true;
        final response = switch (outcome) {
          'denial' => http.Response(
            '{"status":404,"message":"Unavailable"}',
            404,
          ),
          'transient' => http.Response(
            '{"status":500,"message":"Temporary error"}',
            500,
          ),
          _ => _response(detail),
        };
        await tester.runAsync(() async {
          held.complete(response);
          await refreshDone;
        });
        await tester.pump();
        expect(dialog, findsOneWidget);
        expect(
          note('A private note'),
          outcome == 'transient' ? findsOneWidget : findsNothing,
        );
        expect(
          note('Replacement note'),
          outcome == 'replacement' ? findsOneWidget : findsNothing,
        );
        if (outcome != 'transient' && outcome != 'replacement') {
          expect(note('This stack is unavailable.'), findsOneWidget);
        }
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final invalidation in ['denied', 'grant replaced', 'signed out']) {
    testWidgets(
      'open entry note hides content when access changes ($invalidation)',
      (tester) async {
        await tester.runAsync(loadStrings);
        final search = FloatingSearchController();
        addTearDown(search.dispose);
        serverState = StackRelationship.saved;
        intercept = (request) async => switch (request.url.path) {
          '/v2/my/stacks/saved' => _page([_stack()]),
          '/v2/my/stacks' || '/v2/my/stacks/followed' => _page([]),
          '/v2/stacks/1' => _response(_publicDetail()),
          _ => null,
        };
        tester.view.physicalSize = const Size(430, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(
              showTooltips: true,
              palette: EirenYuPalette.dark,
            ),
            home: Scaffold(
              body: StackOverview(
                controller: controller,
                search: search,
                active: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manga from the 1970s'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Entry note'));
        await tester.pumpAndSettle();
        expect(find.text('A private note', findRichText: true), findsOneWidget);
        final oldAccess = access();
        switch (invalidation) {
          case 'denied':
            intercept = (_) async =>
                http.Response('{"status":404,"message":"Unavailable"}', 404);
            final denial = await tester.runAsync(() async {
              try {
                await controller.readDetail(oldAccess, 1, owned: false);
              } on StackFailure catch (error) {
                return error;
              }
              return null;
            });
            expect(denial?.code, 'stack_unavailable');
            expect(denial?.verifiedDetailDenial, isTrue);
            expect(controller.detail(1), isNull);
            expect(controller.isDetailUnavailable(1), isTrue);
          case 'grant replaced':
            auth.replaceGrant(read: false, write: false);
            auth.replaceGrant(read: true, write: true);
          case 'signed out':
            auth.switchTo(null);
        }
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text('A private note', findRichText: true), findsNothing);
        if (invalidation == 'denied') {
          expect(controller.detail(1), isNull);
          expect(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('This stack is unavailable.'),
            ),
            findsOneWidget,
          );
        } else {
          expect(controller.liveAccess(oldAccess), isFalse);
          expect(
            find.text(
              invalidation == 'grant replaced'
                  ? 'Stack permissions changed. Close this window and try again.'
                  : 'Your MangaBaka account changed. Close this screen and try again.',
              skipOffstage: true,
            ),
            findsWidgets,
          );
        }
      },
    );
  }

  testWidgets('public relationship icons animate before transport confirms', (
    tester,
  ) async {
    await tester.runAsync(loadStrings);
    tester.view.physicalSize = const Size(390, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pending = Completer<http.Response>();
    final pendingVote = Completer<http.Response>();
    intercept = (request) async {
      final path = request.url.path;
      if (path.endsWith('/search')) return publicPage(request, [_stack()]);
      if (path == '/v2/stacks/1') {
        return _response(_publicDetail(description: 'Public description'));
      }
      if (path.endsWith('/followed/1') && request.method == 'PUT') {
        return pending.future;
      }
      if (path.endsWith('/followed/1') && request.method == 'DELETE') {
        serverState = StackRelationship.saved;
        return _response(_status(serverState));
      }
      if (path.endsWith('/votes/1') && request.method == 'PUT') {
        return pendingVote.future;
      }
      return null;
    };
    await tester.pumpWidget(directory(palette: EirenYuPalette.dark));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manga from the 1970s'));
    await tester.pumpAndSettle();
    final follow = find.byTooltip('Follow and save');
    expect(follow, findsOneWidget);
    expect(find.byKey(const ValueKey('stack-vote-arrow')), findsOneWidget);
    await captureReviewWidget(tester, 's71-stack-relationship-inactive');
    await tester.tap(follow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(find.text('Following'), findsNothing);
    expect(find.byTooltip('Unfollow'), findsOneWidget);
    expect(find.byTooltip('Unsave and unfollow'), findsOneWidget);
    expect(controller.viewer(1)?.relationship, StackRelationship.none);
    await captureReviewWidget(tester, 's72-stack-follow-pending-75ms');
    final mutations = requests.where((request) => request.method == 'PUT');
    expect(mutations, hasLength(1));
    serverState = StackRelationship.following;
    pending.complete(_response(_status(serverState)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(find.text('Following'), findsOneWidget);
    await captureReviewWidget(tester, 's72-stack-follow-confirmed');
    await tester.tap(find.byTooltip('Unfollow'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));
    expect(find.text('Unfollowed'), findsOneWidget);
    expect(find.text('Following'), findsNothing);
    await captureReviewWidget(tester, 's71-stack-bell-unfill');
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
    expect(find.text('Unfollowed'), findsNothing);
    expect(controller.viewer(1)?.relationship, StackRelationship.saved);
    await tester.tap(find.byTooltip('Vote · 0 votes'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.viewer(1)?.voted, isFalse);
    expect(find.byTooltip('Remove vote · 1 vote'), findsOneWidget);
    await captureReviewWidget(tester, 's72-stack-vote-pending-100ms');
    pendingVote.complete(
      _response({..._status(serverState), 'has_voted': true, 'vote_count': 1}),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove vote · 1 vote'), findsOneWidget);
    expect(controller.viewer(1)?.voted, isTrue);
    await captureReviewWidget(tester, 's72-stack-vote-confirmed');
  });

  testWidgets('R1 coupled Unsave clears the visible Following confirmation', (
    tester,
  ) async {
    await tester.runAsync(loadStrings);
    final deletion = Completer<http.Response>();
    var fail = false;
    intercept = (request) async {
      final path = request.url.path;
      if (path.endsWith('/search')) return publicPage(request, [_stack()]);
      if (path == '/v2/stacks/1') return _response(_publicDetail());
      if (path.endsWith('/saved/1') && request.method == 'DELETE') {
        return fail ? http.Response('{}', 403) : deletion.future;
      }
      return null;
    };
    await tester.pumpWidget(directory(palette: EirenYuPalette.light));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manga from the 1970s'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Follow and save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.text('Following'), findsOneWidget);
    await captureReviewWidget(tester, 's71-r1-follow-confirmed');

    Future<void> unsave() async {
      final trigger = find.byTooltip('Unsave and unfollow');
      await tester.ensureVisible(trigger);
      await tester.tap(trigger);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 310));
      await tester.tap(find.widgetWithText(TextButton, 'Unsave and unfollow'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
    }

    await unsave();
    expect(find.text('Following'), findsNothing);
    expect(find.byTooltip('Follow and save'), findsOneWidget);
    await captureReviewWidget(tester, 's72-coupled-unsave-pending');
    serverState = StackRelationship.none;
    deletion.complete(_response(_status(serverState)));
    await tester.pump();
    expect(controller.viewer(1)?.relationship, StackRelationship.none);
    expect(find.text('Following'), findsNothing);
    await captureReviewWidget(tester, 's71-r1-coupled-unsave-cleared');

    await tester.tap(find.byTooltip('Follow and save'));
    await tester.pumpAndSettle();
    fail = true;
    await unsave();
    expect(controller.viewer(1)?.followed, isTrue);
    expect(find.text('Unfollowed'), findsNothing);
    expect(find.byTooltip('Unsave and unfollow'), findsOneWidget);
    await captureReviewWidget(tester, 's72-coupled-unsave-rollback');
    auth.replaceGrant(read: false, write: false);
    await tester.pump();
    expect(find.text('Following'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('all sections search, and coupled unsave asks before writing', (
    tester,
  ) async {
    await tester.runAsync(loadStrings);
    final search = FloatingSearchController();
    addTearDown(search.dispose);
    serverState = StackRelationship.following;
    final created = _stack(id: 2, title: 'Reading room', owner: 'reader');
    final followed = _stack(count: 0);
    http.Response page(List<StackJson> data) => http.Response(
      jsonEncode({
        'status': 200,
        'data': data,
        'pagination': {'next': null},
      }),
      200,
    );
    intercept = (request) async {
      return switch (request.url.path) {
        '/v2/my/stacks' => page([created]),
        '/v2/my/stacks/saved' || '/v2/my/stacks/followed' => page([followed]),
        '/v2/my/stacks/status' => _response([
          for (final id in request.url.queryParametersAll['id']!)
            if (id == '1')
              {..._status(serverState), 'vote_count': 12}
            else
              {..._status(StackRelationship.none), 'id': 2},
        ]),
        '/v2/stacks/1' => _response({
          ...followed,
          'description': null,
          'is_comments_enabled': true,
          'entries': [],
        }),
        _ => null,
      };
    };
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(showTooltips: true, palette: EirenYuPalette.dark),
        home: Scaffold(
          body: StackOverview(
            controller: controller,
            search: search,
            active: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final headings = ['Created', 'Saved', 'Following'];
    final positions = [
      for (final label in headings) tester.getCenter(find.text(label)).dy,
    ];
    expect(positions, orderedEquals(positions.toList()..sort()));
    expect(find.byTooltip('Create stack'), findsOneWidget);
    search.query.text = '1970s';
    await tester.pumpAndSettle();
    expect(find.text('Reading room'), findsNothing);
    expect(find.text('Manga from the 1970s'), findsNWidgets(2));
    await tester.tap(find.text('Manga from the 1970s').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Unfollow'), findsOneWidget);
    expect(find.text('Following'), findsNothing);
    expect(find.text('Saved'), findsNothing);
    expect(find.byKey(const ValueKey('stack-vote-arrow')), findsOneWidget);
    expect(find.byIcon(Icons.bookmark_rounded), findsOneWidget);
    expect(find.byIcon(Icons.notifications_rounded), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.byTooltip('Vote · 12 votes'), findsOneWidget);
    expect(find.textContaining('12 votes'), findsOneWidget);
    expect(find.byTooltip('Edit stack'), findsNothing);
    await tester.tap(find.byTooltip('Unsave and unfollow'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.textContaining('removed from both Saved and Following'),
      findsOneWidget,
    );
    expect(requests.where((request) => request.method != 'GET'), isEmpty);
    await tester.tap(find.widgetWithText(TextButton, 'Unsave and unfollow'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Save'), findsOneWidget);
    expect(find.text('Follow'), findsNothing);
    expect(find.byTooltip('Follow and save'), findsOneWidget);
    expect(
      requests.where((request) => request.method == 'DELETE'),
      hasLength(1),
    );
    expect(controller.viewer(1)?.relationship, StackRelationship.none);
    expect(controller.section(StackSection.saved).items, isEmpty);
    expect(controller.section(StackSection.following).items, isEmpty);
  });

  testWidgets('draft form fits content and guards a dirty downward dismissal', (
    tester,
  ) async {
    await tester.runAsync(loadStrings);
    final search = FloatingSearchController();
    addTearDown(search.dispose);
    intercept = (request) async => http.Response(
      jsonEncode({
        'status': 200,
        'data': [],
        'pagination': {'next': null},
      }),
      200,
    );
    tester.view.physicalSize = const Size(375, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(
          showTooltips: true,
          palette: EirenYuPalette.light,
        ),
        home: Scaffold(
          body: StackOverview(
            controller: controller,
            search: search,
            active: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Create stack'));
    await tester.pumpAndSettle();
    final sheet = find.byType(GuardedDraggableSheet);
    expect(tester.getSize(sheet).height, lessThan(370));
    await tester.enterText(find.byType(TextField), 'Draft one');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('editor_sheet_drag_handle')),
      const Offset(0, 130),
    );
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    expect(requests.where((request) => request.method == 'POST'), isEmpty);
  });
}
