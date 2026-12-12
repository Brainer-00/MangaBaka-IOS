import 'dart:convert';

import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';

/// The shapes of list the importer understands.
enum ImportFormat {
  /// Work out the format from the text itself.
  auto,

  /// One title per line.
  plain,

  /// Rows with a title column, and optionally a status column.
  csv,

  /// A JSON array of titles or of objects carrying one.
  json,

  /// A MyAnimeList manga export (`<myanimelist><manga>…`).
  myAnimeList,

  /// A Manga-Updates JSON list export.
  mangaUpdates,

  /// A MangaBaka JSON backup file.
  mangaBaka,
}

/// One title read from an import source, with the state its source gave it, if
/// any.
typedef ImportReference = ({String source, String id});

enum ImportTrackingField {
  chapter('progress_chapter', 'chapters'),
  volume('progress_volume', 'volumes'),
  rating('rating', 'transfer_review_rating'),
  rereads('number_of_rereads', 'rereads'),
  start('start_date', 'transfer_map_start'),
  finish('finish_date', 'transfer_map_finish'),
  priority('priority', 'transfer_map_priority'),
  note('note', 'transfer_review_notes', sensitive: true),
  readLink('read_link', 'transfer_read_link', sensitive: true);

  const ImportTrackingField(this.key, this.label, {this.sensitive = false});

  final String key;
  final String label;
  final bool sensitive;
}

class ImportTracking {
  const ImportTracking({
    this.chapter,
    this.volume,
    this.rating,
    this.rereads,
    this.start,
    this.finish,
    this.note,
    this.readLink,
    this.priority,
    this.isPrivate,
    this.invalid = const {},
  });

  factory ImportTracking.fromFields(Map<dynamic, dynamic> fields) {
    final invalid = <String>{};
    T? field<T>(String key, T? Function(Object?) parse) {
      final raw = fields[key];
      if (raw == null) return null;
      final value = parse(raw);
      if (value == null) invalid.add(key);
      return value;
    }

    num? number(String key, int limit, {int minimum = 0, bool whole = false}) =>
        field(key, (raw) {
          final value = num.tryParse(raw.toString());
          return value != null &&
                  value.isFinite &&
                  value >= minimum &&
                  value <= limit &&
                  (!whole || value == value.truncate())
              ? (whole ? value.toInt() : value)
              : null;
        });

    String? date(String key) => field(
      key,
      (raw) => raw is String && LibraryEntryDraft.isValidDate(raw) ? raw : null,
    );

    final start = date('start_date');
    var finish = date('finish_date');
    if (start != null && finish != null && finish.compareTo(start) < 0) {
      invalid.add('finish_date');
      finish = null;
    }
    return ImportTracking(
      chapter: number('progress_chapter', 10000),
      volume: number('progress_volume', 10000),
      rating: number('rating', 100, whole: true),
      rereads: number('number_of_rereads', 1000, whole: true),
      start: start,
      finish: finish,
      note: field('note', (raw) => raw is String ? raw : null),
      readLink: field('read_link', transferableLink),
      priority: number('priority', 30, minimum: 10, whole: true),
      isPrivate: field('is_private', (raw) => raw is bool ? raw : null),
      invalid: Set.unmodifiable(invalid),
    );
  }

  final num? chapter, volume, rating, rereads, priority;
  final String? start, finish, note, readLink;
  final bool? isPrivate;
  final Set<String> invalid;

  Object? valueOf(ImportTrackingField field) => switch (field) {
    ImportTrackingField.chapter => chapter,
    ImportTrackingField.volume => volume,
    ImportTrackingField.rating => rating,
    ImportTrackingField.rereads => rereads,
    ImportTrackingField.start => start,
    ImportTrackingField.finish => finish,
    ImportTrackingField.priority => priority,
    ImportTrackingField.note => note,
    ImportTrackingField.readLink => readLink,
  };

  static String? transferableLink(Object? raw) {
    if (raw is! String || RegExp(r'\s').hasMatch(raw)) return null;
    final url = Uri.tryParse(raw);
    return url != null &&
            (url.scheme == 'https' || url.scheme == 'http') &&
            url.host.isNotEmpty &&
            !url.authority.contains('@')
        ? url.toString()
        : null;
  }
}

class ImportEntry {
  final String title;

  /// A MangaBaka library state (`reading`, `completed`, …), or null when the
  /// source did not say or said something unrecognisable.
  final String? state;

  final ImportTracking? tracking;
  final ImportReference? reference;
  final List<ImportReference> alternateReferences;
  final Set<String> sourceLists;

  const ImportEntry(
    this.title, {
    this.state,
    this.tracking,
    this.reference,
    this.alternateReferences = const [],
    this.sourceLists = const {},
  });

