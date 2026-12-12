import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/widgets/search/ghost_text_editing_controller.dart';
import 'package:mangabaka_app/features/browse/controllers/browse_results.dart';
import 'package:mangabaka_app/features/browse/models/browse_type.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/services/barcode_search.dart';
import 'package:mangabaka_app/features/browse/services/browse_search_gateway.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/publisher/models/publisher.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/staff/models/staff.dart';

/// Drives the Browse screen: the query, the filters, the active result type,
/// and the loading lifecycle.
///
/// Fetching belongs to [BrowseSearchGateway] and the accumulated pages to
/// [BrowseResults]; what stays here is the state binding them together — what
/// is being searched for, whether a request is in flight, and the generation
/// guard that keeps a slow response from an abandoned search out of the
/// current results.
class BrowseController extends ChangeNotifier {
  static final _logger = LoggingService.logger;

  /// Scroll offset past which the back-to-top button appears.

  final BrowseSearchGateway _gateway;
  final BarcodeSearch _barcode;
  final BrowseResults _results = BrowseResults();
  final bool catalogue;
  final _settings = SettingsManager();
  ProfileAuthService? _auth;
  int _session = 0;
  int _authorization = 0;
  String? _excludeId;
  bool _excludeRequested = false;
  Set<String> _allowedRatings = const {};
  bool _active = false;
  bool _needsLoad = true;
  bool _disposed = false;
  int? _nextPage;
  int? get nextPage => _nextPage;
  int get resultsGeneration => _requestGeneration;
  int get catalogueViewGeneration => _catalogueViewGeneration;
  (int, int, String?) get bindingGeneration =>
      (_session, _authorization, _verifiedExclusionId);
  int? _matchingCount;
  int? get matchingCount => _matchingCount;
  bool _countUncertain = false;
  Future<void>? _initialRequest;
  Timer? _debounce;
  static const defaultChart = 'popularity_asc';
  static const relevance = 'relevance_desc';
  String _catalogueChart = defaultChart;
  String _queryChart = relevance;
  bool get hasQuery => _currentSearchQuery.isNotEmpty;
  String get defaultContextChart => hasQuery ? relevance : defaultChart;
  String get chart => hasQuery ? _queryChart : _catalogueChart;
  bool get hasResettableFilters =>
      !_currentFilters.isEmpty || chart != defaultContextChart;

  void clearFilters() {
    if (!hasResettableFilters) return;
    if (hasQuery) {
      _queryChart = relevance;
    } else {
      _catalogueChart = defaultChart;
    }
    updateFilters(SearchFilters());
  }

  bool get excludeRequested => _excludeRequested;
  bool get canExclude => _verifiedExclusionId != null;
  bool get exclusionUnavailable => _excludeRequested && !canExclude;

  final ScrollController scrollController = ScrollController();
  final searchController = GhostTextEditingController();

  BrowseController({
    BrowseSearchGateway? gateway,
    BarcodeSearch? barcodeSearch,
    this.catalogue = false,
  }) : _gateway = gateway ?? BrowseSearchGateway(),
       _barcode = barcodeSearch ?? BarcodeSearch() {
    if (catalogue) {
      if (getIt.isRegistered<ProfileAuthService>()) {
        _auth = getIt<ProfileAuthService>();
      }
      _syncCatalogueBinding();
      _auth?.addListener(_syncCatalogueBinding);
      _settings.addListener(_syncCatalogueBinding);
    } else {
      scrollController.addListener(_onScroll);
    }
  }

  String? get _verifiedExclusionId {
    final auth = _auth;
    if (auth == null || !auth.isLoggedIn || !auth.canReadLibrary) return null;
    final id = auth.libraryLease?.owner.id.replaceAll('-', '');
    return id != null && RegExp(r'^[a-zA-Z0-9]{32}$').hasMatch(id) ? id : null;
  }

  void setCatalogueActive(bool active) {
    if (active == _active) return;
    _active = active;
    if (!active) _debounce?.cancel();
    if (active && _needsLoad) unawaited(searchSeries());
  }

