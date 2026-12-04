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

enum SurpriseSource { personalized, signedOut, coldStart }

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
      var source = binding.signedIn
          ? SurpriseSource.personalized
          : SurpriseSource.signedOut;
      int? page = 1;
      var probes = 0;
      late final seed = _random.nextDouble();
      final seenCandidates = <String>{};
      for (
        var batch = 0;
        page != null && batch < (source == SurpriseSource.personalized ? 2 : 3);
        batch++
      ) {
        if (!current()) return;
        var reasons = const <String, RecommendationReason>{};
        List<Series>? candidates;
        if (source == SurpriseSource.personalized) {
          final response = await home.fetchRecommendations(
            query: '',
            filters: SearchFilters(
              type: [?selectedFormat],
              contentRating: allowed.toList(),
            ),
            page: page,
            limit: 16,
            includeReasons: true,
            excludeIds: excluded.map(int.tryParse).whereType<int>().toList(),
            isCurrent: current,
          );
          if (!current()) return;
          if (response == null) throw StateError('Missing recommendation page');
          if (response.incomplete) {
            throw StateError('Incomplete recommendation page');
          }
          if (response.coldStart) {
            source = SurpriseSource.coldStart;
          } else {
            candidates = response.items;
            reasons = response.reasons;
            page = response.nextPage;
          }
        }
        if (source != SurpriseSource.personalized) {
          final response = await home.fetchRandomPicks(
            page: page!,
            seed: seed,
            format: selectedFormat,
            ratings: allowed,
          );
          candidates = response.items;
          page = response.nextPage;
        }
        if (!current()) return;
        if (candidates == null) throw StateError('Missing discovery page');
        final eligible = [
          for (final series in candidates)
            if (series.state == 'active' &&
                series.mergedWith == null &&
                allowed.contains(series.contentRating) &&
                (selectedFormat == null || series.type == selectedFormat) &&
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
          final series = source == SurpriseSource.personalized
              ? _takeRanked(eligible)
              : eligible.removeAt(_random.nextInt(eligible.length));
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

  // Give earlier eligible server ranks up to twice the weight of later ones.
  // A failed ownership probe removes that candidate before the next draw.
  Series _takeRanked(List<Series> candidates) {
    final count = candidates.length;
    final total = count * (3 * count + 1) ~/ 2;
    var ticket = _random.nextInt(total);
    var index = 0;
    while (ticket >= 2 * count - index) {
      ticket -= 2 * count - index;
      index++;
    }
    return candidates.removeAt(index);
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
