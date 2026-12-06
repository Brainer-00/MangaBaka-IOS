import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/features/browse/screens/browse_screen.dart';
import 'package:mangabaka_app/features/browse/controllers/browse_controller.dart';
import 'package:mangabaka_app/desktop/desktop_layout.dart';
import 'package:mangabaka_app/desktop/widgets/desktop_filter_panel.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/screens/mix_screen.dart';
import 'package:mangabaka_app/features/browse/services/mix_service.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/quick_filter_pill.dart';
import 'package:mangabaka_app/features/browse/widgets/search/mb_search_bar.dart';
import 'package:mangabaka_app/features/browse/widgets/search/search_filter_sheet_launcher.dart';
import 'package:mangabaka_app/features/browse/widgets/shortcuts/browse_shortcuts.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/services/metadata_service.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_search_service.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/widgets/entry_list_item.dart';
import 'package:mangabaka_app/shared/widgets/floating_search_action.dart';
import '../../support/review_capture.dart';
import '../../support/library_identity.dart';

typedef CataloguePage = ({List<Series> items, int? count, int? nextPage});

class MockSeriesSearchService extends Fake implements SeriesSearchService {
  final calls = <(String, SearchFilters, String, int, Set<String>, String?)>[];
  Future<CataloguePage> Function(String query, int page)? respond;

  String cover = 'assets/series_222_cover.jpg';

  @override
  Future<({List<Series> items, int? count, int? nextPage})> searchCatalogue({
    required String query,
    required SearchFilters filters,
    required String sortBy,
    required int page,
    required Set<String> allowedRatings,
    String? excludeUserId,
  }) async {
    calls.add((query, filters, sortBy, page, allowedRatings, excludeUserId));
    if (respond case final handler?) return handler(query, page);
    final titles = List.generate(
      8,
      (index) => Series.fromJson({
        'id': index + 1,
        'state': 'active',
        'title': query.isEmpty
            ? 'Fixture title ${index + 1}'
            : '$query match ${index + 1}',
        'type': 'manga',
        'content_rating': allowedRatings.first,
        'cover': {'x250': cover},
      }),
    );
    return (items: titles, count: titles.length, nextPage: null);
  }

  @override
  Future<List<Map<String, dynamic>>> getGenres() async => [];
  @override
  Future<List<Map<String, dynamic>>> getTags() async => [];
}

class MockProfileAuthService extends Fake with WidgetLibraryIdentity {
  final _changes = ChangeNotifier();
  LibraryCacheLease? lease;
  bool readable = false;
  int generation = 0;

  void replace(LibraryCacheLease? next, {required bool read}) {
    lease = next;
    readable = read;
    generation++;
    _changes.notifyListeners();
  }

  @override
  bool get isLoggedIn => lease != null;
  @override
  LibraryCacheLease? get libraryLease => lease;
  @override
  bool get canReadLibrary => readable;
  @override
  int get sessionGeneration => generation;
  @override
  int get libraryAuthorizationGeneration => generation;
  @override
  void addListener(VoidCallback listener) => _changes.addListener(listener);
  @override
  void removeListener(VoidCallback listener) =>
      _changes.removeListener(listener);
}

class MockMetadataService extends Fake implements MetadataService {
  @override
  String getGenreLabel(String value) => value;
  @override
  String getTagName(int id) => 'Tag $id';
}

class MockPublisherSearchService extends Fake
    implements PublisherSearchService {
  @override
  Future<PublisherSearchResult> search(Map<String, dynamic> params) async {
    return PublisherSearchResult(publishers: [], total: 0);
  }
}

class MockSeriesService extends Fake implements SeriesService {
  @override
  final cache = <String, Series>{};
  @override
  final catalogueChanges = ValueNotifier<Series?>(null);
}

