import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:eirenyu/core/database/database.dart';
import 'package:eirenyu/core/exceptions/app_exceptions.dart';
import 'package:eirenyu/core/network/backend_health_service.dart';
import 'package:eirenyu/features/library/models/library_changes_page.dart';
import 'package:eirenyu/features/library/models/library_sync_status.dart';
import 'package:eirenyu/features/library/services/library_service.dart';
import 'package:eirenyu/features/library/services/mixins/library_crud_mixin.dart';

mixin LibrarySyncMixin on LibraryServiceBase, LibraryCrudMixin {
  static const _automaticCooldown = Duration(seconds: 30);
  Object? _syncRun;
  Completer<void>? _interruptRun;
  Future<void>? _running;
  int _cancelGeneration = 0;
  LibraryCacheLease? _pauseLease;
  int _pauseCount = 0;
  Completer<void>? _pauseReleased;
  DateTime? _lastAttempt;
  Timer? _mutationCatchUp;

  int get maxSyncPages => AppConstants.libraryMaxPages;
  DateTime get syncNow => DateTime.now();

  Future<bool> isLibraryIncomplete() async {
    final lease = currentLease;
    if (lease == null) return false;
    final state = await owned.readState(lease.owner);
    return identical(lease, currentLease) &&
        (state?.feedCursor == null ||
            state?.feedNeedsCatchUp == true ||
            state?.bootstrapPending == true ||
            syncStatus.value.pageLimitReached ||
            syncStatus.value.isServerDown ||
            syncStatus.value.error != null);
  }

  Future<void> retryInterruptedSync() async {
    final lease = currentLease;
    if (lease == null || !syncStatus.value.isServerDown) return;
    try {
      await _running;
    } catch (_) {
      // The failed attempt must settle before a recovery can take its place.
    }
    if (!identical(currentLease, lease) || !syncStatus.value.isServerDown) {
      return;
    }
    try {
      await syncFor(lease);
    } catch (_) {
      // The sync status already reports the failure.
    }
  }

  Future<void> performInitialSyncIfNeeded() {
    final lease = currentLease;
    return lease == null ? Future.value() : _automaticSync(lease);
  }

  Future<void> _automaticSync(LibraryCacheLease lease) {
    final running = _running;
    if (running != null) return running;
    final previous = _lastAttempt;
    if (previous != null && syncNow.difference(previous) < _automaticCooldown) {
      return Future.value();
    }
    return _start(lease);
  }

  @override
  void cancelSync() => _cancelSync(preserveImportStatus: true);

  void resetSyncForAccount() => _cancelSync(preserveImportStatus: false);

  void _cancelSync({required bool preserveImportStatus}) {
    _cancelGeneration++;
    _mutationCatchUp?.cancel();
    _mutationCatchUp = null;
    final interrupt = _interruptRun;
    _interruptRun = null;
    if (interrupt != null && !interrupt.isCompleted) interrupt.complete();
    // A manual cancellation must leave mutation pauses in place.
    if (!preserveImportStatus) {
      final released = _pauseReleased;
      _pauseReleased = null;
      _pauseLease = null;
      _pauseCount = 0;
      released?.complete();
      _lastAttempt = null;
    }
    _syncRun = null;
    _running = null;
    syncStatus.value = preserveImportStatus
        ? syncStatus.value.copyWith(isSyncing: false, clearError: true)
        : const LibrarySyncStatus();
  }

  @override
  void Function() pauseSyncForReconciliation(LibraryCacheLease lease) {
    checkLease(lease);
    if (_pauseCount++ == 0) {
      _pauseLease = lease;
      _pauseReleased = Completer<void>();
      if (_syncRun != null) {
        _syncRun = null;
        _interruptRun?.complete();
        syncStatus.value = syncStatus.value.copyWith(isSyncing: false);
      }
    }
    final reservation = _pauseReleased;
    var released = false;
    return () {
      if (released) return;
      released = true;
      if (!identical(_pauseLease, lease) ||
          !identical(_pauseReleased, reservation)) {
        return;
      }
      if (--_pauseCount != 0) return;
      _pauseReleased = null;
      _pauseLease = null;
      reservation!.complete();
    };
  }

  bool get hasPendingLibraryWrites => _pauseCount > 0;

  Future<void> syncLibrary() async {
    final lease = currentLease;
    if (lease == null) return;
    await syncFor(lease);
  }

  Future<void> reconcileLibrary(LibraryCacheLease lease) => syncFor(lease);

  @override
  void scheduleMutationCatchUp(LibraryCacheLease lease) {
    if (_running != null || _mutationCatchUp != null) return;
    final authorization = auth.libraryAuthorizationGeneration;
    _mutationCatchUp = Timer(const Duration(seconds: 1), () {
      _mutationCatchUp = null;
      if (!identical(currentLease, lease) ||
          authorization != auth.libraryAuthorizationGeneration) {
        return;
      }
      unawaited(
        syncFor(lease).catchError((Object error) {
          logger.warning(
            'Library mutation catch-up failed (${error.runtimeType})',
          );
        }),
      );
    });
  }

  Future<void> importFullLibrary() async {
    final lease = requireLease();
    final generation = _cancelGeneration;
    var running = _running;
    while (running != null) {
      try {
        await running;
      } catch (_) {
        // An explicit repair is still available after a failed poll.
      }
      checkLease(lease);
      if (generation != _cancelGeneration) return;
      running = _running;
    }
    await _start(lease, rebuild: true);
  }

  @override
  Future<void> syncFor(LibraryCacheLease lease) {
    checkLease(lease);
    final existing = _running;
    if (existing != null) {
      return existing;
    }
    return _start(lease);
  }

  Future<void> _start(LibraryCacheLease lease, {bool rebuild = false}) {
    checkLease(lease);
    _mutationCatchUp?.cancel();
    _mutationCatchUp = null;
    final generation = _cancelGeneration;
    _lastAttempt = syncNow;
    final future = Future<void>.microtask(
      () => _runLogicalSync(lease, generation, rebuild),
    );
    return _running = future;
  }

  Future<void> _runLogicalSync(
    LibraryCacheLease lease,
    int generation,
    bool rebuild,
  ) async {
    final authorization = auth.libraryAuthorizationGeneration;
    bool active() =>
        generation == _cancelGeneration &&
        identical(currentLease, lease) &&
        auth.libraryAuthorizationGeneration == authorization;
    var completed = false;
    try {
      while (active()) {
        final pause = _pauseReleased;
        if (pause != null) {
          await pause.future;
          continue;
        }
        final run = Object();
        final interrupted = Completer<void>();
        _syncRun = run;
        _interruptRun = interrupted;
        await Future.any([
          _sync(
            lease,
            run,
            rebuild: rebuild,
            onStartedRebuild: () {
              if (identical(_syncRun, run)) rebuild = false;
            },
          ),
          interrupted.future,
        ]);
        if (identical(_syncRun, run)) {
          completed = true;
          return;
        }
      }
    } finally {
      if (active()) {
        _lastAttempt = syncNow;
        _running = null;
        _syncRun = null;
        _interruptRun = null;
        syncStatus.value = syncStatus.value.copyWith(
          isSyncing: false,
          refreshFailed: completed ? false : null,
        );
      }
    }
  }

  Future<void> _sync(
    LibraryCacheLease lease,
    Object run, {
    required bool rebuild,
    required void Function() onStartedRebuild,
  }) async {
    final authorization = auth.libraryAuthorizationGeneration;
    bool live() =>
        identical(_syncRun, run) &&
        identical(currentLease, lease) &&
        auth.libraryAuthorizationGeneration == authorization;
    void checkRun() {
      if (!live()) throw StateError('Library sync no longer active');
    }

    syncStatus.value = syncStatus.value.copyWith(
      isSyncing: true,
      currentEntries: 0,
      clearError: true,
      pageLimitReached: false,
    );
    var bootstrapPending = rebuild;
    var count = 0;
    try {
      var checkpoint = (await owned.readState(lease.owner))!;
      checkRun();
      if (rebuild ||
          (checkpoint.feedCursor == null && !checkpoint.bootstrapPending)) {
        checkpoint = await owned.beginFeedBootstrap(
          lease,
          beforeCommit: checkRun,
        );
        checkRun();
        onStartedRebuild();
      }
      bootstrapPending = checkpoint.bootstrapPending;
      syncStatus.value = syncStatus.value.copyWith(
        initialImportIncomplete: bootstrapPending,
      );
      var invalidCursorRecovery = false;
      final visited = <String>{};
      for (var loaded = 0; loaded < maxSyncPages; loaded++) {
        final cursor = bootstrapPending
            ? checkpoint.bootstrapCursor
            : checkpoint.feedCursor;
        if (cursor != null) visited.add(cursor);
        final LibraryChangesPage page;
        try {
          page = await fetchChangesPage(lease, cursor, checkRun);
        } on InvalidLibraryFeedCursor {
          checkRun();
          if (cursor == null || invalidCursorRecovery) rethrow;
          invalidCursorRecovery = true;
          checkpoint = await owned.beginFeedBootstrap(
            lease,
            beforeCommit: checkRun,
          );
          checkRun();
          bootstrapPending = true;
          visited.clear();
          syncStatus.value = syncStatus.value.copyWith(
            initialImportIncomplete: true,
          );
          continue;
        }

        checkRun();
        final next = page.cursor.value;
        if (visited.contains(next) &&
            (next != cursor || page.more || page.changes.isNotEmpty)) {
          throw const FormatException('Library feed cursor did not advance');
        }
        await owned.applyFeedPage(
          lease,
          checkpoint,
          page,
          beforeCommit: checkRun,
        );
        checkRun();
        count += page.changes.whereType<LibraryEntryUpsert>().length;
        final activated = bootstrapPending && !page.more;
        if (activated ||
            (!bootstrapPending &&
                (checkpoint.feedNeedsCatchUp != page.more ||
                    page.changes.any(
                      (change) => change is! UnknownLibraryChange,
                    )))) {
          collectionsRevision.value++;
        }
        if (!page.more && !activated) {
          syncStatus.value = syncStatus.value.copyWith(
            currentEntries: count,
            initialImportIncomplete: false,
            pageLimitReached: false,
          );
          await hydrateLibraryCatalogue(lease, checkRun, () => syncNow);
          return;
        }
        checkpoint = (await owned.readState(lease.owner))!;
        checkRun();
        bootstrapPending = checkpoint.bootstrapPending;
        syncStatus.value = syncStatus.value.copyWith(
          currentEntries: count,
          initialImportIncomplete: bootstrapPending,
        );
        if (activated) {
          // Catch-up is a distinct traversal with its own page budget.
          loaded = -1;
          visited.clear();
        }
      }
      throw ApiException(
        message: 'Library sync reached its page limit',
        statusCode: 400,
        code: 'LIBRARY_PAGE_LIMIT',
      );
    } catch (error) {
      if (!live()) return;
      final limitReached =
          error is ApiException && error.code == 'LIBRARY_PAGE_LIMIT';
      final serverDown =
          error is NetworkException ||
          error is TimeoutException ||
          error is SocketException ||
          error is http.ClientException ||
          (error is AuthException && error.isNetworkFailure) ||
          (error is ApiException && isServerErrorStatus(error.statusCode));
      syncStatus.value = syncStatus.value.copyWith(
        error: serverDown || limitReached ? null : 'failed_to_load',
        isServerDown: serverDown,
        initialImportIncomplete: bootstrapPending,
        pageLimitReached: limitReached,
        refreshFailed: true,
      );
      if (serverDown && live()) {
        backendHealth?.reportServerFailure(
          context: 'library-sync',
          statusCode: error is ApiException ? error.statusCode : null,
          error: error,
          immediate: true,
        );
      }
      rethrow;
    }
  }
}
