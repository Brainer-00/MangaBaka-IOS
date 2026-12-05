import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mangabaka_app/core/database/database.dart'
    show LibraryCacheLease;
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/home/models/recommendation_reason.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum SurpriseSource { personalized, exploration, signedOut, coldStart }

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
  final _guestDismissals = <String>[];
  int? _guestSession;

  void _bindGuest(int session) {
    if (_guestSession == session) return;
    _guestSession = session;
    _guestDismissals.clear();
  }

  static String _key(String account) => 'surprise.dismissed.$account';
  static String _recentKey(String? account) => account == null
      ? 'surprise.recent.guest'
      : 'surprise.recent.account.$account';

  Future<Set<String>> exclusions(
    SharedPreferences prefs,
    String? account, {
    required bool anyFormat,
  }) async {
    final recent = prefs.getStringList(_recentKey(account)) ?? const [];
    final dismissed = account == null
        ? _guestDismissals
        : prefs.getStringList(_key(account)) ?? const [];
    return {
      for (final (index, row) in recent.take(_anyCooldown).indexed)
        if (row.split(':') case [final id, final cooldown]
            when index <
                (anyFormat
                    ? _anyCooldown
                    : int.tryParse(cooldown) ?? _anyCooldown))
          id,
      ...dismissed.take(dismissalLimit),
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

  Future<void> dismiss(
    String? account,
    String id,
    bool Function() current,
  ) async {
    if (account == null) {
      if (current()) _remember(_guestDismissals, id, dismissalLimit);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!current()) return;
    final key = _key(account);
    final updated = prefs.getStringList(key) ?? [];
    _remember(updated, id, dismissalLimit);
    if (!await prefs.setStringList(key, updated)) {
      throw StateError('Unable to store dismissed pick');
    }
  }

  static const _feedbackLimit = 40;
  static String _feedbackKey(String account) => 'surprise.feedback.$account';

  static Set<String> _traits(Series series) => {
    for (final genre in series.genres.take(8))
      if (genre.trim().isNotEmpty) 'genre:${genre.trim().toLowerCase()}',
    for (final tag in series.tags.take(8))
      if (tag.trim().isNotEmpty) 'tag:${tag.trim().toLowerCase()}',
  };

  Future<void> recordFeedback(
    String account,
    Series series, {
    required bool added,
    required bool Function() current,
  }) async {
    final traits = _traits(series);
    if (traits.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    if (!current()) return;
    final key = _feedbackKey(account);
    final rows = prefs.getStringList(key) ?? [];
    final kind = added ? '+' : '-';
    final prefix = '${series.id}|';
    rows.removeWhere((row) => row.startsWith(prefix));
    // Bound by title. A single action applies a small selection weight and a
    // fresh action for the same title replaces its previous contribution.
    rows.insert(0, '$prefix$kind|${traits.map(Uri.encodeComponent).join('|')}');
    await prefs.setStringList(key, rows.take(_feedbackLimit).toList());
  }

  Map<String, int> _feedback(SharedPreferences prefs, String? account) {
    if (account == null) return const {};
    final rows = prefs.getStringList(_feedbackKey(account)) ?? [];
    final signals = <String, int>{};
    for (final row in rows.take(_feedbackLimit)) {
      final fields = row.split('|');
      if (fields.length < 3 || !const {'+', '-'}.contains(fields[1])) continue;
      final sign = fields[1] == '+' ? 1 : -1;
      for (final trait in fields.skip(2).toSet()) {
        signals.update(trait, (count) => count + sign, ifAbsent: () => sign);
      }
    }
    return signals;
  }

  int _weightAdjustment(Series series, Map<String, int> signals) {
    final values = _traits(series)
        .map((trait) => signals[Uri.encodeComponent(trait)] ?? 0)
        .where((value) => value != 0)
        .toList();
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

class SurprisePickController extends ChangeNotifier {
  SurprisePickController({
    required this.home,
    required this.auth,
    required this.library,
    required this.history,
    Random? random,
    this.explorationChance = .25,
    bool Function()? routeActive,
  }) : _random = random ?? Random(),
       _routeActive = routeActive ?? _alwaysActive {
    _binding = _activeBinding;
    _allowed = _content;
    if (!_binding.signedIn) history._bindGuest(_binding.session);
    auth.addListener(_contextChanged);
    _settings.addListener(_contextChanged);
  }

  final HomeService home;
  final ProfileAuthService auth;
  final LibraryService? library;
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

  SurprisePick? pick;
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
    _binding = active;
    if (!active.signedIn) history._bindGuest(active.session);
    _allowed = content;
    _invalidate();
  }

  void _invalidate() {
    _revision++;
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

  Future<void> roll({bool dismiss = false}) async {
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
        try {
          await history.dismiss(account, currentPick.series.id, current);
          if (current()) dismissalSaved = true;
          if (account != null) {
            await _saveLocalFeedback(
              account,
              currentPick.series,
              added: false,
              current: current,
            );
          }
        } catch (_) {
          if (current()) {
            pick = currentPick;
            dismissalFailed = true;
            status = SurpriseStatus.ready;
          }
          return;
        }
      }
      final prefs = await SharedPreferences.getInstance();
      final excluded = await history.exclusions(
        prefs,
        account,
        anyFormat: selectedFormat == null,
      );
      if (!current()) return;
      if (allowed.isEmpty) {
        status = SurpriseStatus.exhausted;
        return;
      }
      final explorationFirst =
          binding.signedIn &&
          explorationChance > 0 &&
          _random.nextDouble() < explorationChance;
      final sources = [
        if (!binding.signedIn)
          SurpriseSource.signedOut
        else ...[
          if (explorationFirst) SurpriseSource.exploration,
          SurpriseSource.personalized,
          if (!explorationFirst) SurpriseSource.exploration,
        ],
      ];
      final signals = history._feedback(prefs, account);
      var probes = 0;
      late final seed = _random.nextDouble();
      final seenCandidates = <String>{};
      var cold = false;
      for (var source in sources) {
        if (cold && source == SurpriseSource.exploration) {
          source = SurpriseSource.coldStart;
        }
        final reasons = <String, RecommendationReason>{};
        final candidates = <Series>[];
        if (source == SurpriseSource.personalized) {
          int? page = 1;
          const recommendationPages = 2;
          for (
            var batch = 0;
            page != null && batch < recommendationPages;
            batch++
          ) {
            final response = await home.fetchRecommendations(
              query: '',
              filters: SearchFilters(
                type: [?selectedFormat],
                contentRating: allowed.toList(),
              ),
              page: page,
              limit: 24,
              includeReasons: true,
              excludeIds: excluded.map(int.tryParse).whereType<int>().toList(),
              isCurrent: current,
            );
            if (!current()) return;
            if (response == null || response.incomplete) {
              throw StateError('Incomplete recommendation page');
            }
            if (response.coldStart) {
              cold = true;
              break;
            }
            candidates.addAll(response.items);
            reasons.addAll(response.reasons);
            page = response.nextPage;
          }
        } else {
          int? page = 1;
          const cataloguePages = 2;
          for (var batch = 0; page != null && batch < cataloguePages; batch++) {
            final response = await home.fetchRandomPicks(
              page: page,
              seed: seed,
              format: selectedFormat,
              ratings: allowed,
            );
            if (!current()) return;
            candidates.addAll(response.items);
            page = response.nextPage;
          }
        }
        if (!current()) return;
        final eligible = [
          for (final series in candidates)
            if (series.state == 'active' &&
                series.mergedWith == null &&
                allowed.contains(series.contentRating) &&
                (selectedFormat == null || series.type == selectedFormat) &&
                _isCanonical(series.id) &&
                !excluded.contains(series.id) &&
                seenCandidates.add(series.id))
              series,
        ];
        final lease = binding.lease;
        var owned = const <String>{};
        if (lease != null && eligible.isNotEmpty) {
          try {
            owned = await library!.existingSeriesIds(
              lease,
              eligible.map((series) => series.id),
            );
          } on AuthException catch (error) {
            if (error.code != 'LIBRARY_CACHE_REQUIRED') rethrow;
          }
        }
        eligible.removeWhere((series) => owned.contains(series.id));
        while (eligible.isNotEmpty) {
          if (!current()) return;
          final series = _takeWeighted(
            eligible,
            personalized: source == SurpriseSource.personalized,
            signals: signals,
          );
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
          final reason = reasons[series.id];
          final seeds = reason == null || reason.seedIds.isEmpty
              ? const <Series>[]
              : await home.resolveRecommendationSeeds(
                  reason.seedIds,
                  isCurrent: current,
                );
          if (!current()) return;
          final recorded = await history.recordReveal(
            prefs,
            account,
            series.id,
            anyFormat: selectedFormat == null,
            current: current,
            reveal: () {
              dismissalSaved = false;
              pick = (
                series: series,
                source: source,
                reason: reason,
                seedTitles: seeds.map((seed) => seed.title).toList(),
              );
              status = SurpriseStatus.ready;
            },
          );
          if (!recorded && current()) {
            status = SurpriseStatus.historyUnavailable;
          }
          return;
        }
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
  }) {
    final count = candidates.length;
    if (!personalized && signals.isEmpty) {
      return candidates.removeAt(_random.nextInt(count));
    }
    final weights = [
      for (final (index, series) in candidates.indexed)
        (personalized ? 2 * count - index : 1) *
            (100 + history._weightAdjustment(series, signals)),
    ];
    // Preserve the simpler rank tickets where there is no local signal.
    final scale = signals.isEmpty ? 100 : 1;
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

  Future<void> _saveLocalFeedback(
    String account,
    Series series, {
    required bool added,
    required bool Function() current,
  }) async {
    try {
      await history.recordFeedback(
        account,
        series,
        added: added,
        current: current,
      );
    } catch (_) {
      // Local weighting is optional. The dismissal or authoritative add has
      // already settled and retains its own outcome.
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
        addStatus = result.outcome == LibrarySaveOutcome.uncertain
            ? SurpriseAddStatus.uncertain
            : SurpriseAddStatus.added;
        final owner = _binding.owner;
        if (result.outcome == LibrarySaveOutcome.saved && owner != null) {
          home.invalidateRecommendations(owner);
          await _saveLocalFeedback(
            lease.owner.id,
            selected.series,
            added: true,
            current: () => _current(revision),
          );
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

  @override
  void dispose() {
    _disposed = true;
    auth.removeListener(_contextChanged);
    _settings.removeListener(_contextChanged);
    super.dispose();
  }
}
