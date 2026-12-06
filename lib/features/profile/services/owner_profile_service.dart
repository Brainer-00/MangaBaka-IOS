import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/network/api_client.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/features/browse/services/mix_series_json.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

typedef Json = Map<String, dynamic>;

Uri? profileWebUri(Object? value, {bool httpsOnly = false}) {
  final uri = value is String ? Uri.tryParse(value) : null;
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  return uri.scheme == 'https' || (!httpsOnly && uri.scheme == 'http')
      ? uri
      : null;
}

class BannerFrame {
  const BannerFrame({this.x = 50, this.y = 50, this.zoom = 100});

  factory BannerFrame.fromJson(Object? raw) {
    final map = raw is Json ? raw : const <String, dynamic>{};
    double safe(String key, double fallback, double low, double high) {
      final value = map[key];
      return value is num && value.isFinite
          ? value.toDouble().clamp(low, high)
          : fallback;
    }

    return BannerFrame(
      x: safe('x', 50, 0, 100),
      y: safe('y', 50, 0, 100),
      zoom: safe('zoom', 100, 10, 300),
    );
  }

  final double x;
  final double y;
  final double zoom;

  bool matches(BannerFrame frame) =>
      x == frame.x.round() &&
      y == frame.y.round() &&
      zoom == frame.zoom.round();

  static BannerFrame? confirmed(Object? raw) {
    if (raw is! Json ||
        raw['x'] is! int ||
        (raw['x'] as int) < 0 ||
        (raw['x'] as int) > 100 ||
        raw['y'] is! int ||
        (raw['y'] as int) < 0 ||
        (raw['y'] as int) > 100 ||
        raw['zoom'] is! int ||
        (raw['zoom'] as int) < 10 ||
        (raw['zoom'] as int) > 300) {
      return null;
    }
    return BannerFrame.fromJson(raw);
  }

  Json toJson() => {'x': x.round(), 'y': y.round(), 'zoom': zoom.round()};
}

typedef BannerArtwork = ({int id, Uri url});
typedef BannerIdentity = ({String source, int? imageId, Uri url});

BannerIdentity? _bannerIdentity(Object? raw) {
  if (raw is! Json) return null;
  final source = raw['source'];
  final imageId = raw['image_id'];
  final url = profileWebUri(raw['url'], httpsOnly: true);
  if (url == null || (source != 'series' && source != 'upload')) return null;
  if (source == 'series' && (imageId is! int || imageId <= 0)) return null;
  return (
    source: source as String,
    imageId: source == 'series' ? imageId as int : null,
    url: url,
  );
}

enum BannerSaveState { verified, partial, uncertain, failed }

typedef BannerSaveResult = ({
  BannerSaveState state,
  ProfileDetails? confirmed,
  bool discardUpload,
  bool requiresReload,
});

Future<List<BannerArtwork>> catalogBannerArtwork(
  ApiClient api,
  String seriesId,
) => api.getJson(
  ApiClient.uri('${AppConstants.baseApiUrl}/series/$seriesId/images', {
    'type': ['banner', 'volume'],
    'limit': 30,
  }),
  operation: 'load banner artwork',
  parse: (json) {
    final items = (json as Json)['data'] as List;
    final result = <BannerArtwork>[];
    for (final item in items.whereType<Json>()) {
      if (item['series_id']?.toString() != seriesId ||
          item['content_rating'] != 'safe' ||
          !const {'banner', 'volume'}.contains(item['type'])) {
        continue;
      }
      final id = item['id'];
      final image = item['image'];
      final raw = image is Json ? image['raw'] : null;
      final url = raw is Json
          ? profileWebUri(raw['url'], httpsOnly: true)
          : null;
      if (id is int && id > 0 && id <= 2147483647 && url != null) {
        result.add((id: id, url: url));
      }
    }
    return result;
  },
);

class ProfileDetails {
  const ProfileDetails({
    required this.bio,
    required this.links,
    required this.banner,
    required this.croppedBanner,
    required this.bannerRating,
    required this.frame,
    required this.verifiedFrame,
    required this.bannerIdentity,
    required this.bannerAbsent,
  });

