import 'package:http/http.dart' as http;
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/network/api_client.dart';
import 'package:mangabaka_app/core/network/api_envelope.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/home/models/for_you_readiness.dart';
import 'package:mangabaka_app/features/home/models/top_genre_rail.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/models/series_work.dart';

export 'package:mangabaka_app/features/home/models/for_you_readiness.dart';
export 'package:mangabaka_app/features/home/models/top_genre_rail.dart';

/// Backs the Home feed's discovery rails.
///
/// Every rail here reads from v2 (`discover/*` and `series/search`), which
/// returns the "lean" series shape: titles as an array, `type`/`year` present,
/// covers as a sized map. [Series.fromSimilarJson] already normalises that
/// shape, so the rails reuse the app's normal [Series] model rather than
/// introducing a parallel one.
///
/// **Every method degrades to empty rather than throwing.** Home is a wall of
/// independent rails; one that cannot load should render as absent while the
/// others fill in, so a failure here is logged and swallowed by design.
class HomeService {
  static final _logger = LoggingService.logger;

  static const String _v2Base = 'https://api.mangabaka.org/v2';

  final ApiClient _api;
  final ProfileAuthService? _injectedAuth;
  final Map<String, (DateTime, Series)> _catalogue = {};
  final Map<Uri, (DateTime, RecommendationPage)> _recommendationPages = {};
  RecommendationOwner? _recommendationOwner;
  static const _cacheLifetime = Duration(minutes: 5);

  ProfileAuthService get _auth => _injectedAuth ?? getIt<ProfileAuthService>();

  RecommendationOwner? get recommendationOwner => ownerFor(_auth);

  static RecommendationOwner? ownerFor(ProfileAuthService auth) {
    if (!auth.isLoggedIn || !auth.canReadLibrary) return null;
    final id = auth.cachedProfile?.id;
    return id != null && id.isNotEmpty
        ? (auth.sessionGeneration, auth.libraryAuthorizationGeneration, id)
        : null;
  }

  static const recommendationPageSize = 50;
  static const recommendationPageLimit = 40;

  HomeService({http.Client? client, ApiClient? api, ProfileAuthService? auth})
    : _api = api ?? ApiClient(healthContext: 'home', client: client),
      _injectedAuth = auth;

  /// Content-rating preferences apply to every discovery rail, so an unwanted
  /// rating never reaches the Home screen in the first place.
  ///
  /// [SettingsManager.contentPreferences] is an allow-list (the ratings the
  /// user wants to see), which maps onto the API's `content_rating` filter —
  /// the same mapping `MixController` uses.
  Map<String, dynamic> _contentParams() {
    final allowed = SettingsManager().contentPreferences
        .where((p) => p.isNotEmpty)
        .toList(growable: false);
    if (allowed.isEmpty) return const {};
    return {'content_rating': allowed};
  }

  Uri _v2Uri(String path, Map<String, dynamic> params) =>
      ApiClient.uri('$_v2Base$path', {...params, ..._contentParams()});

  /// Series gaining the most library adds recently. Public and CDN-cached.
  Future<List<Series>> fetchRising({int limit = 20, int windowDays = 7}) {
    return _fetchRail(
      _v2Uri('/series/discover/rising', {
        'limit': limit,
        'window_days': windowDays,
      }),
      'rising',
    );
  }

  /// Highly rated series that comparatively few readers have found.
  ///
  /// Sends the deny-list (`not_content_rating`) rather than the allow-list the
  /// other rails use, which this endpoint accepts.
  Future<List<Series>> fetchHiddenGems({int limit = 20}) {
    return _fetchRail(
      ApiClient.uri('$_v2Base/series/discover/hidden-gems', {
        'limit': limit,
        'not_content_rating': ContentRatingFilter.excludedByPreference(),
      }),
      'hidden gems',
    );
  }

  /// Series gaining popularity the fastest. [windowDays] is 7 or 30; [type] is
  /// one of manga|manhwa|manhua|novel, or null for every type.
  ///
  /// There is no `discover/trending` endpoint — the web surface builds this off
  /// the `trending_7d` / `trending_30d` search sorts, so the app does the same.
  Future<List<Series>> fetchTrending({
    String? type,
    int windowDays = 7,
    int limit = 20,
  }) {
    return _fetchRail(
      _v2Uri('/series/search', {
        'sort_by': windowDays == 30 ? 'trending_30d' : 'trending_7d',
        'limit': limit,
        'type': type,
      }),
      'trending',
    );
  }

