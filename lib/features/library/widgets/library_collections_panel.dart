import 'dart:async';

import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';
import 'package:mangabaka_app/shared/widgets/sibling_tab_swipe.dart';
import 'package:mangabaka_app/core/widgets/design/mb_segmented_selector.dart';
import 'package:mangabaka_app/shared/widgets/floating_search_action.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/widgets/search/editor_search_clear.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:mangabaka_app/core/widgets/guarded_draggable_sheet.dart';
import 'package:mangabaka_app/shared/widgets/app_shortcuts.dart';
import 'package:mangabaka_app/features/library/widgets/collection_header_search.dart';
import 'package:mangabaka_app/core/database/database.dart'
    show LibraryCacheLease;
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/core/widgets/app_snack_bar.dart';
import 'package:mangabaka_app/core/widgets/design/detailed_editor_field.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/core/widgets/design/mb_selection_mark.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/widgets/login/mb_login_prompt.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';
import 'package:mangabaka_app/features/series/widgets/entry_list_item.dart';
import 'package:mangabaka_app/features/stacks/stack_controller.dart';
import 'package:mangabaka_app/features/stacks/stack_ui.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/core/widgets/mb_pull_to_refresh.dart';

part 'library_collection_detail.dart';
part 'library_collection_sheets.dart';

String _t(String key) => LocalizationService().translate(key);

String _count(int? count) => count == null
    ? _t('collection_count_unavailable')
    : _t(
        count == 1 ? 'collection_one_title' : 'collection_title_count',
      ).replaceAll('{count}', '$count');

String _title(Series series) =>
    series.getDisplayTitle(SettingsManager().defaultTitleLanguage);

bool _contentVisible(LibraryEntry entry) {
  final preferences = SettingsManager().contentPreferences;
  final rating = entry.series.contentRating.toLowerCase();
  return ContentRatingFilter.all.contains(rating) &&
      (preferences.isEmpty || preferences.contains(rating));
}

bool _matches(LibraryEntry entry, String query) =>
    entry.series.matchesAlias(normalizeSeriesAlias(query));

void _openSeries(BuildContext context, Series series) => Navigator.of(
  context,
).push(AppTransitions.detail(context, SeriesDetailScreen(series: series)));

