import 'series_title.dart';

export 'series_title.dart';

import 'package:mangabaka_app/core/utils/json_utils.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';

class Series {
  final String id;
  final bool isCatalogueReference;
  final String state;
  final String? mergedWith;
  final String title;
  final String nativeTitle;
  final String romanizedTitle;
  final List<String> secondaryTitles;
  final List<SeriesTitle> titles;
  final String? canonicalUrl;
  final bool ratingProvided;
  final bool completeTitles;
  final bool coverProvided;
  final String coverUrl;
  final String rawCoverUrl;
  final List<String> authors;
  final List<String> artists;
  final String description;
  final String year;
  final Map<String, dynamic>? published;
  final String status;
  final String isLicensed;
  final String hasAnime;
  final Map<String, dynamic>? anime;
  final String contentRating;
  final String type;
  final String rating;
  final String finalVolume;
  final String totalChapters;
  final List<dynamic> links;
  final List<String> publishers;
  final List<String> genres;
  final List<String> tags;
  final String lastUpdated;
  final Map<String, dynamic>? relationships;
  final Map<String, dynamic>? source;

  Series({
    required this.id,
    this.isCatalogueReference = false,
    required this.state,
    this.mergedWith,
    required this.title,
    required this.nativeTitle,
    required this.romanizedTitle,
    required this.secondaryTitles,
    this.titles = const [],
    this.canonicalUrl,
    this.ratingProvided = false,
    this.completeTitles = false,
    this.coverProvided = false,
    required this.coverUrl,
    required this.rawCoverUrl,
    required this.authors,
    required this.artists,
    required this.description,
    required this.year,
    this.published,
    required this.status,
    required this.isLicensed,
    required this.hasAnime,
    this.anime,
    required this.contentRating,
    required this.type,
    required this.rating,
    required this.finalVolume,
    required this.totalChapters,
    required this.links,
    required this.publishers,
    required this.genres,
    required this.tags,
    required this.lastUpdated,
    this.relationships,
    this.source,
  });

