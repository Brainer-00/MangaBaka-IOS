import 'dart:math';

import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

/// A set of preferences learned from the current Library snapshot. Multiple
/// groups let an occasional interest contribute without diluting stronger ones.
class DiscoveryTaste {
  DiscoveryTaste(Iterable<LibraryEntry> entries, Set<String> ratings) {
    for (final entry in entries) {
      final series = entry.series;
      if (series.state != 'active' ||
          series.mergedWith != null ||
          !ratings.contains(series.contentRating)) {
        continue;
      }
      final score = entry.rating;
      double weight = switch (entry.state) {
        'reading' || 'rereading' || 'completed' => 1,
        'paused' => .25,
        _ => .10,
      };
      if ((entry.progressChapter ?? 0) > 0 || (entry.progressVolume ?? 0) > 0) {
        weight += .3;
      }
      if (score != null && score.isFinite && score >= 65 && score <= 100) {
        weight += (score - 60) / 40;
      }
      if (weight <= .25) continue;
      final key =
          '${series.type}:${series.genres.firstOrNull?.toLowerCase() ?? ''}';
      final group = _groups.putIfAbsent(key, () => _TasteGroup());
      for (final trait in _traits(series)) {
        group.weights.update(
          trait,
          (value) => value + weight,
          ifAbsent: () => weight,
        );
      }
      group.weight += weight;
      final id = int.tryParse(series.id);
      // Public Mix requests must never contain a private Library seed.
      if (entry.isPrivate == false &&
          id != null &&
          id > 0 &&
          id <= 2147483647) {
        group.seeds.add((id: id, weight: weight));
      }
    }
  }

  final _groups = <String, _TasteGroup>{};

  static Set<String> _traits(Series series) => {
    for (final genre in series.genres.take(8)) 'genre:${genre.toLowerCase()}',
    for (final tag in series.tags.take(12)) 'tag:${tag.toLowerCase()}',
    for (final author in series.authors.take(3))
      'author:${author.toLowerCase()}',
    for (final artist in series.artists.take(3))
      'artist:${artist.toLowerCase()}',
    if (series.type.isNotEmpty) 'type:${series.type}',
  };

  int affinity(Series series) {
    var best = 0.0;
    final traits = _traits(series);
    for (final group in _groups.values) {
      final match = traits.fold(
        0.0,
        (sum, trait) => sum + (group.weights[trait] ?? 0),
      );
      best = max(best, match / group.weight);
    }
    return (best * 5).round().clamp(0, 25);
  }

  List<int> seeds(Random random, {int? cluster}) {
    final usable = [
      for (final group in _groups.values)
        if (group.seeds.isNotEmpty) group,
    ];
    if (usable.isEmpty) return const [];
    final group =
        usable[(cluster ?? random.nextInt(usable.length)) % usable.length];
    final seeds = group.seeds.toList()
      ..sort((a, b) => b.weight.compareTo(a.weight));
    final start = random.nextInt(min(4, seeds.length));
    return [
      ...seeds.skip(start),
      ...seeds.take(start),
    ].take(4).map((seed) => seed.id).toSet().toList();
  }
}

class _TasteGroup {
  final weights = <String, double>{};
  final seeds = <({int id, double weight})>[];
  double weight = 0;
}
