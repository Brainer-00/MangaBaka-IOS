import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';
import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

Series metadata({
  String state = 'active',
  String rating = 'safe',
  String? stamp,
  String title = 'Inherited title',
  String? cover,
  bool full = false,
}) => Series.fromJson({
  'id': 123,
  'type': 'manga',
  'state': state,
  'content_rating': rating,
  'last_updated_at': stamp,
  'rating': 84,
  if (state == 'merged') 'merged_with': 321,
  if (cover != null) 'cover': {'raw': cover},
  'titles': [
    {'language': 'en', 'title': title, 'is_primary': true},
    if (full) {'language': 'en', 'title': 'Retained alias'},
  ],
}, full: full);

void main() {
  test(
    'unverified and equal versions preserve restrictions, tombstones and aliases',
    () {
      final full = metadata(
        stamp: '2026-12-06T00:00:00Z',
        rating: 'erotica',
        title: 'Preferred title',
        full: true,
      );
      for (final stamp in [null, 'nonsense', full.lastUpdated]) {
        final reconciled = full.reconcile(metadata(stamp: stamp));
        expect(reconciled.contentRating, 'erotica');
        expect(reconciled.title, 'Preferred title');
        expect(reconciled.aliases, contains('Retained alias'));
        for (final state in ['merged', 'deleted']) {
          final inactive = metadata(state: state).reconcile(
            metadata(stamp: stamp == full.lastUpdated ? null : stamp),
          );
          expect(inactive.isInactive, isTrue);
        }
      }
      final corrected = full.reconcile(metadata(stamp: '2026-12-07T00:00:00Z'));
      expect(corrected.contentRating, 'safe');
      expect(corrected.title, 'Inherited title');
      expect(corrected.aliases, contains('Retained alias'));
      final unversioned = metadata(title: 'Established title');
      expect(unversioned.reconcile(metadata()).title, 'Established title');
    },
  );

  testWidgets(
    'mounted catalogue hides invalid artwork immediately and keeps blur independent',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      SettingsManager.resetForTesting();
      final settings = SettingsManager();
      await settings.init();
      await settings.setContentPreferences(['safe']);
      await settings.setBlurredContentRatings(['safe']);
      final service = SeriesService();
      getIt.registerSingleton<SeriesService>(service);
      addTearDown(resetServiceLocator);
      const cover = 'assets/series_222_cover.jpg';
      final original = metadata(stamp: '2026-12-06T00:00:00Z', cover: cover);
      var builds = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: CatalogueSeriesView(
            series: original,
            builder: (context, value) {
              builds++;
              return Column(
                children: [
                  Text(value.preferredTitle),
                  MbCover(
                    url: value.coverUrl,
                    contentRating: value.contentRating,
                    width: 60,
                    height: 90,
                  ),
                ],
              );
            },
          ),
        ),
      );
      expect(find.text('Inherited title'), findsOneWidget);
      expect(find.byType(ImageFiltered), findsOneWidget);
      service.precacheSeries(Series.catalogueReference('200'));
      await tester.pump();
      expect(builds, 1);
      service.precacheSeries(
        metadata(stamp: '2026-12-07T00:00:00Z', rating: 'erotica'),
      );
      await tester.pump();
      expect(find.text('Inherited title'), findsNothing);
      expect(find.byType(MbCover), findsNothing);
      service.precacheSeries(original);
      await tester.pump();
      expect(find.byType(MbCover), findsNothing);
      await tester.pumpWidget(const SizedBox());
      service.precacheSeries(
        metadata(stamp: '2026-12-08T00:00:00Z', cover: cover),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(builds, 1);
    },
  );
}
