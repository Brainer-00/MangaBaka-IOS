import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:eirenyu/core/settings/settings_manager.dart';
import 'package:eirenyu/core/utils/widget_utils.dart';
import 'package:eirenyu/features/series/widgets/unblur_warning.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SettingsManager.resetForTesting();
    await SettingsManager().init();
  });

  group('isRatingBlurred', () {
    test('follows the blurred content ratings, ignoring case', () async {
      expect(WidgetUtils.isRatingBlurred('erotica'), isFalse);
      await SettingsManager().setBlurredContentRatings(['erotica']);
      expect(WidgetUtils.isRatingBlurred('erotica'), isTrue);
      expect(WidgetUtils.isRatingBlurred('Erotica'), isTrue);
      expect(WidgetUtils.isRatingBlurred('safe'), isFalse);
    });
  });

  group('confirmUnblur', () {
    Future<bool?> ask(WidgetTester tester, String button) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await confirmUnblur(context),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('UNBLUR_COVER_TITLE'), findsOneWidget);
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('going ahead resolves true', (tester) async {
      expect(await ask(tester, 'unblur_cover_confirm'), isTrue);
    });

    testWidgets('cancelling resolves false', (tester) async {
      expect(await ask(tester, 'cancel'), isFalse);
    });
  });
}