  void setChart(String chart) {
    if (this.chart == chart || (!hasQuery && chart == relevance)) return;
    if (hasQuery) {
      _queryChart = chart;
    } else {
      _catalogueChart = chart;
    }
    _restartCatalogue();
  }

  void _syncCatalogueBinding() {
    final auth = _auth;
    final active = auth?.isLoggedIn == true ? auth : null;
    final session = active?.sessionGeneration ?? -1;
    final authorization = active?.libraryAuthorizationGeneration ?? -1;
    final exclusion = _settings.hideLibrarySeriesInBrowse;
    final excludeId = exclusion ? _verifiedExclusionId : null;
    final allowed = _currentFilters.allowedContent(
      _settings.contentPreferences,
    );
    if (session == _session &&
        authorization == _authorization &&
        exclusion == _excludeRequested &&
        excludeId == _excludeId &&
        setEquals(allowed, _allowedRatings)) {
      return;
    }
    _session = session;
    _authorization = authorization;
    _excludeRequested = exclusion;
    _excludeId = excludeId;
    _allowedRatings = allowed;
    _restartCatalogue();
  }

  void _restartCatalogue({bool debounce = false}) {
    _debounce?.cancel();
    _initialRequest = null;
    _requestGeneration++;
    _catalogueViewGeneration++;
    _needsLoad = true;
    _nextPage = null;
    _matchingCount = null;
    _countUncertain = false;
    _results.clear();
    _error = null;
    _isLoading = _active;
    _isLoadingMore = false;
    notifyListeners();
    if (!_active) return;
    if (debounce) {
      _debounce = Timer(const Duration(milliseconds: 280), searchSeries);
    } else {
      unawaited(searchSeries());
    }
  }

  BrowseType _currentType = BrowseType.series;
  BrowseType get currentType => _currentType;

  List<Series> get seriesResults => _results.series;
  List<Publisher> get publisherResults => _results.publishers;
  List<Staff> get staffResults => _results.staff;

  /// The results for whichever type is active, for callers that do not care
  /// which it is.
  List<dynamic> get searchResults => _results.forType(_currentType);

  int get totalResults => _results.total;
  bool get isTotalCapped => _results.isTotalCapped;

  bool _isLoading = false;
  bool get isLoading => _isLoading;

  bool _isLoadingMore = false;
  bool get isLoadingMore => _isLoadingMore;

  String? _error;
  String? get error => _error;

  String _currentSearchQuery = '';
  String get currentSearchQuery => _currentSearchQuery;

  SearchFilters _currentFilters = SearchFilters();
  SearchFilters get currentFilters => _currentFilters;

  /// Incremented whenever the search context changes (new query, reset, tab
  /// switch). In-flight responses compare their captured generation against
  /// this before touching state, so a slow page from an old search can never
  /// be appended to the results of a newer one.
  int _requestGeneration = 0;
  // A changed query or account needs a fresh viewport. Refreshing the same
  // catalogue only invalidates requests and pagination.
  int _catalogueViewGeneration = 0;

  bool get isSearchMode =>
      _currentSearchQuery.trim().isNotEmpty ||
      !_currentFilters.isEmpty ||
      _isLoading ||
      _error != null ||
      searchResults.isNotEmpty;

  bool get _hasSearchContext =>
      _currentSearchQuery.isNotEmpty || _currentFilters.toMap().isNotEmpty;

  @override
  void dispose() {
    _disposed = true;
    _requestGeneration++;
    _debounce?.cancel();
    if (catalogue) {
      _auth?.removeListener(_syncCatalogueBinding);
      _settings.removeListener(_syncCatalogueBinding);
    }
    scrollController.removeListener(_onScroll);
    scrollController.dispose();
    searchController.dispose();
    super.dispose();
  }

  // ─── Scrolling ───────────────────────────────────────────────────────────

