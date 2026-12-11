part of 'stack_ui.dart';

enum _StackSort { first, last, highest, lowest, status }

class _StackDetailPage extends StatefulWidget {
  const _StackDetailPage(this.controller, StackAccess this.access, this.summary)
    : reader = null;
  const _StackDetailPage.public(this.reader, this.controller, this.summary)
    : access = null;

  final StackController controller;
  final StackAccess? access;
  final PublicStackReader? reader;
  final StackSummary summary;

  @override
  State<_StackDetailPage> createState() => _StackDetailPageState();
}

class _StackDetailPageState extends State<_StackDetailPage> {
  final _search = FloatingSearchController();
  final _selected = <int>{};
  StreamSubscription<List<LibraryEntry>>? _library;
  Map<int, LibraryEntry> _tracked = {};
  Set<int> _verifiedLibraryIds = {};
  Map<int, LibraryEntry> _batchMembers = {};
  Timer? _coverageTimer;
  static const _initialDeadline = Duration(seconds: 8);
  bool _initialOverlayPending = false;
  bool _initialReady = false;
  bool _initialFailed = false;
  int _detailRequest = 0;
  Future<void>? _refreshInFlight;
  late int _observedRecovery;
  bool _recovering = false;
  late String _coverageRatings = _ratings().join(',');
  int _coverageRequest = 0;
  bool _addingLibrary = false;
  String? _filter;
  _StackSort _sort = _StackSort.first;
  Map<int, int> _gridOrder = const {};
  Map<int, int> _priorSortOrder = const {};
  int _sortRevision = 0;
  static const _untracked = 'stack_not_in_library';
  bool _selecting = false;
  bool _showSpoilers = false;
  StackAccess? _readingAccess;
  StackAccess? _publicViewerAccess;
  StackDetail? _publicDetail;
  final _publicDetailChanges = ValueNotifier<int>(0);
  bool _publicReading = false;
  bool _publicStale = false;
  bool _publicUnavailable = false;
  Timer? _relationshipNoticeTimer;
  String? _relationshipNotice;
  ({StackAccess access, StackViewer original, StackAction action})?
  _provisional;
  bool _reservingRelationship = false;
  int _overlayGeneration = 0;
  bool _showPermission = false;
  StackAccess? _observedAccess;
  int _observedDetailAccess = 0;
  String? _readError;
  String? _statusError;
  bool _coverageFailed = false;
  bool _coveragePending = false;
  bool _receivedLibrarySnapshot = false;
  LibraryCardBinding? _libraryBinding;
  late bool _observedLibraryWrite;
  int _libraryPermissionVersion = 0;
  Set<int> _coverageReading = {};
  final _changedDuringCoverage = <int>{};

  StackController get _controller => widget.controller;
  bool get _public => widget.reader != null;
  LibraryCacheLease? get _owner =>
      _public ? _controller.lease : widget.access?.lease;
  bool get _reading => _public ? _publicReading : _readingAccess != null;
  int get _id => widget.summary.id;
  bool get _owned => !_public && widget.summary.ownerId == _owner?.owner.id;
  StackDetail? get _detail => _public ? _publicDetail : _controller.detail(_id);
  bool get _stale => _public ? _publicStale : _controller.isDetailStale(_id);
  bool get _accountLive => _controller.live(_owner);
  bool get _publicActionsAvailable =>
      _publicDetail != null &&
      !_publicStale &&
      !_publicUnavailable &&
      _stackVisible(_publicDetail!.summary);
  bool get _inSelection => _selecting || _addingLibrary;
  LibraryService? get _libraryService =>
      getIt.isRegistered<LibraryService>() ? getIt<LibraryService>() : null;
  bool get _libraryReadable =>
      (!_public || _controller.canRead) &&
      _controller.service.auth.canReadLibrary &&
      _owner != null &&
      identical(_libraryService?.currentLease, _owner);
  bool get _libraryWritable =>
      _libraryReadable && _controller.service.auth.canWriteLibrary;

  bool _seriesVisible(Series? series) =>
      series != null && _showRating(series.contentRating);

  bool _stackVisible(StackSummary stack) =>
      _showRating(stack.rating.name) && (!stack.spoiler || _showSpoilers);

  Iterable<StackEntry> _eligible(StackDetail detail) sync* {
    if (!_stackVisible(detail.summary)) return;
    for (final entry in detail.entries) {
      if (entry.available &&
          entry.id != null &&
          entry.series?.state == 'active' &&
          _seriesVisible(entry.series)) {
        yield entry;
      }
    }
  }

  LibraryEntry? _tracking(int? id) {
    if (!_libraryReadable) return null;
    return _verifiedLibraryIds.contains(id) ? _batchMembers[id] : _tracked[id];
  }

  String? _status(int? id) =>
      _tracking(id)?.state ??
      (_libraryReadable && _verifiedLibraryIds.contains(id)
          ? _untracked
          : null);

  (String, String, num?, num?, num?)? _overlayFields(LibraryEntry? entry) =>
      entry == null
      ? null
      : (
          entry.id,
          entry.state,
          entry.progressChapter,
          entry.progressVolume,
          entry.rating,
        );

