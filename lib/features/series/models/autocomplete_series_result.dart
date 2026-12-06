import 'series.dart';

/// Lightweight model for autocomplete search results.
/// Only parses the fields needed for the dropdown display (thumbnail + title),
/// keeping it separate from the full [Series] model to avoid unnecessary parsing.
class AutocompleteSeriesResult {
  final int id;
  final String title;
  final String thumbnailUrl;
  final String type;
  final int? year;
  final List<String> genres;
  final List<String> allTitles;
  final String contentRating;

  const AutocompleteSeriesResult({
    required this.id,
    required this.title,
    required this.thumbnailUrl,
    this.type = '',
    this.year,
    this.genres = const [],
    this.allTitles = const [],
    this.contentRating = '',
  });

  factory AutocompleteSeriesResult.fromJson(Map<String, dynamic> json) {
    final series = Series.fromJson(json);
    final displayTitle = series.preferredTitle;
    final allTitlesList = series.aliases.toSet().toList();

    // Extract thumbnail: use x150 cover variant for small display
    String thumbnail = '';
    final cover = json['cover'];
    if (cover is Map) {
      final x150 = cover['x150'];
      if (x150 is Map && x150['x1'] is String) {
        thumbnail = x150['x1'];
      }
      // Fallback to x350 if x150 is not available
      if (thumbnail.isEmpty) {
        final x350 = cover['x350'];
        if (x350 is Map && x350['x1'] is String) {
          thumbnail = x350['x1'];
        }
      }
    }

    // Extract genres from genres list (legacy field), max 3
    final genresList = <String>[];
    final genres = json['genres'];
    if (genres is List) {
      for (final g in genres.take(3)) {
        if (g is String) genresList.add(g);
      }
    }

    // Extract year from published field
    int? year;
    final published = json['published'];
    if (published is Map) {
      final startDate = published['start_date']?.toString() ?? '';
      if (startDate.length >= 4) {
        year = int.tryParse(startDate.substring(0, 4));
      }
    }
    year ??= json['year'] is int ? json['year'] as int : null;

    return AutocompleteSeriesResult(
      id: (json['id'] is int)
          ? json['id']
          : int.tryParse(json['id']?.toString() ?? '') ?? 0,
      title: displayTitle.isEmpty ? 'Unknown Title' : displayTitle,
      thumbnailUrl: thumbnail.isEmpty ? series.coverUrl : thumbnail,
      type: json['type']?.toString() ?? '',
      year: year,
      genres: genresList,
      allTitles: allTitlesList
          .where((t) => t.isNotEmpty)
          .toSet()
          .toList(), // Deduplicate
      contentRating: json['content_rating']?.toString() ?? '',
    );
  }

  AutocompleteSeriesResult withAuthority(Series series) =>
      AutocompleteSeriesResult(
        id: id,
        title: series.preferredTitle,
        thumbnailUrl: series.coverUrl,
        type: series.type,
        year: int.tryParse(series.year) ?? year,
        genres: series.genres.isEmpty ? genres : series.genres.take(3).toList(),
        allTitles: series.aliases.toSet().toList(),
        contentRating: series.contentRating,
      );

  /// Create from a LibraryEntry-like data structure for local search
  factory AutocompleteSeriesResult.fromLibraryData({
    required int id,
    required String title,
    required String thumbnailUrl,
    String type = '',
    int? year,
    List<String> genres = const [],
    List<String> allTitles = const [],
    String contentRating = '',
  }) {
    return AutocompleteSeriesResult(
      id: id,
      title: title,
      thumbnailUrl: thumbnailUrl,
      type: type,
      year: year,
      genres: genres,
      allTitles: allTitles,
      contentRating: contentRating,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AutocompleteSeriesResult &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'AutocompleteSeriesResult(id: $id, title: $title)';
}
