import 'package:mangabaka_app/core/utils/content_rating_filter.dart';

class SearchFilters {
  final List<String> type;
  final List<String> typeNot;
  final List<String> status;
  final List<String> statusNot;
  final List<String> genre;
  final List<String> genreNot;
  final List<String> tag;
  final List<String> tagNot;
  final List<String> staff;
  final List<String> publisher;
  final Map<int, String> publisherSelections;
  final String? sortBy;
  final double ratingLower;
  final double ratingUpper;
  final int? publishedYearLower;
  final int? publishedYearUpper;
  final bool? isLicensed;

  /// Restrict to series with (true) or without (false) an anime adaptation.
  final bool? hasAnime;
  final String tagMode;
  final List<String> availableLanguage;
  final List<String> originalLanguage;
  final List<String> contentRating;
  final List<String> contentRatingNot;
  final String? publishedStartLower;
  final String? publishedStartUpper;
  final String? publishedEndLower;
  final String? publishedEndUpper;
  final num? chaptersLower;
  final num? chaptersUpper;
  final num? volumesLower;
  final num? volumesUpper;

  static const _keep = Object();

  bool get isEmpty => activeFiltersCount == 0 && tagMode == 'and';

  int get activeFiltersCount {
    int count = 0;
    count += type.length;
    count += typeNot.length;
    count += status.length;
    count += statusNot.length;
    count += genre.length;
    count += genreNot.length;
    count += tag.length;
    count += tagNot.length;
    count += staff.length;
    count += publisher.length + publisherSelections.length;
    if (sortBy != null && sortBy!.isNotEmpty) count++;
    if (ratingLower > 0 || ratingUpper < 100) count++;
    if (publishedYearLower != null || publishedYearUpper != null) count++;
    if (isLicensed != null) count++;
    if (hasAnime != null) count++;
    count += availableLanguage.length + originalLanguage.length;
    count += contentRating.length + contentRatingNot.length;
    if (publishedYearLower == null &&
        publishedYearUpper == null &&
        (publishedStartLower != null || publishedStartUpper != null)) {
      count++;
    }
    if (publishedEndLower != null || publishedEndUpper != null) count++;
    if (chaptersLower != null || chaptersUpper != null) count++;
    if (volumesLower != null || volumesUpper != null) count++;
    return count;
  }

  SearchFilters({
    this.type = const [],
    this.typeNot = const [],
    this.status = const [],
    this.statusNot = const [],
    this.genre = const [],
    this.genreNot = const [],
    this.tag = const [],
    this.tagNot = const [],
    this.staff = const [],
    this.publisher = const [],
    this.publisherSelections = const {},
    this.sortBy,
    this.ratingLower = 0,
    this.ratingUpper = 100,
    this.publishedYearLower,
    this.publishedYearUpper,
    this.isLicensed,
    this.hasAnime,
    this.tagMode = 'and',
    this.availableLanguage = const [],
    this.originalLanguage = const [],
    this.contentRating = const [],
    this.contentRatingNot = const [],
    this.publishedStartLower,
    this.publishedStartUpper,
    this.publishedEndLower,
    this.publishedEndUpper,
    this.chaptersLower,
    this.chaptersUpper,
    this.volumesLower,
    this.volumesUpper,
  });

  SearchFilters copyWith({
    List<String>? type,
    List<String>? typeNot,
    List<String>? status,
    List<String>? statusNot,
    List<String>? genre,
    List<String>? genreNot,
    List<String>? tag,
    List<String>? tagNot,
    List<String>? staff,
    List<String>? publisher,
    Map<int, String>? publisherSelections,
    List<String>? availableLanguage,
    List<String>? originalLanguage,
    List<String>? contentRating,
    List<String>? contentRatingNot,
    double? ratingLower,
    double? ratingUpper,
    String? tagMode,
    Object? sortBy = _keep,
    Object? publishedYearLower = _keep,
    Object? publishedYearUpper = _keep,
    Object? isLicensed = _keep,
    Object? hasAnime = _keep,
    Object? publishedStartLower = _keep,
    Object? publishedStartUpper = _keep,
    Object? publishedEndLower = _keep,
    Object? publishedEndUpper = _keep,
    Object? chaptersLower = _keep,
    Object? chaptersUpper = _keep,
    Object? volumesLower = _keep,
    Object? volumesUpper = _keep,
  }) => SearchFilters(
    type: type ?? this.type,
    typeNot: typeNot ?? this.typeNot,
    status: status ?? this.status,
    statusNot: statusNot ?? this.statusNot,
    genre: genre ?? this.genre,
    genreNot: genreNot ?? this.genreNot,
    tag: tag ?? this.tag,
    tagNot: tagNot ?? this.tagNot,
    staff: staff ?? this.staff,
    publisher: publisher ?? this.publisher,
    publisherSelections: publisherSelections ?? this.publisherSelections,
    availableLanguage: availableLanguage ?? this.availableLanguage,
    originalLanguage: originalLanguage ?? this.originalLanguage,
    contentRating: contentRating ?? this.contentRating,
    contentRatingNot: contentRatingNot ?? this.contentRatingNot,
    ratingLower: ratingLower ?? this.ratingLower,
    ratingUpper: ratingUpper ?? this.ratingUpper,
    tagMode: tagMode ?? this.tagMode,
    sortBy: identical(sortBy, _keep) ? this.sortBy : sortBy as String?,
    publishedYearLower: identical(publishedYearLower, _keep)
        ? this.publishedYearLower
        : publishedYearLower as int?,
    publishedYearUpper: identical(publishedYearUpper, _keep)
        ? this.publishedYearUpper
        : publishedYearUpper as int?,
    isLicensed: identical(isLicensed, _keep)
        ? this.isLicensed
        : isLicensed as bool?,
    hasAnime: identical(hasAnime, _keep) ? this.hasAnime : hasAnime as bool?,
    publishedStartLower: identical(publishedStartLower, _keep)
        ? this.publishedStartLower
        : publishedStartLower as String?,
    publishedStartUpper: identical(publishedStartUpper, _keep)
        ? this.publishedStartUpper
        : publishedStartUpper as String?,
    publishedEndLower: identical(publishedEndLower, _keep)
        ? this.publishedEndLower
        : publishedEndLower as String?,
    publishedEndUpper: identical(publishedEndUpper, _keep)
        ? this.publishedEndUpper
        : publishedEndUpper as String?,
    chaptersLower: identical(chaptersLower, _keep)
        ? this.chaptersLower
        : chaptersLower as num?,
    chaptersUpper: identical(chaptersUpper, _keep)
        ? this.chaptersUpper
        : chaptersUpper as num?,
    volumesLower: identical(volumesLower, _keep)
        ? this.volumesLower
        : volumesLower as num?,
    volumesUpper: identical(volumesUpper, _keep)
        ? this.volumesUpper
        : volumesUpper as num?,
  );

