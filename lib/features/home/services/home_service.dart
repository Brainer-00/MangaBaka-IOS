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
import 'package:mangabaka_app/features/home/models/recommendation_reason.dart';
import 'package:mangabaka_app/features/home/models/top_genre_rail.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/models/series_work.dart';
import 'package:mangabaka_app/features/series/services/metadata_service.dart';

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
/// Rail requests return null on failure and an empty list on authoritative
/// success. The feed can retain existing content while retrying a failed rail.
class HomeService {
  static final _logger = LoggingService.logger;

  static const String _v2Base = 'https://api.mangabaka.org/v2';

  final ApiClient _api;
  final ProfileAuthService? _injectedAuth;
  final Map<String, (DateTime, Series)> _catalogue = {};
  final Map<Uri, (DateTime, RecommendationPage)> _recommendationPages = {};
  RecommendationOwner? _recommendationOwner;
  int _recommendationCacheGeneration = 0;
  static const _cacheLifetime = Duration(minutes: 5);

  ProfileAuthService get _auth => _injectedAuth ?? getIt<ProfileAuthService>();

  RecommendationOwner? get recommendationOwner => ownerFor(_auth);

  void invalidateRecommendations(RecommendationOwner owner) {
    if (owner != recommendationOwner) return;
    _recommendationCacheGeneration++;
    _recommendationPages.clear();
  }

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
  Future<List<Series>?> fetchRising({int limit = 20, int windowDays = 7}) {
    final count = limit.clamp(1, 20);
    return _fetchRail(
      _v2Uri('/series/discover/rising', {
        'limit': count,
        'window_days': windowDays.clamp(1, 90),
      }),
      'rising',
      maxItems: count,
    );
  }

  /// Highly rated series that comparatively few readers have found.
  ///
  /// Sends the deny-list (`not_content_rating`) rather than the allow-list the
  /// other rails use, which this endpoint accepts.
  Future<List<Series>?> fetchHiddenGems({int limit = 20}) {
    final count = limit.clamp(1, 20);
    return _fetchRail(
      ApiClient.uri('$_v2Base/series/discover/hidden-gems', {
        'limit': count,
        'not_content_rating': ContentRatingFilter.excludedByPreference(),
      }),
      'hidden gems',
      maxItems: count,
    );
  }

  /// Public catalogue fallback. Keep the same seed for continuation pages.
  Future<({List<Series> items, int? nextPage})> fetchRandomPicks({
    required int page,
    required double seed,
    required String? format,
    required Set<String> ratings,
  }) {
    const size = 24;
    final uri = ApiClient.uri('$_v2Base/series/search', {
      'sort_by': 'random',
      'random_seed': seed,
      'type': ?format,
      'content_rating': ratings,
      'page': page,
      'limit': size,
    });
    return _api
        .withContext('home:surprise-random')
        .getJson(
          uri,
          operation: 'fetch random catalogue picks',
          parse: (json) {
            final pagination = json['pagination'];
            if (pagination is! Map ||
                pagination['page'] != page ||
                pagination['limit'] != size ||
                !pagination.containsKey('next')) {
              throw const FormatException('Invalid random catalogue page');
            }
            final items = _parseCatalogueRows(json);
            if (items.length > size) {
              throw const FormatException('Oversized random catalogue page');
            }
            final next = pagination['next'];
            if (next == null) return (items: items, nextPage: null);
            final link = next is String ? uri.resolve(next) : null;
            if (link == null ||
                link.origin != uri.origin ||
                link.path != uri.path ||
                link.hasFragment ||
                link.userInfo.isNotEmpty ||
                link.queryParameters['page'] != '${page + 1}') {
              throw const FormatException(
                'Invalid random catalogue continuation',
              );
            }
            return (items: items, nextPage: page + 1);
          },
        );
  }

