import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:http/http.dart' as http;
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';

/// Something went wrong reading an import source. [key] is a localization key.
class ImportSourceException implements Exception {
  final String key;

  const ImportSourceException(this.key);

  @override
  String toString() => 'ImportSourceException($key)';
}

/// Turns the bytes of an import file into the text the parser reads.
///
/// Most sources are already text. Two are not: a MyAnimeList export is usually
/// downloaded gzipped (`.xml.gz`), and a Mihon backup (`.tachibk`, or
/// `.proto.gz`) is a gzipped protobuf. Both are unwrapped here, so the text box
/// always shows what will be imported — for a Mihon backup, its titles.
abstract final class ImportFileReader {
  /// Import sources larger than 16 MiB are not needed for the supported title
  /// count and are rejected before parsing or decompression.
  static const int maxSourceBytes = 16 * 1024 * 1024;

  /// Gzip output is capped at 32 MiB while it is decoded to prevent compressed
  /// input from causing an unbounded allocation.
  static const int maxDecompressedBytes = 32 * 1024 * 1024;

  static const int _gzipInputChunkBytes = 64 * 1024;

  static String readText(Uint8List bytes, {bool requireMihonBackup = false}) {
    if (bytes.length > maxSourceBytes) {
      throw const ImportSourceException('import_file_failed');
    }

    var data = bytes;
    if (data.length > 2 && data[0] == 0x1f && data[1] == 0x8b) {
      try {
        data = _decodeGzip(data);
      } catch (_) {
        throw const ImportSourceException('import_file_failed');
      }
    }

    // Text if it decodes strictly as UTF-8 and holds no control bytes;
    // otherwise it can only be a protobuf backup.
    if (!requireMihonBackup) {
      try {
        final text = utf8.decode(data);
        if (!text.codeUnits.any((c) => c == 0)) return text;
      } on FormatException {
        // Some general-purpose entry points also accept a Mihon backup.
      }
    }

    final titles = MihonBackup.titles(data);
    if (titles.isEmpty) throw const ImportSourceException('import_file_failed');
    return titles.join('\n');
  }

  static Uint8List _decodeGzip(Uint8List data) {
    // A complete gzip member needs a 10-byte header and 8-byte trailer. Dart's
    // chunked decoder otherwise accepts some shorter prefixes as empty output.
    if (data.length < 18) throw const FormatException('truncated gzip');

    final output = _BoundedByteSink(maxDecompressedBytes);
    final decoder = gzip.decoder.startChunkedConversion(output);
    for (var offset = 0; offset < data.length; offset += _gzipInputChunkBytes) {
      final end = offset + _gzipInputChunkBytes < data.length
          ? offset + _gzipInputChunkBytes
          : data.length;
      decoder.add(Uint8List.sublistView(data, offset, end));
    }
    decoder.close();

    final trailerOffset = data.length - 8;
    final expectedChecksum = _uint32LittleEndian(data, trailerOffset);
    final expectedLength = _uint32LittleEndian(data, trailerOffset + 4);
    final decoded = output.takeBytes();
    if (expectedLength > decoded.length) {
      throw const FormatException('invalid gzip trailer');
    }
    final finalMember = Uint8List.sublistView(
      decoded,
      decoded.length - expectedLength,
    );
    if (finalMember.length != expectedLength ||
        _crc32(finalMember) != expectedChecksum) {
      throw const FormatException('invalid gzip trailer');
    }
    return decoded;
  }

  static int _uint32LittleEndian(Uint8List data, int offset) {
    return data[offset] |
        data[offset + 1] << 8 |
        data[offset + 2] << 16 |
        data[offset + 3] << 24;
  }
}

