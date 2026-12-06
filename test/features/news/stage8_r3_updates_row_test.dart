import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/features/news/models/news.dart';
import 'package:mangabaka_app/features/news/widgets/updates_article_row.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/review_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalizationService().init();
    await loadReviewFonts();
  });

  testWidgets('Updates rows expand, reverse, and respect Reduce Motion', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const cover = 'https://fixture.example/updates-cover.webp';
    await fixturePortraitArtwork(tester, [cover], [150]);
    const rowKey = ValueKey('multi-series-article');
    Series series(String id, String name) => Series.fromJson({
      'id': id,
      'state': 'active',
      'content_rating': 'safe',
      'type': 'manga',
      'cover': {'x150': cover},
      'titles': [
        {'title': name, 'language': 'en', 'is_primary': true},
      ],
    });
    final article = News(
      id: 'fixture',
      title: 'New releases from the winter catalogue',
      author: '',
      source: 'Anime News Network',
      url: 'https://www.animenewsnetwork.com/news/fixture',
      publishedAt: '2026-12-06T12:00:00Z',
      type: 'releases',
      series: [series('1', 'Archive of Moons'), series('2', 'Lantern City')],
    );
    Widget app({bool reduceMotion = false}) => MaterialApp(
      theme: AppTheme.build(showTooltips: true, palette: EirenYuPalette.dark),
      builder: (context, child) => RepaintBoundary(
        key: reviewCaptureKey,
        child: MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
      ),
      home: Scaffold(
        appBar: AppBar(title: const Text('Updates')),
        body: ListView(
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Sunday, December 6, 2026'),
            ),
            UpdatesArticleRow(
              key: rowKey,
              article: article,
              typeLabel: 'Releases',
            ),
          ],
        ),
      ),
    );
    final row = find.byKey(rowKey);
    final expand = find.byTooltip('Show more');
    final collapse = find.byTooltip('Show less');
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final closed = tester.getSize(row).height;
    expect(find.text('Lantern City'), findsNothing);
    await captureReviewWidget(tester, 'updates-compact-row');
    await tester.tap(expand);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    final during = tester.getSize(row).height;
    expect(during, greaterThan(closed));
    await captureReviewWidget(tester, 'updates-row-expansion');
    await tester.pumpAndSettle();
    final opened = tester.getSize(row).height;
    expect(during, lessThan(opened));
    expect(find.text('Lantern City'), findsOneWidget);
    await tester.tap(collapse);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 55));
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(tester.getSize(row).height, opened);
    await tester.pumpWidget(app(reduceMotion: true));
    await tester.tap(collapse);
    await tester.pump();
    expect(tester.getSize(row).height, closed);
  });
}
