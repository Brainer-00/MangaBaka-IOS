import 'package:http/http.dart' as http;
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/network/api_client.dart';
import 'package:mangabaka_app/core/network/api_envelope.dart';
import 'package:mangabaka_app/features/browse/models/mix_result.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/services/mix_series_json.dart';
import 'package:mangabaka_app/features/series/models/autocomplete_series_result.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

/// Reads the `/series/mix` recommendation endpoints.
///
/// Request plumbing lives in [ApiClient]; the mix-specific JSON shape is
/// handled by [normalizeMixSeriesJson].
class MixService {
  static const maxSeeds = 25;
  static const resultWindow = 120;
  static const pageSize = 24;
  static const String _mixUrl = '${AppConstants.baseApiUrl}/series/mix';
  static const String _seedsUrl = '${AppConstants.baseApiUrl}/series/mix/seeds';

  final _logger = LoggingService.logger;
  final ApiClient _api;

  MixService({http.Client? client, ApiClient? api})
    : _api = api ?? ApiClient(healthContext: 'mix', client: client);

  // Keep this allowlist tied to the v1 Mix contract. Presentation sort and
  // effective content eligibility are handled independently.
  static Map<String, dynamic> filterParams(SearchFilters filters) {
    const supported = {
      'type',
      'type_not',
      'status',
      'status_not',
      'genre',
      'genre_not',
      'tag',
      'tag_not',
      'tag_mode',
      'publisher',
      'publisher_id',
      'staff',
      'is_licensed',
      'has_anime',
      'rating_lower',
      'rating_upper',
      'chapters_lower',
      'chapters_upper',
      'volumes_lower',
      'volumes_upper',
      'published_start_date_lower',
      'published_start_date_upper',
      'published_end_date_lower',
      'published_end_date_upper',
      'original_language',
      'available_language',
    };
    return filters.toMap(hideUnratedWhenSorting: false)
      ..removeWhere((key, _) => !supported.contains(key));
  }

  /// Fetch mix recommendations based on seed series IDs.
  Future<MixResult> fetchMix({
    required List<int> seriesIds,
    int limit = pageSize,
    int page = 1,
    MixPopularity popularity = MixPopularity.balanced,
    SearchFilters? filters,
    List<String>? contentRating,
    List<String>? notContentRating,
    bool strict = true,
    String? blendUserId,
    String? excludeUserLibrary,
  }) async {
    if (seriesIds.isEmpty ||
        seriesIds.length > maxSeeds ||
        seriesIds.toSet().length != seriesIds.length ||
        seriesIds.any((id) => id < 1 || id > 2147483647) ||
        limit < 1 ||
        limit > 50 ||
        page < 1 ||
        page * limit > resultWindow) {
      throw ArgumentError('Invalid Mix request window or seeds');
    }
    final url = ApiClient.uri(_mixUrl, {
      if (filters != null) ...filterParams(filters),
      'limit': limit,
      'page': page,
      'popularity_influence': popularity.name,
      'series': seriesIds,
      'content_rating': contentRating,
      'not_content_rating': notContentRating,
      'strict': strict ? 'true' : 'false',
      'blend_user_id': blendUserId,
      'exclude_user_library': excludeUserLibrary,
    });

    final result = await _api.getJson(
      url,
      operation: 'fetch recommendations',
      parse: (json) => _parseMixResult(json, url, page, limit),
    );

    _logger.info(
      'MixService: ${result.series.length} recommendations, '
      '${result.dna.length} DNA tags',
    );
    return result;
  }

  /// Fetch suggested additional seeds given 2+ existing seed IDs.
  ///
  /// Suggestions are an optional enhancement to the seed picker, so any
  /// failure degrades to "no suggestions" rather than propagating: the user
  /// can still search for seeds by hand, and an error banner here would
  /// interrupt a flow that is otherwise working. The failure is logged so it
  /// is still visible in diagnostics.
  Future<List<AutocompleteSeriesResult>> fetchSeedSuggestions(
    List<int> seriesIds,
  ) async {
    if (seriesIds.length < 2) return const [];

    try {
      return await _api.getJson(
        ApiClient.uri(_seedsUrl, {'series': seriesIds}),
        operation: 'fetch seed suggestions',
        parse: (json) => parseDataList(
          json,
          (item) => _mapNestedSeries(item, AutocompleteSeriesResult.fromJson),
        ),
      );
    } catch (e) {
      _logger.warning(
        'MixService.fetchSeedSuggestions failed (${e.runtimeType})',
      );
      return const [];
    }
  }

