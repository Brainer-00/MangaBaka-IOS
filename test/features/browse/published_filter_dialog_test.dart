import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/published_filter_dialog.dart';

final _fields = find.byType(TextFormField);
final _sliders = find.byType(RangeSlider);
final _exact = find.byType(SwitchListTile);

Future<Completer<SearchFilters?>> _open(
  WidgetTester tester, {
  SearchFilters? initial,
}) async {
  final result = Completer<SearchFilters?>();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result.complete(
              await showDialog<SearchFilters>(
                context: context,
                builder: (_) => PublishedFilterDialog(
                  filters: initial ?? SearchFilters(),
                  now: () => DateTime(2026),
                ),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return result;
}

Future<void> _type(WidgetTester tester, int index, String text) async {
  await tester.ensureVisible(_fields.at(index));
  await tester.enterText(_fields.at(index), text);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

List<String> _draft(WidgetTester tester) => tester
    .widgetList<TextFormField>(_fields)
    .map((field) => field.controller!.text)
    .toList();

RangeSlider _slider(WidgetTester tester, int index) =>
    tester.widget<RangeSlider>(_sliders.at(index));

void main() {
  testWidgets('all four manual years move only their own slider bounds', (
    tester,
  ) async {
    final result = await _open(tester);
    await _type(tester, 0, '1852');
    await _type(tester, 1, '2030');
    await _type(tester, 2, '1962');
    await _type(tester, 3, '2020');

    final started = _slider(tester, 0);
    expect((started.min, started.max), (1852, 2030));
    expect(started.values, const RangeValues(1852, 2030));
    final finished = _slider(tester, 1);
    expect((finished.min, finished.max), (1950, 2027));
    expect(finished.values, const RangeValues(1962, 2020));
    await _tap(tester, find.text('apply'));
    expect((await result.future)!.toMap(), {
      'published_start_date_lower': '1852',
      'published_start_date_upper': '2030',
      'published_end_date_lower': '1962',
      'published_end_date_upper': '2020',
    });
  });

  testWidgets('slider edits preserve untouched explicit boundary text', (
    tester,
  ) async {
    final result = await _open(tester);
    await _type(tester, 0, '1950');
    await _type(tester, 1, '2027');
    final started = _sliders.first;
    await tester.ensureVisible(started);
    final track = tester.getRect(started);
    await tester.tapAt(
      Offset(track.left + track.width * 0.23, track.center.dy),
    );
    await tester.pumpAndSettle();
    final changed = _slider(tester, 0).values;
    expect(changed.start, greaterThan(1950));
    expect(_draft(tester), ['${changed.start.round()}', '2027', '', '']);
    await tester.tapAt(Offset(track.left + 3, track.center.dy));
    await tester.pumpAndSettle();
    expect(_slider(tester, 0).values, const RangeValues(1950, 2027));
    expect(_draft(tester), ['', '2027', '', '']);
    await _tap(tester, find.text('apply'));
    expect((await result.future)!.toMap(), {
      'published_start_date_upper': '2027',
    });
  });

  testWidgets('partial and invalid years cannot expand or convert a draft', (
    tester,
  ) async {
    final result = await _open(tester);
    for (final text in ['18', '9999', '20260', '20x6', '1678', '2263']) {
      await _type(tester, 3, text);
      final finished = _slider(tester, 1);
      expect((finished.min, finished.max), (1950, 2027));
    }
    await _tap(tester, _exact);
    expect(tester.widget<SwitchListTile>(_exact).value, isFalse);
    expect(find.text('filter_invalid_year'), findsOneWidget);
    expect(result.isCompleted, isFalse);

    await _type(tester, 3, '');
    await _type(tester, 0, '2020');
    await _type(tester, 1, '2019');
    await _tap(tester, find.text('apply'));
    expect(find.text('filter_reversed_bounds'), findsOneWidget);
    expect(result.isCompleted, isFalse);
    await _tap(tester, _exact);
    expect(tester.widget<SwitchListTile>(_exact).value, isFalse);
    await _type(tester, 1, '');
    await _tap(tester, find.text('apply'));
    expect((await result.future)!.toMap(), {
      'published_start_date_lower': '2020',
    });
  });

  testWidgets(
    'exact conversion validates the calendar and Cancel drops edits',
    (tester) async {
      final initial = SearchFilters(
        publishedYearLower: 2000,
        publishedYearUpper: 2015,
        publishedEndLower: '2024',
        publishedEndUpper: '2025',
      );
      final result = await _open(tester, initial: initial);
      await _tap(tester, _exact);
      expect(_draft(tester), [
        '2000-01-01',
        '2015-12-31',
        '2024-01-01',
        '2025-12-31',
      ]);
      await _type(tester, 2, '2025-02-29');
      await _tap(tester, _exact);
      expect(tester.widget<SwitchListTile>(_exact).value, isTrue);
      expect(find.text('filter_invalid_bound'), findsOneWidget);
      await _type(tester, 2, '2024-02-29');
      await _tap(tester, _exact);
      expect(_draft(tester), ['2000', '2015', '2024', '2025']);
      await _tap(tester, find.text('clear').last);
      expect(_draft(tester), ['2000', '2015', '', '']);
      await _tap(tester, find.byTooltip('clear filter_to').first);
      expect(_draft(tester), ['2000', '', '', '']);
      await _tap(tester, find.text('cancel'));
      expect(await result.future, isNull);
      expect(initial.publishedYearUpper, 2015);
      expect(initial.publishedEndLower, '2024');
    },
  );

  testWidgets(
    'clear slots keep input height and keyboard leaves fields usable',
    (tester) async {
      tester.view.physicalSize = const Size(390, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _open(tester, initial: SearchFilters(publishedYearUpper: 2014));

      expect(tester.getSize(_fields.first), tester.getSize(_fields.at(1)));
      final populatedSize = tester.getSize(_fields.at(1));
      await _type(tester, 1, '');
      expect(tester.getSize(_fields.at(1)), populatedSize);

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      await _type(tester, 3, '2025');
      await tester.ensureVisible(_fields.last);
      await tester.pumpAndSettle();
      expect(tester.getBottomRight(_fields.last).dy, lessThan(440));
      expect(tester.getBottomRight(find.text('apply')).dy, lessThan(440));
      expect(tester.takeException(), isNull);
    },
  );
}
