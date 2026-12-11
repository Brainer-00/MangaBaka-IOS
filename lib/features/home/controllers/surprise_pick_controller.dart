import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mangabaka_app/core/database/database.dart'
    show LibraryCacheLease;
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/services/mix_service.dart';
import 'package:mangabaka_app/features/home/models/recommendation_reason.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/home/services/discovery_taste.dart';
import 'package:mangabaka_app/features/library/services/mappers/db_to_api_mapper.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum SurpriseSource {
  personalized,
  exploration,
  signedOut,
  coldStart,
  tasteMix,
}

enum SurpriseStatus {
  idle,
  pending,
  ready,
  unavailable,
  exhausted,
  failed,
  historyUnavailable,
}

enum SurpriseAddStatus { idle, pending, added, existing, uncertain, failed }

typedef SurprisePick = ({
  Series series,
  SurpriseSource source,
  RecommendationReason? reason,
  List<String> seedTitles,
});

typedef _Binding = ({
  int session,
  int authorization,
  bool signedIn,
  LibraryCacheLease? lease,
  RecommendationOwner? owner,
});

/// Successful reveals are stored under a stable account key. Session and
/// authorization generations still fence the operation that publishes a pick.
class SurpriseHistory {
  static const _anyCooldown = 10;
  static const _formatCooldown = 8;
  static const dismissalLimit = 80;
  static final _rolling = <String?>{};
  static String _recentKey(String? account) => account == null
      ? 'surprise.recent.guest'
      : 'surprise.recent.account.$account';

  Future<Set<String>> exclusions(
    SharedPreferences prefs,
    String? account, {
    required bool anyFormat,
  }) async {
    final recent = prefs.getStringList(_recentKey(account)) ?? const [];
    return {
      for (final (index, row) in recent.take(_anyCooldown).indexed)
        if (row.split(':') case [final id, final cooldown]
            when index <
                (anyFormat
                    ? _anyCooldown
                    : int.tryParse(cooldown) ?? _anyCooldown))
          id,
    };
  }

  Future<bool> recordReveal(
    SharedPreferences prefs,
    String? account,
    String id, {
    required bool anyFormat,
    required bool Function() current,
    required VoidCallback reveal,
  }) async {
    if (!current()) return false;
    final key = _recentKey(account);
    final recent = prefs.getStringList(key);
    final cooldown = anyFormat ? _anyCooldown : _formatCooldown;
    var stored = false;
    try {
      stored = await prefs.setStringList(key, [
        '$id:$cooldown',
        ...?recent?.take(_anyCooldown - 1),
      ]);
    } catch (_) {
      // Treat a thrown storage error like an unacknowledged write.
    }
    if (stored && current()) {
      reveal();
      return true;
    }

    // SharedPreferences changes its process cache before the platform write.
    // Restore that cache even if the single compensating write also fails.
    // The caller holds the account reservation until both writes settle.
    try {
      if (recent == null) {
        await prefs.remove(key);
      } else {
        await prefs.setStringList(key, recent);
      }
    } catch (_) {
      // Durable rollback is best-effort. The tentative title was never shown.
    }
    return false;
  }

  // Legacy dismissal/feedback preference keys are ignored. Keep the
  // independently stored cooldown history across sessions and upgrades.
  static const _feedbackLimit = 40;

  static Set<String> _traits(Series series) => {
    for (final genre in series.genres.take(8))
      if (genre.trim().isNotEmpty) 'genre:${genre.trim().toLowerCase()}',
    for (final tag in series.tags.take(8))
      if (tag.trim().isNotEmpty) 'tag:${tag.trim().toLowerCase()}',
  };

  int _weightAdjustment(Series series, Map<String, int> signals) {
    final values = _traits(
      series,
    ).map((trait) => signals[trait] ?? 0).where((value) => value != 0).toList();
    if (values.isEmpty) return 0;
    final average = values.fold(0, (sum, value) => sum + value) / values.length;
    return (average.clamp(-2, 2) * 12).round();
  }

  static void _remember(List<String> ids, String id, int limit) {
    ids.remove(id);
    ids.insert(0, id);
    if (ids.length > limit) ids.removeRange(limit, ids.length);
  }
}

typedef _PreparedPick = ({
  Series series,
  SurpriseSource source,
  RecommendationReason? reason,
});

