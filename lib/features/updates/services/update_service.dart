import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:eirenyu/features/updates/models/app_release.dart';

enum UpdateStatus {
  available,
  upToDate,
  offline,
  rateLimited,
  invalidResponse,
  unavailable,
}

class UpdateResult {
  const UpdateResult(this.status, {this.installedRelease}) : release = null;

  UpdateResult.available(AppRelease update, {this.installedRelease})
    : status = UpdateStatus.available,
      release = update;

  final UpdateStatus status;
  final AppRelease? release;
  final AppRelease? installedRelease;
}

class UpdateService {
  UpdateService({http.Client? client, String? currentVersion})
    : _client = client ?? http.Client(),
      _installedTag = (currentVersion ?? AppConstants.appVersion)
          .split('+')
          .first,
      _installed = AppVersion.parse(currentVersion ?? AppConstants.appVersion);

  static final Uri releaseHistory = Uri.parse(
    '${AppConstants.githubRepoUrl}/releases',
  );
  static const _timeout = Duration(seconds: 12);
  static const _maxResponseBytes = 2 * 1024 * 1024;
  static final _tag = RegExp(
    r'^v?\d{1,9}\.\d{1,9}\.\d{1,9}(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?$',
  );

  final http.Client _client;
  final String _installedTag;
  final AppVersion _installed;
  Future<UpdateResult>? _pending;
  DateTime? _retryAfter;
  bool _launchChecked = false;

  Future<UpdateResult?> checkOnLaunch() async {
    if (_launchChecked) return null;
    _launchChecked = true;
    return checkForUpdate();
  }

  Future<UpdateResult> checkForUpdate() =>
      _pending ??= _check().whenComplete(() => _pending = null);

  Future<UpdateResult> _check() async {
    final now = DateTime.now();
    if (_retryAfter?.isAfter(now) ?? false) {
      return const UpdateResult(UpdateStatus.rateLimited);
    }
    final abort = Completer<void>();
    final timeout = Timer(_timeout, abort.complete);
    try {
      final request =
          http.AbortableRequest(
              'GET',
              Uri.parse('${AppConstants.githubReleasesApi}?per_page=30'),
              abortTrigger: abort.future,
            )
            ..followRedirects = false
            ..headers.addAll({
              'User-Agent': AppConstants.userAgent,
              'Accept': 'application/vnd.github+json',
            });
      final response = await _client.send(request);
      if (response.statusCode == 429 ||
          (response.statusCode == 403 &&
              (response.headers['x-ratelimit-remaining'] == '0' ||
                  response.headers.containsKey('retry-after')))) {
        _retryAfter = _rateLimitDeadline(response.headers, now);
        return const UpdateResult(UpdateStatus.rateLimited);
      }

      if (response.statusCode != 200) {
        return const UpdateResult(UpdateStatus.unavailable);
      }
      if ((response.contentLength ?? 0) > _maxResponseBytes) {
        return const UpdateResult(UpdateStatus.invalidResponse);
      }

      final bytes = <int>[];
      await for (final chunk in response.stream) {
        if (bytes.length + chunk.length > _maxResponseBytes) {
          return const UpdateResult(UpdateStatus.invalidResponse);
        }
        bytes.addAll(chunk);
      }
      return _select(jsonDecode(utf8.decode(bytes)));
    } on http.RequestAbortedException {
      return const UpdateResult(UpdateStatus.unavailable);
    } on SocketException {
      return const UpdateResult(UpdateStatus.offline);
    } on http.ClientException {
      return const UpdateResult(UpdateStatus.offline);
    } on FormatException {
      return const UpdateResult(UpdateStatus.invalidResponse);
    } finally {
      timeout.cancel();
      if (!abort.isCompleted) abort.complete();
    }
  }

  UpdateResult _select(Object? payload) {
    if (payload is! List) {
      return const UpdateResult(UpdateStatus.invalidResponse);
    }
    AppRelease? newest;
    AppRelease? installedRelease;
    var validRows = 0;
    for (final item in payload) {
      if (item is! Map<String, dynamic>) continue;
      if (item['tag_name'] is! String ||
          item['html_url'] is! String ||
          item['draft'] is! bool ||
          item['prerelease'] is! bool ||
          item['assets'] is! List) {
        continue;
      }
      final AppRelease release;
      try {
        release = AppRelease.fromJson(item);
      } on TypeError {
        continue;
      }
      validRows++;
      if (release.draft ||
          item['published_at'] is! String ||
          DateTime.tryParse(item['published_at'] as String) == null ||
          (release.prerelease || release.version.preRelease != null) &&
              _installed.preRelease == null ||
          releasePage(release) == null) {
        continue;
      }
      final comparison = release.version.compareTo(_installed);
      if (comparison == 0 &&
          (release.tagName == _installedTag ||
              release.tagName == 'v$_installedTag')) {
        installedRelease = release;
      }
      if (comparison <= 0 ||
          !release.assets.any((asset) => _isUploadedIpa(release, asset))) {
        continue;
      }
      if (newest == null || release.version.isNewerThan(newest.version)) {
        newest = release;
      }
    }
    if (newest != null) {
      return UpdateResult.available(newest, installedRelease: installedRelease);
    }
    if (payload.isNotEmpty && validRows == 0) {
      return const UpdateResult(UpdateStatus.invalidResponse);
    }
    final installed = installedRelease;
    final hasPublishedIpa =
        installed != null &&
        installed.assets.any((asset) => _isUploadedIpa(installed, asset));
    return UpdateResult(
      hasPublishedIpa ? UpdateStatus.upToDate : UpdateStatus.unavailable,
      installedRelease: installed,
    );
  }

  static Uri? releasePage(AppRelease release) {
    final tag = release.tagName;
    if (!_tag.hasMatch(tag)) return null;
    final expected = releaseHistory.replace(
      pathSegments: [...releaseHistory.pathSegments, 'tag', tag],
    );
    return release.htmlUrl == expected.toString() ? expected : null;
  }

  static bool _isUploadedIpa(AppRelease release, ReleaseAsset asset) {
    final tag = release.tagName;
    final version = tag.startsWith('v') ? tag.substring(1) : tag;
    final name = 'EirenYu-v$version-unsigned.ipa';
    if (asset.name != name || asset.state != 'uploaded' || asset.size <= 0) {
      return false;
    }
    final expected = releaseHistory.replace(
      pathSegments: [...releaseHistory.pathSegments, 'download', tag, name],
    );
    return asset.downloadUrl == expected.toString();
  }

  static DateTime _rateLimitDeadline(
    Map<String, String> headers,
    DateTime now,
  ) {
    final retrySeconds = int.tryParse(headers['retry-after'] ?? '');
    if (retrySeconds != null && retrySeconds > 0) {
      return now.add(Duration(seconds: retrySeconds.clamp(1, 3600)));
    }
    final reset = int.tryParse(headers['x-ratelimit-reset'] ?? '');
    final nowSeconds = now.millisecondsSinceEpoch ~/ 1000;
    if (reset != null && reset > nowSeconds) {
      return now.add(Duration(seconds: (reset - nowSeconds).clamp(1, 3600)));
    }
    return now.add(const Duration(minutes: 1));
  }

  void dispose() => _client.close();
}
