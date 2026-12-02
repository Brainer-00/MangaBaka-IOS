class RecommendationReason {
  const RecommendationReason({
    required this.type,
    required this.topTags,
    required this.suppressedTags,
    required this.seedIds,
  });

  factory RecommendationReason.fromJson(Map json) {
    List<({String name, String? weight})> tags(Object? value) => [
      if (value is List)
        for (final tag in value.whereType<Map>())
          if ((tag['id'], tag['name']) case (
            int _,
            final String name,
          ) when name.trim().isNotEmpty)
            (
              name: name,
              weight: tag['weight'] is String ? tag['weight'] as String : null,
            ),
    ];
    final seeds = json['reason_seeds'];
    return RecommendationReason(
      type: json['reason_type']?.toString(),
      topTags: tags(json['top_tags']),
      suppressedTags: tags(json['suppressed_tags']),
      seedIds: [
        if (seeds is List)
          for (final seed in seeds.whereType<Map>())
            if (seed['id'] case final int id when id > 0 && id <= 2147483647)
              '$id',
      ],
    );
  }

  final String? type;
  final List<({String name, String? weight})> topTags, suppressedTags;
  final List<String> seedIds;
}
