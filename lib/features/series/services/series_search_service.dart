import 'package:http/http.dart' as http;
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/network/api_client.dart';
import 'package:mangabaka_app/core/network/api_envelope.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/metadata_service.dart';
import 'package:mangabaka_app/features/series/services/series_search_filter.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';

/// Reads `/series/search` and exposes the genre/tag vocabularies the search
/// filters are built from.
///
/// Request plumbing lives in [ApiClient]; the client-side result filtering
/// that the backend cannot express lives in [SeriesSearchFilter].
class SeriesSearchService {
  static const _legacyFields = {
    'genre',
    'genre_not',
    'year_lower',
    'year_upper',
    'with_content_excluded_count',
  };

  bool _usesLegacy(Map<String, dynamic> params) =>
      params['sort_by'] == 'name_asc' ||
      params['sort_by'] == 'name_desc' ||
      params.entries.any(
        (entry) =>
            _legacyFields.contains(entry.key) &&
            entry.value != null &&
            (entry.value is! Iterable || (entry.value as Iterable).isNotEmpty),
      );

  Uri _searchUri(Map<String, dynamic> params, bool legacy) => ApiClient.uri(
    '${legacy ? AppConstants.baseApiUrl : AppConstants.baseApiUrlV2}/series/search',
    params,
  );

  Future<List<Series>> _currentTitles(List<Series> rows, bool legacy) async {
    if (!legacy) return rows;
    final ids = rows
        .map((item) => int.tryParse(item.id))
        .whereType<int>()
        .where((id) => id > 0 && id <= 2147483647)
        .toSet()
        .take(50)
        .toList();
    if (ids.isEmpty) return rows;
    final Map<String, Series> revisions;
    try {
      revisions = await _api.getJson(
        ApiClient.uri('${AppConstants.baseApiUrlV2}/series/batch', {'id': ids}),
        operation: 'resolve compatibility page metadata',
        parse: (json) => {
          for (final row in parseDataList(json, Series.fromSimilarJson))
            if (ids.contains(int.tryParse(row.id))) row.id: row,
        },
      );
    } catch (error) {
      _logger.fine('Compatibility metadata unavailable (${error.runtimeType})');
      return rows;
    }
    return [
      for (final row in rows)
        if (revisions[row.id] case final revision?)
          row.reconcile(revision)
        else
          row,
    ];
  }

  List<Series> _distinctAllowed(List<Series> rows, SeriesSearchFilter filter) {
    final seen = <String>{};
    final allowed = ContentRatingFilter.allowed(
      SettingsManager().contentPreferences,
    );
    return [
      for (final item in rows)
        if (item.id.isNotEmpty &&
            !item.isInactive &&
            (item.contentRating.isEmpty ||
                allowed.contains(item.contentRating)) &&
            filter.allows(item) &&
            seen.add(item.id))
          item,
    ];
  }

  List<Series> _reconciled(List<Series> rows) {
    for (final series in rows) {
      _seriesService.precacheSeries(series, lean: true);
    }
    return [
      for (final series in rows)
        SeriesFetchMixin.cachedFor(_seriesService, series.id) ?? series,
    ];
  }

  final _logger = LoggingService.logger;
  final _metadataService = getIt<MetadataService>();
  final _seriesService = getIt<SeriesService>();
  final ApiClient _api;

  SeriesSearchService({http.Client? client, ApiClient? api})
    : _api = api ?? ApiClient(healthContext: 'series-search', client: client);

  Future<List<Map<String, dynamic>>> getGenres() async {
    if (!_metadataService.isInitialized) {
      await _metadataService.fetchGenres();
    }
    return _metadataService.genres;
  }

  Future<List<Map<String, dynamic>>> getTags() async {
    if (!_metadataService.isInitialized) {
      await _metadataService.fetchTags();
    }
    return _metadataService.tags;
  }

