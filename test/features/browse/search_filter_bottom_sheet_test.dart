import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/published_filter_dialog.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/publisher_filter_dialog.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_search_service.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/chapter_volume_filter_dialog.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/search_filter_details_section.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/search_filter_bottom_sheet.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/features/series/services/metadata_service.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_presets.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/filter_list_dialog.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/filter_list_item.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/licensed_status_dialog.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/sort_selection_dialog.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/tri_state_chip.dart';
import 'package:mangabaka_app/features/browse/widgets/search/search_filter_sheet_launcher.dart';
import 'package:mangabaka_app/core/widgets/design/mb_badge.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';

class MockSeriesSearchService extends Fake implements SeriesSearchService {
  @override
  Future<List<Map<String, dynamic>>> getGenres() async => [
    {'label': 'Action', 'value': 'action'},
    {'label': 'Comedy', 'value': 'comedy'},
  ];
  @override
  Future<List<Map<String, dynamic>>> getTags() async => [];
}

class MockMetadataService extends Fake implements MetadataService {
  @override
  String getGenreLabel(String value) => value;
  @override
  String getTagName(int id) => 'Tag $id';
}

void main() {
  setUp(() async {
    await resetServiceLocator();
    getIt.registerSingleton<LoggingService>(LoggingService());
    getIt.registerSingleton<SeriesSearchService>(MockSeriesSearchService());
    getIt.registerSingleton<MetadataService>(MockMetadataService());
  });

  Widget createWidgetUnderTest() {
    return MaterialApp(
      home: Scaffold(
        body: SearchFilterBottomSheet(
          initialFilters: SearchFilters(),
          onApply: (_) {},
        ),
      ),
    );
  }

  test(
    'catalogue language list stores valid Unicode and unknown codes remain readable',
    () async {
      final en =
          jsonDecode(await rootBundle.loadString('assets/lang/en.json')) as Map;
      final labels = en['strings'] as Map;
      expect(labels['filter_language_mi'], 'M\u0101ori');
      for (final item in labels.entries.where(
        (item) => item.key.toString().startsWith('filter_language_'),
      )) {
        expect(
          (item.value as String).runes,
          isNot(contains(0xfffd)),
          reason: item.key.toString(),
        );
      }
      expect(
        filterLanguageLabel(LocalizationService(), 'new-Latn'),
        'new-Latn',
      );
    },
  );

  testWidgets('shared catalogue rows align at large text on a narrow screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SearchFilterDetailsSection(
              filters: SearchFilters(availableLanguage: ['unknown-Latn']),
              onFiltersChanged: (_) {},
              l10n: LocalizationService(),
            ),
          ),
        ),
      ),
    );
    final available = find.text('FILTER_AVAILABLE_LANGUAGE');
    final original = find.text('FILTER_ORIGINAL_LANGUAGE');
    expect(tester.getTopLeft(available).dx, tester.getTopLeft(original).dx);
    expect(
      tester.getTopLeft(find.text('unknown-Latn')).dx,
      tester.getTopLeft(available).dx,
    );
    final chevrons = find.byIcon(Icons.chevron_right_rounded);
    final chevronX = tester.getCenter(chevrons.first).dx;
    for (var i = 1; i < chevrons.evaluate().length; i++) {
      expect(tester.getCenter(chevrons.at(i)).dx, chevronX);
    }
    final published = find.text('FILTER_PUBLISHED');
    await tester.ensureVisible(published);
    await tester.tap(published);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(PublishedFilterDialog),
        matching: find.byType(RangeSlider),
      ),
      findsNWidgets(2),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'chapter and volume bounds keep independent drafts and reject reversed input',
    (tester) async {
      SearchFilters? result;
      final initial = SearchFilters(
        chaptersLower: 5,
        chaptersUpper: 12,
        volumesLower: 2.5,
        volumesUpper: 7,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showDialog<SearchFilters>(
                    context: context,
                    builder: (_) => ChapterVolumeFilterDialog(filters: initial),
                  );
                },
                child: const Text('Open grouped editor'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open grouped editor'));
      await tester.pumpAndSettle();
      Finder inputs() => find.byType(TextFormField);
      expect(inputs(), findsNWidgets(4));
      await tester.enterText(inputs().at(1), '4');
      await tester.tap(find.text('apply'));
      await tester.pumpAndSettle();
      expect(find.text('filter_reversed_bounds'), findsOneWidget);
      await tester.tap(find.text('clear').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('apply'));
      await tester.pumpAndSettle();
      expect(result?.toMap(), {'volumes_lower': 2.5, 'volumes_upper': 7});
      expect(initial.chaptersLower, 5);
    },
  );

  testWidgets(
    'Published keeps independent ranges and converts dates only on apply',
    (tester) async {
      final initial = SearchFilters(
        publishedYearLower: 2022,
        publishedEndUpper: '2024',
      );
      SearchFilters? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showDialog<SearchFilters>(
                    context: context,
                    builder: (_) => PublishedFilterDialog(
                      filters: initial,
                      now: () => DateTime(2026),
                    ),
                  );
                },
                child: const Text('Open Published'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Published'));
      await tester.pumpAndSettle();
      final sliders = find.byType(RangeSlider);
      expect(sliders, findsNWidgets(2));
      expect(tester.widget<RangeSlider>(sliders.first).max, 2027);
      final exact = find.byType(SwitchListTile);
      await tester.ensureVisible(exact);
      await tester.tap(exact);
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      final edited = find.byType(EditableText);
      expect(fields, findsNWidgets(4));
      expect(
        tester.widget<EditableText>(edited.first).controller.text,
        '2022-01-01',
      );
      expect(
        tester.widget<EditableText>(edited.last).controller.text,
        '2024-12-31',
      );
      await tester.ensureVisible(fields.at(1));
      await tester.enterText(fields.at(1), '2020-01-01');
      await tester.tap(find.text('apply'));
      await tester.pumpAndSettle();
      expect(find.text('filter_reversed_bounds'), findsOneWidget);
      final clear = find.text('clear').first;
      await tester.ensureVisible(clear);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      await tester.tap(find.text('apply'));
      await tester.pumpAndSettle();
      expect(result?.toMap(), {'published_end_date_upper': '2024-12-31'});
      expect(initial.publishedYearLower, 2022);
    },
  );

  testWidgets(
    'Published advances slider ceilings and keeps unrestricted dates omitted',
    (tester) async {
      Future<void> show(int year) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PublishedFilterDialog(
              key: ValueKey(year),
              filters: SearchFilters(),
              now: () => DateTime(year),
            ),
          ),
        ),
      );
      for (final year in [2026, 2027]) {
        await show(year);
        final sliders = tester
            .widgetList<RangeSlider>(find.byType(RangeSlider))
            .toList();
        expect(sliders.map((value) => value.max), [year + 1, year + 1]);
        expect(sliders.every((value) => value.values.end == value.max), isTrue);
      }
      expect(
        SearchFilters().toMap().keys.where(
          (key) => key.startsWith('published_'),
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'Publisher suggestions debounce, fence stale responses and apply canonical IDs',
    (tester) async {
      final delayed = Completer<http.Response>();
      final queries = <String>[];
      final service = PublisherSearchService(
        client: MockClient((request) async {
          final query = request.url.queryParameters['q']!;
          queries.add(query);
          if (query == 'no matches') return http.Response('{"data":[]}', 200);
          if (query == 'shu') return delayed.future;
          return http.Response(
            '{"data":[{"id":17,"name":"Current Publisher","series_count":42,"country_of_origin":"JP"}]}',
            200,
          );
        }),
      );
      addTearDown(service.dispose);
      getIt.registerSingleton<PublisherSearchService>(service);
      SearchFilters? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showDialog<SearchFilters>(
                    context: context,
                    builder: (_) => PublisherFilterDialog(
                      filters: SearchFilters(type: ['manga']),
                    ),
                  );
                },
                child: const Text('Open publishers'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open publishers'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      await tester.enterText(field, 'sh');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(field, 'shu');
      await tester.pump(const Duration(milliseconds: 299));
      expect(queries, isEmpty);
      await tester.pump(const Duration(milliseconds: 2));
      expect(queries, ['shu']);
      await tester.enterText(field, 'current');
      await tester.pump(const Duration(milliseconds: 301));
      await tester.pumpAndSettle();
      expect(queries, ['shu', 'current']);
      expect(find.text('Current Publisher'), findsOneWidget);
      expect(find.text('42'), findsOneWidget);
      delayed.complete(
        http.Response('{"data":[{"id":4,"name":"Obsolete Publisher"}]}', 200),
      );
      await tester.pumpAndSettle();
      expect(find.text('Obsolete Publisher'), findsNothing);
      expect(result, isNull);
      await tester.tap(find.text('Current Publisher'));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'no matches');
      await tester.pump(const Duration(milliseconds: 301));
      await tester.pumpAndSettle();
      expect(find.text('filter_publisher_empty'), findsOneWidget);
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      await tester.tap(find.text('apply'));
      await tester.pumpAndSettle();
      expect(result?.toMap(), {
        'type': ['manga'],
        'publisher_id': [17],
      });
    },
  );

  testWidgets(
    'Publisher shows a recoverable failure and ignores a response after Cancel',
    (tester) async {
      final delayed = Completer<http.Response>();
      var calls = 0;
      final service = PublisherSearchService(
        client: MockClient((request) async {
          if (++calls == 1) return http.Response('{"status":500}', 500);
          return delayed.future;
        }),
      );
      addTearDown(service.dispose);
      getIt.registerSingleton<PublisherSearchService>(service);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<SearchFilters>(
                  context: context,
                  builder: (_) =>
                      PublisherFilterDialog(filters: SearchFilters()),
                ),
                child: const Text('Open publishers'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open publishers'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'error search');
      await tester.pump(const Duration(milliseconds: 301));
      await tester.pumpAndSettle();
      expect(find.text('filter_publisher_error'), findsOneWidget);
      await tester.tap(find.text('retry'));
      await tester.pump();
      expect(calls, 2);
      await tester.tap(find.text('cancel'));
      await tester.pumpAndSettle();
      delayed.complete(http.Response('{"data":[]}', 200));
      await tester.pumpAndSettle();
      expect(find.byType(PublisherFilterDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('SearchFilterBottomSheet renders filter sections', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(createWidgetUnderTest());
    await tester.pump(); // Handle metadata loading

    // Check for headers (using translated keys if they aren't translated in tests)
    expect(find.text('FILTERS'), findsOneWidget);
    expect(find.text('SORT_BY'), findsAtLeast(1));
    expect(find.text('GENRES'), findsOneWidget);
    expect(find.text('TAGS'), findsOneWidget);
  });

  testWidgets('Reset button clears filters', (WidgetTester tester) async {
    await tester.pumpWidget(createWidgetUnderTest());
    await tester.pump();

    final resetButton = find.text('RESET');
    await tester.tap(resetButton);
    await tester.pump();

    // Verify reset logic (this is more of a unit test but we can check UI updates if any)
  });

  testWidgets(
    'Tri-state chip keeps readable include and exclude states across themes',
    (tester) async {
      final palette = ValueNotifier<MbPalette>(EirenYuPalette.dark);
      final state = ValueNotifier<TriState>(TriState.off);
      addTearDown(palette.dispose);
      addTearDown(state.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<MbPalette>(
          valueListenable: palette,
          builder: (_, colors, _) => MaterialApp(
            theme: AppTheme.build(showTooltips: true, palette: colors),
            themeAnimationDuration: Duration.zero,
            home: Scaffold(
              body: Center(
                child: ValueListenableBuilder<TriState>(
                  valueListenable: state,
                  builder: (_, current, _) => TriStateChip(
                    label: 'Action',
                    state: current,
                    onChanged: (next) => state.value = next,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      for (final colors in [
        EirenYuPalette.dark,
        EirenYuPalette.light,
        EirenYuPalette.light.withAccent(const Color(0xFFFBD24B)),
        ThemePresets.byId('nord')!.dark!,
      ]) {
        palette.value = colors;
        await tester.pump();
        for (final expected in [
          TriState.include,
          TriState.exclude,
          TriState.off,
        ]) {
          await tester.tap(find.text('Action'));
          await tester.pump();
          expect(state.value, expected);
          final chip = tester.widget<ActionChip>(find.byType(ActionChip));
          final label = tester.widget<Text>(find.text('Action'));
          if (colors.usesCanonicalYellow && expected == TriState.include) {
            expect(label.style!.color, colors.text);
          }
          expect(
            MbPalette.contrastRatio(label.style!.color!, chip.backgroundColor!),
            greaterThanOrEqualTo(4.5),
          );
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets(
    'Filter list keeps search and selection while its route changes theme',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final palette = ValueNotifier<MbPalette>(EirenYuPalette.dark);
      addTearDown(palette.dispose);
      List<String> includes = [];
      List<String> excludes = [];
      await tester.pumpWidget(
        ValueListenableBuilder<MbPalette>(
          valueListenable: palette,
          builder: (_, colors, _) => MaterialApp(
            theme: AppTheme.build(showTooltips: true, palette: colors),
            themeAnimationDuration: Duration.zero,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => FilterListDialog(
                        title: 'Genres',
                        items: const [
                          {'value': 'action', 'label': 'Action'},
                          {'value': 'comedy', 'label': 'Comedy'},
                        ],
                        idKey: 'value',
                        nameKey: 'label',
                        initialIncludes: const [],
                        initialExcludes: const [],
                        onApply: (inc, exc) {
                          includes = List.of(inc);
                          excludes = List.of(exc);
                        },
                      ),
                    ),
                    child: const Text('Open genres'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open genres'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Action');
      await tester.tap(find.widgetWithText(FilterListItem, 'Action'));
      await tester.pump();
      expect(includes, ['action']);

      palette.value = EirenYuPalette.light;
      await tester.pump();
      expect(find.byType(FilterListDialog), findsOneWidget);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'Action',
      );
      expect(includes, ['action']);
      final selectedIcon = tester.widget<Icon>(find.byIcon(Icons.check_circle));
      expect(
        MbPalette.contrastRatio(
          selectedIcon.color!,
          EirenYuPalette.light.background,
        ),
        greaterThanOrEqualTo(3.0),
      );
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(700, 320);
      await tester.pump();
      expect(find.byType(FilterListDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byIcon(Icons.cancel).last);
      await tester.pump();
      expect(includes, isEmpty);
      expect(excludes, ['action']);
    },
  );

  testWidgets(
    'Filter sheet retains draft across theme changes and Apply/Cancel',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final palette = ValueNotifier<MbPalette>(EirenYuPalette.dark);
      addTearDown(palette.dispose);
      SearchFilters? applied;
      await tester.pumpWidget(
        ValueListenableBuilder<MbPalette>(
          valueListenable: palette,
          builder: (_, colors, _) => MaterialApp(
            theme: AppTheme.build(showTooltips: true, palette: colors),
            themeAnimationDuration: Duration.zero,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => SearchFilterSheetLauncher.show(
                      context,
                      initialFilters: SearchFilters(type: ['manga']),
                      onApply: (value) => applied = value,
                    ),
                    child: const Text('Open filters'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open filters'));
      await tester.pumpAndSettle();
      expect(find.byType(SearchFilterBottomSheet), findsOneWidget);
      await tester.tap(find.text('RESET'));
      await tester.pump();
      palette.value = ThemePresets.byId('nord')!.dark!;
      await tester.pump();
      expect(find.byType(SearchFilterBottomSheet), findsOneWidget);
      final applyText = tester.widget<Text>(find.text('APPLY'));
      expect(
        MbPalette.contrastRatio(applyText.style!.color!, palette.value.accent),
        greaterThanOrEqualTo(4.5),
      );
      await tester.tap(find.text('APPLY'));
      await tester.pumpAndSettle();
      expect(applied!.type, isEmpty);

      await tester.tap(find.text('Open filters'));
      await tester.pumpAndSettle();
      palette.value = EirenYuPalette.light;
      await tester.pump();
      final modal = tester.widget<BottomSheet>(find.byType(BottomSheet));
      expect(modal.backgroundColor, Colors.transparent);
      expect(find.byType(SearchFilterBottomSheet), findsOneWidget);
      expect(find.byType(MbBadge), findsOneWidget);
      Navigator.of(tester.element(find.byType(SearchFilterBottomSheet))).pop();
      await tester.pumpAndSettle();
      expect(applied!.type, isEmpty);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(700, 320);
      palette.value = EirenYuPalette.dark;
      await tester.pump();
      await tester.tap(find.text('Open filters'));
      await tester.pumpAndSettle();
      expect(find.byType(SearchFilterBottomSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.byType(SearchFilterBottomSheet))).pop();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Sort and licensed dialogs retain selection and contrast across themes',
    (tester) async {
      tester.view.physicalSize = const Size(700, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final palette = ValueNotifier<MbPalette>(EirenYuPalette.dark);
      addTearDown(palette.dispose);
      final l10n = LocalizationService();
      String? selectedSort;
      bool? selectedLicense;

      await tester.pumpWidget(
        ValueListenableBuilder<MbPalette>(
          valueListenable: palette,
          builder: (_, colors, _) => MaterialApp(
            theme: AppTheme.build(showTooltips: true, palette: colors),
            themeAnimationDuration: Duration.zero,
            home: Builder(
              builder: (context) => Scaffold(
                body: Row(
                  children: [
                    TextButton(
                      onPressed: () => SortSelectionDialog.show(
                        context: context,
                        l10n: l10n,
                        sortOptions: const {'name_asc': 'Title Asc'},
                        currentFilters: SearchFilters(sortBy: 'name_asc'),
                        onSortSelected: (value) => selectedSort = value,
                      ),
                      child: const Text('Open sort'),
                    ),
                    TextButton(
                      onPressed: () => LicensedStatusDialog.show(
                        context: context,
                        l10n: l10n,
                        currentFilters: SearchFilters(isLicensed: true),
                        onStatusSelected: (value) => selectedLicense = value,
                      ),
                      child: const Text('Open license'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open sort'));
      await tester.pumpAndSettle();
      palette.value = EirenYuPalette.light;
      await tester.pump();
      expect(find.text('Title Asc'), findsOneWidget);
      expect(
        MbPalette.contrastRatio(
          tester.widget<Text>(find.text('Title Asc')).style!.color!,
          EirenYuPalette.light.surface,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Title Asc'));
      await tester.pumpAndSettle();
      expect(selectedSort, 'name_asc');

      await tester.tap(find.text('Open license'));
      await tester.pumpAndSettle();
      palette.value = ThemePresets.byId('nord')!.dark!;
      await tester.pump();
      expect(find.text(l10n.translate('yes')), findsOneWidget);
      expect(
        MbPalette.contrastRatio(
          tester.widget<Text>(find.text(l10n.translate('yes'))).style!.color!,
          palette.value.surface,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text(l10n.translate('no')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.translate('no')));
      await tester.pumpAndSettle();
      expect(selectedLicense, false);
    },
  );
}
