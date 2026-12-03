import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/constants/app_constants.dart';
import '../../core/database/database.dart' show LibraryCacheLease;
import '../../core/exceptions/app_exceptions.dart';
import '../../core/logging/logging_service.dart';
import '../../core/network/api_client.dart';
import '../../core/network/backend_health_service.dart';
import '../../core/network/rate_limit_coordinator.dart';
import '../profile/services/profile_auth_service.dart';
import 'stack_models.dart';

typedef StackAccess = ({LibraryCacheLease lease, int generation});
typedef StackPage = ({List<StackSummary> items, Uri? next});
typedef PublicStackPage = ({
  List<StackSummary> items,
  int? nextPage,
  int? total,
});

enum PublicStackSort {
  newest('first_published_at_desc'),
  mostSaves('save_count_desc'),
  fewestSaves('save_count_asc'),
  mostSeries('entry_count_desc'),
  fewestSeries('entry_count_asc');

  const PublicStackSort(this.parameter);
  final String parameter;
}

/// Credential-free Stack reads. The account-facing service keeps its own
/// authorization checks and can share the same transport and admission queue.
final class PublicStackReader {
  PublicStackReader._(this._transport);

  factory PublicStackReader({
    required http.Client client,
    RateLimitCoordinator? rateLimit,
  }) => PublicStackReader._(StackService._public(client, rateLimit));

  final StackService _transport;
  static const pageSize = 20;

  Future<PublicStackPage> search({
    required Set<String> ratings,
    String query = '',
    PublicStackSort sort = PublicStackSort.newest,
    int? publisherId,
    int page = 1,
    int limit = pageSize,
    bool Function()? active,
  }) async {
    if (limit < 1 || limit > 50 || page < 1 || page > 12000 ~/ limit) {
      throw ArgumentError('Invalid public Stack result window');
    }
    final allowed = ratings.intersection(
      StackRating.values.map((r) => r.name).toSet(),
    );
    if (allowed.isEmpty) {
      return (items: const <StackSummary>[], nextPage: null, total: 0);
    }
    final base = ApiClient.uri('${StackService._base}/stacks/search', {
      'page': page,
      'limit': limit,
      'content_rating': allowed,
      'spoilers': 'exclude',
      'q': query.trim(),
      'sort_by': sort.parameter,
      if (publisherId != null) 'publisher_id': [stackId(publisherId)],
    });
    final envelope = await _transport._request(
      null,
      base,
      authenticated: false,
      active: active,
    );
    return _transport._parse(() {
      final pagination = envelope['pagination'] as StackJson;
      final data = envelope['data'] as List;
      if (pagination['page'] != page ||
          pagination['limit'] != limit ||
          !pagination.containsKey('next') ||
          data.length > limit) {
        throw const FormatException('Invalid public Stack page');
      }
      final next = pagination['next'] as String?;
      final count = pagination['count'] as int?;
      if (count != null && count < 0) {
        throw const FormatException('Invalid public Stack total');
      }
      final link = next == null || next.isEmpty ? null : base.resolve(next);
      final nextPage = int.tryParse(link?.queryParameters['page'] ?? '');
      final advances =
          link != null &&
          link.origin == base.origin &&
          link.userInfo.isEmpty &&
          !link.hasFragment &&
          link.path == base.path &&
          nextPage != null &&
          nextPage > page &&
          nextPage <= 12000 ~/ limit;
      final items = <StackSummary>[];
      final ids = <int>{};
      for (final row in data.cast<StackJson>()) {
        if (row['visibility'] != 'public' ||
            row['is_spoiler'] != false ||
            !allowed.contains(row['content_rating'])) {
          continue;
        }
        final item = StackSummary.fromJson(row);
        if (ids.add(item.id)) items.add(item);
      }
      return (
        items: List<StackSummary>.unmodifiable(items),
        nextPage: advances && data.isNotEmpty ? nextPage : null,
        total: items.length == data.length ? count : null,
      );
    });
  }

