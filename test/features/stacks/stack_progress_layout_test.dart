import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/features/stacks/stack_models.dart';
import 'package:mangabaka_app/features/stacks/stack_ui.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/widgets/entry_progress_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../support/review_capture.dart';

void main() {
  for (final style in DiscoveryStackStyle.values) {
    testWidgets(
      'Stack ${style.name} blurs only the selected per-cover rating',
      (tester) async {
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          paths,
          (_) async => Directory.systemTemp.path,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
        SharedPreferences.setMockInitialValues({});
        SettingsManager.resetForTesting();
        final settings = SettingsManager();
        await tester.runAsync(settings.init);
        await settings.setContentPreferences(['safe', 'suggestive']);
        await settings.setBlurredContentRatings(['suggestive']);
        const urls = [
          'https://images.example.test/ordinary.jpg',
          'https://images.example.test/blurred.jpg',
        ];
        await fixturePortraitArtwork(tester, urls, [
          55,
          56,
          57,
          97,
          98,
          99,
          100,
          101,
          null,
        ]);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(
              showTooltips: true,
              palette: EirenYuPalette.dark,
            ),
            builder: (_, child) =>
                RepaintBoundary(key: reviewCaptureKey, child: child),
            home: Scaffold(
              body: Center(
                child: StackCardPresentation(
                  style: style,
                  width: 252,
                  title: 'Mixed content fixture',
                  creator: 'Fixture',
                  metadata: '2 series',
                  covers: [
                    StackCover(1, urls[0], rating: 'safe'),
                    StackCover(2, urls[1], rating: 'suggestive'),
                  ],
                  catalogueCovers: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(MbCover), findsNWidgets(2));
        expect(find.byType(ImageFiltered), findsOneWidget);
        await captureReviewWidget(tester, 'stage7-stack-mixed-${style.name}');
        await settings.setContentPreferences(['safe']);
        await tester.pump();
        expect(find.byType(MbCover), findsOneWidget);
        expect(find.byType(ImageFiltered), findsNothing);
      },
    );
  }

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