  /// Applies newer catalogue facts while retaining fields absent from a lean
  /// response. A complete list is the authority for which aliases still exist.
  Series reconcile(Series incoming) {
    if (id != incoming.id) throw ArgumentError('Different series identities');
    final before = DateTime.tryParse(lastUpdated);
    final after = DateTime.tryParse(incoming.lastUpdated);
    if (before != null && after != null && after.isBefore(before)) return this;
    final versionedAdvance =
        after != null && (before == null || after.isAfter(before));
    final policy = ContentRatingFilter.all;
    final ratingRegresses =
        policy.indexOf(contentRating) >
            policy.indexOf(incoming.contentRating) &&
        incoming.contentRating.isNotEmpty;
    final lifecycleRegresses = isInactive && !incoming.isInactive;
    final keepAuthority =
        !versionedAdvance &&
        (before != null ||
            lifecycleRegresses ||
            ratingRegresses ||
            !incoming.completeTitles);
    final complete = incoming.completeTitles && !keepAuthority;
    final names = SeriesTitle.reconcile(
      keepAuthority ? incoming.titles : titles,
      keepAuthority ? titles : incoming.titles,
      complete: complete,
    );
    final media = incoming.type.isEmpty ? type : incoming.type;
    final resolved =
        SeriesTitle.resolve(names, media, defaultTitlePriorities) ??
        (incoming.title.isEmpty || (keepAuthority && title.isNotEmpty)
            ? title
            : incoming.title);
    final nextRating =
        incoming.contentRating.isEmpty || (!versionedAdvance && ratingRegresses)
        ? contentRating
        : incoming.contentRating;
    final nextState =
        incoming.state.isEmpty || (!versionedAdvance && isInactive)
        ? state
        : incoming.state;
    final merged = nextState == 'active' && incoming.state == 'active'
        ? incoming.mergedWith
        : !versionedAdvance && isInactive
        ? mergedWith
        : incoming.mergedWith ?? mergedWith;
    final coverInvalid =
        nextRating != contentRating || nextState != 'active' || merged != null;
    final useCover =
        (versionedAdvance || !coverProvided || coverUrl.isNotEmpty) &&
        (!keepAuthority ||
            (coverUrl.isEmpty && !coverProvided && !coverInvalid)) &&
        (incoming.coverProvided || incoming.coverUrl.isNotEmpty);
    final useRating =
        (!keepAuthority || (!ratingProvided && rating.isEmpty)) &&
        (incoming.ratingProvided || incoming.rating.isNotEmpty);
    final aliases = {
      if (!complete) ...this.aliases,
      ...incoming.secondaryTitles,
      ...names.map((name) => name.text),
    }..removeWhere((alias) => alias.isEmpty || alias == resolved);
    final native = SeriesTitle.nativeLanguage(media);
    return Series(
      id: id,
      state: nextState,
      mergedWith: merged,
      title: resolved,
      nativeTitle:
          SeriesTitle.best(
            names.where(
              (name) =>
                  name.language == native ||
                  (native == null && name.traits.contains('native')),
            ),
          )?.text ??
          (complete || (!keepAuthority && incoming.nativeTitle.isNotEmpty)
              ? incoming.nativeTitle
              : nativeTitle),
      romanizedTitle:
          SeriesTitle.best(
            names.where(
              (name) => native == null
                  ? name.romanized
                  : name.language == '$native-latn',
            ),
          )?.text ??
          (complete || (!keepAuthority && incoming.romanizedTitle.isNotEmpty)
              ? incoming.romanizedTitle
              : romanizedTitle),
      secondaryTitles: List.unmodifiable(aliases),
      titles: names,
      completeTitles: complete || completeTitles,
      canonicalUrl: keepAuthority
          ? canonicalUrl ?? incoming.canonicalUrl
          : incoming.canonicalUrl ?? canonicalUrl,
      ratingProvided: useRating || ratingProvided,
      coverProvided: useCover || coverInvalid || coverProvided,
      coverUrl: nextState != 'active' || merged != null
          ? ''
          : (useCover
                ? incoming.coverUrl
                : coverInvalid
                ? ''
                : coverUrl),
      rawCoverUrl: nextState != 'active' || merged != null
          ? ''
          : (useCover
                ? incoming.rawCoverUrl
                : coverInvalid
                ? ''
                : rawCoverUrl),
      authors: incoming.authors.isEmpty ? authors : incoming.authors,
      artists: incoming.artists.isEmpty ? artists : incoming.artists,
      description: incoming.description.isEmpty
          ? description
          : incoming.description,
      year: incoming.year.isEmpty ? year : incoming.year,
      published: incoming.published ?? published,
      status: incoming.status.isEmpty ? status : incoming.status,
      isLicensed: incoming.isLicensed.isEmpty
          ? isLicensed
          : incoming.isLicensed,
      hasAnime: incoming.hasAnime.isEmpty ? hasAnime : incoming.hasAnime,
      anime: incoming.anime ?? anime,
      contentRating: nextRating,
      type: media,
      rating: useRating ? incoming.rating : rating,
      finalVolume: incoming.finalVolume.isEmpty
          ? finalVolume
          : incoming.finalVolume,
      totalChapters: incoming.totalChapters.isEmpty
          ? totalChapters
          : incoming.totalChapters,
      links: incoming.links.isEmpty ? links : incoming.links,
      publishers: incoming.publishers.isEmpty
          ? publishers
          : incoming.publishers,
      genres: incoming.genres.isEmpty ? genres : incoming.genres,
      tags: incoming.tags.isEmpty ? tags : incoming.tags,
      lastUpdated: after == null ? lastUpdated : incoming.lastUpdated,
      relationships: incoming.relationships ?? relationships,
      source: incoming.source ?? source,
    );
  }

  String get preferredTitle =>
      getDisplayTitle(SettingsManager().defaultTitleLanguage);

  bool get isInactive =>
      state == 'merged' || state == 'deleted' || mergedWith != null;

  String getDisplayTitle(TitleLanguage lang) {
    final settings = SettingsManager();
    if (settings.hasCustomTitlePriorities &&
        lang == settings.defaultTitleLanguage) {
      for (final code in settings.titlePriorities) {
        final candidate = switch (code) {
          '_native' => nativeTitle,
          '_romanized' => romanizedTitle,
          _ =>
            SeriesTitle.best(
                  titles.where((name) => name.language == code),
                )?.text ??
                (code == 'en' && titles.isEmpty ? title : ''),
        };
        if (candidate.isNotEmpty) return candidate;
      }
    }
    switch (lang) {
      case TitleLanguage.native:
        return nativeTitle.isNotEmpty ? nativeTitle : title;
      case TitleLanguage.romanized:
        return romanizedTitle.isNotEmpty ? romanizedTitle : title;
      case TitleLanguage.defaultLang:
        return title;
    }
  }