enum _PreparationOutcome { complete, incomplete, failed, cancelled }

class _Preparation {
  _Preparation({required this.foreground});

  bool foreground;
  late final Future<_PreparationOutcome> settled;
}

class SurprisePickController extends ChangeNotifier {
  SurprisePickController({
    required this.home,
    required this.auth,
    required this.library,
    required this.history,
    Random? random,
    this.explorationChance = .25,
    this.mix,
    bool Function()? routeActive,
  }) : _random = random ?? Random(),
       _routeActive = routeActive ?? _alwaysActive {
    _binding = _activeBinding;
    _allowed = _content;
    auth.addListener(_contextChanged);
    _settings.addListener(_contextChanged);
  }

  final HomeService home;
  final ProfileAuthService auth;
  final LibraryService? library;
  final MixService? mix;
  final SurpriseHistory history;
  final Random _random;

  /// An eligible authenticated roll starts with public discovery 25% of the
  /// time by default. Fresh seeds vary the catalogue pages without offsets.
  final double explorationChance;
  final bool Function() _routeActive;
  final _settings = SettingsManager();

  static bool _alwaysActive() => true;
  late _Binding _binding;
  late Set<String> _allowed;
  bool _disposed = false;
  bool _working = false;
  int _revision = 0;
  final _dismissals = <String>[];
  final _feedback = <String, (Set<String>, int)>{};
  final _pool = <String, _PreparedPick>{};
  final _seenCreators = <String>[];
  final _seedTitles = <String, String>{};
  _Preparation? _preparation;
  DiscoveryTaste? _taste;
  int? _nextTasteCluster;
  static const _lowWater = 8;

  SurprisePick? pick;
  VoidCallback? _unwatchPick;
  SurpriseStatus status = SurpriseStatus.idle;
  SurpriseAddStatus addStatus = SurpriseAddStatus.idle;
  bool dismissalFailed = false;
  bool dismissalSaved = false;
  String? format;
  bool includeAdult = false;
  static const formats = ['manga', 'manhwa', 'manhua', 'novel', 'oel', 'other'];
  static const adultRatings = ['erotica', 'pornographic'];

  void setFilters({required String? format, required bool includeAdult}) {
    if (format == this.format && includeAdult == this.includeAdult) return;
    this.format = format;
    this.includeAdult = includeAdult;
    _allowed = _content;
    _invalidate();
  }

  int get contextRevision => _revision;

  Set<String> get _content => ContentRatingFilter.allowed(
    _settings.contentPreferences,
    excluded: includeAdult ? const [] : adultRatings,
  );
  _Binding get _activeBinding => (
    session: auth.sessionGeneration,
    authorization: auth.libraryAuthorizationGeneration,
    signedIn: auth.isLoggedIn,
    lease: library?.currentLease,
    owner: home.recommendationOwner,
  );

  bool get canAdd => auth.canWriteLibrary && _binding.lease != null;
  bool get working => _working;

  void _contextChanged() {
    final active = _activeBinding;
    final content = _content;
    if (active == _binding && setEquals(content, _allowed)) return;
    if (active != _binding) {
      _dismissals.clear();
      _feedback.clear();
      _seenCreators.clear();
    }
    _binding = active;
    _allowed = content;
    _invalidate();
  }

  void _invalidate() {
    _revision++;
    _pool.clear();
    _seedTitles.clear();
    _preparation = null;
    _taste = null;
    _nextTasteCluster = null;
    _unwatchPick?.call();
    _unwatchPick = null;
    pick = null;
    status = SurpriseStatus.idle;
    addStatus = SurpriseAddStatus.idle;
    dismissalFailed = false;
    dismissalSaved = false;
    notifyListeners();
  }

  bool _current(int revision) =>
      !_disposed &&
      _routeActive() &&
      revision == _revision &&
      _activeBinding == _binding &&
      setEquals(_content, _allowed);

  void cancelPendingRoll() {
    if (status == SurpriseStatus.pending) _invalidate();
  }

