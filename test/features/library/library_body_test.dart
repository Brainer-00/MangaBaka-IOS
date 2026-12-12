import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/cupertino.dart' show CupertinoContextMenuAction;
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/widgets/app_keyboard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/widgets/results/browse_results_list.dart';
import 'package:mangabaka_app/features/home/widgets/home_rail.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/models/library_sync_status.dart';
import 'package:mangabaka_app/features/library/screens/library_screen.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/library/widgets/library_grid_list.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/profile/widgets/login/mb_login_prompt.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';
import 'package:mangabaka_app/features/series/widgets/entry_progress_overlay.dart';
import 'package:mangabaka_app/features/series/widgets/entry_list_item.dart';
import 'package:mangabaka_app/features/series/widgets/series_cover_actions.dart';
import 'package:mangabaka_app/features/series/widgets/progress_update_dialog.dart';
import 'package:mangabaka_app/features/series/services/metadata_service.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';
import 'package:mangabaka_app/features/stacks/stack_controller.dart';
import 'package:mangabaka_app/features/stacks/stack_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mangabaka_app/shared/widgets/floating_search_action.dart';
import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';

import '../../support/review_capture.dart';

class _Auth extends ChangeNotifier implements ProfileAuthService {
  @override
  LibraryCacheLease? libraryLease;

  @override
  bool get isLoggedIn => libraryLease != null;

  @override
  bool get canReadLibrary => isLoggedIn && readable;

  bool readable = true;

  @override
  bool get canWriteLibrary => canReadLibrary;

  @override
  int libraryAuthorizationGeneration = 0;

  @override
  int sessionGeneration = 0;

  void setRead(bool value) {
    readable = value;
    libraryAuthorizationGeneration++;
    notifyListeners();
  }

  @override
  bool get canReadStacks => false;

  @override
  bool get canWriteStacks => false;

  @override
  int get stackAuthorizationGeneration => 0;

  @override
  Future<String> getValidAccessToken() async => 'fixture-token';