  /// Series that started publishing within the last year, with at least a
  /// minimal rating so unrated stubs don't crowd the rail.
  Future<List<Series>> fetchNewReleases({int limit = 20}) {
    final lower = DateTime.now().toUtc().subtract(const Duration(days: 365));
    return _fetchRail(
      _v2Uri('/series/search', {
        'sort_by': 'published_start_date_desc',
        'published_start_date_lower': _isoDate(lower),
        'rating_lower': 1,
        'limit': limit,
      }),
      'new releases',
    );
  }

  /// Personalised recommendations. Returns an empty list when logged out or
  /// when the profile is not warm enough to rank against.
  Future<List<Series>> fetchForYou({int limit = 20}) async {
    try {
      final uri = ApiClient.uri(
        '${AppConstants.baseApiUrl}/my/series/recommendations',
        {'limit': limit, ..._contentParams()},
      );
      final owner = recommendationOwner;
      if (owner == null) return const [];
      final series = await _authenticatedGet(
        _api.withContext('home:for-you'),
        uri,
        operation: 'fetch for-you',
        isCurrent: () => owner == recommendationOwner,
        parse: (json) {
          final list = (json is Map) ? (json['results'] ?? json['data']) : null;
          if (list is! List) return const <Series>[];
          return list
              .whereType<Map>()
              .map(
                (m) => Series.fromRecommendationJson(m.cast<String, dynamic>()),
              )
              .toList();
        },
      );
      if (series == null || series.isEmpty) return const [];
      if (owner != recommendationOwner) {
        return const [];
      }
      final allowed = SearchFilters().allowedContent(
        SettingsManager().contentPreferences,
      );
      final hydrated = await _hydrateRecommendations(series, allowed);
      return owner == recommendationOwner ? hydrated : const [];
    } catch (e) {
      _logger.warning('HomeService failed to fetch for-you (${e.runtimeType})');
      return const [];
    }
  }

  /// Reads one page of the personalized endpoint. The next URL is interpreted
  /// only as a continuation flag, so credentials stay on the configured API.
  Future<RecommendationPage?> fetchRecommendations({
    required String query,
    required SearchFilters filters,
    required int page,
    bool refresh = false,
    bool Function()? isCurrent,
  }) async {
    final owner = recommendationOwner;
    if (owner != _recommendationOwner) {
      _recommendationOwner = owner;
      _recommendationPages.clear();
    }
    if (owner == null) return null;
    if (page < 1 || page > recommendationPageLimit) {
      throw RangeError.range(page, 1, recommendationPageLimit);
    }

    final allowed = filters.allowedContent(
      SettingsManager().contentPreferences,
    );
    if (allowed.isEmpty) {
      return const RecommendationPage(items: [], count: 0);
    }
    final uri =
        ApiClient.uri('${AppConstants.baseApiUrl}/my/series/recommendations', {
          ...filters.toMap(hideUnratedWhenSorting: false),
          'content_rating': allowed.toList(growable: false),
          if (query.isNotEmpty) 'q': query,
          'limit': recommendationPageSize,
          'page': page,
        });
    if (refresh && page == 1) _recommendationPages.clear();
    final cached = _recommendationPages[uri];
    if (!refresh &&
        cached != null &&
        DateTime.now().difference(cached.$1) < _cacheLifetime) {
      return cached.$2;
    }

    final raw = await _authenticatedGet(
      _api.withContext('home:recommendations'),
      uri,
      operation: 'fetch recommendations page',
      isCurrent: () =>
          owner == recommendationOwner && (isCurrent?.call() ?? true),
      parse: (json) => RecommendationPage.fromJson(json, requestedPage: page),
    );
    if (raw == null ||
        owner != recommendationOwner ||
        isCurrent?.call() == false) {
      return null;
    }
    final items = await _hydrateRecommendations(raw.items, allowed);
    if (owner != recommendationOwner || isCurrent?.call() == false) return null;
    final result = RecommendationPage(
      items: items,
      count: raw.count,
      hasNext: raw.hasNext,
      coldStart: raw.coldStart,
      profileStale: raw.profileStale,
      incomplete: items.length != raw.items.length,
      rawSize: raw.items.length,
    );
    if (!result.incomplete) {
      if (_recommendationPages.length >= recommendationPageLimit) {
        _recommendationPages.remove(_recommendationPages.keys.first);
      }
      _recommendationPages[uri] = (DateTime.now(), result);
    }
    return result;
  }