  factory ProfileDetails.fromJson(Json json) {
    final rawBanner = json['banner'];
    final banner = rawBanner is Json ? rawBanner : null;
    final series = banner?['series'] as Json?;
    final seriesRating = series?['content_rating'] as String?;
    final artworkRating = banner?['content_rating'] as String?;
    return ProfileDetails(
      bio: json['bio'] as String?,
      links: List.unmodifiable(
        (json['links'] as List? ?? const [])
            .map(profileWebUri)
            .whereType<Uri>(),
      ),
      banner: profileWebUri(banner?['url'], httpsOnly: true),
      croppedBanner: profileWebUri(banner?['cropped_url'], httpsOnly: true),
      bannerRating: banner?['source'] == 'series'
          ? (artworkRating ?? seriesRating ?? '')
          : seriesRating,
      frame: BannerFrame.fromJson(json['banner_frame']),
      verifiedFrame: BannerFrame.confirmed(json['banner_frame']),
      bannerIdentity: _bannerIdentity(rawBanner),
      bannerAbsent: json.containsKey('banner') && rawBanner == null,
    );
  }

  final String? bio;
  final List<Uri> links;
  final Uri? banner;
  final Uri? croppedBanner;
  final String? bannerRating;
  final BannerFrame frame;
  final BannerFrame? verifiedFrame;
  final BannerIdentity? bannerIdentity;
  final bool bannerAbsent;
}

typedef ActivityChange<T> = ({T? from, T? to});

ActivityChange<T>? _change<T>(Object? raw) {
  if (raw is! Json ||
      !raw.containsKey('from') ||
      !raw.containsKey('to') ||
      (raw['from'] != null && raw['from'] is! T) ||
      (raw['to'] != null && raw['to'] is! T)) {
    return null;
  }
  return (from: raw['from'] as T?, to: raw['to'] as T?);
}

sealed class ActivityCard {
  const ActivityCard({
    required this.id,
    required this.started,
    required this.ended,
    required this.updates,
  });

  final String id;
  final DateTime started;
  final DateTime ended;
  final int updates;

  static ActivityCard? decode(Object? raw, Set<String> ratings) {
    if (raw is! Json) return null;
    final id = raw['id'];
    final started = DateTime.tryParse(raw['started_at']?.toString() ?? '');
    final ended = DateTime.tryParse(raw['ended_at']?.toString() ?? '');
    final updates = raw['update_count'];
    if (id is! String ||
        id.isEmpty ||
        started == null ||
        ended == null ||
        ended.isBefore(started) ||
        updates is! int ||
        updates < 1) {
      return null;
    }
    if (raw['kind'] == 'bulk') {
      final action = raw['action'];
      final count = raw['series_count'];
      if (!const {'added', 'updated', 'removed'}.contains(action) ||
          count is! int ||
          count < 1) {
        return null;
      }
      return BulkActivityCard(
        id: id,
        started: started,
        ended: ended,
        updates: updates,
        action: action as String,
        count: count,
      );
    }
    if (raw['kind'] != 'series') return null;
    final data = raw['series'];
    if (data is! Json ||
        !ratings.contains(data['content_rating']) ||
        data['merged_with'] != null ||
        (data['state'] != null && data['state'] != 'active')) {
      return null;
    }
    final Series series;
    try {
      series = Series.fromJson(normalizeMixSeriesJson(data));
    } catch (_) {
      return null;
    }
    if ((int.tryParse(series.id) ?? 0) < 1 || series.title.trim().isEmpty) {
      return null;
    }
    final progress = raw['progress'];
    return SeriesActivityCard(
      id: id,
      started: started,
      ended: ended,
      updates: updates,
      series: series,
      isPrivate: raw['is_private'] == true,
      state: _change<String>(raw['state']),
      rating: _change<num>(raw['rating']),
      chapter: progress is Json ? _change<num>(progress['chapter']) : null,
      volume: progress is Json ? _change<num>(progress['volume']) : null,
    );
  }
}

final class BulkActivityCard extends ActivityCard {
  const BulkActivityCard({
    required super.id,
    required super.started,
    required super.ended,
    required super.updates,
    required this.action,
    required this.count,
  });
  final String action;
  final int count;
}

final class SeriesActivityCard extends ActivityCard {
  const SeriesActivityCard({
    required super.id,
    required super.started,
    required super.ended,
    required super.updates,
    required this.series,
    required this.isPrivate,
    required this.state,
    required this.rating,
    required this.chapter,
    required this.volume,
  });
  final Series series;
  final bool isPrivate;
  final ActivityChange<String>? state;
  final ActivityChange<num>? rating;
  final ActivityChange<num>? chapter;
  final ActivityChange<num>? volume;
}

typedef ActivityPage = ({List<ActivityCard> cards, String? cursor});

