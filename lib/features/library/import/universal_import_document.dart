import 'dart:convert';

import 'package:mangabaka_app/features/library/import/import_parser.dart';

/// Flat fields are the common case for exports. JSON objects are selected by
/// key and CSV columns by their header. Unknown fields stay out of the import.
class UniversalImportDocument {
  const UniversalImportDocument(this.columns, this.rows);

  final List<String> columns;
  final List<Map<String, Object?>> rows;

  static UniversalImportDocument parse(String text) {
    final clean = text.trim().replaceFirst('\uFEFF', '');
    if (clean.startsWith('[') || clean.startsWith('{')) {
      final json = jsonDecode(clean);
      final rows = json is Map
          ? json.values.whereType<List>().firstOrNull
          : json;
      if (rows is! List ||
          rows.isEmpty ||
          rows.length > ImportParser.maxReviewTitles ||
          rows.any((row) => row is! Map<String, dynamic>)) {
        throw const FormatException('Expected a bounded list of JSON objects');
      }
      final objects = rows.cast<Map<String, Object?>>();
      final keys = {for (final row in objects) ...row.keys};
      if (keys.isEmpty || keys.length > 100) {
        throw const FormatException('Too many JSON fields');
      }
      return UniversalImportDocument(keys.toList(), objects);
    }

    final firstLine = clean.split(RegExp(r'\r?\n')).first;
    final separators = <String, int>{',': 0, ';': 0, '\t': 0};
    var quoted = false;
    for (final char in firstLine.split('')) {
      if (char == '"') quoted = !quoted;
      if (!quoted && separators.containsKey(char)) {
        separators.update(char, (count) => count + 1);
      }
    }
    final ranked = separators.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final delimiter = ranked.first.key;
    final records = _csv(clean, delimiter);
    if (records.length < 2) {
      throw const FormatException('Expected headings and rows');
    }
    final columns = records.first.map((value) => value.trim()).toList();
    if (columns.isEmpty ||
        columns.any((value) => value.isEmpty) ||
        columns.toSet().length != columns.length) {
      throw const FormatException('Use unique, nonempty CSV headings');
    }
    final rows = <Map<String, Object?>>[];
    for (final row in records.skip(1)) {
      if (row.length != columns.length) {
        throw const FormatException('Uneven CSV columns');
      }
      rows.add(Map.fromIterables(columns, row));
    }
    return UniversalImportDocument(columns, rows);
  }

  static List<List<String>> _csv(String text, String delimiter) {
    final records = <List<String>>[];
    var record = <String>[];
    var value = StringBuffer();
    var inside = false;
    var closed = false;
    void column() {
      record.add(value.toString());
      if (record.length > 100) {
        throw const FormatException('Too many CSV columns');
      }
      value = StringBuffer();
      closed = false;
    }

    void row() {
      column();
      if (record.any((item) => item.trim().isNotEmpty)) records.add(record);
      if (records.length > ImportParser.maxReviewTitles + 1) {
        throw const FormatException('Too many CSV rows');
      }
      record = <String>[];
    }

    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (inside) {
        if (char == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            value.write('"');
            i++;
          } else {
            inside = false;
            closed = true;
          }
        } else {
          value.write(char);
        }
      } else if (char == delimiter) {
        column();
      } else if (char == '\r' || char == '\n') {
        if (char == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        row();
      } else if (char == '"' && value.isEmpty && !closed) {
        inside = true;
      } else if (closed || char == '"') {
        throw const FormatException('Invalid CSV quoting');
      } else {
        value.write(char);
      }
    }
    if (inside) throw const FormatException('Unclosed quoted CSV field');
    row();
    return records;
  }

  List<Map<String, Object?>> normalize(Map<String, String> mapping) {
    final title = mapping['title'];
    if (title == null || !columns.contains(title)) {
      throw const FormatException('Choose a title field');
    }
    final normalized = <Map<String, Object?>>[];
    for (final row in rows) {
      final value = row[title];
      if (value is! String || value.trim().isEmpty) {
        throw const FormatException('One or more mapped titles are missing');
      }
      final fields = <String, Object?>{
        for (final field in mapping.entries)
          if (row[field.value] != null &&
              row[field.value].toString().trim().isNotEmpty)
            field.key: row[field.value],
      };
      if (fields['is_private'] is String) {
        fields['is_private'] = switch ((fields['is_private'] as String)
            .trim()
            .toLowerCase()) {
          'true' || '1' || 'yes' => true,
          'false' || '0' || 'no' => false,
          _ => throw const FormatException('Unrecognised privacy value'),
        };
      }
      normalized.add(fields);
    }
    return normalized;
  }

  /// Import explicit external identities and tracking columns. A generic ID,
  /// numeric status or unlabelled score may use ComicK's own scale.
  List<ImportEntry> comicKEntries() {
    final separators = RegExp('[^a-z0-9]');
    final numericId = RegExp(r'^[1-9][0-9]{0,14}$');
    final mangaUpdatesId = RegExp(r'^[a-z0-9]{1,32}$');
    final output = <Map<String, Object?>>[];
    for (final row in rows) {
      final fields = {
        for (final cell in row.entries)
          cell.key.toLowerCase().replaceAll(separators, ''): cell.value,
      };
      String? cell(List<String> keys) => keys
          .map((key) => fields[key]?.toString().trim())
          .nonNulls
          .where((value) => value.isNotEmpty)
          .firstOrNull;
      final title = cell(const ['title', 'mangatitle', 'comictitle']);
      final media = cell(const ['mediatype'])?.toLowerCase();
      if (title == null || media != null && media != 'manga') {
        throw const FormatException('Choose a ComicK manga export with titles');
      }
      final references = <(String, String)>[];
      for (final (provider, keys) in const [
        ('anilist', ['anilistid', 'anilist', 'externalidsanilist']),
        (
          'my-anime-list',
          ['myanimelistid', 'malid', 'myanimelist', 'externalidsmyanimelist'],
        ),
        (
          'manga-updates',
          ['mangaupdatesid', 'mangaupdates', 'externalidsmangaupdates'],
        ),
      ]) {
        final id = cell(keys);
        final pattern = provider == 'manga-updates'
            ? mangaUpdatesId
            : numericId;
        if (id != null && pattern.hasMatch(id)) {
          references.add((provider, id));
        }
      }
      final privacy = cell(const ['isprivate', 'private']);
      output.add({
        'title': title,
        'status': cell(const ['statusname', 'readingstatus', 'status']),
        if (references.firstOrNull case final reference?) ...{
          'source': reference.$1,
          'source_id': reference.$2,
        },
        if (references.length > 1)
          'alternate_sources': [
            for (final (source, id) in references.skip(1))
              {'source': source, 'source_id': id},
          ],
        'progress_chapter': cell(const [
          'progresschapter',
          'readchapter',
          'chapter',
        ]),
        'progress_volume': cell(const [
          'progressvolume',
          'readvolume',
          'volume',
        ]),
        'rating': cell(const ['rating100', 'score100']),
        'start_date': cell(const ['startdate']),
        'finish_date': cell(const ['finishdate']),
        'number_of_rereads': cell(const ['numberofrereads', 'rereads']),
        'note': fields['note'] ?? fields['notes'],
        'is_private': switch (privacy?.toLowerCase()) {
          'true' || 'yes' || '1' => true,
          'false' || 'no' || '0' => false,
          _ => privacy,
        },
      });
    }
    return ImportParser.parse(
      jsonEncode(output),
      format: ImportFormat.json,
      rejectOversized: true,
      titleLimit: ImportParser.maxReviewTitles,
    );
  }
}
