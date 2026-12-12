import 'package:http/http.dart' as http;

import '../../../core/constants/app_constants.dart';
import '../../../core/network/api_client.dart';
import '../../../core/utils/content_rating_filter.dart';
import '../../series/models/series.dart';
import '../models/publisher_discovery.dart';

enum PublisherSort {
  most('series_count_desc', 'Most series'),
  fewest('series_count_asc', 'Fewest series'),
  az('name_asc', 'A–Z'),
  za('name_desc', 'Z–A'),
  recentlyAdded('created_at_desc', 'Recently added');

  const PublisherSort(this.parameter, this.label);
  final String parameter;
  final String label;
}

enum PublisherShelf {
  all('All Series', 'name_asc'),
  newest('Newest publications', 'published_start_date_desc'),
  popular('Popular', 'popularity_asc'),
  highestRated('Highest Rated', 'score_desc'),
  trending('Trending', 'trending_7d'),
  hiddenGems('Hidden Gems', '');

  const PublisherShelf(this.label, this.ranking);
  final String label;
  final String ranking;
  bool get finite => this == hiddenGems;

  String get description => switch (this) {
    all => 'Series credited to this publisher.',
    newest => 'Series that started publishing most recently.',
    popular => 'Most popular series from this publisher.',
    highestRated => 'Series with the highest community scores.',
    trending => 'Series gaining attention over the past 7 days.',
    hiddenGems =>
      'Their well-scored series that relatively few people have found',
  };
}

typedef PublisherPage<T> = ({List<T> items, int? nextPage, int? total});

class PublisherDiscoveryService {
  PublisherDiscoveryService({http.Client? client, ApiClient? api})
    : _api =
          api ??
          ApiClient(healthContext: 'publisher-discovery', client: client);

  final ApiClient _api;
  final _pending = <Uri, Future<Object>>{};
  final _cards = <int, (PublisherCard, DateTime)>{};

  static const pageSize = 24;
  static const resultWindow = 12000;
  static const chineseLanguages = {
    'zh',
    'zh-hk',
    'zh-Hans',
    'zh-Hant',
    'zh-Hans-CN',
    'zh-Hant-TW',
    'zh-Hant-HK',
    'yue-Hant-HK',
    'yue-Latn',
    'zh-Latn',
  };

  static const supportedLanguages = {
    'af',
    'am',
    'ar',
    'az',
    'be',
    'bg',
    'bn',
    'bs',
    'ca',
    'ce',
    'cs',
    'cv',
    'cy',
    'da',
    'de',
    'el',
    'en',
    'eo',
    'es',
    'es-la',
    'et',
    'eu',
    'fa',
    'fi',
    'fr',
    'ga',
    'gl',
    'gu',
    'ha',
    'he',
    'hi',
    'hr',
    'hu',
    'hy',
    'id',
    'ig',
    'is',
    'it',
    'ja',
    'ja-Latn',
    'jv',
    'ka',
    'kk',
    'km',
    'kn',
    'ko',
    'ko-Latn',
    'ku',
    'la',
    'lb',
    'lo',
    'lt',
    'lv',
    'mk',
    'ml',
    'mn',
    'mr',
    'ms',
    'mt',
    'my',
    'ne',
    'nl',
    'no',
    'pa',
    'pl',
    'pt',
    'pt-br',
    'ro',
    'ru',
    'si',
    'sk',
    'sl',
    'sq',
    'sr',
    'sv',
    'sw',
    'ta',
    'te',
    'th',
    'tl',
    'tg',
    'tr',
    'uk',
    'ur',
    'uz',
    'vi',
    'yo',
    'lg',
    'mi',
    'sn',
    'so',
    'st',
    'ts',
    'tn',
    'xh',
    'zu',
    ...chineseLanguages,
    'unknown',
  };