/// Rejects an oversized import before invoking the platform file read, while
/// retaining [ImportFileReader.readText]'s internal bound as defense in depth.
Future<String> readBoundedImportFile({
  required int declaredSize,
  required Future<Uint8List> Function() readBytes,
  bool requireMihonBackup = false,
}) async {
  if (declaredSize > ImportFileReader.maxSourceBytes) {
    throw const ImportSourceException('import_file_failed');
  }
  final bytes = await readBytes();
  if (bytes.length > ImportFileReader.maxSourceBytes) {
    throw const ImportSourceException('import_file_failed');
  }
  final compressed = bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
  return bytes.length >= 64 * 1024 || compressed
      ? compute(_readFile, (
          bytes,
          requireMihonBackup,
        ), debugLabel: 'library-import-file')
      : _readFile((bytes, requireMihonBackup));
}

String _readFile((Uint8List, bool) input) =>
    ImportFileReader.readText(input.$1, requireMihonBackup: input.$2);

final List<int> _gzipCrc32Table = List<int>.generate(256, (value) {
  var crc = value;
  for (var bit = 0; bit < 8; bit++) {
    crc = (crc & 1) == 1 ? 0xedb88320 ^ (crc >> 1) : crc >> 1;
  }
  return crc;
}, growable: false);