  void changeAccount(LibraryCacheLease lease) {
    libraryLease = lease;
    sessionGeneration++;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Library extends Fake implements LibraryService {
  @override
  final syncStatus = ValueNotifier(const LibrarySyncStatus());
  var entries = StreamController<List<LibraryEntry>>.broadcast();
  Stream<LibraryEntry?> entryStream = const Stream.empty();

  @override
  Stream<List<LibraryEntry>> watchEntriesFromDb() => entries.stream;

  @override
  Stream<LibraryCardSnapshot?> watchCardEntryFromDb(String id) {
    cardWatches++;
    return watchEntryFromDb(id).map((entry) => (entry: entry));
  }

  int cardWatches = 0;

  @override
  Stream<LibraryEntry?> watchEntryFromDb(String id) => entryStream;

  @override
  Future<void> performInitialSyncIfNeeded() async {}

  @override
  Future<bool> isLibraryIncomplete() async => false;
}

class _SeriesService extends Fake implements SeriesService {
  @override
  final cache = <String, Series>{};
  @override
  final catalogueChanges = ValueNotifier<Series?>(null);

  @override
  get logger => LoggingService.logger;
}

class _Metadata extends Fake implements MetadataService {}

class _CollectionsLibrary extends LibraryService {
  _CollectionsLibrary({
    required super.auth,
    required super.database,
    required super.httpClient,
    required this.entries,
  });

  final Stream<List<LibraryEntry>> entries;
  DateTime now = DateTime.utc(2026);
  bool allowAutomaticSync = false;

  @override
  DateTime get syncNow => now;

  @override
  Stream<List<LibraryEntry>> watchEntriesFromDb() => entries;

  @override
  Stream<LibraryCardSnapshot?> watchCardEntryFromDb(String id) =>
      watchEntryFromDb(id).map((entry) => (entry: entry));

  @override
  Stream<LibraryEntry?> watchEntryFromDb(String id) => const Stream.empty();

  @override
  Future<void> performInitialSyncIfNeeded() async {
    if (allowAutomaticSync) await super.performInitialSyncIfNeeded();
  }
}

LibraryEntry _entry(
  String id,
  String state, {
  String? title,
  String? updatedAt,
}) => LibraryEntry(
  id: id,
  state: state,
  updatedAt: updatedAt,
  series: Series.fromJson({
    'id': id,
    'state': 'active',
    if (id == '3')
      'cover': {'x350': 'assets/branding/eirenyu/runtime/symbol_512.png'},
    'title': title ?? 'Owned series $id',
    'content_rating': 'safe',
    'type': 'manga',
  }),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LibraryCacheLease firstLease;
  late LibraryCacheLease secondLease;
  late _Library library;
  late _Auth auth;

  setUpAll(() async {
    await loadReviewFonts();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      firstLease = await db.ownedLibraryDao.activate(
        VerifiedLibraryOwner.fromVerifiedAccountId('first'),
      );
      secondLease = await db.ownedLibraryDao.activate(
        VerifiedLibraryOwner.fromVerifiedAccountId('second'),
      );
    } finally {
      await db.close();
    }
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SettingsManager.resetForTesting();
    await SettingsManager().init();
    await SettingsManager().setShowLibraryTabCounts(true);
    LocalizationService.resetForTesting();
    await LocalizationService().init();
    library = _Library();
    auth = _Auth();
    getIt.registerSingleton<LibraryService>(library);
    getIt.registerSingleton<ProfileAuthService>(auth);
    getIt.registerLazySingleton<StackController>(
      () => StackController(StackService(auth)),
      dispose: (controller) => controller.dispose(),
    );
    getIt.registerSingleton<SeriesService>(_SeriesService());
    getIt.registerSingleton<MetadataService>(_Metadata());
    getIt.registerSingleton<SeriesSearchService>(
      SeriesSearchService(
        client: MockClient((_) async => http.Response('{}', 500)),
      ),
    );
  });

  tearDown(() async {
    await library.entries.close();
    await resetServiceLocator();
    library.syncStatus.dispose();
    auth.dispose();
  });

  Future<void> mount(
    WidgetTester tester, {
    MbPalette? palette,
    bool capture = false,
    TargetPlatform? platform,
    bool reduceMotion = false,
  }) async {
    tester.view.physicalSize = const Size(375, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: palette == null
          ? ThemeData(platform: platform)
          : AppTheme.build(
              showTooltips: true,
              palette: palette,
            ).copyWith(platform: platform),
      builder: (context, child) => AppKeyboard(
        child: MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
      ),
      scrollBehavior: const KeyboardScrollBehavior(),
      navigatorObservers: [KeyboardRouteObserver()],
      home: const LibraryScreen(),
    );
    await tester.pumpWidget(
      capture ? RepaintBoundary(key: reviewCaptureKey, child: app) : app,
    );
    await tester.pump();
  }

  testWidgets('Library shows the login prompt when signed out', (tester) async {
    await mount(tester);
    expect(find.byType(MBLoginPrompt), findsOneWidget);
  });

  testWidgets(
    'Library floating search stays local and preserves filters and status',
    (tester) async {
      auth.changeAccount(firstLease);
      await mount(tester, palette: EirenYuPalette.dark, capture: true);
      library.entries.add([
        for (var i = 1; i <= 36; i++)
          _entry(
            '$i',
            'reading',
            title: 'Night Library ${i.toString().padLeft(2, '0')}',
            updatedAt: switch (i) {
              3 => '2026-12-02T09:00:00Z',
              2 => '2026-12-01T09:00:00Z',
              _ => null,
            },
          ),
        _entry('90', 'reading', title: 'Another series'),
      ]);
      await tester.pumpAndSettle();
      final state = tester.state<LibraryScreenState>(
        find.byType(LibraryScreen),
      );
      for (final label in [
        'Recently updated',
        'Content Rating',
        'Format',
        'Genres & Tags',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(
        tester
            .widget<LibraryGridList>(
              find.byKey(const PageStorageKey('all')).hitTestable(),
            )
            .items
            .take(2)
            .map((entry) => entry.series.id),
        ['3', '2'],
      );
      await captureReviewWidget(tester, 'library-recent-order');
      tester.view.physicalSize = const Size(820, 780);
      await tester.pumpAndSettle();
      await captureReviewWidget(tester, 'library-four-quick-filters');
      tester.view.physicalSize = const Size(375, 720);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recently updated'));
      await tester.pumpAndSettle();
      expect(find.text('Recently added'), findsOneWidget);
      await captureReviewWidget(tester, 'library-compact-sort-menu');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final filters = SearchFilters(type: ['manga'], sortBy: 'name_asc');
      state.updateFilters(filters);
      await tester.pumpAndSettle();
      await tester.tap(find.text('READING'));
      await tester.pumpAndSettle();
      final viewport = find
          .byKey(const PageStorageKey('reading'))
          .hitTestable();
      final field = find.byType(EditableText);
      expect(find.byType(FloatingSearchAction), findsOneWidget);
      expect(field, findsNothing);
      await captureReviewWidget(tester, 'library-search-closed');
      await tester.tap(find.byTooltip('Focus search'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.tune), findsNothing);
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      final quickFilters = find.text('Genres & Tags');
      expect(
        tester.getBottomLeft(field).dy,
        lessThan(tester.getTopLeft(quickFilters).dy),
      );
      final viewportY = tester.getTopLeft(viewport).dy;
      expect(
        viewportY - tester.getBottomLeft(quickFilters).dy,
        greaterThanOrEqualTo(8),
      );
      await captureReviewWidget(tester, 's72-library-search-above-filters');
      await tester.enterText(field, 'Night Library');
      await tester.pumpAndSettle();
      expect(find.text('Another series'), findsNothing);
      final matched = tester.widget<LibraryGridList>(viewport).items;
      expect(matched, hasLength(36));
      expect(matched.first.series.title, 'Night Library 01');
      await tester.drag(viewport, const Offset(0, -265));
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
      expect(find.byTooltip('Clear search'), findsOneWidget);
      expect(find.byType(ScrollToTopAction), findsOneWidget);
      expect(tester.getTopLeft(viewport).dy, viewportY);
      await captureReviewWidget(tester, 's72-library-scrolled-clearance');
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 1);
      expect(state.filters, same(filters));
      await tester.tap(find.byTooltip('Focus search'));
      await tester.pumpAndSettle();
      await tester.enterText(field, '   ');
      await tester.pumpAndSettle();
      await tester.drag(viewport, const Offset(0, -135));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(find.byTooltip('Focus search'), findsOneWidget);

      await tester.tap(find.byTooltip('Focus search'));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'Night');
      final old = library.entries;
      library.entries = StreamController<List<LibraryEntry>>.broadcast();
      auth.changeAccount(secondLease);
      old.add([_entry('50', 'reading', title: 'Old account late')]);
      await tester.pump();
      library.entries.add([_entry('51', 'reading', title: 'Current account')]);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(find.text('Old account late'), findsNothing);
      expect(find.text('Current account'), findsOneWidget);
      await old.close();
    },
  );

  testWidgets('All shares filtered counts and clears them on account change', (
    tester,
  ) async {
    auth.changeAccount(firstLease);
    await mount(tester);
    final controller = tester.widget<TabBar>(find.byType(TabBar)).controller!;
    final state = tester.state<LibraryScreenState>(find.byType(LibraryScreen));
    final allTab = find.ancestor(
      of: find.text('ALL'),
      matching: find.byType(Tab),
    );
    Finder count(String number) =>
        find.descendant(of: allTab, matching: find.text(number));
    LibraryGridList page(String key) =>
        tester.widget<LibraryGridList>(find.byKey(PageStorageKey(key)));
    expect(controller.index, 0);
    expect(count('0'), findsOneWidget);

    final reading = _entry('1', 'reading');
    final completed = _entry('2', 'completed', title: 'Distinct result');
    final moved = _entry('1', 'paused');
    library.entries.add([reading, completed]);
    await tester.pumpAndSettle();
    expect(page('all').items, [reading, completed]);
    expect(count('2'), findsOneWidget);

    await tester.tap(find.text('READING'));
    await tester.pumpAndSettle();
    expect(controller.index, 1);
    state.updateFilters(SearchFilters(type: ['manga']));
    state.updateQuery('Owned');
    await tester.pumpAndSettle();
    expect(controller.index, 1);
    state.updateQuery('Distinct');
    await tester.pumpAndSettle();
    expect(controller.index, 0);
    expect(page('all').items, [completed]);
    expect(count('1'), findsOneWidget);
    state.updateQuery('');
    await tester.pumpAndSettle();
    expect(controller.index, 0);

    library.entries.add([moved, completed, _entry('3', 'considering')]);
    await tester.pumpAndSettle();
    expect(page('all').items, hasLength(3));
    expect(count('3'), findsOneWidget);
    library.entries.add([moved]);
    await tester.pumpAndSettle();
    expect(page('all').items, [moved]);
    expect(count('1'), findsOneWidget);
    await SettingsManager().setShowLibraryTabCounts(false);
    await tester.pumpAndSettle();
    expect(count('1'), findsNothing);
    await SettingsManager().setShowLibraryTabCounts(true);

    final old = library.entries;
    library.entries = StreamController<List<LibraryEntry>>.broadcast();
    auth.changeAccount(secondLease);
    old.add([reading, completed]);
    await tester.pump();
    expect(find.byType(LibraryGridList), findsNothing);
    expect(count('0'), findsOneWidget);
    final newEntry = _entry('4', 'rereading', title: 'New account');
    library.entries.add([newEntry]);
    await tester.pumpAndSettle();
    expect(page('all').items, [newEntry]);
    expect(count('1'), findsOneWidget);
    await old.close();
  });

  testWidgets('eight pages swipe and keep individual scroll offsets', (
    tester,
  ) async {
    auth.changeAccount(firstLease);
    await mount(tester);
    final tabs = tester.widget<TabBar>(find.byType(TabBar));
    final controller = tabs.controller!;
    expect(tabs.tabs, hasLength(8));
    final entries = [
      for (var index = 0; index < 50; index++) _entry('$index', 'reading'),
    ];
    library.entries.add(entries);
    await tester.pumpAndSettle();
    ScrollController scroll(String key) => tester
        .widget<LibraryGridList>(find.byKey(PageStorageKey(key)))
        .scrollController;
    scroll('all').jumpTo(260);
    await tester.pumpAndSettle();
    await tester.tap(find.text('READING'));
    await tester.pumpAndSettle();
    expect(scroll('reading').offset, 0);
    scroll('reading').jumpTo(500);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ALL'));
    await tester.pumpAndSettle();
    expect(scroll('all').offset, 260);
    for (var index = 1; index < tabs.tabs.length; index++) {
      await tester.drag(find.byType(TabBarView), const Offset(-305, 0));
      await tester.pumpAndSettle();
      expect(controller.index, index);
      if (index == 1) expect(scroll('reading').offset, 500);
    }
    expect(find.byKey(const PageStorageKey('considering')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (reduced, haptics) in [
    (false, false),
    (false, true),
    (true, false),
    (true, true),
  ]) {
    testWidgets(
      'Library cover opens details with Reduce Motion $reduced and haptics $haptics',
      (tester) async {
        auth.changeAccount(firstLease);
        final settings = SettingsManager();
        await settings.setHaptics(haptics);
        await settings.setLibraryListStyle(
          haptics ? AppListStyle.compactGrid : AppListStyle.comfortable,
        );
        await mount(
          tester,
          platform: TargetPlatform.iOS,
          reduceMotion: reduced,
        );
        library.entries.add([_entry('3', 'reading')]);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(SeriesCoverActions).hitTestable().first);
        await tester.pumpAndSettle();
        expect(find.byType(SeriesDetailScreen), findsOneWidget);
      },
    );

    testWidgets(
      'Library scroll starts during a tab settle with Reduce Motion $reduced and haptics $haptics',
      (tester) async {
        auth.changeAccount(firstLease);
        await SettingsManager().setHaptics(haptics);
        await mount(
          tester,
          platform: TargetPlatform.iOS,
          reduceMotion: reduced,
        );
        library.entries.add([
          for (var id = 1; id <= 50; id++) _entry('$id', 'reading'),
        ]);
        await tester.pumpAndSettle();
        if (haptics) {
          await tester.tap(find.text('READING'));
          await tester.pumpAndSettle();
        }
        final viewport = find.byType(TabBarView);
        final page = tester.widget<PageView>(find.byType(PageView));
        final center = tester.getCenter(viewport);
        final horizontal = haptics ? 270.0 : -270.0;
        await tester.flingFrom(center, Offset(horizontal, 0), 1400);
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          page.controller!.page,
          haptics ? inExclusiveRange(0.0, 0.5) : inExclusiveRange(0.5, 1.0),
        );
        final destination = tester
            .widget<LibraryGridList>(
              find.byKey(PageStorageKey(haptics ? 'all' : 'reading')),
            )
            .scrollController;
        final start = await tester.startGesture(
          center + Offset(haptics ? -95 : 95, 40),
        );
        await start.moveBy(const Offset(0, -45));
        await tester.pump(const Duration(milliseconds: 16));
        await start.moveBy(const Offset(0, -120));
        await tester.pump(const Duration(milliseconds: 16));
        expect(destination.offset, greaterThan(20));
        await start.up();
        await tester.pumpAndSettle();
        expect(
          tester.widget<TabBar>(find.byType(TabBar)).controller!.index,
          haptics ? 0 : 1,
        );
      },
    );
  }

  for (final surface in ['Home', 'Browse']) {
    testWidgets('$surface cover opens one Series Detail route on iOS', (
      tester,
    ) async {
      final series = _entry('3', 'reading').series;
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            showTooltips: true,
            palette: EirenYuPalette.dark,
          ).copyWith(platform: TargetPlatform.iOS),
          home: Builder(
            builder: (context) => Scaffold(
              body: surface == 'Home'
                  ? HomeRail(title: 'Fixture rail', series: [series])
                  : BrowseResultsList(
                      results: [series],
                      scrollController: scroll,
                      isLoading: false,
                      shouldShowRanking: false,
                      onSeriesTap: (selected) => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SeriesDetailScreen(series: selected),
                        ),
                      ),
                    ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SeriesCoverActions).hitTestable().first);
      await tester.pumpAndSettle();
      final details = find.byType(SeriesDetailScreen);
      expect(tester.widget<SeriesDetailScreen>(details).series.id, series.id);
      Navigator.of(tester.element(details)).pop();
      await tester.pumpAndSettle();
      expect(details, findsNothing);
    });
  }