  Future<void> roll({bool dismiss = false, Future<void>? beforeReveal}) async {
    if (_working || !_routeActive()) return;
    final revision = _revision;
    final binding = _binding;
    final currentPick = pick;
    final account = binding.lease?.owner.id;
    final rollKey = binding.signedIn ? binding.owner?.$3 ?? account : null;
    if (!SurpriseHistory._rolling.add(rollKey)) return;
    final selectedFormat = format;
    final allowed = _allowed;
    _working = true;
    dismissalFailed = false;
    dismissalSaved = false;
    _unwatchPick?.call();
    _unwatchPick = null;
    pick = null;
    status = SurpriseStatus.pending;
    addStatus = SurpriseAddStatus.idle;
    notifyListeners();
    bool current() => _current(revision);

    try {
      if (binding.signedIn &&
          (binding.owner == null ||
              account == null ||
              binding.owner!.$3 != account ||
              library == null)) {
        status = SurpriseStatus.unavailable;
        return;
      }
      if (dismiss && currentPick != null) {
        SurpriseHistory._remember(
          _dismissals,
          currentPick.series.id,
          SurpriseHistory.dismissalLimit,
        );
        _rememberFeedback(currentPick.series, added: false);
        dismissalSaved = true;
      }
      final prefs = await SharedPreferences.getInstance();
      final excluded = await history.exclusions(
        prefs,
        account,
        anyFormat: selectedFormat == null,
      );
      if (!current()) return;
      excluded.addAll(_dismissals);
      if (allowed.isEmpty) {
        status = SurpriseStatus.exhausted;
        return;
      }
      Series currentMetadata(Series series) =>
          getIt.isRegistered<SeriesService>()
          ? getIt<SeriesService>().cache[series.id] ?? series
          : series;
      bool eligible(Series series) {
        series = currentMetadata(series);
        return series.state == 'active' &&
            series.mergedWith == null &&
            allowed.contains(series.contentRating) &&
            (selectedFormat == null || series.type == selectedFormat) &&
            _isCanonical(series.id) &&
            !excluded.contains(series.id);
      }

      _pool.removeWhere((_, candidate) => !eligible(candidate.series));
      var probes = 0;
      var prepared = false;
      while (current()) {
        if (_pool.isEmpty && !prepared) {
          prepared = true;
          await _prepare(
            binding,
            selectedFormat,
            allowed,
            excluded,
            eligible,
            current,
          );
        }
        if (!current() || _pool.isEmpty) break;

        final candidates = _pool.values
            .where((item) => eligible(item.series))
            .toList();
        _pool.removeWhere((_, candidate) => !eligible(candidate.series));
        if (candidates.isEmpty) continue;
        final signals = <String, int>{};
        for (final (traits, weight) in _feedback.values) {
          for (final trait in traits) {
            signals.update(
              trait,
              (value) => value + weight,
              ifAbsent: () => weight,
            );
          }
        }
        final usesPersonalized = candidates.every(
          (item) => item.source == SurpriseSource.personalized,
        );
        final rank = <String, num>{};
        if (!usesPersonalized) {
          for (final source in SurpriseSource.values) {
            final ranked = candidates
                .where((item) => item.source == source)
                .toList();
            for (final (i, item) in ranked.indexed) {
              rank[item.series.id] =
                  source == SurpriseSource.personalized ||
                      source == SurpriseSource.tasteMix
                  ? 24 * (1 - i / ranked.length)
                  : 0;
            }
          }
        }
        var series = _takeWeighted(
          candidates.map((item) => item.series).toList(),
          personalized: usesPersonalized,
          signals: signals,
          ranks: rank,
        );
        final item = _pool.remove(series.id)!;
        final lease = binding.lease;
        if (lease != null) {
          if (probes++ == 8) {
            status = SurpriseStatus.unavailable;
            return;
          }
          if (await library!.confirmLibraryEntryExists(lease, series.id)) {
            continue;
          }
        }
        if (!current()) return;
        if (!eligible(series)) continue;
        series = currentMetadata(series);
        final reason = item.reason;
        final missingSeeds = reason?.seedIds
            .where((id) => !_seedTitles.containsKey(id))
            .toList();
        if (missingSeeds != null && missingSeeds.isNotEmpty) {
          final seeds = await home.resolveRecommendationSeeds(
            missingSeeds,
            isCurrent: current,
          );
          if (!current()) return;
          for (final seed in seeds) {
            _seedTitles[seed.id] = seed.title;
          }
        }
        if (beforeReveal != null) await beforeReveal;
        if (!current()) return;
        if (!eligible(series)) continue;
        final recorded = await history.recordReveal(
          prefs,
          account,
          series.id,
          anyFormat: selectedFormat == null,
          current: () => current() && eligible(series),
          reveal: () {
            dismissalSaved = false;
            for (final creator in series.authors.take(3)) {
              SurpriseHistory._remember(_seenCreators, creator, 12);
            }
            pick = (
              series: series,
              source: item.source,
              reason: reason,
              seedTitles: [
                for (final id in reason?.seedIds ?? const <String>[])
                  ?_seedTitles[id],
              ],
            );
            status = SurpriseStatus.ready;
            _watchRevealedPick(series);
          },
        );
        if (!recorded && current()) status = SurpriseStatus.historyUnavailable;
        if (recorded &&
            current() &&
            _pool.isNotEmpty &&
            _pool.length <= _lowWater &&
            _preparation == null) {
          // Refill after publication. A later roll can use the remaining pool.
          excluded.add(series.id);
          scheduleMicrotask(() {
            if (current() && !_working && _preparation == null) {
              unawaited(
                _prepare(
                  binding,
                  selectedFormat,
                  allowed,
                  excluded,
                  eligible,
                  current,
                  background: true,
                ).catchError((Object _) {}),
              );
            }
          });
        }
        return;
      }
      if (current()) {
        status = SurpriseStatus.exhausted;
      }
    } catch (_) {
      if (current() && pick == null) status = SurpriseStatus.failed;
    } finally {
      SurpriseHistory._rolling.remove(rollKey);
      _working = false;
      if (!_disposed && _routeActive()) notifyListeners();
    }
  }

