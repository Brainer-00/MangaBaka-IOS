import 'dart:convert';

import 'library_entry_edit.dart';

final class InvalidLibraryFeedCursor implements Exception {
  const InvalidLibraryFeedCursor();
}

/// A cursor belongs to one account. Only the feed can issue its value.
final class LibraryFeedCursor {
  LibraryFeedCursor.parse(this.value) {
    if (value.isEmpty || value.length > 1024) {
      throw const FormatException('Invalid Library feed cursor');
    }
  }

  final String value;
}

final class LibraryChangesPage {
  const LibraryChangesPage._(this.cursor, this.more, this.changes);

  final LibraryFeedCursor cursor;
  final bool more;
  final List<LibraryChange> changes;

  factory LibraryChangesPage.decode(String body, {required String ownerId}) {
    final envelope = _decodeObject(body);
    final pagination = _object(envelope['pagination']);
    final data = envelope['data'];
    final cursor = pagination['cursor'];
    final more = pagination['more'];
    final limit = pagination['limit'];
    if (envelope['status'] != 200 ||
        data is! List ||
        cursor is! String ||
        more is! bool ||
        limit is! num ||
        !limit.isFinite ||
        limit < 1 ||
        limit > 1000 ||
        limit != limit.truncate()) {
      throw const FormatException('Invalid Library feed page');
    }
    return LibraryChangesPage._(
      LibraryFeedCursor.parse(cursor),
      more,
      List.unmodifiable(
        data.map((item) => LibraryChange.parse(item, ownerId: ownerId)),
      ),
    );
  }

  /// The endpoint guide names this exact 400. The generic 400 schema
  /// supplies no dedicated cursor code, so unknown responses fail closed.
  static bool isInvalidCursor(int status, String body) {
    if (status != 400) return false;
    try {
      final error = _decodeObject(body);
      return error['status'] == 400 &&
          error['code'] == null &&
          error['message'] == 'Invalid cursor: bootstrap again without one';
    } on FormatException {
      return false;
    }
  }
}

sealed class LibraryChange {
  const LibraryChange();

  factory LibraryChange.parse(Object? json, {required String ownerId}) {
    final item = _object(json);
    final type = item['type'];
    final action = item['action'];
    if (type is! String || action is! String) {
      throw const FormatException('Invalid Library feed change');
    }
    if ((type != 'entry' && type != 'list') ||
        (action != 'upsert' && action != 'delete')) {
      return const UnknownLibraryChange();
    }
    final revision = item['revision'];
    if (revision is! num ||
        !revision.isFinite ||
        revision < 0 ||
        revision > 9007199254740991 ||
        revision != revision.truncate()) {
      throw const FormatException('Invalid Library feed revision');
    }
    final record = _object(item['current']);
    return switch ((type, action)) {
      ('entry', 'upsert') => LibraryEntryUpsert(
        LibraryFeedEntry.parse(record, ownerId: ownerId),
      ),
      ('entry', 'delete') => LibraryEntryDelete(_id(record['series_id'])),
      ('list', 'upsert') => LibraryListUpsert(
        _id(record['id']),
        _required<String>(record, 'name'),
        _required<bool>(record, 'is_private'),
      ),
      _ => LibraryListDelete(_id(record['id'])),
    };
  }
}

final class LibraryEntryUpsert extends LibraryChange {
  const LibraryEntryUpsert(this.entry);
  final LibraryFeedEntry entry;
}

final class LibraryEntryDelete extends LibraryChange {
  const LibraryEntryDelete(this.seriesId);
  final int seriesId;
}

final class LibraryListUpsert extends LibraryChange {
  const LibraryListUpsert(this.id, this.name, this.isPrivate);
  final int id;
  final String name;
  final bool isPrivate;
}

final class LibraryListDelete extends LibraryChange {
  const LibraryListDelete(this.id);
  final int id;
}

final class UnknownLibraryChange extends LibraryChange {
  const UnknownLibraryChange();
}

/// Complete feed identity and membership, with optional tracking fields.
/// Null reports no value. Omission stays distinguishable in the feed record
/// and carries no prior value into its replacement.
final class LibraryFeedEntry {
  LibraryFeedEntry._(
    this.id,
    this.seriesId,
    this.listIds,
    this.createdAt,
    this.updatedAt,
    this.state,
    this.note,
    this.readLink,
    this.rating,
    this.priority,
    this.isPrivate,
    this.rereads,
    this.chapter,
    this.volume,
    this.startDate,
    this.finishDate,
  );

