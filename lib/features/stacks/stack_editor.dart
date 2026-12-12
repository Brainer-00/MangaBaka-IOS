part of 'stack_ui.dart';

class AddToStackAction extends StatelessWidget {
  const AddToStackAction({super.key, required this.series});

  final Series series;

  static Future<void> open(BuildContext context, Series series) async {
    if (!getIt.isRegistered<StackController>() ||
        series.state != 'active' ||
        series.mergedWith != null ||
        int.tryParse(series.id) == null) {
      return;
    }
    final controller = getIt<StackController>();
    final owner = controller.lease;
    if (owner == null) return;
    final added = await _sheet<StackAccess>(
      context,
      _StackPicker(controller, owner, series),
    );
    if (added != null && context.mounted && controller.liveAccess(added)) {
      AppSnackBar.show(context, _t('stack_series_added'));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!getIt.isRegistered<StackController>() ||
        series.state != 'active' ||
        int.tryParse(series.id) == null) {
      return const SizedBox.shrink();
    }
    final controller = getIt<StackController>();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final owner = controller.lease;
        if (owner == null) return const SizedBox.shrink();
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 4),
            child: TextButton.icon(
              icon: const Icon(Icons.playlist_add),
              label: Text(_t('stack_add_to')),
              onPressed: () => open(context, series),
            ),
          ),
        );
      },
    );
  }
}

class _StackPicker extends StatefulWidget {
  const _StackPicker(this.controller, this.owner, this.series);

  final StackController controller;
  final LibraryCacheLease owner;
  final Series series;

  @override
  State<_StackPicker> createState() => _StackPickerState();
}

