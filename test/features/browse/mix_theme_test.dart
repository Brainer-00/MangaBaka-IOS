import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoContextMenuAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/database/database.dart'
    show AppDatabase, LibraryCacheLease, VerifiedLibraryOwner;
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/catalogue_chart_colors.dart';
import 'package:mangabaka_app/core/theme/theme_presets.dart';
import 'package:mangabaka_app/features/browse/controllers/mix_controller.dart';
import 'package:mangabaka_app/features/browse/models/mix_result.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/screens/mix_screen.dart';
import 'package:mangabaka_app/features/browse/services/mix_service.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_dna_section.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_options_section.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_results_sliver.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_seed_section.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_state_views.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/profile/models/mb_profile.dart';
import 'package:mangabaka_app/features/series/models/autocomplete_series_result.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/features/series/widgets/series_cover_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/review_capture.dart';

class _MixService extends Fake implements MixService {
  int requests = 0;
  MixResult Function(int page, SearchFilters? filters)? resultForPage;
  final requestedPages = <int>[];

  @override
  Future<MixResult> fetchMix({
    required List<int> seriesIds,
    int limit = 24,
    int page = 1,
    MixPopularity popularity = MixPopularity.balanced,
    SearchFilters? filters,
    List<String>? contentRating,
    List<String>? notContentRating,
    bool strict = true,
    String? blendUserId,
    String? excludeUserLibrary,
  }) async {
    requests++;
    requestedPages.add(page);
    if (resultForPage case final fixture?) return fixture(page, filters);
    return const MixResult(series: [], dna: [], seedCount: 1);
  }

  @override
  Future<List<AutocompleteSeriesResult>> fetchSeedSuggestions(
    List<int> seriesIds,
  ) async => const [
    AutocompleteSeriesResult(id: 3, title: 'Suggested', thumbnailUrl: ''),
  ];
}

class _LoggedOutAuth extends Fake implements ProfileAuthService {
  @override
  bool get isLoggedIn => false;
  @override
  LibraryCacheLease? get libraryLease => null;
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

class _LoggedInAuth extends _LoggedOutAuth {
  _LoggedInAuth(this.libraryLease);

  @override
  final LibraryCacheLease libraryLease;
  @override
  bool get isLoggedIn => true;
  @override
  bool get canReadLibrary => true;
  @override
  int get sessionGeneration => 1;
  @override
  int get libraryAuthorizationGeneration => 1;
  @override
  MbProfile get cachedProfile =>
      MbProfile(id: libraryLease.owner.id, role: 'user', scopes: []);
}

class _SeedCatalogue extends Fake implements SeriesSearchService {
  final pages = <int>[];

  @override
  Future<({List<Series> items, int? count, int? nextPage})> searchCatalogue({
    required String query,
    required SearchFilters filters,
    required String sortBy,
    required int page,
    required Set<String> allowedRatings,
    String? excludeUserId,
  }) async {
    expect(query, 'moon');
    expect(sortBy, 'relevance_desc');
    pages.add(page);
    return (
      items: [
        for (var index = (page - 1) * 16 + 1; index <= page * 16; index++)
          Series.fromJson({
            'id': index,
            'title': 'Moon Archive ${index.toString().padLeft(2, '0')}',
            'state': 'active',
            'type': 'manga',
            'year': '2024',
            'content_rating': 'safe',
          }),
      ],
      count: 32,
      nextPage: page == 1 ? 2 : null,
    );
  }
}

Series _series(int id) => Series.fromJson({
  'id': '$id',
  'title': 'Seed $id',
  'content_rating': 'safe',
});

Widget _app(MbPalette colors, Widget child) => MaterialApp(
  theme: AppTheme.build(showTooltips: true, palette: colors),
  themeAnimationDuration: Duration.zero,
  home: Scaffold(body: child),
);

BoxDecoration _box(Container container) =>
    container.decoration! as BoxDecoration;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _MixService service;