  SearchFilters copyWithSortBy(String? value) => copyWith(sortBy: value);

  SearchFilters copyWithYear({
    int? publishedYearLower,
    int? publishedYearUpper,
  }) => copyWith(
    publishedYearLower: publishedYearLower,
    publishedYearUpper: publishedYearUpper,
    publishedStartLower: null,
    publishedStartUpper: null,
  );

  SearchFilters copyWithIsLicensed(bool? value) => copyWith(isLicensed: value);
  SearchFilters copyWithHasAnime(bool? value) => copyWith(hasAnime: value);

  Set<String> allowedContent(Iterable<String> global) =>
      ContentRatingFilter.allowed(
        global,
        included: contentRating,
        excluded: contentRatingNot,
      );

  static String _apiStatus(String value) =>
      value == 'ongoing' ? 'releasing' : value;

  Map<String, dynamic> toMap({bool hideUnratedWhenSorting = true}) {
    final map = <String, dynamic>{};

    if (type.isNotEmpty) map['type'] = type;
    if (typeNot.isNotEmpty) map['type_not'] = typeNot;
    if (status.isNotEmpty) map['status'] = status.map(_apiStatus).toList();
    if (statusNot.isNotEmpty) {
      map['status_not'] = statusNot.map(_apiStatus).toList();
    }
    if (genre.isNotEmpty) map['genre'] = genre;
    if (genreNot.isNotEmpty) map['genre_not'] = genreNot;
    if (tag.isNotEmpty) map['tag'] = tag;
    if (tagNot.isNotEmpty) map['tag_not'] = tagNot;
    if (staff.isNotEmpty) map['staff'] = staff.first;
    if (publisher.isNotEmpty) map['publisher'] = publisher.first;
    if (publisherSelections.isNotEmpty) {
      map['publisher_id'] = publisherSelections.keys.toList(growable: false);
    }

    if (sortBy != null && sortBy!.isNotEmpty) {
      map['sort_by'] = sortBy;
      // Automatically exclude unrated series when sorting by community rating
      if (hideUnratedWhenSorting &&
          sortBy!.startsWith('score_') &&
          ratingLower == 0) {
        map['rating_lower'] = 1;
      }
    }
    if (ratingLower > 0) map['rating_lower'] = ratingLower;
    if (ratingUpper < 100) map['rating_upper'] = ratingUpper;

    final extra = <String, Object?>{
      'published_start_date_lower':
          publishedStartLower ?? publishedYearLower?.toString(),
      'published_start_date_upper':
          publishedStartUpper ?? publishedYearUpper?.toString(),
      'published_end_date_lower': publishedEndLower,
      'published_end_date_upper': publishedEndUpper,
      'chapters_lower': chaptersLower,
      'chapters_upper': chaptersUpper,
      'volumes_lower': volumesLower,
      'volumes_upper': volumesUpper,
      'available_language': availableLanguage.isEmpty
          ? null
          : availableLanguage,
      'original_language': originalLanguage.isEmpty ? null : originalLanguage,
      'content_rating': contentRating.isEmpty ? null : contentRating,
      'not_content_rating': contentRatingNot.isEmpty ? null : contentRatingNot,
    };
    for (final field in extra.entries) {
      if (field.value != null) map[field.key] = field.value;
    }

    if (isLicensed != null) map['is_licensed'] = isLicensed;
    if (hasAnime != null) map['has_anime'] = hasAnime;
    if (tagMode != 'and') map['tag_mode'] = tagMode;

    return map;
  }
}
