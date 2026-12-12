import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:eirenyu/core/di/service_locator.dart';
import 'package:eirenyu/core/localization/localization_service.dart';
import 'package:eirenyu/core/theme/app_theme.dart';
import 'package:eirenyu/core/theme/eirenyu_palette.dart';
import 'package:eirenyu/features/profile/screens/privacy_legal_screen.dart';
import 'package:eirenyu/features/profile/screens/settings_category_screen.dart';
import 'package:eirenyu/features/updates/models/app_release.dart';
import 'package:eirenyu/features/updates/services/update_service.dart';
import 'package:eirenyu/features/updates/widgets/app_update_content.dart';
import 'package:eirenyu/features/updates/widgets/update_dialog.dart';

import '../../support/review_capture.dart';

const _release = AppRelease(
  tagName: 'v2.1.0',
  name: 'EirenYu 2.1.0',
  body: '''
### Library

- Save a collection after editing its name.
- Focus returns to the selected list after editing.

![Artwork preview](https://example.invalid/demo.png)

[Provider reference](https://example.invalid/reference)

### Appearance

- The accent follows your saved theme.
- Lists are easier to read with larger text.

### Transfers

- Check manga matches before importing.
''',
  htmlUrl: 'https://github.com/Brainer-00/EirenYu/releases/tag/v2.1.0',
  draft: false,
  prerelease: false,
  assets: [],
);

class _Updates extends Fake implements UpdateService {
  UpdateResult result = UpdateResult.available(_release);
  Completer<UpdateResult>? pending;

  @override
  Future<UpdateResult> checkForUpdate() async => pending?.future ?? result;
}

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(390, 844),
  MbPalette? palette,
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: reviewCaptureKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.build(
          showTooltips: true,
          palette: palette ?? EirenYuPalette.dark,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalizationService().init();
    await loadReviewFonts();
  });
  tearDown(resetServiceLocator);

  testWidgets('manual update checks show release and distinct failures', (
    tester,
  ) async {
    final service = _Updates();
    getIt.registerSingleton<UpdateService>(service);
    await _pump(
      tester,
      const SettingsCategoryScreen(
        title: 'App Update',
        children: [AppUpdateContent()],
      ),
    );
    final check = find.text('Check for Updates');
    expect(find.text('v2.0.0 · Build 16'), findsOneWidget);
    expect(find.text('Release History'), findsOneWidget);
    service.pending = Completer<UpdateResult>();
    await tester.tap(check);
    await tester.pump();
    expect(find.text('Checking for updates…'), findsOneWidget);
    await captureReviewWidget(tester, 'app-update-checking');
    service.pending!.complete(service.result);
    service.pending = null;
    await tester.pumpAndSettle();
    expect(find.text('Available version 2.1.0'), findsOneWidget);
    expect(find.text('Get IPA'), findsOneWidget);
    await captureReviewWidget(tester, 'app-update-available');

    for (final (status, message, name) in [
      (UpdateStatus.offline, 'Could not reach GitHub.', 'app-update-offline'),
      (
        UpdateStatus.rateLimited,
        'GitHub has limited update checks.',
        'app-update-rate-limited',
      ),
      (
        UpdateStatus.invalidResponse,
        'GitHub sent an unexpected response.',
        'app-update-invalid',
      ),
      (
        UpdateStatus.unavailable,
        'GitHub release information is temporarily unavailable.',
        'app-update-unavailable',
      ),
      (UpdateStatus.upToDate, 'EirenYu is up to date.', 'app-update-current'),
    ]) {
      service.result = UpdateResult(status);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(find.textContaining(message), findsOneWidget);
      expect(find.text('Get IPA'), findsNothing);
      await captureReviewWidget(tester, name);
    }
  });

  testWidgets('installed release notes remain accessible on the current page', (
    tester,
  ) async {
    final service = _Updates()
      ..result = const UpdateResult(
        UpdateStatus.upToDate,
        installedRelease: AppRelease(
          tagName: 'v2.0.0',
          name: 'EirenYu 2.0.0',
          body: 'Installed release details.',
          htmlUrl: 'https://github.com/Brainer-00/EirenYu/releases/tag/v2.0.0',
          draft: false,
          prerelease: false,
          assets: [],
        ),
      );
    getIt.registerSingleton<UpdateService>(service);
    await _pump(
      tester,
      const SettingsCategoryScreen(
        title: 'App Update',
        children: [AppUpdateContent()],
      ),
      palette: EirenYuPalette.light,
    );
    await tester.tap(find.text('Check for Updates'));
    await tester.pumpAndSettle();
    await captureReviewWidget(tester, 'app-update-current-light');
    await tester.tap(find.text("What's New"));
    await tester.pumpAndSettle();
    expect(find.text('EirenYu v2.0.0'), findsOneWidget);
    expect(find.text('Installed release details.'), findsOneWidget);
    expect(find.text('Read more'), findsNothing);
    await captureReviewWidget(
      tester,
      'app-update-installed-release-notes-light',
    );
  });

  testWidgets(
    'narrow large-text announcement keeps its primary actions within reach',
    (tester) async {
      await _pump(
        tester,
        const Scaffold(
          body: SafeArea(
            child: Center(child: UpdateDialog(release: _release)),
          ),
        ),
        size: const Size(320, 568),
        textScale: 1.6,
        palette: EirenYuPalette.light,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Get IPA').hitTestable(), findsOneWidget);
      expect(find.text('Later').hitTestable(), findsOneWidget);
      await captureReviewWidget(
        tester,
        'update-announcement-narrow-large-text-light',
      );
    },
  );

  testWidgets('announcement expands actual notes without remote images', (
    tester,
  ) async {
    await _pump(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => UpdateDialog.show(context, _release),
              child: const Text('Open announcement'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open announcement'));
    await tester.pumpAndSettle();
    expect(find.text('v2.0.0'), findsOneWidget);
    expect(find.text('v2.1.0'), findsOneWidget);
    await captureReviewWidget(tester, 'update-announcement-collapsed');

    await tester.tap(find.text('Read more'));
    await tester.pumpAndSettle();
    expect(find.text('Read less'), findsOneWidget);
    expect(
      tester.widget<MarkdownBody>(find.byType(MarkdownBody)).data,
      _release.body.trim(),
    );
    expect(find.text('Artwork preview'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(
      tester.widget<MarkdownBody>(find.byType(MarkdownBody)).onTapLink,
      isNull,
    );
    await captureReviewWidget(tester, 'update-announcement-expanded');
    await tester.ensureVisible(find.text('Read less'));
    await tester.tap(find.text('Read less'));
    await tester.pumpAndSettle();
    expect(find.text('Read more'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsNothing);
  });

  testWidgets('privacy screen reflects EirenYu and its app update check', (
    tester,
  ) async {
    await _pump(tester, const PrivacyLegalScreen());
    expect(
      find.textContaining('independent app for MangaBaka'),
      findsOneWidget,
    );
    expect(find.textContaining('App Update'), findsOneWidget);
    await captureReviewWidget(tester, 'privacy-and-legal');
  });
}
