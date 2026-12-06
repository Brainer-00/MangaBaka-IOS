import 'dart:convert';
import 'package:mangabaka_app/core/database/database.dart' as db;
import 'package:mangabaka_app/features/library/models/library_entry.dart'
    as api;
import 'package:mangabaka_app/features/series/models/series.dart' as api;

class DbToApiMapper {
  static List<int>? _decodeListIds(String? value) {
    if (value == null) return null;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! List || decoded.any((id) => id is! int || id <= 0)) {
        return null;
      }
      return decoded.cast<int>();
    } on FormatException {
      return null;
    }
  }
  // ── JSON decode helpers ───────────────────────────────────────────────────

  static List<String> _decodeStringArray(String? jsonStr) {
    if (jsonStr == null || jsonStr.isEmpty) return [];
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is List) return decoded.cast<String>();
    } catch (_) {}
    return [];
  }

  static Map<String, dynamic>? _decodeJsonObject(String? jsonStr) {
    if (jsonStr == null || jsonStr.isEmpty) return null;
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {}
    return null;
  }

  static List<dynamic> _decodeList(String? jsonStr) {
    if (jsonStr == null || jsonStr.isEmpty) return [];
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is List) return decoded;
    } catch (_) {}
    return [];
  }

  // ── Mapping ───────────────────────────────────────────────────────────────

  static api.LibraryEntry libraryEntryFromDb(
    db.LibraryEntryWithSeries dbEntry,
  ) {
    return api.LibraryEntry(
      id: dbEntry.libraryEntry.id,
      state: dbEntry.libraryEntry.state,
      note: dbEntry.libraryEntry.note,
      progressChapter: dbEntry.libraryEntry.progressChapter,
      progressVolume: dbEntry.libraryEntry.progressVolume,
      numberOfRereads: dbEntry.libraryEntry.numberOfRereads,
      rating: dbEntry.libraryEntry.rating,
      priority: dbEntry.libraryEntry.priority,
      startDate: dbEntry.libraryEntry.startDate,
      finishDate: dbEntry.libraryEntry.finishDate,
      readLink: dbEntry.libraryEntry.readLink,
      isPrivate: dbEntry.libraryEntry.isPrivate,
      listIds: _decodeListIds(dbEntry.libraryEntry.listIdsJson),
      series: seriesFromDb(dbEntry.series),
    );
  }

  static api.LibraryEntry ownedEntryFromDb(db.OwnedEntryWithSeries dbEntry) {
    final metadata = dbEntry.series;
    num? tracking(double? value) =>
        value == null || value.truncateToDouble() != value
        ? value
        : value.toInt();
    return api.LibraryEntry(
      id: dbEntry.entry.id,
      state: dbEntry.entry.state,
      note: dbEntry.entry.note,
      progressChapter: tracking(dbEntry.entry.progressChapter),
      progressVolume: tracking(dbEntry.entry.progressVolume),
      numberOfRereads: tracking(dbEntry.entry.numberOfRereads),
      rating: tracking(dbEntry.entry.rating),
      priority: dbEntry.entry.priority,
      startDate: dbEntry.entry.startDate,
      finishDate: dbEntry.entry.finishDate,
      readLink: dbEntry.entry.readLink,
      isPrivate: dbEntry.entry.isPrivate,
      listIds: _decodeListIds(dbEntry.entry.listIdsJson),
      createdAt: dbEntry.entry.createdAt,
      updatedAt: dbEntry.entry.updatedAt,
      series:
          metadata == null ||
              metadata.title.isEmpty ||
              metadata.state == 'merged' ||
              metadata.state == 'deleted'
          ? api.Series.catalogueReference(dbEntry.entry.seriesId)
          : seriesFromDb(metadata),
    );
  }

  static api.Series seriesFromDb(db.SeriesTableData dbSeries) {
    final source = _decodeJsonObject(dbSeries.source);

    final titlesData = _decodeJsonObject(dbSeries.secondaryTitles);
    final titles = api.SeriesTitle.parse(titlesData?['titles']);
    final aliases = titlesData == null
        ? _decodeStringArray(dbSeries.secondaryTitles)
        : (titlesData['aliases'] as List? ?? const [])
              .whereType<String>()
              .toList();
    return api.Series(
      id: dbSeries.id,
      state: dbSeries.state ?? '',
      mergedWith: dbSeries.mergedWith,
      title: dbSeries.title,
      nativeTitle: dbSeries.nativeTitle ?? '',
      romanizedTitle: dbSeries.romanizedTitle ?? '',
      secondaryTitles: aliases,
      titles: titles,
      completeTitles: titlesData?['complete_titles'] == true,
      coverProvided: titlesData?['cover_provided'] == true,
      ratingProvided: dbSeries.rating != null,
      canonicalUrl: titlesData?['canonical_url'] as String?,
      coverUrl: dbSeries.coverUrl,
      rawCoverUrl: dbSeries.coverUrl,
      authors: _decodeStringArray(dbSeries.authors),
      artists: _decodeStringArray(dbSeries.artists),
      description: dbSeries.description,
      year: dbSeries.year ?? '',
      published: _decodeJsonObject(dbSeries.published),
      status: dbSeries.status ?? '',
      isLicensed: dbSeries.isLicensed ?? '',
      hasAnime: dbSeries.hasAnime ?? '',
      anime: _decodeJsonObject(dbSeries.anime),
      contentRating: dbSeries.contentRating ?? '',
      type: dbSeries.type ?? '',
      rating: dbSeries.rating ?? '',
      finalVolume: dbSeries.finalVolume ?? '',
      totalChapters: dbSeries.totalChapters ?? '',
      links: _decodeList(dbSeries.links),
      publishers: _decodeStringArray(dbSeries.publishers),
      genres: _decodeStringArray(dbSeries.genres),
      tags: _decodeStringArray(dbSeries.tags),
      lastUpdated: dbSeries.lastUpdated ?? '',
      relationships: _decodeJsonObject(dbSeries.relationships),
      source: source,
    );
  }
}