  static bool _isCanonical(String value) {
    final id = int.tryParse(value);
    return id != null && id > 0 && id <= 2147483647 && value == '$id';
  }

  // Earlier personalized ranks receive up to twice the base weight.
  // Local feedback changes the draw modestly and never excludes a category.
  Series _takeWeighted(
    List<Series> candidates, {
    required bool personalized,
    required Map<String, int> signals,
    required Map<String, num> ranks,
  }) {
    final count = candidates.length;
    if (!personalized &&
        signals.isEmpty &&
        _seenCreators.isEmpty &&
        _taste == null &&
        ranks.values.every((rank) => rank == 0)) {
      return candidates.removeAt(_random.nextInt(count));
    }
    final weights = [
      for (final (index, series) in candidates.indexed)
        (personalized ? 2 * count - index : 1) *
            (100 +
                history._weightAdjustment(series, signals) +
                (_taste?.affinity(series) ?? 0) +
                (ranks[series.id]?.round() ?? 0) -
                (series.authors.any(_seenCreators.contains) ? 18 : 0)),
    ];
    // Preserve the simpler rank tickets where there is no local signal.
    final scale =
        personalized &&
            signals.isEmpty &&
            _seenCreators.isEmpty &&
            _taste == null
        ? 100
        : 1;
    var ticket = _random.nextInt(
      weights.fold(0, (sum, value) => sum + value ~/ scale),
    );
    var index = 0;
    while (ticket >= weights[index] ~/ scale) {
      ticket -= weights[index] ~/ scale;
      index++;
    }
    return candidates.removeAt(index);
  }

  void _rememberFeedback(Series series, {required bool added}) {
    final traits = SurpriseHistory._traits(series);
    if (traits.isEmpty) return;
    _feedback.remove(series.id);
    _feedback[series.id] = (traits, added ? 1 : -1);
    if (_feedback.length > SurpriseHistory._feedbackLimit) {
      _feedback.remove(_feedback.keys.first);
    }
  }

