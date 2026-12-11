import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stores only a provider reference, a source-title fingerprint and a series ID.
/// Each MangaBaka account has its own bounded collection on this installation.
class ImportCorrectionMemory {
  ImportCorrectionMemory(String ownerId)
    : _key = 'import-corrections-v1.${_fingerprint(ownerId)}';

  static const _capacity = 200;
  final String _key;

  static String _fingerprint(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  static String _sourceKey(ImportReference reference) =>
      '${reference.source}:${reference.id}';

  static String _titleFingerprint(String title) =>
      _fingerprint(title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' '));

  Map<String, String> _read(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw == null || raw.length > 65536) return {};
    try {
      final data = jsonDecode(raw);
      return data is Map<String, dynamic>
          ? {
              for (final entry in data.entries.take(_capacity))
                if (entry.value is String) entry.key: entry.value as String,
            }
          : {};
    } on FormatException {
      return {};
    }
  }

  Future<Map<String, String>> load() async =>
      _read(await SharedPreferences.getInstance());

  static ({bool exists, String? seriesId}) lookup(
    Map<String, String> corrections,
    ImportReference reference,
    String title,
  ) {
    final value = corrections[_sourceKey(reference)];
    final prefix = '${_titleFingerprint(title)}:';
    return (
      exists: value != null,
      seriesId: value != null && value.startsWith(prefix)
          ? value.substring(prefix.length)
          : null,
    );
  }

  Future<bool> update(
    ImportReference reference,
    String title,
    String? seriesId, {
    required bool Function() current,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (!current()) return false;
    final entries = _read(prefs)..remove(_sourceKey(reference));
    if (seriesId != null) {
      entries[_sourceKey(reference)] = '${_titleFingerprint(title)}:$seriesId';
      if (entries.length > _capacity) entries.remove(entries.keys.first);
    }
    return prefs.setString(_key, jsonEncode(entries));
  }
}
