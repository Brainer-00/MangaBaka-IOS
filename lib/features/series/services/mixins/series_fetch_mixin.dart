import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:flutter/foundation.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/network/api_client.dart';
import 'package:mangabaka_app/core/network/api_envelope.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

/// Fetching a single series by id, with a bounded in-memory cache.
///
/// Transport concerns (timeout, health reporting, failure translation) belong
/// to [ApiClient]; what stays here is the part specific to series: the cache,
/// the content-rating gate, and the status codes this endpoint gives distinct
/// meanings to.
mixin SeriesFetchMixin {
  final logger = LoggingService.logger;

  static final _caches = Expando<Map<String, Series>>();
  static final _listeners = Expando<Map<String, Set<ValueChanged<Series>>>>();
  final Map<String, Series> _cache = {};
  final Set<String> _lean = {};
  final catalogueChanges = ValueNotifier<Series?>(null);

  /// Insertion-ordered, so `keys.first` is the oldest entry. 200 series is a
  /// few hundred KB at most and comfortably covers a browsing session without
  /// growing without bound on a long-lived process.
  static const int _maxCacheSize = 200;

  /// Overridable so a test can inject a client; defaults to the shared one.
  ApiClient get seriesApi => _defaultApi;
  static final ApiClient _defaultApi = ApiClient(healthContext: 'series');

  Map<String, Series> get cache => _cache;

  static Series? cachedFor(Object service, String id) => _caches[service]?[id];

  static VoidCallback watch(
    Object service,
    String id,
    ValueChanged<Series> listener,
  ) {
    final byId = _listeners[service] ??= {};
    final listeners = byId.putIfAbsent(id, () => {});
    listeners.add(listener);
    return () {
      listeners.remove(listener);
      if (listeners.isEmpty) byId.remove(id);
    };
  }

  void precacheSeries(Series series, {bool lean = false}) {
    final previous = _cache[series.id];
    final current = previous?.reconcile(series) ?? series;
    if (identical(previous, current)) return;
    _store(series.id, current);
    if (lean && (previous == null || _lean.contains(series.id))) {
      _lean.add(series.id);
    } else if (!lean) {
      _lean.remove(series.id);
    }
    catalogueChanges.value = current;
    for (final listener in _listeners[this]?[series.id]?.toList() ?? const []) {
      listener(current);
    }
  }

  Future<Series> fetchSeries(String id, {bool refresh = false}) async {
    final cached = _cache[id];
    if (cached != null && !refresh && !_lean.contains(id)) {
      // Preferences can change after a series was cached, so the gate is
      // re-applied on the way out rather than only at fetch time.
      _assertAllowedByContentRating(cached);
      logger.fine('Returning cached series data');
      return cached;
    }

    final response = await seriesApi.send(
      ApiClient.uri('${AppConstants.baseApiUrlV2}/series/$id', {
        'schema': 'full',
      }),
      operation: 'fetch series',
      // A missing series remains endpoint-specific. ApiClient owns HTTP 429
      // retries and propagates RATE_LIMITED after the shared retry cap.
      acceptedStatuses: const {200, 404},
    );

    switch (response.statusCode) {
      case 404:
        logger.warning('Series not found (HTTP 404)');
        throw ApiException(
          message: 'Series not found',
          statusCode: 404,
          responseBody: response.body,
          code: 'NOT_FOUND',
        );
    }

    final series = ApiClient.decode(
      response.body,
      operation: 'fetch series',
      parse: (json) {
        final data = dataObject(json);
        if (data == null) {
          throw const FormatException('series response has no data object');
        }
        return Series.fromSimilarJson(data, full: true);
      },
    );

    if (series.id != id) {
      throw const FormatException('Unexpected series identity');
    }
    final intervening = _cache[id];
    final responseIsOlder =
        intervening != null &&
        !identical(intervening, cached) &&
        (DateTime.tryParse(series.lastUpdated) == null ||
            DateTime.tryParse(intervening.lastUpdated) == null ||
            !DateTime.parse(
              series.lastUpdated,
            ).isAfter(DateTime.parse(intervening.lastUpdated)));
    if (!responseIsOlder) precacheSeries(series);
    final current = _cache[id] ?? series;
    _assertAllowedByContentRating(current);

    logger.info('Successfully fetched series');
    return current;
  }

  void _store(String id, Series series) {
    _caches[this] = _cache;
    // Replacing an existing id does not consume another slot. Preserve the
    // map's current FIFO insertion order; this cache is intentionally not LRU.
    if (!_cache.containsKey(id) && _cache.length >= _maxCacheSize) {
      final oldest = _cache.keys.first;
      _cache.remove(oldest);
      _lean.remove(oldest);
    }
    _cache[id] = series;
  }

  /// Blocks a series whose rating the user has chosen not to see.
  ///
  /// Modelled as a 403 so the UI treats it as "you may not view this" rather
  /// than a transport error worth retrying. An empty preference list means no
  /// preference has been recorded, which permits everything.
  void _assertAllowedByContentRating(Series series) {
    final prefs = SettingsManager().contentPreferences;
    if (series.state == 'merged' ||
        series.state == 'deleted' ||
        series.mergedWith != null) {
      throw ApiException(
        message: 'Series is no longer active',
        statusCode: 404,
        code: 'NOT_FOUND',
      );
    }
    if (prefs.isEmpty) return;
    if (prefs.contains(series.contentRating.toLowerCase())) return;

    logger.warning('Series blocked due to content rating');
    throw ApiException(
      message: 'This content is filtered by your content rating settings.',
      statusCode: 403,
      code: 'CONTENT_FILTERED',
    );
  }
}
