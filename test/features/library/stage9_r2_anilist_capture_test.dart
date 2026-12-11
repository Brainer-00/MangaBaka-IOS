import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/features/library/import/anilist_connection.dart';
import 'package:mangabaka_app/features/library/import/anilist_transfer_screen.dart';
import 'package:mangabaka_app/features/library/import/import_sources.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/library_identity.dart';
import '../../support/review_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await prepareWidgetLibraryIdentity();
    await LocalizationService().init();
    await loadReviewFonts();
  });

  for (final state in [
    'disconnected',
    'connected',
    'loading',
    'expired',
    'private',
    'rate-limit',
  ]) {
    testWidgets('AniList renders $state on the iOS platform', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      await resetServiceLocator();
      getIt.registerSingleton<ProfileAuthService>(SignedInWidgetAuth());
      addTearDown(() async {
        debugDefaultTargetPlatformOverride = null;
        tester.view.reset();
        await resetServiceLocator();
      });

      final now = DateTime.utc(2026, 12, 11);
      final pending = Completer<http.Response>();
      final importer = AniListImporter(
        rateLimits: RateLimitCoordinator(clock: () => now),
        client: MockClient((request) async {
          final query = (jsonDecode(request.body) as Map)['query'] as String;
          if (!query.contains('MediaListCollection')) {
            return http.Response(
              '''{"data":{"Viewer":{"id":8,"name":"EveningReader"}}}''',
              200,
            );
          }
          return switch (state) {
            'loading' => pending.future,
            'private' => http.Response('', 403),
            'rate-limit' => http.Response(
              '',
              429,
              headers: {'retry-after': '45'},
            ),
            _ => throw StateError('Unexpected library request'),
          };
        }),
      );
      final seed = switch (state) {
        'connected' || 'loading' || 'expired' => jsonEncode({
          'token': 'fixture-only',
          'expiry': now
              .add(Duration(days: state == 'expired' ? -1 : 1))
              .toIso8601String(),
          'viewer': 8,
        }),
        _ => null,
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            showTooltips: true,
            palette: EirenYuPalette.dark,
          ),
          builder: (_, navigator) =>
              RepaintBoundary(key: reviewCaptureKey, child: navigator),
          home: AniListTransferScreen(
            createImporter: () => importer,
            createConnection: (owner, source) => AniListConnection(
              ownerId: owner,
              importer: source,
              read: (_) async => seed,
              now: () => now,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (state == 'loading') {
        await tester.tap(find.text('Load my library'));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
      } else if (state == 'private' || state == 'rate-limit') {
        await tester.enterText(find.byType(TextField), 'EveningReader');
        await tester.tap(find.text('Load public library'));
        await tester.pumpAndSettle();
        final expected = state == 'private'
            ? 'This AniList library is private'
            : 'Try again in 45s';
        expect(find.textContaining(expected), findsOneWidget);
      } else if (state == 'connected') {
        expect(find.text('EveningReader'), findsOneWidget);
        expect(find.text('Disconnect'), findsOneWidget);
      } else if (state == 'expired') {
        expect(find.text('Connection needs to be renewed.'), findsOneWidget);
      } else {
        expect(
          find.text(
            'Connect to load your own list, including private entries.',
          ),
          findsOneWidget,
        );
      }
      await captureReviewWidget(tester, 'stage9-r2-anilist-ios-$state');
      if (state == 'loading') {
        pending.complete(http.Response('', 503));
        await tester.pumpAndSettle();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