int _crc32(Uint8List data) {
  var crc = 0xffffffff;
  for (final byte in data) {
    crc = _gzipCrc32Table[(crc ^ byte) & 0xff] ^ (crc >> 8);
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

final class _BoundedByteSink implements Sink<List<int>> {
  final int _maxBytes;
  final BytesBuilder _builder = BytesBuilder(copy: false);
  var _length = 0;

  _BoundedByteSink(this._maxBytes);

  @override
  void add(List<int> data) {
    if (data.length > _maxBytes - _length) {
      throw const FormatException('decoded import exceeds size limit');
    }
    _builder.add(data);
    _length += data.length;
  }

  @override
  void close() {}

  Uint8List takeBytes() => _builder.takeBytes();
}

/// Reads the manga titles out of a Mihon (or Tachiyomi) backup.
///
/// A backup is a protobuf `Backup` whose repeated field 1 is a `BackupManga`,
/// and a `BackupManga`'s field 3 is its title. Only that path is read, by hand:
/// it is two field numbers, not worth a protobuf dependency, and unknown fields
/// (of which a backup has many, and more with every release) are skipped by
/// their wire type.
abstract final class MihonBackup {
  static const int _backupMangaField = 1;
  static const int _titleField = 3;

  static List<String> titles(Uint8List data) {
    final titles = <String>[];
    try {
      for (final field in _fields(data)) {
        if (field.number != _backupMangaField || field.bytes == null) continue;
        for (final inner in _fields(field.bytes!)) {
          if (inner.number == _titleField && inner.bytes != null) {
            final title = utf8.decode(inner.bytes!, allowMalformed: true);
            if (title.trim().isNotEmpty) titles.add(title);
          }
        }
      }
    } on FormatException {
      // A truncated backup can look valid until its final record. Reject the
      // whole acquisition so incomplete results aren't presented as a backup.
      throw const ImportSourceException('import_file_failed');
    }
    return titles;
  }

  static Iterable<_Field> _fields(Uint8List data) sync* {
    var i = 0;

    int varint() {
      var result = 0;
      var shift = 0;
      while (true) {
        if (i >= data.length || shift > 63) {
          throw const FormatException('bad varint');
        }
        final b = data[i++];
        result |= (b & 0x7f) << shift;
        if (b & 0x80 == 0) return result;
        shift += 7;
      }
    }

    while (i < data.length) {
      final tag = varint();
      final number = tag >> 3;
      switch (tag & 7) {
        case 0:
          varint();
          yield _Field(number, null);
        case 1:
          if (i + 8 > data.length) {
            throw const FormatException('truncated fixed64');
          }
          i += 8;
          yield _Field(number, null);
        case 2:
          final length = varint();
          if (length < 0 || i + length > data.length) {
            throw const FormatException('bad length');
          }
          yield _Field(number, Uint8List.sublistView(data, i, i + length));
          i += length;
        case 5:
          if (i + 4 > data.length) {
            throw const FormatException('truncated fixed32');
          }
          i += 4;
          yield _Field(number, null);
        default:
          throw const FormatException('unsupported wire type');
      }
    }
  }
}

class _Field {
  final int number;

  /// The payload of a length-delimited field; null for the fixed-size kinds.
  final Uint8List? bytes;

  const _Field(this.number, this.bytes);
}

typedef AniListViewer = ({int id, String name, String? avatar});

/// A validated manga collection with the identity reported by AniList.
class AniListImportSource {
  AniListImportSource({
    required this.userId,
    required this.username,
    required Iterable<ImportEntry> entries,
  }) : entries = List.unmodifiable(entries);

  final int userId;
  final String username;
  final List<ImportEntry> entries;
}

class AniListImporter {
  static final Uri _endpoint = Uri.parse('https://graphql.anilist.co');
  static final _limits = RateLimitCoordinator(
    fallbackDelay: const Duration(minutes: 1),
  );
  static bool _requestActive = false;
  static const _pageSize = 100;
  static const _maxPages = 64;

  static const String _query = r'''
query ($user: String!, $chunk: Int!, $size: Int!) {
  MediaListCollection(userName: $user, type: MANGA, chunk: $chunk, perChunk: $size) {
    hasNextChunk
    user { id name }
    lists { name isCustomList entries {
      status score(format: POINT_100) progress progressVolumes repeat notes private
      startedAt { year month day }
      completedAt { year month day }
      media { id title { romaji english } }
    } }
  }
}''';

  static const _viewerQuery = 'query { Viewer { id name avatar { medium } } }';
  final http.Client _client;
  final RateLimitCoordinator _rateLimits;

  AniListImporter({http.Client? client, RateLimitCoordinator? rateLimits})
    : _client = client ?? http.Client(),
      _rateLimits = rateLimits ?? _limits;

  Duration get remainingCooldown => _rateLimits.remainingCooldown;

  Future<AniListImportSource> fetch(
    String username, {
    bool Function()? current,
  }) async {
    final name = username.trim();
    if (name.isEmpty) throw const ImportSourceException('import_user_empty');

    return _fetchCollection(name, current: current);
  }

  Future<AniListViewer> viewer(String token) async =>
      _viewerFrom(_decode(await _send(_viewerQuery, {}, token: token)));

  Future<AniListImportSource> fetchAccount(
    String token,
    AniListViewer viewer, {
    bool Function()? current,
  }) => _fetchCollection(
    viewer.id,
    token: token,
    knownName: viewer.name,
    current: current,
  );

  Future<AniListImportSource> _fetchCollection(
    Object user, {
    String? token,
    String? knownName,
    bool Function()? current,
  }) async {
    // Verify the token's viewer on every private collection response.
    final query = token == null
        ? _query
        : _query
              .replaceFirst(
                'MediaListCollection(userName:',
                'Viewer { id name avatar { medium } }\n  MediaListCollection(userId:',
              )
              .replaceFirst(r'$user: String!', r'$user: Int!');
    final rows = <int, Map<String, Object?>>{};
    final memberships = <int, Set<String>>{};
    int? owner = user is int ? user : null;
    var username = knownName ?? user.toString();
    void checkCurrent() {
      if (current?.call() == false) {
        throw const ImportSourceException('import_source_cancelled');
      }
    }

    for (var chunk = 1; chunk <= _maxPages; chunk++) {
      checkCurrent();
      final body = await _send(query, {
        'user': user,
        'chunk': chunk,
        'size': _pageSize,
      }, token: token);
      checkCurrent();
      final decoded = _decode(body);
      if (token != null && _viewerFrom(decoded).id != user) {
        throw const ImportSourceException('anilist_reconnect_required');
      }
      final collection = _collection(decoded);
      final next = collection['hasNextChunk'];
      final profile = collection['user'];
      final id = profile is Map ? profile['id'] : null;
      if (next is! bool ||
          id is! int ||
          id <= 0 ||
          owner != null && owner != id) {
        throw const ImportSourceException('anilist_incomplete');
      }
      owner = id;
      final name = profile is Map ? profile['name'] : null;
      if (name is String && name.trim().isNotEmpty) {
        username = name;
      }
      for (final (id, list, row) in _readRows(collection, requireId: true)) {
        final previous = rows.putIfAbsent(id!, () => row);
        if (previous.length != row.length ||
            !row.entries.every((field) => previous[field.key] == field.value)) {
          // Chunks are not a snapshot. Require a fresh user-initiated read if
          // the same entry changed while the list was loading.
          throw const ImportSourceException('anilist_incomplete');
        }
        if (rows.length > ImportParser.maxReviewTitles) {
          throw const ImportSourceException('anilist_collection_limit');
        }
        if (list != null) (memberships[id] ??= {}).add(list);
      }
      if (!next) {
        return AniListImportSource(
          userId: owner,
          username: username,
          entries: rows.entries.map((row) {
            final fields = row.value;
            return ImportEntry(
              fields['title'] as String,
              state: ImportParser.mapStatus(fields['status'] as String),
              tracking: ImportTracking.fromFields(fields),
              reference: (source: 'anilist', id: row.key.toString()),
              sourceLists: Set.unmodifiable(memberships[row.key] ?? const {}),
            );
          }),
        );
      }
    }
    throw const ImportSourceException('anilist_collection_limit');
  }

  static AniListViewer _viewerFrom(Object? decoded) {
    final data = decoded is Map ? decoded['data'] : null;
    final viewer = data is Map ? data['Viewer'] : null;
    if (viewer is! Map ||
        viewer['id'] is! int ||
        viewer['name'] is! String ||
        (viewer['name'] as String).trim().isEmpty) {
      throw const ImportSourceException('anilist_reconnect_required');
    }
    final avatar = viewer['avatar'];
    final image = avatar is Map && avatar['medium'] is String
        ? Uri.tryParse(avatar['medium'] as String)
        : null;
    return (
      id: viewer['id'] as int,
      name: viewer['name'] as String,
      avatar: image?.scheme == 'https' && image?.host == 's4.anilist.co'
          ? image.toString()
          : null,
    );
  }

  Future<String> _send(
    String query,
    Map<String, Object> variables, {
    String? token,
  }) async {
    if (_rateLimits.isCoolingDown || _requestActive) {
      throw const ImportSourceException('anilist_limited');
    }
    _requestActive = true;
    try {
      final request = http.Request('POST', _endpoint)
        ..followRedirects = false
        ..headers.addAll(const {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        })
        ..body = jsonEncode({'query': query, 'variables': variables});
      if (token != null) request.headers['Authorization'] = 'Bearer $token';
      final response = await _boundedResponse(
        request,
      ).timeout(const Duration(seconds: 20));
      final headers = response.headers;
      if (response.statusCode == 429 ||
          headers['x-ratelimit-remaining'] == '0') {
        final reset = int.tryParse(headers['x-ratelimit-reset'] ?? '');
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final providerWait = reset == null || reset <= now
            ? null
            : '${reset - now}';
        final retryAfter = RateLimitCoordinator.retryAfterHeader(headers);
        if (retryAfter != null) _rateLimits.updateFromRetryAfter(retryAfter);
        _rateLimits.updateFromRetryAfter(providerWait ?? retryAfter);
        if (response.statusCode == 429) {
          throw const ImportSourceException('anilist_limited');
        }
      }
      if (response.statusCode == 401 ||
          token != null && response.statusCode == 403) {
        throw const ImportSourceException('anilist_reconnect_required');
      }
      if (response.statusCode == 403) {
        throw const ImportSourceException('anilist_private_library');
      }
      if (response.statusCode == 404) {
        throw const ImportSourceException('import_user_not_found');
      }
      if (response.statusCode != 200) {
        throw const ImportSourceException('import_source_unreachable');
      }
      return utf8.decode(response.bodyBytes);
    } on ImportSourceException {
      rethrow;
    } catch (_) {
      throw const ImportSourceException('import_source_unreachable');
    } finally {
      _requestActive = false;
    }
  }

  Future<http.Response> _boundedResponse(http.Request request) async {
    final response = await _client.send(request);
    final sink = _BoundedByteSink(ImportFileReader.maxDecompressedBytes);
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
      }
    } on FormatException {
      throw const ImportSourceException('transfer_limit');
    }
    return http.Response.bytes(
      sink.takeBytes(),
      response.statusCode,
      headers: response.headers,
    );
  }

  static Object? _decode(String body) {
    final Object? result;
    try {
      result = jsonDecode(body);
    } catch (_) {
      throw const ImportSourceException('import_source_unreachable');
    }
    final errors = result is Map ? result['errors'] : null;
    if (errors != null && (errors is! List || errors.isNotEmpty)) {
      if (result is Map && result['data'] == null && errors is List) {
        final codes = errors
            .whereType<Map>()
            .map((error) => error['status'])
            .toSet();
        if (codes.length == 1) {
          final reason = switch (codes.single) {
            401 => 'anilist_reconnect_required',
            403 => 'anilist_private_library',
            404 => 'import_user_not_found',
            _ => 'anilist_incomplete',
          };
          throw ImportSourceException(reason);
        }
      }
      throw const ImportSourceException('anilist_incomplete');
    }
    return result;
  }

  static Map _collection(Object? decoded) {
    final data = decoded is Map ? decoded['data'] : null;
    final collection = data is Map ? data['MediaListCollection'] : null;
    if (collection == null) {
      throw const ImportSourceException('import_user_not_found');
    }
    if (collection is! Map || collection['lists'] is! List) {
      throw const ImportSourceException('anilist_incomplete');
    }
    return collection;
  }

  /// Converts an already complete AniList response body into importer JSON.
  static String entriesJson(String body) {
    final collection = _collection(_decode(body));
    if (collection['hasNextChunk'] == true) {
      throw const ImportSourceException('transfer_limit');
    }
    final seen = <int>{};
    return jsonEncode([
      for (final (id, _, row) in _readRows(collection, requireId: false))
        if (id == null || seen.add(id)) row,
    ]);
  }

  static Iterable<(int?, String?, Map<String, Object?>)> _readRows(
    Map collection, {
    required bool requireId,
  }) sync* {
    String? date(Object? raw) {
      if (raw is! Map ||
          raw['year'] is! int ||
          raw['month'] is! int ||
          raw['day'] is! int) {
        return null;
      }
      return "${raw['year']}-${raw['month'].toString().padLeft(2, '0')}-${raw['day'].toString().padLeft(2, '0')}";
    }

    for (final list in collection['lists'] as List) {
      final entries = list is Map ? list['entries'] : null;
      if (entries is! List) {
        throw const ImportSourceException('anilist_incomplete');
      }
      final custom = list['isCustomList'] == true;
      final name = list['name'];
      if (custom && (name is! String || name.trim().isEmpty)) {
        throw const ImportSourceException('anilist_incomplete');
      }
      for (final entry in entries) {
        final media = entry is Map ? entry['media'] : null;
        final titles = media is Map ? media['title'] : null;
        final title = titles is Map
            ? titles['romaji'] ?? titles['english']
            : null;
        final rawId = media is Map ? media['id'] : null;
        final id = rawId is int && rawId > 0 ? rawId : null;
        if (entry is! Map ||
            title is! String ||
            title.trim().isEmpty ||
            (requireId && id == null)) {
          throw const ImportSourceException('anilist_incomplete');
        }
        final score = entry['score'];
        yield (
          id,
          custom ? name as String : null,
          {
            'title': title,
            'status': entry['status']?.toString() ?? '',
            if (id != null) ...{'source': 'anilist', 'source_id': id},
            if (entry['progress'] is num) 'progress_chapter': entry['progress'],
            if (entry['progressVolumes'] is num)
              'progress_volume': entry['progressVolumes'],
            if (score is num && score > 0 && score <= 100)
              'rating': score.round().clamp(1, 100),
            if (entry['repeat'] is num) 'number_of_rereads': entry['repeat'],
            if (entry['notes'] is String) 'note': entry['notes'],
            if (entry['private'] is bool) 'is_private': entry['private'],
            'start_date': ?date(entry['startedAt']),
            'finish_date': ?date(entry['completedAt']),
          },
        );
      }
    }
  }

  void dispose() => _client.close();
}