/// Keeps owner responses in memory and never retries a submitted write.
class OwnerProfileService {
  OwnerProfileService(
    this.auth, {
    http.Client? client,
    RateLimitCoordinator? limits,
  }) : _client = client ?? http.Client(),
       _limits = limits ?? RateLimitCoordinator.shared;

  final ProfileAuthService auth;
  final http.Client _client;
  final RateLimitCoordinator _limits;
  static const maxBannerBytes = 15 * 1000 * 1000;

  Future<ProfileDetails> profile(bool Function() current) async {
    final response = await _request('/my/profile', current);
    return ProfileDetails.fromJson(response['data'] as Json);
  }

  Future<Map<DateTime, int>?> heatmap(
    Set<String> ratings,
    bool Function() current,
  ) async {
    if (ratings.isEmpty) return null;
    final response = await _request(
      '/my/profile/blocks',
      current,
      query: {'content_rating': ratings.toList()},
    );
    Iterable<Json> flatten(Object? list) sync* {
      if (list is! List) return;
      for (final block in list.whereType<Json>()) {
        yield block;
        final data = block['data'];
        if (block['key'] == 'split' && data is Json) {
          yield* flatten(data['columns']);
        }
      }
    }

    final wrapper = response['data'] as Json;
    for (final block in flatten(wrapper['blocks'])) {
      if (block['key'] != 'activity_heatmap' ||
          block['version'] != 1 ||
          block['state'] != 'ready') {
        continue;
      }
      final data = block['data'];
      final days = data is Json ? data['days'] : null;
      if (days is! List) continue;
      final counts = <DateTime, int>{};
      for (final day in days.whereType<Json>()) {
        final date = day['date'];
        final count = day['count'];
        final parsed = date is String ? DateTime.tryParse(date) : null;
        if (parsed == null ||
            date != parsed.toIso8601String().split('T').first ||
            count is! int ||
            count < 0) {
          continue;
        }
        counts[DateTime.utc(parsed.year, parsed.month, parsed.day)] = count;
      }
      return Map.unmodifiable(counts);
    }
    return null;
  }

  Future<ActivityPage> activity({
    required Set<String> ratings,
    required Map<String, Object?> filters,
    required String? cursor,
    required bool Function() current,
  }) async {
    if (ratings.isEmpty) return (cards: const <ActivityCard>[], cursor: null);
    final response = await _request(
      '/my/activity',
      current,
      query: {
        ...filters,
        'content_rating': ratings.toList(),
        'limit': 30,
        'cursor': cursor,
      },
    );
    final pagination = response['pagination'] as Json;
    final next = pagination['cursor'];
    final more = pagination['more'] as bool;
    if (more && (next is! String || next.isEmpty || next == cursor)) {
      throw const FormatException('Invalid activity continuation');
    }
    return (
      cards: (response['data'] as List)
          .map((card) => ActivityCard.decode(card, ratings))
          .whereType<ActivityCard>()
          .toList(growable: false),
      cursor: more ? next as String : null,
    );
  }

  Future<void> updateAbout(
    String bio,
    List<String> links,
    bool Function() current,
  ) async {
    if (bio.runes.length > 2000 ||
        links.length > 5 ||
        links.any(
          (link) => link.runes.length > 500 || profileWebUri(link) == null,
        )) {
      throw const FormatException('Invalid profile fields');
    }
    await _patch({'bio': bio.isEmpty ? null : bio, 'links': links}, current);
  }

  Future<void> setBannerFrame(
    BannerFrame frame,
    bool Function() current, {
    int? artworkId,
  }) => _patch({
    'banner_frame': frame.toJson(),
    'banner_image_id': ?artworkId,
  }, current);

