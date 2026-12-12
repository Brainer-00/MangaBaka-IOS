import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoContextMenuAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/network/backend_health_banner.dart';
import 'package:mangabaka_app/core/network/backend_health_service.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/widgets/design/mb_nav.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/core/widgets/guarded_draggable_sheet.dart';
import 'package:mangabaka_app/features/navigation/screens/forum_screen.dart';
import 'package:mangabaka_app/features/profile/widgets/settings/list_style_preview_thumbnails.dart';
import 'package:mangabaka_app/features/profile/widgets/settings/theme_miniature_preview.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/widgets/series_cover_actions.dart';
import 'package:mangabaka_app/features/series/widgets/series_hero_cover.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/shared/widgets/sibling_tab_swipe.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/review_capture.dart';

class _ChangingCoverAuth extends ProfileAuthService {
  int grant = 0;
  @override
  bool get isLoggedIn => true;
  @override
  int get libraryAuthorizationGeneration => grant;
  @override
  int get stackAuthorizationGeneration => grant;

  void replaceGrant() {
    grant++;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalizationService().init();
    await loadReviewFonts();
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Widget app(Widget home, MbPalette palette) => MaterialApp(
    home: home,
    theme: AppTheme.build(showTooltips: true, palette: palette),
    builder: (_, child) => RepaintBoundary(key: reviewCaptureKey, child: child),
  );

  testWidgets('a flight is concealed when its catalogue rating is excluded', (
    tester,
  ) async {
    final settings = SettingsManager();
    await settings.setContentPreferences(['safe', 'suggestive']);
    final series = Series.fromJson({
      'id': 67,
      'title': 'Fixture',
      'state': 'active',
      'content_rating': 'suggestive',
    });
    Widget poster() => Hero(
      tag: 'fixture-flight',
      flightShuttleBuilder: (_, _, _, _, _) =>
          SeriesCoverFlight(series: series),
      child: const SizedBox(width: 84, height: 128),
    );
    await tester.pumpWidget(
      app(
        Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                poster(),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    AppTransitions.hierarchy(
                      context,
                      Scaffold(body: Center(child: poster())),
                    ),
                  ),
                  child: const Text('Open flight'),
                ),
              ],
            ),
          ),
        ),
        EirenYuPalette.dark,
      ),
    );
    await tester.tap(find.text('Open flight'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 36));
    final flight = find.byType(SeriesCoverFlight);
    expect(
      find.descendant(of: flight, matching: find.byType(MbCover)),
      findsOneWidget,
    );
    await settings.setContentPreferences(['safe']);
    await tester.pump(const Duration(milliseconds: 8));
    expect(flight, findsOneWidget);
    expect(
      find.descendant(of: flight, matching: find.byType(MbCover)),
      findsNothing,
    );
    await tester.pumpAndSettle();
  });

  testWidgets(
    'a lifted iOS cover is concealed when the originating grant changes',
    (tester) async {
      final auth = _ChangingCoverAuth();
      await resetServiceLocator();
      getIt.registerSingleton<ProfileAuthService>(auth);
      addTearDown(() async {
        await resetServiceLocator();
        auth.dispose();
      });
      final series = Series.fromJson({
        'id': 68,
        'title': 'Fixture',
        'state': 'active',
        'content_rating': 'safe',
      });
      final marker = find.byKey(const Key('lifted-cover'));
      var detailOpens = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            showTooltips: true,
            palette: EirenYuPalette.dark,
          ).copyWith(platform: TargetPlatform.iOS),
          home: Scaffold(
            body: Center(
              child: SeriesCoverActions(
                series: series,
                entry: null,
                openDetails: () => detailOpens++,
                cover: const ColoredBox(
                  key: Key('lifted-cover'),
                  color: Colors.red,
                  child: SizedBox(width: 110, height: 160),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(marker);
      await tester.pumpAndSettle();
      expect(detailOpens, 1);
      final touch = await tester.startGesture(tester.getCenter(marker));
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pumpAndSettle();
      await touch.up();
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoContextMenuAction), findsWidgets);
      expect(detailOpens, 1);
      final preview = find.byKey(const ValueKey('series-context-preview'));
      expect(preview, findsWidgets);
      auth.replaceGrant();
      await tester.pump();
      expect(preview, findsNothing);
      expect(marker, findsNothing);
    },
  );

  testWidgets('list-style previews follow quick-progress preference', (
    tester,
  ) async {
    phone(tester);
    final settings = SettingsManager();
    for (final (name, palette) in [
      ('dark', EirenYuPalette.dark),
      ('light', EirenYuPalette.light),
    ]) {
      await settings.setShowQuickProgress(true);
      await tester.pumpWidget(
        app(
          Scaffold(
            body: Center(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final style in [
                    AppListStyle.coverOnlyGrid,
                    AppListStyle.compactGrid,
                    AppListStyle.compact,
                    AppListStyle.comfortable,
                    AppListStyle.minimalList,
                  ])
                    SizedBox(
                      width: 112,
                      height: 147,
                      child: ListStylePreviewThumbnails(style: style),
                    ),
                ],
              ),
            ),
          ),
          palette,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('+1'), findsWidgets);
      await captureReviewWidget(tester, 'stage9-r1-list-previews-$name');
      await settings.setShowQuickProgress(false);
      await tester.pumpAndSettle();
      expect(find.text('+1'), findsNothing);
    }
    await settings.setShowQuickProgress(true);
  });
  testWidgets(
    'Home preview renders three static palette-aware cover placeholders',
    (tester) async {
      phone(tester);
      for (final (name, palette) in [
        ('dark', EirenYuPalette.dark),
        (
          'light-accent',
          EirenYuPalette.light.withAccent(const Color(0xff17639a)),
        ),
      ]) {
        await tester.pumpWidget(
          app(
            Scaffold(
              body: Center(
                child: SizedBox(
                  width: 285,
                  child: ThemeMiniaturePreview(palette: palette),
                ),
              ),
            ),
            palette,
          ),
        );
        await tester.pumpAndSettle();
        final recommendations = find.byKey(
          const Key('appearance_preview_recommendations'),
        );
        final placeholders = find.descendant(
          of: recommendations,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.constraints?.maxHeight == 66 &&
                (widget.decoration as BoxDecoration?)?.color ==
                    palette.surfaceRaised,
          ),
        );
        expect(placeholders, findsNWidgets(3));
        expect(
          find.descendant(of: recommendations, matching: find.byType(Image)),
          findsNothing,
        );
        expect(find.text('Tokyo Ghoul'), findsNothing);
        expect(find.text('Vinland Saga'), findsNothing);
        expect(find.text('Jujutsu Kaisen'), findsNothing);
        expect(find.text('Kodansha'), findsNothing);
        expect(
          find.byKey(const Key('appearance_preview_publishers')),
          findsOneWidget,
        );
        final disc = tester.widget<Container>(
          find.byKey(const Key('appearance_preview_active_nav')),
        );
        expect((disc.decoration as BoxDecoration).color, palette.accent);
        await captureReviewWidget(tester, 'stage9-home-appearance-$name');
      }
    },
  );

  testWidgets('Forum artwork renders in both themes; the tab disc glides', (
    tester,
  ) async {
    phone(tester);
    final selected = ValueNotifier(0);
    addTearDown(selected.dispose);
    final marker = find.byKey(const ValueKey('mb_bottom_nav_selection'));
    for (final (name, palette) in [
      ('dark', EirenYuPalette.dark),
      (
        'light-accent',
        EirenYuPalette.light.withAccent(const Color(0xff17639a)),
      ),
    ]) {
      selected.value = 0;
      await tester.pumpWidget(
        app(
          Scaffold(
            body: const ForumScreen(),
            bottomNavigationBar: ValueListenableBuilder(
              valueListenable: selected,
              builder: (_, index, _) => MbBottomNav(
                destinations: const [
                  MbNavDestination(
                    icon: Icons.home_outlined,
                    selectedIcon: Icons.home,
                    label: 'Home',
                  ),
                  MbNavDestination(
                    icon: Icons.menu_book_outlined,
                    selectedIcon: Icons.book,
                    label: 'Library',
                  ),
                  MbNavDestination(
                    icon: Icons.search_outlined,
                    selectedIcon: Icons.search,
                    label: 'Browse',
                  ),
                  MbNavDestination(
                    icon: Icons.forum_outlined,
                    selectedIcon: Icons.forum,
                    label: 'Forum',
                  ),
                  MbNavDestination(
                    icon: Icons.person_outline,
                    selectedIcon: Icons.person,
                    label: 'Profile',
                  ),
                ],
                selectedIndex: index,
                onDestinationSelected: (value) => selected.value = value,
              ),
            ),
          ),
          palette,
        ),
      );
      final context = tester.element(find.byType(ForumScreen));
      await tester.runAsync(
        () => precacheImage(
          ResizeImage(
            const AssetImage('assets/branding/eirenyu/runtime/forum_eren.webp'),
            width: (200 * MediaQuery.devicePixelRatioOf(context)).round(),
          ),
          context,
        ),
      );
      await tester.pumpAndSettle();
      final start = tester.getCenter(marker).dx;
      selected.value = 3;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      final middle = tester.getCenter(marker).dx;
      await captureReviewWidget(tester, 'stage9-nav-glide-$name');
      await tester.pumpAndSettle();
      final end = tester.getCenter(marker).dx;
      expect(middle, inExclusiveRange(start, end));
      expect(find.text('Nothing to see yet.'), findsOneWidget);
      await captureReviewWidget(tester, 'stage9-forum-$name');
    }
  });

  testWidgets(
    'a canceled compact-sheet drag follows the pointer and then restores',
    (tester) async {
      phone(tester);
      var dismissals = 0;
      await tester.pumpWidget(
        app(
          Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: GuardedDraggableSheet.compact(
                canDrag: () => true,
                onDismiss: () {
                  dismissals++;
                },
                builder: (_, _, handle) => SizedBox(
                  height: 240,
                  child: Column(
                    children: [?handle, const Text('Sheet content')],
                  ),
                ),
              ),
            ),
          ),
          EirenYuPalette.dark,
        ),
      );
      final handle = find.byKey(const ValueKey('editor_sheet_drag_handle'));
      final start = tester.getCenter(handle);
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(0, 85));
      await tester.pump();
      expect(tester.getCenter(handle).dy, greaterThan(start.dy + 40));
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.getCenter(handle), start);
      expect(dismissals, 0);
    },
  );

  testWidgets(
    'a Lists-style sibling drag reveals the next page before committing',
    (tester) async {
      phone(tester);
      final selected = ValueNotifier(0);
      addTearDown(selected.dispose);
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ValueListenableBuilder(
              valueListenable: selected,
              builder: (_, page, _) => SiblingTabSwipe.pages(
                index: page,
                length: 3,
                onChanged: (value) => selected.value = value,
                pageBuilder: (_, index) => Center(
                  child: Text(
                    ['All lists', 'Public lists', 'Private lists'][index],
                  ),
                ),
              ),
            ),
          ),
          EirenYuPalette.dark,
        ),
      );
      final edge = await tester.startGesture(const Offset(12, 440));
      await edge.moveBy(const Offset(-100, 0));
      await edge.up();
      expect(selected.value, 0);
      final gesture = await tester.startGesture(const Offset(325, 440));
      await gesture.moveBy(const Offset(-118, 0));
      await tester.pump();
      expect(selected.value, 0);
      final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
      expect(pages.page, inExclusiveRange(0, 1));
      final heldPage = pages.page;
      for (var frame = 0; frame < 12; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(pages.page, heldPage);
        expect(selected.value, 0);
      }
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.text('All lists')).dx, closeTo(196.5, .5));
      await tester.flingFrom(
        const Offset(315, 420),
        const Offset(-165, 0),
        760,
      );
      await tester.pumpAndSettle();
      expect(selected.value, 1);
      expect(
        tester.getCenter(find.text('Public lists')).dx,
        closeTo(196.5, .5),
      );
    },
  );

  testWidgets('countdown Retry refreshes locally until the deadline passes', (
    tester,
  ) async {
    phone(tester);
    var time = DateTime.utc(2026, 12, 11);
    var sent = 0;
    final limits = RateLimitCoordinator(clock: () => time);
    final health = BackendHealthService(
      rateLimits: limits,
      client: MockClient((_) async {
        sent++;
        return http.Response('', 200);
      }),
    );
    getIt.registerSingleton(health);
    addTearDown(() async {
      await getIt.unregister<BackendHealthService>();
      health.dispose();
    });
    limits.updateFromRetryAfter('8');
    await tester.pumpWidget(
      app(
        const Scaffold(body: Column(children: [BackendHealthBanner()])),
        EirenYuPalette.dark,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('8 s'), findsOneWidget);
    await captureReviewWidget(tester, 'stage9-rate-limit-countdown');
    time = time.add(const Duration(seconds: 2));
    await tester.tap(find.text('RETRY'));
    await tester.pumpAndSettle();
    expect(find.textContaining('6 s'), findsOneWidget);
    expect(sent, 0);
    time = time.add(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.timer_outlined), findsNothing);
  });
}
