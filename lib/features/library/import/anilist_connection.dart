import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:eirenyu/features/library/import/import_sources.dart';

const _browser = MethodChannel('eirenyu/anilist_auth');
const _keychain = FlutterSecureStorage(
  iOptions: IOSOptions(
    accountName: '${AppConstants.bundleIdentifier}.anilist',
    accessibility: KeychainAccessibility.unlocked_this_device,
  ),
);

class AniListConnection {
  AniListConnection({
    required String ownerId,
    required this.importer,
    Future<String?> Function(String)? authorize,
    Future<String?> Function(String)? read,
    Future<void> Function(String, String?)? save,
    DateTime Function()? now,
  }) : _key = 'anilist.import.v1.${sha256.convert(utf8.encode(ownerId))}',
       _authorize = authorize ?? _authorizeInBrowser,
       _read = read ?? ((key) => _keychain.read(key: key)),
       _save =
           save ?? ((key, value) => _keychain.write(key: key, value: value)),
       _now = now ?? DateTime.now;

  final String _key;
  final AniListImporter importer;
  final Future<String?> Function(String) _authorize;
  final Future<String?> Function(String) _read;
  final Future<void> Function(String, String?) _save;
  final DateTime Function() _now;
  static final _pendingStorage = <String, Future<void>>{};
  String? _token;
  DateTime? _expires;
  AniListViewer? _viewer;
  bool _busy = false;
  int _revision = 0;

  AniListViewer? get account => _viewer;

  /// A fresh installation discards retained AniList credentials in its service.
  static Future<void> clearInstallationCredentials() => _keychain.deleteAll();

  static Future<String?> _authorizeInBrowser(String state) async {
    try {
      return await _browser.invokeMethod<String>('authorize', state);
    } on PlatformException catch (error) {
      throw ImportSourceException(switch (error.code) {
        'unavailable' => 'anilist_browser_unavailable',
        'invalid_callback' => 'anilist_invalid_callback',
        _ => 'anilist_auth_failed',
      });
    }
  }

  static Future<void> cancelBrowser() async {
    try {
      await _browser.invokeMethod<void>('cancel');
    } on PlatformException {
      // Credentials are accepted only while the originating transfer is current.
    } on MissingPluginException {
      // Desktop supports the public username route independently.
    }
  }

  Future<void> restore({required bool Function() current}) async {
    final revision = _revision;
    bool valid() => revision == _revision && current();
    await _pendingStorage[_key];
    if (!valid()) return;
    final raw = await _read(_key);
    if (raw == null || !valid()) return;
    final saved = jsonDecode(raw);
    if (saved is! Map ||
        saved['token'] is! String ||
        saved['expiry'] is! String ||
        saved['viewer'] is! int) {
      throw const ImportSourceException('anilist_reconnect_required');
    }
    final expiry = DateTime.tryParse(saved['expiry'] as String);
    final token = saved['token'] as String;
    if (expiry == null || !expiry.isAfter(_now())) {
      throw const ImportSourceException('anilist_reconnect_required');
    }
    final verified = await importer.viewer(token);
    if (!valid()) return;
    if (verified.id != saved['viewer']) {
      throw const ImportSourceException('anilist_reconnect_required');
    }
    _token = token;
    _expires = expiry;
    _viewer = verified;
  }

  Future<void> connect({required bool Function() current}) async {
    if (_busy) return;
    _busy = true;
    final revision = ++_revision;
    bool valid() => revision == _revision && current();
    try {
      final random = Random.secure();
      final state = base64Url.encode(
        List.generate(32, (_) => random.nextInt(256)),
      );
      final callback = await _authorize(state);
      if (callback == null || !valid()) return;
      final (token, expiry) = parseRedirect(callback, state, _now());
      final verified = await importer.viewer(token);
      if (!valid()) return;
      await _store(() async {
        if (!valid()) return;
        final previous = await _read(_key);
        if (!valid()) return;
        await _save(
          _key,
          jsonEncode({
            'token': token,
            'expiry': expiry.toUtc().toIso8601String(),
            'viewer': verified.id,
          }),
        );
        if (!valid()) {
          await _save(_key, previous);
          return;
        }
        _token = token;
        _expires = expiry;
        _viewer = verified;
      });
    } finally {
      _busy = false;
    }
  }

  Future<void> disconnect() {
    _revision++;
    _token = null;
    _expires = null;
    _viewer = null;
    return _store(() => _save(_key, null));
  }

  Future<void> _store(Future<void> Function() operation) async {
    final pending = _pendingStorage[_key] ?? Future<void>.value();
    final write = pending.then((_) => operation());
    final settled = write.then<void>((_) {}, onError: (Object _) {});
    _pendingStorage[_key] = settled;
    try {
      await write;
    } finally {
      if (identical(_pendingStorage[_key], settled)) {
        _pendingStorage.remove(_key);
      }
    }
  }

  Future<AniListImportSource> loadLibrary({bool Function()? current}) async {
    final token = _token;
    final viewer = _viewer;
    if (token == null || viewer == null || _expires?.isAfter(_now()) != true) {
      throw const ImportSourceException('anilist_reconnect_required');
    }
    final revision = _revision;
    return importer.fetchAccount(
      token,
      viewer,
      current: () => revision == _revision && current?.call() != false,
    );
  }

  static (String, DateTime) parseRedirect(
    String callback,
    String state,
    DateTime now,
  ) {
    final redirect = Uri.tryParse(callback);
    if (redirect == null ||
        redirect.scheme != AppConstants.bundleIdentifier ||
        redirect.authority != 'anilistredirect' ||
        redirect.path.isNotEmpty ||
        redirect.hasQuery ||
        !redirect.hasFragment) {
      throw const ImportSourceException('anilist_invalid_callback');
    }
    return parseCallback(redirect.fragment, state, now);
  }

  static (String, DateTime) parseCallback(
    String fragment,
    String state,
    DateTime now,
  ) {
    const failure = ImportSourceException('anilist_auth_failed');
    try {
      final values = Uri(query: fragment).queryParametersAll;
      String? single(String key) {
        final entries = values[key];
        if (entries == null) return null;
        if (entries.length != 1) throw failure;
        return entries.single;
      }

      if (single('state') != state) throw failure;
      if (single('error') case final providerError?) {
        throw ImportSourceException(switch (providerError) {
          'unsupported_grant_type' ||
          'unsupported_response_type' => 'anilist_grant_rejected',
          'access_denied' => 'anilist_access_denied',
          _ => 'anilist_auth_failed',
        });
      }
      final type = single('token_type');
      final token = single('access_token');
      if (token == null ||
          token.length > 8192 ||
          (type != null && type.toLowerCase() != 'bearer') ||
          !RegExp(
            r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$',
          ).hasMatch(token)) {
        throw failure;
      }
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1]))),
      );
      final jwtSeconds = claims is Map ? claims['exp'] : null;
      if (jwtSeconds is! int) throw failure;
      // The claim only limits local retention. Viewer verifies server acceptance.
      var expiry = DateTime.fromMillisecondsSinceEpoch(
        jwtSeconds * 1000,
        isUtc: true,
      );
      final expiresIn = single('expires_in');
      if (expiresIn != null) {
        final seconds = int.tryParse(expiresIn);
        if (seconds == null || seconds <= 0) throw failure;
        final declaredExpiry = now.add(Duration(seconds: seconds));
        if (declaredExpiry.isBefore(expiry)) expiry = declaredExpiry;
      }
      if (!expiry.isAfter(now)) throw failure;
      return (token, expiry);
    } on ImportSourceException {
      rethrow;
    } catch (_) {
      throw failure;
    }
  }
}