  static const defaultTitlePriorities = ['en', '_romanized', '_native'];

  Iterable<String> get aliases sync* {
    if (title.isNotEmpty) yield title;
    if (nativeTitle.isNotEmpty) yield nativeTitle;
    if (romanizedTitle.isNotEmpty) yield romanizedTitle;
    yield* secondaryTitles;
  }

  bool matchesAlias(String normalizedQuery) =>
      normalizedQuery.isEmpty ||
      aliases.any(
        (alias) => normalizeSeriesAlias(alias).contains(normalizedQuery),
      );

  double? get communityRating => double.tryParse(rating);

  Uri? get canonicalWebsiteUri {
    if (state != 'active' ||
        mergedWith != null ||
        !RegExp(r'^[1-9][0-9]*$').hasMatch(id)) {
      return null;
    }
    final uri = Uri.tryParse(canonicalUrl ?? '');
    if (uri != null &&
        uri.scheme == 'https' &&
        uri.port == 443 &&
        uri.userInfo.isEmpty &&
        const {'mangabaka.org', 'www.mangabaka.org'}.contains(uri.host) &&
        uri.pathSegments.length >= 2 &&
        uri.pathSegments[1] == id) {
      return uri;
    }
    const formats = {'manga', 'manhwa', 'manhua', 'novel', 'oel', 'other'};
    return formats.contains(type)
        ? Uri.https('mangabaka.org', '/$type/$id')
        : null;
  }

  factory Series.fromSimilarJson(
    Map<String, dynamic> json, {
    bool full = false,
  }) {
    // The /similar endpoint uses genres_v2, tags_v2, links_v2, and a titles array
    // instead of the flat title/native_title/romanized_title fields.
    final patched = Map<String, dynamic>.from(json);

    // Genres
    if (patched['genres_v2'] != null) {
      patched['genres'] = (patched['genres_v2'] as List)
          .map((g) => (g['name'] ?? '').toString())
          .where((s) => s.isNotEmpty)
          .toList();
    }

    // Tags
    if (patched['tags_v2'] != null) {
      patched['tags'] = (patched['tags_v2'] as List)
          .map((t) => (t['name'] ?? '').toString())
          .where((s) => s.isNotEmpty)
          .toList();
    }

    // Links
    if (patched['links'] == null) {
      patched['links'] = patched['links_v2'] ?? [];
    }
    if (patched['relationships'] case final List edges) {
      patched['relationships'] = {'items': edges};
    }
    if (patched['anime'] case final Map anime
        when patched['has_anime'] == null) {
      patched['has_anime'] = anime['exists'];
    }

    return Series.fromJson(patched, full: full);
  }

  /// Parses an item from `/my/series/recommendations` (`results` array).
  factory Series.fromRecommendationJson(Map<String, dynamic> json) {
    final patched = Map<String, dynamic>.from(json);
    if (patched['cover'] == null && patched['cover_image'] != null) {
      patched['cover'] = patched['cover_image'];
    }
    if (patched['type'] == null && patched['media_type'] != null) {
      patched['type'] = patched['media_type'];
    }
    if (patched['year'] == null && patched['published_year'] != null) {
      patched['year'] = patched['published_year'].toString();
    }
    return Series.fromSimilarJson(patched);
  }

  //Thanks GPT4.1
  factory Series.catalogueReference(String id) =>
      Series.fromJson({'id': id}, isCatalogueReference: true);