  final int id;
  final int seriesId;
  final List<int> listIds;
  final String? createdAt;
  final String? updatedAt;
  final EntryField<String> state, note, readLink, startDate, finishDate;
  final EntryField<num> rating, priority, rereads, chapter, volume;
  final EntryField<bool> isPrivate;

  factory LibraryFeedEntry.parse(
    Map<String, dynamic> record, {
    required String ownerId,
  }) {
    if (record['user_id'] != ownerId) {
      throw const FormatException('Library feed owner mismatch');
    }
    final ids = _required<List>(record, 'list_ids').map(_id).toList();
    return LibraryFeedEntry._(
      _id(record['id']),
      _id(record['series_id']),
      List.unmodifiable(ids),
      _timestamp(record, 'created_at'),
      _timestamp(record, 'updated_at'),
      _field<String>(
        record,
        'state',
        validates: LibraryEntryDraft.states.contains,
      ),
      _field<String>(record, 'note', nullable: true),
      _field<String>(
        record,
        'read_link',
        nullable: true,
        validates: (link) =>
            !RegExp(r'\s').hasMatch(link) &&
            Uri.tryParse(link)?.isAbsolute == true,
      ),
      _number(record, 'rating', 0, 100),
      _number(record, 'priority', 10, 30, nullable: false),
      _field<bool>(record, 'is_private'),
      _number(record, 'number_of_rereads', 0, 1000),
      _number(record, 'progress_chapter', 0, 10000),
      _number(record, 'progress_volume', 0, 10000),
      _field<String>(
        record,
        'start_date',
        nullable: true,
        validates: LibraryEntryDraft.isValidDate,
      ),
      _field<String>(
        record,
        'finish_date',
        nullable: true,
        validates: LibraryEntryDraft.isValidDate,
      ),
    );
  }

  Map<String, Object?> toJson(String ownerId) => {
    'id': id,
    'series_id': seriesId,
    'user_id': ownerId,
    'list_ids': listIds,
    'created_at': createdAt,
    'updated_at': updatedAt,
    for (final field in <String, EntryField<Object>>{
      'state': state,
      'note': note,
      'read_link': readLink,
      'rating': rating,
      'priority': priority,
      'is_private': isPrivate,
      'number_of_rereads': rereads,
      'progress_chapter': chapter,
      'progress_volume': volume,
      'start_date': startDate,
      'finish_date': finishDate,
    }.entries)
      if (field.value.supplied) field.key: field.value.value,
  };
}

Map<String, dynamic> _decodeObject(String body) {
  try {
    return _object(jsonDecode(body));
  } on FormatException {
    // jsonDecode errors can include parts of the body.
    throw const FormatException('Invalid Library feed JSON');
  }
}

Map<String, dynamic> _object(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw const FormatException('Invalid Library feed object');
}

T _required<T>(Map<String, dynamic> value, String key) {
  final field = value[key];
  if (field is T) return field;
  throw FormatException('Invalid Library feed field: $key');
}

int _id(Object? value) {
  if (value is num &&
      value.isFinite &&
      value > 0 &&
      value <= 2147483647 &&
      value == value.truncate()) {
    return value.toInt();
  }
  throw const FormatException('Invalid Library feed ID');
}

String? _timestamp(Map<String, dynamic> record, String key) {
  final value = record[key];
  if (value == null && record.containsKey(key)) return null;
  if (value is String) {
    final match = RegExp(
      r'^(\d{4}-\d{2}-\d{2})[Tt](?:[01]\d|2[0-3]):[0-5]\d:'
      r'[0-5]\d(?:\.\d+)?(?:[Zz]|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
    ).firstMatch(value);
    if (match != null) {
      final day = match[1]!;
      final date = DateTime.tryParse('${day}T00:00:00Z');
      if (date?.toIso8601String().substring(0, 10) == day) return value;
    }
  }
  throw FormatException('Invalid Library feed field: $key');
}

EntryField<T> _field<T>(
  Map<String, dynamic> record,
  String key, {
  bool nullable = false,
  bool Function(T)? validates,
}) {
  if (!record.containsKey(key)) return const EntryField.omitted();
  final value = record[key];
  if (value == null && nullable) return const EntryField.set(null);
  if (value is T && (validates?.call(value) ?? true)) {
    return EntryField.set(value);
  }
  throw FormatException('Invalid Library feed field: $key');
}

EntryField<num> _number(
  Map<String, dynamic> record,
  String key,
  int min,
  int max, {
  bool nullable = true,
}) => _field<num>(
  record,
  key,
  nullable: nullable,
  validates: (number) => number.isFinite && number >= min && number <= max,
);