  Future<({List<Series> items, int? count, int? nextPage})> searchCatalogue({
    required String query,
    required SearchFilters filters,
    required String sortBy,
    required int page,
    required Set<String> allowedRatings,
    String? excludeUserId,
  }) async {
    if (allowedRatings.isEmpty) {
      return (items: <Series>[], count: 0, nextPage: null);
    }
    const limit = AppConstants.defaultPageLimit;
    const maxPage = 12000 ~/ limit;
    if (page < 1 || page > maxPage) throw ArgumentError.value(page, 'page');

    final params = filters.copyWithSortBy(sortBy).toMap();
    final legacy = _usesLegacy(params);
    final uri = _searchUri({
      ...params,
      if (query.isNotEmpty) 'q': query,
      'content_rating': allowedRatings,
      'exclude_user_library': ?excludeUserId,
      'page': page,
      'limit': limit,
    }, legacy);
    final filter = SeriesSearchFilter(
      contentPreferences: allowedRatings.toList(growable: false),
      ratingLower: (params['rating_lower'] as num?)?.toDouble(),
      ratingUpper: (params['rating_upper'] as num?)?.toDouble(),
      sortBy: sortBy,
    );
    final result = await _api.getJson(
      uri,
      operation: 'search catalogue',
      parse: (json) {
        final pagination = json['pagination'];
        final rows = json['data'];
        if (pagination is! Map ||
            pagination['page'] != page ||
            pagination['limit'] != limit ||
            !pagination.containsKey('next') ||
            rows is! List ||
            rows.length > limit) {
          throw const FormatException('Invalid catalogue page');
        }
        final next = pagination['next'];
        int? nextPage;
        if (next != null && page < maxPage) {
          final link = next is String ? uri.resolve(next) : null;
          if (link == null ||
              link.origin != uri.origin ||
              link.path != uri.path ||
              link.userInfo.isNotEmpty ||
              link.hasFragment ||
              link.queryParameters['page'] != '${page + 1}') {
            throw const FormatException('Invalid catalogue continuation');
          }
          nextPage = page + 1;
        }
        final items = <Series>[];
        final observations = <Series>[];
        for (final row in dataList(json)) {
          final item = Series.fromSimilarJson(row);
          if (row['state'] != 'active' ||
              !allowedRatings.contains(row['content_rating'])) {
            if (item.id.isNotEmpty &&
                (item.isInactive ||
                    ContentRatingFilter.all.contains(item.contentRating))) {
              observations.add(item);
            }
            continue;
          }
          if (sortBy.startsWith('popularity_') &&
              ((row['popularity'] as Map?)?['global'] as Map?)?['current']
                  is! num) {
            continue;
          }
          items.add(item);
        }
        final count = pagination['count'];
        return (
          items: items,
          observations: observations,
          count: count is int && count >= 0 && items.length == rows.length
              ? count
              : null,
          nextPage: nextPage,
        );
      },
    );
    for (final series in result.observations) {
      _seriesService.precacheSeries(series, lean: true);
    }
    final current = _reconciled(await _currentTitles(result.items, legacy));
    final items = _distinctAllowed(current, filter);
    return (
      items: items,
      count: items.length == result.items.length ? result.count : null,
      nextPage: result.nextPage,
    );
  }

  Future<List<Series>> searchSeriesByName(
    String query, {
    String? sortBy,
    String? type,
    Map<String, dynamic>? extraParams,
  }) async {
    final result = await searchSeries(
      query,
      sortBy: sortBy,
      type: type,
      extraParams: extraParams,
    );
    return result.series;
  }

  Future<SeriesSearchResult> searchSeries(
    String query, {
    String? sortBy,
    String? type,
    Map<String, dynamic>? extraParams,
  }) async {
    final contentPrefs = SettingsManager().contentPreferences;
    final included = _contentValues(extraParams?['content_rating']);
    final excluded = _contentValues(extraParams?['not_content_rating']);
    final effective = ContentRatingFilter.allowed(
      contentPrefs,
      included: included,
      excluded: excluded,
    ).toList(growable: false);
    if (effective.isEmpty) return SeriesSearchResult(series: [], total: 0);
    final restrictContent =
        contentPrefs.isNotEmpty || included.isNotEmpty || excluded.isNotEmpty;
    final params = _buildParams(
      query: query,
      sortBy: sortBy,
      type: type,
      contentPrefs: restrictContent ? effective : const [],
      extraParams: extraParams,
    );

    final filter = SeriesSearchFilter(
      contentPreferences: restrictContent ? effective : const [],
      ratingLower: (extraParams?['rating_lower'] as num?)?.toDouble(),
      ratingUpper: (extraParams?['rating_upper'] as num?)?.toDouble(),
      sortBy: sortBy,
    );

    final legacy = _usesLegacy(params);
    final result = await _api.getJson(
      _searchUri(params, legacy),
      operation: 'search series',
      parse: (json) => SeriesSearchResult(
        series: parseDataList(json, Series.fromSimilarJson),
        total: totalCount(json),
      ),
    );

    _logger.info(
      'Search successful. Found ${result.series.length} results '
      '(total: ${result.total})',
    );
    final current = _reconciled(await _currentTitles(result.series, legacy));
    return SeriesSearchResult(
      series: _distinctAllowed(current, filter),
      total: result.total,
    );
  }

  /// Assembles the query string.
  ///
  /// `sort_by` is stripped whenever a text query is present: the backend
  /// ignores it in that case, and leaving it in would imply the results were
  /// server-sorted when the locally-applied sort in `BrowseController` is
  /// actually the source of truth.
  Map<String, dynamic> _buildParams({
    required String query,
    required String? sortBy,
    required String? type,
    required List<String> contentPrefs,
    required Map<String, dynamic>? extraParams,
  }) {
    final hasQuery = query.isNotEmpty;
    final params = <String, dynamic>{
      if (hasQuery) 'q': query,
      if (!hasQuery) 'sort_by': sortBy,
      'type': type,
      ...?extraParams,
      'content_rating': contentPrefs,
    };
    if (hasQuery) params.remove('sort_by');
    return params;
  }

  static Iterable<String> _contentValues(dynamic value) => switch (value) {
    String value => [value],
    Iterable values => values.whereType<String>(),
    _ => const [],
  };

  void dispose() => _api.close();
}

class SeriesSearchResult {
  final List<Series> series;
  final int total;

  SeriesSearchResult({required this.series, required this.total});
}