  Future<PublisherPage<PublisherCard>> directory({
    String query = '',
    Set<String> languages = const {},
    PublisherSort sort = PublisherSort.most,
    int page = 1,
    int limit = pageSize,
  }) {
    _validatePage(page, limit, 50);
    if (!supportedLanguages.containsAll(languages)) {
      throw ArgumentError('Unsupported publisher language');
    }
    final text = String.fromCharCodes(query.trim().runes.take(200));
    final url = ApiClient.uri('${AppConstants.baseApiUrlV2}/publishers', {
      'q': text,
      'languages': languages.toList()..sort(),
      'sort_by': sort.parameter,
      'page': page,
      'limit': limit,
    });
    return _get(
      url,
      (json) => _page(
        json,
        url,
        page,
        limit,
        PublisherCard.fromJson,
        (row) => row.id,
      ),
    ).then((page) {
      for (final item in page.items) {
        if (item.logo != null) _cacheCard(item);
      }
      return page;
    });
  }

  Future<PublisherDetails> details(int id) => _get(_publisherUri(id), (json) {
    final result = PublisherDetails.fromJson(_object(json['data']));
    if (result.card.id != id) {
      throw const FormatException('Publisher ID mismatch');
    }
    if (result.mergedWith == null) _cacheCard(result.card);
    return result;
  });

  void _cacheCard(PublisherCard card) {
    _cards.remove(card.id);
    _cards[card.id] = (card, DateTime.now().add(const Duration(minutes: 10)));
    if (_cards.length > 256) _cards.remove(_cards.keys.first);
  }

  static const relationshipBatchSize = 5;
  Future<void> _relationshipWork = Future.value();

  Future<Map<int, PublisherCard>> relationshipCards(
    List<PublisherCard> refs, {
    bool Function()? isCurrent,
  }) {
    final batch = {for (final ref in refs) ref.id: ref};
    final request = _relationshipWork.then((_) async {
      if (isCurrent?.call() == false) return <int, PublisherCard>{};
      final resolved = await Future.wait(
        batch.values.take(relationshipBatchSize).map((ref) async {
          final cached = _cards[ref.id];
          if (cached != null &&
              DateTime.now().isBefore(cached.$2) &&
              (cached.$1.logo != null || ref.logo == null)) {
            return cached.$1;
          }
          if (ref.logo != null) return ref;
          try {
            final detail = await details(ref.id);
            return detail.mergedWith == null ? detail.card : ref;
          } catch (_) {
            return ref;
          }
        }),
      );
      return {for (final card in resolved) card.id: card};
    });
    _relationshipWork = request.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return request;
  }

  Future<PublisherStats> stats(int id) => _get(
    _publisherUri(id, '/stats'),
    (json) => PublisherStats.fromJson(_object(json['data'])),
  );

  Future<List<PublisherCard>> similar(int id) => _get(
    _publisherUri(id, '/similar'),
    (json) => _rows(json).map(PublisherCard.fromJson).toList(),
  );

  Future<PublisherPage<Series>> series({
    required int id,
    required PublisherShelf shelf,
    required Set<String> ratings,
    int page = 1,
    int? limit,
    String? sort,
    List<String> formats = const [],
    List<String> excludedFormats = const [],
    List<int> tags = const [],
    List<int> excludedTags = const [],
    String tagMode = 'and',
  }) {
    _validateId(id);
    final size = limit ?? (shelf.finite ? 20 : pageSize);
    _validatePage(page, size, shelf.finite ? 20 : 100);
    final allowed = ratings.intersection(ContentRatingFilter.all.toSet());
    if (allowed.isEmpty) {
      return Future.value((items: const <Series>[], nextPage: null, total: 0));
    }
    if (shelf.finite &&
        (page != 1 ||
            sort != null ||
            formats.isNotEmpty ||
            excludedFormats.isNotEmpty ||
            tags.isNotEmpty ||
            excludedTags.isNotEmpty)) {
      throw ArgumentError('Hidden Gems has one finite, ranked result');
    }
    final ranking = sort ?? shelf.ranking;
    final trendingRanking =
        ranking == 'trending_7d' || ranking == 'trending_30d';
    if (shelf == PublisherShelf.trending && !trendingRanking) {
      throw ArgumentError('Trending requires a server trending ranking');
    }
    final alphabetical = ranking == 'name_asc' || ranking == 'name_desc';
    final base = alphabetical
        ? AppConstants.baseApiUrl
        : AppConstants.baseApiUrlV2;
    final url = ApiClient.uri(
      '$base/series/${shelf.finite ? 'discover/hidden-gems' : 'search'}',
      {
        'publisher_id': id,
        'content_rating': allowed.toList()..sort(),
        'limit': size,
        if (!shelf.finite) ...{
          'page': page,
          'sort_by': ranking,
          'type': formats,
          'type_not': excludedFormats,
          'tag': tags,
          'tag_not': excludedTags,
          if (tags.length > 1) 'tag_mode': tagMode,
          if (ranking == 'score_desc' || ranking == 'score_asc')
            'rating_lower': 1,
        },
      },
    );
    Series? parse(PublisherJson row) {
      if (publisherId(row['id']) == null ||
          !allowed.contains(row['content_rating'])) {
        return null;
      }
      final item = alphabetical
          ? Series.fromJson(row)
          : Series.fromSimilarJson({
              ...row,
              if (row['tags'] case final List tags)
                'tags': [
                  for (final tag in tags)
                    if (tag is String)
                      tag
                    else if (tag is Map && tag['name'] is String)
                      tag['name'] as String,
                ],
            });
      return item.title.trim().isEmpty ? null : item;
    }

    return _get(url, (json) {
      if (!shelf.finite) {
        return _page(json, url, page, size, parse, (row) => row.id);
      }
      final rows = _rows(json);
      if (rows.length > size) {
        throw const FormatException('Invalid Hidden Gems limit');
      }
      final items = <String, Series>{};
      for (final row in rows) {
        if (parse(row) case final item?) items.putIfAbsent(item.id, () => item);
      }
      return (
        items: items.values.toList(),
        nextPage: null,
        total: items.length,
      );
    });
  }

