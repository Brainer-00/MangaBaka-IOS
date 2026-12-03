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

enum SurpriseStatus { idle, pending, ready, unavailable, exhausted, failed }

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

/// Owned by Home for the life of its route. Auth changes clear the ephemeral
/// history. Only explicitly dismissed authenticated picks persist.
class SurpriseHistory {
  static const recentLimit = 20;
  static const dismissalLimit = 80;
  final _recent = <String>[];
  final _guestDismissals = <String>[];
  _Binding? _binding;

  void _bind(_Binding binding) {
    if (_binding == binding) return;
    _binding = binding;
    _recent.clear();
    _guestDismissals.clear();
  }

  static String _key(String account) => 'surprise.dismissed.$account';

  Future<Set<String>> exclusions(String? account) async {
    final recent = [..._recent];
    final dismissed = account == null
        ? [..._guestDismissals]
        : (await SharedPreferences.getInstance()).getStringList(
                _key(account),
              ) ??
              [];
    return {...recent, ...dismissed.take(dismissalLimit)};
  }

  void picked(String id) => _remember(_recent, id, recentLimit);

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
    history._bind(_binding);
    _allowed = _content;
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

  Set<String> get _content =>
      ContentRatingFilter.allowed(_settings.contentPreferences);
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
    _allowed = content;
    history._bind(active);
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
      final excluded = await history.exclusions(account);
      if (!current()) return;
      if (_allowed.isEmpty) {
        status = SurpriseStatus.exhausted;
        return;
      }
      var source = binding.signedIn
          ? SurpriseSource.personalized
          : SurpriseSource.signedOut;
      int? page = 1;
      var probes = 0;
      final seenCandidates = <String>{};
      for (var batch = 0; batch < 2 && page != null; batch++) {
        if (!current()) return;
        var reasons = const <String, RecommendationReason>{};
        List<Series>? candidates;
        if (source == SurpriseSource.personalized) {
          final response = await home.fetchRecommendations(
            query: '',
            filters: SearchFilters(),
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
          candidates = await home.fetchHiddenGems();
          page = null;
        }
        if (!current()) return;
        if (candidates == null) throw StateError('Missing discovery page');
        final eligible = [
          for (final series in candidates)
            if (_allowed.contains(series.contentRating) &&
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
          history.picked(series.id);
          dismissalSaved = false;
          pick = (
            series: series,
            source: source,
            reason: reason,
            seedTitles: seeds.map((seed) => seed.title).toList(),
          );
          status = SurpriseStatus.ready;
          return;
        }
      }
      if (current()) {
        status = page == null
            ? SurpriseStatus.exhausted
            : SurpriseStatus.unavailable;
      }
    } catch (_) {
      if (current()) status = SurpriseStatus.failed;
    } finally {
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