  setUp(() async {
    await resetServiceLocator();
    getIt.registerSingleton<LoggingService>(LoggingService());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => '.',
        );
    SharedPreferences.setMockInitialValues({});
    SettingsManager.resetForTesting();
    await SettingsManager().init();
    service = _MixService();
    getIt.registerSingleton<MixService>(service);
    getIt.registerSingleton<ProfileAuthService>(_LoggedOutAuth());
  });

  final palettes = <MbPalette>[
    EirenYuPalette.dark,
    EirenYuPalette.light,
    ThemePresets.byId('nord')!.dark!,
    ThemePresets.byId('catppuccin')!.light!,
    EirenYuPalette.dark.withAccent(const Color(0xFF808080)),
  ];

  testWidgets(
    'both Mix switches paint intermediate frames without remounting',
    (tester) async {
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final lease = await tester.runAsync(
        () => database.ownedLibraryDao.activate(
          VerifiedLibraryOwner.fromVerifiedAccountId(
            'deafb123-1111-4444-8888-aaaaaaaaaaaa',
          ),
        ),
      );
      await getIt.unregister<ProfileAuthService>();
      getIt.registerSingleton<ProfileAuthService>(_LoggedInAuth(lease!));
      await tester.pumpWidget(_app(EirenYuPalette.dark, const MixScreen()));
      final switches = find.byType(Switch);
      for (var i = 0; i < 2; i++) {
        final control = switches.at(i);
        final state = tester.element(control);
        double paintedPosition() =>
            (tester
                        .widget<CustomPaint>(
                          find.descendant(
                            of: control,
                            matching: find.byWidgetPredicate(
                              (widget) =>
                                  widget is CustomPaint &&
                                  widget.painter is ToggleablePainter,
                            ),
                          ),
                        )
                        .painter!
                    as ToggleablePainter)
                .position
                .value;
        for (final enabled in [true, false]) {
          await tester.tap(control);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 70));
          expect(tester.element(control), same(state));
          expect(tester.widget<Switch>(control).value, enabled);
          expect(paintedPosition(), inExclusiveRange(0.0, 1.0));
          await tester.pump(const Duration(milliseconds: 350));
          expect(paintedPosition(), enabled ? 1 : 0);
        }
      }
    },
  );

  testWidgets('Mix cover long press opens actions without navigating', (
    tester,
  ) async {
    await tester.runAsync(LocalizationService().init);
    addTearDown(LocalizationService.resetForTesting);
    final suggestion = Series.fromJson({
      'id': 15,
      'title': 'Mix fixture',
      'state': 'active',
      'content_rating': 'safe',
    });
    service.resultForPage = (_, _) =>
        MixResult(series: [suggestion], dna: [], seedCount: 1);
    final controller = MixController()..addSeed(_series(2));
    addTearDown(controller.dispose);
    final opens = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(
          showTooltips: true,
          palette: EirenYuPalette.dark,
        ).copyWith(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (_, _) => CustomScrollView(
              slivers: [
                MixResultsSliver(
                  controller: controller,
                  l10n: LocalizationService(),
                  onSeriesTap: (series) => opens.add(series.id),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final cover = find.byType(SeriesCoverActions).hitTestable();
    await tester.tap(cover);
    await tester.pumpAndSettle();
    expect(opens, ['15']);
    final touch = await tester.startGesture(tester.getCenter(cover));
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pumpAndSettle();
    await touch.up();
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoContextMenuAction), findsWidgets);
    expect(opens, ['15']);
    await tester.tap(
      find.widgetWithText(CupertinoContextMenuAction, 'View details'),
    );
    await tester.pumpAndSettle();
    expect(opens, ['15', '15']);
  });

  testWidgets(
    'Mix screen follows palette and retains popularity across layouts',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final palette = ValueNotifier<MbPalette>(palettes.first);
      addTearDown(palette.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<MbPalette>(
          valueListenable: palette,
          builder: (_, colors, _) => _app(colors, const MixScreen()),
        ),
      );

      await tester.tap(find.byTooltip('mix_popularity_balanced'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('mix_popularity_strong').last);
      await tester.pumpAndSettle();

      for (final colors in palettes) {
        palette.value = colors;
        await tester.pump();
        final mixScaffold = tester.widget<Scaffold>(
          find.descendant(
            of: find.byType(MixScreen),
            matching: find.byType(Scaffold),
          ),
        );
        expect(mixScaffold.backgroundColor, colors.background);
        expect(tester.widget<Text>(find.text('MIX')).style!.color, colors.text);
        expect(find.byTooltip('mix_popularity_strong'), findsOneWidget);
        expect(find.byType(MixEmptyState), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      expect(service.requests, 0);
      tester.view.physicalSize = const Size(700, 320);
      await tester.pump();
      expect(
        tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
        palette.value.background,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Mix seed picker keeps query, scroll and selection after keyboard dismissal',
    (tester) async {
      await tester.runAsync(() async {
        await LocalizationService().init();
        await loadReviewFonts();
      });
      addTearDown(LocalizationService.resetForTesting);
      final catalogue = _SeedCatalogue();
      getIt.registerSingleton<SeriesSearchService>(catalogue);
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            showTooltips: true,
            palette: EirenYuPalette.dark,
          ),
          builder: (_, child) =>
              RepaintBoundary(key: reviewCaptureKey, child: child),
          home: const MixScreen(),
        ),
      );
      await captureReviewWidget(tester, 's72-mix-empty');
      await tester.tap(find.text('Add seed series'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      await tester.enterText(field, 'moon');
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      final list = find.byType(ListView);
      final controller = tester.widget<ListView>(list).controller!;
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.text('Moon Archive 01'), findsOneWidget);
      await captureReviewWidget(tester, 's72-mix-picker-keyboard-insets');
      await tester.drag(list, const Offset(0, -310));
      await tester.pumpAndSettle();
      final beforeInsetChange = controller.offset;
      expect(beforeInsetChange, greaterThan(0));
      expect(tester.testTextInput.isVisible, isFalse);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(controller.offset, beforeInsetChange);
      expect(tester.widget<TextField>(field).controller!.text, 'moon');
      expect(catalogue.pages, [1]);
      await captureReviewWidget(tester, 's72-mix-picker-dismissed-keyboard');
      final row = find.text('Moon Archive 08');
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Moon Archive 08'), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Moon Archive 08'))
            .selected,
        isTrue,
      );
      await tester.fling(list, const Offset(0, -1100), 1800);
      await tester.pumpAndSettle();
      expect(catalogue.pages, [1, 2]);
      final nextRow = find.text('Moon Archive 32');
      await tester.scrollUntilVisible(
        nextRow,
        230,
        scrollable: find.descendant(
          of: list,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(nextRow);
      await tester.pumpAndSettle();
      expect(find.text('2 / 25'), findsOneWidget);
      await captureReviewWidget(tester, 's72-mix-picker-multiple-seeds');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Moon Archive 08'), findsOneWidget);
      expect(find.text('Moon Archive 32'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop Mix sorts the entire five-page window and resets filters',
    (tester) async {
      await tester.runAsync(() async {
        await LocalizationService().init();
        await loadReviewFonts();
      });
      addTearDown(LocalizationService.resetForTesting);
      getIt.registerSingleton<SeriesSearchService>(_SeedCatalogue());
      service.resultForPage = (page, filters) => MixResult(
        series: [
          for (var index = (page - 1) * 24 + 1; index <= page * 24; index++)
            if (filters?.type.isEmpty != false || index.isEven)
              Series.fromJson({
                'id': 100 + index,
                'title': 'Mix series $index',
                'type': index.isEven ? 'novel' : 'manga',
                'state': 'active',
                'content_rating': 'safe',
                'rating': (index / 1.2).toStringAsFixed(2),
              }),
        ],
        dna: const [
          MixDnaTag(tagId: 1, name: 'Mystery', weight: 50),
          MixDnaTag(tagId: 2, name: 'Adventure', weight: 24),
          MixDnaTag(tagId: 3, name: 'Folklore', weight: 13),
          MixDnaTag(tagId: 4, name: 'Friendship', weight: 8),
          MixDnaTag(tagId: 5, name: 'Travel', weight: 3),
          MixDnaTag(tagId: 6, name: 'School Life', weight: 1),
          MixDnaTag(tagId: 7, name: 'Found Family', weight: 1),
        ],
        seedCount: 1,
        nextPage: page == 5 ? null : page + 1,
        total: filters?.type.isEmpty != false ? 120 : 60,
      );
      tester.view.physicalSize = const Size(1180, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final palette = ValueNotifier(EirenYuPalette.dark);
      addTearDown(palette.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<MbPalette>(
          valueListenable: palette,
          builder: (_, colors, _) => MaterialApp(
            theme: AppTheme.build(showTooltips: true, palette: colors),
            themeAnimationDuration: Duration.zero,
            builder: (_, child) =>
                RepaintBoundary(key: reviewCaptureKey, child: child),
            home: const MixScreen(),
          ),
        ),
      );
      await tester.tap(find.text('Add seed series'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'moon');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Moon Archive 01'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('24 loaded'), findsNothing);

      await tester.tap(find.byTooltip('Balanced'));
      await tester.pumpAndSettle();
      for (final option in ['Off', 'Light', 'Balanced', 'Strong']) {
        expect(find.text(option), findsWidgets);
      }
      await captureReviewWidget(tester, 's72-mix-popularity-menu');
      await tester.tap(find.text('Strong').last);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Strong'), findsOneWidget);

      await tester.tap(find.byTooltip('Best Match'));
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .text(LocalizationService().translate('mix_sort_highest_rated'))
            .last,
      );
      await tester.pumpAndSettle();
      expect(service.requestedPages.toSet(), {1, 2, 3, 4, 5});
      expect(find.text('120 loaded'), findsNothing);
      expect(find.byKey(const ValueKey('mix_220')), findsOneWidget);
      await captureReviewWidget(tester, 's72-desktop-mix-full-sort-dark');
      palette.value = EirenYuPalette.light;
      await tester.pumpAndSettle();
      await captureReviewWidget(tester, 's72-desktop-mix-full-sort-light');

      await tester.tap(find.byTooltip('Format'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Novel').last);
      await tester.pumpAndSettle();
      expect(find.text('60 loaded'), findsNothing);
      expect(find.text('Clear filters'), findsOneWidget);
      await captureReviewWidget(tester, 's72-mix-active-filters');
      final clear = find.text('Clear filters');
      await tester.ensureVisible(clear);
      await tester.pumpAndSettle();
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Best Match'), findsOneWidget);
      expect(find.text('Moon Archive 01'), findsOneWidget);
      expect(find.byTooltip('Strong'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('DNA uses one bar with stable colors and normalized shares', (
    tester,
  ) async {
    const dna = [
      MixDnaTag(tagId: 1, name: 'Fantasy', weight: 1),
      MixDnaTag(tagId: 2, name: 'Drama', weight: .8),
      MixDnaTag(tagId: 3, name: 'Mystery', weight: .6),
      MixDnaTag(tagId: 4, name: 'Action', weight: .4),
      MixDnaTag(tagId: 5, name: 'Comedy', weight: .2),
      MixDnaTag(tagId: 6, name: 'Adventure', weight: .1),
    ];
    final remaining = CatalogueChartColors.categorical.toList();
    final pigments = [
      for (final tag in dna) remaining.removeAt(tag.tagId % remaining.length),
    ];
    for (final colors in palettes) {
      await tester.pumpWidget(
        _app(
          colors,
          SingleChildScrollView(
            child: MixDnaSection(dna: dna, l10n: LocalizationService()),
          ),
        ),
      );
      final bar = find.byKey(const ValueKey('mix-dna-segments'));
      expect(bar, findsOneWidget);
      final segments = tester
          .widgetList<ColoredBox>(
            find.descendant(of: bar, matching: find.byType(ColoredBox)),
          )
          .map((box) => box.color)
          .toList();
      expect(segments.toSet(), hasLength(dna.length));
      expect(segments, [
        for (final color in pigments)
          MbPalette.ensureContrast(color, colors.surface, minimum: 3),
      ]);
      expect(
        segments.every(
          (color) => MbPalette.contrastRatio(color, colors.surface) >= 3,
        ),
        isTrue,
      );
      expect(find.text('Fantasy 32.3%'), findsOneWidget);
      expect(find.text('Adventure 3.2%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'options keep readable access state and themed disabled switches',
    (tester) async {
      final controller = MixController();
      addTearDown(controller.dispose);
      for (final colors in palettes) {
        await tester.pumpWidget(
          _app(
            colors,
            SingleChildScrollView(
              child: MixOptionsSection(
                controller: controller,
                l10n: LocalizationService(),
              ),
            ),
          ),
        );
        final disabled = tester.widget<Text>(
          find.text('mix_library_unavailable').first,
        );
        final card = tester.widget<Container>(
          find
              .descendant(
                of: find.byType(MixOptionsSection),
                matching: find.byType(Container),
              )
              .first,
        );
        expect(_box(card).color, colors.surface);
        expect(
          MbPalette.contrastRatio(disabled.style!.color!, colors.surface),
          greaterThanOrEqualTo(4.5),
        );
        final switches = tester
            .widgetList<Switch>(find.byType(Switch))
            .toList();
        expect(switches[1].onChanged, isNull);
        expect(switches[0].onChanged, isNull);
        expect(
          SwitchTheme.of(
            tester.element(find.byType(Switch).first),
          ).trackColor!.resolve({WidgetState.selected}),
          colors.accent,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('seed picker launch, removal and states stay themed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = MixController();
    addTearDown(controller.dispose);
    controller.addSeed(_series(1));
    controller.addSeed(_series(2));
    await tester.runAsync(
      () async => await Future<void>.delayed(Duration.zero),
    );
    var added = 0;
    for (final colors in [EirenYuPalette.dark, EirenYuPalette.light]) {
      await tester.pumpWidget(
        _app(
          colors,
          SingleChildScrollView(
            child: MixSeedSection(
              controller: controller,
              l10n: LocalizationService(),
              onSeedTap: (_) {},
              onPickSeeds: () => added++,
            ),
          ),
        ),
      );
      expect(find.text('Seed 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.text('mix_add_seed'));
    expect(added, 1);
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    expect(controller.seeds.map((seed) => seed.id), ['2']);

    for (final colors in palettes) {
      await tester.pumpWidget(
        _app(
          colors,
          Column(
            children: [
              Expanded(child: MixEmptyState(l10n: LocalizationService())),
              Expanded(child: MixLoadingState(l10n: LocalizationService())),
              Expanded(child: MixNoResultsState(l10n: LocalizationService())),
            ],
          ),
        ),
      );
      final spinner = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator).first,
      );
      expect(
        MbPalette.contrastRatio(spinner.color!, colors.background),
        greaterThanOrEqualTo(3),
      );
      expect(tester.takeException(), isNull);
    }
    var retries = 0;
    for (final colors in palettes) {
      await tester.pumpWidget(
        _app(
          colors,
          MixErrorState(l10n: LocalizationService(), onRetry: () => retries++),
        ),
      );
      final retry = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
      expect(
        MbPalette.contrastRatio(
          retry.style!.foregroundColor!.resolve({})!,
          retry.style!.backgroundColor!.resolve({})!,
        ),
        greaterThanOrEqualTo(4.5),
      );
      await tester.tap(find.byType(ElevatedButton));
      expect(tester.takeException(), isNull);
    }
    expect(retries, palettes.length);
  });
}