  Future<StackDetail> detail(int id, {bool Function()? active}) async {
    final uri = Uri.parse('${StackService._base}/stacks/${stackId(id)}');
    final json = await _transport._request(
      null,
      uri,
      authenticated: false,
      detailRead: true,
      active: active,
    );
    return _transport._parse(() {
      final data = json['data'] as StackJson;
      if (data['visibility'] != 'public') {
        throw const StackFailure(
          'stack_unavailable',
          verifiedDetailDenial: true,
        );
      }
      final detail = StackDetail.fromJson(data, owned: false);
      if (detail.summary.id != id) {
        throw const FormatException('Incorrect public Stack identity');
      }
      return detail;
    });
  }
}

typedef OwnedSeriesStack = ({int id, String title, bool canAdd, bool contains});

final class StackFailure implements Exception {
  const StackFailure(
    this.code, {
    this.status,
    this.uncertain = false,
    this.verifiedDetailDenial = false,
  });

  final String code;
  final int? status;
  final bool uncertain;
  final bool verifiedDetailDenial;
}

/// Owns the Stack transport boundary. A lease is required even for a public
/// detail opened from an account-derived list.
final class StackService {
  StackService(
    ProfileAuthService auth, {
    http.Client? client,
    RateLimitCoordinator? rateLimit,
  }) : _auth = auth,
       _client = client ?? http.Client(),
       _rateLimit = rateLimit ?? RateLimitCoordinator.shared;

  StackService._public(this._client, RateLimitCoordinator? rateLimit)
    : _auth = null,
      _rateLimit = rateLimit ?? RateLimitCoordinator.shared;

  final ProfileAuthService? _auth;
  ProfileAuthService get auth => _auth!;
  late final publicReads = PublicStackReader._(this);
  final http.Client _client;
  final RateLimitCoordinator _rateLimit;
  final _active = <Future<void>>{};
  final _hourlyLimits = <String, RateLimitCoordinator>{};
  final _knownCoverRatings = <int, (String, DateTime)>{};
  final _pendingCoverRatings = <int, Completer<String?>>{};
  final _queuedCoverIds = <int>{};
  static const _base = AppConstants.baseApiUrlV2;
  static const _my = '/my/stacks';
  bool get isGatewayCoolingDown => _rateLimit.isCoolingDown;

  Future<Map<int, String>> coverRatings(Iterable<int> ids) async {
    final now = DateTime.now();
    final results = await Future.wait(
      ids.toSet().map((id) async {
        final cached = _knownCoverRatings[id];
        if (cached != null && now.isBefore(cached.$2)) return (id, cached.$1);
        final pending = _pendingCoverRatings.putIfAbsent(id, () {
          if (_queuedCoverIds.isEmpty) scheduleMicrotask(_loadCoverRatings);
          _queuedCoverIds.add(id);
          return Completer<String?>();
        });
        return (id, await pending.future);
      }),
    );
    return {for (final (id, rating) in results) id: ?rating};
  }

  Future<void> _loadCoverRatings() async {
    final ids = _queuedCoverIds.toList(growable: false);
    _queuedCoverIds.clear();
    for (var start = 0; start < ids.length; start += 50) {
      final batch = ids.skip(start).take(50).toSet();
      final ratings = <int, String>{};
      try {
        final response = await _request(
          null,
          ApiClient.uri('$_base/series/batch', {'id': batch}),
          authenticated: false,
        );
        final data = response['data'];
        if (data is! List) {
          throw const FormatException('Invalid cover metadata');
        }
        for (final row in data.whereType<Map>()) {
          final id = row['id'];
          final rating = row['content_rating'];
          if (id is int &&
              batch.contains(id) &&
              row['state'] == 'active' &&
              rating is String &&
              StackRating.values.any((item) => item.name == rating)) {
            ratings[id] = rating;
          }
        }
      } catch (error) {
        LoggingService.logger.fine(
          'Stack cover ratings unavailable (${error.runtimeType})',
        );
      } finally {
        final expires = DateTime.now().add(const Duration(minutes: 10));
        for (final id in batch) {
          final rating = ratings[id];
          if (rating != null) _knownCoverRatings[id] = (rating, expires);
          _pendingCoverRatings.remove(id)?.complete(rating);
        }
        while (_knownCoverRatings.length > 512) {
          _knownCoverRatings.remove(_knownCoverRatings.keys.first);
        }
      }
    }
  }

