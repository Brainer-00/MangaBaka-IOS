import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_filters.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/browse/controllers/mix_controller.dart';
import 'package:mangabaka_app/features/browse/models/mix_result.dart';
import 'package:mangabaka_app/features/browse/services/mix_service.dart';
import 'package:mangabaka_app/features/profile/models/mb_profile.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/autocomplete_series_result.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockMixService extends Fake implements MixService {
  MixResult mixResult = const MixResult(series: [], dna: [], seedCount: 0);
  List<AutocompleteSeriesResult> seedSuggestions = [];
  Object? mixError;
  int fetchMixCalls = 0;
  int fetchSeedCalls = 0;
  Map<String, dynamic>? lastFetchMixArgs;

  /// When set, fetchMix returns this future instead of [mixResult] (used to
  /// simulate a slow request that overlaps a newer one).
  Future<MixResult>? pendingMixResponse;

  @override
  Future<MixResult> fetchMix({
    required List<int> seriesIds,
    int limit = 24,
    int page = 1,
    MixPopularity popularity = MixPopularity.balanced,
    SearchFilters? filters,
    List<String>? contentRating,
    List<String>? notContentRating,
    bool strict = true,
    String? blendUserId,
    String? excludeUserLibrary,
  }) async {
    fetchMixCalls++;
    lastFetchMixArgs = {
      'ids': seriesIds,
      'page': page,
      'popularity': popularity,
      'filters': filters,
      'strict': strict,
      'blendUserId': blendUserId,
      'excludeUserLibrary': excludeUserLibrary,
      'contentRating': contentRating,
      'notContentRating': notContentRating,
    };
    final pending = pendingMixResponse;
    if (pending != null) {
      pendingMixResponse = null;
      return pending;
    }
    if (mixError != null) throw mixError!;
    return mixResult;
  }

  @override
  Future<List<AutocompleteSeriesResult>> fetchSeedSuggestions(
    List<int> seriesIds,
  ) async {
    fetchSeedCalls++;
    return seedSuggestions;
  }
}

class _MockAuth extends Fake implements ProfileAuthService {
  final changes = ChangeNotifier();
  static const account = 'deafb123-1111-4444-8888-aaaaaaaaaaaa';
  LibraryCacheLease? lease;
  bool read = true;
  int generation = 1;
  int session = 1;
  String profile = account;
  @override
  bool get isLoggedIn => true;
  @override
  bool get canReadLibrary => read;
  @override
  int get sessionGeneration => session;
  @override
  int get libraryAuthorizationGeneration => generation;
  @override
  LibraryCacheLease? get libraryLease => lease;
  @override
  MbProfile? get cachedProfile =>
      MbProfile(id: profile, role: 'user', scopes: const []);
  @override
  void addListener(VoidCallback listener) => changes.addListener(listener);
  @override
  void removeListener(VoidCallback listener) =>
      changes.removeListener(listener);
}