/// A scrollable selector keeps translated labels and large text tappable.
class LibrarySectionSelector extends StatelessWidget {
  const LibrarySectionSelector({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.alignment = AlignmentDirectional.center,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  final AlignmentDirectional alignment;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (labels.isEmpty) return const SizedBox.shrink();
    final style = (Theme.of(context).textTheme.labelLarge ?? const TextStyle())
        .copyWith(fontWeight: FontWeight.w600);
    final textScaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final widths = [
      for (final label in labels)
        _segmentWidth(label, style, textScaler, direction),
    ];
    const spacing = 6.0;
    final index = selected.clamp(0, labels.length - 1);
    final offsets = <double>[0];
    for (final width in widths) {
      offsets.add(offsets.last + width + spacing);
    }
    return Align(
      alignment: alignment,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: TweenAnimationBuilder<Rect?>(
          duration: AppMotion.durationOf(context, AppMotion.base),
          curve: AppMotion.emphasized,
          tween: RectTween(
            end: Rect.fromLTWH(offsets[index], 0, widths[index], 0),
          ),
          builder: (context, bounds, _) {
            final pill = bounds!;
            return Stack(
              children: [
                PositionedDirectional(
                  start: pill.left,
                  width: pill.width,
                  top: 3,
                  bottom: 3,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: colors.accent,
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: spacing,
                  children: [
                    for (var i = 0; i < labels.length; i++)
                      _segment(
                        index: i,
                        selected: i == index,
                        width: widths[i],
                        style: style,
                        onPill:
                            pill.left <= offsets[i] + widths[i] / 2 &&
                            pill.right >= offsets[i] + widths[i] / 2,
                        colors: colors,
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _segment({
    required int index,
    required bool selected,
    required double width,
    required TextStyle style,
    required bool onPill,
    required MbPalette colors,
  }) {
    final ink = onPill ? colors.onAccent : colors.text;
    final background = onPill ? colors.accent : colors.background;
    return SizedBox(
      width: width,
      child: Semantics(
        selected: selected,
        child: TextButton(
          style:
              TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                backgroundColor: Colors.transparent,
                overlayColor: Colors.transparent,
                splashFactory: NoSplash.splashFactory,
                animationDuration: Duration.zero,
                shape: const StadiumBorder(),
                textStyle: style,
              ).copyWith(
                foregroundColor: WidgetStateProperty.resolveWith((states) {
                  return states.contains(WidgetState.pressed)
                      ? Color.lerp(ink, background, .15)
                      : ink;
                }),
                side: WidgetStateProperty.resolveWith((states) {
                  return states.contains(WidgetState.focused)
                      ? BorderSide(color: ink.withValues(alpha: .6))
                      : BorderSide.none;
                }),
              ),
          onPressed: () => onChanged(index),
          child: Text(labels[index], maxLines: 1),
        ),
      ),
    );
  }

  double _segmentWidth(
    String label,
    TextStyle style,
    TextScaler scaler,
    TextDirection direction,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      maxLines: 1,
      textScaler: scaler,
      textDirection: direction,
    )..layout();
    final width = painter.width.ceilToDouble() + 28;
    painter.dispose();
    return width < 48 ? 48 : width;
  }
}

class LibraryCollectionsPanel extends StatefulWidget {
  const LibraryCollectionsPanel({
    super.key,
    required this.lease,
    required this.active,
    required this.loggedIn,
    required this.onLogin,
    required this.search,
  });

  final LibraryCacheLease? lease;
  final bool active;
  final bool loggedIn;
  final VoidCallback onLogin;
  final CollectionHeaderSearch search;

  @override
  LibraryCollectionsPanelState createState() => LibraryCollectionsPanelState();
}

class LibraryCollectionsPanelState extends State<LibraryCollectionsPanel> {
  late final _Catalog? _catalog;
  final _storage = PageStorageBucket();
  final _stacksKey = GlobalKey<StackOverviewState>();
  final _privacyPosition = ValueNotifier<double>(0);
  var _stacks = false;

  void openSearch() {
    if (!widget.active || _catalog?.live != true) return;
    if (_stacks && !getIt<StackController>().canRead) return;
    widget.search.open();
  }

  Future<void> refresh() async {
    if (_stacks) {
      await _stacksKey.currentState?.refresh();
    } else {
      await _catalog?.refreshFromServer();
    }
  }

  bool? _private;

  @override
  void initState() {
    super.initState();
    final lease = widget.lease;
    _catalog = lease == null ? null : _Catalog(getIt<LibraryService>(), lease);
    _setActive();
  }

  @override
  void didUpdateWidget(LibraryCollectionsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _setActive();
  }

  void _setActive() => _catalog?.setActive(widget.active && !_stacks);

  @override
  void dispose() {
    _privacyPosition.dispose();
    _catalog?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LibrarySectionSelector(
          labels: [_t('collection_my_lists'), _t('collection_stacks')],
          selected: _stacks ? 1 : 0,
          onChanged: (index) {
            if (_stacks == (index == 1)) return;
            FocusScope.of(context).unfocus();
            setState(() => _stacks = index == 1);
            widget.search.switchContext(stacks: _stacks);
            _setActive();
          },
        ),
        Expanded(
          child: IndexedStack(
            index: _stacks ? 1 : 0,
            sizing: StackFit.expand,
            children: [
              if (catalog != null)
                ExcludeFocus(
                  excluding: _stacks,
                  child: PageStorage(bucket: _storage, child: _lists(catalog)),
                )
              else if (widget.loggedIn)
                const Center(child: CircularProgressIndicator())
              else
                MBLoginPrompt(
                  onLogin: widget.onLogin,
                  message: _t('login_prompt_library'),
                ),
              if (!widget.loggedIn)
                MBLoginPrompt(
                  onLogin: widget.onLogin,
                  message: _t('login_prompt_library'),
                )
              else if (widget.lease == null)
                const Center(child: CircularProgressIndicator())
              else if (_stacks || _stacksKey.currentState != null)
                PageStorage(
                  bucket: _storage,
                  child: ExcludeFocus(
                    excluding: !_stacks,
                    child: StackOverview(
                      key: _stacksKey,
                      controller: getIt<StackController>(),
                      search: widget.search.stacks,
                      active: widget.active && _stacks,
                    ),
                  ),
                )
              else
                const SizedBox.shrink(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _lists(_Catalog catalog) => ListenableBuilder(
    listenable: Listenable.merge([
      catalog,
      SettingsManager(),
      widget.search.lists.query,
    ]),
    builder: (context, _) {
      if (!catalog.live) {
        return _CollectionMessage(_t('collection_session_changed'));
      }
      final query = widget.search.lists.query.text.trim().toLowerCase();
      final all = catalog.collections;
      final filteredLists = [
        for (final collection in all ?? const <LibraryCollection>[])
          if (query.isEmpty ||
              collection.list.name.toLowerCase().contains(query))
            (
              collection,
              collection.members?.where(_contentVisible).toList(),
              false,
            )
          else if (collection.members != null)
            (
              collection,
              collection.members!
                  .where(
                    (entry) => _contentVisible(entry) && _matches(entry, query),
                  )
                  .toList(),
              true,
            ),
      ].where((row) => !row.$3 || row.$2!.isNotEmpty).toList();
      final incomplete =
          catalog.snapshotIncomplete ||
          (all?.any((item) => !item.hasCurrentMembers) ?? false);
      final selected = _private == null
          ? 0
          : _private!
          ? 2
          : 1;
      void select(int index) =>
          setState(() => _private = index == 0 ? null : index == 2);
      final controls = Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 12),
              child: MbSegmentedSelector(
                alignment: AlignmentDirectional.centerStart,
                labels: [
                  _t('all'),
                  _t('collection_public'),
                  _t('collection_private'),
                ],
                selected: selected,
                position: _privacyPosition,
                onChanged: select,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: IconButton(
              color: context.colors.accentForeground,
              tooltip: _t('collection_create_list'),
              onPressed: catalog.canWrite
                  ? () => _editList(context, catalog)
                  : null,
              icon: const Icon(Icons.add),
            ),
          ),
        ],
      );
      return Semantics(
        customSemanticsActions: {
          CustomSemanticsAction(label: _t('sync_now')):
              catalog.refreshFromServer,
        },
        child: FloatingSearchViewport(
          controller: widget.search.lists,
          label: _t('collection_search_lists'),
          enabled: widget.active && !_stacks,
          child: ScrollToTopViewport(
            enabled: widget.active && !_stacks,
            child: Column(
              children: [
                controls,
                Expanded(
                  child: SiblingTabSwipe.pages(
                    index: selected,
                    length: 3,
                    position: _privacyPosition,
                    enabled:
                        widget.active &&
                        !_stacks &&
                        !widget.search.lists.focus.hasFocus,
                    onChanged: select,
                    pageBuilder: (context, page) {
                      final shown = filteredLists
                          .where(
                            (row) =>
                                page == 0 ||
                                row.$1.list.isPrivate == (page == 2),
                          )
                          .toList();
                      return ExcludeFocus(
                        excluding: page != selected,
                        child: MbPullToRefresh(
                          visible:
                              widget.active && !_stacks && page == selected,
                          onRefresh: catalog.refreshFromServer,
                          child: CustomScrollView(
                            key: page == 0
                                ? const PageStorageKey('my-lists-overview')
                                : PageStorageKey(('my-lists-overview', page)),
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: [
                              if (catalog.busy && all != null)
                                const SliverToBoxAdapter(
                                  child: LinearProgressIndicator(),
                                ),
                              if (all == null && catalog.busy)
                                const SliverFillRemaining(
                                  hasScrollBody: false,
                                  child: Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                ),
                              if (catalog.failed || incomplete)
                                SliverToBoxAdapter(
                                  child: _CollectionMessage(
                                    _t(
                                      catalog.failed
                                          ? 'collection_refresh_failed'
                                          : 'collection_members_incomplete',
                                    ),
                                    onRetry: catalog.refreshFromServer,
                                  ),
                                ),
                              if (all != null &&
                                  shown.isEmpty &&
                                  !catalog.failed &&
                                  !(all.isEmpty && incomplete))
                                SliverFillRemaining(
                                  hasScrollBody: false,
                                  child: _CollectionMessage(
                                    _t(
                                      all.isEmpty
                                          ? 'collection_no_lists'
                                          : incomplete && query.isNotEmpty
                                          ? 'collection_no_loaded_matches'
                                          : 'no_results',
                                    ),
                                  ),
                                ),
                              SliverList.builder(
                                itemCount: shown.length,
                                itemBuilder: (context, index) {
                                  final (collection, entries, filtered) =
                                      shown[index];
                                  return _listSection(
                                    context,
                                    catalog,
                                    collection,
                                    entries,
                                    filtered,
                                  );
                                },
                                findChildIndexCallback: (key) {
                                  final index = shown.indexWhere(
                                    (row) =>
                                        row.$1.list.id ==
                                        (key as ValueKey<int>).value,
                                  );
                                  return index == -1 ? null : index;
                                },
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
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _listSection(
    BuildContext context,
    _Catalog catalog,
    LibraryCollection collection,
    List<LibraryEntry>? entries,
    bool filtered,
  ) {
    final list = collection.list;
    return Padding(
      key: ValueKey(list.id),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: InkWell(
                  onTap: () {
                    if (!catalog.live) return;
                    widget.search.lists.focus.unfocus();
                    Navigator.of(context).push(
                      AppTransitions.detail(
                        context,
                        _CollectionDetail(catalog: catalog, listId: list.id),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: _ListHeading(list),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * .32,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    IconButton(
                      color: context.colors.accentForeground,
                      tooltip: _t('collection_edit_list'),
                      onPressed: catalog.canWrite
                          ? () => _editList(context, catalog, list: list)
                          : null,
                      icon: const Icon(Icons.edit_outlined),
                    ),
                    Text(_count(list.seriesCount), textAlign: TextAlign.end),
                  ],
                ),
              ),
            ],
          ),
          if (collection.membersStale) Text(_t('collection_members_stale')),
          if (filtered)
            Text(
              _t(
                entries!.length == 1
                    ? 'collection_one_match'
                    : 'collection_matches',
              ).replaceAll('{count}', '${entries.length}'),
            ),
          if (entries == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_t('collection_list_incomplete')),
            )
          else if (list.seriesCount == 0)
            _EmptyListAction(
              onAdd: catalog.canWrite && collection.hasCurrentMembers
                  ? () => _addTitles(context, catalog, collection)
                  : null,
            )
          else if (entries.isEmpty && !collection.membersStale)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_t('collection_no_visible_titles')),
            )
          else if (entries.isNotEmpty)
            LayoutBuilder(
              builder: (context, constraints) {
                final cardWidth = (constraints.maxWidth / 2.45).clamp(
                  100.0,
                  144.0,
                );
                return SizedBox(
                  height: _cardHeight(context, cardWidth),
                  child: ListView.separated(
                    key: PageStorageKey('collection-preview-${list.id}'),
                    scrollDirection: Axis.horizontal,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.manual,
                    padding: const EdgeInsets.only(top: 4),
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (context, index) => SizedBox(
                      width: cardWidth,
                      child: _CollectionCard(
                        entry: entries[index],
                        binding: catalog.snapshotBinding,
                        prefix: 'collection_preview_${list.id}',
                        onTap: () {
                          if (catalog.live) {
                            _openSeries(context, entries[index].series);
                          }
                        },
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _Catalog extends ChangeNotifier {
  _Catalog(this.library, this.lease) {
    _rebuildPending = library.syncStatus.value.initialImportIncomplete;
    _syncFailed = library.syncStatus.value.refreshFailed;
    library.auth.addListener(_sessionChanged);
    library.collectionsRevision.addListener(_revisionChanged);
    library.syncStatus.addListener(_syncChanged);
  }

  final LibraryService library;
  final LibraryCacheLease lease;
  LibraryCardBinding? snapshotBinding;
  List<LibraryCollection>? collections;
  Future<void>? _reading;
  bool _active = false;
  bool _dirty = true;
  bool _disposed = false;
  Future<void>? _refreshing;
  bool _readFailed = false;
  bool _serverFailed = false;
  late bool _rebuildPending;
  late bool _syncFailed;
  bool _caughtUp = true;

  bool get failed => _readFailed || _serverFailed || _syncFailed;
  bool get snapshotIncomplete => _rebuildPending || !_caughtUp;

  bool get live => !_disposed && identical(lease, library.currentLease);
  bool get busy =>
      _refreshing != null || _reading != null || (_active && _dirty);
  bool get canWrite =>
      live &&
      library.auth.canWriteLibrary &&
      !busy &&
      !failed &&
      !snapshotIncomplete &&
      collections != null;

  LibraryCollection? find(int id) =>
      collections?.where((item) => item.list.id == id).firstOrNull;

  void setActive(bool active) {
    _active = active;
    if (live && active && _dirty) unawaited(refresh());
  }

  void _sessionChanged() {
    if (_disposed) return;
    if (snapshotBinding != libraryCardBinding(library.auth)) {
      collections = null;
      snapshotBinding = null;
      _dirty = true;
      if (live && _active) unawaited(refresh());
    }
    notifyListeners();
  }

  void _revisionChanged() {
    if (!live) return;
    _dirty = true;
    if (_active) unawaited(refresh());
  }

  void _syncChanged() {
    if (!live) return;
    final status = library.syncStatus.value;
    final rebuildChanged = _rebuildPending != status.initialImportIncomplete;
    final failureChanged = _syncFailed != status.refreshFailed;
    if (!rebuildChanged && !failureChanged) return;
    if (_syncFailed && !status.refreshFailed) _serverFailed = false;
    _syncFailed = status.refreshFailed;
    _rebuildPending = status.initialImportIncomplete;
    if (rebuildChanged) _revisionChanged();
    notifyListeners();
  }

  Future<void> refresh() {
    if (!live) return Future.value();
    return _reading ??= Future<void>.microtask(_read);
  }

  Future<void> refreshFromServer() {
    if (!live) return Future.value();
    if (_refreshing case final running?) return running;
    final pending = _refreshFromServer().whenComplete(() {
      _refreshing = null;
      if (live) notifyListeners();
    });
    _refreshing = pending;
    notifyListeners();
    return pending;
  }

  Future<void> _refreshFromServer() async {
    try {
      await library.reconcileLibrary(lease);
      if (live) _serverFailed = false;
    } catch (_) {
      if (live) _serverFailed = true;
    }
    if (live) await refresh();
  }

  Future<void> _read() async {
    try {
      while (live) {
        _dirty = false;
        notifyListeners();
        try {
          final binding = libraryCardBinding(library.auth);
          final result = await library.fetchCollections(lease);
          if (!live) return;
          if (binding != libraryCardBinding(library.auth)) continue;
          if (_dirty) continue;
          // Keep existing rows in place. Newly discovered IDs are appended.
          final byId = {
            for (final item in result.collections) item.list.id: item,
          };
          _caughtUp = result.caughtUp;
          snapshotBinding = binding;
          collections = [
            for (final item in collections ?? const <LibraryCollection>[])
              if (byId.containsKey(item.list.id)) byId.remove(item.list.id)!,
            ...byId.values,
          ];
          _readFailed = false;
        } catch (_) {
          if (!live) return;
          if (_dirty) continue;
          _readFailed = true;
        }
        break;
      }
    } finally {
      _reading = null;
      if (live) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    library.auth.removeListener(_sessionChanged);
    library.collectionsRevision.removeListener(_revisionChanged);
    library.syncStatus.removeListener(_syncChanged);
    super.dispose();
  }
}

class _ListHeading extends StatelessWidget {
  const _ListHeading(this.list);

  final AccountLibraryList list;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(list.name, style: Theme.of(context).textTheme.titleMedium),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceRaised,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            child: Text(
              _t(list.isPrivate ? 'collection_private' : 'collection_public'),
            ),
          ),
        ),
      ],
    );
  }
}

class _CollectionMessage extends StatelessWidget {
  const _CollectionMessage(
    this.message, {
    this.onRetry,
    this.buttonLabel = 'retry',
  });

  final String message;
  final VoidCallback? onRetry;
  final String buttonLabel;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, textAlign: TextAlign.center),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: Text(_t(buttonLabel))),
        ],
      ),
    ),
  );
}

class _CollectionSearch extends StatelessWidget {
  const _CollectionSearch({
    required this.label,
    required this.controller,
    required this.onChanged,
    required this.focus,
  });

  final TextEditingController controller;
  final FocusNode focus;

  final String label;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fill =
        Theme.of(context).inputDecorationTheme.fillColor ??
        colors.surfaceRaised;
    final ink = MbPalette.ensureContrast(colors.text, fill, minimum: 4.5);
    final accent = colors.accentOn(fill, minimum: 4.5);
    return TextField(
      controller: controller,
      focusNode: focus,
      onChanged: onChanged,
      onSubmitted: (_) => focus.unfocus(),
      textInputAction: TextInputAction.search,
      cursorColor: accent,
      style: TextStyle(color: ink),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: ink),
        floatingLabelStyle: TextStyle(color: ink),
        prefixIcon: const Icon(Icons.search),
        prefixIconColor: ink,
        suffixIcon: EditorSearchClear(
          controller: controller,
          focus: focus,
          onCleared: () => onChanged(''),
          foregroundColor: ink,
        ),
      ),
    );
  }
}

double _cardHeight(BuildContext context, double width) =>
    width / .65 +
    12 +
    MediaQuery.textScalerOf(context).scale(17) *
        SettingsManager().compactGridTitleRows.clamp(1, 3);

class _CollectionCard extends StatelessWidget {
  const _CollectionCard({
    super.key,
    required this.entry,
    required this.binding,
    required this.prefix,
    required this.onTap,
    this.selected,
  });

  final LibraryEntry entry;
  final LibraryCardBinding? binding;
  final String prefix;
  final VoidCallback onTap;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: selected == null ? null : _title(entry.series),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            children: [
              ExcludeFocus(
                excluding: selected != null,
                child: IgnorePointer(
                  ignoring: selected != null,
                  child: ExcludeSemantics(
                    excluding: selected != null,
                    child: EntryListItem(
                      key: ValueKey(entry.series.id),
                      series: entry.series,
                      onCoverDetails: selected == null ? onTap : null,
                      isLibrary: true,
                      heroTagPrefix: prefix,
                      listStyle: AppListStyle.compactGrid,
                      fallbackEntry: binding == null ? null : (binding!, entry),
                    ),
                  ),
                ),
              ),
              PositionedDirectional(
                top: 6,
                end: 6,
                child: MbSelectionMark(
                  visible: selected != null,
                  selected: selected == true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyListAction extends StatelessWidget {
  const _EmptyListAction({required this.onAdd});

  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Text(_t('collection_no_titles'), textAlign: TextAlign.center),
          FilledButton.tonalIcon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: Text(_t('collection_add_titles')),
          ),
        ],
      ),
    ),
  );
}