  testWidgets(
    'holding a tracked Library cover shows its preview and all actions',
    (tester) async {
      auth.changeAccount(firstLease);
      final entry = _entry('3', 'reading');
      library.entryStream = Stream.value(entry).asBroadcastStream();
      await mount(
        tester,
        palette: EirenYuPalette.dark,
        platform: TargetPlatform.iOS,
        capture: true,
      );
      await tester.runAsync(
        () => precacheImage(
          const AssetImage('assets/branding/eirenyu/runtime/symbol_512.png'),
          tester.element(find.byType(LibraryScreen)),
        ),
      );
      library.entries.add([entry, _entry('4', 'reading')]);
      await tester.pumpAndSettle();
      final title = find.widgetWithText(EntryListItem, 'Owned series 3');
      final cover = find.descendant(
        of: title,
        matching: find.byType(SeriesCoverActions),
      );
      final touch = await tester.startGesture(tester.getCenter(cover));
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pumpAndSettle();
      await touch.up();
      await tester.pumpAndSettle();
      final view = find.widgetWithText(
        CupertinoContextMenuAction,
        'View details',
      );
      expect(view, findsOneWidget);
      expect(find.text('Update Progress'), findsOneWidget);
      expect(find.text('Owned series 4'), findsOneWidget);
      expect(find.byType(SeriesDetailScreen), findsNothing);
      final viewport =
          Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
      final preview = find.byElementPredicate(
        (element) =>
            element.widget.key == const ValueKey('series-context-preview') &&
            ModalRoute.of(element)?.isCurrent == true,
      );
      expect(preview, findsOneWidget);
      for (final element in [
        preview,
        find.byType(CupertinoContextMenuAction),
      ]) {
        for (final match in element.evaluate()) {
          final box = match.renderObject! as RenderBox;
          final rect = box.localToGlobal(Offset.zero) & box.size;
          expect(rect.isEmpty, isFalse);
          final visible = viewport.intersect(rect);
          expect(visible.width, closeTo(rect.width, 1));
          expect(visible.height, closeTo(rect.height, 1));
        }
      }
      await captureReviewWidget(tester, 'stage11-library-cover-quick-actions');
      await tester.tap(view);
      await tester.pumpAndSettle();
      expect(find.byType(SeriesDetailScreen), findsOneWidget);
    },
  );

