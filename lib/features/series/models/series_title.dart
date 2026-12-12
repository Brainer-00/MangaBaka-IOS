class SeriesTitle {
  const SeriesTitle(this.text, this.language, this.traits, this.primary);

  final String text;
  final String language;
  final Set<String> traits;
  final bool primary;

  int get rank => primary
      ? 0
      : traits.contains('official')
      ? 1
      : traits.contains('native')
      ? 2
      : traits.contains('alternative')
      ? 3
      : 4;

  bool get romanized => language.endsWith('-latn');

  static List<SeriesTitle> parse(Object? raw) {
    if (raw is! List) return const [];
    return List.unmodifiable([
      for (final row in raw.whereType<Map>())
        if (row['title'] case final String title when title.trim().isNotEmpty)
          SeriesTitle(
            title,
            _language(row['language']),
            Set.unmodifiable(
              row['traits'] is List
                  ? (row['traits'] as List).whereType<String>()
                  : const <String>[],
            ),
            row['is_primary'] == true,
          ),
    ]);
  }

  static String _language(Object? value) {
    final language = value is String ? value.trim().toLowerCase() : 'unknown';
    if (language.endsWith('-ro')) {
      return '${language.substring(0, language.length - 3)}-latn';
    }
    return language;
  }

  static List<SeriesTitle> reconcile(
    List<SeriesTitle> previous,
    List<SeriesTitle> incoming, {
    required bool complete,
  }) {
    final languages = incoming.map((title) => title.language).toSet();
    final preferred = {
      for (final language in languages)
        best(incoming.where((title) => title.language == language))!,
    };
    final merged = <(String, String), SeriesTitle>{};
    for (final title in [if (!complete) ...previous, ...incoming]) {
      final key = (title.language, title.text);
      final traits = {...?merged[key]?.traits, ...title.traits};
      final primary = complete
          ? title.primary || merged[key]?.primary == true
          : languages.contains(title.language)
          ? preferred.any(
              (item) =>
                  item.language == title.language && item.text == title.text,
            )
          : title.primary;
      merged[key] = SeriesTitle(
        title.text,
        title.language,
        Set.unmodifiable(traits),
        primary,
      );
    }
    return List.unmodifiable(merged.values);
  }

  Map<String, Object> toJson() => {
    'title': text,
    'language': language,
    'traits': traits.toList(),
    'is_primary': primary,
  };

  static SeriesTitle? best(Iterable<SeriesTitle> titles) {
    SeriesTitle? best;
    for (final title in titles) {
      if (best == null ||
          title.rank < best.rank ||
          (title.rank == best.rank && title.text.compareTo(best.text) < 0)) {
        best = title;
      }
    }
    return best;
  }

  static String? nativeLanguage(String media) => switch (media) {
    'manga' || 'novel' => 'ja',
    'manhwa' => 'ko',
    'manhua' => 'zh',
    'oel' => 'en',
    _ => null,
  };

  static String? resolve(
    List<SeriesTitle> titles,
    String media,
    List<String> priorities,
  ) {
    final native = nativeLanguage(media);
    final languages = <String>{
      for (final code in priorities)
        ...switch (code) {
          '_native' => native == null ? ['ja', 'ko', 'zh', 'en'] : [native],
          '_romanized' =>
            native == null
                ? ['ja-latn', 'ko-latn', 'zh-latn']
                : native == 'en'
                ? []
                : ['$native-latn'],
          _ => [code.toLowerCase()],
        },
    };
    for (final language in languages) {
      final match = best(titles.where((title) => title.language == language));
      if (match != null) return match.text;
    }
    return (best(titles.where((title) => title.traits.contains('native'))) ??
            best(titles))
        ?.text;
  }
}

final _aliasSeparators = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);

/// Preserves native scripts and combining marks while treating spacing and
/// punctuation as separators.
String normalizeSeriesAlias(String value) =>
    value.toLowerCase().replaceAll(_aliasSeparators, ' ').trim();
