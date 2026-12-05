import 'package:mangabaka_app/features/series/models/series.dart';

enum MixPopularity { off, light, balanced, strong }

enum MixSort { bestMatch, mostPopular, leastPopular, highestRated, lowestRated }

typedef MixRanking = ({
  double? score,
  double? cosine,
  List<int> sharedTagIds,
  List<int> matchedSeedIds,
  num? popularityRank,
});

/// Result from /v1/series/mix endpoint
class MixResult {
  final List<Series> series;
  final List<MixDnaTag> dna;
  final int seedCount;
  final int? nextPage;
  final int? total;
  final Map<String, MixRanking> ranking;

  const MixResult({
    required this.series,
    required this.dna,
    required this.seedCount,
    this.nextPage,
    this.total,
    this.ranking = const {},
  });
}

/// A single weighted tag from the DNA array in the mix response
class MixDnaTag {
  final int tagId;
  final String name;
  final double weight;

  const MixDnaTag({
    required this.tagId,
    required this.name,
    required this.weight,
  });

  factory MixDnaTag.fromJson(Map<String, dynamic> json) {
    final id = json['tag_id'];
    final name = json['name'];
    final weight = json['weight'];
    return MixDnaTag(
      tagId: id is num && id.isFinite && id == id.truncate() ? id.toInt() : 0,
      name: name is String ? name.trim() : '',
      weight: weight is num ? weight.toDouble() : 0,
    );
  }
}