  factory Series.fromJson(
    Map<String, dynamic> json, {
    bool isCatalogueReference = false,
    bool full = false,
  }) {
    final source = (json['source'] as Map?)?.cast<String, dynamic>();

    final rawRating = double.tryParse(json['rating']?.toString() ?? '');
    final rating = rawRating != null && rawRating >= 0 && rawRating <= 100
        ? json['rating'].toString()
        : '';

    String text(String key) => json[key] is String ? json[key] as String : '';
    final media = text('type');
    final nativeLanguage = SeriesTitle.nativeLanguage(media);
    final suppliedTitles = SeriesTitle.parse(json['titles']);
    final titlesAreComplete =
        full &&
        (suppliedTitles.isNotEmpty ||
            (json['titles'] is List && (json['titles'] as List).isEmpty));
    final titles = SeriesTitle.reconcile(
      const [],
      suppliedTitles,
      complete: full,
    );
    final legacyTitle = text('title');
    final title = titles.isEmpty
        ? legacyTitle
        : SeriesTitle.resolve(titles, media, defaultTitlePriorities) ??
              legacyTitle;
    final nativeTitle =
        SeriesTitle.best(
          titles.where(
            (row) =>
                !row.romanized &&
                (nativeLanguage == null
                    ? row.traits.contains('native')
                    : row.language == nativeLanguage),
          ),
        )?.text ??
        text('native_title');
    final romanizedTitle =
        SeriesTitle.best(
          titles.where(
            (row) =>
                row.romanized &&
                (nativeLanguage == null ||
                    row.language == '$nativeLanguage-latn'),
          ),
        )?.text ??
        text('romanized_title');
    Iterable<String> legacyAliases(Object? value) sync* {
      switch (value) {
        case final String name:
          yield name;
        case final List rows:
          for (final row in rows) {
            yield* legacyAliases(row);
          }
        case final Map row:
          if (row['title'] case final String name) {
            yield name;
          } else {
            for (final titles in row.values) {
              yield* legacyAliases(titles);
            }
          }
      }
    }

    final secondaryTitles = {
      ...titles.map((row) => row.text),
      ...legacyAliases(json['secondary_titles']),
    };
    secondaryTitles.removeWhere((name) => name.trim().isEmpty || name == title);

    return Series(
      id: json['id']?.toString() ?? '',
      isCatalogueReference: isCatalogueReference,
      state: json['state'] ?? '',
      mergedWith: json['merged_with']?.toString(),
      title: title,
      nativeTitle: nativeTitle,
      romanizedTitle: romanizedTitle,
      secondaryTitles: List.unmodifiable(secondaryTitles),
      titles: titles,
      canonicalUrl: text('canonical_url').isEmpty
          ? null
          : text('canonical_url'),
      completeTitles: titlesAreComplete,
      coverProvided:
          json.containsKey('cover') || json.containsKey('cover_image'),
      ratingProvided:
          json.containsKey('rating') &&
          (json['rating'] == null || rating.isNotEmpty),
      coverUrl: JsonUtils.getCover(json),
      rawCoverUrl: JsonUtils.getRawCover(json),
      authors: (json['authors'] as List?)?.cast<String>() ?? [],
      artists: (json['artists'] as List?)?.cast<String>() ?? [],
      description: (json['description'] ?? '')
          .replaceAll('<br>', '\n')
          .replaceAll(RegExp(r'<.*?>'), ''),
      year:
          (json['year'] ??
                  (json['published'] as Map?)?['start_date']
                      ?.toString()
                      .split('-')
                      .first)
              ?.toString() ??
          '',
      published: (json['published'] as Map?)?.cast<String, dynamic>(),
      status: json['status'] ?? '',
      isLicensed: json['is_licensed']?.toString() ?? '',
      hasAnime: json['has_anime']?.toString() ?? '',
      anime: (json['anime'] as Map?)?.cast<String, dynamic>(),
      contentRating: json['content_rating'] ?? '',
      type: json['type'] ?? '',
      rating: rating,
      finalVolume: json['final_volume']?.toString() ?? '',
      totalChapters: json['total_chapters']?.toString() ?? '',
      links: (json['links'] as List?) ?? [],
      publishers:
          (json['publishers'] as List?)
              ?.map((p) => p['name']?.toString() ?? '')
              .where((e) => e.isNotEmpty)
              .toList() ??
          [],
      genres: (json['genres'] as List?)?.cast<String>() ?? [],
      tags: [
        for (final tag in (json['tags'] as List? ?? const []))
          if (tag is String)
            tag
          else if (tag is Map && tag['name'] is String)
            tag['name'] as String,
      ],
      lastUpdated: text('last_updated_at'),
      relationships: (json['relationships'] as Map?)?.cast<String, dynamic>(),
      source: source,
    );
  }

  double? get combinedAverage {
    if (source == null || source!.isEmpty) return null;
    final normalizedRatings = source!.values
        .where((v) => v is Map && v['rating_normalized'] != null)
        .map((v) => (v['rating_normalized'] as num).toDouble())
        .toList();
    if (normalizedRatings.isEmpty) return null;
    return normalizedRatings.reduce((a, b) => a + b) / normalizedRatings.length;
  }
}