  StackAccess? get authorization {
    final lease = auth.libraryLease;
    if (lease == null) return null;
    return (lease: lease, generation: auth.stackAuthorizationGeneration);
  }

  void check(StackAccess access, {bool write = false}) {
    if (access != authorization) {
      throw const StackFailure('stack_session_changed');
    }
    if (!auth.canReadStacks || (write && !auth.canWriteStacks)) {
      throw const StackFailure('stack_permission_required');
    }
  }

  Future<StackPage> list(
    StackAccess access,
    StackSection section,
    List<String> ratings, {
    Uri? next,
    bool Function()? active,
  }) async {
    final base = ApiClient.uri('$_base$_my${section.path}', {
      'content_rating': ratings,
      'limit': 24,
    });
    final uri = next == null ? base : _pageLink(base, next.toString());
    final json = await _request(access, uri, active: active);
    return _parse(() {
      final page = json['pagination'] as StackJson;
      if (!page.containsKey('next')) {
        throw const FormatException('Missing Stack pagination');
      }
      final link = page['next'] as String?;
      final following = link == null ? null : _pageLink(base, link);
      if (following != null &&
          int.parse(following.queryParameters['page']!) <=
              int.parse(uri.queryParameters['page'] ?? '1')) {
        throw const FormatException('Stack pagination did not advance');
      }
      final items = (json['data'] as List)
          .cast<StackJson>()
          .map(StackSummary.fromJson)
          .toList(growable: false);
      if (section == StackSection.created &&
          items.any((item) => item.ownerId != access.lease.owner.id)) {
        throw const FormatException('Invalid Stack owner');
      }
      return (items: items, next: following);
    });
  }

  Uri _pageLink(Uri base, String link) {
    final uri = base.resolve(link);
    final page = int.tryParse(uri.queryParameters['page'] ?? '');
    if (uri.scheme != base.scheme ||
        uri.host != base.host ||
        uri.port != base.port ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.path != base.path ||
        page == null ||
        page < 1 ||
        page * 24 > 12000) {
      throw const StackFailure('stack_invalid_pagination');
    }
    // The link determines only the next page; retain the requested ratings.
    return base.replace(
      queryParameters: {...base.queryParametersAll, 'page': '$page'},
    );
  }

  Future<StackDetail> detail(
    StackAccess access,
    int id, {
    required bool owned,
  }) async {
    final uri = Uri.parse('$_base${owned ? _my : '/stacks'}/${stackId(id)}');
    final json = await _request(
      access,
      uri,
      authenticated: owned,
      detailRead: true,
    );
    return _detail(json, access, owned: owned, id: id);
  }

  Future<List<OwnedSeriesStack>> forSeries(StackAccess access, int id) async {
    final json = await _request(
      access,
      Uri.parse('$_base/my/series/${stackId(id)}/stacks'),
    );
    return _parse(
      () => (json['data'] as List)
          .cast<StackJson>()
          .map(
            (item) => (
              id: stackId(item['id']),
              title: item['title'] as String,
              canAdd: item['can_add'] as bool,
              contains: (item['rank'] as num?) != null,
            ),
          )
          .toList(growable: false),
    );
  }

  Future<Map<int, StackViewer>> statuses(
    StackAccess access,
    Iterable<int> ids, {
    bool Function()? active,
  }) async {
    final requested = ids.map(stackId).toSet();
    if (requested.isEmpty || requested.length > 50) {
      throw ArgumentError('Request one to 50 Stack statuses');
    }
    final json = await _request(
      access,
      ApiClient.uri('$_base$_my/status', {'id': requested}),
      active: active,
    );
    return _parse(() {
      final result = <int, StackViewer>{};
      for (final row in (json['data'] as List).cast<StackJson>()) {
        final state = StackViewer.fromJson(row);
        if (!requested.contains(state.id) || result.containsKey(state.id)) {
          throw const FormatException('Unexpected Stack status ID');
        }
        result[state.id] = state;
      }
      if (result.length != requested.length) {
        throw const FormatException('Missing Stack status');
      }
      return result;
    });
  }