  Future<List<Series>> _hydrateRecommendations(
    List<Series> items,
    Set<String> allowed,
  ) async {
    final ids = items
        .map((item) => item.id)
        .where((id) => int.tryParse(id) != null)
        .toSet();
    final now = DateTime.now();
    final metadata = <String, Series>{};
    for (final id in ids) {
      final cached = _catalogue[id];
      if (cached != null && now.difference(cached.$1) < _cacheLifetime) {
        metadata[id] = cached.$2;
      }
    }
    final missing = ids.difference(metadata.keys.toSet()).toList();
    for (
      var offset = 0;
      offset < missing.length;
      offset += recommendationPageSize
    ) {
      final batch = missing.skip(offset).take(recommendationPageSize).toSet();
      try {
        final results = await _api
            .withContext('home:recommendations-metadata')
            .getJson(
              ApiClient.uri('$_v2Base/series/batch', {'id': batch.toList()}),
              operation: 'resolve recommendation covers and ratings',
              parse: (json) => parseDataList(json, Series.fromSimilarJson),
            );
        for (final item in results) {
          if (!batch.contains(item.id) ||
              item.title.isEmpty ||
              !ContentRatingFilter.all.contains(item.contentRating)) {
            continue;
          }
          if (_catalogue.length >= 1000) {
            _catalogue.remove(_catalogue.keys.first);
          }
          _catalogue[item.id] = (now, item);
          metadata[item.id] = item;
        }
      } catch (error) {
        _logger.warning(
          'Recommendation metadata unavailable (${error.runtimeType})',
        );
      }
    }
    return [
      for (final id in ids)
        if (metadata[id] case final series?
            when allowed.contains(series.contentRating))
          series,
    ];
  }

  /// The user's top genres from their taste profile. Empty when logged out, when
  /// the profile has nothing yet, or when the (beta) endpoint fails.
  ///
  /// Unlike the other endpoints this one answers with `results`, not `data`.
  Future<List<TopGenre>> fetchTopGenres({int limit = 3}) async {
    try {
      final genres = await _authenticatedGet(
        _api.withContext('home:top-genres'),
        ApiClient.uri(
          '${AppConstants.baseApiUrl}/my/series/discover/top-genres',
          {'limit': limit},
        ),
        operation: 'fetch top genres',
        parse: (json) {
          final results = json is Map ? json['results'] : null;
          if (results is! List) return const <TopGenre>[];
          return results
              .map(TopGenre.tryParse)
              .whereType<TopGenre>()
              .toList(growable: false);
        },
      );
      if (genres == null) return const [];
      _logger.info('HomeService returned ${genres.length} top genres');
      return genres;
    } catch (e) {
      _logger.warning(
        'HomeService failed to fetch top genres (${e.runtimeType})',
      );
      return const [];
    }
  }

  /// The best-rated series carrying [tagId] - the content of a "Top in
  /// {genre}" rail.
  Future<List<Series>> fetchTopInGenre(int tagId, {int limit = 20}) {
    return _fetchRail(
      _v2Uri('/series/search', {
        'tag': tagId,
        'sort_by': 'score_desc',
        // Unrated series sort unpredictably under a score sort.
        'rating_lower': 1,
        'limit': limit,
      }),
      'top in genre',
    );
  }

  /// "Top in {genre}" rails for the user's top genres, best-fitting first.
  /// Genres whose rail came back empty are dropped.
  Future<List<TopGenreRail>> fetchTopGenreRails({int genres = 3}) async {
    final top = await fetchTopGenres(limit: genres);
    if (top.isEmpty) return const [];
    final lists = await Future.wait([
      for (final g in top) fetchTopInGenre(g.tagId),
    ]);
    return [
      for (var i = 0; i < top.length; i++)
        if (lists[i].isNotEmpty) TopGenreRail(top[i], lists[i]),
    ];
  }

  /// Cheap probe for whether the taste profile behind "For You" is warm.
  ///
  /// Null means "don't show the rail and don't explain why" — logged out, or
  /// the probe itself failed.
  Future<ForYouReadiness?> fetchForYouReadiness() async {
    try {
      final readiness = await _authenticatedGet(
        _api,
        ApiClient.uri(
          '${AppConstants.baseApiUrl}/my/series/recommendations/status',
        ),
        operation: 'probe For-You readiness',
        parse: (json) =>
            ForYouReadiness.fromJson((json as Map).cast<String, dynamic>()),
      );
      if (readiness == null) return null;
      _logger.info(
        'For-You readiness: coldStart=${readiness.coldStart} '
        'stale=${readiness.profileStale}',
      );
      return readiness;
    } catch (e) {
      _logger.warning('For-You readiness probe failed (${e.runtimeType})');
      return null;
    }
  }