class _StackPickerState extends State<_StackPicker>
    with EditorDismissal<_StackPicker> {
  List<OwnedSeriesStack>? _stacks;
  final _previews = <int, StackSummary>{};
  String? _previewRatingsKey;
  String? _failure;
  bool _loading = false;
  bool _saving = false;
  bool _uncertain = false;
  StackAccess? _access;
  StackController get _controller => widget.controller;
  LibraryCacheLease get _owner => widget.owner;
  bool get _live => _controller.live(_owner);
  bool _current(StackAccess access) =>
      mounted && _controller.liveAccess(access);
  int get _seriesId => int.parse(widget.series.id);

  @override
  bool get exitLocked => _saving && _live;
  @override
  bool get hasPendingEdits => false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_permissionsChanged);
    _permissionsChanged();
  }

  void _permissionsChanged() {
    final access = _live ? _controller.authorization : null;
    if (access == _access) return;
    _access = access;
    _stacks = null;
    _previews.clear();
    _previewRatingsKey = null;
    _failure = null;
    _loading = false;
    _saving = false;
    _uncertain = false;
    if (access != null && _controller.canRead) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_current(access)) unawaited(_load());
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_permissionsChanged);
    super.dispose();
  }

  Future<void> _load() async {
    final access = _access;
    if (access == null ||
        !_current(access) ||
        _loading ||
        !_controller.canRead) {
      return;
    }
    setState(() {
      _loading = true;
      _failure = null;
    });
    try {
      final stacks = await _controller.service.forSeries(access, _seriesId);
      if (_current(access)) {
        setState(() {
          _stacks = stacks;
          _uncertain = false;
        });
        unawaited(_loadPreviews(access, stacks));
      }
    } catch (error) {
      if (_current(access)) setState(() => _failure = _error(error));
    } finally {
      if (_current(access)) setState(() => _loading = false);
    }
  }

  Future<void> _loadPreviews(
    StackAccess access,
    List<OwnedSeriesStack> stacks,
  ) async {
    final ratings = _previewRatings();
    final ratingsKey = ratings.join(',');
    bool current() =>
        _current(access) &&
        identical(_stacks, stacks) &&
        _previewRatings().join(',') == ratingsKey;
    final missing = {
      for (final stack in stacks)
        if (_controller.previewSummary(stack.id, ratings) == null) stack.id,
    };
    if (missing.isEmpty) return;
    Uri? next;
    try {
      do {
        final page = await _controller.service.list(
          access,
          StackSection.created,
          ratings,
          next: next,
          active: current,
        );
        if (!current()) return;
        setState(() {
          if (_previewRatingsKey != ratingsKey) _previews.clear();
          _previewRatingsKey = ratingsKey;
          for (final summary in page.items) {
            if (missing.remove(summary.id) && !summary.spoiler) {
              _previews[summary.id] = summary;
            }
          }
        });
        next = page.next;
      } while (next != null && missing.isNotEmpty);
    } catch (_) {
      // Membership is still usable if the separate cover preview read fails.
    }
  }

  Future<void> _add(StackAccess access, OwnedSeriesStack stack) async {
    if (!_current(access) ||
        !_controller.canWrite ||
        _saving ||
        _loading ||
        _uncertain) {
      return;
    }
    setState(() {
      _saving = true;
      _failure = null;
    });
    try {
      final base = await _controller.readDetail(access, stack.id, owned: true);
      if (!_current(access) || base == null) return;
      final draft = StackDraft.fromDetail(base);
      if (!draft.entries.any((entry) => entry.id == _seriesId)) {
        draft.entries.add(StackEntry(_seriesId, series: widget.series));
        final saved = await _controller.update(access, draft);
        if (saved == null) return;
      }
      if (mounted &&
          _controller.liveAccess(access) &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, access);
      }
    } catch (error) {
      if (!_current(access)) return;
      setState(() {
        _failure = _error(error);
        _uncertain =
            error is StackFailure && (error.uncertain || error.status == 409);
      });
    } finally {
      if (_current(access)) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final stacks = _live && _controller.canRead
          ? _stacks ?? const <OwnedSeriesStack>[]
          : const <OwnedSeriesStack>[];
      return guardEditorDismissal(
        _editorSheet(
          context,
          compact: true,
          canDrag: () => !exitLocked,
          dismiss: requestEditorDismissal,
          body: (scroll) => ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .72,
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: CustomScrollView(
                      controller: scroll,
                      // Small pickers fit their rows. Larger catalogues use a bounded,
                      // lazy viewport even when rows wrap at large text sizes.
                      shrinkWrap: stacks.length <= 6,
                      physics: const ClampingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      ),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      slivers: [
                        SliverPadding(
                          padding: _stackEditorInsets.copyWith(bottom: 0),
                          sliver: SliverList.list(
                            children: [
                              Text(
                                _t('stack_add_to'),
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              if (!_live)
                                _StackNotice(_t('stack_session_changed'))
                              else if (!_controller.canRead)
                                _StackPermission(_controller, _owner)
                              else ...[
                                if (!_controller.canWrite)
                                  _StackPermission(
                                    _controller,
                                    _owner,
                                    write: true,
                                  ),
                                if (_loading || _saving)
                                  const LinearProgressIndicator(),
                                if (_failure case final failure?)
                                  _StackNotice(
                                    failure,
                                    retry: _saving ? null : _load,
                                  ),
                                if (!_loading && _stacks?.isEmpty == true)
                                  _StackNotice(_t('stack_no_eligible')),
                              ],
                            ],
                          ),
                        ),
                        SliverPadding(
                          padding: _stackEditorInsets.copyWith(
                            top: 0,
                            bottom: 0,
                          ),
                          sliver: SliverList.builder(
                            itemCount: stacks.length,
                            itemBuilder: (context, index) {
                              final stack = stacks[index];
                              return ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: ListenableBuilder(
                                  listenable: SettingsManager(),
                                  builder: (context, _) =>
                                      _stackPickerThumbnail(stack.id),
                                ),
                                title: Text(stack.title),
                                subtitle: stack.contains
                                    ? Text(_t('stack_already_added'))
                                    : null,
                                trailing: Icon(
                                  stack.contains ? Icons.check : Icons.add,
                                ),
                                enabled:
                                    stack.canAdd &&
                                    !stack.contains &&
                                    !_loading &&
                                    !_saving &&
                                    !_uncertain &&
                                    _controller.canWrite,
                                onTap: _addAction(stack),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: _stackEditorInsets.copyWith(top: 0),
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        onPressed: exitLocked ? null : requestEditorDismissal,
                        child: Text(_t('close')),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  VoidCallback? _addAction(OwnedSeriesStack stack) {
    final access = _access;
    return access == null ? null : () => _add(access, stack);
  }

  Widget _stackPickerThumbnail(int id) {
    final ratings = _previewRatings();
    final preview =
        _controller.previewSummary(id, ratings) ??
        (_previewRatingsKey == ratings.join(',') ? _previews[id] : null);
    final fanned =
        SettingsManager().discoveryStackStyle == DiscoveryStackStyle.fanned;
    return SizedBox(
      width: 62,
      height: 42,
      child: _StackCoverPolicy(
        covers: preview?.covers.take(4).toList() ?? const [],
        builder: (context, covers, ratings, blurUnknown) {
          final allowed = [
            for (final cover in covers)
              if ((cover.rating ?? ratings[cover.seriesId])
                  case final String rating when _showRating(rating))
                StackCover(cover.seriesId, cover.url, rating: rating)
              else if (cover.rating == null && ratings[cover.seriesId] == null)
                cover,
          ];
          return fanned
              ? _FannedStackArtwork(covers: allowed, blurUnknown: blurUnknown)
              : Row(
                  spacing: 2,
                  children: [
                    for (var slot = 0; slot < 3; slot++)
                      _stackCover(
                        context,
                        allowed.elementAtOrNull(slot),
                        19,
                        29,
                        radius: 3,
                        blurUnknown: blurUnknown,
                      ),
                  ],
                );
        },
      ),
    );
  }
}

class _StackEditor extends StatefulWidget {
  const _StackEditor(
    this.controller,
    this.access, {
    this.base,
    this.startWithAdd = false,
    this.revealSpoilers = false,
  });

  final StackController controller;
  final StackAccess access;
  final StackDetail? base;
  final bool startWithAdd;
  final bool revealSpoilers;

  @override
  State<_StackEditor> createState() => _StackEditorState();
}

class _StackEditorState extends State<_StackEditor>
    with EditorDismissal<_StackEditor> {
  bool get _showStackCovers =>
      widget.base?.summary.spoiler != true || widget.revealSpoilers;
  late final _titleField = TextEditingController(
    text: widget.base?.summary.title,
  );
  late final _description = TextEditingController(
    text: widget.base?.description,
  );
  final _query = TextEditingController();
  final _queryFocus = FocusNode();
  late final StackDraft? _draft = widget.base == null
      ? null
      : StackDraft.fromDetail(widget.base!);
  late bool _adding = widget.startWithAdd;
  final _catalogueTarget = GlobalKey();

  void _openCatalogue() {
    setState(() => _adding = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _catalogueTarget.currentContext;
      if (!mounted || !_enabled || target == null) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          duration: AppMotion.durationOf(target, AppMotion.base),
          curve: AppMotion.emphasized,
        ),
      );
    });
  }

  Timer? _debounce;
  int _searchVersion = 0;
  bool _searching = false;
  bool _saving = false;
  int? _dragIndex;
  bool get _reordering => _dragIndex != null;
  bool _edited = false;
  bool _refreshRequired = false;
  String? _type;
  String? _ratingFilter;
  late String _searchPolicy;
  SearchFilters get _catalogueFilters =>
      SearchFilters(contentRating: [?_ratingFilter]);
  String? _errorText;
  String? _searchError;
  List<Series> _results = const [];
  static const _mediaTypes = [
    'manga',
    'novel',
    'manhwa',
    'manhua',
    'oel',
    'other',
  ];

  StackController get _controller => widget.controller;
  late final int? _detailAccess;
  bool get _authorized =>
      _controller.liveAccess(widget.access) && _controller.canRead;
  bool get _available =>
      widget.base == null ||
      (_controller.detailAccessVersion(widget.base!.summary.id) ==
              _detailAccess &&
          _controller.detail(widget.base!.summary.id) != null);
  bool get _live => _authorized && _available;
  String get _inactiveMessage => !_controller.live(widget.access.lease)
      ? 'stack_session_changed'
      : _authorized
      ? 'stack_unavailable'
      : 'stack_authorization_changed';
  bool get _enabled =>
      _live &&
      _controller.canWrite &&
      !_saving &&
      !_refreshRequired &&
      (widget.base == null
          ? !_controller.createUncertain
          : !_controller.isDetailStale(widget.base!.summary.id) &&
                _controller.detail(widget.base!.summary.id)?.revision ==
                    widget.base!.revision &&
                !_controller.busy(widget.base!.summary.id));

  @override
  bool get exitLocked => (_saving && _live) || (_reordering && _enabled);
  @override
  bool get hasPendingEdits =>
      _live &&
      (_edited ||
          _titleField.text != (widget.base?.summary.title ?? '') ||
          _description.text != (widget.base?.description ?? ''));

  @override
  void initState() {
    super.initState();
    _searchPolicy = _ratings().join(',');
    SettingsManager().addListener(_searchPolicyChanged);
    final id = widget.base?.summary.id;
    _detailAccess = id == null ? null : _controller.detailAccessVersion(id);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    SettingsManager().removeListener(_searchPolicyChanged);
    _titleField.dispose();
    _description.dispose();
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  void _searchPolicyChanged() {
    final policy = _ratings().join(',');
    if (_searchPolicy == policy) return;
    _searchPolicy = policy;
    if (_adding && _live) _search();
  }

  void _change(VoidCallback action) => setState(() {
    action();
    _edited = true;
    _errorText = null;
  });

  void _search() {
    final request = ++_searchVersion;
    _debounce?.cancel();
    final query = _query.text.trim();
    final rating = _ratingFilter;
    final type = _type;
    final canSearch =
        query.isNotEmpty && (rating == null || _showRating(rating));
    setState(() {
      _searching = canSearch;
      _searchError = null;
      _results = [];
    });
    if (!canSearch) return;
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted || !_live) return;
      try {
        final results = await getIt<SeriesSearchService>().searchSeriesByName(
          query,
          type: type,
          extraParams: {
            if (rating != null) 'content_rating': [rating],
          },
        );
        if (!mounted || !_live || request != _searchVersion) return;
        setState(() {
          _results = results
              .where(
                (series) =>
                    _showRating(series.contentRating) &&
                    (rating == null || series.contentRating == rating),
              )
              .toList();
          _searching = false;
        });
      } catch (error) {
        if (!mounted || !_live || request != _searchVersion) return;
        setState(() {
          _searchError = _error(error);
          _searching = false;
        });
      }
    });
  }

  Future<void> _save() async {
    if (!_enabled) return;
    final draft = _draft;
    if (draft != null) {
      draft.title = _titleField.text;
      if (_description.text != (draft.base.description ?? '') ||
          draft.base.description != null) {
        draft.description = _description.text;
      }
      if (draft.validationError case final error?) {
        setState(() => _errorText = _t(error));
        return;
      }
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _errorText = null;
    });
    try {
      final saved = draft == null
          ? await _controller.create(widget.access, _titleField.text)
          : await _controller.update(widget.access, draft);
      if (mounted &&
          _live &&
          saved != null &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, draft == null ? saved : false);
      }
    } catch (error) {
      if (!mounted || !_live) return;
      setState(() {
        _errorText = _error(error);
        if (error is StackFailure && (error.uncertain || error.status == 409)) {
          _refreshRequired = true;
        }
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final base = widget.base!;
    if (!_enabled ||
        !await _confirm(
          context,
          _controller,
          widget.access,
          'stack_delete',
          _t('stack_delete_confirm').replaceAll('{title}', base.summary.title),
          available: () => _available,
        )) {
      return;
    }
    if (!mounted || !_enabled) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _saving = true);
    try {
      final deleted = await _controller.delete(widget.access, base);
      if (mounted &&
          _authorized &&
          deleted &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (!mounted || !_live) return;
      setState(() {
        _errorText = _error(error);
        if (error is StackFailure && (error.uncertain || error.status == 409)) {
          _refreshRequired = true;
        }
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _move(int from, int to) {
    final entries = _draft!.entries;
    if (to < 0 || to >= entries.length || !_enabled) return;
    _change(() => entries.insert(to, entries.removeAt(from)));
  }

  Future<void> _note(int index) async {
    final entry = _draft!.entries[index];
    FocusScope.of(context).unfocus();
    final note = await _sheet<String>(
      context,
      _StackEntryNote(
        _controller,
        () => _live,
        () => _inactiveMessage,
        entry.note,
      ),
    );
    if (!mounted || !_enabled || note == null) return;
    _change(
      () => _draft.entries[index] = entry.withNote(note.isEmpty ? null : note),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _controller,
      SettingsManager(),
      LocalizationService(),
    ]),
    builder: (context, _) {
      final draft = _draft;
      final enabled = _enabled;
      final form = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(
            _t(draft == null ? 'stack_create_title' : 'stack_edit'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (draft != null && _adding) ..._catalogue(draft, enabled),
          DetailedEditorField(
            label: _t('stack_title'),
            child: TextField(
              controller: _titleField,
              enabled: enabled,
              decoration: detailedEditorDecoration(context),
            ),
          ),
          if (draft == null) Text(_t('stack_create_help')),
          if (draft != null) ..._fields(draft, enabled),
        ],
      );
      final actions = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (_errorText case final error?)
            Text(error, style: TextStyle(color: context.colors.error)),
          if (_saving) const LinearProgressIndicator(),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            children: [
              TextButton(
                onPressed: exitLocked ? null : requestEditorDismissal,
                child: Text(_t('cancel')),
              ),
              FilledButton(
                onPressed: enabled && !_reordering ? _save : null,
                child: Text(_t(draft == null ? 'stack_create' : 'save')),
              ),
            ],
          ),
          if (draft != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: context.colors.error,
                ),
                onPressed: enabled && !_reordering ? _delete : null,
                icon: const Icon(Icons.delete_outline),
                label: Text(_t('stack_delete')),
              ),
            ),
        ],
      );
      return guardEditorDismissal(
        _editorSheet(
          context,
          compact: draft == null,
          canDrag: () => !exitLocked,
          dismiss: requestEditorDismissal,
          body: (scroll) => SafeArea(
            top: false,
            child: _live && draft != null
                ? Listener(
                    onPointerCancel: (_) {
                      if (_reordering) setState(() => _dragIndex = null);
                    },
                    child: ReorderableListView.builder(
                      scrollController: scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: _stackEditorInsets,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      buildDefaultDragHandles: false,
                      header: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: form,
                      ),
                      footer: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: actions,
                      ),
                      itemCount: draft.entries.length,
                      onReorderStart: (index) =>
                          setState(() => _dragIndex = index),
                      onReorderEnd: (insertion) {
                        final start = _dragIndex;
                        if (start != null &&
                            (insertion == start || insertion == start + 1)) {
                          setState(() => _dragIndex = null);
                        }
                      },
                      onReorderItem: (from, to) {
                        setState(() => _dragIndex = null);
                        _move(from, to);
                      },
                      itemBuilder: (context, index) =>
                          _entryMenu(index, draft.entries[index], enabled),
                    ),
                  )
                : SingleChildScrollView(
                    controller: scroll,
                    physics: const ClampingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: _stackEditorInsets,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    child: !_live
                        ? _StackNotice(
                            _t(_inactiveMessage),
                            retry: requestEditorDismissal,
                            label: 'close',
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 12,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [form, actions],
                          ),
                  ),
          ),
        ),
      );
    },
  );

  List<Widget> _catalogue(StackDraft draft, bool enabled) => [
    DetailedEditorField(
      key: _catalogueTarget,
      label: _t('stack_search_catalogue'),
      child: TextField(
        controller: _query,
        focusNode: _queryFocus,
        enabled: enabled,
        textInputAction: TextInputAction.search,
        onChanged: (_) => _search(),
        onSubmitted: (_) => _queryFocus.unfocus(),
        decoration: detailedEditorDecoration(context).copyWith(
          suffixIcon: EditorSearchClear(
            controller: _query,
            focus: _queryFocus,
            enabled: enabled,
            onCleared: _search,
          ),
        ),
      ),
    ),
    Wrap(
      spacing: 12,
      children: [
        DropdownButton<String>(
          value: _type ?? '',
          onChanged: enabled
              ? (type) {
                  _type = type?.isEmpty == true ? null : type;
                  _search();
                }
              : null,
          items: [
            DropdownMenuItem(value: '', child: Text(_t('stack_all_types'))),
            for (final type in _mediaTypes)
              DropdownMenuItem(
                value: type,
                child: Text(_t('stack_type_$type')),
              ),
          ],
        ),
        DropdownButton<String>(
          value: _ratingFilter ?? '',
          onChanged: enabled
              ? (rating) {
                  _ratingFilter = rating?.isEmpty == true ? null : rating;
                  _search();
                }
              : null,
          items: [
            DropdownMenuItem(value: '', child: Text(_t('stack_rating'))),
            for (final rating in ContentRatingFilter.all)
              DropdownMenuItem(
                value: rating,
                child: Text(_t('stack_rating_$rating')),
              ),
          ],
        ),
      ],
    ),
    RestrictedContentNotice(filters: _catalogueFilters),
    if (_searching) const LinearProgressIndicator(),
    if (_searchError case final error?) _StackNotice(error, retry: _search),
    if (!_searching &&
        _searchError == null &&
        _query.text.trim().isNotEmpty &&
        !allRequestedRatingsBlocked(_catalogueFilters) &&
        _results.isEmpty)
      Text(_t('no_results')),
    if (_results.isNotEmpty)
      SizedBox(
        height: math.min(260, MediaQuery.sizeOf(context).height * .35),
        child: ListView.builder(
          primary: false,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: _results.length,
          itemBuilder: (context, index) {
            final series = _results[index];
            final id = int.tryParse(series.id);
            final chosen = draft.entries.any((entry) => entry.id == id);
            return TextFieldTapRegion(
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: _seriesThumbnail(
                  context,
                  !chosen || _showStackCovers ? series : null,
                ),
                title: Text(
                  _title(series),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Icon(chosen ? Icons.check : Icons.add),
                onTap:
                    !enabled ||
                        chosen ||
                        id == null ||
                        series.state != 'active' ||
                        draft.entries.length >= StackDraft.maxEntries
                    ? null
                    : () => _change(
                        () => draft.entries.add(
                          StackEntry(
                            id,
                            series: series,
                            available: series.state == 'active',
                          ),
                        ),
                      ),
              ),
            );
          },
        ),
      ),
    Text(_count('stack_selected', draft.entries.length)),
    if (draft.entries.isNotEmpty)
      SizedBox(
        height: 110,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: draft.entries.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, index) {
            final entry = draft.entries[index];
            final series = entry.series;
            return Stack(
              children: [
                _seriesThumbnail(
                  context,
                  _showStackCovers ? series : null,
                  width: 72,
                ),
                PositionedDirectional(
                  top: 0,
                  end: 0,
                  child: IconButton.filledTonal(
                    tooltip: _t('stack_remove'),
                    onPressed: enabled
                        ? () => _change(() => draft.entries.removeAt(index))
                        : null,
                    icon: const Icon(Icons.close),
                  ),
                ),
              ],
            );
          },
        ),
      ),
  ];

  List<Widget> _fields(StackDraft draft, bool enabled) => [
    LibraryNotesEditor(
      controller: _description,
      enabled: enabled,
      label: _t('stack_description'),
      decoration: detailedEditorDecoration(context),
      validator: (value) => (value?.runes.length ?? 0) > 10000
          ? _t('stack_markdown_limit')
          : null,
    ),
    DetailedEditorField(
      label: _t('stack_visibility'),
      child: DropdownButtonFormField<StackVisibility>(
        initialValue: draft.visibility,
        isExpanded: true,
        decoration: detailedEditorDecoration(context),
        onChanged: enabled
            ? (value) => _change(() => draft.visibility = value!)
            : null,
        items: [
          for (final value in StackVisibility.values)
            DropdownMenuItem(
              value: value,
              child: Text(_t('stack_${value.name}')),
            ),
        ],
      ),
    ),
    Padding(
      padding: detailedEditorFieldInset,
      child: Text(_t('stack_${draft.visibility.name}_help')),
    ),
    DetailedEditorField(
      label: _t('stack_rating'),
      child: DropdownButtonFormField<StackRating>(
        initialValue: draft.rating,
        isExpanded: true,
        decoration: detailedEditorDecoration(context),
        onChanged: enabled
            ? (value) => _change(() => draft.rating = value!)
            : null,
        items: [
          for (final value in StackRating.values)
            DropdownMenuItem(
              value: value,
              child: Text(_t('stack_rating_${value.name}')),
            ),
        ],
      ),
    ),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(_t('stack_spoilers')),
      value: draft.spoiler,
      onChanged: enabled && !draft.base.spoilerLocked
          ? (value) => _change(() => draft.spoiler = value)
          : null,
    ),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(_t('stack_comments')),
      value: draft.comments,
      onChanged: enabled
          ? (value) => _change(() => draft.comments = value)
          : null,
    ),
    if (!_adding)
      OutlinedButton.icon(
        onPressed: enabled ? _openCatalogue : null,
        icon: const Icon(Icons.add),
        label: Text(_t('stack_add_series')),
      ),
  ];

  Widget _entryMenu(int index, StackEntry entry, bool enabled) => ListTile(
    key: ValueKey(entry.id),
    contentPadding: EdgeInsets.zero,
    leading: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Text('#${index + 1}'),
        _seriesThumbnail(context, _showStackCovers ? entry.series : null),
      ],
    ),
    title: Text(
      entry.series == null
          ? _t('stack_series_unavailable')
          : !_showRating(entry.series!.contentRating)
          ? _t('stack_series_hidden')
          : _title(entry.series!),
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(
          dimension: 48,
          child: enabled
              ? ReorderableDragStartListener(
                  key: ValueKey('stack_drag_${entry.id}'),
                  index: index,
                  child: Tooltip(
                    message: _t('stack_reorder'),
                    triggerMode: TooltipTriggerMode.manual,
                    child: const Center(child: Icon(Icons.drag_handle)),
                  ),
                )
              : Icon(Icons.drag_handle, color: context.colors.textMuted),
        ),
        PopupMenuButton<String>(
          enabled: enabled && !_reordering,
          onSelected: (action) {
            switch (action) {
              case 'note':
                unawaited(_note(index));
              case 'up':
                _move(index, index - 1);
              case 'down':
                _move(index, index + 1);
              case 'remove':
                _change(() => _draft!.entries.removeAt(index));
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'note', child: Text(_t('stack_entry_note'))),
            PopupMenuItem(
              value: 'up',
              enabled: index > 0,
              child: Text(_t('stack_move_up')),
            ),
            PopupMenuItem(
              value: 'down',
              enabled: index < _draft!.entries.length - 1,
              child: Text(_t('stack_move_down')),
            ),
            PopupMenuItem(value: 'remove', child: Text(_t('stack_remove'))),
          ],
        ),
      ],
    ),
  );
}