Series _series(
  String id, {
  String title = 'Test',
  String rating = '',
  String type = '',
  String contentRating = 'safe',
}) {
  return Series.fromJson({
    'id': id,
    'title': title,
    'native_title': '',
    'romanized_title': '',
    'secondary_titles': {},
    'authors': [],
    'artists': [],
    'description': '',
    'year': '',
    'status': '',
    'is_licensed': false,
    'has_anime': false,
    'content_rating': contentRating,
    'type': type,
    'rating': rating,
    'final_volume': '',
    'total_chapters': '',
    'links': [],
    'publishers': [],
    'genres': [],
    'tags': [],
    'last_updated_at': '',
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockMixService mockMix;
  late MixController controller;
  late _MockAuth auth;

  setUp(() async {
    await resetServiceLocator();
    getIt.registerSingleton<LoggingService>(LoggingService());

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => '.',
        );
    SharedPreferences.setMockInitialValues({});
    SettingsManager.resetForTesting();
    await SettingsManager().init();

    mockMix = _MockMixService();
    getIt.registerSingleton<MixService>(mockMix);
    auth = _MockAuth();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    auth.lease = await db.ownedLibraryDao.activate(
      VerifiedLibraryOwner.fromVerifiedAccountId(_MockAuth.account),
    );
    await db.close();
    getIt.registerSingleton<ProfileAuthService>(auth);

    controller = MixController();
  });

  tearDown(() {
    controller.dispose();
    auth.changes.dispose();
  });

  group('MixController seeds', () {
    test('starts with no seeds and no results', () {
      expect(controller.seeds, isEmpty);
      expect(controller.results, isEmpty);
      expect(controller.hasSeeds, isFalse);
    });

    test('addSeed appends, triggers fetch, and refuses duplicates', () async {
      controller.addSeed(_series('1'));
      await Future<void>.delayed(Duration.zero);

      expect(controller.seeds.map((s) => s.id), ['1']);
      expect(controller.hasSeeds, isTrue);
      expect(mockMix.fetchMixCalls, 1);

      controller.addSeed(_series('1', title: 'Dup'));
      expect(controller.seeds, hasLength(1));
    });

    test('addSeed beyond 2 triggers seed suggestions', () async {
      controller.addSeed(_series('1'));
      controller.addSeed(_series('2'));
      await Future<void>.delayed(Duration.zero);
      expect(mockMix.fetchSeedCalls, greaterThanOrEqualTo(1));
    });

    test('removeSeed clears results when last seed removed', () async {
      mockMix.mixResult = MixResult(
        series: [_series('99')],
        dna: const [],
        seedCount: 1,
      );
      controller.addSeed(_series('1'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.results, isNotEmpty);

      controller.removeSeed(_series('1'));
      expect(controller.seeds, isEmpty);
      expect(controller.results, isEmpty);
      expect(controller.dna, isEmpty);
    });

    test('clearSeeds resets everything', () async {
      controller.addSeed(_series('1'));
      controller.addSeed(_series('2'));
      await Future<void>.delayed(Duration.zero);
      controller.clearSeeds();
      expect(controller.seeds, isEmpty);
      expect(controller.results, isEmpty);
      expect(controller.dna, isEmpty);
      expect(controller.seedSuggestions, isEmpty);
    });

    test('isSeed checks by int id', () {
      controller.addSeed(_series('7'));
      expect(controller.isSeed(7), isTrue);
      expect(controller.isSeed(8), isFalse);
    });
  });

  group('MixController fetch behavior', () {
    test(
      'passes strict, blendUserId, excludeUserLibrary when enabled',
      () async {
        controller.setBlendUser(true);
        controller.setExcludeLibrary(true);
        controller.addSeed(_series('5'));
        await Future<void>.delayed(Duration.zero);

        final args = mockMix.lastFetchMixArgs!;
        expect(args['strict'], isTrue);
        expect(args['blendUserId'], _MockAuth.account.replaceAll('-', ''));
        expect(
          args['excludeUserLibrary'],
          _MockAuth.account.replaceAll('-', ''),
        );
      },
    );

    test('records error string on failure and clears results', () async {
      mockMix.mixError = Exception('mix down');
      controller.addSeed(_series('1'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.error, 'mix_failed');
      expect(controller.results, isEmpty);
      expect(controller.isLoading, isFalse);
    });

    test('refresh re-fetches with the same seeds', () async {
      controller.addSeed(_series('1'));
      await Future<void>.delayed(Duration.zero);
      final calls = mockMix.fetchMixCalls;

      await controller.refresh();
      expect(mockMix.fetchMixCalls, calls + 1);
    });
  });

  group('MixController stale responses', () {
    test('slow mix response is discarded after seeds are cleared', () async {
      final slowResponse = Completer<MixResult>();
      mockMix.pendingMixResponse = slowResponse.future;

      controller.addSeed(_series('1'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.isLoading, isTrue);

      controller.clearSeeds();
      expect(controller.isLoading, isFalse);

      slowResponse.complete(
        MixResult(series: [_series('99')], dna: const [], seedCount: 1),
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.results, isEmpty);
      expect(controller.isLoading, isFalse);
    });

    test(
      'slow mix response is discarded when a newer fetch finished',
      () async {
        final slowResponse = Completer<MixResult>();
        mockMix.pendingMixResponse = slowResponse.future;

        // First fetch hangs.
        controller.addSeed(_series('1'));
        await Future<void>.delayed(Duration.zero);

        // Second fetch resolves immediately with the fresh result.
        mockMix.mixResult = MixResult(
          series: [_series('98', title: 'Fresh')],
          dna: const [],
          seedCount: 2,
        );
        controller.addSeed(_series('2'));
        await Future<void>.delayed(Duration.zero);
        expect(controller.results.map((s) => s.title), ['Fresh']);

        // The old response arrives late — it must not overwrite the fresh one.
        slowResponse.complete(
          MixResult(
            series: [_series('99', title: 'Stale')],
            dna: const [],
            seedCount: 1,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(controller.results.map((s) => s.title), ['Fresh']);
        expect(controller.isLoading, isFalse);
      },
    );
  });

  testWidgets(
    'alternate ordering waits for every page and restores server order',
    (tester) async {
      mockMix.mixResult = MixResult(
        series: [_series('11', rating: '60', type: 'manga')],
        dna: const [],
        seedCount: 1,
        nextPage: 2,
        total: 3,
      );
      controller.addSeed(_series('1'));
      await tester.pump();
      expect(controller.results.map((series) => series.id), ['11']);
      final held = Completer<MixResult>();
      mockMix.pendingMixResponse = held.future;
      controller.setSort(MixSort.highestRated);
      expect(controller.assembling, isTrue);
      expect(controller.results, isEmpty);
      expect(mockMix.lastFetchMixArgs!['page'], 2);
      held.complete(
        MixResult(
          series: [
            _series('11'),
            _series('12', rating: '90', type: 'novel'),
            _series('13'),
          ],
          dna: const [],
          seedCount: 1,
        ),
      );
      await tester.pump();
      expect(controller.results.map((series) => series.id), ['12', '11', '13']);
      controller.clearFilters();
      expect(controller.results.map((series) => series.id), ['11', '12', '13']);
      expect(mockMix.fetchMixCalls, 2);
      controller.setFilters(SearchFilters(type: ['manga']));
      controller.setFilters(
        SearchFilters(type: ['manga'], status: ['completed']),
      );
      expect(controller.results, isEmpty);
      mockMix.mixResult = MixResult(
        series: [_series('11', type: 'manga')],
        dna: [],
        seedCount: 1,
      );
      await tester.pump(const Duration(milliseconds: 225));
      await tester.pump();
      expect((mockMix.lastFetchMixArgs!['filters'] as SearchFilters).status, [
        'completed',
      ]);
      expect(controller.results.map((series) => series.id), ['11']);
      expect(mockMix.fetchMixCalls, 3);
    },
  );
  for (final change in ['filters', 'account', 'grant', 'accepted']) {
    testWidgets('Mix restricted confirmation scope: $change', (tester) async {
      final settings = SettingsManager();
      await settings.setContentPreferences(['safe']);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MixFilters(controller: controller)),
        ),
      );
      final rating = find.byTooltip('content_rating');
      await tester.ensureVisible(rating);
      await tester.pumpAndSettle();
      await tester.tap(rating);
      await tester.pumpAndSettle();
      await tester.tap(find.text('content_rating_erotica'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      switch (change) {
        case 'filters':
          controller.setFilters(SearchFilters(type: ['manga']));
        case 'account':
          auth.profile = 'replacement';
          auth.session++;
          auth.changes.notifyListeners();
        case 'grant':
          auth.read = false;
          auth.generation++;
          auth.changes.notifyListeners();
      }
      await tester.tap(find.text('content_restricted_enable'));
      await tester.pumpAndSettle();
      expect(
        settings.contentPreferences,
        change == 'accepted' ? ['safe', 'erotica'] : ['safe'],
      );
      expect(
        controller.filters.contentRating,
        change == 'accepted' ? ['erotica'] : isEmpty,
      );
    });
  }

  MixResult page(List<Series> rows, [int? next]) =>
      MixResult(series: rows, dna: [], seedCount: 1, nextPage: next);

  for (final change in ['account', 'grant', 'ratings']) {
    test('Mix invalidates an append immediately on $change changes', () async {
      final settings = SettingsManager();
      await settings.setContentPreferences(['safe', 'erotica']);
      controller.setExcludeLibrary(change != 'ratings');
      controller.setBlendUser(change == 'grant');
      mockMix.mixResult = page([_series('11', contentRating: 'erotica')], 2);
      controller.addSeed(_series('1'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.results.single.id, '11');
      final held = Completer<MixResult>();
      mockMix.pendingMixResponse = held.future;
      final append = controller.loadMore();
      switch (change) {
        case 'account':
          auth.profile = 'replacement';
          auth.session++;
          auth.changes.notifyListeners();
        case 'grant':
          auth.read = false;
          auth.generation++;
          auth.changes.notifyListeners();
        case 'ratings':
          mockMix.mixResult = page([_series('13')]);
          await settings.setContentPreferences(['safe']);
      }
      expect(controller.results, isEmpty);
      held.complete(page([_series('12')], 3));
      await append;
      expect(controller.results, isEmpty);
      if (change == 'ratings') {
        final refreshed = Completer<void>();
        void checkRefresh() {
          if (controller.results.isNotEmpty && !refreshed.isCompleted) {
            refreshed.complete();
          }
        }

        controller.addListener(checkRefresh);
        try {
          checkRefresh();
          await refreshed.future.timeout(const Duration(seconds: 5));
        } finally {
          controller.removeListener(checkRefresh);
        }
        expect(controller.results.single.id, '13');
        expect(mockMix.lastFetchMixArgs!['page'], 1);
      } else {
        expect(controller.bindingUnavailable, isTrue);
        await controller.loadMore();
        expect(mockMix.fetchMixCalls, 2);
      }
    });
  }

  test('Mix retries the failed page and deduplicates its results', () async {
    mockMix.mixResult = page([_series('11')], 2);
    controller.addSeed(_series('1'));
    await Future<void>.delayed(Duration.zero);
    mockMix.mixError = StateError('fixture page failure');
    await controller.loadMore();
    expect(controller.error, 'mix_failed');
    expect(controller.nextPage, 2);
    expect(controller.results.single.id, '11');
    mockMix.mixError = null;
    mockMix.mixResult = page([_series('11'), _series('12')], 3);
    await controller.loadMore();
    expect(mockMix.lastFetchMixArgs!['page'], 2);
    expect(controller.results.map((series) => series.id), ['11', '12']);
    expect(controller.nextPage, 3);
  });

  test(
    'Best Match interrupts assembly and retains genuine continuation',
    () async {
      mockMix.mixResult = page([_series('11')], 2);
      controller.addSeed(_series('1'));
      await Future<void>.delayed(Duration.zero);
      final held = Completer<MixResult>();
      mockMix.pendingMixResponse = held.future;
      controller.setSort(MixSort.highestRated);
      expect(controller.results, isEmpty);
      controller.setSort(MixSort.bestMatch);
      expect(controller.results.single.id, '11');
      held.complete(page([], 3));
      await Future<void>.delayed(Duration.zero);
      expect(controller.nextPage, 3);
      expect(mockMix.fetchMixCalls, 2);
      mockMix.mixResult = page([_series('13')]);
      await controller.loadMore();
      expect(mockMix.lastFetchMixArgs!['page'], 3);
      expect(controller.results.map((series) => series.id), ['11', '13']);
    },
  );
}
