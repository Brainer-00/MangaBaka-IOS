import '../../support/library_identity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/widgets/design/mb_browse_icon.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_keys.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/widgets/design/mb_nav.dart';
import 'package:mangabaka_app/core/widgets/design/mb_icons.dart';
import 'package:mangabaka_app/features/navigation/models/nav_destinations.dart';
import 'package:mangabaka_app/features/browse/screens/browse_screen.dart';
import 'package:mangabaka_app/features/home/screens/home_screen.dart';
import 'package:mangabaka_app/features/navigation/screens/main_screen.dart';
import 'package:mangabaka_app/features/profile/models/mb_profile.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/review_capture.dart';

class MockProfileAuthService extends Fake with WidgetLibraryIdentity {
  @override
  bool get isLoggedIn => false;
  @override
  MbProfile? get cachedProfile => null;
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

void main() {
  setUpAll(() async {
    await prepareWidgetLibraryIdentity();
    await loadReviewFonts();
  });
  setUp(() async {
    await resetServiceLocator();
    setupServiceLocator();

    // Replace auth with mock to avoid real login logic in tests
    getIt.unregister<ProfileAuthService>();
    getIt.registerSingleton<ProfileAuthService>(MockProfileAuthService());
  });

  Future<void> loadSettings([Map<String, Object> values = const {}]) async {
    SharedPreferences.setMockInitialValues(values);
    SettingsManager.resetForTesting();
    await SettingsManager().init();
  }

  Future<void> pumpMainScreen(WidgetTester tester) async {
    // Set mobile size to ensure the bottom bar is used instead of the rail
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.reset());

    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) =>
            RepaintBoundary(key: reviewCaptureKey, child: child),
        home: MainScreen(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('MainScreen starts on Home tab by default', (
    WidgetTester tester,
  ) async {
    await loadSettings();
    await pumpMainScreen(tester);

    expect(find.byType(HomeScreen), findsOneWidget);

    final navBar = tester.widget<MbBottomNav>(find.byType(MbBottomNav));
    expect(navBar.selectedIndex, 0);
    final browseIcon = find.byType(MbBrowseIcon);
    expect(browseIcon, findsOneWidget);
    final idle = tester.widget<MbBrowseIcon>(browseIcon).color;
    expect(tester.getSize(browseIcon), const Size.square(23));
    await captureReviewWidget(tester, 's71-browse-icon-inactive');
    await tester.tap(browseIcon);
    await tester.pumpAndSettle();
    expect(tester.widget<MbBrowseIcon>(browseIcon).color, isNot(idle));
    await captureReviewWidget(tester, 's71-browse-icon-active');
    expect(
      find.descendant(
        of: find.byType(MbBottomNav),
        matching: find.byIcon(Icons.search_rounded),
      ),
      findsNothing,
    );
    await tester.tap(find.byIcon(MbIcons.house));
    await tester.pumpAndSettle();
    expect(NavTabs.library, 1);
    expect(navItems.map((item) => item.labelKey), [
      'home',
      'library',
      'browse',
      'forum',
      'profile',
    ]);
    expect(navBar.destinations.map((item) => item.icon), [
      MbIcons.house,
      MbIcons.books,
      Icons.search_outlined,
      Icons.forum_outlined,
      MbIcons.user,
    ]);
    expect(navBar.destinations.map((item) => item.selectedIcon), [
      MbIcons.houseFill,
      MbIcons.booksFill,
      Icons.search_rounded,
      Icons.forum_rounded,
      MbIcons.userFill,
    ]);
    expect(MbIcons.books.codePoint, 0xe758);
    expect(MbIcons.booksFill.codePoint, 0xe758);
    expect(find.byIcon(MbIcons.books), findsOneWidget);
    await tester.tap(find.byIcon(MbIcons.books));
    await tester.pumpAndSettle();
    expect(find.byIcon(MbIcons.booksFill), findsOneWidget);
  });

  testWidgets('MainScreen respects an explicitly saved start page', (
    WidgetTester tester,
  ) async {
    await loadSettings({
      SettingsKeys.defaultStartPage: AppStartPage.browse.index,
    });
    await pumpMainScreen(tester);

    expect(find.byType(BrowseScreen), findsOneWidget);

    final navBar = tester.widget<MbBottomNav>(find.byType(MbBottomNav));
    expect(navBar.selectedIndex, 2);
  });

  testWidgets('active Library reselect respects a guard and returns to root', (
    tester,
  ) async {
    await loadSettings({
      SettingsKeys.defaultStartPage: AppStartPage.library.index,
    });
    await SettingsManager().setLandscapeAppBarPosition(
      LandscapeAppBarPosition.top,
    );
    tester.view.physicalSize = const Size(850, 430);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) =>
            RepaintBoundary(key: reviewCaptureKey, child: child),
        home: MainScreen(),
      ),
    );
    await tester.pumpAndSettle();

    final nested = tester.state<NavigatorState>(find.byType(Navigator).last);
    final canLeave = ValueNotifier(false);
    addTearDown(canLeave.dispose);
    nested.push<void>(
      MaterialPageRoute(
        builder: (_) => const Scaffold(body: Text('Library parent fixture')),
      ),
    );
    await tester.pumpAndSettle();
    nested.push<void>(
      MaterialPageRoute(
        builder: (_) => ValueListenableBuilder<bool>(
          valueListenable: canLeave,
          builder: (_, value, _) => PopScope(
            canPop: value,
            child: const Scaffold(body: Text('Library child fixture')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final library = find.byIcon(MbIcons.booksFill);
    await tester.tap(library);
    await tester.pumpAndSettle();
    expect(find.text('Library child fixture'), findsOneWidget);
    canLeave.value = true;
    await tester.pump();
    await tester.tap(library);
    await tester.pumpAndSettle();
    expect(nested.canPop(), isFalse);
    expect(find.text('Library parent fixture'), findsNothing);
    expect(find.text('Library child fixture'), findsNothing);
  });
}
