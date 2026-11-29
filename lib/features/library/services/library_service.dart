import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:mangabaka_app/core/database/database.dart' as db;
import 'package:mangabaka_app/features/library/models/library_entry.dart'
    as api;
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/library/services/mappers/db_to_api_mapper.dart';
import 'package:mangabaka_app/features/library/models/library_sync_status.dart';
import 'package:mangabaka_app/features/library/services/mixins/library_crud_mixin.dart';
import 'package:mangabaka_app/features/library/services/mixins/library_sync_mixin.dart';

import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:flutter/widgets.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/core/network/backend_health_service.dart';

export 'mixins/library_crud_mixin.dart'
    show
        LibraryCollections,
        LibraryCollection,
        CollectionWriteOutcome,
        CollectionMembershipResult;
export 'mixins/library_crud_mixin.dart'
    show LibraryBulkInsert, LibraryBulkInsertResult, LibraryBulkInsertOutcome;

typedef LibraryCardBinding = (db.LibraryCacheLease, int);
typedef LibraryCardSnapshot = ({api.LibraryEntry? entry});

db.LibraryCacheLease? _readableLease(ProfileAuthService? auth) {
  final lease = auth?.libraryLease;
  return lease != null && auth!.canReadLibrary ? lease : null;
}

LibraryCardBinding? libraryCardBinding(ProfileAuthService? auth) {
  final lease = _readableLease(auth);
  return lease == null ? null : (lease, auth!.libraryAuthorizationGeneration);
}

abstract class LibraryServiceBase {
  static final libraryAuthorizationZoneKey = Object();
  db.AppDatabase get database;
  http.Client get httpClient;
  ProfileAuthService get auth;
  dynamic get logger;

  ValueNotifier<LibrarySyncStatus> get syncStatus;
  RateLimitCoordinator get rateLimitCoordinator;
  BackendHealthService? get backendHealth;

  db.LibraryCacheLease? get currentLease => _readableLease(auth);

  db.OwnedLibraryDao get owned => database.ownedLibraryDao;

  db.LibraryCacheLease requireLease() {
    final lease = currentLease;
    if (lease == null) {
      throw AuthException(
        message: 'Library account unavailable',
        code: 'LIBRARY_OWNER_REQUIRED',
      );
    }
    return lease;
  }

  void checkLease(db.LibraryCacheLease lease) {
    final captured = Zone.current[libraryAuthorizationZoneKey];
    if (!identical(currentLease, lease) ||
        (captured != null && captured != auth.libraryAuthorizationGeneration)) {
      throw AuthException(
        message: 'Library session changed',
        code: 'SESSION_CHANGED',
      );
    }
  }

  Future<String> tokenFor(db.LibraryCacheLease lease) async {
    checkLease(lease);
    final token = await auth.getValidAccessToken();
    checkLease(lease);
    return token;
  }

  Future<String> recoverFor(db.LibraryCacheLease lease, String token) async {
    checkLease(lease);
    final recovered = await auth.recoverAfterUnauthorized(token);
    checkLease(lease);
    return recovered;
  }

  Future<void> syncFor(db.LibraryCacheLease lease);
  void cancelSync();
  void scheduleMutationCatchUp(db.LibraryCacheLease lease);
  void Function() pauseSyncForReconciliation(db.LibraryCacheLease lease);
  Future<bool> confirmLibraryEntryExists(db.LibraryCacheLease lease, String id);
}

