import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/browse/models/mix_result.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/services/mix_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/autocomplete_series_result.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

class MixController extends ChangeNotifier {
  MixController() {
    _binding = _accountBinding;
    _ratings = _allowedRatings;
    _seedRatings = _allowedSeedRatings;
    _auth.addListener(_contextChanged);
    _settings.addListener(_contextChanged);
  }

  final _mixService = getIt<MixService>();
  final _auth = getIt<ProfileAuthService>();
  final _settings = SettingsManager();
  final _seeds = <Series>[];
  final _ranked = <String, Series>{};
  final _ranking = <String, MixRanking>{};
  late Object? _binding;
  late Set<String> _ratings;
  late Set<String> _seedRatings;
  bool _disposed = false;
  int _generation = 0;
  int get resultGeneration => _generation;
  int _accountRevision = 0;
  int get accountRevision => _accountRevision;
  bool get isDisposed => _disposed;
  int _suggestionsGeneration = 0;
  Timer? _restartTimer;
  int? _nextPage;
  int? get nextPage => _nextPage;
  int? total;
  bool _loading = false;
  bool get loadingPage => _loading;
  bool get isLoading =>
      _loading && (sort != MixSort.bestMatch || _ranked.isEmpty);
  bool get assembling => sort != MixSort.bestMatch && _nextPage != null;
  bool isSuggestionsLoading = false;
  String? error;
  MixPopularity popularity = MixPopularity.balanced;
  MixSort sort = MixSort.bestMatch;
  SearchFilters filters = SearchFilters();
  bool blendUser = false;
  bool excludeLibrary = false;
  List<MixDnaTag> dna = const [];
  List<AutocompleteSeriesResult> seedSuggestions = const [];

  List<Series> get seeds => List.unmodifiable(_seeds);
  bool get hasSeeds => _seeds.isNotEmpty;
  bool get hasFilters => !filters.isEmpty || sort != MixSort.bestMatch;
  bool get atSeedLimit => _seeds.length >= MixService.maxSeeds;
  bool get canBindLibrary => _verifiedOwner != null;
  bool get bindingUnavailable =>
      (blendUser || excludeLibrary) && !canBindLibrary;

  Object? get _accountBinding => !_auth.isLoggedIn
      ? null
      : (
          _auth.sessionGeneration,
          _auth.libraryAuthorizationGeneration,
          _auth.libraryLease,
          _auth.cachedProfile?.id,
          _auth.canReadLibrary,
        );

  String? get _verifiedOwner {
    if (!_auth.isLoggedIn || !_auth.canReadLibrary) return null;
    final owner = _auth.libraryLease?.owner.id;
    if (owner == null || owner != _auth.cachedProfile?.id) {
      return null;
    }
    final id = owner.replaceAll('-', '');
    return RegExp(r'^[a-zA-Z0-9]{32}$').hasMatch(id) ? id : null;
  }

  Set<String> get _allowedSeedRatings =>
      ContentRatingFilter.allowed(_settings.contentPreferences);

  Set<String> get _allowedRatings =>
      filters.allowedContent(_settings.contentPreferences);

  List<Series> get results {
    if (assembling) return const [];
    final visible = _ranked.values.toList();
    if (sort == MixSort.bestMatch) return visible;
    num? metric(Series series) {
      if (sort == MixSort.mostPopular || sort == MixSort.leastPopular) {
        return _ranking[series.id]?.popularityRank;
      }
      final value = double.tryParse(series.rating);
      return value != null && value.isFinite && value > 0 ? value : null;
    }

    final descending =
        sort == MixSort.leastPopular || sort == MixSort.highestRated;
    final indexed = visible.indexed.toList()
      ..sort((a, b) {
        final left = metric(a.$2);
        final right = metric(b.$2);
        if (left == null) return right == null ? a.$1.compareTo(b.$1) : 1;
        if (right == null) return -1;
        final comparison = descending
            ? right.compareTo(left)
            : left.compareTo(right);
        return comparison == 0 ? a.$1.compareTo(b.$1) : comparison;
      });
    return [for (final (_, series) in indexed) series];
  }

  bool isSeed(int seriesId) =>
      _seeds.any((series) => int.tryParse(series.id) == seriesId);

  void addSeed(Series series) {
    final id = int.tryParse(series.id);
    if (id == null ||
        id <= 0 ||
        id > 2147483647 ||
        atSeedLimit ||
        isSeed(id) ||
        series.mergedWith != null ||
        (series.state.isNotEmpty && series.state != 'active') ||
        !_seedRatings.contains(series.contentRating)) {
      return;
    }
    _seeds.add(series);
    _restart();
    unawaited(_fetchSeedSuggestions());
  }

  void removeSeed(Series series) {
    _seeds.removeWhere((seed) => seed.id == series.id);
    _restart();
    unawaited(_fetchSeedSuggestions());
  }

  void clearSeeds() {
    _seeds.clear();
    _restart();
    unawaited(_fetchSeedSuggestions());
  }

  void setPopularity(MixPopularity value) {
    if (popularity == value) return;
    popularity = value;
    _restart(coalesce: true);
  }

  void setBlendUser(bool value) {
    if (blendUser == value) return;
    blendUser = value;
    _restart(coalesce: true);
  }

  void setExcludeLibrary(bool value) {
    if (excludeLibrary == value) return;
    excludeLibrary = value;
    _restart(coalesce: true);
  }