class _StackEntryNote extends StatefulWidget {
  const _StackEntryNote(
    this.controller,
    this.available,
    this.inactiveMessage,
    this.original,
  );

  final StackController controller;
  final bool Function() available;
  final String Function() inactiveMessage;
  final String? original;

  @override
  State<_StackEntryNote> createState() => _StackEntryNoteState();
}

class _StackEntryNoteState extends State<_StackEntryNote>
    with EditorDismissal<_StackEntryNote> {
  late final _text = TextEditingController(text: widget.original);
  final _form = GlobalKey<FormState>();
  bool get _live => widget.available() && widget.controller.canWrite;

  @override
  bool get exitLocked => false;
  @override
  bool get hasPendingEdits => _live && _text.text != (widget.original ?? '');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) => guardEditorDismissal(
      _editorSheet(
        context,
        compact: true,
        canDrag: () => true,
        dismiss: requestEditorDismissal,
        body: (scroll) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            controller: scroll,
            physics: const ClampingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            padding: _stackEditorInsets,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Form(
              key: _form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_live)
                    LibraryNotesEditor(
                      controller: _text,
                      enabled: true,
                      label: _t('stack_entry_note'),
                      decoration: detailedEditorDecoration(context),
                      validator: (value) => (value?.runes.length ?? 0) > 5000
                          ? _t('stack_markdown_limit')
                          : null,
                    )
                  else
                    Text(_t(widget.inactiveMessage())),
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: requestEditorDismissal,
                        child: Text(_t('cancel')),
                      ),
                      FilledButton(
                        onPressed: !_live
                            ? null
                            : () {
                                if (!_form.currentState!.validate()) return;
                                FocusManager.instance.primaryFocus?.unfocus();
                                Navigator.pop(context, _text.text);
                              },
                        child: Text(_t('save')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
