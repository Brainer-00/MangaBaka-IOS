import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/widgets/design/mb_segmented_selector.dart';
import 'package:mangabaka_app/features/news/screens/updates_screen.dart';
import 'package:mangabaka_app/features/news/services/news_service.dart';
import 'package:mangabaka_app/shared/widgets/sibling_tab_swipe.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/review_capture.dart';

void main() {
  testWidgets(
    'Updates paints held selection without requesting the next category',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final requestedTypes = <String?>[];
      final service = NewsService(
        client: MockClient((request) async {
          requestedTypes.add(request.url.queryParameters['type']);
          return http.Response(
            '{"status":200,"pagination":{"page":1,"limit":24,"next":null},"data":[]}',
            200,
          );
        }),
      );
      getIt.registerSingleton(service);
      addTearDown(() async {
        service.dispose();
        await getIt.unregister<NewsService>();
      });
      await tester.runAsync(LocalizationService().init);
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) =>
              RepaintBoundary(key: reviewCaptureKey, child: child),
          home: const UpdatesScreen(),
        ),
      );
      await tester.pumpAndSettle();
      final indicator = find.byKey(MbSegmentedSelector.indicatorKey);
      final page = find.byType(SiblingTabSwipe);
      final left = tester.getCenter(indicator).dx;
      final drag = await tester.startGesture(tester.getCenter(page));
      await drag.moveBy(const Offset(-32, 0));
      await drag.moveBy(const Offset(-330, 0));
      await tester.pump();
      final held = tester.getCenter(indicator).dx;
      expect(held, greaterThan(left));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getCenter(indicator).dx, held);
      expect(requestedTypes, [null]);
      await captureReviewWidget(tester, 'stage11-updates-held-swipe');
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(tester.getCenter(indicator).dx, closeTo(left, 1));
      expect(requestedTypes, [null]);
      await tester.drag(page, const Offset(-470, 0));
      await tester.pumpAndSettle();
      expect(requestedTypes, [null, 'default']);
      expect(
        tester
            .widget<MbSegmentedSelector>(find.byType(MbSegmentedSelector))
            .selected,
        1,
      );
    },
  );

  testWidgets(
    'sparse Updates offers bounded continuation without reporting failure',
    (tester) async {
      final pages = <int>[];
      SettingsManager.resetForTesting();
      final service = NewsService(
        client: MockClient((request) async {
          final page = int.parse(request.url.queryParameters['page']!);
          pages.add(page);
          return http.Response(
            jsonEncode({
              'status': 200,
              'pagination': {
                'page': page,
                'limit': 24,
                'next': page < 6 ? '?page=${page + 1}' : null,
              },
              'data': [
                {
                  'id': page,
                  'title': 'Update $page',
                  'type': 'review',
                  'source_name': 'ann',
                  'url': 'https://www.animenewsnetwork.com/review/fixture',
                  'series': [
                    {
                      'id': page,
                      'title': 'Test series',
                      'state': 'active',
                      'type': 'manga',
                      'content_rating': page < 6 ? 'erotica' : 'safe',
                    },
                  ],
                },
              ],
            }),
            200,
          );
        }),
      );
      getIt.registerSingleton(service);
      addTearDown(() async {
        service.dispose();
        await getIt.unregister<NewsService>();
      });
      await tester.runAsync(LocalizationService().init);
      await tester.pumpWidget(const MaterialApp(home: UpdatesScreen()));
      await tester.pumpAndSettle();
      expect(pages, [1, 2, 3, 4]);
      expect(find.text('Retry'), findsNothing);
      await tester.tap(find.text('Continue looking'));
      await tester.pumpAndSettle();
      expect(pages, [1, 2, 3, 4, 5, 6]);
      expect(find.text('Update 6'), findsOneWidget);
    },
  );

  test(
    'Updates uses v2 article types, coalesces and follows verified continuation',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      var requests = 0;
      final service = NewsService(
        client: MockClient((request) async {
          requests++;
          expect(request.url.path, '/v2/news');
          expect(request.url.queryParametersAll['type'], ['review']);
          final page = int.parse(request.url.queryParameters['page']!);
          if (page == 1) {
            entered.complete();
            await release.future;
          }
          return http.Response(
            jsonEncode({
              'status': 200,
              'pagination': {
                'page': page,
                'limit': 24,
                'next': page == 1 ? '?page=2' : null,
              },
              'data': [
                {
                  'id': page,
                  'title': 'Fixture review',
                  'type': 'review',
                  'source_name': 'ann',
                  'url': 'https://www.animenewsnetwork.com/review/fixture',
                  'published_at': null,
                  'created_at': '2026-01-01T10:00:00Z',
                  'series': [
                    {
                      'id': 9,
                      'title': 'Old name',
                      'type': 'manga',
                      'state': 'active',
                      'content_rating': 'safe',
                      'titles': [
                        {
                          'title': 'Preferred title',
                          'language': 'en',
                          'is_primary': true,
                        },
                      ],
                    },
                  ],
                },
                {
                  'id': 200,
                  'title': 'Foreign article',
                  'type': 'review',
                  'url': 'https://other.example',
                },
              ],
            }),
            200,
          );
        }),
      );
      addTearDown(service.dispose);

      final first = service.fetchUpdates(type: 'review', page: 1);
      await entered.future;
      final same = service.fetchUpdates(type: 'review', page: 1, refresh: true);
      expect(identical(first, same), isTrue);
      release.complete();
      final result = await first;
      expect(result.articles.single.publishedAt, isEmpty);
      expect(result.articles.single.series.single.title, 'Preferred title');
      expect(result.nextPage, 2);
      expect(
        (await service.fetchUpdates(
          type: 'review',
          page: 1,
        )).articles.single.id,
        '1',
      );
      expect(
        (await service.fetchUpdates(type: 'review', page: 2)).nextPage,
        isNull,
      );
      expect(requests, 2);
    },
  );
}
