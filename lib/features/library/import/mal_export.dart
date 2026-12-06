import 'dart:convert';
import 'dart:typed_data';

import 'package:mangabaka_app/features/library/models/library_entry.dart';

typedef MalExport = ({
  Uint8List bytes,
  int exported,
  int excluded,
  int omittedFields,
});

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
  var omittedFields = 0;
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

    num? fullProgress(num? value) {
      if (value == null) return null;
      if (!value.isFinite || value < 0) {
        omittedFields++;
        return null;
      }
      if (value != value.truncate()) omittedFields++;
      return value.truncate();
    }

    field('manga_mangadb_id', id);
    field('manga_title', entry.series.title);
    field('my_status', status);
    field('my_read_chapters', fullProgress(entry.progressChapter));
    field('my_read_volumes', fullProgress(entry.progressVolume));
    field('my_times_read', fullProgress(entry.numberOfRereads));
    field('my_rereadingg', entry.state == 'rereading' ? 1 : 0);
    final score = entry.rating;
    if (score != null && score.isFinite && score >= 0 && score <= 100) {
      final converted = (score / 10).round().clamp(1, 10);
      if (converted * 10 != score) omittedFields++;
      field('my_score', converted);
    }
    field('my_start_date', entry.startDate);
    field('my_finish_date', entry.finishDate);
    field('update_on_import', 0);
    if (entry.note?.isNotEmpty == true) omittedFields++;
    if (entry.priority != null) omittedFields++;
    if (private) omittedFields++;
    if (entry.listIds?.isNotEmpty == true) omittedFields++;
    if (entry.readLink?.isNotEmpty == true) omittedFields++;
    output.writeln('  </manga>');
  }
  output.writeln('</myanimelist>');
  return (
    bytes: Uint8List.fromList(utf8.encode(output.toString())),
    exported: exported,
    excluded: excluded,
    omittedFields: omittedFields,
  );
}

int? _malId(LibraryEntry entry) {
  final source = entry.series.source?['my_anime_list'];
  if (source is! Map) return null;
  final id = int.tryParse(source['id']?.toString() ?? '');
  return id != null && id > 0 && id <= 2147483647 ? id : null;
}
