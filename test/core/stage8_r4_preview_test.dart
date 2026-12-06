import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/constants/mock_series_data.dart';
import 'package:mangabaka_app/core/database/database.dart'
    show LibraryCacheLease;
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/profile/widgets/settings/list_style_live_preview.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/review_capture.dart';

class _SignedOut extends Fake implements ProfileAuthService {
  @override
  bool get isLoggedIn => false;

  @override
  LibraryCacheLease? get libraryLease => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsManager().init();
    await LocalizationService().init();
    await loadReviewFonts();
  });

  testWidgets(
    'Exact AOT artwork and scores render in all styles and both palettes',
    (tester) async {
      getIt.registerSingleton<ProfileAuthService>(_SignedOut());
      addTearDown(resetServiceLocator);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 852);
      addTearDown(tester.view.reset);

      late BuildContext imageContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              imageContext = context;
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.runAsync(
        () => precacheImage(
          AssetImage(customizationsPreviewSeries.coverUrl),
          imageContext,
        ),
      );

      for (final (name, palette) in [
        ('light', EirenYuPalette.light),
        ('dark', EirenYuPalette.dark),
      ]) {
        for (final style in [
          AppListStyle.comfortable,
          AppListStyle.minimalList,
          AppListStyle.coverOnlyGrid,
          AppListStyle.compactGrid,
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.build(showTooltips: true, palette: palette),
              builder: (_, child) =>
                  RepaintBoundary(key: reviewCaptureKey, child: child),
              home: Scaffold(
                appBar: AppBar(title: const Text('Customizations')),
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    const Text('Live preview'),
                    ListStyleLivePreview(
                      style: style,
                      showLibraryProgress: true,
                      showRemainingProgress: false,
                      progressType: LibraryProgressType.chapters,
                      gridColumnCount: 3,
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final decoded = tester.widgetList<RawImage>(find.byType(RawImage));
          expect(
            decoded.any(
              (raw) => raw.image?.width == 290 && raw.image?.height == 438,
            ),
            isTrue,
          );
          expect(find.text('86'), findsWidgets);
          if (style != AppListStyle.coverOnlyGrid) {
            expect(find.text('Attack on Titan'), findsWidgets);
          }
          await captureReviewWidget(tester, 'aot-$name-${style.name}');
        }
      }
    },
  );
}