  Uri _publisherUri(int id, [String suffix = '']) {
    _validateId(id);
    return Uri.parse('${AppConstants.baseApiUrlV2}/publishers/$id$suffix');
  }

  Future<T> _get<T extends Object>(Uri url, T Function(PublisherJson) parse) {
    if (_pending[url] case final pending?) {
      return pending.then((value) => value as T);
    }
    final request = _api
        .getJson<T>(
          url,
          operation: 'load publisher discovery data',
          parse: (json) => parse(_object(json)),
        )
        .whenComplete(() {
          _pending.remove(url);
        });
    _pending[url] = request;
    return request;
  }

  static void _validateId(int id) {
    if (publisherId(id) == null) throw ArgumentError.value(id, 'publisher ID');
  }

  static void _validatePage(int page, int limit, int maximum) {
    if (limit < 1 ||
        limit > maximum ||
        page < 1 ||
        page > resultWindow ~/ limit) {
      throw ArgumentError('Invalid publisher result window');
    }
  }

  static PublisherJson _object(Object? value) {
    if (value is PublisherJson) return value;
    throw const FormatException('Invalid publisher response object');
  }

  static List<PublisherJson> _rows(PublisherJson json) {
    final data = json['data'];
    if (data is! List) {
      throw const FormatException('Invalid publisher response list');
    }
    return data.map(_object).toList();
  }

  static PublisherPage<T> _page<T>(
    PublisherJson json,
    Uri url,
    int page,
    int limit,
    T? Function(PublisherJson) parse,
    Object Function(T) identity,
  ) {
    final rows = _rows(json);
    final pagination = _object(json['pagination']);
    final count = publisherCount(pagination['count']);
    final next = pagination['next'];
    if (pagination['page'] != page ||
        pagination['limit'] != limit ||
        rows.length > limit ||
        count == null ||
        !pagination.containsKey('next') ||
        (next != null && next is! String)) {
      throw const FormatException('Invalid publisher continuation');
    }
    final link = next is String && next.isNotEmpty ? url.resolve(next) : null;
    final nextPage = int.tryParse(link?.queryParameters['page'] ?? '');
    final advances =
        link != null &&
        link.origin == url.origin &&
        link.path == url.path &&
        link.userInfo.isEmpty &&
        !link.hasFragment &&
        nextPage == page + 1 &&
        nextPage! <= resultWindow ~/ limit &&
        page * limit < count;
    final items = <Object, T>{};
    for (final row in rows) {
      final item = parse(row);
      if (item != null) items.putIfAbsent(identity(item), () => item);
    }
    return (
      items: items.values.toList(),
      nextPage: advances ? nextPage : null,
      total: count,
    );
  }
}