void main() {
  late MockSeriesSearchService search;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalizationService().init();
    await loadReviewFonts();
  });
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async {
            return '.';
          },
        );
    SharedPreferences.setMockInitialValues({});
    await resetServiceLocator();
    SettingsManager.resetForTesting();
    await SettingsManager().init();

    getIt.registerSingleton<LoggingService>(LoggingService());
    search = MockSeriesSearchService();
    getIt.registerSingleton<SeriesSearchService>(search);
    getIt.registerSingleton<ProfileAuthService>(MockProfileAuthService());
    getIt.registerSingleton<MetadataService>(MockMetadataService());
    getIt.registerSingleton<PublisherSearchService>(
      MockPublisherSearchService(),
    );
    getIt.registerSingleton<SeriesService>(MockSeriesService());
    getIt.registerSingleton<MixService>(MixService());
  });

  Widget createWidgetUnderTest({bool dark = true}) {
    return MaterialApp(
      theme: AppTheme.build(
        showTooltips: true,
        palette: dark ? EirenYuPalette.dark : EirenYuPalette.light,
      ),
      builder: (_, child) =>
          RepaintBoundary(key: reviewCaptureKey, child: child),
      home: const BrowseScreen(),
    );
  }

  testWidgets('desktop keeps inline filters and the single catalogue state', (
    tester,
  ) async {
    Future<void> advance() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      await tester.pump();
    }

    DesktopLayout.debugOverride = true;
    addTearDown(() => DesktopLayout.debugOverride = null);
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(createWidgetUnderTest());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final panel = find.byType(DesktopFilterPanel);
    expect(panel.hitTestable(), findsOneWidget);
    final filterPanel = tester.widget<DesktopFilterPanel>(panel);
    filterPanel.onChanged(
      SearchFilters(
        typeNot: ['manga'],
        tag: ['7'],
        publisher: ['35'],
        publishedYearLower: 2001,
        originalLanguage: ['ja'],
      ),
    );
    await advance();
    expect(
      find.widgetWithText(QuickFilterMenu<String>, 'Custom'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(QuickFilterMenu<String>, 'Custom'));
    await advance();
    await tester.tap(find.text('Manga').last);
    await advance();
    final filters = search.calls.last.$2;
    expect(filters.type, ['manga']);
    expect(filters.typeNot, isEmpty);
    expect(
      [
        filters.tag,
        filters.publisher,
        filters.publishedYearLower,
        filters.originalLanguage,
      ],
      [
        ['7'],
        ['35'],
        2001,
        ['ja'],
      ],
    );
    final browse = tester.state<BrowseScreenState>(find.byType(BrowseScreen));
    browse.enterSearchMode();
    await advance();
    expect(browse.searchFocusNode.hasFocus, isTrue);
    expect(browse.controller.isLoading, isFalse);
    expect(find.byType(EntryListItem), findsWidgets);
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/series_222_cover.jpg'),
        tester.element(find.byType(BrowseScreen)),
      ),
    );
    await advance();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(
      tester
          .widgetList<RawImage>(find.byType(RawImage))
          .any((row) => row.image != null),
      isTrue,
    );
    await captureReviewWidget(tester, 'r1-desktop-browse');
    await tester.tap(find.text('Mix'));
    await advance();
    expect(panel.hitTestable(), findsNothing);
    await tester.tap(find.text('Search'));
    await advance();
    expect(tester.widget<DesktopFilterPanel>(panel).filters.type, ['manga']);
  });

  test(
    'catalogue drops a slow query and invalidates append across chart changes',
    () async {
      final controller = BrowseController(catalogue: true);
      addTearDown(controller.dispose);
      Series item(int id) => Series.fromJson({
        'id': id,
        'state': 'active',
        'title': 'Title $id',
        'type': 'manga',
        'content_rating': 'safe',
      });
      final oldQuery = Completer<CataloguePage>();
      final oldAppend = Completer<CataloguePage>();
      var fail = true;
      search.respond = (query, page) async {
        if (query == 'A') return oldQuery.future;
        if (controller.chart == 'trending_30d' && page == 2) {
          return oldAppend.future;
        }
        if (page == 2 && fail) throw StateError('fixture failed append');
        if (page == 2) {
          return (items: [item(2), item(3)], count: 3, nextPage: 3);
        }
        return (items: [item(2)], count: 3, nextPage: 2);
      };
      controller.updateSearchQuery('A');
      controller.setCatalogueActive(true);
      final requestA = controller.searchSeries();
      await Future<void>.delayed(Duration.zero);
      controller.updateSearchQuery('B');
      await controller.searchSeries();
      oldQuery.complete((items: [item(1)], count: 1, nextPage: null));
      await requestA;
      expect(controller.seriesResults.map((row) => row.id), ['2']);
      controller.setChart('trending_30d');
      await controller.searchSeries();
      final append = controller.loadMoreResults();
      await Future<void>.delayed(Duration.zero);
      controller.setChart('latest');
      await controller.searchSeries();
      oldAppend.complete((items: [item(1)], count: 1, nextPage: null));
      await append;
      expect(controller.seriesResults.map((row) => row.id), ['2']);
      await controller.loadMoreResults();
      expect(controller.error, isNotNull);
      expect(controller.nextPage, 2);
      fail = false;
      await controller.loadMoreResults();
      expect(controller.seriesResults.map((row) => row.id), ['2', '3']);
      expect(search.calls.reversed.take(2).map((call) => (call.$3, call.$4)), [
        ('latest', 2),
        ('latest', 2),
      ]);
    },
  );

  test(
    'catalogue drops visible and held append rows when content eligibility narrows',
    () async {
      final settings = SettingsManager();
      await settings.setContentPreferences(['safe', 'suggestive']);
      final controller = BrowseController(catalogue: true);
      addTearDown(controller.dispose);
      Series row(int id, String rating) => Series.fromJson({
        'id': id,
        'title': 'Title $id',
        'state': 'active',
        'type': 'manga',
        'content_rating': rating,
      });
      final oldAppend = Completer<CataloguePage>();
      final replacement = Completer<CataloguePage>();
      search.respond = (_, page) async {
        if (search.calls.last.$5.contains('suggestive')) {
          if (page == 2) return oldAppend.future;
          return (items: [row(1, 'suggestive')], count: 2, nextPage: 2);
        }
        if (page == 1) return replacement.future;
        expect(page, 4);
        return (items: [row(4, 'safe')], count: 2, nextPage: null);
      };
      controller.setCatalogueActive(true);
      await controller.searchSeries();
      expect(controller.seriesResults.map((item) => item.id), ['1']);
      final generation = controller.resultsGeneration;
      final append = controller.loadMoreResults();
      expect(search.calls.last.$4, 2);

      final save = settings.setContentPreferences(['safe']);
      expect(controller.resultsGeneration, greaterThan(generation));
      expect(controller.seriesResults, isEmpty);
      await save;
      expect(search.calls.last.$5, {'safe'});
      expect(search.calls.last.$4, 1);
      final refreshed = controller.searchSeries();
      replacement.complete((items: [row(3, 'safe')], count: 2, nextPage: 4));
      await refreshed;
      oldAppend.complete((
        items: [row(2, 'suggestive')],
        count: 2,
        nextPage: 3,
      ));
      await append;
      expect(controller.seriesResults.map((item) => item.id), ['3']);
      expect(controller.nextPage, 4);
      await controller.loadMoreResults();
      expect(controller.seriesResults.map((item) => item.id), ['3', '4']);
      expect(controller.nextPage, isNull);
      expect(search.calls.last.$5, {'safe'});
      expect(search.calls.map((call) => call.$4), [1, 2, 1, 4]);
    },
  );

  test(
    'catalogue combines filter and exclusion changes and fails closed when the grant changes',
    () async {
      final auth = getIt<ProfileAuthService>() as MockProfileAuthService;
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const first = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      const second = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      Future<LibraryCacheLease> activate(String id) => db.ownedLibraryDao
          .activate(VerifiedLibraryOwner.fromVerifiedAccountId(id));
      auth.replace(await activate(first), read: true);
      final controller = BrowseController(catalogue: true);
      addTearDown(controller.dispose);
      controller.setCatalogueActive(true);
      await controller.searchSeries();
      search.calls.clear();
      final old = Completer<CataloguePage>();
      search.respond = (_, _) => old.future;
      controller.updateFilters(SearchFilters(type: ['novel']));
      await SettingsManager().setHideLibrarySeriesInBrowse(true);
      expect(search.calls, hasLength(1));
      expect(search.calls.single.$2.type, ['novel']);
      expect(search.calls.single.$6, first);
      final lease = await activate(second);
      auth.replace(lease, read: false);
      await controller.searchSeries();
      expect(controller.exclusionUnavailable, isTrue);
      expect(search.calls, hasLength(1));
      old.complete((
        items: [
          Series.fromJson({'id': 1, 'title': 'Old', 'state': 'active'}),
        ],
        count: 1,
        nextPage: null,
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.seriesResults, isEmpty);
      search.respond = null;
      auth.replace(lease, read: true);
      await controller.searchSeries();
      expect(search.calls.last.$6, second);
      expect(controller.seriesResults, isNotEmpty);
    },
  );

  testWidgets(
    'empty catalogue pages follow server continuation to visible rows',
    (tester) async {
      search.respond = (_, page) async => page < 3
          ? (items: <Series>[], count: null, nextPage: page + 1)
          : (
              items: [
                Series.fromJson({
                  'id': 3,
                  'title': 'Continued title',
                  'state': 'active',
                  'content_rating': 'safe',
                }),
              ],
              count: null,
              nextPage: null,
            );
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();
      expect(search.calls.map((call) => call.$4), [1, 2, 3]);
      expect(find.text('Continued title'), findsOneWidget);
    },
  );

  testWidgets(
    'Browse starts with contextual search hidden and a queryless catalogue',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      search.cover = 'assets/branding/eirenyu/runtime/symbol_512.png';
      await tester.pumpWidget(createWidgetUnderTest());

      await tester.pumpAndSettle();
      expect(find.byType(BrowseShortcuts), findsNothing);
      expect(find.byIcon(Icons.more_vert), findsNothing);
      expect(find.byType(MBSearchBar), findsNothing);
      final launcher = find.byType(FloatingSearchAction);
      expect(launcher.hitTestable(), findsOneWidget);
      await tester.runAsync(
        () => precacheImage(
          AssetImage(search.cover),
          tester.element(find.byType(BrowseScreen)),
        ),
      );
      await tester.pumpAndSettle();
      final controls = find.text('Format');
      final closedY = tester.getTopLeft(controls).dy;
      await captureReviewWidget(tester, 's72-browse-search-closed');
      await tester.tap(launcher);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 95));
      expect(find.byType(MBSearchBar), findsOneWidget);
      final field = tester.widget<MBSearchBar>(find.byType(MBSearchBar));
      expect(tester.getTopLeft(controls).dy, greaterThan(closedY));
      await captureReviewWidget(tester, 's72-browse-search-opening-95ms');
      await tester.pumpAndSettle();
      expect(
        tester.widget<MBSearchBar>(find.byType(MBSearchBar)).controller,
        same(field.controller),
      );
      expect(find.byType(MBSearchBar), findsOneWidget);
      expect(
        tester.widget<MBSearchBar>(find.byType(MBSearchBar)).showFilterButton,
        isFalse,
      );
      expect(
        tester.widget<MBSearchBar>(find.byType(MBSearchBar)).onScanTap,
        isNotNull,
      );
      expect(find.byType(EntryListItem), findsWidgets);
      expect(search.calls.single.$1, isEmpty);
      expect(search.calls.single.$3, 'popularity_asc');
      await tester.runAsync(
        () => precacheImage(
          AssetImage(search.cover),
          tester.element(find.byType(BrowseScreen)),
        ),
      );
      await tester.pumpAndSettle();
      await captureReviewWidget(tester, 's72-browse-search-open');
      final openY = tester.getTopLeft(controls).dy;
      await tester.tap(launcher);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 145));
      final closingY = tester.getTopLeft(controls).dy;
      expect(closingY, allOf(greaterThan(closedY), lessThan(openY)));
      await captureReviewWidget(tester, 's72-browse-search-closing-145ms');
      await tester.tap(launcher);
      await tester.pumpAndSettle();
      expect(
        tester.widget<MBSearchBar>(find.byType(MBSearchBar)).controller,
        same(field.controller),
      );
      await tester.pumpWidget(createWidgetUnderTest(dark: false));
      await tester.pumpAndSettle();
      await captureReviewWidget(tester, 's71-browse-light-search');
    },
  );

  testWidgets('Typing in search bar updates state', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(createWidgetUnderTest());

    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingSearchAction));
    await tester.pumpAndSettle();
    final searchField = find.byType(TextField);
    expect(tester.widget<TextField>(searchField).focusNode?.hasFocus, isTrue);
    await tester.enterText(searchField, 'One Piece');
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(find.text('One Piece'), findsOneWidget);
    expect(search.calls.last.$1, 'One Piece');
    expect(search.calls.last.$3, 'relevance_desc');
    expect(
      tester.widget<MBSearchBar>(find.byType(MBSearchBar)).suggestionsAllowed,
      isFalse,
    );
    expect(find.byType(EntryListItem), findsWidgets);
    expect(find.text('One Piece match 1'), findsOneWidget);
    await captureReviewWidget(tester, 's71-browse-relevance');
    await tester.tap(find.text('Mix'));
    await tester.pumpAndSettle();
    expect(find.byType(MixScreen), findsOneWidget);
    expect(find.byType(FloatingSearchAction).hitTestable(), findsNothing);
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    expect(find.text('One Piece'), findsOneWidget);
    expect(search.calls, hasLength(2));
  });

  testWidgets(
    'Trending period is conditional and sends the selected server sort',
    (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();
      expect(find.text('7 days'), findsNothing);
      await tester.tap(find.widgetWithText(QuickFilterMenu<String>, 'Format'));
      await tester.pumpAndSettle();
      await captureReviewWidget(tester, 'stage7-format-dropdown');
      await tester.tap(find.text('Any').last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(QuickFilterMenu<String>, 'Most Popular'),
      );
      await tester.pumpAndSettle();
      await captureReviewWidget(tester, 'stage7-charts-dropdown');
      await tester.tap(find.text('Trending').last);
      await tester.pumpAndSettle();
      expect(search.calls.last.$3, 'trending_7d');
      await captureReviewWidget(tester, 'stage7-trending-period');
      await tester.tap(find.widgetWithText(QuickFilterMenu<String>, '7 days'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 days'));
      await tester.pumpAndSettle();
      expect(search.calls.last.$3, 'trending_30d');
      expect(find.text('Clear filters'), findsOneWidget);
      await captureReviewWidget(tester, 's71-browse-active-clear');
    },
  );

  test(
    'text relevance and filter reset keep independent catalogue ordering',
    () async {
      final controller = BrowseController(catalogue: true);
      addTearDown(controller.dispose);
      controller.setCatalogueActive(true);
      await controller.searchSeries();
      controller.setChart('score_desc');
      await controller.searchSeries();
      controller.updateSearchQuery('Monster');
      await controller.searchSeries();
      expect(search.calls.last.$3, 'relevance_desc');
      controller.setChart('trending_30d');
      await controller.searchSeries();
      expect(search.calls.last.$3, 'trending_30d');
      controller.updateFilters(SearchFilters(type: ['manga']));
      await controller.searchSeries();
      final before = search.calls.length;
      controller.clearFilters();
      await controller.searchSeries();
      expect(search.calls.length, before + 1);
      expect(search.calls.last.$1, 'Monster');
      expect(search.calls.last.$2.isEmpty, isTrue);
      expect(search.calls.last.$3, 'relevance_desc');
      controller.updateSearchQuery('');
      await controller.searchSeries();
      expect(search.calls.last.$3, 'score_desc');
    },
  );

  testWidgets('detailed Library exclusion remains a draft until Apply', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final applied = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(showTooltips: true, palette: EirenYuPalette.dark),
        builder: (_, child) =>
            RepaintBoundary(key: reviewCaptureKey, child: child),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('Open filters'),
              onPressed: () => SearchFilterSheetLauncher.show(
                context,
                initialFilters: SearchFilters(),
                onApply: (_) {},
                localCategories: (genres: [], tags: []),
                exclusion: (
                  selected: false,
                  available: true,
                  onApply: applied.add,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open filters'));
    await tester.pumpAndSettle();
    await captureReviewWidget(tester, 'stage7-detailed-filters');
    final option = find.text('Exclude My Library');
    if (option.evaluate().isEmpty) {
      await tester.scrollUntilVisible(option, 300);
    } else {
      await tester.ensureVisible(option);
    }
    await tester.pumpAndSettle();
    expect(option.hitTestable(), findsOneWidget);
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(applied, isEmpty);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await captureReviewWidget(tester, 'stage7-detailed-exclude-library');
    await tester.tap(find.text('APPLY'));
    await tester.pumpAndSettle();
    expect(applied, [true]);
    expect(option, findsNothing);
  });

  testWidgets(
    'restricted content requires confirmation and keeps the blur setting',
    (tester) async {
      final settings = SettingsManager();
      await settings.setContentPreferences(['safe']);
      await settings.setBlurredContentRatings(['erotica']);
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();
      final controller = tester
          .state<BrowseScreenState>(find.byType(BrowseScreen))
          .controller;
      controller.updateFilters(
        SearchFilters(
          contentRating: ['safe', 'suggestive'],
          contentRatingNot: ['erotica'],
          originalLanguage: ['ja'],
        ),
      );
      await tester.pumpAndSettle();
      final before = search.calls.length;
      await tester.tap(find.widgetWithText(QuickFilterMenu<String>, 'Custom'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Erotica'));
      await tester.pumpAndSettle();
      expect(find.text('Content restricted'), findsOneWidget);
      expect(find.byType(EntryListItem), findsNothing);
      expect(search.calls, hasLength(before));
      expect(controller.currentFilters.contentRatingNot, isEmpty);
      await captureReviewWidget(tester, 'stage7-browse-restricted');
      await tester.tap(find.text('Enable Erotica'));
      await tester.pumpAndSettle();
      await captureReviewWidget(tester, 'stage7-browse-restricted-confirm');
      await tester.tap(find.text('Keep disabled'));
      await tester.pumpAndSettle();
      expect(settings.contentPreferences, ['safe']);
      await tester.tap(find.text('Enable Erotica'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable selected ratings'));
      await tester.pumpAndSettle();
      expect(search.calls.last.$5, {'erotica'});
      expect(settings.contentPreferences, ['safe', 'erotica']);
      expect(settings.blurredContentRatings, ['erotica']);
      await tester.tap(find.widgetWithText(QuickFilterMenu<String>, 'Erotica'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Any').last);
      await tester.pumpAndSettle();
      expect(controller.currentFilters.contentRating, isEmpty);
      expect(controller.currentFilters.originalLanguage, ['ja']);
    },
  );
}