  void _onScroll() {
    // Two attached positions means the list is mid-rebuild between routes;
    // reading `position` would throw.
    if (!scrollController.hasClients ||
        scrollController.positions.length != 1) {
      return;
    }

    final isNearEnd =
        scrollController.position.pixels >=
        scrollController.position.maxScrollExtent -
            AppConstants.scrollThresholdPx;

    if (isNearEnd && _results.hasMore && !_isLoadingMore && _hasSearchContext) {
      _logger.fine('Near end of scroll, loading more search results');
      loadMoreResults();
    }
  }

  void checkScroll() => _onScroll();

  // ─── Search context ──────────────────────────────────────────────────────

  void resetSearchState() {
    _logger.fine('Resetting search state');

    _requestGeneration++;
    _results.clear();
    _error = null;
    _currentSearchQuery = '';
    _isLoading = false;
    _isLoadingMore = false;

    notifyListeners();
  }

  void setType(BrowseType type) {
    if (_currentType == type) return;

    _logger.info('Switching browse type to: $type');

    _currentType = type;
    if (catalogue) {
      _restartCatalogue();
      return;
    }

    // Carry an active search across the tab switch rather than dropping it.
    if (_hasSearchContext) {
      searchSeries();
    } else {
      resetSearchState();
    }
  }

  void updateSearchQuery(String text) {
    if (catalogue) {
      final query = text.trim();
      if (query == _currentSearchQuery) return;
      if (query.isEmpty || !hasQuery) _queryChart = relevance;
      _currentSearchQuery = query;
      _restartCatalogue(debounce: query.isNotEmpty);
      return;
    }
    _currentSearchQuery = text;

    if (text.isEmpty && _currentFilters.toMap().isEmpty) {
      resetSearchState();
    }
  }

  void updateFilters(SearchFilters filters) {
    _logger.info('Search filters updated');

    _currentFilters = catalogue ? filters.copyWithSortBy(null) : filters;
    if (catalogue) {
      _allowedRatings = _currentFilters.allowedContent(
        _settings.contentPreferences,
      );
      _restartCatalogue();
      return;
    }

    // Filters only apply to series; the Publishers and Staff tabs are hidden
    // while any are set, so an active one has to fall back.
    if (!filters.isEmpty &&
        (_currentType == BrowseType.publishers ||
            _currentType == BrowseType.staff)) {
      _currentType = BrowseType.series;
    }

    searchSeries();
  }

  void startTagSearch(List<String> tagIds) {
    _logger.info('Starting tag-based search');

    _startFilteredSearch(SearchFilters(tag: tagIds));
  }

  void startGenreSearch(String genre) {
    _logger.info('Starting genre-based search');

    _startFilteredSearch(SearchFilters(genre: [genre]));
  }

  void startSearchWithFilters(SearchFilters filters) {
    _logger.info('Starting filtered search');

    _startFilteredSearch(filters);
  }

  /// Replaces the whole search context with [filters] and runs it. The text
  /// query is cleared: these entry points come from tapping a chip elsewhere
  /// in the app, where a leftover query would silently narrow the results.
  void _startFilteredSearch(SearchFilters filters) {
    searchController.clear();
    _queryChart = relevance;
    _currentSearchQuery = '';
    _currentType = BrowseType.series;
    if (catalogue) {
      updateFilters(filters);
      return;
    }
    _currentFilters = filters;

    searchSeries();
  }

  // ─── Fetching ────────────────────────────────────────────────────────────

  Future<void> searchSeries() async {
    if (catalogue) {
      await _searchCatalogue();
      return;
    }
    if (_currentSearchQuery.trim().isEmpty && _currentFilters.toMap().isEmpty) {
      _logger.fine('Search query and filters are empty, skipping search');

      resetSearchState();
      return;
    }

    _logger.info('Starting new search for $_currentType');

    _requestGeneration++;
    _isLoading = true;
    _isLoadingMore = false;
    _error = null;
    _results.clear();

    notifyListeners();

    await _fetchPage();
  }