  Future<void> _prepare(
    _Binding binding,
    String? selectedFormat,
    Set<String> ratings,
    Set<String> excluded,
    bool Function(Series) eligible,
    bool Function() current, {
    bool background = false,
  }) async {
    final inFlight = _preparation;
    if (inFlight != null) {
      if (!background) inFlight.foreground = true;
      final outcome = await inFlight.settled;
      if (current() &&
          !background &&
          _pool.isEmpty &&
          (outcome == _PreparationOutcome.failed ||
              outcome == _PreparationOutcome.incomplete)) {
        throw StateError('Candidate sources did not settle');
      }
      return;
    }
    final task = _Preparation(foreground: !background);
    var allSourcesAttempted = true;
    var failed = false;
    var cold = false;
    final ready = Completer<void>();
    final preparedAtStart = _pool.keys.toSet();
    Future<void> add(
      List<Series> input,
      SurpriseSource source,
      Map<String, RecommendationReason> reasons,
    ) async {
      if (!current()) return;
      final sampled = input
          .where(
            (series) =>
                eligible(series) && !preparedAtStart.contains(series.id),
          )
          .toList();
      var owned = const <String>{};
      if (binding.lease case final lease? when sampled.isNotEmpty) {
        try {
          owned = await library!.existingSeriesIds(
            lease,
            sampled.map((title) => title.id),
          );
        } on AuthException catch (error) {
          if (error.code != 'LIBRARY_CACHE_REQUIRED') rethrow;
        }
      }
      if (!current()) return;
      for (final series in sampled) {
        if (_pool.length >= 144) break;
        if (owned.contains(series.id)) continue;
        final candidate = (
          series: series,
          source: source,
          reason: reasons[series.id],
        );
        if (source == SurpriseSource.personalized) {
          _pool[series.id] = candidate;
        } else {
          _pool.putIfAbsent(series.id, () => candidate);
        }
      }
      if (_pool.isNotEmpty && !ready.isCompleted) ready.complete();
    }

    Future<void> recommendations() async {
      int? page = 1;
      for (
        var batch = 0;
        page != null && batch < (task.foreground ? 2 : 1) && current();
        batch++
      ) {
        final result = await home.fetchRecommendations(
          query: '',
          filters: SearchFilters(
            type: [?selectedFormat],
            contentRating: ratings.toList(),
          ),
          page: page,
          limit: 24,
          includeReasons: true,
          excludeIds: excluded.map(int.tryParse).whereType<int>().toList(),
          isCurrent: current,
        );
        if (!current()) return;
        if (result == null || result.incomplete) {
          throw StateError('Incomplete recommendation page');
        }
        if (result.coldStart) {
          cold = true;
          return;
        }
        await add(result.items, SurpriseSource.personalized, result.reasons);
        page = result.nextPage;
      }
    }

    Future<void> catalogue() async {
      int? page = 1;
      final seed = _random.nextDouble();
      for (
        var batch = 0;
        page != null && batch < (task.foreground ? 2 : 1) && current();
        batch++
      ) {
        final result = await home.fetchRandomPicks(
          page: page,
          seed: seed,
          format: selectedFormat,
          ratings: ratings,
        );
        if (!current()) return;
        await add(
          result.items,
          !binding.signedIn
              ? SurpriseSource.signedOut
              : cold
              ? SurpriseSource.coldStart
              : SurpriseSource.exploration,
          const {},
        );
        page = result.nextPage;
      }
    }

    Future<void> tasteMix() async {
      final lease = binding.lease;
      final source = mix;
      if (lease == null || source == null || !current()) return;
      final service = library!;
      final state = await service.owned.readState(lease.owner);
      if (!current() ||
          state?.generation != lease.generation ||
          state?.active != true ||
          state?.initialized != true) {
        return;
      }
      final entries = await service.owned.listEntries(lease.owner);
      if (!current()) return;
      final taste = DiscoveryTaste(
        entries.map(DbToApiMapper.ownedEntryFromDb),
        ratings,
      );
      final cluster = _nextTasteCluster ?? _random.nextInt(1 << 20);
      final seeds = taste.seeds(_random, cluster: cluster);
      _nextTasteCluster = cluster + 1;
      _taste = taste;
      if (seeds.isEmpty) return;
      final suggestions = await source.fetchMix(
        seriesIds: seeds,
        filters: SearchFilters(type: [?selectedFormat]),
        contentRating: ratings.toList(),
      );
      await add(suggestions.series, SurpriseSource.tasteMix, const {});
    }

    Future<void> attempt(Future<void> Function() load) async {
      try {
        await load();
      } catch (_) {
        failed = true;
      }
    }

    final preparation = () async {
      if (!binding.signedIn || explorationChance == 1) {
        await attempt(catalogue);
        if (_pool.isEmpty && binding.signedIn && current() && !failed) {
          await attempt(recommendations);
        }
      } else if (explorationChance <= 0) {
        await attempt(recommendations);
        if (_pool.isEmpty && current() && !failed) await attempt(catalogue);
      } else if (background) {
        // Keep speculative reads serial and give an active reveal priority
        // over starting another source request.
        await attempt(tasteMix);
        if ((!_working || task.foreground) && current()) {
          await attempt(recommendations);
        } else {
          allSourcesAttempted = false;
        }
        if ((!_working || task.foreground) && current()) {
          await attempt(catalogue);
        } else {
          allSourcesAttempted = false;
        }
      } else {
        await Future.wait([
          attempt(recommendations),
          attempt(catalogue),
          if (mix != null) attempt(tasteMix),
        ]);
      }
      if (!current()) return _PreparationOutcome.cancelled;
      if (failed) return _PreparationOutcome.failed;
      return allSourcesAttempted
          ? _PreparationOutcome.complete
          : _PreparationOutcome.incomplete;
    }();
    task.settled = preparation.whenComplete(() {
      if (identical(_preparation, task)) _preparation = null;
    });
    _preparation = task;
    if (!background &&
        binding.signedIn &&
        explorationChance > 0 &&
        explorationChance < 1) {
      // Continue bounded preparation after the first usable page.
      final outcome = await Future.any<_PreparationOutcome?>([
        task.settled,
        ready.future.then((_) => null),
      ]);
      if (current() && _pool.isEmpty && outcome == _PreparationOutcome.failed) {
        throw StateError('No verified candidates from the prepared sources');
      }
    } else {
      final outcome = await task.settled;
      if (current() &&
          !background &&
          _pool.isEmpty &&
          outcome == _PreparationOutcome.failed) {
        throw StateError('No verified candidates from the prepared sources');
      }
    }
  }

