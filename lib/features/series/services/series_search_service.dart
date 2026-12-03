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
  static final String _baseUrl = '${AppConstants.baseApiUrl}/series/search';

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

    // V1 still supports the shared panel's genre include and exclude fields.
    final params = filters.copyWithSortBy(sortBy).toMap();
    final uri = ApiClient.uri(_baseUrl, {
      ...params,
      if (query.isNotEmpty) 'q': query,
      'content_rating': allowedRatings,
      'exclude_user_library': ?excludeUserId,
      'page': page,
      'limit': limit,
    });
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
        for (final row in dataList(json)) {
          if (row['state'] != 'active' ||
              !allowedRatings.contains(row['content_rating'])) {
            continue;
          }
          if (sortBy.startsWith('popularity_') &&
              ((row['popularity'] as Map?)?['global'] as Map?)?['current']
                  is! num) {
            continue;
          }
          final item = Series.fromJson(row);
          if (filter.allows(item)) items.add(item);
        }
        final count = pagination['count'];
        return (
          items: items,
          count: count is int && count >= 0 && items.length == rows.length
              ? count
              : null,
          nextPage: nextPage,
        );
      },
    );
    for (final series in result.items) {
      _seriesService.precacheSeries(series);
    }
    return result;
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

    final result = await _api.getJson(
      ApiClient.uri(_baseUrl, params),
      operation: 'search series',
      parse: (json) => SeriesSearchResult(
        series: parseDataList(
          json,
          Series.fromJson,
        ).where(filter.allows).toList(),
        total: totalCount(json),
      ),
    );

    _logger.info(
      'Search successful. Found ${result.series.length} results '
      '(total: ${result.total})',
    );
    for (final series in result.series) {
      _seriesService.precacheSeries(series);
    }
    return result;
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