  void setSort(MixSort value) {
    if (sort == value) return;
    sort = value;
    if (sort != MixSort.bestMatch && !_loading && error == null) {
      unawaited(loadMore());
    }
    notifyListeners();
  }

  void setFilters(SearchFilters value) {
    final previous = MixService.filterParams(filters);
    filters = value;
    final ratings = _allowedRatings;
    final next = MixService.filterParams(value);
    final changed =
        previous.length != next.length ||
        next.entries.any((entry) {
          final prior = previous[entry.key];
          return entry.value is List && prior is List
              ? !setEquals(entry.value.toSet(), prior.toSet())
              : entry.value != prior;
        });
    if (changed || !setEquals(_ratings, ratings)) {
      _ratings = ratings;
      _restart(coalesce: true);
    } else {
      notifyListeners();
    }
  }

  void clearFilters() {
    sort = MixSort.bestMatch;
    setFilters(SearchFilters());
  }

  void _contextChanged() {
    final binding = _accountBinding;
    final ratings = _allowedRatings;
    final seedRatings = _allowedSeedRatings;
    if (binding == _binding &&
        setEquals(ratings, _ratings) &&
        setEquals(seedRatings, _seedRatings)) {
      // Blur-only changes should not discard the current mix.
      return;
    }
    if (binding != _binding) _accountRevision++;
    _binding = binding;
    _ratings = ratings;
    _seedRatings = seedRatings;
    _seeds.removeWhere((seed) => !seedRatings.contains(seed.contentRating));
    _restart(coalesce: true);
    unawaited(_fetchSeedSuggestions());
  }

  void _restart({bool coalesce = false}) {
    _restartTimer?.cancel();
    _restartTimer = null;
    _generation++;
    _ranked.clear();
    _ranking.clear();
    dna = const [];
    total = null;
    error = null;
    _loading = false;
    _nextPage = hasSeeds && !bindingUnavailable && _ratings.isNotEmpty
        ? 1
        : null;
    if (_nextPage != null) {
      if (coalesce) {
        _loading = true;
        _restartTimer = Timer(const Duration(milliseconds: 180), () {
          _restartTimer = null;
          _loading = false;
          unawaited(loadMore());
        });
      } else {
        unawaited(loadMore());
      }
    }
    notifyListeners();
  }

  Future<void> loadMore() async {
    if (_disposed || _loading || _nextPage == null || bindingUnavailable) {
      return;
    }
    final generation = _generation;
    final owner = _verifiedOwner;
    final ids = _seeds.map((seed) => int.parse(seed.id)).toList();
    _loading = true;
    error = null;
    notifyListeners();
    try {
      do {
        final page = _nextPage!;
        final result = await _mixService.fetchMix(
          seriesIds: ids,
          page: page,
          popularity: popularity,
          filters: filters,
          contentRating: _ratings.toList(),
          notContentRating: ContentRatingFilter.excluded(_ratings),
          blendUserId: blendUser ? owner : null,
          excludeUserLibrary: excludeLibrary ? owner : null,
        );
        if (_disposed || generation != _generation) return;
        if (page == 1) {
          dna = result.dna;
          total = result.total;
        }
        for (final series in result.series) {
          final id = int.tryParse(series.id);
          if (id == null ||
              id <= 0 ||
              _seeds.any((seed) => int.parse(seed.id) == id) ||
              series.mergedWith != null ||
              (series.state.isNotEmpty && series.state != 'active') ||
              !_ratings.contains(series.contentRating)) {
            continue;
          }
          _ranked.putIfAbsent('$id', () => series);
          final rank = result.ranking[series.id];
          if (rank != null) _ranking.putIfAbsent(series.id, () => rank);
        }
        _nextPage = result.nextPage;
      } while (_nextPage != null &&
          (sort != MixSort.bestMatch || _ranked.isEmpty));
    } catch (_) {
      if (!_disposed && generation == _generation) error = 'mix_failed';
    } finally {
      if (!_disposed && generation == _generation) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> refresh() async {
    _restartTimer?.cancel();
    _restartTimer = null;
    _generation++;
    _ranked.clear();
    _ranking.clear();
    dna = const [];
    total = null;
    error = null;
    _loading = false;
    _nextPage = hasSeeds && !bindingUnavailable && _ratings.isNotEmpty
        ? 1
        : null;
    await loadMore();
    if (!_disposed) notifyListeners();
  }

  Future<void> _fetchSeedSuggestions() async {
    final generation = ++_suggestionsGeneration;
    seedSuggestions = const [];
    isSuggestionsLoading = _seeds.length >= 2;
    notifyListeners();
    if (!isSuggestionsLoading) return;
    try {
      final response = await _mixService.fetchSeedSuggestions(
        _seeds.map((seed) => int.parse(seed.id)).toList(),
      );
      if (_disposed || generation != _suggestionsGeneration) return;
      final allowed = _seedRatings;
      seedSuggestions = response
          .where(
            (seed) => !isSeed(seed.id) && allowed.contains(seed.contentRating),
          )
          .toList();
    } catch (_) {
      // Suggestions are optional. Catalogue search remains available.
    } finally {
      if (!_disposed && generation == _suggestionsGeneration) {
        isSuggestionsLoading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _restartTimer?.cancel();
    _auth.removeListener(_contextChanged);
    _settings.removeListener(_contextChanged);
    super.dispose();
  }
}
