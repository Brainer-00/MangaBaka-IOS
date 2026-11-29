import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/network/backend_health_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/library/constants/library_constants.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/library/services/mappers/db_to_api_mapper.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';

class SnapshotService {
  final _logger = LoggingService.logger;
  final ProfileAuthService _auth;
  final AppDatabase? _database;

  SnapshotService({ProfileAuthService? auth, AppDatabase? database})
    : _auth = auth ?? getIt<ProfileAuthService>(),
      _database = database;

  // Lock to prevent concurrent requests to the same endpoint.
  static Future<void>? _requestLock;

  Future<List<LibraryEntry>> fetchSnapshot({
    required String sortBy,
    int page = 1,
    int limit = 10,
  }) async {
    final lease = _auth.libraryLease;
    if (lease == null) return [];
    final database = _database;
    if (database != null && !_auth.canReadLibrary) return [];
    final authorization = database == null
        ? null
        : _auth.libraryAuthorizationGeneration;
    void checkSession() {
      if (!identical(lease, _auth.libraryLease) ||
          (authorization != null &&
              authorization != _auth.libraryAuthorizationGeneration)) {
        throw AuthException(
          message: 'Library session changed',
          code: 'SESSION_CHANGED',
        );
      }
    }

    if (database != null &&
        (sortBy == 'updated_at_desc' || sortBy == 'created_at_desc')) {
      final preferences = SettingsManager().contentPreferences;
      final rows = await database.ownedLibraryDao.readFeedHistory(
        lease,
        changesFirst: sortBy == 'updated_at_desc',
        limit: limit,
        offset: (page - 1) * limit,
        ratings: preferences.isEmpty ? ContentRatingFilter.all : preferences,
      );
      checkSession();
      if (rows != null) {
        return rows.map(DbToApiMapper.ownedEntryFromDb).toList();
      }
    }

    final previousLock = _requestLock;
    final completer = Completer<void>();

    _requestLock = completer.future;

    if (previousLock != null) {
      await previousLock;

      // Add a small cool-down delay between requests.
      await Future.delayed(const Duration(milliseconds: 300));
    }

    try {
      checkSession();
      var token = await _auth.getValidAccessToken();
      checkSession();
      final contentPrefs = SettingsManager().contentPreferences;

      var urlStr =
          '${LibraryConstants.baseUrl}?page=$page&limit=$limit&sort_by=$sortBy';

      for (final pref in contentPrefs) {
        urlStr += '&content_rating=$pref';
      }

      final uri = Uri.parse(urlStr);

      var response = await _sendSnapshotRequest(
        uri,
        token,
        sortBy: sortBy,
        page: page,
      );

      checkSession();
      if (response.statusCode == 401) {
        token = await _auth.recoverAfterUnauthorized(token);
        checkSession();
        response = await _sendSnapshotRequest(
          uri,
          token,
          sortBy: sortBy,
          page: page,
        );

        if (response.statusCode == 401) {
          throw AuthException(message: 'Auth failed', code: 'AUTH_FAILED');
        }
      }

      checkSession();
      if (response.statusCode != 200) {
        _logger.severe(
          'Failed to fetch library snapshot with HTTP '
          '${response.statusCode}',
        );

        throw ApiException(
          message: 'Failed to fetch library snapshot',
          statusCode: response.statusCode,
          code: 'SNAPSHOT_HTTP_ERROR',
        );
      }

      final decoded = jsonDecode(response.body);
      final data = decoded['data'] as List<dynamic>? ?? [];

      final results = data.map((item) => LibraryEntry.fromJson(item)).toList();

      if (contentPrefs.isNotEmpty) {
        return results
            .where(
              (entry) => contentPrefs.contains(
                entry.series.contentRating.toLowerCase(),
              ),
            )
            .toList();
      }

      return results;
    } on AppException {
      rethrow;
    } catch (e) {
      // Avoid persisting raw exception text or stack traces here because
      // authenticated request failures can contain user-specific context.
      _logger.severe('Library snapshot request failed (${e.runtimeType})');

      reportApiOutcome(ok: false, context: 'library-snapshot');

      throw NetworkException(
        message: 'Failed to fetch library snapshot',
        code: 'SNAPSHOT_FETCH_FAILED',
      );
    } finally {
      completer.complete();
    }
  }

  Future<http.Response> _sendSnapshotRequest(
    Uri uri,
    String token, {
    required String sortBy,
    required int page,
  }) async {
    final response = await http
        .get(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'User-Agent': LibraryConstants.userAgent,
          },
        )
        .timeout(
          Duration(seconds: AppConstants.networkTimeoutSeconds),
          onTimeout: () => throw TimeoutException('Snapshot fetch timed out'),
        );

    _logger.fine(
      'Snapshot fetch completed '
      '(sortBy: $sortBy, page: $page, status: ${response.statusCode})',
    );

    reportApiOutcome(
      ok: !isServerErrorStatus(response.statusCode),
      context: 'library-snapshot',
      statusCode: response.statusCode,
    );
    return response;
  }
}