  MixResult _parseMixResult(dynamic json, Uri uri, int page, int limit) {
    if (json is! Map ||
        json['data'] is! List ||
        (json['data'] as List).length > limit) {
      throw const FormatException('Invalid Mix results');
    }
    final pagination = json['pagination'];
    if (pagination is! Map ||
        pagination['page'] != page ||
        pagination['limit'] != limit ||
        !pagination.containsKey('next')) {
      throw const FormatException('Invalid Mix pagination');
    }
    final count = pagination['count'];
    final total = count is int && count >= 0 ? count : null;
    final next = pagination['next'];
    int? nextPage;
    if (next != null && (page + 1) * limit <= resultWindow) {
      final link = next is String ? uri.resolve(next) : null;
      if (link == null ||
          link.origin != uri.origin ||
          link.path != uri.path ||
          link.hasFragment ||
          link.userInfo.isNotEmpty ||
          link.queryParameters['page'] != '${page + 1}') {
        throw const FormatException('Invalid Mix continuation');
      }
      nextPage = page + 1;
    }
    final ranking = <String, MixRanking>{};
    final series = parseDataList(json, (item) {
      final result = _mapNestedSeries(item, Series.fromSimilarJson);
      if (result == null) return null;
      final raw = item['series'] as Map;
      final popularity = raw['popularity'];
      final global = popularity is Map ? popularity['global'] : null;
      final rank = global is Map ? global['current'] : null;
      final tags = item['shared_tags'];
      double? metric(Object? value) =>
          value is num && value.isFinite ? value.toDouble() : null;
      List<int> ids(Iterable<Object?> values) => values
          .whereType<int>()
          .where((id) => id > 0 && id <= 2147483647)
          .toList();
      ranking[result.id] = (
        score: metric(item['score']),
        cosine: metric(item['cosine']),
        sharedTagIds: tags is List
            ? ids(tags.whereType<Map>().map((tag) => tag['id']))
            : const [],
        matchedSeedIds: item['matched_seed_ids'] is List
            ? ids(item['matched_seed_ids'] as List)
            : const [],
        popularityRank: rank is num && rank.isFinite && rank > 0 ? rank : null,
      );
      return result;
    });

    final dnaJson = json['dna'];
    final dna =
        (dnaJson is List ? dnaJson : const [])
            .whereType<Map>()
            .map((d) => MixDnaTag.fromJson(d.cast<String, dynamic>()))
            .where((d) => d.name.isNotEmpty)
            .toList()
          // Heaviest traits first: the DNA strip is a summary, and the tail is
          // truncated on narrow screens.
          ..sort((a, b) => b.weight.compareTo(a.weight));

    final seeds = json['seed_count'];
    final seedCount = seeds is int && seeds >= 0 ? seeds : 0;
    return MixResult(
      series: series,
      dna: dna,
      seedCount: seedCount,
      nextPage: nextPage,
      total: total,
      ranking: ranking,
    );
  }

  /// Mix items wrap the series one level deep (`{series: {...}, ...}`).
  ///
  /// A single unparseable item yields null and is skipped by
  /// [parseDataList] — one malformed recommendation should not empty the
  /// whole rail.
  T? _mapNestedSeries<T>(
    Map<String, dynamic> item,
    T Function(Map<String, dynamic> json) fromJson,
  ) {
    final seriesMap = item['series'];
    if (seriesMap is! Map) return null;
    try {
      return fromJson(
        normalizeMixSeriesJson(seriesMap.cast<String, dynamic>()),
      );
    } catch (e) {
      _logger.warning(
        'MixService: failed to parse series item (${e.runtimeType})',
      );
      return null;
    }
  }

  void dispose() => _api.close();
}
