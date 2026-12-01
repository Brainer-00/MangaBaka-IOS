import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:mangabaka_app/core/database/database.dart'
    show LibraryCacheLease;
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/network/backend_health_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/publisher/models/publisher_discovery.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_discovery_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/stacks/stack_models.dart';
import 'package:mangabaka_app/features/stacks/stack_service.dart';

/// The last successful value, if any, remains useful during a same-context
/// request or failure. An empty list is a successful value.
class HomeLoad<T> {
  T? _value;
  bool _failed = false;
  T? get value => _value;
  bool get failed => _failed;
  bool get loading => _active != null;
  Future<void>? _active;
  Object? _request;

  void _clear() {
    _request = null;
    _active = null;
    _value = null;
    _failed = false;
  }

  void _invalidateForContentChange() {
    _request = null;
    _active = null;
    _failed = true;
  }
}

class HomeController extends ChangeNotifier with WidgetsBindingObserver {
  HomeController(
    this.service,
    this.auth, {
    this.publicStacks,
    this.publisherDiscovery,
    Random? random,
    DateTime Function()? now,
  }) : _random = random ?? Random(),
       _now = now ?? DateTime.now,
       _health = getIt.isRegistered<BackendHealthService>()
           ? getIt<BackendHealthService>()
           : null {
    _owner = HomeService.ownerFor(auth);
    _contentPreferences = _readContent();
    _previousHealth = _health?.status.value;
    _health?.status.addListener(_healthChanged);
    auth.addListener(_authChanged);
    _settings.addListener(_settingsChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  final HomeService service;
  final ProfileAuthService auth;
  final PublicStackReader? publicStacks;
  final PublisherDiscoveryService? publisherDiscovery;
  final BackendHealthService? _health;
  final Random _random;
  final DateTime Function() _now;
  final _settings = SettingsManager();
  static final _logger = LoggingService.logger;

  final publishers = HomeLoad<List<PublisherCard>>();
  final trending = HomeLoad<List<Series>>();
  final rising = HomeLoad<List<Series>>();
  final stacks = HomeLoad<List<StackSummary>>();
  Set<String> _stackRatings = stackPreviewRatings();
  Set<String>? _stackCoverRatings;
  bool get stackCoversCurrent => setEquals(_stackCoverRatings, _stackRatings);
  List<StackSummary> get stackItems => [
    for (final stack in stacks.value ?? const <StackSummary>[])
      if (_stackRatings.contains(stack.rating.name)) stack,
  ];
  final hiddenGems = HomeLoad<List<Series>>();
  final newReleases = HomeLoad<List<Series>>();
  final forYou = HomeLoad<List<Series>>();
  final readiness = HomeLoad<ForYouReadiness>();
  final _pool = HomeLoad<List<TopGenre>>();
  final _genres = <int, HomeLoad<List<Series>>>{};
  List<TopGenre> _selection = const [];
  List<TopGenre> get selection => owner == null ? const [] : _selection;
  HomeLoad<List<Series>> genre(int id) => _genres[id]!;

  late Set<String> _contentPreferences;
  RecommendationOwner? _owner;
  RecommendationOwner? get owner =>
      _owner == HomeService.ownerFor(auth) ? _owner : null;
  List<Series> get preview => owner == null ? const [] : items(forYou);
  bool get showForYou => owner != null && readiness.value?.isReady == true;
  bool get topInBusy => _rotation != null || _pool.loading;
  bool get topInFailed => _rotationFailed || _pool.failed;
  DateTime? _poolFetchedAt;
  Object? _rotation;
  bool _rotationFailed = false;

  String? trendingType;
  int trendingWindow = 7;
  int risingWindow = 7;
  int _recovery = 0;
  BackendHealthStatus? _previousHealth;
  bool _disposed = false;
  // Match the backend recovery probe's response timeout. HTTP and Library
  // operations own their full lifetimes and remain coalesced past this wait.
  static const manualRefreshDeadline = Duration(seconds: 8);
  Completer<void>? _manualRefresh;
  Object _refreshContext = Object();
  ({Object context, LibraryCacheLease? lease, Future<void> completion})?
  _manualWork;
  Timer? _manualDeadline;
  bool _manualRefreshDeferred = false;
  bool get manualRefreshDeferred => _manualRefreshDeferred;
  Future<void>? _fullRefresh;
  Future<void>? _libraryRefresh;
  Object? _libraryRefreshLease;

  List<Series> items(HomeLoad<List<Series>> load) => [
    for (final item in load.value ?? const <Series>[])
      if (_contentPreferences.contains(item.contentRating)) item,
  ];

  Set<String> _readContent() =>
      ContentRatingFilter.allowed(_settings.contentPreferences);

  void _healthChanged() {
    final next = _health?.status.value;
    final recovered =
        _previousHealth == BackendHealthStatus.down &&
        next == BackendHealthStatus.healthy;
    _previousHealth = next;
    if (next == BackendHealthStatus.down) _finishManualRefresh(deferred: true);
    if (!recovered) return;
    _recovery++;
    // The HTTP client can report recovery before its request has settled.
    scheduleMicrotask(() {
      if (!_disposed) unawaited(_load(staleOnly: true));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _health?.isDown != true) {
      unawaited(_load(staleOnly: true));
    }
  }

  void _authChanged() {
    final next = HomeService.ownerFor(auth);
    if (_owner == next) return;
    _owner = next;
    readiness._clear();
    forYou._clear();
    _pool._clear();
    _poolFetchedAt = null;
    _selection = const [];
    _genres.clear();
    _rotation = null;
    _rotationFailed = false;
    _invalidateManualRefresh();
    notifyListeners();
    if (next != null) unawaited(_loadPersonalized(staleOnly: true));
  }

  void _settingsChanged() {
    final ratings = stackPreviewRatings();
    if (!setEquals(_stackRatings, ratings)) {
      _stackRatings = ratings;
      stacks._invalidateForContentChange();
      if (_health?.isDown != true) {
        unawaited(_loadStacks(staleOnly: true));
      } else {
        notifyListeners();
      }
    }
    final next = _readContent();
    if (setEquals(next, _contentPreferences)) return;
    _contentPreferences = next;
    for (final load in [trending, rising, hiddenGems, newReleases, forYou]) {
      load._invalidateForContentChange();
    }
    for (final load in _genres.values) {
      load._invalidateForContentChange();
    }
    _rotation = null;
    _rotationFailed = false;
    _invalidateManualRefresh();
    unawaited(_load(staleOnly: true));
  }

  Future<void> refresh() {
    if (_manualRefresh case final active?) return active.future;
    if (_health?.isDown == true) {
      for (final load in [
        trending,
        rising,
        hiddenGems,
        newReleases,
        forYou,
        ..._genres.values,
      ]) {
        load._failed = true;
      }
      if (publicStacks != null) stacks._failed = true;
      if (publisherDiscovery != null) publishers._failed = true;
      notifyListeners();
      // Global Retry and the existing health probe own offline recovery.
      return Future.value();
    }
    final interaction = _manualRefresh = Completer<void>();
    final lease = auth.libraryLease;
    final capturedContext = _refreshContext;
    _manualDeadline = Timer(manualRefreshDeadline, () {
      _finishManualRefresh(deferred: true);
    });

    final pending = _manualWork;
    final Future<void> completion;
    if (pending != null &&
        pending.context == capturedContext &&
        pending.lease == lease) {
      completion = pending.completion;
    } else {
      completion = Future.wait([_load(), if (lease != null) _reconcile(lease)])
          .then<void>(
            (_) {},
            onError: (Object error) {
              _logger.warning('Home refresh failed (${error.runtimeType})');
            },
          );
      _manualWork = (
        context: capturedContext,
        lease: lease,
        completion: completion,
      );
    }
    unawaited(
      completion.then((_) {
        if (identical(_manualWork?.completion, completion)) _manualWork = null;
        if (identical(_manualRefresh, interaction)) _finishManualRefresh();
        if (_manualWork == null && _manualRefreshDeferred && !_disposed) {
          _manualRefreshDeferred = false;
          notifyListeners();
        }
      }),
    );
    return interaction.future;
  }

  void _invalidateManualRefresh() {
    _refreshContext = Object();
    _fullRefresh = null;
    _finishManualRefresh();
    _manualRefreshDeferred = false;
  }

  void _finishManualRefresh({bool deferred = false}) {
    final interaction = _manualRefresh;
    if (interaction == null) return;
    _manualRefresh = null;
    _manualDeadline?.cancel();
    _manualRefreshDeferred = deferred;
    interaction.complete();
    if (!_disposed) notifyListeners();
  }

  Future<void> _reconcile(LibraryCacheLease lease) {
    final active = _libraryRefresh;
    if (active != null && _libraryRefreshLease == lease) return active;
    _libraryRefreshLease = lease;
    late final Future<void> request;
    request =
        Future<void>.sync(() => getIt<LibraryService>().reconcileLibrary(lease))
            .catchError((Object error) {
              _logger.warning(
                'Home Library refresh failed (${error.runtimeType})',
              );
            })
            .whenComplete(() {
              if (identical(_libraryRefresh, request)) _libraryRefresh = null;
            });
    return _libraryRefresh = request;
  }

  Future<void> _load({bool staleOnly = false}) {
    if (staleOnly) return _loadRails(staleOnly: true);
    if (_fullRefresh case final active?) return active;
    late final Future<void> request;
    request = _loadRails(staleOnly: false).whenComplete(() {
      if (identical(_fullRefresh, request)) _fullRefresh = null;
    });
    return _fullRefresh = request;
  }

  Future<void> _loadStacks({required bool staleOnly}) {
    final reader = publicStacks;
    if (reader == null) return Future.value();
    final ratings = _stackRatings;
    bool current() => !_disposed && identical(ratings, _stackRatings);
    return _run(
      stacks,
      () async => (await reader.search(
        ratings: ratings,
        limit: 5,
        active: current,
      )).items,
      staleOnly: staleOnly,
      isCurrent: current,
      onSuccess: (_) => _stackCoverRatings = ratings,
    );
  }

  Future<void> _loadPublishers({required bool staleOnly}) {
    final discovery = publisherDiscovery;
    if (discovery == null) return Future.value();
    return _run(
      publishers,
      () async => (await discovery.directory(limit: 10)).items,
      staleOnly: staleOnly,
    );
  }

  Future<void> retryPublishers() => _loadPublishers(staleOnly: true);

  Future<void> _loadRails({required bool staleOnly}) async {
    unawaited(_loadStacks(staleOnly: staleOnly));
    unawaited(_loadPublishers(staleOnly: staleOnly));
    await Future.wait([
      _run(trending, _fetchTrending, staleOnly: staleOnly),
      _run(rising, _fetchRising, staleOnly: staleOnly),
      _run(hiddenGems, service.fetchHiddenGems, staleOnly: staleOnly),
      _run(newReleases, service.fetchNewReleases, staleOnly: staleOnly),
      _loadPersonalized(staleOnly: staleOnly),
    ]);
  }

  Future<void> _loadPersonalized({required bool staleOnly}) async {
    final captured = owner;
    if (captured == null) return;
    bool current() => captured == owner;
    final readinessRequest = _run(
      readiness,
      service.fetchForYouReadiness,
      staleOnly: staleOnly,
      isCurrent: current,
      onSuccess: (value) {
        if (!value.isReady) forYou._clear();
      },
    );
    final poolRequest = _refreshPool(current);
    await Future.wait([
      () async {
        await readinessRequest;
        if (current() && showForYou) {
          await _run(
            forYou,
            service.fetchForYou,
            staleOnly: staleOnly,
            isCurrent: current,
          );
        }
      }(),
      () async {
        await poolRequest;
        if (current()) await _loadSelected(current, staleOnly: staleOnly);
      }(),
    ]);
  }

  Future<void> _refreshPool(bool Function() current, {bool rotate = false}) {
    final fresh =
        _poolFetchedAt != null &&
        _now().difference(_poolFetchedAt!) < const Duration(minutes: 5);
    return _run(
      _pool,
      () async {
        final list = await service.fetchTopGenres(limit: 10);
        if (list == null) return null;
        final unique = <int, TopGenre>{};
        for (final genre in list) {
          if (genre.tagId > 0 && genre.tagId <= 2147483647) {
            unique.putIfAbsent(genre.tagId, () => genre);
          }
        }
        return unique.values.toList(growable: false);
      },
      staleOnly: fresh,
      isCurrent: current,
      onSuccess: (pool) {
        _poolFetchedAt = _now();
        if (rotate) return;
        final byId = {for (final genre in pool) genre.tagId: genre};
        final retained = [for (final genre in _selection) ?byId[genre.tagId]];
        final available =
            pool.where((genre) => !retained.contains(genre)).toList()
              ..shuffle(_random);
        _select([...retained, ...available.take(3 - retained.length)]);
      },
    );
  }

  void _select(List<TopGenre> selection) {
    _selection = selection;
    for (final genre in selection) {
      _genres.putIfAbsent(genre.tagId, HomeLoad.new);
    }
    final selectedIds = selection.map((genre) => genre.tagId).toSet();
    _genres.removeWhere((id, _) => !selectedIds.contains(id));
  }

  Future<void> _loadSelected(
    bool Function() current, {
    required bool staleOnly,
  }) async {
    await Future.wait([
      for (final tag in _selection)
        _run(
          genre(tag.tagId),
          () => service.fetchTopInGenre(tag.tagId),
          staleOnly: staleOnly,
          isCurrent: () =>
              current() &&
              _selection.any((selected) => selected.tagId == tag.tagId),
        ),
    ]);
  }

  Future<void> rotateTopIn() async {
    final captured = owner;
    if (captured == null || topInBusy) return;
    final rotation = _rotation = Object();
    bool current() =>
        !_disposed && captured == owner && identical(_rotation, rotation);
    _rotationFailed = false;
    notifyListeners();
    try {
      await _refreshPool(current, rotate: true);
      if (!current()) return;
      if (_pool.failed) return;
      final pool = _pool.value ?? const [];
      final selected = chooseTopGenres(pool, _selection, _random);
      final ids = selected.map((tag) => tag.tagId).toSet();
      final sameGroup =
          selected.length == _selection.length &&
          _selection.every((tag) => ids.contains(tag.tagId));
      final next = sameGroup ? _selection : selected;
      final updates = <int, HomeLoad<List<Series>>>{
        for (final tag in next) tag.tagId: _genres[tag.tagId] ?? HomeLoad(),
      };
      await Future.wait([
        for (final entry in updates.entries)
          if (entry.value.value == null || entry.value.failed)
            _run(
              entry.value,
              () => service.fetchTopInGenre(entry.key),
              staleOnly: true,
              isCurrent: current,
            ),
      ]);
      if (!current()) return;
      _rotationFailed = updates.values.any((load) => load.failed);
      if (!_rotationFailed) {
        _genres.addAll(updates);
        _select(next);
      }
    } finally {
      if (current()) {
        _rotation = null;
        notifyListeners();
      }
    }
  }

  @visibleForTesting
  static List<TopGenre> chooseTopGenres(
    List<TopGenre> pool,
    List<TopGenre> previous,
    Random random,
  ) {
    final previousIds = previous.map((genre) => genre.tagId).toSet();
    final different = <TopGenre>[];
    final repeated = <TopGenre>[];
    final seen = <int>{};
    for (final genre in pool) {
      if (genre.tagId < 1 ||
          genre.tagId > 2147483647 ||
          !seen.add(genre.tagId)) {
        continue;
      }
      (previousIds.contains(genre.tagId) ? repeated : different).add(genre);
    }
    different.shuffle(random);
    repeated.shuffle(random);
    return [...different, ...repeated].take(3).toList(growable: false);
  }

  Future<List<Series>?> _fetchTrending() =>
      service.fetchTrending(type: trendingType, windowDays: trendingWindow);

  Future<List<Series>?> _fetchRising() =>
      service.fetchRising(windowDays: risingWindow);

  void selectTrending(String? type, int days) {
    if (type == trendingType && days == trendingWindow) return;
    trendingType = type;
    trendingWindow = days;
    _invalidateManualRefresh();
    trending._clear();
    unawaited(_run(trending, _fetchTrending));
  }

  void selectRising(int days) {
    if (days == risingWindow) return;
    risingWindow = days;
    _invalidateManualRefresh();
    rising._clear();
    unawaited(_run(rising, _fetchRising));
  }

  Future<void> retryRising() => _run(rising, _fetchRising, staleOnly: true);

  Future<void> _run<T>(
    HomeLoad<T> load,
    Future<T?> Function() request, {
    bool staleOnly = false,
    bool Function()? isCurrent,
    ValueChanged<T>? onSuccess,
  }) {
    final active = load._active;
    if (active != null) return active;
    if (staleOnly && load.value != null && !load.failed) {
      return Future.value();
    }
    final generation = load._request = Object();
    bool current() =>
        !_disposed &&
        identical(load._request, generation) &&
        (isCurrent?.call() ?? true);

    Future<T?> attempt() async {
      try {
        return await request();
      } catch (error) {
        _logger.warning('Home request failed (${error.runtimeType})');
        return null;
      }
    }

    final future = () async {
      var recovery = _recovery;
      var result = await attempt();
      while (result == null &&
          current() &&
          recovery != _recovery &&
          _health?.isDown != true) {
        recovery = _recovery;
        result = await attempt();
      }
      if (!identical(load._request, generation)) return;
      load._active = null;
      if (!current()) return;
      load._failed = result == null;
      if (result != null) {
        load._value = result;
        onSuccess?.call(result);
      }
      notifyListeners();
    }();
    load._active = future;
    notifyListeners();
    return future;
  }

  @override
  void dispose() {
    _disposed = true;
    _finishManualRefresh();
    WidgetsBinding.instance.removeObserver(this);
    _health?.status.removeListener(_healthChanged);
    auth.removeListener(_authChanged);
    _settings.removeListener(_settingsChanged);
    service.dispose();
    super.dispose();
  }
}
