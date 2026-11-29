import 'package:http/http.dart' as http;
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/network/api_client.dart';
import 'package:mangabaka_app/core/network/api_envelope.dart';
import 'package:mangabaka_app/features/publisher/models/publisher.dart';

/// Reads the `/publishers` endpoints.
///
/// Request plumbing â€” timeout, User-Agent, status handling, backend-health
/// reporting and failure translation â€” lives in [ApiClient]; what remains here
/// is the parameter shaping and JSON mapping specific to publishers.
class PublisherSearchService {
  static final String _searchUrl =
      '${AppConstants.baseApiUrl}/publishers/search';

  /// Parameters the search endpoint understands. Anything else in a caller's
  /// map is dropped rather than forwarded, so a stray UI-only key cannot turn
  /// into a 400.
  static const Set<String> _allowedSearchKeys = {
    'q',
    'page',
    'limit',
    'type',
    'closed',
    'year_lower',
    'year_upper',
    'sort_by',
  };

  final ApiClient _api;
  final _suggestions = <String, (DateTime, List<Publisher>)>{};
  final _pendingSuggestions = <String, Future<List<Publisher>>>{};

  Future<List<Publisher>> suggest(String input) async {
    final query = input.trim();
    if (query.length < 2 || query.length > 200) return const [];
    final key = query.toLowerCase();
    final cached = _suggestions[key];
    if (cached != null &&
        DateTime.now().difference(cached.$1) < const Duration(minutes: 2)) {
      return cached.$2;
    }
    final pending = _pendingSuggestions[key];
    if (pending != null) return pending;
    final request = _api
        .getJson(
          ApiClient.uri('${AppConstants.baseApiUrlV2}/publishers', {
            'q': query,
            'page': 1,
            'limit': 20,
            'sort_by': 'relevance_desc',
          }),
          operation: 'find publisher suggestions',
          parse: (json) => parseDataList(json, Publisher.fromJson),
        )
        .then((items) {
          final seen = <int>{};
          final result = List<Publisher>.unmodifiable(
            items
                .where((item) {
                  final id = int.tryParse(item.id);
                  return id != null &&
                      id > 0 &&
                      item.name.trim().isNotEmpty &&
                      seen.add(id);
                })
                .take(20),
          );
          _suggestions.remove(key);
          if (_suggestions.length >= 32) {
            _suggestions.remove(_suggestions.keys.first);
          }
          _suggestions[key] = (DateTime.now(), result);
          return result;
        })
        .whenComplete(() {
          _pendingSuggestions.remove(key);
        });
    _pendingSuggestions[key] = request;
    return request;
  }

  PublisherSearchService({http.Client? client, ApiClient? api})
    : _api =
          api ?? ApiClient(healthContext: 'publisher-search', client: client);

  Future<List<Publisher>> searchPublishers({
    String? query,
    String? type,
    bool? closed,
    int? yearLower,
    int? yearUpper,
    int? page,
    int? limit,
    String? sortBy,
  }) async {
    final result = await search({
      'q': query,
      'type': type,
      'closed': closed,
      'year_lower': yearLower,
      'year_upper': yearUpper,
      'page': page,
      'limit': limit,
      'sort_by': sortBy,
    });
    return result.publishers;
  }

  Future<PublisherSearchResult> search(Map<String, dynamic> params) {
    final cleaned = <String, dynamic>{
      for (final entry in params.entries)
        if (_allowedSearchKeys.contains(entry.key)) entry.key: entry.value,
    };

    return _api.getJson(
      ApiClient.uri(_searchUrl, cleaned),
      operation: 'search publishers',
      parse: (json) => PublisherSearchResult(
        publishers: parseDataList(json, Publisher.fromJson),
        total: totalCount(json),
      ),
    );
  }

  Future<Publisher> getPublisherFull(String id) {
    return _api.getJson(
      ApiClient.uri('${AppConstants.baseApiUrl}/publishers/$id/full'),
      operation: 'fetch publisher details',
      parse: (json) {
        final data = dataObject(json);
        if (data == null) {
          throw const FormatException('publisher response has no data object');
        }
        return Publisher.fromJson(data);
      },
    );
  }

  void dispose() => _api.close();
}

class PublisherSearchResult {
  final List<Publisher> publishers;
  final int total;

  PublisherSearchResult({required this.publishers, required this.total});
}