  Future<StackViewer> relationship(
    StackAccess access,
    int id,
    StackAction action, {
    bool Function()? active,
  }) async {
    final json = await _request(
      access,
      Uri.parse('$_base$_my/${action.path}/${stackId(id)}'),
      method: action.method,
      active: active,
    );
    return _parse(() {
      final status = StackViewer.fromJson(json['data'] as StackJson);
      if (status.id != id) throw const FormatException('Incorrect Stack ID');
      return status;
    }, write: true);
  }

  Future<StackDetail> create(StackAccess access, String title) async {
    title = title.trim();
    if (title.isEmpty || title.runes.length > 200) {
      throw const StackFailure('stack_title_limit');
    }
    final response = await _request(
      access,
      Uri.parse('$_base$_my'),
      method: 'POST',
      body: {'title': title},
    );
    final detail = _detail(response, access, owned: true, write: true);
    if (detail.summary.visibility != StackVisibility.draft) {
      throw const StackFailure('stack_outcome_uncertain', uncertain: true);
    }
    return detail;
  }

  Future<StackDetail> update(StackAccess access, StackDraft draft) async {
    final error = draft.validationError;
    if (error != null) throw StackFailure(error);
    final base = draft.base;
    _requireEditable(access, base);
    final id = base.summary.id;
    final response = await _request(
      access,
      Uri.parse('$_base$_my/$id'),
      method: 'PUT',
      body: draft.toJson(),
    );
    return _detail(response, access, owned: true, id: id, write: true);
  }

  Future<void> delete(StackAccess access, StackDetail base) async {
    _requireEditable(access, base);
    final id = base.summary.id;
    final latest = await detail(access, id, owned: true);
    if (latest.revision != base.revision) {
      throw const StackFailure('stack_conflict', status: 409);
    }
    await _request(access, Uri.parse('$_base$_my/$id'), method: 'DELETE');
  }

  void _requireEditable(StackAccess access, StackDetail detail) {
    check(access, write: true);
    if (detail.summary.ownerId != access.lease.owner.id ||
        detail.revision == null) {
      throw const StackFailure('stack_owner_required');
    }
  }

  StackDetail _detail(
    StackJson json,
    StackAccess access, {
    required bool owned,
    int? id,
    bool write = false,
  }) => _parse(() {
    final detail = StackDetail.fromJson(
      json['data'] as StackJson,
      owned: owned,
    );
    if ((id != null && detail.summary.id != id) ||
        (owned && detail.summary.ownerId != access.lease.owner.id)) {
      throw const FormatException('Incorrect Stack identity');
    }
    return detail;
  }, write: write);