  Future<void> loadMoreResults() async {
    if (catalogue) {
      final page = _nextPage;
      if (page == null || _isLoading || _isLoadingMore || !_active) return;
      _error = null;
      _isLoadingMore = true;
      notifyListeners();
      await _fetchCatalogue(page, _requestGeneration);
      return;
    }
    // _isLoading guards against the initial page still being in flight: an
    // empty list has maxScrollExtent 0, which counts as "near end", so the
    // scroll listener could otherwise fire page 2 concurrently with page 1.
    if (_isLoading || _isLoadingMore || !_results.hasMore) {
      return;
    }

    _logger.info('Loading more search results, page: ${_results.page + 1}');

    _isLoadingMore = true;
    notifyListeners();

    _results.advancePage();

    await _fetchPage();
  }

  Future<void> _searchCatalogue() {
    _debounce?.cancel();
    final request = _initialRequest;
    if (request != null) return request;
    final generation = ++_requestGeneration;
    _needsLoad = false;
    _isLoading = true;
    _isLoadingMore = false;
    _nextPage = null;
    _error = null;
    _countUncertain = false;
    notifyListeners();
    return _initialRequest = Future<void>.microtask(() async {
      if (!_disposed && generation == _requestGeneration) {
        await _fetchCatalogue(1, generation);
      }
      if (generation == _requestGeneration) _initialRequest = null;
    });
  }

  Future<void> _fetchCatalogue(int page, int generation) async {
    try {
      if (_currentType != BrowseType.series) {
        await _fetchPeople(page, generation);
        return;
      }
      if (exclusionUnavailable) return;
      if (_allowedRatings.isEmpty) {
        _matchingCount = 0;
        return;
      }
      final result = await _gateway.fetchCatalogue(
        query: _currentSearchQuery,
        filters: _currentFilters,
        sortBy: chart,
        page: page,
        allowedRatings: _allowedRatings,
        excludeUserId: _excludeId,
      );
      if (_isStale(generation, 'catalogue')) return;
      if (page == 1) _results.clear();
      final seen = _results.series.map((series) => series.id).toSet();
      final items = result.items
          .where((series) => seen.add(series.id))
          .toList();
      _countUncertain |=
          result.count == null || items.length != result.items.length;
      _matchingCount = _countUncertain ? null : result.count;
      _nextPage = result.nextPage;
      _results.addSeries(
        BrowsePage(
          items: items,
          total: _matchingCount ?? 0,
          hasMore: _nextPage != null,
        ),
      );
    } catch (error) {
      if (_isStale(generation, 'catalogue')) return;
      _logger.warning('Catalogue page $page failed (${error.runtimeType})');
      _error = 'catalogue_search_failed';
    } finally {
      if (!_disposed && generation == _requestGeneration) {
        _isLoading = false;
        _isLoadingMore = false;
        notifyListeners();
      }
    }
  }

  Future<void> _fetchPeople(int page, int generation) async {
    final type = _currentType;
    final query = _currentSearchQuery;
    if (query.isEmpty) return;
    if (type == BrowseType.publishers) {
      final result = await _gateway.fetchPublishers(
        query: query,
        page: page,
        filters: SearchFilters(),
        alreadyLoaded: _results.publishers.length,
      );
      if (_isStale(generation, 'publishers')) return;
      if (page == 1) _results.clear();
      _results.addPublishers(result);
      _nextPage = result.hasMore ? page + 1 : null;
    } else if (type == BrowseType.staff) {
      final result = await _gateway.fetchStaff(
        query: query,
        page: page,
        filters: SearchFilters(),
      );
      if (_isStale(generation, 'staff')) return;
      if (page == 1) _results.clear();
      _results.addStaff(result);
      _nextPage = result.hasMore ? page + 1 : null;
    }
  }

