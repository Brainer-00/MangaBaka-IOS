import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/widgets/design/mb_segmented_selector.dart';
import 'package:mangabaka_app/features/library/import/library_transfer_screen.dart';
import 'package:mangabaka_app/shared/widgets/sibling_tab_swipe.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/review_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => '.',
        );
    await LocalizationService().init();
    await loadReviewFonts();
  });
  for (final direction in TextDirection.values) {
    testWidgets('Transfer indicator tracks a held swipe in ${direction.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final palette = direction == TextDirection.ltr
          ? EirenYuPalette.light
          : EirenYuPalette.dark;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            showTooltips: true,
            palette: palette,
          ).copyWith(platform: TargetPlatform.iOS),
          builder: (_, child) =>
              RepaintBoundary(key: reviewCaptureKey, child: child),
          home: Directionality(
            textDirection: direction,
            child: const LibraryTransferScreen(),
          ),
        ),
      );
      final indicator = find.byKey(MbSegmentedSelector.indicatorKey);
      final selector = find.byType(MbSegmentedSelector);
      final body = find.byType(SiblingTabSwipe);
      final start = tester.getCenter(indicator).dx;
      final delta = direction == TextDirection.ltr ? -1.0 : 1.0;
      final gesture = await tester.startGesture(tester.getCenter(body));
      await gesture.moveBy(Offset(delta * 30, 0));
      await gesture.moveBy(Offset(delta * 250, 0));
      await tester.pump();
      final held = tester.getCenter(indicator).dx;
      expect((held - start) * -delta, greaterThan(15));
      expect(tester.widget<MbSegmentedSelector>(selector).selected, 0);
      final splitInk = find.descendant(
        of: selector,
        matching: find.byType(ShaderMask),
      );
      expect(splitInk, findsWidgets);
      await tester.pump(const Duration(milliseconds: 280));
      expect(tester.getCenter(indicator).dx, held);
      await captureReviewWidget(
        tester,
        'stage11-transfer-held-${direction.name}',
      );
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.getCenter(indicator).dx, closeTo(start, 1));
      expect(tester.widget<MbSegmentedSelector>(selector).selected, 0);
      expect(splitInk, findsNothing);

      await tester.drag(body, Offset(delta * 510, 0));
      await tester.pumpAndSettle();
      final end = tester.getCenter(indicator).dx;
      expect((end - held) * -delta, greaterThan(10));
      expect(tester.widget<MbSegmentedSelector>(selector).selected, 1);

      final import = tester.widget<MbSegmentedSelector>(selector).labels.first;
      await tester.tap(find.text(import));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      final returning = tester.getCenter(indicator).dx;
      expect(
        returning,
        inExclusiveRange(start < end ? start : end, start < end ? end : start),
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(indicator).dx, closeTo(start, 1));
    });
  }
}