  Future<BannerIdentity?> uploadBanner(
    Uint8List bytes,
    String extension,
    bool Function() current,
  ) async {
    if (bytes.isEmpty ||
        bytes.length > maxBannerBytes ||
        !const {
          'jpg',
          'jpeg',
          'png',
          'webp',
          'gif',
          'avif',
        }.contains(extension)) {
      throw const FormatException('Invalid banner file');
    }
    final receipt = await _request(
      '/my/profile/banner',
      current,
      method: 'PUT',
      decodeBody: true,
      multipart: http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: 'banner.$extension',
      ),
    );
    final identity = _bannerIdentity(receipt['data']);
    return identity?.source == 'upload' ? identity : null;
  }

  Future<BannerSaveResult> saveBanner({
    required ProfileDetails baseline,
    required BannerFrame frame,
    required bool Function() current,
    required Future<ProfileDetails?> Function() readback,
    (Uint8List, String)? upload,
    int? artworkId,
  }) async {
    BannerIdentity? expected = baseline.bannerIdentity;
    bool absent = baseline.bannerAbsent;
    bool uploadSubmitted = false;
    bool definiteFailure = false;
    bool uploaded = false;
    try {
      if (upload != null) {
        uploadSubmitted = true;
        expected = await uploadBanner(upload.$1, upload.$2, current);
        absent = false;
        uploaded = expected != null;
      }
      if (artworkId != null ||
          expected != null ||
          (absent && !uploadSubmitted)) {
        await setBannerFrame(frame, current, artworkId: artworkId);
      }
    } on ApiException catch (error) {
      definiteFailure =
          error.statusCode >= 400 &&
          error.statusCode < 500 &&
          error.statusCode != 408;
    } catch (_) {
      // Read the current owner state after an ambiguous write.
    }
    final confirmed = await readback();
    final identity = confirmed?.bannerIdentity;
    final matchingBanner = artworkId != null
        ? identity?.source == 'series' && identity?.imageId == artworkId
        : absent && !uploadSubmitted
        ? confirmed?.bannerAbsent == true
        : expected != null && expected == identity;
    final state =
        matchingBanner && confirmed?.verifiedFrame?.matches(frame) == true
        ? BannerSaveState.verified
        : matchingBanner && uploaded
        ? BannerSaveState.partial
        : definiteFailure && (!uploaded || confirmed != null)
        ? BannerSaveState.failed
        : BannerSaveState.uncertain;
    final unresolvedUpload =
        uploadSubmitted && !matchingBanner && (uploaded || !definiteFailure);
    return (
      state: state,
      confirmed: confirmed,
      discardUpload: uploadSubmitted && (matchingBanner || unresolvedUpload),
      requiresReload:
          unresolvedUpload ||
          (artworkId == null &&
              !matchingBanner &&
              confirmed != null &&
              !uploadSubmitted),
    );
  }

  Future<void> removeBanner(bool Function() current) async {
    await _request('/my/profile/banner', current, method: 'DELETE');
  }

  Future<void> _patch(Json values, bool Function() current) async {
    await _request('/my/profile', current, method: 'PATCH', body: values);
  }

  Future<Json> _request(
    String path,
    bool Function() current, {
    String method = 'GET',
    Map<String, Object?>? query,
    Json? body,
    http.MultipartFile? multipart,
    bool decodeBody = false,
  }) async {
    final read = method == 'GET';
    final activity = path == '/my/activity';
    final session = auth.sessionGeneration;
    final grant = activity
        ? auth.libraryAuthorizationGeneration
        : auth.profileAuthorizationGeneration;
    bool valid() =>
        current() &&
        auth.isLoggedIn &&
        auth.sessionGeneration == session &&
        (activity
            ? auth.canReadLibrary &&
                  auth.libraryAuthorizationGeneration == grant
            : auth.profileAuthorizationGeneration == grant &&
                  (read ? auth.canReadProfile : auth.canWriteProfile));
    void check() {
      if (!valid()) {
        throw AuthException(message: 'Profile authorization changed');
      }
    }

    final uri = ApiClient.uri('${AppConstants.baseApiUrlV2}$path', query);
    check();
    var token = await auth.getValidAccessToken();
    for (var attempt = 0; ; attempt++) {
      check();
      if (await _limits.waitForCooldown()) {
        await _limits.waitForRetryAdmission();
      }
      check();
      final http.BaseRequest request;
      if (multipart == null) {
        final simple = http.Request(method, uri);
        if (body != null) {
          simple.headers['Content-Type'] = 'application/json';
          simple.body = jsonEncode(body);
        }
        request = simple;
      } else {
        request = http.MultipartRequest(method, uri)..files.add(multipart);
      }
      request.followRedirects = false;
      request.headers.addAll({
        'Authorization': 'Bearer $token',
        'User-Agent': AppConstants.userAgent,
        'Accept': 'application/json',
      });
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: AppConstants.networkTimeoutSeconds));
      if (response.statusCode == 429) {
        _limits.updateFromRetryAfter(
          RateLimitCoordinator.retryAfterHeader(response.headers),
        );
      }
      check();
      if (read && response.statusCode == 401 && attempt == 0) {
        token = await auth.recoverAfterUnauthorized(token);
        continue;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException(
          message: 'Profile request failed',
          statusCode: response.statusCode,
        );
      }
      if (!read && !decodeBody) return const {};
      return jsonDecode(utf8.decode(response.bodyBytes)) as Json;
    }
  }

  void dispose() => _client.close();
}