class LibraryService extends LibraryServiceBase
    with LibraryCrudMixin, LibrarySyncMixin {
  final _logger = LoggingService.logger;
  final ProfileAuthService _auth;
  final db.AppDatabase _db;
  final http.Client _httpClient;

  @override
  final BackendHealthService? backendHealth;

  @visibleForTesting
  final LibraryWatchInstrumentation? watchInstrumentation;

  @override
  final RateLimitCoordinator rateLimitCoordinator;

  @override
  db.AppDatabase get database => _db;

  @override
  http.Client get httpClient => _httpClient;

  @override
  ProfileAuthService get auth => _auth;

  @override
  dynamic get logger => _logger;

  @override
  ValueNotifier<LibrarySyncStatus> get syncStatus => _syncStatus;

  final _syncStatus = ValueNotifier(const LibrarySyncStatus());

  Future<void> saveEntries(List<api.LibraryEntry> entries) async {
    final lease = requireLease();
    final authorization = auth.libraryAuthorizationGeneration;
    void checkWrite() {
      checkLease(lease);
      if (auth.libraryAuthorizationGeneration != authorization) {
        throw AuthException(
          message: 'Library session changed',
          code: 'SESSION_CHANGED',
        );
      }
    }

    final release = pauseSyncForReconciliation(lease);
    try {
      await owned.invalidateFeedBootstrap(lease, beforeCommit: checkWrite);
      checkWrite();
      await owned.upsertEntries(lease, entries, beforeCommit: checkWrite);
      checkWrite();
    } finally {
      release();
    }
  }

  LibraryService({
    required ProfileAuthService auth,
    db.AppDatabase? database,
    http.Client? httpClient,
    RateLimitCoordinator? rateLimitCoordinator,
    bool observeLifecycle = false,
    this.watchInstrumentation,
  }) : _auth = auth,
       _db = database ?? getIt<db.AppDatabase>(),
       _httpClient = httpClient ?? http.Client(),
       backendHealth = getIt.isRegistered<BackendHealthService>()
           ? getIt<BackendHealthService>()
           : null,
       rateLimitCoordinator =
           rateLimitCoordinator ?? RateLimitCoordinator.shared {
    _observedLease = currentLease;
    if (_observedLease != null) {
      _observedAuthorization = _auth.libraryAuthorizationGeneration;
    }
    if (observeLifecycle) {
      _lifecycle = AppLifecycleListener(onResume: _automaticRefresh);
    }
    _auth.addListener(_sessionChanged);
    backendHealth?.status.addListener(_onBackendHealthChanged);
  }

  void _onBackendHealthChanged() {
    if (backendHealth?.status.value == BackendHealthStatus.healthy) {
      unawaited(retryInterruptedSync());
    }
  }

  db.LibraryCacheLease? _observedLease;
  int? _observedAuthorization;
  AppLifecycleListener? _lifecycle;

  void _automaticRefresh() {
    unawaited(
      performInitialSyncIfNeeded().catchError((Object error) {
        _logger.warning('Automatic Library sync failed (${error.runtimeType})');
      }),
    );
  }

  void _sessionChanged() {
    final lease = currentLease;
    final authorization = lease == null
        ? null
        : _auth.libraryAuthorizationGeneration;
    if (identical(lease, _observedLease) &&
        authorization == _observedAuthorization) {
      return;
    }
    _observedLease = lease;
    _observedAuthorization = authorization;
    resetSyncForAccount();
    if (lease != null && _lifecycle != null) _automaticRefresh();
  }

  void dispose() {
    _lifecycle?.dispose();
    _lifecycle = null;
    _auth.removeListener(_sessionChanged);
    backendHealth?.status.removeListener(_onBackendHealthChanged);
    resetSyncForAccount();
    _httpClient.close();
    collectionsRevision.dispose();
    _syncStatus.dispose();
  }

  Future<Set<String>> existingSeriesIds(
    db.LibraryCacheLease lease,
    Iterable<String> ids,
  ) async {
    checkLease(lease);
    final authorization = auth.libraryAuthorizationGeneration;
    final state = await owned.readState(lease.owner);
    checkLease(lease);
    if (state?.initialized != true ||
        state?.active != true ||
        state?.generation != lease.generation) {
      throw AuthException(
        message: 'Library cache unavailable',
        code: 'LIBRARY_CACHE_REQUIRED',
      );
    }
    final result = await owned.existingSeriesIds(lease.owner, ids);
    checkLease(lease);
    if (auth.libraryAuthorizationGeneration != authorization) {
      throw AuthException(
        message: 'Library session changed',
        code: 'SESSION_CHANGED',
      );
    }
    return result;
  }

  Stream<api.LibraryEntry?> watchEntryFromDb(String seriesId) => _watchOwned(
    (owner) => owned
        .watchEntry(owner, seriesId)
        .map((row) => row == null ? null : DbToApiMapper.ownedEntryFromDb(row)),
    followSession: true,
    onInvalidated: (stream) => stream.addSync(null),
  );

  /// A null event invalidates tracking. An empty snapshot proves absence.
  Stream<LibraryCardSnapshot?> watchCardEntryFromDb(String seriesId) =>
      _watchOwned<LibraryCardSnapshot?>(
        (owner) => owned
            .watchEntry(owner, seriesId)
            .map(
              (row) => (
                entry: row == null ? null : DbToApiMapper.ownedEntryFromDb(row),
              ),
            ),
        followSession: true,
        settledBaselineOnly: true,
        onInvalidated: (stream) => stream.addSync(null),
      );

  Stream<List<api.LibraryEntry>> watchEntriesFromDb() {
    final stream = _watchOwned(
      (owner) => owned.watchEntries(owner).map((rows) {
        watchInstrumentation?.queryExecutions++;
        watchInstrumentation?.mappingPasses++;
        return rows.map(DbToApiMapper.ownedEntryFromDb).toList();
      }),
    );
    final instrumentation = watchInstrumentation;
    return instrumentation == null
        ? stream
        : _SubscriptionCountingStream(stream, instrumentation);
  }

  // No rows are advertised until the cache has a complete baseline. A
  // detached Drift subscription may still have events queued, so guard delivery.
  Stream<T> _watchOwned<T>(
    Stream<T> Function(db.VerifiedLibraryOwner) query, {
    bool followSession = false,
    bool settledBaselineOnly = false,
    void Function(MultiStreamController<T>)? onInvalidated,
  }) {
    final initial = currentLease;
    return Stream.multi((out) {
      StreamSubscription<db.LibraryCacheState?>? stateSubscription;
      StreamSubscription<T>? rows;
      db.LibraryCacheLease? bound;
      int? boundAuthorization;
      var started = false;
      var rowGeneration = 0;
      void detach() {
        unawaited(stateSubscription?.cancel());
        rowGeneration++;
        unawaited(rows?.cancel());
        stateSubscription = null;
        rows = null;
      }

      void update() {
        final lease = currentLease;
        final authorization = lease == null
            ? null
            : _auth.libraryAuthorizationGeneration;
        if (started &&
            identical(lease, bound) &&
            authorization == boundAuthorization) {
          return;
        }
        final changed = started;
        started = true;
        bound = lease;
        boundAuthorization = authorization;
        detach();
        if (!followSession && (lease == null || !identical(lease, initial))) {
          out.closeSync();
          return;
        }
        if (changed || lease == null) onInvalidated?.call(out);
        if (lease == null) return;
        bool live() =>
            identical(currentLease, lease) &&
            identical(bound, lease) &&
            _auth.libraryAuthorizationGeneration == authorization;
        void error(Object error, StackTrace stack) {
          if (live()) out.addErrorSync(error, stack);
        }

        stateSubscription = owned.watchState(lease.owner).listen((state) {
          if (!live()) return;
          if (state?.active != true || state?.generation != lease.generation) {
            // A newly attached subscriber can receive Drift's earlier cached
            // state before the activation update is reflected in the query.
            if (rows == null) return;
            detach();
            if (followSession) {
              onInvalidated?.call(out);
            } else {
              out.closeSync();
            }
            return;
          }
          if (state?.initialized != true ||
              (settledBaselineOnly && state!.bootstrapPending)) {
            if (rows != null) {
              rowGeneration++;
              unawaited(rows?.cancel());
              rows = null;
            }
            if (settledBaselineOnly) onInvalidated?.call(out);
            return;
          }
          if (rows != null) return;
          final subscription = ++rowGeneration;
          rows = query(lease.owner).listen(
            (value) {
              if (live() && subscription == rowGeneration) out.addSync(value);
            },
            onError: (Object failure, StackTrace trace) {
              if (subscription == rowGeneration) error(failure, trace);
            },
          );
        }, onError: error);
      }

      _auth.addListener(update);
      out.onCancel = () {
        _auth.removeListener(update);
        detach();
      };
      update();
    });
  }
}

@visibleForTesting
class LibraryWatchInstrumentation {
  int subscriptions = 0;
  int queryExecutions = 0;
  int mappingPasses = 0;
}

class _SubscriptionCountingStream<T> extends Stream<T> {
  _SubscriptionCountingStream(this._source, this._instrumentation);

  final Stream<T> _source;
  final LibraryWatchInstrumentation _instrumentation;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    _instrumentation.subscriptions++;
    return _source.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}