  /// Series gaining popularity the fastest. [windowDays] is 7 or 30; [type] is
  /// one of manga|manhwa|manhua|novel, or null for every type.
  ///
  /// There is no `discover/trending` endpoint — the web surface builds this off
  /// the `trending_7d` / `trending_30d` search sorts, so the app does the same.
  Future<List<Series>?> fetchTrending({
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

  /// Series that started publishing within the last year.
  Future<List<Series>?> fetchNewReleases({int limit = 20}) {
    final now = DateTime.now();
    return _fetchRail(
      _v2Uri('/series/search', {
        'sort_by': 'published_start_date_desc',
        ...releaseDates(now, 365),
        'limit': limit,
      }),
      'new releases',
    );
  }

  /// Personalised recommendations. Returns an empty list when logged out or
  /// when the profile is not warm enough to rank against.
  Future<List<Series>?> fetchForYou({int limit = 20}) async {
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
          if (list is! List) {
            throw const FormatException('Invalid For You results');
          }
          return list
              .map((row) => Series.fromRecommendationJson(_catalogueRow(row)))
              .toList();
        },
      );
      if (series == null || series.isEmpty) return series;
      if (owner != recommendationOwner) {
        return null;
      }
      final allowed = SearchFilters().allowedContent(
        SettingsManager().contentPreferences,
      );
      final hydrated = await _hydrateRecommendations(
        series,
        allowed,
        requireSuccessfulFetch: true,
        isCurrent: () => owner == recommendationOwner,
      );
      return owner == recommendationOwner ? hydrated : null;
    } catch (e) {
      _logger.warning('HomeService failed to fetch for-you (${e.runtimeType})');
      return null;
    }
  }

  /// Reads one page of the personalized endpoint on the configured API.
  Future<RecommendationPage?> fetchRecommendations({
    required String query,
    required SearchFilters filters,
    required int page,
    bool refresh = false,
    bool Function()? isCurrent,
    List<int> excludeIds = const [],
    int limit = recommendationPageSize,
    bool includeReasons = false,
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
    RangeError.checkValueInInterval(limit, 1, recommendationPageSize);

    final allowed = filters.allowedContent(
      SettingsManager().contentPreferences,
    );
    if (allowed.isEmpty) {
      return const RecommendationPage(items: [], count: 0);
    }
    final uri = ApiClient.uri(
      '${AppConstants.baseApiUrl}/my/series/recommendations',
      {
        ...filters.toMap(hideUnratedWhenSorting: false),
        'content_rating': allowed.toList(growable: false),
        if (query.isNotEmpty) 'q': query,
        'limit': limit,
        'page': page,
        if (excludeIds.isNotEmpty) 'exclude_ids': excludeIds.take(100).toList(),
      },
    );
    if (refresh && page == 1) invalidateRecommendations(owner);
    final cacheGeneration = _recommendationCacheGeneration;
    final cached = _recommendationPages[uri];
    if (!includeReasons &&
        !refresh &&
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
      parse: (json) => RecommendationPage.fromJson(
        json,
        requestedPage: page,
        requestedLimit: limit,
        includeReasons: includeReasons,
      ),
    );
    if (raw == null ||
        owner != recommendationOwner ||
        isCurrent?.call() == false) {
      return null;
    }
    if (includeReasons && raw.coldStart) return raw;
    final hydrated = await _hydrateRecommendations(
      raw.items,
      allowed,
      requireSuccessfulFetch: includeReasons,
      isCurrent: isCurrent,
    );
    final items = includeReasons
        ? hydrated
              .where(
                (series) =>
                    series.state != 'merged' && series.state != 'deleted',
              )
              .toList()
        : hydrated;
    if (owner != recommendationOwner || isCurrent?.call() == false) return null;
    final result = RecommendationPage(
      items: items,
      count: raw.count,
      hasNext: raw.hasNext,
      nextPage: raw.nextPage,
      coldStart: raw.coldStart,
      profileStale: raw.profileStale,
      // Surprise Me uses strict hydration above. A successful read has
      // already accounted for each distinct ID, including verified omissions
      // and policy exclusions. Expanded browsing still tracks raw row loss.
      incomplete:
          raw.incomplete ||
          (!includeReasons && items.length != raw.items.length),
      rawSize: raw.items.length,
      reasons: raw.reasons,
    );
    if (!includeReasons &&
        !result.incomplete &&
        cacheGeneration == _recommendationCacheGeneration) {
      if (_recommendationPages.length >= recommendationPageLimit) {
        _recommendationPages.remove(_recommendationPages.keys.first);
      }
      _recommendationPages[uri] = (DateTime.now(), result);
    }
    return result;
  }

  /// Verifies content policy for the private seed references before displaying
  /// a title. The existing catalogue cache and batch endpoint do the lookup.
  Future<List<Series>> resolveRecommendationSeeds(
    Iterable<String> ids, {
    required bool Function() isCurrent,
  }) => _hydrateRecommendations(
    ids.take(2).map(Series.catalogueReference).toList(),
    ContentRatingFilter.allowed(SettingsManager().contentPreferences),
    isCurrent: isCurrent,
  );

  Future<List<Series>> _hydrateRecommendations(
    List<Series> items,
    Set<String> allowed, {
    bool requireSuccessfulFetch = false,
    bool Function()? isCurrent,
  }) async {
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
    // Keep exceptional detail probes bounded across the entire preview.
    var omissionChecksLeft = 2;
    for (
      var offset = 0;
      offset < missing.length;
      offset += recommendationPageSize
    ) {
      final batch = missing.skip(offset).take(recommendationPageSize).toSet();
      try {
        if (isCurrent?.call() == false) return const [];
        final results = await _api
            .withContext('home:recommendations-metadata')
            .getJson(
              ApiClient.uri('$_v2Base/series/batch', {'id': batch.toList()}),
              operation: 'resolve recommendation covers and ratings',
              parse: (json) => requireSuccessfulFetch
                  ? _parseCatalogueRows(json)
                  : parseDataList(json, Series.fromSimilarJson),
            );
        if (isCurrent?.call() == false) return const [];
        if (requireSuccessfulFetch) {
          final returned = <String>{};
          for (final item in results) {
            if (!batch.contains(item.id) || !returned.add(item.id)) {
              throw const FormatException('Unexpected recommendation metadata');
            }
          }
          final omitted = batch.difference(returned);
          if (omitted.length > omissionChecksLeft) {
            throw const FormatException('Incomplete recommendation metadata');
          }
          omissionChecksLeft -= omitted.length;
          for (final id in omitted) {
            if (isCurrent?.call() == false) return const [];
            if (!await _confirmUnavailable(id)) {
              throw const FormatException('Incomplete recommendation metadata');
            }
          }
        }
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
        if (requireSuccessfulFetch) rethrow;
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

  Future<bool> _confirmUnavailable(String id) async {
    // The batch endpoint omits missing and inactive IDs. A detail response
    // can distinguish those omissions from missing active metadata.
    try {
      return await _api
          .withContext('home:recommendations-metadata')
          .getJson(
            ApiClient.uri('$_v2Base/series/$id', const {}),
            operation: 'check omitted recommendation',
            parse: (json) {
              final row = _catalogueRow(dataObject(json));
              return row['id'].toString() == id &&
                  (row['state'] == 'deleted' || row['state'] == 'merged');
            },
          );
    } on ApiException catch (error) {
      if (error.statusCode == 404) return true;
      rethrow;
    }
  }

  static Map<String, dynamic> _catalogueRow(Object? row) {
    if (row is Map) {
      final id = row['id'];
      if (id is int && id > 0 && id <= 2147483647) {
        return row.cast<String, dynamic>();
      }
    }
    throw const FormatException('Invalid catalogue series ID');
  }

  static List<Series> _parseCatalogueRows(Object? json) {
    final data = json is Map ? json['data'] : null;
    if (data is! List) {
      throw const FormatException('Invalid catalogue results');
    }
    return [for (final row in data) _usableCatalogueSeries(_catalogueRow(row))];
  }

  static Series _usableCatalogueSeries(Map<String, dynamic> row) {
    final series = Series.fromSimilarJson(row);
    if (series.title.trim().isEmpty ||
        !ContentRatingFilter.all.contains(series.contentRating)) {
      throw const FormatException('Incomplete catalogue series');
    }
    return series;
  }

  /// The user's authorized top genres from their taste profile.
  ///
  /// Unlike the other endpoints this one answers with `results`, not `data`.
  Future<List<TopGenre>?> fetchTopGenres({int limit = 3}) async {
    final owner = recommendationOwner;
    if (owner == null) return null;
    try {
      final genres = await _authenticatedGet(
        _api.withContext('home:top-genres'),
        ApiClient.uri(
          '${AppConstants.baseApiUrl}/my/series/discover/top-genres',
          {'limit': limit},
        ),
        operation: 'fetch top genres',
        isCurrent: () => owner == recommendationOwner,
        parse: (json) {
          final results = json is Map ? json['results'] : null;
          if (results is! List) {
            throw const FormatException('Invalid top genres results');
          }
          return [
            for (final row in results)
              TopGenre.tryParse(row) ??
                  (throw const FormatException('Invalid top genre record')),
          ];
        },
      );
      if (genres == null) return null;
      _logger.info('HomeService returned ${genres.length} top genres');
      return genres;
    } catch (e) {
      _logger.warning(
        'HomeService failed to fetch top genres (${e.runtimeType})',
      );
      return null;
    }
  }

  /// The best-rated series carrying [tagId] - the content of a "Top in
  /// {genre}" rail.
  Future<List<Series>?> fetchTopInGenre(int tagId, {int limit = 20}) {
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

  /// Cheap probe for whether the taste profile behind "For You" is warm.
  ///
  /// Null means "don't show the rail and don't explain why" — logged out, or
  /// the probe itself failed.
  Future<ForYouReadiness?> fetchForYouReadiness() async {
    final owner = recommendationOwner;
    if (owner == null) return null;
    try {
      final readiness = await _authenticatedGet(
        _api,
        ApiClient.uri(
          '${AppConstants.baseApiUrl}/my/series/recommendations/status',
        ),
        operation: 'probe For-You readiness',
        isCurrent: () => owner == recommendationOwner,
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

  Future<List<Series>?> _fetchRail(
    Uri uri,
    String label, {
    int? maxItems,
  }) async {
    try {
      final series = await _api
          .withContext('home:$label')
          .getJson(
            uri,
            operation: 'fetch $label',
            parse: (json) {
              final parsed = _parseCatalogueRows(json);
              return maxItems == null || parsed.length <= maxItems
                  ? parsed
                  : parsed.take(maxItems).toList(growable: false);
            },
          );
      _logger.info('HomeService $label returned ${series.length} series');
      return series;
    } catch (e) {
      _logger.warning('HomeService failed to fetch $label (${e.runtimeType})');
      return null;
    }
  }

  static Map<String, String> releaseDates(DateTime now, int days) {
    // UTC date arithmetic keeps calendar days stable across DST changes.
    final today = DateTime.utc(now.year, now.month, now.day);
    return {
      'published_start_date_lower': _isoDate(
        today.subtract(Duration(days: days - 1)),
      ),
      'published_start_date_upper': _isoDate(today),
    };
  }

  static const cataloguePageSize = 24;
  static const catalogueLastPage = 12000 ~/ cataloguePageSize;

  /// Expanded Home sections use one bounded catalogue page per request.
  Future<HomeCataloguePage> fetchCatalogue({
    required int page,
    required String sort,
    required SearchFilters filters,
    required Set<String> allowedContent,
    Map<String, String> releaseDates = const {},
    int? category,
  }) async {
    if (page < 1 || page > catalogueLastPage) {
      throw RangeError.range(page, 1, catalogueLastPage);
    }
    if (allowedContent.isEmpty) return const HomeCataloguePage([], false);
    final params = filters.toMap(hideUnratedWhenSorting: false);
    final alphabetical = sort == 'name_asc' || sort == 'name_desc';
    final extraAnyTags = <int>{};
    final parentById = <int, int?>{};
    if (category != null) {
      final metadata = getIt<MetadataService>();
      int tagId(String value) {
        final id = int.tryParse(value);
        if (id == null || id < 1 || id > 2147483647) {
          throw const FormatException('Invalid catalogue tag ID');
        }
        return id;
      }

      int genreId(String value) {
        final label = metadata.getGenreLabel(value);
        return tagId(
          metadata.getTagId(label) ?? metadata.getTagId(value) ?? '',
        );
      }

      final additionalTags = filters.tag.map(tagId).toSet();
      final any = filters.tagMode == 'or' && additionalTags.length > 1;
      if (any && !additionalTags.contains(category)) {
        extraAnyTags.addAll(additionalTags);
        for (final row in metadata.tags) {
          if (row['id'] case final int id) {
            parentById[id] = row['parent_id'] as int?;
          }
        }
      }
      final excluded = {
        ...filters.tagNot.map(tagId),
        ...filters.genreNot.map(genreId),
      };
      params
        ..remove('genre')
        ..remove('genre_not')
        ..remove('tag_mode')
        ..['tag'] = {
          category,
          ...filters.genre.map(genreId),
          if (!any) ...additionalTags,
        }.toList()
        ..['tag_not'] = excluded.toList()
        ..['rating_lower'] = filters.ratingLower < 1 ? 1 : filters.ratingLower;
      if (extraAnyTags.isNotEmpty) params['schema'] = 'full';
    }
    params
      ..remove('not_content_rating')
      ..addAll(releaseDates)
      ..['content_rating'] = allowedContent.toList(growable: false)
      ..['sort_by'] = sort
      ..['limit'] = cataloguePageSize
      ..['page'] = page;
    final origin = alphabetical ? AppConstants.baseApiUrl : _v2Base;
    return _api
        .withContext('home:catalogue')
        .getJson(
          ApiClient.uri('$origin/series/search', params),
          operation: 'load Home catalogue page',
          parse: (json) {
            final data = json is Map ? json['data'] : null;
            final pagination = json is Map ? json['pagination'] : null;
            if (data is! List ||
                pagination is! Map ||
                pagination['page'] != page ||
                pagination['limit'] != cataloguePageSize ||
                !pagination.containsKey('next') ||
                (pagination['next'] != null && pagination['next'] is! String) ||
                data.length > cataloguePageSize) {
              throw const FormatException('Invalid Home catalogue page');
            }
            final items = <Series>[];
            for (final row in data.whereType<Map>()) {
              if (extraAnyTags.isNotEmpty &&
                  !_matchesAnyTag(row['tags'], extraAnyTags, parentById)) {
                continue;
              }
              final item = alphabetical
                  ? Series.fromJson(row.cast<String, dynamic>())
                  : Series.fromSimilarJson({
                      ...row.cast<String, dynamic>(),
                      if (row['tags'] case final List tags)
                        'tags': [
                          for (final tag in tags)
                            if (tag is String)
                              tag
                            else if (tag is Map && tag['name'] is String)
                              tag['name'] as String,
                        ],
                    });
              if (item.id.isNotEmpty &&
                  allowedContent.contains(item.contentRating)) {
                items.add(item);
              }
            }
            final next = _nextNumberedPage(pagination['next'] as String?, page);
            final canAdvance =
                next != null && next <= catalogueLastPage && data.isNotEmpty;
            return HomeCataloguePage(items, canAdvance, nextPage: next);
          },
        );
  }

  static bool _matchesAnyTag(
    Object? rawTags,
    Set<int> desired,
    Map<int, int?> knownParents,
  ) {
    if (rawTags is! List) {
      if (rawTags == null) return false;
      throw const FormatException('Invalid full catalogue tags');
    }
    final tags = rawTags.whereType<Map>();
    final parents = {
      for (final tag in tags)
        if (tag['id'] case final int id) id: tag['parent_id'] as int?,
    };
    for (final id in parents.keys) {
      final visited = <int>{};
      int? candidate = id;
      while (candidate != null && visited.add(candidate)) {
        if (desired.contains(candidate)) return true;
        candidate = parents[candidate] ?? knownParents[candidate];
      }
    }
    return false;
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

class HomeCataloguePage {
  const HomeCataloguePage(this.items, this.hasNext, {this.nextPage});

  final int? nextPage;

  final List<Series> items;
  final bool hasNext;
}

class RecommendationPage {
  const RecommendationPage({
    required this.items,
    required this.count,
    this.hasNext = false,
    this.nextPage,
    this.coldStart = false,
    this.profileStale = false,
    this.incomplete = false,
    this.rawSize = 0,
    this.reasons = const {},
  });

  factory RecommendationPage.fromJson(
    dynamic json, {
    required int requestedPage,
    int requestedLimit = HomeService.recommendationPageSize,
    bool includeReasons = false,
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
        pagination['limit'] != requestedLimit ||
        !pagination.containsKey('next') ||
        (next != null && next is! String) ||
        raw.length > requestedLimit ||
        raw.any(
          (item) =>
              item is! Map ||
              item['id'] is! int ||
              item['id'] <= 0 ||
              (includeReasons && item['id'] > 2147483647),
        )) {
      throw const FormatException('Invalid recommendation pagination');
    }
    final following = _nextNumberedPage(
      next as String?,
      requestedPage,
      sequential: includeReasons,
    );
    final rows = raw.cast<Map>();
    final reasons = <String, RecommendationReason>{};
    if (includeReasons) {
      final seen = <int>{};
      for (final item in rows) {
        final id = item['id'] as int;
        if (!seen.add(id)) continue;
        if (item['reason'] case final Map reason) {
          reasons['$id'] = RecommendationReason.fromJson(reason);
        }
      }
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
      hasNext: following != null,
      nextPage: following,
      incomplete: next != null && following == null,
      coldStart: json['cold_start'] as bool,
      profileStale: json['profile_stale'] as bool,
      rawSize: raw.length,
      reasons: reasons,
    );
  }

  final List<Series> items;
  final int count;
  final int? nextPage;
  final bool hasNext;
  final bool coldStart;
  final bool profileStale;
  final bool incomplete;
  final int rawSize;
  final Map<String, RecommendationReason> reasons;
}

// Use only the page number. A link never controls the API origin, credentials
// or the query/filter context of the next request.
int? _nextNumberedPage(String? link, int page, {bool sequential = false}) {
  final uri = link == null ? null : Uri.tryParse(link);
  final next = int.tryParse(uri?.queryParameters['page'] ?? '');
  if (sequential &&
      (uri?.queryParametersAll['page']?.length != 1 || next != page + 1)) {
    return null;
  }
  return next != null && next > page ? next : null;
}