  @override
  bool operator ==(Object other) =>
      other is ImportEntry && other.title == title && other.state == state;

  @override
  int get hashCode => Object.hash(title, state);

  @override
  String toString() => 'ImportEntry($title, $state)';
}

/// Reads import text in any [ImportFormat] into titles.
///
/// Parsing never throws: text that does not fit the chosen format yields
/// whatever titles could be read, usually none, and the caller shows "0 titles
/// found". A wrong guess is better shown than raised.
abstract final class ImportParser {
  /// Longest list accepted. Each title is a request, so an accidental paste of
  /// a whole document should not become hundreds of them.
  static const int maxTitles = 200;
  static const int maxReviewTitles = 5000;

  /// Guesses the format of [text].
  static ImportFormat detect(String text, {String? fileName}) {
    final trimmed = text.trimLeft();
    if (trimmed.isEmpty) return ImportFormat.plain;

    if (trimmed.startsWith('<') && trimmed.contains('<manga')) {
      return ImportFormat.myAnimeList;
    }
    // Only if it actually parses: "[Oshi no Ko]" is a title, not a JSON array.
    if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          if (decoded.containsKey('schema_version') ||
              (decoded.containsKey('entries') && decoded['entries'] is List)) {
            return ImportFormat.mangaBaka;
          }
        } else if (decoded is List && decoded.isNotEmpty) {
          final first = decoded.first;
          if (first is Map) {
            if (first.containsKey('titles') ||
                (first.containsKey('entry') && first.containsKey('source'))) {
              return ImportFormat.mangaBaka;
            }
            if (first.containsKey('id') && first.containsKey('title')) {
              return ImportFormat.mangaUpdates;
            }
          }
        }
        return ImportFormat.json;
      } catch (_) {}
    }

    // CSV only when the first line looks like a header naming a title column;
    // a plain list whose titles happen to contain commas must stay plain.
    final header = _splitCsvLine(
      trimmed.split(RegExp(r'\r?\n')).first,
    ).map((c) => c.trim().toLowerCase()).toList();
    if (header.length > 1 && header.any(_titleColumns.contains)) {
      return ImportFormat.csv;
    }
    return ImportFormat.plain;
  }

  /// Whether [format] can carry a per-title state.
  static bool carriesStates(ImportFormat format) =>
      format != ImportFormat.plain;

  static List<ImportEntry> parse(
    String text, {
    ImportFormat format = ImportFormat.auto,
    bool useStates = true,
    String? fileName,
    bool rejectOversized = false,
    int titleLimit = maxTitles,
  }) {
    final resolved = format == ImportFormat.auto
        ? detect(text, fileName: fileName)
        : format;
    final entries = switch (resolved) {
      ImportFormat.myAnimeList => _parseMyAnimeList(text),
      ImportFormat.mangaUpdates => _parseMangaUpdates(text, fileName: fileName),
      ImportFormat.mangaBaka => _parseMangaBaka(text),
      ImportFormat.json => _parseJson(text),
      ImportFormat.csv => _parseCsv(text),
      _ => _parsePlain(text),
    };
    return _clean(
      entries,
      useStates: useStates,
      rejectOversized: rejectOversized,
      titleLimit: titleLimit,
    );
  }

  /// Drops blanks and repeats (case-insensitively, keeping the first), strips
  /// the states when they are not wanted, and applies [maxTitles].
  static List<ImportEntry> _clean(
    List<ImportEntry> entries, {
    required bool useStates,
    required bool rejectOversized,
    required int titleLimit,
  }) {
    final seen = <String>{};
    final result = <ImportEntry>[];
    for (final entry in entries) {
      final title = entry.title.trim();
      if (title.isEmpty) continue;
      final reference = entry.reference;
      final key = reference == null
          ? title.toLowerCase()
          : '${reference.source}:${reference.id}';
      if (!seen.add(key)) continue;
      if (result.length >= titleLimit) {
        if (rejectOversized) {
          throw const FormatException('Import title limit exceeded');
        }
        break;
      }
      result.add(
        ImportEntry(
          title,
          state: useStates ? entry.state : null,
          tracking: entry.tracking,
          reference: reference,
          alternateReferences: entry.alternateReferences,
          sourceLists: entry.sourceLists,
        ),
      );
    }
    return result;
  }

  // ─── Plain ───────────────────────────────────────────────────────────────

  /// One per line, list markers ("1.", "-", "*") removed.
  static List<ImportEntry> _parsePlain(String text) {
    final marker = RegExp(r'^\s*(?:[-*•]+|\d+[.)])\s+');
    return [
      for (final line in text.split(RegExp(r'\r?\n')))
        ImportEntry(line.replaceFirst(marker, '')),
    ];
  }

  // ─── CSV ─────────────────────────────────────────────────────────────────

  static const _titleColumns = {
    'title',
    'name',
    'series',
    'series_title',
    'manga',
    'manga_title',
  };
  static const _stateColumns = {'status', 'state', 'my_status', 'list'};

  static List<ImportEntry> _parseCsv(String text) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .where((l) => l.trim().isNotEmpty)
        .toList();
    if (lines.isEmpty) return const [];

    final header = _splitCsvLine(
      lines.first,
    ).map((c) => c.trim().toLowerCase()).toList();
    var titleIndex = header.indexWhere(_titleColumns.contains);
    final stateIndex = header.indexWhere(_stateColumns.contains);

    // No recognisable header: the whole file is data, titles in column one.
    final hasHeader = titleIndex != -1;
    if (!hasHeader) titleIndex = 0;

    final entries = <ImportEntry>[];
    for (final line in lines.skip(hasHeader ? 1 : 0)) {
      final cells = _splitCsvLine(line);
      if (titleIndex >= cells.length) continue;
      entries.add(
        ImportEntry(
          cells[titleIndex],
          state: stateIndex != -1 && stateIndex < cells.length
              ? mapStatus(cells[stateIndex])
              : null,
        ),
      );
    }
    return entries;
  }

  /// Splits one CSV line, honouring double-quoted cells and `""` escapes.
  static List<String> _splitCsvLine(String line) {
    final cells = <String>[];
    final buffer = StringBuffer();
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (quoted) {
        if (ch == '"') {
          if (i + 1 < line.length && line[i + 1] == '"') {
            buffer.write('"');
            i++;
          } else {
            quoted = false;
          }
        } else {
          buffer.write(ch);
        }
      } else if (ch == '"') {
        quoted = true;
      } else if (ch == ',') {
        cells.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(ch);
      }
    }
    cells.add(buffer.toString());
    return cells;
  }

  // ─── JSON ────────────────────────────────────────────────────────────────

  static const _jsonTitleKeys = [
    'title',
    'name',
    'series_title',
    'manga_title',
    'series',
  ];
  static const _jsonStateKeys = ['status', 'state', 'my_status', 'list'];

  static List<ImportEntry> _parseJson(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return const [];
    }

    // An object wrapping the list: {"list": [...]}, {"entries": [...]}.
    final Object? root = decoded is Map
        ? decoded.values.firstWhere((v) => v is List, orElse: () => null)
        : decoded;
    if (root is! List) return const [];

    final entries = <ImportEntry>[];
    for (final item in root) {
      if (item is String) {
        entries.add(ImportEntry(item));
      } else if (item is Map) {
        final title = _firstString(item, _jsonTitleKeys);
        if (title == null) continue;
        final status = _firstString(item, _jsonStateKeys);
        entries.add(
          ImportEntry(
            title,
            state: status == null ? null : mapStatus(status),
            tracking: ImportTracking.fromFields(item),
            reference:
                _reference('mangabaka', item['mangabaka_id']) ??
                _reference(item['source'], item['source_id']),
            alternateReferences: switch (item['alternate_sources']) {
              final List sources => List.unmodifiable([
                for (final source in sources.whereType<Map>().take(3))
                  ?_reference(source['source'], source['source_id']),
              ]),
              _ => const [],
            },
            sourceLists: switch (item['source_lists']) {
              final List lists => Set.unmodifiable(
                lists.whereType<String>().where(
                  (name) => name.trim().isNotEmpty,
                ),
              ),
              _ => const {},
            },
          ),
        );
      }
    }
    return entries;
  }

  static String? _firstString(Map<dynamic, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.trim().isNotEmpty) return value;
    }
    return null;
  }

  // ─── Manga-Updates ───────────────────────────────────────────────────────

  static List<ImportEntry> _parseMangaUpdates(String text, {String? fileName}) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return const [];
    }
    if (decoded is! List) return const [];

    String? stateFromFile;
    if (fileName != null) {
      final name = fileName.toLowerCase();
      if (name.contains('_id0_')) {
        stateFromFile = 'reading';
      } else if (name.contains('_id1_')) {
        stateFromFile = 'plan_to_read';
      } else if (name.contains('_id2_')) {
        stateFromFile = 'completed';
      } else if (name.contains('_id3_')) {
        stateFromFile = 'dropped';
      } else if (name.contains('_id4_')) {
        stateFromFile = 'paused';
      }
    }

    final entries = <ImportEntry>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      final title = item['title']?.toString();
      if (title == null || title.trim().isEmpty) continue;
      final status = item['status']?.toString();
      final state =
          stateFromFile ?? (status != null ? mapStatus(status) : null);
      entries.add(
        ImportEntry(
          title,
          state: state,
          reference: _reference('manga-updates', item['id']),
        ),
      );
    }
    return entries;
  }

  // ─── MangaBaka Backup ─────────────────────────────────────────────────────

  static List<ImportEntry> _parseMangaBaka(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return const [];
    }

    final List<dynamic> rawEntries;
    if (decoded is Map && decoded['entries'] is List) {
      rawEntries = decoded['entries'] as List<dynamic>;
    } else if (decoded is List) {
      rawEntries = decoded;
    } else {
      return const [];
    }

    final entries = <ImportEntry>[];
    for (final item in rawEntries) {
      if (item is! Map) continue;
      String? title;
      final titles = item['titles'];
      if (titles is Map) {
        title = (titles['primary'] ?? titles['romanized'] ?? titles['native'])
            ?.toString();
      }
      title ??= item['title']?.toString() ?? item['name']?.toString();
      if (title == null || title.trim().isEmpty) continue;

      String? state;
      final entryObj = item['entry'];
      if (entryObj is Map && entryObj['state'] != null) {
        state = mapStatus(entryObj['state'].toString());
      }
      state ??= item['state'] != null
          ? mapStatus(item['state'].toString())
          : null;

      entries.add(ImportEntry(title, state: state));
    }
    return entries;
  }

  // ─── MyAnimeList ─────────────────────────────────────────────────────────

  static List<ImportEntry> _parseMyAnimeList(String text) {
    if (RegExp(
      r'<!\s*(?:DOCTYPE|ENTITY)',
      caseSensitive: false,
    ).hasMatch(text)) {
      return const [];
    }
    final block = RegExp(r'<manga>(.*?)</manga>', dotAll: true);
    final entries = <ImportEntry>[];
    for (final match in block.allMatches(text)) {
      final body = match.group(1) ?? '';
      final title = _xmlField(body, 'manga_title');
      if (title == null) continue;
      final status = _xmlField(body, 'my_status');
      final score = int.tryParse(_xmlField(body, 'my_score') ?? '');
      entries.add(
        ImportEntry(
          title,
          state: _xmlField(body, 'my_rereadingg') == '1'
              ? 'rereading'
              : status == null
              ? null
              : mapStatus(status),
          reference: _reference(
            'my-anime-list',
            _xmlField(body, 'manga_mangadb_id'),
          ),
          tracking: ImportTracking.fromFields({
            'progress_chapter': _xmlField(body, 'my_read_chapters'),
            'progress_volume': _xmlField(body, 'my_read_volumes'),
            'rating': score != null && score > 0 && score <= 10
                ? score * 10
                : null,
            'number_of_rereads': _xmlField(body, 'my_times_read'),
            'start_date': _xmlField(body, 'my_start_date'),
            'finish_date': _xmlField(body, 'my_finish_date'),
            'note': _xmlField(body, 'my_comments'),
          }),
        ),
      );
    }
    return entries;
  }

  static ImportReference? _reference(Object? platform, Object? rawId) {
    if (platform is! String || rawId == null) return null;
    final provider = platform.trim().toLowerCase().replaceAll('_', '-');
    final id = rawId.toString().trim();
    final valid = switch (provider) {
      'mangabaka' =>
        RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(id) &&
            int.parse(id) <= 2147483647,
      'anilist' ||
      'my-anime-list' ||
      'kitsu' => RegExp(r'^[1-9][0-9]{0,14}$').hasMatch(id),
      'manga-updates' => RegExp(r'^[a-z0-9]{1,32}$').hasMatch(id),
      'anime-planet' => RegExp(r'^[a-z0-9][a-z0-9-]{0,199}$').hasMatch(id),
      _ => false,
    };
    return valid ? (source: provider, id: id) : null;
  }

  static String? _xmlField(String body, String tag) {
    final match = RegExp(
      '<$tag>\\s*(?:<!\\[CDATA\\[(.*?)\\]\\]>|(.*?))\\s*</$tag>',
      dotAll: true,
    ).firstMatch(body);
    if (match == null) return null;
    final raw = match.group(1) ?? match.group(2);
    return raw == null ? null : _unescapeXml(raw.trim());
  }

  static String _unescapeXml(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');

  // ─── Status mapping ──────────────────────────────────────────────────────

  /// Maps a status as other trackers write it to a MangaBaka library state, or
  /// null when it is not one we recognise (the row then takes the state the
  /// user picked).
  static String? mapStatus(String status) {
    switch (status.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '')) {
      case 'reading':
      case 'current':
      case 'currentlyreading':
        return 'reading';
      case 'completed':
      case 'complete':
      case 'finished':
        return 'completed';
      case 'onhold':
      case 'paused':
        return 'paused';
      case 'dropped':
        return 'dropped';
      case 'plantoread':
      case 'planned':
      case 'planning':
        return 'plan_to_read';
      case 'rereading':
      case 'repeating':
        return 'rereading';
      case 'considering':
        return 'considering';
    }
    return null;
  }
}