  @override
  void initState() {
    super.initState();
    _observedAccess = _controller.authorization;
    _observedDetailAccess = _controller.detailAccessVersion(_id);
    _observedLibraryWrite = _libraryWritable;
    _controller.addListener(_accessChanged);
    _observedRecovery = _controller.recoveries.value;
    _controller.recoveries.addListener(_recover);
    _initialReady =
        _detail != null &&
        !_stale &&
        !_libraryReadable &&
        (!_controller.canRead || _controller.viewer(_id) != null);
    _initialOverlayPending = !_initialReady;
    _coverageRatings = _ratings().join(',');
    SettingsManager().addListener(_coverageRatingsChanged);
    _bindLibrary();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh());
    });
  }

  LibraryCardBinding? get _currentLibraryBinding => _libraryReadable
      ? (_owner!, _controller.service.auth.libraryAuthorizationGeneration)
      : null;

  void _bindLibrary() {
    unawaited(_library?.cancel());
    final binding = _currentLibraryBinding;
    _libraryBinding = binding;
    _tracked = {};
    _receivedLibrarySnapshot = false;
    _library = null;
    if (binding != null) {
      _library = getIt<LibraryService>().watchEntriesFromDb().listen((entries) {
        if (!mounted ||
            !_controller.live(_owner) ||
            binding != _currentLibraryBinding) {
          return;
        }
        final next = {
          for (final entry in entries) ?int.tryParse(entry.series.id): entry,
        };
        final changed = {
          if (_receivedLibrarySnapshot)
            for (final id in {..._verifiedLibraryIds, ..._coverageReading})
              if (_overlayFields(next[id]) != _overlayFields(_tracked[id])) id,
        };
        final removed = changed.any((id) => !next.containsKey(id));
        setState(() {
          _changedDuringCoverage.addAll(
            changed.where(_coverageReading.contains),
          );
          if (changed.isNotEmpty) {
            _batchMembers = {
              for (final item in _batchMembers.entries)
                if (!changed.contains(item.key)) item.key: item.value,
              for (final id in changed)
                if (_verifiedLibraryIds.contains(id) && next[id] != null)
                  id: next[id]!,
            };
            _verifiedLibraryIds.removeWhere(
              (id) => changed.contains(id) && !next.containsKey(id),
            );
          }
          _receivedLibrarySnapshot = true;
          _tracked = next;
        });
        if (removed) _scheduleCoverage();
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_accessChanged);
    _controller.recoveries.removeListener(_recover);
    _relationshipNoticeTimer?.cancel();
    SettingsManager().removeListener(_coverageRatingsChanged);
    _coverageTimer?.cancel();
    unawaited(_library?.cancel());
    _search.dispose();
    _publicDetailChanges.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) != false) unawaited(_recover());
  }

  Future<void> _recover() async {
    if (_recovering) return;
    _recovering = true;
    try {
      while (mounted && _observedRecovery != _controller.recoveries.value) {
        await _refreshInFlight;
        if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
        _observedRecovery = _controller.recoveries.value;
        final unavailable = _public
            ? _publicUnavailable
            : _controller.isDetailUnavailable(_id);
        if (!unavailable &&
            (_detail == null ||
                _stale ||
                _readError != null ||
                _statusError != null ||
                _coverageFailed)) {
          await _refresh();
        }
      }
    } finally {
      _recovering = false;
    }
  }

  bool _noticeMatches(StackViewer? viewer) =>
      _relationshipNotice != null &&
      !_controller.uncertain(_id) &&
      viewer?.followed == (_relationshipNotice == 'stack_following');

  void _clearRelationshipNotice() {
    _relationshipNoticeTimer?.cancel();
    _relationshipNotice = null;
  }

  void _accessChanged() {
    if (!_noticeMatches(_controller.viewer(_id))) _clearRelationshipNotice();
    final readChanged = _libraryBinding != _currentLibraryBinding;
    final writeChanged = _observedLibraryWrite != _libraryWritable;
    _observedLibraryWrite = _libraryWritable;
    if (readChanged || writeChanged) _libraryPermissionVersion++;
    if (!_libraryWritable && _addingLibrary) {
      _addingLibrary = false;
      _selected.clear();
    }
    if (readChanged) {
      _bindLibrary();
      _invalidateCoverage();
      if (_libraryReadable) _scheduleCoverage();
    }
    final next = _controller.authorization;
    final nextDetail = _controller.detailAccessVersion(_id);
    final grantChanged = next != _observedAccess;
    if (!_initialReady && (grantChanged || readChanged)) _restartInitialRead();
    if (!grantChanged && nextDetail == _observedDetailAccess) return;
    _priorSortOrder = const {};
    _observedAccess = next;
    _observedDetailAccess = nextDetail;
    _selecting = false;
    _addingLibrary = false;
    _filter = null;
    _selected.clear();
    _showSpoilers = false;
    _invalidateCoverage();
    _search.close();
    _provisional = null;
    _reservingRelationship = false;
    if (grantChanged) {
      _readingAccess = null;
      _statusError = null;
      _clearRelationshipNotice();
      if (_public) {
        _publicViewerAccess = null;
        _overlayGeneration++;
        _showPermission = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _initialReady && _publicDetail != null) {
            unawaited(_refreshPublicOverlays(_publicDetail!));
          }
        });
        return;
      }
      _readError = null;
      if (_accountLive && _controller.canRead) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_refresh());
        });
      }
    }
  }

  void _restartInitialRead() {
    _detailRequest++;
    _overlayGeneration++;
    _refreshInFlight = null;
    _publicReading = false;
    _readingAccess = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh());
    });
  }

  void _invalidateCoverage() {
    _coverageRequest++;
    _coverageTimer?.cancel();
    _verifiedLibraryIds = {};
    _batchMembers = {};
    _coverageFailed = false;
    _coveragePending = false;
    _coverageReading = {};
    _changedDuringCoverage.clear();
  }

  void _coverageRatingsChanged() {
    final next = _ratings().join(',');
    if (_coverageRatings == next) return;
    _coverageRatings = next;
    _priorSortOrder = const {};
    _invalidateCoverage();
    if (_initialOverlayPending && _refreshInFlight != null) {
      _restartInitialRead();
    } else if (_public && _initialReady && _publicDetail != null) {
      unawaited(_refreshPublicOverlays(_publicDetail!));
    } else {
      _scheduleCoverage();
    }
  }

  void _scheduleCoverage() {
    final detail = _detail;
    final access = _controller.authorization;
    if (!_initialReady ||
        detail == null ||
        access == null ||
        !_libraryReadable) {
      return;
    }
    _coverageTimer?.cancel();
    _coverageTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted) unawaited(_refreshCoverage(access, detail));
    });
  }

  Future<void> _refreshCoverage(StackAccess access, StackDetail detail) async {
    if (!_libraryReadable ||
        !_controller.liveAccess(access) ||
        _stale ||
        !identical(_detail, detail)) {
      return;
    }
    final version = _controller.detailAccessVersion(_id);
    final eligible = _eligible(detail).toList();
    final pending = _coveragePending;
    setState(() {
      _invalidateCoverage();
      _coveragePending = pending;
      _coverageReading = {for (final entry in eligible) entry.id!};
    });
    final request = _coverageRequest;
    if (eligible.isEmpty) return;
    try {
      final members = await _libraryService!.readLibraryBatch(
        access.lease,
        eligible.map((entry) => entry.series!),
      );
      if (!mounted ||
          request != _coverageRequest ||
          !_libraryReadable ||
          !_controller.liveAccess(access) ||
          version != _controller.detailAccessVersion(_id) ||
          _stale ||
          !identical(_detail, detail)) {
        return;
      }
      setState(() {
        _publishCoverage(_coverageReading, members, _changedDuringCoverage);
        if (_changedDuringCoverage.every(_tracked.containsKey)) {
          _coveragePending = false;
        }
      });
    } catch (_) {
      if (mounted &&
          request == _coverageRequest &&
          _controller.liveAccess(access)) {
        setState(() => _coverageFailed = true);
      }
    } finally {
      if (request == _coverageRequest) {
        _coverageReading = {};
        _changedDuringCoverage.clear();
      }
    }
  }

  Future<void> _initialCoverage(StackAccess access, StackDetail detail) async {
    final request = _detailRequest;
    await _refreshCoverage(access, detail);
    if (!_initialReady &&
        _initialOverlayPending &&
        request == _detailRequest &&
        mounted &&
        _libraryReadable &&
        _controller.liveAccess(access) &&
        identical(_detail, detail) &&
        !_coverageFailed &&
        _eligible(detail).any((entry) => _status(entry.id) == null)) {
      await _refreshCoverage(access, detail);
    }
  }

  void _publishCoverage(
    Set<int> ids,
    Map<int, LibraryEntry> members,
    Set<int> changed,
  ) {
    _verifiedLibraryIds = {
      ..._verifiedLibraryIds.difference(ids),
      for (final id in ids)
        if (!changed.contains(id) || _tracked.containsKey(id)) id,
    };
    _batchMembers = {
      for (final item in _batchMembers.entries)
        if (!ids.contains(item.key)) item.key: item.value,
      for (final id in ids)
        id: ?(changed.contains(id) ? _tracked[id] : members[id]),
    };
  }

  Future<void> _refreshPublicOverlays(StackDetail detail) async {
    final access = _controller.authorization;
    if (!_controller.canRead ||
        access == null ||
        !_stackVisible(detail.summary) ||
        !identical(_detail, detail)) {
      return;
    }
    final generation = ++_overlayGeneration;
    final coverage = _initialCoverage(access, detail);
    bool current() =>
        mounted &&
        generation == _overlayGeneration &&
        _controller.canRead &&
        _controller.liveAccess(access) &&
        identical(_detail, detail) &&
        _stackVisible(detail.summary);
    try {
      await _controller.refreshPublicStatuses(access, [_id], active: current);
      if (!current()) return;
      setState(() {
        _publicViewerAccess = access;
        _statusError = null;
      });
    } catch (error) {
      if (current()) setState(() => _statusError = _error(error));
    }
    await coverage;
  }

  Future<void> _refreshPublic(bool Function() current) async {
    if (_publicReading) return;
    setState(() {
      _publicReading = true;
      _readError = null;
      _statusError = null;
    });
    try {
      final detail = await widget.reader!.detail(_id, active: current);
      if (!current()) return;
      setState(() {
        _publicDetail = detail;
        _publicStale = false;
        _publicUnavailable = false;
        _publicViewerAccess = _controller.viewer(_id) == null
            ? null
            : _controller.authorization;
        _invalidateCoverage();
      });
      _publicDetailChanges.value++;
      final overlays = _refreshPublicOverlays(detail);
      if (_initialReady) {
        unawaited(overlays);
      } else {
        await overlays;
      }
    } catch (error) {
      if (!current()) return;
      setState(() {
        if (error is StackFailure && error.verifiedDetailDenial) {
          _publicDetail = null;
          _publicUnavailable = true;
          _publicViewerAccess = null;
          _overlayGeneration++;
          _invalidateCoverage();
        } else {
          _publicStale = true;
        }
        _readError = _error(error);
      });
      if (error is StackFailure && error.verifiedDetailDenial) {
        _publicDetailChanges.value++;
      }
    } finally {
      if (current()) setState(() => _publicReading = false);
    }
  }

  Future<void> _refresh() {
    if (_refreshInFlight case final pending?) return pending;
    final request = ++_detailRequest;
    bool current() => mounted && request == _detailRequest;
    late final Future<void> work;
    work =
        Future<void>.microtask(() async {
          if (!current()) return;
          final initial = !_initialReady;
          if (initial) {
            setState(() {
              _initialOverlayPending = true;
              _initialFailed = false;
            });
          }
          try {
            final read = _refreshDetail(current);
            if (!initial) {
              await read;
              return;
            }
            await read.timeout(_initialDeadline);
            if (!current()) return;
            setState(() {
              _initialOverlayPending = false;
              final detail = _detail;
              _initialReady =
                  detail != null &&
                  _readError == null &&
                  _statusError == null &&
                  !_coverageFailed &&
                  (!_libraryReadable ||
                      _eligible(
                        detail,
                      ).every((entry) => _status(entry.id) != null));
              _initialFailed = !_initialReady;
            });
          } on TimeoutException {
            if (!current()) return;
            setState(() {
              _detailRequest++;
              _overlayGeneration++;
              _initialOverlayPending = false;
              _initialFailed = true;
              _publicReading = false;
              _readingAccess = null;
              _publicViewerAccess = null;
              _invalidateCoverage();
            });
          }
        }).whenComplete(() {
          if (identical(_refreshInFlight, work)) _refreshInFlight = null;
        });
    return _refreshInFlight = work;
  }

  Future<void> _refreshDetail(bool Function() relevant) async {
    if (_public) return _refreshPublic(relevant);
    final access = _controller.authorization;
    if (access == null ||
        access.lease != _owner ||
        !_controller.canRead ||
        _readingAccess == access) {
      return;
    }
    bool current() => relevant() && _controller.liveAccess(access);
    setState(() {
      _readingAccess = access;
      _readError = null;
      _statusError = null;
      _invalidateCoverage();
    });
    Future<void> status() async {
      try {
        await _controller.refreshStatus(access, _id, active: current);
      } catch (error) {
        if (current()) setState(() => _statusError = _error(error));
      }
    }

    try {
      Future<void> detailAndCoverage() async {
        final detail = await _controller.readDetail(
          access,
          _id,
          owned: _owned,
          active: current,
        );
        if (detail != null && current()) {
          await _initialCoverage(access, detail);
        }
      }

      await Future.wait<void>([detailAndCoverage(), status()]);
    } catch (error) {
      if (current()) _readError = _error(error);
    } finally {
      if (current()) setState(() => _readingAccess = null);
    }
  }

  Future<void> _change(
    StackAccess access,
    StackSummary stack,
    StackViewer viewer,
    StackAction action,
  ) async {
    if (_reservingRelationship) return;
    final intent = (access: access, original: viewer, action: action);
    final coupled = action == StackAction.unsave && viewer.followed;
    setState(() {
      _reservingRelationship = true;
      _clearRelationshipNotice();
      if (!coupled) _provisional = intent;
    });
    final result = await _controller.changeRelationship(
      access,
      stack,
      viewer,
      action,
      available: _public ? () => mounted && _publicActionsAvailable : null,
      confirmCoupledRemoval: () async {
        if (!mounted) return false;
        final approved = await _confirm(
          context,
          _controller,
          access,
          'stack_unsave_and_unfollow',
          _t('stack_unsave_confirm').replaceAll('{title}', stack.title),
          available: () => _public ? _publicActionsAvailable : _detail != null,
        );
        if (approved && mounted && _controller.liveAccess(access)) {
          setState(() => _provisional = intent);
        }
        return approved;
      },
    );
    if (!mounted || !_controller.liveAccess(access)) return;
    setState(() {
      _provisional = null;
      _reservingRelationship = false;
    });
    if (result == StackWriteResult.confirmed &&
        (action == StackAction.follow || action == StackAction.unfollow) &&
        _controller.viewer(_id)?.followed == (action == StackAction.follow) &&
        (!_public || _publicActionsAvailable)) {
      _relationshipNoticeTimer?.cancel();
      setState(
        () => _relationshipNotice = action == StackAction.follow
            ? 'stack_following'
            : 'stack_unfollowed',
      );
      _relationshipNoticeTimer = Timer(const Duration(milliseconds: 1450), () {
        if (mounted) setState(_clearRelationshipNotice);
      });
    }
    if (result == StackWriteResult.rejected ||
        result == StackWriteResult.uncertain) {
      AppSnackBar.show(
        context,
        _t(
          _controller.writeError(_id) ??
              (result == StackWriteResult.uncertain
                  ? 'stack_outcome_uncertain'
                  : 'stack_refresh_required'),
        ),
        isError: true,
      );
    }
  }

  Future<void> _remove(
    StackAccess access,
    StackDetail detail,
    Set<int> chosen,
  ) async {
    final version = _controller.detailAccessVersion(_id);
    bool available() => _controller.detailAccessVersion(_id) == version;
    final draft = StackDraft.fromDetail(detail);
    draft.entries.removeWhere((entry) => chosen.contains(entry.id));
    if (draft.validationError != null) {
      AppSnackBar.show(context, _t(draft.validationError!), isError: true);
      return;
    }
    if (!await _confirm(
      context,
      _controller,
      access,
      'stack_remove',
      _count(
        'stack_remove_confirm',
        chosen.length,
      ).replaceAll('{title}', detail.summary.title),
      available: available,
    )) {
      return;
    }
    if (!mounted || !available() || !_controller.liveAccess(access)) return;
    try {
      final saved = await _controller.update(access, draft);
      if (saved != null && mounted) {
        _endSelection();
        await _refreshCoverage(access, saved);
      }
    } catch (error) {
      if (mounted && _controller.liveAccess(access)) {
        AppSnackBar.show(context, _error(error), isError: true);
      }
    }
  }

  void _endSelection() => setState(() {
    _selecting = false;
    _addingLibrary = false;
    _selected.clear();
  });

  Future<void> _addToLibrary(
    StackAccess access,
    StackDetail detail,
    Set<int> chosen,
  ) async {
    final version = _controller.detailAccessVersion(_id);
    final permission = _libraryPermissionVersion;
    var trackedBeforeWrite = _tracked;
    var verifiedDetail = detail;
    bool canUse(StackDetail snapshot) =>
        mounted &&
        _libraryWritable &&
        permission == _libraryPermissionVersion &&
        _controller.liveAccess(access) &&
        _controller.canRead &&
        !_controller.busy(_id) &&
        !_stale &&
        _controller.detailAccessVersion(_id) == version &&
        identical(_detail, snapshot) &&
        snapshot.summary.visibility == detail.summary.visibility &&
        snapshot.summary.canonicalUrl == detail.summary.canonicalUrl &&
        _eligible(
              snapshot,
            ).where((entry) => chosen.contains(entry.id)).length ==
            chosen.length;
    bool canSubmit() => canUse(verifiedDetail);
    Future<bool> verifyAccess() async {
      if (!canSubmit()) return false;
      StackDetail? fresh;
      if (_public) {
        try {
          fresh = await widget.reader!.detail(_id, active: canSubmit);
          if (!canSubmit()) return false;
          setState(() => _publicDetail = fresh);
          _publicDetailChanges.value++;
        } catch (_) {
          if (canSubmit()) unawaited(_refresh());
          return false;
        }
      } else {
        fresh = await _controller.readDetail(access, _id, owned: _owned);
      }
      if (fresh == null || !canUse(fresh)) return false;
      verifiedDetail = fresh;
      trackedBeforeWrite = _tracked;
      return true;
    }

    if (!canSubmit() ||
        chosen.isEmpty ||
        chosen.any((id) => _status(id) != _untracked)) {
      return;
    }
    _search.focus.unfocus();
    final result = await _sheet<LibraryBulkInsertResult>(
      context,
      _StackBulkLibraryEditor(
        controller: _controller,
        library: _libraryService!,
        lease: access.lease,
        stack: detail.summary,
        series: [
          for (final entry in _eligible(detail))
            if (chosen.contains(entry.id)) entry.series!,
        ],
        canSubmit: canSubmit,
        verifyAccess: verifyAccess,
      ),
    );
    if (!mounted || !_controller.liveAccess(access) || result == null) return;
    _endSelection();
    final message = switch (result.outcome) {
      LibraryBulkInsertOutcome.confirmed => _count(
        'stack_bulk_added',
        result.created,
      ).replaceAll('{skipped}', '${result.skipped}'),
      LibraryBulkInsertOutcome.rejected => _t('stack_bulk_rejected'),
      LibraryBulkInsertOutcome.uncertain => _t('stack_bulk_uncertain'),
    };
    final awaitingReadback =
        result.members == null &&
        result.outcome != LibraryBulkInsertOutcome.rejected;
    AppSnackBar.show(
      context,
      awaitingReadback
          ? '$message ${_t('stack_bulk_refresh_pending')}'
          : message,
      isError: result.outcome != LibraryBulkInsertOutcome.confirmed,
    );
    if (result.outcome != LibraryBulkInsertOutcome.rejected &&
        permission == _libraryPermissionVersion &&
        identical(_detail, verifiedDetail)) {
      if (result.members case final members?) {
        final overlappingRead = _coverageReading.isNotEmpty;
        setState(() {
          if (overlappingRead) _invalidateCoverage();
          _publishCoverage(chosen, members, {
            for (final id in chosen)
              if (_overlayFields(_tracked[id]) !=
                  _overlayFields(trackedBeforeWrite[id]))
                id,
          });
        });
        if (overlappingRead) _scheduleCoverage();
      } else {
        setState(() {
          _invalidateCoverage();
          _coveragePending = true;
        });
      }
    }
  }

  Future<void> _edit(
    StackAccess access,
    StackDetail detail, {
    bool add = false,
  }) async {
    if (!_controller.liveAccess(access)) return;
    _search.focus.unfocus();
    final deleted = await _sheet<bool>(
      context,
      _StackEditor(
        _controller,
        access,
        base: detail,
        startWithAdd: add,
        revealSpoilers: _showSpoilers,
      ),
    );
    if (deleted == true &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    } else if (deleted == false && mounted) {
      if (_detail case final updated?) {
        await _refreshCoverage(access, updated);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _controller,
      _search,
      _search.query,
      SettingsManager(),
      LocalizationService(),
    ]),
    builder: (context, _) {
      final live = _public || _accountLive;
      final access = _accountLive && (!_public || _controller.canRead)
          ? _controller.authorization
          : null;
      final detail = live ? _detail : null;
      final stack = detail?.summary ?? widget.summary;
      final unavailable = _public
          ? _publicUnavailable
          : _controller.isDetailUnavailable(_id);
      final deleted = !_public && _controller.wasDeleted(_id);
      final initialLoading =
          live &&
          !deleted &&
          !unavailable &&
          _initialOverlayPending &&
          _readError == null &&
          (_public || _controller.canRead);
      final showSummary =
          !initialLoading &&
          !_initialFailed &&
          (_public
              ? !unavailable && _stackVisible(stack)
              : live &&
                    _controller.canRead &&
                    !unavailable &&
                    !deleted &&
                    (detail != null || _controller.liveAccess(widget.access)));
      final viewer =
          !_public && live ||
              (_public &&
                  access != null &&
                  _publicViewerAccess == access &&
                  _publicActionsAvailable)
          ? _controller.viewer(_id)
          : null;
      final displayedViewer = _displayViewer(access, viewer);
      final busy = _controller.busy(_id);
      final canEdit =
          showSummary &&
          access != null &&
          _owned &&
          _controller.canWrite &&
          detail?.revision != null &&
          !_reading &&
          !busy &&
          !_stale;
      final canShow = !unavailable && _stackVisible(stack);
      final query = _search.query.text.trim().toLowerCase();
      final eligible = detail == null
          ? <StackEntry>[]
          : _eligible(detail).toList();
      final canAdd =
          access != null &&
          _libraryWritable &&
          !unavailable &&
          !busy &&
          !_stale &&
          !_reading &&
          eligible.any((entry) => _status(entry.id) == _untracked);
      final librarySelection = _addingLibrary && _libraryWritable;
      final visibleStatuses = eligible
          .map((entry) => _status(entry.id))
          .toSet();
      final scopes = <String?>[
        null,
        for (final state in [
          ...LibraryScreenConstants.statusTabs.map((tab) => tab.key),
          _untracked,
        ])
          if (visibleStatuses.contains(state)) state,
      ];
      final canSearch = showSummary && canShow && detail != null;
      final searching = canSearch && _search.visible;
      return PopScope(
        canPop: !searching,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && searching) {
            _search.close();
            _selected.clear();
          }
        },
        child: Actions(
          actions: {
            if (canSearch)
              SearchIntent: CallbackAction<SearchIntent>(
                onInvoke: (_) {
                  _search.open();
                  return null;
                },
              ),
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              appBar: AppBar(
                title: Text(
                  showSummary ? stack.title : _t('collection_stacks'),
                ),
                actions: [
                  if (access != null && showSummary && detail != null)
                    if (_statusError case final error?)
                      Tooltip(
                        message: error,
                        child: TextButton.icon(
                          onPressed: _refresh,
                          icon: Icon(
                            Icons.error_outline,
                            color: context.colors.error,
                          ),
                          label: Text(_t('retry')),
                        ),
                      ),
                  if (canEdit && !searching)
                    IconButton(
                      tooltip: _t('stack_edit'),
                      color: context.colors.accentForeground,
                      onPressed: () => _edit(access, detail!),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                ],
              ),
              body: !live
                  ? _StackNotice(_t('stack_session_changed'))
                  : deleted
                  ? _StackNotice(_t('stack_unavailable'))
                  : !_public && !_controller.canRead
                  ? _StackPermission(_controller, _owner!)
                  : initialLoading
                  ? _StackLoading(
                      caption: _t('stack_detail_loading'),
                      artworkKey: const ValueKey('stack-detail-eren'),
                    )
                  : _initialFailed
                  ? _StackNotice(
                      _readError ??
                          _statusError ??
                          _t('stack_initial_unavailable'),
                      retry: _refresh,
                    )
                  : FloatingSearchViewport(
                      controller: _search,
                      label: _t('stack_search_detail'),
                      clearance: 8,
                      enabled: canSearch,
                      onChanged: (_) => _selected.clear(),
                      onClose: _selected.clear,
                      child: SiblingTabSwipe.pages(
                        index: math.max(0, scopes.indexOf(_filter)),
                        length: scopes.length,
                        onChanged: (index) => _setFilter(scopes[index]),
                        enabled: !_inSelection && !searching,
                        pageBuilder: (context, page) {
                          final filter = scopes[page];
                          final entries = [
                            if (canShow)
                              for (final entry
                                  in detail?.entries ?? const <StackEntry>[])
                                if ((librarySelection
                                        ? _status(entry.id) == _untracked &&
                                              eligible.contains(entry)
                                        : filter == null ||
                                              (_status(entry.id) == filter &&
                                                  eligible.contains(entry))) &&
                                    (query.isEmpty ||
                                        (_seriesVisible(entry.series) &&
                                            entry.series!.matchesAlias(
                                              normalizeSeriesAlias(query),
                                            ))))
                                  entry,
                          ];
                          if (detail != null) {
                            _sortEntries(entries, detail.entries);
                          }
                          final selectable = {
                            for (final entry in entries)
                              if (entry.id case final id?)
                                if (entry.available &&
                                    _seriesVisible(entry.series))
                                  id,
                          };
                          final selected = _selected.intersection(selectable);
                          return ScrollToTopViewport(
                            enabled: !_inSelection,
                            child: MbPullToRefresh(
                              onRefresh: _refresh,
                              child: CustomScrollView(
                                key: PageStorageKey(('stack-detail', filter)),
                                physics: const AlwaysScrollableScrollPhysics(),
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                slivers: [
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        16,
                                        8,
                                        16,
                                        12,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        spacing: 10,
                                        children: [
                                          if (unavailable)
                                            _StackNotice(
                                              _t('stack_unavailable'),
                                              retry: _refresh,
                                            )
                                          else if (_readError case final error?)
                                            _StackNotice(
                                              error,
                                              retry: _refresh,
                                            ),
                                          if (_stale && detail != null)
                                            Text(_t('stack_stale')),
                                          if (showSummary)
                                            _metadata(
                                              stack,
                                              displayedViewer,
                                              eligible,
                                            ),
                                          if (canShow)
                                            if (detail?.description
                                                case final text?)
                                              if (text.isNotEmpty)
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        bottom: 10,
                                                      ),
                                                  child: LibraryNotePreview(
                                                    data: text,
                                                  ),
                                                ),
                                          if ((showSummary ||
                                                  _public && !unavailable) &&
                                              stack.spoiler &&
                                              !_showSpoilers &&
                                              _showRating(stack.rating.name))
                                            OutlinedButton(
                                              onPressed: () {
                                                setState(
                                                  () => _showSpoilers = true,
                                                );
                                                if (detail == null) return;
                                                if (_public) {
                                                  unawaited(
                                                    _refreshPublicOverlays(
                                                      detail,
                                                    ),
                                                  );
                                                } else if (access != null) {
                                                  unawaited(
                                                    _refreshCoverage(
                                                      access,
                                                      detail,
                                                    ),
                                                  );
                                                }
                                              },
                                              child: Text(
                                                _t('stack_reveal_spoilers'),
                                              ),
                                            ),
                                          if (_public &&
                                              canShow &&
                                              detail != null &&
                                              _owner != null &&
                                              _controller.signedIn &&
                                              !_controller.canWrite)
                                            if (_showPermission)
                                              _StackPermission(
                                                _controller,
                                                _owner!,
                                                write: _controller.canRead,
                                              )
                                            else
                                              TextButton(
                                                onPressed: () => setState(
                                                  () => _showPermission = true,
                                                ),
                                                child: Text(
                                                  _t('stack_accounts_actions'),
                                                ),
                                              ),
                                          if (_public &&
                                              access == null &&
                                              canShow &&
                                              detail != null &&
                                              detail.entries.isNotEmpty)
                                            _actionRow(
                                              const SizedBox.shrink(),
                                              sortable: true,
                                            ),
                                          if (access != null &&
                                              detail != null) ...[
                                            if (_inSelection)
                                              _actionRow(
                                                MbEntrance(
                                                  offset: 4,
                                                  child: _selectionActions(
                                                    access,
                                                    detail,
                                                    selectable,
                                                    selected,
                                                    librarySelection
                                                        ? canAdd
                                                        : canEdit,
                                                  ),
                                                ),
                                                sortable:
                                                    canShow &&
                                                    detail.entries.isNotEmpty,
                                              )
                                            else ...[
                                              if (!_public &&
                                                  !_controller.canWrite)
                                                _StackPermission(
                                                  _controller,
                                                  _owner!,
                                                  write: true,
                                                ),
                                              if (!_owned && canShow)
                                                _relationships(
                                                  access,
                                                  stack,
                                                  viewer,
                                                  busy,
                                                ),
                                              _detailActions(
                                                access,
                                                detail,
                                                selectable,
                                                canEdit: canEdit,
                                                canAdd: canAdd,
                                                canShow: canShow,
                                              ),
                                            ],
                                          ],
                                          if ((eligible.isNotEmpty ||
                                                  filter != null) &&
                                              !_addingLibrary)
                                            _statusTags(
                                              eligible,
                                              access,
                                              detail,
                                              filter,
                                            ),
                                          if (detail != null && entries.isEmpty)
                                            Text(
                                              _t(
                                                !_showRating(stack.rating.name)
                                                    ? 'stack_series_hidden'
                                                    : !canShow
                                                    ? 'stack_spoilers'
                                                    : detail.entries.isEmpty
                                                    ? 'stack_empty_detail'
                                                    : 'no_results',
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (entries.isNotEmpty)
                                    _grid(
                                      access,
                                      entries,
                                      detail!.entries,
                                      selected,
                                      selectable,
                                      _addingLibrary ? canAdd : canEdit,
                                    ),
                                  const SliverToBoxAdapter(
                                    child: SizedBox(
                                      height: FloatingSearchAction.clearance,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ),
        ),
      );
    },
  );

  Widget _metadata(
    StackSummary stack,
    StackViewer? viewer,
    List<StackEntry> eligible,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 6,
    children: [
      Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (stack.ownerName.isNotEmpty) Text(stack.ownerName),
          Text(_t('stack_${stack.visibility.name}')),
        ],
      ),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final (index, label) in [
            _count(
              stack.entryCount == 1 ? 'stack_one_series' : 'stack_series_count',
              stack.entryCount,
            ),
            _stackSaves(viewer?.saveCount ?? stack.saveCount),
            _stackVotes(viewer?.voteCount ?? stack.voteCount),
          ].indexed)
            Text(index == 0 ? label : '· $label'),
          if (_libraryReadable && eligible.isNotEmpty)
            _ownershipMetadata(eligible),
        ],
      ),
    ],
  );

  Widget _ownershipMetadata(List<StackEntry> eligible) {
    String label(int count) => '· ${_count('stack_in_library', count)}';
    final style = DefaultTextStyle.of(context).style;
    final placeholder = TextPainter(
      text: TextSpan(text: label(eligible.length), style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final size = Size(
      placeholder.width.ceilToDouble(),
      placeholder.height.ceilToDouble(),
    );
    placeholder.dispose();
    final verified =
        !_coveragePending &&
        !_coverageFailed &&
        eligible.every((entry) => _status(entry.id) != null);
    return SizedBox.fromSize(
      size: size,
      child: verified
          ? Text(
              label(
                eligible.where((entry) => _tracking(entry.id) != null).length,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : null,
    );
  }

  Widget _statusTags(
    List<StackEntry> eligible,
    StackAccess? access,
    StackDetail? detail,
    String? filter,
  ) {
    if (!_libraryReadable || access == null || detail == null) {
      return const SizedBox.shrink();
    }
    final counts = <String, int>{};
    for (final entry in eligible) {
      if (_status(entry.id) case final status?) {
        counts.update(status, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final showCoveragePending =
        !_public &&
        !_coverageFailed &&
        (_coveragePending ||
            eligible.any((entry) => _status(entry.id) == null));
    if (counts.isEmpty &&
        !_coverageFailed &&
        !_coveragePending &&
        filter == null &&
        !showCoveragePending) {
      return const SizedBox.shrink();
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          spacing: 6,
          children: [
            if (_coverageFailed || _coveragePending && _coverageReading.isEmpty)
              TextButton(
                onPressed: () => _refreshCoverage(access, detail),
                child: Text(_t('retry')),
              ),
            if (showCoveragePending)
              Text(
                _t('stack_bulk_refresh_pending'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            for (final status in [
              ...LibraryScreenConstants.statusTabs.map((tab) => tab.key),
              _untracked,
            ])
              if (counts[status] case final count?)
                FilterChip(
                  selected: filter == status,
                  chipAnimationStyle: AppMotion.chipStyle(context),
                  onSelected: (selected) =>
                      _setFilter(selected ? status : null),
                  backgroundColor: status == _untracked
                      ? null
                      : AppConstants.getColorForState(status),
                  selectedColor: status == _untracked
                      ? null
                      : AppConstants.getColorForState(status),
                  checkmarkColor: status == _untracked
                      ? null
                      : AppConstants.getOnColorForState(status),
                  label: Text(
                    '${_t(status)} $count',
                    style: status == _untracked
                        ? null
                        : TextStyle(
                            color: AppConstants.getOnColorForState(status),
                          ),
                  ),
                ),
            ClearFiltersAction(
              active: filter != null,
              onPressed: () => _setFilter(null),
            ),
          ],
        ),
      ),
    );
  }

  void _setFilter(String? filter) => setState(() {
    _filter = filter;
    _selected.clear();
  });

  void _sortEntries(List<StackEntry> entries, List<StackEntry> allEntries) {
    if (_sort == _StackSort.first) return;
    final ranks = {
      for (final (index, entry) in allEntries.indexed)
        entry: entry.rank ?? index + 1,
    };
    const tabs = LibraryScreenConstants.statusTabs;
    int statusOrder(StackEntry entry) {
      final status = _status(entry.id);
      if (status == _untracked) return tabs.length;
      final index = tabs.indexWhere((tab) => tab.key == status);
      return index < 0 ? tabs.length + 1 : index;
    }

    double? rating(StackEntry entry) {
      if (!_seriesVisible(entry.series)) return null;
      final value = double.tryParse(entry.series!.rating);
      return value?.isFinite == true ? value : null;
    }

    int compareRatings(StackEntry a, StackEntry b) {
      final left = rating(a);
      final right = rating(b);
      if (left == null) return right == null ? 0 : 1;
      if (right == null) return -1;
      return _sort == _StackSort.highest
          ? right.compareTo(left)
          : left.compareTo(right);
    }

    entries.sort((a, b) {
      final order = switch (_sort) {
        _StackSort.first => 0,
        _StackSort.last => ranks[b]!.compareTo(ranks[a]!),
        _StackSort.highest || _StackSort.lowest => compareRatings(a, b),
        _StackSort.status => statusOrder(a).compareTo(statusOrder(b)),
      };
      return order == 0 ? ranks[a]!.compareTo(ranks[b]!) : order;
    });
  }

  StackViewer? _displayViewer(StackAccess? access, StackViewer? viewer) {
    final intent = _provisional;
    if (intent == null ||
        intent.access != access ||
        viewer == null ||
        _controller.uncertain(_id) ||
        _stale) {
      return viewer;
    }
    final original = intent.original;
    final relationship = switch (intent.action) {
      StackAction.save || StackAction.unfollow => StackRelationship.saved,
      StackAction.follow => StackRelationship.following,
      StackAction.unsave => StackRelationship.none,
      _ => original.relationship,
    };
    final voted = switch (intent.action) {
      StackAction.vote => true,
      StackAction.unvote => false,
      _ => original.voted,
    };
    int delta(bool before, bool after) => (after ? 1 : 0) - (before ? 1 : 0);
    return StackViewer(
      id: original.id,
      relationship: relationship,
      voted: voted,
      saveCount: math.max(
        0,
        original.saveCount +
            delta(original.saved, relationship != StackRelationship.none),
      ),
      followCount: math.max(
        0,
        original.followCount +
            delta(
              original.followed,
              relationship == StackRelationship.following,
            ),
      ),
      voteCount: math.max(0, original.voteCount + delta(original.voted, voted)),
      libraryCount: original.libraryCount,
    );
  }

  Widget _relationships(
    StackAccess access,
    StackSummary stack,
    StackViewer? viewer,
    bool busy,
  ) {
    final uncertain = _controller.uncertain(_id);
    final enabled =
        viewer != null &&
        _controller.canWrite &&
        !_reservingRelationship &&
        !busy &&
        !_reading &&
        _statusError == null &&
        !_stale &&
        !uncertain;
    Widget button({
      required StackAction action,
      required String description,
      required bool selected,
      IconData? outline,
      IconData? fill,
      int? count,
    }) => _StackRelationshipButton(
      label: description,
      selected: selected,
      onPressed: enabled ? () => _change(access, stack, viewer, action) : null,
      outline: outline,
      fill: fill,
      count: count,
    );

    final displayed = _displayViewer(access, viewer);
    final voted = displayed?.voted ?? false;
    final saved = displayed?.saved ?? false;
    final followed = displayed?.followed ?? false;
    final votes = displayed?.voteCount ?? stack.voteCount;
    final notice = _noticeMatches(viewer) ? _relationshipNotice : null;
    return Row(
      children: [
        button(
          action: voted ? StackAction.unvote : StackAction.vote,
          description:
              "${_t(voted ? 'stack_unvote' : 'stack_vote')} · ${_stackVotes(votes)}",
          selected: voted,
          count: votes,
        ),
        button(
          action: saved ? StackAction.unsave : StackAction.save,
          description: _t(
            followed
                ? 'stack_unsave_and_unfollow'
                : saved
                ? 'stack_unsave'
                : 'save',
          ),
          selected: saved,
          outline: Icons.bookmark_border_rounded,
          fill: Icons.bookmark_rounded,
        ),
        button(
          action: followed ? StackAction.unfollow : StackAction.follow,
          description: _t(
            followed
                ? 'stack_unfollow'
                : saved
                ? 'stack_follow'
                : 'stack_follow_and_save',
          ),
          selected: followed,
          outline: Icons.notifications_none_rounded,
          fill: Icons.notifications_rounded,
        ),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Semantics(
              liveRegion: true,
              child: AnimatedSwitcher(
                key: ValueKey((access, viewer?.followed, uncertain)),
                duration: AppMotion.durationOf(context, AppMotion.fast),
                child: notice != null
                    ? MbEntrance(
                        key: ValueKey(notice),
                        duration: AppMotion.fast,
                        offset: 0,
                        child: Text(
                          _t(notice),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
        if (uncertain)
          IconButton(
            tooltip: _t('stack_outcome_uncertain'),
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
      ],
    );
  }

  Widget _detailActions(
    StackAccess access,
    StackDetail detail,
    Set<int> selectable, {
    required bool canEdit,
    required bool canAdd,
    required bool canShow,
  }) {
    if (detail.entries.isEmpty) {
      return canEdit
          ? FilledButton.tonalIcon(
              onPressed: () => _edit(access, detail, add: true),
              icon: const Icon(Icons.add),
              label: Text(_t('stack_add_series')),
            )
          : const SizedBox.shrink();
    }
    if (!canShow && !canEdit) return const SizedBox.shrink();
    return _actionRow(
      Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (canShow && canEdit && selectable.isNotEmpty)
            OutlinedButton(
              onPressed: () => setState(() => _selecting = true),
              child: Text(_t('stack_select')),
            ),
          if (canShow && _libraryWritable)
            FilledButton.tonal(
              onPressed: canAdd
                  ? () => setState(() => _addingLibrary = true)
                  : null,
              child: Text(_t('stack_add_to_library')),
            ),
          if (canEdit)
            TextButton.icon(
              onPressed: () => _edit(access, detail, add: true),
              icon: const Icon(Icons.add),
              label: Text(_t('stack_add_series')),
            ),
        ],
      ),
      sortable: canShow,
    );
  }

  Widget _actionRow(Widget actions, {required bool sortable}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Expanded(child: actions),
        if (sortable)
          _StackSortMenu(
            value: _sort,
            onChanged: (sort) {
              if (_sort == sort) return;
              setState(() {
                _priorSortOrder = _gridOrder;
                _sortRevision++;
                _sort = sort;
              });
            },
          ),
      ],
    ),
  );

  Widget _selectionActions(
    StackAccess access,
    StackDetail detail,
    Set<int> selectable,
    Set<int> selected,
    bool enabled,
  ) => Wrap(
    spacing: 8,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(_count('stack_selected', selected.length)),
      TextButton(
        onPressed: !enabled || selectable.isEmpty
            ? null
            : () => setState(() {
                _selected
                  ..clear()
                  ..addAll(selectable);
              }),
        child: Text(
          _t(_addingLibrary ? 'stack_bulk_select_all' : 'stack_select_all'),
        ),
      ),
      TextButton(
        onPressed: selected.isEmpty ? null : () => setState(_selected.clear),
        child: Text(_t('stack_clear')),
      ),
      TextButton(onPressed: _endSelection, child: Text(_t('cancel'))),
      FilledButton.tonal(
        style: _addingLibrary
            ? null
            : FilledButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
        onPressed: !enabled || selected.isEmpty
            ? null
            : _addingLibrary
            ? () => _addToLibrary(access, detail, selected)
            : () => _remove(access, detail, selected),
        child: Text(
          _addingLibrary
              ? _count('stack_add_n_to_library', selected.length)
              : _t('stack_remove'),
        ),
      ),
    ],
  );

  Widget _grid(
    StackAccess? access,
    List<StackEntry> entries,
    List<StackEntry> allEntries,
    Set<int> selected,
    Set<int> selectable,
    bool canEdit,
  ) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.crossAxisExtent - 24;
      final columns = (width / 150).floor().clamp(1, 7);
      final cell = (width - (columns - 1) * 12) / columns;
      final titleStyle = Theme.of(context).textTheme.bodyMedium!;
      final noteStyle = Theme.of(context).textTheme.labelLarge!;
      final noteHeight =
          entries.any(
            (entry) =>
                _seriesVisible(entry.series) && entry.note?.isNotEmpty == true,
          )
          ? math.max(36.0, _lineHeight(context, noteStyle) + 8)
          : 0.0;
      final height =
          cell * 1.35 + _lineHeight(context, titleStyle) * 2 + 17 + noteHeight;
      final order = {
        for (final (index, entry) in entries.indexed)
          (entry.rank ?? allEntries.indexOf(entry) + 1): index,
      };
      _gridOrder = order;
      final horizontal = Directionality.of(context) == TextDirection.rtl
          ? -1
          : 1;
      return SliverPadding(
        padding: const EdgeInsets.all(12),
        sliver: SliverGrid.builder(
          itemCount: entries.length,
          findChildIndexCallback: (key) => order[(key as ValueKey<int>).value],
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            mainAxisExtent: height,
          ),
          itemBuilder: (context, index) {
            final entry = entries[index];
            final series = entry.series;
            final visible =
                (!_public || entry.available) && _seriesVisible(series);
            final rank = entry.rank ?? allEntries.indexOf(entry) + 1;
            final previous = _priorSortOrder[rank] ?? index;
            final dx =
                (previous % columns - index % columns) *
                (cell + 12) *
                horizontal;
            final dy = (previous ~/ columns - index ~/ columns) * (height + 12);
            return _StackGridMotion(
              key: ValueKey(rank),
              revision: _sortRevision,
              displacement:
                  visible && dx.abs() <= cell + 12 && dy.abs() <= height + 12
                  ? Offset(dx, dy)
                  : Offset.zero,
              child: _entryCard(
                access,
                entry,
                visible,
                cell,
                rank,
                selected: selected.contains(entry.id),
                selectable: canEdit && selectable.contains(entry.id),
              ),
            );
          },
        ),
      );
    },
  );

  Widget _entryCard(
    StackAccess? access,
    StackEntry entry,
    bool visible,
    double width,
    int rank, {
    required bool selected,
    required bool selectable,
  }) {
    final series = entry.series;
    final entryId = entry.id;
    final tracked = visible ? _tracking(entry.id) : null;
    final hero = 'stack_${_id}_$rank';
    void openSeries() {
      if ((!_public && !_controller.liveAccess(access)) ||
          _detail == null ||
          !_stackVisible(_detail!.summary) ||
          !_seriesVisible(series) ||
          series == null) {
        return;
      }
      Navigator.of(context).push<void>(
        AppTransitions.hierarchy(
          context,
          SeriesDetailScreen(series: series, heroTagPrefix: hero),
        ),
      );
    }

    return Semantics(
      selected: _inSelection ? selected : null,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _inSelection
              ? !selectable || entryId == null
                    ? null
                    : () => setState(() {
                        if (!_selected.add(entryId)) {
                          _selected.remove(entryId);
                        }
                      })
              : visible
              ? openSeries
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              EntryCoverFrame(
                width: width,
                height: width * 1.35,
                children: [
                  if (visible && series != null && !_inSelection)
                    EntryListLayoutHelper.buildCoverImage(
                      series: series,
                      heroTagPrefix: hero,
                      width: width,
                      height: width * 1.35,
                      borderRadius: BorderRadius.circular(7),
                    )
                  else
                    _cover(
                      context,
                      visible ? series?.coverUrl : null,
                      width,
                      width * 1.35,
                      rating: series?.contentRating ?? '',
                    ),
                  PositionedDirectional(
                    bottom: 4,
                    start: 4,
                    child: Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text('#$rank'),
                    ),
                  ),
                  if (visible && series != null && !_inSelection)
                    PositionedDirectional(
                      bottom: 8,
                      end: 6,
                      child: TitleCardRatingBadge(
                        rating: TitleCardRating(
                          series: series,
                          tracking: (
                            entry: tracked,
                            absenceVerified:
                                _libraryReadable &&
                                _verifiedLibraryIds.contains(entryId),
                          ),
                        ),
                      ),
                    ),
                  if (tracked != null && !_inSelection)
                    EntryProgressOverlay(
                      series: series!,
                      entry: tracked,
                      cardWidth: width,
                      progressOverride: null,
                      settings: SettingsManager(),
                      l10n: LocalizationService(),
                    ),
                  PositionedDirectional(
                    top: 6,
                    end: 6,
                    child: MbSelectionMark(
                      visible: _inSelection && selectable,
                      selected: selected,
                    ),
                  ),
                ],
              ),
              if (tracked != null)
                SizedBox(
                  height: 3,
                  width: double.infinity,
                  child: ColoredBox(
                    color: AppConstants.getColorForState(tracked.state),
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        visible
                            ? _title(series!).isEmpty
                                  ? _t('stack_series_unavailable')
                                  : _title(series)
                            : _t(
                                series == null
                                    ? 'stack_series_unavailable'
                                    : 'stack_series_hidden',
                              ),
                        maxLines: 2,
                        style: Theme.of(context).textTheme.bodyMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (visible && entry.note?.isNotEmpty == true)
                        Flexible(
                          child: TextButton(
                            onPressed: _inSelection || entryId == null
                                ? null
                                : () => _showNote(access, entryId),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              _t('stack_entry_note'),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showNote(StackAccess? access, int seriesId) async {
    if ((!_public && !_controller.liveAccess(access)) || _detail == null) {
      return;
    }
    final detailAccess = _controller.detailAccessVersion(_id);
    await showDialog<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: Listenable.merge([
          _controller,
          SettingsManager(),
          _publicDetailChanges,
        ]),
        builder: (context, _) {
          final live =
              _public || _controller.liveAccess(access) && _controller.canRead;
          final detail =
              live &&
                  (_public ||
                      _controller.detailAccessVersion(_id) == detailAccess)
              ? _detail
              : null;
          final note = detail != null && _stackVisible(detail.summary)
              ? detail.entries
                    .where(
                      (entry) =>
                          entry.id == seriesId &&
                          (!_public || entry.available) &&
                          _seriesVisible(entry.series),
                    )
                    .firstOrNull
                    ?.note
              : null;
          return AlertDialog(
            scrollable: true,
            title: Text(_t('stack_entry_note')),
            content: note != null
                ? LibraryNotePreview(data: note)
                : Text(
                    _t(
                      live
                          ? 'stack_unavailable'
                          : _controller.live(_owner)
                          ? 'stack_authorization_changed'
                          : 'stack_session_changed',
                    ),
                  ),
          );
        },
      ),
    );
  }
}

class _StackGridMotion extends StatefulWidget {
  const _StackGridMotion({
    super.key,
    required this.revision,
    required this.displacement,
    required this.child,
  });

  final int revision;
  final Offset displacement;
  final Widget child;

  @override
  State<_StackGridMotion> createState() => _StackGridMotionState();
}

class _StackGridMotionState extends State<_StackGridMotion>
    with SingleTickerProviderStateMixin {
  late final _slide = AnimationController(
    vsync: this,
    duration: AppMotion.base,
    value: 1,
  );

  @override
  void didUpdateWidget(_StackGridMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.displacement == Offset.zero ||
        MediaQuery.disableAnimationsOf(context)) {
      _slide.value = 1;
    } else if (oldWidget.revision != widget.revision) {
      _slide.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _slide,
    child: widget.child,
    builder: (context, child) => Transform.translate(
      offset: MediaQuery.disableAnimationsOf(context)
          ? Offset.zero
          : widget.displacement *
                (1 - AppMotion.emphasized.transform(_slide.value)),
      child: child,
    ),
  );
}

class _StackSortMenu extends StatefulWidget {
  const _StackSortMenu({required this.value, required this.onChanged});

  final _StackSort value;
  final ValueChanged<_StackSort> onChanged;

  @override
  State<_StackSortMenu> createState() => _StackSortMenuState();
}

class _StackSortMenuState extends State<_StackSortMenu> {
  final _anchorFocus = FocusNode();
  final _menu = MenuController();

  @override
  void dispose() {
    _anchorFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final media = MediaQuery.of(context);
    final width = math.min(
      324.0,
      math.max(0.0, media.size.width - media.padding.horizontal - 32),
    );
    final availableHeight =
        media.size.height - media.padding.vertical - media.viewInsets.bottom;
    final stacked = width < 282 || media.textScaler.scale(14) > 18;
    void choose(MenuController controller, _StackSort value) {
      controller.close();
      widget.onChanged(value);
      _anchorFocus.requestFocus();
    }

    return MenuAnchor(
      animated: !media.disableAnimations,
      controller: _menu,
      consumeOutsideTap: true,
      childFocusNode: _anchorFocus,
      alignmentOffset: Offset(-width, 6),
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomEnd,
        backgroundColor: WidgetStatePropertyAll(colors.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        minimumSize: WidgetStatePropertyAll(Size(width, 0)),
        maximumSize: WidgetStatePropertyAll(
          Size(width, math.max(0.0, math.min(420.0, availableHeight - 24))),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(12)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: colors.border),
          ),
        ),
      ),
      menuChildren: [
        Builder(
          builder: (context) {
            final menu = _menu;
            Widget group(String label, _StackSort first, _StackSort last) {
              final heading = Text(_t(label));
              final choices = SegmentedButton<_StackSort>(
                direction: stacked ? Axis.vertical : Axis.horizontal,
                expandedInsets: stacked ? null : EdgeInsets.zero,
                emptySelectionAllowed: true,
                showSelectedIcon: false,
                selected: {
                  if (widget.value == first || widget.value == last)
                    widget.value,
                },
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: colors.accent,
                  selectedForegroundColor: colors.onAccent,
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 6,
                  ),
                ),
                segments: [
                  for (final sort in [first, last])
                    ButtonSegment(
                      value: sort,
                      label: Text(
                        _t('stack_sort_option_${sort.name}'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                ],
                onSelectionChanged: (selection) =>
                    choose(menu, selection.firstOrNull ?? widget.value),
              );
              return Semantics(
                label: _t(label),
                container: true,
                child: stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 6,
                        children: [heading, choices],
                      )
                    : Row(
                        spacing: 8,
                        children: [
                          Expanded(flex: 2, child: heading),
                          Expanded(flex: 3, child: choices),
                        ],
                      ),
              );
            }

            final statusSelected = widget.value == _StackSort.status;
            return SizedBox(
              width: math.max(0.0, width - 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      _t('stack_sort_by'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  group('stack_sort_order', _StackSort.first, _StackSort.last),
                  group(
                    'stack_sort_rating',
                    _StackSort.highest,
                    _StackSort.lowest,
                  ),
                  Semantics(
                    selected: statusSelected,
                    child: MenuItemButton(
                      onPressed: () => choose(menu, _StackSort.status),
                      trailingIcon: statusSelected
                          ? const Icon(Icons.check, size: 18)
                          : null,
                      style: TextButton.styleFrom(
                        shape: const StadiumBorder(),
                        minimumSize: const Size(0, 44),
                        backgroundColor: statusSelected ? colors.accent : null,
                        foregroundColor: statusSelected
                            ? colors.onAccent
                            : null,
                      ),
                      child: Text(_t('stack_sort_status')),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
      builder: (context, menu, _) => IconButton(
        focusNode: _anchorFocus,
        tooltip: _t('stack_sort'),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.sort),
      ),
    );
  }
}

class _StackRelationshipButton extends StatelessWidget {
  const _StackRelationshipButton({
    required this.label,
    required this.selected,
    required this.onPressed,
    this.outline,
    this.fill,
    this.count,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;
  final IconData? outline;
  final IconData? fill;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final duration = AppMotion.durationOf(context, AppMotion.base);
    final ink = onPressed == null ? colors.textMuted : colors.text;
    final active = colors.accentOn(colors.surface, minimum: 3);
    return Semantics(
      selected: selected,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Semantics(
          label: label,
          child: TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: ExcludeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 3,
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: selected ? 1 : 0),
                    duration: duration,
                    curve: AppMotion.emphasized,
                    builder: (context, value, _) {
                      final moving = math.sin(math.pi * value);
                      final color = Color.lerp(ink, active, value)!;
                      final icon = outline == null
                          ? CustomPaint(
                              key: const ValueKey('stack-vote-arrow'),
                              painter: _StackVoteArrow(ink, active, value),
                              size: const Size.square(24),
                            )
                          : Stack(
                              alignment: Alignment.center,
                              children: [
                                Icon(outline, size: 24, color: color),
                                Icon(
                                  fill,
                                  size: 24,
                                  color: active.withValues(alpha: value),
                                ),
                              ],
                            );
                      return Transform.rotate(
                        angle: outline == Icons.notifications_none_rounded
                            ? moving * math.sin(value * 6 * math.pi) * .20
                            : 0,
                        child: Transform.scale(
                          scale: 1 + moving * .09,
                          child: icon,
                        ),
                      );
                    },
                  ),
                  if (count != null)
                    AnimatedSwitcher(
                      duration: duration,
                      child: Text(
                        '$count',
                        key: ValueKey(count),
                        style: TextStyle(color: ink),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StackVoteArrow extends CustomPainter {
  const _StackVoteArrow(this.outline, this.fill, this.progress);

  final Color outline;
  final Color fill;
  final double progress;

  static final _arrow = Path()
    ..moveTo(12, 3)
    ..lineTo(21, 12)
    ..lineTo(16, 12)
    ..lineTo(16, 21)
    ..lineTo(8, 21)
    ..lineTo(8, 12)
    ..lineTo(3, 12)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(_arrow, Paint()..color = fill.withValues(alpha: progress));
    canvas.drawPath(
      _arrow,
      Paint()
        ..color = Color.lerp(outline, fill, progress)!
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2.3,
    );
  }

  @override
  bool shouldRepaint(_StackVoteArrow oldDelegate) =>
      progress != oldDelegate.progress ||
      fill != oldDelegate.fill ||
      outline != oldDelegate.outline;
}