  Future<void> _fetchPage() async {
    final generation = _requestGeneration;

    try {
      switch (_currentType) {
        case BrowseType.series:
          final page = await _gateway.fetchSeries(
            query: _currentSearchQuery,
            page: _results.page,
            filters: _currentFilters,
            alreadyLoaded: _results.loadedCount(BrowseType.series),
          );

          if (_isStale(generation, 'series')) return;

          _results.addSeries(page);

        case BrowseType.publishers:
          final page = await _gateway.fetchPublishers(
            query: _currentSearchQuery,
            page: _results.page,
            filters: _currentFilters,
            alreadyLoaded: _results.loadedCount(BrowseType.publishers),
          );

          if (_isStale(generation, 'publisher')) return;

          _results.addPublishers(page);

        case BrowseType.staff:
          final page = await _gateway.fetchStaff(
            query: _currentSearchQuery,
            page: _results.page,
            filters: _currentFilters,
          );

          if (_isStale(generation, 'staff')) return;

          _results.addStaff(page);

        default:
          // A type with no backing endpoint yet: settle into an empty,
          // non-loading state rather than spinning forever.
          _results.markExhausted();
      }

      _finishPage();
    } catch (e) {
      if (generation != _requestGeneration) {
        return;
      }

      _logger.severe(
        'Failed to fetch search results for '
        '$_currentType at page ${_results.page} '
        '(${e.runtimeType})',
      );

      _isLoading = false;
      _isLoadingMore = false;

      // This remains available to the UI but is not persisted to app logs.
      _error = e.toString();

      notifyListeners();
    }
  }

  bool _isStale(int generation, String label) {
    if (generation == _requestGeneration) {
      return false;
    }

    _logger.fine('Discarding stale $label results for superseded search');

    return true;
  }

  void _finishPage() {
    _isLoading = false;
    _isLoadingMore = false;

    notifyListeners();

    // A short page may not fill the viewport, leaving nothing to scroll and so
    // no way to ask for the next one; re-check once it has been laid out.
    if (!_results.hasMore) return;

    WidgetsBinding.instance.addPostFrameCallback((_) => checkScroll());
  }

  // ─── Barcode ─────────────────────────────────────────────────────────────

  static double generateRandomSeed() => Random().nextDouble();

  Future<({Series? series, String? error, String title})>
  resolveCatalogueBarcode(String isbn) async {
    final generation = _requestGeneration;
    bool current() => !_disposed && _active && generation == _requestGeneration;
    Series? match;
    var title = '';
    try {
      final failure = await _barcode.run(
        isbn,
        search: (query) async {
          if (!current() || _allowedRatings.isEmpty) return false;
          title = query;
          final result = await _gateway.fetchCatalogue(
            query: query,
            filters: _currentFilters,
            sortBy: 'relevance_desc',
            page: 1,
            allowedRatings: _allowedRatings,
            excludeUserId: _excludeId,
          );
          if (!current()) return false;
          match = result.items.firstOrNull;
          return match != null;
        },
      );
      return current()
          ? (series: match, error: failure?.messageKey, title: title)
          : (series: null, error: null, title: '');
    } catch (error) {
      _logger.warning('Catalogue barcode search failed (${error.runtimeType})');
      return (
        series: null,
        error: current() ? 'catalogue_search_failed' : null,
        title: title,
      );
    }
  }

  /// Looks a scanned ISBN up and searches for the title it resolves to.
  ///
  /// Returns null on success, or a localisation key naming what went wrong —
  /// the caller shows it, since only the UI knows how.
  Future<String?> handleBarcodeScan(String isbn) async {
    if (isbn.isEmpty) return null;

    _isLoading = true;
    _error = null;

    notifyListeners();

    final failure = await _barcode.run(isbn, search: _searchFor);

    if (failure == null) {
      return null;
    }

    // A search that ran and found nothing has already settled the flags; a
    // lookup that never got that far has not.
    if (_isLoading) {
      _isLoading = false;
      notifyListeners();
    }

    return failure.messageKey;
  }

  /// Runs [title] as a search, returning whether it matched anything.
  Future<bool> _searchFor(String title) async {
    searchController.text = title;
    if (catalogue) {
      _currentType = BrowseType.series;
      updateSearchQuery(title);
      final search = searchSeries();
      final generation = _requestGeneration;
      await search;
      return generation == _requestGeneration && _results.series.isNotEmpty;
    }
    _currentSearchQuery = title;

    await searchSeries();

    return _results.series.isNotEmpty;
  }
}