  Future<void> quickAdd() async {
    final selected = pick;
    final lease = _binding.lease;
    final revision = _revision;
    if (_working ||
        !_current(revision) ||
        selected == null ||
        lease == null ||
        !canAdd ||
        addStatus == SurpriseAddStatus.added ||
        addStatus == SurpriseAddStatus.existing ||
        addStatus == SurpriseAddStatus.uncertain) {
      return;
    }
    _working = true;
    addStatus = SurpriseAddStatus.pending;
    notifyListeners();
    try {
      final result = await library!.createCompleteLibraryEntry(
        LibraryEntryDraft(
          lease: lease,
          seriesId: selected.series.id,
          state: const EntryField.set('plan_to_read'),
        ),
      );
      if (_current(revision)) {
        addStatus = result.outcome == LibrarySaveOutcome.saved
            ? SurpriseAddStatus.added
            : SurpriseAddStatus.uncertain;
        final owner = _binding.owner;
        if (result.outcome == LibrarySaveOutcome.saved && owner != null) {
          home.invalidateRecommendations(owner);
          _rememberFeedback(selected.series, added: true);
        }
      }
    } on ApiException catch (error) {
      if (_current(revision)) {
        addStatus = error.code == 'ENTRY_EXISTS' || error.statusCode == 409
            ? SurpriseAddStatus.existing
            : SurpriseAddStatus.failed;
      }
    } catch (_) {
      if (_current(revision)) addStatus = SurpriseAddStatus.failed;
    } finally {
      _working = false;
      if (!_disposed && _routeActive()) notifyListeners();
    }
  }

  void _watchRevealedPick(Series series) {
    if (!getIt.isRegistered<SeriesService>()) return;
    final service = getIt<SeriesService>();
    _unwatchPick = SeriesFetchMixin.watch(service, series.id, (latest) {
      final revealed = pick;
      if (_disposed ||
          !_routeActive() ||
          revealed == null ||
          revealed.series.id != latest.id) {
        return;
      }
      if (latest.isInactive ||
          !_allowed.contains(latest.contentRating) ||
          (format != null && latest.type != format)) {
        _unwatchPick?.call();
        _unwatchPick = null;
        _revision++;
        _pool.remove(latest.id);
        _preparation = null;
        pick = null;
        status = SurpriseStatus.unavailable;
        addStatus = SurpriseAddStatus.idle;
      } else {
        pick = (
          series: latest,
          source: revealed.source,
          reason: revealed.reason,
          seedTitles: revealed.seedTitles,
        );
      }
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _unwatchPick?.call();
    auth.removeListener(_contextChanged);
    _settings.removeListener(_contextChanged);
    super.dispose();
  }
}
