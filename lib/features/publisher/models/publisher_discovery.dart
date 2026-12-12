import '../../../core/utils/external_url_launcher.dart';

typedef PublisherJson = Map<String, dynamic>;

String? publisherText(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

int? publisherCount(Object? value) => value is int && value >= 0 ? value : null;

int? publisherId(Object? value) =>
    value is int && value > 0 && value <= 2147483647 ? value : null;

Uri? _https(Object? value, {Set<String>? hosts}) => value is String
    ? ExternalUrlLauncher.parseHttpsUrl(value, allowedHosts: hosts)
    : null;

Iterable<PublisherJson> _objects(Object? value) =>
    value is List ? value.whereType<PublisherJson>() : const [];

List<String> _strings(Object? value) => [
  if (value is List)
    for (final row in value) ?publisherText(row),
];

class PublisherCard {
  const PublisherCard({
    required this.id,
    required this.name,
    this.canonicalUrl,
    this.logo,
    this.country,
    this.languages = const [],
    this.seriesCount,
    this.mediaType,
    this.sharedCount,
  });

  factory PublisherCard.fromJson(PublisherJson json) {
    final id = publisherId(json['id']);
    final name = publisherText(json['name']);
    if (id == null || name == null) {
      throw const FormatException('Invalid publisher identity');
    }
    final logo = json['logo'];
    final canonical = _https(
      json['canonical_url'],
      hosts: const {'mangabaka.org', 'www.mangabaka.org'},
    );
    final segments = canonical?.pathSegments ?? const [];
    return PublisherCard(
      id: id,
      name: name,
      canonicalUrl:
          segments.length >= 2 &&
              canonical?.port == 443 &&
              canonical?.hasQuery == false &&
              canonical?.hasFragment == false &&
              segments.first == 'publisher' &&
              segments[1] == '$id'
          ? canonical
          : null,
      logo: logo is Map
          ? [
              for (final size in ['x150', 'x250', 'raw'])
                ?_https(
                  logo[size],
                  hosts: const {'cdn.mangabaka.dev', 'uploads.mangabaka.org'},
                ),
            ].firstOrNull
          : null,
      country: publisherText(json['country_of_origin']),
      languages: _strings(json['languages']),
      seriesCount: publisherCount(json['series_count']),
      mediaType: publisherText(json['top_media_type']),
      sharedCount: publisherCount(json['shared_count']),
    );
  }

  final int id;
  final String name;
  final Uri? canonicalUrl;
  final Uri? logo;
  final String? country;
  final List<String> languages;
  final int? seriesCount;
  final String? mediaType;
  final int? sharedCount;
}

class PublisherDetails {
  PublisherDetails.fromJson(PublisherJson json)
    : card = PublisherCard.fromJson(json),
      aliases = {
        for (final alias in _objects(json['aliases']))
          ?publisherText(alias['title']),
      }.toList(),
      founded = publisherText(json['founded']),
      closed = publisherText(json['closed']),
      description = publisherText(json['description']),
      note = publisherText(json['note']),
      subtype = publisherText(json['sub_type']),
      mergedWith = publisherId(json['merged_with']),
      parent = json['parent'] is PublisherJson
          ? PublisherCard.fromJson(json['parent'] as PublisherJson)
          : null,
      imprints = _objects(
        json['imprints'],
      ).map(PublisherCard.fromJson).toList(),
      links = [
        for (final link in _objects(json['links'])) ?_https(link['link']),
      ];

  final PublisherCard card;
  final List<String> aliases;
  final String? founded;
  final String? closed;
  final String? description;
  final String? note;
  final String? subtype;
  final int? mergedWith;
  final PublisherCard? parent;
  final List<PublisherCard> imprints;
  final List<Uri> links;
}

double? _number(Object? value) =>
    value is num && value.isFinite && value >= 0 ? value.toDouble() : null;

double? _fraction(Object? value) {
  final number = _number(value);
  return number != null && number <= 1 ? number : null;
}

class PublisherStatBucket {
  const PublisherStatBucket({
    required this.label,
    required this.count,
    this.share,
    this.catalogShare,
    this.decade,
  });

  final String label;
  final int count;
  final double? share;
  final double? catalogShare;
  final int? decade;
}

enum PublisherChart {
  media('media_type', 'Media format'),
  status('status', 'Publication status'),
  rating('content_rating', 'Content rating'),
  decades('decades', 'Publication decades'),
  knownFor('known_for', 'Known for', tagged: true),
  genres('genres', 'Genres', tagged: true),
  audience('audience', 'Audience', tagged: true);

  const PublisherChart(this.key, this.label, {this.tagged = false});
  final String key;
  final String label;
  final bool tagged;
}

class PublisherStats {
  PublisherStats.fromJson(PublisherJson json)
    : total = publisherCount(json['series_count']),
      tagged = publisherCount(json['tagged_count']),
      adaptations = publisherCount(json['has_anime']),
      average = _number(_field(json['score'], 'average')),
      medianRank = _number(_field(json['popularity'], 'median_rank')),
      ranked = _rankedCount(json),
      first = publisherCount(_field(json['years'], 'first')),
      last = publisherCount(_field(json['years'], 'last')),
      charts = {
        for (final chart in PublisherChart.values)
          chart: _buckets(json[chart.key], chart),
      },
      shared = _objects(
        json['shares_with'],
      ).map(PublisherCard.fromJson).toList();

  final int? total;
  final int? tagged;
  final int? adaptations;
  final double? average;
  final double? medianRank;
  final int? ranked;
  final int? first;
  final int? last;
  final Map<PublisherChart, List<PublisherStatBucket>?> charts;
  final List<PublisherCard> shared;

  double? share(PublisherChart chart, PublisherStatBucket bucket) {
    if (chart.tagged) return bucket.share;
    final count = total;
    return count != null && count > 0 && bucket.count <= count
        ? bucket.count / count
        : null;
  }

  static int? _rankedCount(PublisherJson json) {
    final count = publisherCount(_field(json['popularity'], 'ranked_count'));
    final total = publisherCount(json['series_count']);
    // Some responses currently report the catalogue-wide ranked count.
    // A publisher cannot have more ranked series than active series.
    return count != null && (total == null || count <= total) ? count : null;
  }

  static Object? _field(Object? object, String key) =>
      object is Map ? object[key] : null;

  static List<PublisherStatBucket>? _buckets(
    Object? value,
    PublisherChart chart,
  ) {
    if (value is! List) return null;
    final result = <PublisherStatBucket>[];
    for (final row in _objects(value)) {
      final decade = chart == PublisherChart.decades
          ? publisherCount(row['decade'])
          : null;
      if (chart == PublisherChart.decades && decade == null) continue;
      final label = decade == null
          ? publisherText(row[chart.tagged ? 'name' : 'key'])
          : '${decade}s';
      final count = publisherCount(row['count']);
      if (label == null || count == null) continue;
      result.add(
        PublisherStatBucket(
          label: label,
          count: count,
          share: _fraction(row['share']),
          catalogShare: _fraction(row['catalog_share']),
          decade: decade,
        ),
      );
    }
    if (result.isEmpty && value.isNotEmpty) return null;
    if (chart == PublisherChart.decades) {
      result.sort((a, b) => a.decade!.compareTo(b.decade!));
    }
    return result;
  }
}
