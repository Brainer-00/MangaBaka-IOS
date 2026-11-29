import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/widgets/entry_progress_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'tracked Stack poster provides finite constraints to its overlays',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      SettingsManager.resetForTesting();
      final settings = SettingsManager();
      await tester.runAsync(settings.init);
      final series = Series.fromJson({
        'id': 1,
        'total_chapters': 10,
        'final_volume': 6,
      });
      final entry = LibraryEntry(
        id: '1',
        state: 'paused',
        series: series,
        progressChapter: 3,
        progressVolume: 2,
      );
      for (final progress in LibraryProgressType.values) {
        await settings.setLibraryProgressType(progress);
        for (final (showProgress, showRemaining) in [
          (true, false),
          (false, true),
          (true, true),
          (false, false),
        ]) {
          await settings.setShowLibraryProgress(showProgress);
          await settings.setShowRemainingProgress(showRemaining);
          for (final (width, scale) in [
            (115.0, 1.0),
            (180.0, 1.0),
            (115.0, 2.0),
          ]) {
            await tester.pumpWidget(
              MaterialApp(
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: Scaffold(
                  body: Row(
                    children: [
                      for (final tracked in [true, false])
                        Column(
                          children: [
                            EntryCoverFrame(
                              width: width,
                              height: width * 1.35,
                              children: [
                                ColoredBox(
                                  key: ValueKey(tracked),
                                  color: Colors.teal,
                                  child: SizedBox(
                                    width: width,
                                    height: width * 1.35,
                                  ),
                                ),
                                if (tracked)
                                  EntryProgressOverlay(
                                    series: series,
                                    entry: entry,
                                    cardWidth: width,
                                    progressOverride: null,
                                    settings: settings,
                                    l10n: LocalizationService(),
                                  ),
                              ],
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            );
            expect(tester.takeException(), isNull);
            for (final tracked in [true, false]) {
              expect(
                tester.getSize(find.byKey(ValueKey(tracked))).height,
                width * 1.35,
              );
            }
            final chapters = progress == LibraryProgressType.chapters;
            final progressText = find.text(chapters ? 'Ch. 3/10' : 'Vol. 2/6');
            expect(progressText, showProgress ? findsOneWidget : findsNothing);
            if (showProgress) {
              expect(
                tester.widget<Text>(progressText).style?.color,
                const Color(0xFFFBD24B),
              );
            }
            expect(
              find.text(chapters ? '7' : '4'),
              showRemaining ? findsOneWidget : findsNothing,
            );
          }
        }
      }
    },
  );
}