  testWidgets(
    'progress uses actual status in both badge layouts and opens the update sheet',
    (tester) async {
      auth.changeAccount(firstLease);
      final settings = SettingsManager();
      await settings.setShowLibraryProgress(true);
      await settings.setShowRemainingProgress(true);
      final series = Series.fromJson({
        'id': 1,
        'title': 'Progress fixture',
        'total_chapters': 12,
        'final_volume': 6,
      });
      final statuses = {
        'reading': AppConstants.successColor,
        'paused': const Color(0xFFFBD24B),
        'completed': Colors.white,
        'plan_to_read': AppConstants.infoColor,
        'dropped': AppConstants.errorColor,
        'rereading': AppConstants.rereadingColor,
        'considering': AppConstants.consideringColor,
        'unknown': Colors.white,
      };
      Future<void> show(
        String state, {
        required double width,
        double scale = 1,
        int? override,
      }) => tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            showTooltips: true,
            palette: EirenYuPalette.light,
          ),
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Center(
                child: SizedBox(
                  width: width,
                  height: 200,
                  child: Stack(
                    children: [
                      const Positioned.fill(
                        child: ColoredBox(color: Colors.black),
                      ),
                      EntryProgressOverlay(
                        series: series,
                        cardWidth: width,
                        settings: settings,
                        progressOverride: override,
                        l10n: LocalizationService(),
                        entry: LibraryEntry(
                          id: '1',
                          state: state,
                          series: series,
                          progressChapter: 4,
                          progressVolume: 2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Color? ink(String text) =>
          tester.widget<Text>(find.text(text)).style!.color;
      for (final type in LibraryProgressType.values) {
        await settings.setLibraryProgressType(type);
        final chapter = type == LibraryProgressType.chapters;
        for (final MapEntry(key: state, value: color) in statuses.entries) {
          await show(state, width: chapter ? 120 : 180);
          expect(ink(chapter ? 'Ch. 4/12' : 'Vol. 2/6'), color, reason: state);
          expect(ink(chapter ? '8' : '4'), AppConstants.semanticYellow);
        }
      }
      await settings.setLibraryProgressType(LibraryProgressType.chapters);
      await show('paused', width: 125, scale: 1.8, override: 5);
      expect(ink('Ch. 5/12'), const Color(0xFFFBD24B));
      expect(ink('7'), AppConstants.semanticYellow);
      await tester.tap(find.text('Ch. 5/12'));
      await tester.pumpAndSettle();
      expect(find.byType(ProgressUpdateDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('progress fallback belongs to the waiting cache lease', (
    tester,
  ) async {
    auth.changeAccount(firstLease);
    final first = StreamController<LibraryEntry?>.broadcast(sync: true);
    final second = StreamController<LibraryEntry?>.broadcast(sync: true);
    final returned = StreamController<LibraryEntry?>.broadcast(sync: true);
    addTearDown(first.close);
    addTearDown(second.close);
    addTearDown(returned.close);
    library.entryStream = first.stream;
    await SettingsManager().setShowLibraryProgress(true);
    final entry = LibraryEntry(
      id: '1',
      state: 'reading',
      progressChapter: 4,
      rating: 72,
      series: Series.fromJson({
        'id': 1,
        'title': 'Fallback',
        'total_chapters': 12,
        'rating': 90,
      }),
    );
    Widget card() => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 150,
          height: 300,
          child: EntryListItem(
            series: entry.series,
            listStyle: AppListStyle.compactGrid,
            fallbackEntry: ((firstLease, 0), entry),
          ),
        ),
      ),
    );
    await tester.pumpWidget(card());
    expect(find.text('Ch. 4/12'), findsOneWidget);
    first.add(null);
    await tester.pump();
    expect(find.text('Ch. 4/12'), findsNothing);
    library.entryStream = second.stream;
    auth.changeAccount(secondLease);
    await tester.pump();
    expect(find.text('Ch. 4/12'), findsNothing);
    second.add(entry);
    await tester.pumpAndSettle();
    expect(find.text('Ch. 4/12'), findsOneWidget);
    expect(find.text('72'), findsOneWidget);
    final watches = library.cardWatches;
    await tester.pumpWidget(card());
    expect(library.cardWatches, watches);

    auth.setRead(false);
    await tester.pump();
    second.add(entry);
    await tester.pump();
    expect(find.text('72'), findsNothing);
    expect(find.text('90'), findsNothing);
    expect(find.text('Ch. 4/12'), findsNothing);

    library.entryStream = returned.stream;
    auth.setRead(true);
    auth.changeAccount(firstLease);
    await tester.pump();
    first.add(entry);
    second.add(entry);
    await tester.pump();
    expect(find.text('72'), findsNothing);
    expect(find.text('Ch. 4/12'), findsNothing);
    returned.add(null);
    await tester.pump();
    expect(find.text('90'), findsOneWidget);
    returned.add(entry);
    await tester.pump();
    expect(find.text('72'), findsOneWidget);
    expect(find.text('Ch. 4/12'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Collections preserves Library search and uses scoped list actions across sync failures',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = db.ownedLibraryDao;
      final first = await dao.activate(
        VerifiedLibraryOwner.fromVerifiedAccountId('first'),
      );
      auth.changeAccount(first);
      final lists = <int, (String, bool, Set<int>)>{
        1: ('Reading room', false, {1, 2}),
        2: ('Private shelf', true, {}),
      };
      final titles = {1: 'Alpha story', 2: 'Beta story', 3: 'Gamma story'};
      final writes = <Map<String, dynamic>>[];
      var failReads = false;
      var failMembers = false;
      Completer<http.Response>? heldFeed;
      var metadataReads = 0;
      var feedRequests = 0;
      var memberRequests = 0;
      final seenListIds = <int>{};
      const cachedCover = 'assets/branding/eirenyu/runtime/symbol_512.png';
      Map<String, Object?> change(
        String type,
        String action,
        Map<String, Object?> current,
      ) => {
        'type': type,
        'action': action,
        'revision': feedRequests,
        'current': current,
      };
      Map<String, Object?> catalogue(int id) => {
        'id': id,
        'title': titles[id],
        'state': 'active',
        'content_rating': 'safe',
        'total_chapters': 12,
        if (id == 3) 'cover': {'raw': cachedCover},
      };
      Map<String, dynamic> listJson(int id) => {
        'id': id,
        'name': lists[id]!.$1,
        'is_private': lists[id]!.$2,
        'series_count': lists[id]!.$3.length,
        'created_at': '2026-02-01T03:00:00Z',
      };
      http.Response result(Object? data, {bool paged = false}) => http.Response(
        jsonEncode({
          'status': 200,
          'data': data,
          if (paged)
            'pagination': {'count': (data as List).length, 'next': null},
        }),
        200,
      );
      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET') {
          if (path.endsWith('/changes')) {
            final cursor = request.url.queryParameters['cursor'];
            final call = ++feedRequests;
            if (heldFeed case final held?) return held.future;
            if (failReads) return http.Response('{"status":503}', 503);
            final firstAccount = identical(auth.libraryLease, first);
            final removed = firstAccount
                ? seenListIds.difference(lists.keys.toSet())
                : <int>{};
            seenListIds.addAll(lists.keys);
            return http.Response(
              jsonEncode({
                'status': 200,
                'pagination': {
                  'cursor': 'fixture-$call',
                  'more': false,
                  'limit': 250,
                },
                'data': [
                  if (firstAccount) ...[
                    for (final id in removed)
                      change('list', 'delete', {'id': id}),
                    for (final id in lists.keys)
                      change('list', 'upsert', {
                        'id': id,
                        'name': lists[id]!.$1,
                        'is_private': lists[id]!.$2,
                      }),
                    for (final id in {...titles.keys, if (failMembers) 4})
                      change('entry', 'upsert', {
                        'id': id + 20,
                        'user_id': 'first',
                        'series_id': id,
                        'state': 'reading',
                        'created_at': null,
                        'updated_at': null,
                        'progress_chapter': 2,
                        'list_ids': [
                          for (final item in lists.entries)
                            if (item.value.$3.contains(id)) item.key,
                        ],
                      }),
                    if (!failMembers && cursor != null)
                      change('entry', 'delete', {'series_id': 4}),
                  ],
                ],
              }),
              200,
            );
          }
          if (path == '/v2/series/batch') {
            if (failMembers) return http.Response('{"status":503}', 503);
            return result([
              for (final raw in request.url.queryParametersAll['id']!)
                if (titles.containsKey(int.parse(raw)))
                  catalogue(int.parse(raw)),
            ]);
          }
          if (path.endsWith('/lists')) metadataReads++;
          if (failReads) return http.Response('{"status":503}', 503);
          if (path.endsWith('/lists')) {
            if (!identical(auth.libraryLease, first)) {
              return result([], paged: true);
            }
            return result(
              lists.keys.toList().reversed.map(listJson).toList(),
              paged: true,
            );
          }
          memberRequests++;
          final id = int.parse(request.url.queryParameters['list']!);
          if (failMembers) return http.Response('{"status":503}', 503);
          return result([
            for (final seriesId in lists[id]!.$3)
              {
                'entry': {
                  'id': seriesId + 20,
                  'user_id': 'first',
                  'series_id': seriesId,
                  'state': 'reading',
                  'progress_chapter': 2,
                },
                'lists': [listJson(id)],
                'series': {
                  'id': seriesId,
                  'title': titles[seriesId],
                  'content_rating': 'safe',
                  'type': 'manga',
                  'total_chapters': 12,
                },
              },
          ], paged: true);
        }
        if (request.method == 'DELETE') {
          lists.remove(int.parse(path.split('/').last));
          return http.Response('{"status":200}', 200);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        writes.add(body);
        if (path.endsWith('/bulk')) {
          final change = body['change'] as Map;
          final series = (body['target'] as Map)['series_ids'] as List;
          final add = (change['add'] as List).isNotEmpty;
          final id = (change[add ? 'add' : 'remove'] as List).single as int;
          for (final item in series.cast<int>()) {
            add ? lists[id]!.$3.add(item) : lists[id]!.$3.remove(item);
          }
          return result({
            'updated': series.length,
            'skipped': 0,
            'added': add ? series.length : 0,
            'removed': add ? 0 : series.length,
          });
        }
        final id = request.method == 'POST'
            ? 3
            : int.parse(path.split('/').last);
        lists[id] = (
          body['name'] as String? ?? lists[id]!.$1,
          body['is_private'] as bool? ?? lists[id]!.$2,
          lists[id]?.$3 ?? <int>{},
        );
        return result(listJson(id));
      });
      final collections = _CollectionsLibrary(
        auth: auth,
        database: db,
        httpClient: client,
        entries: library.entries.stream,
      );
      addTearDown(collections.dispose);
      await collections.reconcileLibrary(first);
      final initialFeedRequests = feedRequests;
      await getIt.unregister<LibraryService>();
      getIt.registerSingleton<LibraryService>(collections);
      Future<void> confirmWrite(Finder button) async {
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await mount(tester, palette: EirenYuPalette.dark, capture: true);
      library.entries.add([
        for (final title in titles.entries)
          _entry('${title.key}', 'reading', title: title.value),
      ]);
      await tester.pumpAndSettle();
      final libraryState = tester.state<LibraryScreenState>(
        find.byType(LibraryScreen),
      );
      await tester.tap(find.text('READING'));
      await tester.pumpAndSettle();
      libraryState.enterSearchMode();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Alpha');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Collections'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      await captureReviewWidget(tester, 'library-section-pill-125ms');
      await tester.pumpAndSettle();
      expect(find.text('Reading room'), findsOneWidget);
      expect(find.text('My Lists'), findsOneWidget);
      expect(
        (feedRequests, metadataReads, memberRequests),
        (initialFeedRequests, 0, 0),
      );
      expect(find.byType(TextField), findsNothing);
      expect(find.byIcon(Icons.refresh), findsNothing);
      expect(
        tester.getCenter(find.widgetWithText(TextButton, 'All')).dx,
        lessThan(tester.getCenter(find.byTooltip('Create list')).dx),
      );
      expect(find.text('2 titles'), findsOneWidget);
      final inlineMessage = find.text('No titles added yet.');
      final inlineAction = find.widgetWithText(FilledButton, 'Add titles');
      expect(inlineMessage, findsOneWidget);
      expect(inlineAction, findsOneWidget);
      final inlineScroll = Scrollable.of(tester.element(inlineAction)).position;
      final originalScroll = inlineScroll.pixels;
      await tester.ensureVisible(inlineAction);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(inlineMessage).dy,
        lessThan(tester.getTopLeft(inlineAction).dy),
      );
      await captureReviewWidget(tester, 's72-inline-my-list-empty');
      inlineScroll.jumpTo(originalScroll);
      await tester.pumpAndSettle();
      // Verify the overview under representative tablet and compact split
      // constraints, with large text and Amber on a light palette.
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        RepaintBoundary(
          key: reviewCaptureKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.build(
              showTooltips: true,
              palette: EirenYuPalette.light.withAccent(
                AppConstants.semanticYellow,
              ),
            ),
            darkTheme: AppTheme.build(
              showTooltips: true,
              palette: EirenYuPalette.dark.withAccent(
                AppConstants.semanticYellow,
              ),
            ),
            builder: (_, child) => AppKeyboard(child: child!),
            scrollBehavior: const KeyboardScrollBehavior(),
            navigatorObservers: [KeyboardRouteObserver()],
            home: const LibraryScreen(),
          ),
        ),
      );
      for (final size in [const Size(1050, 820), const Size(320, 600)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.byTooltip('Create list'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$size');
      }
      tester.view.physicalSize = const Size(375, 720);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Private'));
      await tester.pumpAndSettle();
      expect(find.text('Reading room'), findsNothing);
      expect(find.text('Private shelf'), findsOneWidget);
      await tester.tap(find.text('Private shelf'));
      await tester.pumpAndSettle();
      final emptyMessage = find.text('No titles added yet.');
      final emptyAdd = find.widgetWithText(FilledButton, 'Add titles');
      expect(emptyMessage, findsOneWidget);
      expect(emptyAdd, findsOneWidget);
      expect(
        tester.getCenter(emptyMessage).dy,
        lessThan(tester.getCenter(emptyAdd).dy),
      );
      await captureReviewWidget(tester, 's72-expanded-my-list-empty');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'All'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Focus search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Beta');
      await tester.pumpAndSettle();
      expect(find.text('Private shelf'), findsNothing);
      expect(find.text('Showing 1 matching title'), findsOneWidget);
      expect(find.text('2 titles'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(libraryState.collectionSearch.lists.focus.hasFocus, isFalse);
      expect(libraryState.collectionSearch.lists.query.text, 'Beta');
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(libraryState.collectionSearch.lists.focus.hasFocus, isTrue);
      await tester.tap(find.text('Stacks'));
      await tester.pumpAndSettle();
      expect(libraryState.collectionSearch.lists.focus.hasFocus, isFalse);
      expect(
        find.text(
          'Authorize EirenYu to read your created, saved and followed stacks.',
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('Create list'), findsNothing);
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Alpha',
      );
      expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 1);
      await tester.tap(find.text('Collections'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('My Lists').first);
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'Beta',
      );
      await tester.tap(find.text('Reading room'));
      await tester.pumpAndSettle();
      expect(find.text('2 titles'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.byTooltip('Focus search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Beta');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beta story'));
      await tester.pumpAndSettle();
      expect(find.byType(SeriesDetailScreen), findsOneWidget);
      Navigator.of(tester.element(find.byType(SeriesDetailScreen))).pop();
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'Beta',
      );
      expect(find.text('Alpha story'), findsNothing);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isFalse,
      );
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(
        find.ancestor(
          of: find.byType(EntryProgressOverlay),
          matching: find.byWidgetPredicate(
            (widget) => widget is ExcludeFocus && widget.excluding,
          ),
        ),
        findsNWidgets(2),
      );
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await SettingsManager().setContentPreferences(['suggestive']);
      await tester.pumpAndSettle();
      await SettingsManager().setContentPreferences(['safe']);
      await tester.pumpAndSettle();
      expect(find.text('0 selected'), findsOneWidget);
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Beta');
      await tester.pumpAndSettle();
      expect(find.text('0 selected'), findsOneWidget);
      await tester.tap(find.text('Select all'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 65));
      await captureReviewWidget(tester, 's71-my-list-selection-intermediate');
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.text('Remove from list'));
      await tester.pumpAndSettle();
      final confirm = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: confirm,
          matching: find.textContaining('They will remain'),
        ),
        findsOneWidget,
      );
      await confirmWrite(
        find.descendant(
          of: confirm,
          matching: find.widgetWithText(TextButton, 'Remove from list'),
        ),
      );
      expect(writes.last['target'], {
        'series_ids': [2],
      });
      expect(lists[1]!.$3, {1});
      expect(find.text('1 title'), findsOneWidget);
      await tester.tap(find.text('Add titles'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      library.entries.add([
        for (final title in titles.entries)
          _entry('${title.key}', 'reading', title: title.value),
      ]);
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(CheckboxListTile, 'Alpha story'),
        findsNothing,
      );
      final betaCover = tester.widget<MbCover>(
        find.descendant(
          of: find.widgetWithText(CheckboxListTile, 'Beta story'),
          matching: find.byType(MbCover),
        ),
      );
      final gammaCover = tester.widget<MbCover>(
        find.descendant(
          of: find.widgetWithText(CheckboxListTile, 'Gamma story'),
          matching: find.byType(MbCover),
        ),
      );
      expect(betaCover.url, isEmpty);
      expect(gammaCover.url, cachedCover);
      expect(gammaCover.width, 38);
      expect(gammaCover.radius, 6);
      final picker = find.byType(BottomSheet);
      await tester.enterText(
        find.descendant(of: picker, matching: find.byType(TextField)),
        'Gamma',
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(CheckboxListTile, 'Beta story'), findsNothing);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Gamma story'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.descendant(of: picker, matching: find.byType(TextField)),
            )
            .focusNode!
            .hasFocus,
        isTrue,
      );
      final clearPicker = find.descendant(
        of: picker,
        matching: find.byTooltip('Clear search'),
      );
      expect(clearPicker, findsOneWidget);
      final pickerField = find.descendant(
        of: picker,
        matching: find.byType(TextField),
      );
      void expectReadableSearch() {
        final field = tester.widget<TextField>(pickerField);
        final fill = Theme.of(
          tester.element(pickerField),
        ).inputDecorationTheme.fillColor!;
        final clearButton = tester.widget<IconButton>(
          find.descendant(
            of: picker,
            matching: find.widgetWithIcon(IconButton, Icons.close_rounded),
          ),
        );
        for (final color in [
          field.style?.color,
          field.cursorColor,
          field.decoration?.labelStyle?.color,
          field.decoration?.floatingLabelStyle?.color,
          field.decoration?.prefixIconColor,
          clearButton.color,
        ]) {
          expect(color, isNotNull);
          expect(
            MbPalette.contrastRatio(color!, fill),
            greaterThanOrEqualTo(4.5),
          );
        }
      }

      expectReadableSearch();
      await captureReviewWidget(tester, 'list-editor-clear');
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpAndSettle();
      expectReadableSearch();
      expect(tester.widget<TextField>(pickerField).focusNode!.hasFocus, isTrue);
      await captureReviewWidget(tester, 'list-editor-clear-dark');
      tester.platformDispatcher.clearPlatformBrightnessTestValue();
      await tester.pumpAndSettle();
      await tester.tap(clearPicker);
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(CheckboxListTile, 'Beta story'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, 'Gamma story'),
            )
            .value,
        isTrue,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Add titles'));
      await tester.pumpAndSettle();
      await confirmWrite(
        find.descendant(
          of: confirm,
          matching: find.widgetWithText(TextButton, 'Add titles'),
        ),
      );
      expect(writes.last['change'], {
        'action': 'update_lists',
        'add': [1],
        'remove': [],
      });
      expect(lists[1]!.$3, {1, 3});
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Create list'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Visible on your MangaBaka profile when your Library is public.',
        ),
        findsOneWidget,
      );
      final form = find.byType(Form);
      await tester.enterText(
        find.descendant(of: form, matching: find.byType(TextFormField)),
        'New shelf',
      );
      final create = find.widgetWithText(FilledButton, 'Create');
      await tester.ensureVisible(create);
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(lists[3]!.$1, 'New shelf');
      // The server lists ID 3 first. It is still appended in the current overview.
      final overview = find.byKey(const PageStorageKey('my-lists-overview'));
      await tester.scrollUntilVisible(
        find.text('New shelf'),
        180,
        scrollable: find
            .descendant(of: overview, matching: find.byType(Scrollable))
            .first,
      );
      await tester.pumpAndSettle();
      final newList = find.ancestor(
        of: find.text('New shelf'),
        matching: find.byKey(const ValueKey(3)),
      );
      await tester.tap(
        find.descendant(of: newList, matching: find.byTooltip('Edit list')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Created'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), 'Edited shelf');
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect((lists[3]!.$1, lists[3]!.$2), ('Edited shelf', true));
      await tester.scrollUntilVisible(
        find.text('Edited shelf'),
        160,
        scrollable: find
            .descendant(of: overview, matching: find.byType(Scrollable))
            .first,
      );
      await tester.pumpAndSettle();
      final editedList = find.ancestor(
        of: find.text('Edited shelf'),
        matching: find.byKey(const ValueKey(3)),
      );
      await tester.tap(
        find.descendant(of: editedList, matching: find.byTooltip('Edit list')),
      );
      await tester.pumpAndSettle();
      final deleteList = find.widgetWithText(TextButton, 'Delete list');
      await tester.ensureVisible(deleteList);
      await tester.tap(deleteList);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('progress, notes and ratings'),
        findsOneWidget,
      );
      lists[3] = ('Edited shelf', false, {});
      await confirmWrite(
        find.descendant(
          of: confirm,
          matching: find.widgetWithText(TextButton, 'Delete list'),
        ),
      );
      expect(lists, contains(3));
      await tester.tap(find.text('Reload list details'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      await tester.ensureVisible(deleteList);
      await tester.tap(deleteList);
      await tester.pumpAndSettle();
      await confirmWrite(
        find.descendant(
          of: confirm,
          matching: find.widgetWithText(TextButton, 'Delete list'),
        ),
      );
      expect(lists, isNot(contains(3)));
      final overviewScroll = find
          .descendant(of: overview, matching: find.byType(Scrollable))
          .first;
      final position = tester.state<ScrollableState>(overviewScroll).position;
      Future<void> refreshOverview() async {
        position.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.drag(overview, const Offset(0, 330));
        await tester.pumpAndSettle();
      }

      failMembers = true;
      lists[1]!.$3.addAll([2, 4]);
      await refreshOverview();
      expect(
        find.textContaining('Showing previously verified titles'),
        findsOneWidget,
      );
      expect(find.text('Alpha story'), findsOneWidget);
      await db.customStatement(
        "UPDATE series_table SET content_rating = 'erotica' WHERE id = '1'",
      );
      collections.collectionsRevision.value++;
      await tester.pumpAndSettle();
      expect(find.text('Alpha story'), findsNothing);
      expect(find.text('Beta story'), findsOneWidget);
      await tester.tap(find.text('Reading room'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Select'))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Add titles'))
            .onPressed,
        isNull,
      );
      failMembers = false;
      lists[1]!.$3.remove(4);
      await tester.drag(
        find.byKey(const PageStorageKey('collection-detail-1')),
        const Offset(0, 330),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Showing previously verified titles'),
        findsNothing,
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Select'))
            .onPressed,
        isNotNull,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      lists[1]!.$3.clear();
      for (var id = 10; id < 32; id++) {
        lists[id] = ('Shelf $id', false, {});
      }
      await refreshOverview();
      expect(find.text('Alpha story'), findsNothing);
      expect(find.text('No titles added yet.'), findsWidgets);
      await tester.tap(find.byTooltip('Focus search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'shelf');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'shelf',
      );
      expect(find.text('Reading room'), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      lists.remove(1);
      await refreshOverview();
      expect(find.text('Reading room'), findsNothing);
      failReads = true;
      final scrollable = find
          .descendant(of: overview, matching: find.byType(Scrollable))
          .first;
      tester.state<ScrollableState>(scrollable).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.drag(overview, const Offset(0, 330));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Previously loaded lists may be out of date'),
        findsOneWidget,
      );
      final beforeRetry = feedRequests;
      collections.collectionsRevision.value++;
      await tester.pumpAndSettle();
      expect(feedRequests, beforeRetry);
      expect(
        find.textContaining('Previously loaded lists may be out of date'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(TextButton, 'Retry'));
      await tester.pumpAndSettle();
      expect(feedRequests, beforeRetry + 1);
      expect(
        find.textContaining('Previously loaded lists may be out of date'),
        findsOneWidget,
      );
      failReads = false;
      lists[2] = ('Recovered shelf', true, {3});
      final retry = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Retry'),
      );
      retry.onPressed!();
      retry.onPressed!();
      await tester.pumpAndSettle();
      expect(feedRequests, beforeRetry + 2);
      expect(
        find.textContaining('Previously loaded lists may be out of date'),
        findsNothing,
      );
      expect(find.text('Recovered shelf'), findsOneWidget);
      expect(find.text('Gamma story'), findsOneWidget);
      final rebuildGate = heldFeed = Completer<http.Response>();
      final rebuild = collections.importFullLibrary();
      final rebuildFailed = expectLater(rebuild, throwsException);
      final incompleteNotice = find.textContaining(
        'Some list titles could not be loaded',
      );
      try {
        await tester.pumpAndSettle();
        expect(feedRequests, beforeRetry + 3);
        expect(
          (await dao.readFeedCollectionSnapshot(first))!.caughtUp,
          isFalse,
        );
        expect(find.text('Recovered shelf'), findsOneWidget);
        expect(incompleteNotice, findsOneWidget);
        expect(find.text('Count unavailable'), findsWidgets);
      } finally {
        rebuildGate.complete(http.Response('{"status":503}', 503));
        heldFeed = null;
      }
      await rebuildFailed;
      await tester.pumpAndSettle();
      final staleNotice = find.textContaining(
        'Previously loaded lists may be out of date',
      );
      expect(staleNotice, findsOneWidget);
      expect(feedRequests, beforeRetry + 3);

      collections.allowAutomaticSync = true;
      collections.now = collections.now.add(const Duration(seconds: 31));
      await collections.performInitialSyncIfNeeded();
      await tester.pumpAndSettle();
      expect(feedRequests, beforeRetry + 5);
      expect(staleNotice, findsNothing);
      expect(incompleteNotice, findsNothing);
      expect((await dao.readFeedCollectionSnapshot(first))!.caughtUp, isTrue);
      expect(find.text('1 title'), findsOneWidget);

      collections.now = collections.now.add(const Duration(seconds: 31));
      failReads = true;
      await expectLater(
        collections.performInitialSyncIfNeeded(),
        throwsException,
      );
      await tester.pumpAndSettle();
      expect(feedRequests, beforeRetry + 6);
      expect(staleNotice, findsOneWidget);
      expect(find.text('Recovered shelf'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is IconButton && widget.tooltip == 'Create list',
              ),
            )
            .onPressed,
        isNull,
      );
      failReads = false;
      collections.now = collections.now.add(const Duration(seconds: 31));
      final recoveryGate = heldFeed = Completer<http.Response>();
      final recovery = collections.performInitialSyncIfNeeded();
      try {
        await tester.pumpAndSettle();
        expect(feedRequests, beforeRetry + 7);
        expect(staleNotice, findsOneWidget);
      } finally {
        recoveryGate.complete(
          http.Response(
            '{"status":200,"pagination":{"cursor":"recovered","more":false,"limit":250},"data":[]}',
            200,
          ),
        );
        heldFeed = null;
      }
      await recovery;
      await tester.pumpAndSettle();
      expect(feedRequests, beforeRetry + 7);
      expect(staleNotice, findsNothing);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is IconButton && widget.tooltip == 'Create list',
              ),
            )
            .onPressed,
        isNotNull,
      );
      final second = await dao.activate(
        VerifiedLibraryOwner.fromVerifiedAccountId('second'),
      );
      auth.changeAccount(second);
      await collections.reconcileLibrary(second);
      await tester.pumpAndSettle();
      expect(find.text('Recovered shelf'), findsNothing);
      expect(staleNotice, findsNothing);
      expect(find.text('You have no lists yet.'), findsOneWidget);
      final beforeEmptyRefresh = feedRequests;
      final beforeListReads = metadataReads;
      await tester.drag(overview, const Offset(0, 330));
      await tester.pumpAndSettle();
      expect(feedRequests, beforeEmptyRefresh + 1);
      expect(metadataReads, beforeListReads);
      expect(memberRequests, 0);
      // A persisted rebuild may predate this instance's sync notifications.
      await dao.beginFeedBootstrap(second, beforeCommit: () {});
      collections.collectionsRevision.value++;
      await tester.pumpAndSettle();
      expect(find.text('You have no lists yet.'), findsNothing);
      expect(incompleteNotice, findsOneWidget);
      expect(feedRequests, beforeEmptyRefresh + 1);
      collections.cancelSync();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