  /// Performs one authenticated safe GET, with one runtime-401 recovery and
  /// one replay using the recovered token. Other failures are left untouched
  /// for the calling rail to degrade into its existing empty/null result.
  Future<T?> _authenticatedGet<T>(
    ApiClient api,
    Uri uri, {
    required String operation,
    required T Function(dynamic json) parse,
    bool Function()? isCurrent,
  }) async {
    final auth = _injectedAuth ?? getIt<ProfileAuthService>();
    if (!auth.isLoggedIn) return null;

    final generation = auth.sessionGeneration;
    bool current() =>
        generation == auth.sessionGeneration && (isCurrent?.call() ?? true);
    if (!current()) return null;
    final token = await auth.getValidAccessToken();
    if (!current()) return null;
    try {
      final result = await api.getJson(
        uri,
        operation: operation,
        parse: parse,
        headers: {'Authorization': 'Bearer $token'},
      );
      return current() ? result : null;
    } on ApiException catch (error) {
      if (error.statusCode != 401) rethrow;
      if (!current()) return null;
    }

    final recoveredToken = await auth.recoverAfterUnauthorized(token);
    if (!current()) return null;
    final result = await api.getJson(
      uri,
      operation: operation,
      parse: parse,
      headers: {'Authorization': 'Bearer $recoveredToken'},
    );
    return current() ? result : null;
  }

  /// Fetches one rail. A dead rail never takes the whole Home screen down
  /// with it: any failure logs and yields an empty list, which the Home screen
  /// renders as an absent section.
  Future<List<Series>> _fetchRail(
    Uri uri,
    String label, {
    Map<String, String>? headers,
  }) async {
    try {
      final series = await _api
          .withContext('home:$label')
          .getJson(
            uri,
            operation: 'fetch $label',
            parse: (json) => parseDataList(json, Series.fromSimilarJson),
            headers: headers,
          );
      _logger.info('HomeService $label returned ${series.length} series');
      return series;
    } catch (e) {
      _logger.warning('HomeService failed to fetch $label (${e.runtimeType})');
      return const [];
    }
  }

  static String _isoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  /// Fetches upcoming work releases.
  Future<List<SeriesWork>> fetchUpcomingWorks({
    int page = 1,
    int perPage = 25,
  }) async {
    try {
      final uri = ApiClient.uri('https://api.mangabaka.org/v1/works/upcoming', {
        'page': page,
        'per_page': perPage,
      });
      final works = await _api
          .withContext('home:upcoming')
          .getJson(
            uri,
            operation: 'fetch upcoming works',
            parse: (json) => parseDataList(json, SeriesWork.fromJson),
          );
      _logger.info('HomeService upcoming returned ${works.length} works');
      return works;
    } catch (e) {
      _logger.warning(
        'HomeService failed to fetch upcoming works (${e.runtimeType})',
      );
      return const [];
    }
  }

  void dispose() => _api.close();
}

typedef RecommendationOwner = (int, int, String);

class RecommendationPage {
  const RecommendationPage({
    required this.items,
    required this.count,
    this.hasNext = false,
    this.coldStart = false,
    this.profileStale = false,
    this.incomplete = false,
    this.rawSize = 0,
  });

  factory RecommendationPage.fromJson(
    dynamic json, {
    required int requestedPage,
  }) {
    if (json is! Map ||
        json['results'] is! List ||
        json['pagination'] is! Map ||
        json['cold_start'] is! bool ||
        json['profile_stale'] is! bool) {
      throw const FormatException('Invalid recommendations response');
    }
    final pagination = json['pagination'] as Map;
    final count = pagination['count'];
    final next = pagination['next'];
    final raw = json['results'] as List;
    if (count is! int ||
        count < 0 ||
        pagination['page'] != requestedPage ||
        pagination['limit'] != HomeService.recommendationPageSize ||
        !pagination.containsKey('next') ||
        (next != null && next is! String) ||
        raw.length > HomeService.recommendationPageSize ||
        raw.any(
          (item) => item is! Map || item['id'] is! int || item['id'] <= 0,
        )) {
      throw const FormatException('Invalid recommendation pagination');
    }
    return RecommendationPage(
      items: raw
          .map(
            (item) => Series.fromRecommendationJson(
              (item as Map).cast<String, dynamic>(),
            ),
          )
          .toList(growable: false),
      count: count,
      hasNext: next != null,
      coldStart: json['cold_start'] as bool,
      profileStale: json['profile_stale'] as bool,
      rawSize: raw.length,
    );
  }

  final List<Series> items;
  final int count;
  final bool hasNext;
  final bool coldStart;
  final bool profileStale;
  final bool incomplete;
  final int rawSize;
}