  Future<StackJson> _request(
    StackAccess? access,
    Uri uri, {
    String method = 'GET',
    bool authenticated = true,
    bool detailRead = false,
    StackJson? body,
    bool Function()? active,
  }) async {
    final write = method != 'GET';
    void validateAccess() {
      if (access != null) {
        check(access, write: write);
      } else if (write || authenticated) {
        throw const StackFailure('stack_permission_required');
      }
    }

    validateAccess();
    final operation =
        '$method ${uri.path.replaceFirst(RegExp(r'/[0-9]+$'), '')}';
    if (_hourlyLimits[operation]?.isCoolingDown == true) {
      throw const StackFailure('stack_hourly_limit', status: 429);
    }
    String? token;
    try {
      if (authenticated) token = await auth.getValidAccessToken();
    } on AppException {
      validateAccess();
      rethrow;
    }
    validateAccess();

    Future<http.Response> send() async {
      void checkDispatch() {
        validateAccess();
        if (active?.call() == false) {
          throw const StackFailure('stack_request_superseded');
        }
      }

      checkDispatch();
      while (_active.length >= 5) {
        await Future.any(_active);
        checkDispatch();
      }
      final slot = Completer<void>();
      _active.add(slot.future);
      try {
        await _rateLimit.waitForStackAdmission();
        checkDispatch();
        if (_hourlyLimits[operation]?.isCoolingDown == true) {
          throw const StackFailure('stack_hourly_limit', status: 429);
        }
        final request = http.Request(method, uri)
          ..followRedirects = false
          ..headers['User-Agent'] = AppConstants.userAgent;
        if (token != null) request.headers['Authorization'] = 'Bearer $token';
        if (body != null) {
          request.headers['Content-Type'] = 'application/json';
          request.body = jsonEncode(body);
        }
        return await _client
            .send(request)
            .then(http.Response.fromStream)
            .timeout(
              const Duration(seconds: AppConstants.networkTimeoutSeconds),
            );
      } finally {
        _active.remove(slot.future);
        slot.complete();
      }
    }

    http.Response response;
    try {
      response = await send();
      validateAccess();
      if (!write &&
          response.statusCode == 401 &&
          token != null &&
          active?.call() != false) {
        token = await auth.recoverAfterUnauthorized(token);
        response = await send();
      }
    } on StackFailure {
      rethrow;
    } on AppException {
      validateAccess();
      rethrow;
    } catch (_) {
      validateAccess();
      reportApiOutcome(
        ok: false,
        context: 'stacks',
        error: 'transport failure',
      );
      throw StackFailure(
        write ? 'stack_outcome_uncertain' : 'stack_request_failed',
        uncertain: write,
      );
    }
    validateAccess();
    final status = response.statusCode;
    reportApiOutcome(ok: status < 500, context: 'stacks', statusCode: status);
    if (status != 200) {
      String? providerCode;
      var verifiedError = false;
      try {
        final error = jsonDecode(response.body) as StackJson;
        if (error['status'] == status && error['message'] is String) {
          providerCode = error['code'] as String?;
          verifiedError = true;
        } else if (status == 404) {
          throw const FormatException('Invalid Stack not-found response');
        }
      } catch (_) {
        if (status == 404) throw const StackFailure('stack_invalid_response');
      }
      if (status == 429) {
        final retryAfter = RateLimitCoordinator.retryAfterHeader(
          response.headers,
        );
        if (write && verifiedError && providerCode == 'rate_limited') {
          _hourlyLimits
              .putIfAbsent(
                operation,
                () => RateLimitCoordinator(fallbackDelay: Duration.zero),
              )
              .updateFromRetryAfter(retryAfter);
          throw const StackFailure('stack_hourly_limit', status: 429);
        }
        _rateLimit.updateFromRetryAfter(retryAfter);
      }
      throw StackFailure(
        switch (providerCode) {
          'stack_locked' => 'stack_locked',
          'spoiler_locked' => 'stack_spoiler_locked',
          'username_required' => 'stack_username_required',
          'too_few_entries' => 'stack_publication_minimum',
          'series_unavailable' => 'stack_series_unavailable',
          'rating_below_floor' ||
          'rating_below_minimum' => 'stack_rating_limit',
          _ => switch (status) {
            401 || 403 => 'stack_permission_required',
            404 => 'stack_unavailable',
            409 => 'stack_conflict',
            429 => 'stack_rate_limited',
            >= 500 when write => 'stack_outcome_uncertain',
            _ => 'stack_request_failed',
          },
        },
        status: status,
        uncertain: write && status >= 500,
        verifiedDetailDenial:
            detailRead && verifiedError && (status == 403 || status == 404),
      );
    }
    return _parse(() {
      final envelope = jsonDecode(response.body) as StackJson;
      if (envelope['status'] != status) {
        throw const FormatException('Stack response status mismatch');
      }
      return envelope;
    }, write: write);
  }

  T _parse<T>(T Function() parse, {bool write = false}) {
    try {
      return parse();
    } on StackFailure {
      rethrow;
    } catch (_) {
      throw StackFailure(
        write ? 'stack_outcome_uncertain' : 'stack_invalid_response',
        uncertain: write,
      );
    }
  }

  void dispose() => _client.close();
}
