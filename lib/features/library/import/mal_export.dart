import 'dart:convert';
import 'dart:typed_data';

import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';

typedef MalExport = ({
  Uint8List bytes,
  int exported,
  int excluded,
  int omittedFields,
  Map<String, int> fieldLoss,
});

/// Portable tracking rows. Optional memberships use names rather than private
/// account IDs, so the destination can review and map them explicitly.
MalExport encodePortableLibrary(
  Iterable<LibraryEntry> entries, {
  required bool includePrivate,
  bool includeReadLinks = false,
  Map<int, String> listNames = const {},
}) {
  final rows = <Map<String, Object?>>[];
  var excluded = 0;
  final lost = <String, int>{};
  void omit(String field) =>
      lost.update(field, (count) => count + 1, ifAbsent: () => 1);
  for (final entry in entries) {
    if ((!includePrivate && entry.isPrivate != false) ||
        entry.series.isInactive ||
        entry.series.isCatalogueReference) {
      excluded++;
      continue;
    }
    final mal = _malId(entry);
    final aniList = _numericSourceId(entry, 'anilist');
    final id = mal ?? aniList;
    final memberships = entry.listIds ?? const [];
    final names = memberships.map((id) => listNames[id]).nonNulls.toSet();
    if (memberships.any((id) => !listNames.containsKey(id))) {
      omit('transfer_review_lists');
    }
    final link = includeReadLinks
        ? ImportTracking.transferableLink(entry.readLink)
        : null;
    if (link == null && entry.readLink?.isNotEmpty == true) {
      omit('transfer_read_link');
    }
    final start = _dateForExport(entry.startDate, 'transfer_map_start', omit);
    final finish = _dateForExport(
      entry.finishDate,
      'transfer_map_finish',
      omit,
    );
    rows.add({
      'title': entry.series.preferredTitle,
      if (int.tryParse(entry.series.id) case final int id when id > 0)
        'mangabaka_id': id,
      if (id != null) ...{
        'source': mal != null ? 'my-anime-list' : 'anilist',
        'source_id': id,
      },
      'status': entry.state,
      'progress_chapter': ?entry.progressChapter,
      'progress_volume': ?entry.progressVolume,
      'number_of_rereads': ?entry.numberOfRereads,
      'start_date': ?start,
      'finish_date': ?finish,
      'rating': ?entry.rating,
      'priority': ?entry.priority,
      'is_private': ?entry.isPrivate,
      'note': ?entry.note,
      'read_link': ?link,
      if (names.isNotEmpty) 'source_lists': names.toList(),
    });
  }
  return (
    bytes: Uint8List.fromList(utf8.encode(jsonEncode(rows))),
    exported: rows.length,
    excluded: excluded,
    omittedFields: lost.values.fold(0, (sum, count) => sum + count),
    fieldLoss: Map.unmodifiable(lost),
  );
}

/// MyAnimeList's XML list format. Unknown IDs or unmappable statuses are
/// reported as omitted. No owner identity, notes or private list names leave here.
MalExport encodeMyAnimeList(
  Iterable<LibraryEntry> entries, {
  required bool includePrivate,
}) {
  final output = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>\n<myanimelist>\n',
  );
  output.writeln('  <myinfo><user_export_type>2</user_export_type></myinfo>');
  const escape = HtmlEscape(HtmlEscapeMode.element);
  var exported = 0;
  var excluded = 0;
  final lost = <String, int>{};
  void omit(String field) =>
      lost.update(field, (count) => count + 1, ifAbsent: () => 1);
  final ids = <int>{};
  for (final entry in entries) {
    final id = _malId(entry);
    final status = switch (entry.state) {
      'reading' || 'rereading' => 'Reading',
      'completed' => 'Completed',
      'paused' => 'On-Hold',
      'dropped' => 'Dropped',
      'plan_to_read' => 'Plan to Read',
      _ => null,
    };
    final private = entry.isPrivate != false;
    if ((!includePrivate && private) ||
        id == null ||
        status == null ||
        !ids.add(id)) {
      excluded++;
      continue;
    }
    exported++;
    output.writeln('  <manga>');
    void field(String tag, Object? content) {
      if (content == null) return;
      final clean = content.toString().replaceAll(
        RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]'),
        '',
      );
      output.writeln('    <$tag>${escape.convert(clean)}</$tag>');
    }

    num? fullProgress(String key, num? value) {
      if (value == null) return null;
      if (!value.isFinite || value < 0) {
        omit(key);
        return null;
      }
      if (value != value.truncate()) omit(key);
      return value.truncate();
    }

    field('manga_mangadb_id', id);
    field('manga_title', entry.series.title);
    field('my_status', status);
    field('my_read_chapters', fullProgress('chapters', entry.progressChapter));
    field('my_read_volumes', fullProgress('volumes', entry.progressVolume));
    field('my_times_read', fullProgress('rereads', entry.numberOfRereads));
    field('my_rereadingg', entry.state == 'rereading' ? 1 : 0);
    final score = entry.rating;
    if (score != null && score.isFinite && score > 0 && score <= 100) {
      final converted = (score / 10).round().clamp(1, 10);
      if (converted * 10 != score) omit('transfer_review_rating');
      field('my_score', converted);
    } else if (score != null && score != 0) {
      omit('transfer_review_rating');
    }
    field(
      'my_start_date',
      _dateForExport(entry.startDate, 'transfer_map_start', omit),
    );
    field(
      'my_finish_date',
      _dateForExport(entry.finishDate, 'transfer_map_finish', omit),
    );
    field('update_on_import', 0);
    if (entry.note?.isNotEmpty == true) omit('transfer_review_notes');
    if (entry.priority != null) omit('transfer_map_priority');
    if (private) omit('transfer_review_privacy');
    if (entry.listIds?.isNotEmpty == true) omit('transfer_review_lists');
    if (entry.readLink?.isNotEmpty == true) omit('transfer_read_link');
    output.writeln('  </manga>');
  }
  output.writeln('</myanimelist>');
  return (
    bytes: Uint8List.fromList(utf8.encode(output.toString())),
    exported: exported,
    excluded: excluded,
    omittedFields: lost.values.fold(0, (sum, count) => sum + count),
    fieldLoss: Map.unmodifiable(lost),
  );
}

int? _malId(LibraryEntry entry) => _numericSourceId(entry, 'my_anime_list');

int? _numericSourceId(LibraryEntry entry, String provider) {
  final source = entry.series.source?[provider];
  if (source is! Map) return null;
  final id = int.tryParse(source['id']?.toString() ?? '');
  return id != null && id > 0 && id <= 2147483647 ? id : null;
}

String? _dateForExport(
  String? value,
  String field,
  void Function(String) omit,
) {
  if (value == null) return null;
  if (value.length >= 10 && (value.length == 10 || value[10] == 'T')) {
    final day = value.substring(0, 10);
    if (LibraryEntryDraft.isValidDate(day)) return day;
  }
  omit(field);
  return null;
}
