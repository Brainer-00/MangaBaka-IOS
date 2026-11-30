import 'package:mangabaka_app/features/series/models/series.dart';

/// One of the user's top genres, from their taste profile.
///
/// [tagId] is what `/v2/series/search?tag=` takes; [affinity] orders the
/// genres (higher is a stronger fit) and is not shown to the user.
class TopGenre {
  final int tagId;
  final String name;
  final double affinity;

  const TopGenre({
    required this.tagId,
    required this.name,
    required this.affinity,
  });

  /// Parses an item of the `results` array. Null marks an unusable record.
  static TopGenre? tryParse(Object? item) {
    if (item is! Map) return null;
    final id = item['tag_id'];
    final name = item['tag_name'];
    final score = item['affinity_score'];
    if (id is! int ||
        id < 1 ||
        id > 2147483647 ||
        name is! String ||
        name.trim().isEmpty ||
        score is! num ||
        !score.isFinite) {
      return null;
    }
    return TopGenre(tagId: id, name: name.trim(), affinity: score.toDouble());
  }
}

/// A "Top in {genre}" rail: the genre and its best-rated series.
class TopGenreRail {
  final TopGenre genre;
  final List<Series> series;

  const TopGenreRail(this.genre, this.series);
}
