import 'package:flutter/material.dart';
import 'package:mangabaka_app/features/library/widgets/collection_header_search.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/core/widgets/app_snack_bar.dart';
import 'package:mangabaka_app/core/widgets/mb_pull_to_refresh.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/utils/browse_helpers.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/restricted_content_notice.dart';
import 'package:mangabaka_app/features/library/constants/library_screen_constants.dart';
import 'package:mangabaka_app/features/library/controllers/library_session.dart';
import 'package:mangabaka_app/features/library/controllers/library_tab_coordinator.dart';
import 'package:mangabaka_app/features/library/helpers/library_filter_helper.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/models/library_sync_status.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/library/widgets/library_app_bar.dart';
import 'package:mangabaka_app/features/library/widgets/library_body.dart';
import 'package:mangabaka_app/features/library/widgets/library_search_bar.dart';
import 'package:mangabaka_app/features/library/widgets/library_quick_filters.dart';
import 'package:mangabaka_app/shared/widgets/floating_search_action.dart';
import 'package:mangabaka_app/core/widgets/search/ghost_text_editing_controller.dart';
import 'package:mangabaka_app/features/library/widgets/library_collections_panel.dart';
import 'package:mangabaka_app/features/library/widgets/library_status_banners.dart';
import 'package:mangabaka_app/features/library/widgets/library_tab_bar.dart';
import 'package:mangabaka_app/features/navigation/screens/main_screen.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/autocomplete_series_result.dart';
import 'package:mangabaka_app/features/series/models/series.dart' as api;
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/shared/widgets/app_shortcuts.dart';

/// The user's library, tabbed by reading status.
///
/// Holds the search and filter state and the widgets that display it.
/// [LibrarySession] owns the account connection — the entries stream, the
/// sync, sign-in — and [LibraryTabCoordinator] decides which tab should be
/// showing and what each one's badge reads.
class LibraryScreen extends StatefulWidget {
  static final GlobalKey<LibraryScreenState> libraryScreenKey =
      GlobalKey<LibraryScreenState>();

  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => LibraryScreenState();
}

class LibraryScreenState extends State<LibraryScreen>
    with TickerProviderStateMixin {
  static final _logger = LoggingService.logger;

  /// Widest the list grows before it is centred. Grids are left unbounded —
  /// they use the extra width for more columns, where a list would just get
  /// unreadably long lines.
  static const double _maxListWidth = 800;

  late final LibraryService _libraryService;
  late final LibrarySession _session;
  late final LibraryTabCoordinator _tabs;
  late final MbTabController _tabController;
  late final Map<String, ScrollController> _scrollControllers;
  final _emptyRefresh = GlobalKey<MbPullToRefreshState>();
  final _refreshKeys = {
    for (final tab in LibraryScreenConstants.tabs)
      tab.key: GlobalKey<MbPullToRefreshState>(),
  };

  final collectionSearch = CollectionHeaderSearch();
  var _collectionsKey = GlobalKey<LibraryCollectionsPanelState>();
  final _searchText = GhostTextEditingController();
  late final _search = FloatingSearchController(query: _searchText);

  String _query = '';
  SearchFilters _filters = SearchFilters();
  bool _showCollections = false;
  bool _openedCollections = false;

  SearchFilters get filters => _filters;

  void reselect({bool returningFromRoute = false}) {
    if (_showCollections) {
      _selectSection(0);
      return;
    }
    if (returningFromRoute) return;
    final tab = LibraryScreenConstants.tabs[_tabController.index].key;
    (_refreshKeys[tab]?.currentState ?? _emptyRefresh.currentState)?.show();
  }

  void _selectSection(int index) {
    if (_showCollections == (index == 1)) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _showCollections = index == 1;
      _openedCollections = true;
    });
  }

  void enterSearchMode() {
    if (_session.lease == null) return;
    if (_showCollections) {
      _collectionsKey.currentState?.openSearch();
    } else {
      _search.open();
    }
  }

  void updateQuery(String value) {
    if (_query == value) return;
    setState(() => _query = value);
    _tabs.setQuery(value);
    if (value.isNotEmpty) _tabs.autoSwitch();
  }

  void _searchVisibilityChanged() {
    if (!_search.visible) updateQuery('');
  }

  void updateFilters(SearchFilters filters) {
    setState(() => _filters = filters);
    _tabs.setFilters(filters);
    _tabs.autoSwitch();
  }

  void handleResultSelected(AutocompleteSeriesResult result) {
    _logger.info('Library autocomplete result selected');
    _navigateToSeriesDetail(BrowseHelpers.convertAutocompleteToSeries(result));
  }

  // ─── Lifecycle ───────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _logger.info('Library screen initialized');

    _libraryService = getIt<LibraryService>();

    _tabController = MbTabController(
      length: LibraryScreenConstants.tabs.length,
      vsync: this,
    );
    _tabController.addListener(_handleTabSelection);
    _tabs = LibraryTabCoordinator(controller: _tabController);
    _scrollControllers = {
      for (final tab in LibraryScreenConstants.tabs)
        tab.key: ScrollController(),
    };

    _session = LibrarySession(onEntries: _onEntriesUpdate);
    _observedEntries = _session.entriesStream;
    _observedLease = _session.lease;
    _session.addListener(_onSessionChanged);

    _search.addListener(_searchVisibilityChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tabController.reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    _session.dispose();
    _tabController.removeListener(_handleTabSelection);
    _tabController.dispose();
    for (final controller in _scrollControllers.values) {
      controller.dispose();
    }
    collectionSearch.dispose();
    _search.dispose();
    super.dispose();
  }

  void _handleTabSelection() {
    if (!_tabController.indexIsChanging) return;
    _logger.info('Library tab switched to: ${_tabController.index}');
  }

  Stream<List<LibraryEntry>>? _observedEntries;
  Object? _observedLease;

  void _onSessionChanged() {
    if (!mounted) return;
    if (!identical(_observedEntries, _session.entriesStream)) {
      _observedEntries = _session.entriesStream;
      _tabs.setEntries(const []);
    }
    if (!identical(_observedLease, _session.lease)) {
      _observedLease = _session.lease;
      _collectionsKey = GlobalKey<LibraryCollectionsPanelState>();
      collectionSearch.reset();
      _search.close();
      updateQuery('');
    }
    setState(() {});
  }

  void _onEntriesUpdate(List<LibraryEntry> entries) {
    if (!mounted) return;
    _tabs.setEntries(entries);
    _tabs.autoSwitch();
  }

  Future<void> _login() async {
    final errorKey = await _session.login();
    if (errorKey == null || !mounted) return;
    AppSnackBar.show(
      context,
      LocalizationService().translate(errorKey),
      isError: true,
    );
  }

  // ─── Search ──────────────────────────────────────────────────────────────

  void _exitSearch() {
    if (_showCollections) {
      collectionSearch.close();
    } else {
      _search.close();
    }
  }

  void _navigateToSeriesDetail(api.Series series) {
    _search.focus.unfocus();
    Navigator.of(context).push(
      AppTransitions.hierarchy(
        context,
        SeriesDetailScreen(
          series: series,
          heroTagPrefix:
              'library_${LibraryScreenConstants.tabs[_tabController.index].key}',
        ),
      ),
    );
  }

  // ─── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        LocalizationService(),
        SettingsManager(),
        collectionSearch,
        _search,
      ]),
      builder: (context, _) {
        final isGrid = SettingsManager().resolvedLibraryListStyle.isGrid;

        final searching = _showCollections
            ? collectionSearch.expanded
            : _search.visible;
        return PopScope(
          // Back leaves search before it leaves the tab.
          canPop: !searching,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && searching) _exitSearch();
          },
          child: StreamBuilder<List<LibraryEntry>>(
            // A new account must never inherit the previous stream snapshot.
            key: ObjectKey(_session.entriesStream),
            stream: _session.entriesStream,
            builder: (context, snapshot) {
              final result = snapshot.hasData
                  ? _tabs.filterFor(snapshot.data!).result
                  : null;
              return Scaffold(
                backgroundColor: context.colors.background,
                appBar: _buildAppBar(context),
                body: Actions(
                  actions: {
                    SearchIntent: CallbackAction<SearchIntent>(
                      onInvoke: (_) {
                        enterSearchMode();
                        return null;
                      },
                    ),
                  },
                  child: Column(
                    children: [
                      if (MainScreen.showSearchBarInTopNavBar(context))
                        _sectionSelector(),
                      Expanded(
                        child: IndexedStack(
                          index: _showCollections ? 1 : 0,
                          sizing: StackFit.expand,
                          children: [
                            ExcludeFocus(
                              excluding: _showCollections,
                              child: TickerMode(
                                enabled: !_showCollections,
                                child: Column(
                                  children: [
                                    _statusTabs(context, result),
                                    Expanded(
                                      child:
                                          ValueListenableBuilder<
                                            LibrarySyncStatus
                                          >(
                                            valueListenable:
                                                _libraryService.syncStatus,
                                            builder: (context, status, _) =>
                                                Actions(
                                                  actions:
                                                      <Type, Action<Intent>>{
                                                        RefreshIntent:
                                                            CallbackAction<
                                                              RefreshIntent
                                                            >(
                                                              onInvoke: (_) {
                                                                _session
                                                                    .refresh();
                                                                return null;
                                                              },
                                                            ),
                                                      },
                                                  child:
                                                      WidgetUtils.responsiveConstraint(
                                                        _buildContent(
                                                          status,
                                                          snapshot,
                                                          result,
                                                        ),
                                                        maxWidth: isGrid
                                                            ? double.infinity
                                                            : _maxListWidth,
                                                      ),
                                                ),
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            ExcludeFocus(
                              excluding: !_showCollections,
                              child: TickerMode(
                                enabled: _showCollections,
                                child: _openedCollections
                                    ? LibraryCollectionsPanel(
                                        key: _collectionsKey,
                                        search: collectionSearch,
                                        lease: _session.lease,
                                        active: _showCollections,
                                        loggedIn: _session.isLoggedIn,
                                        onLogin: _login,
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildContent(
    LibrarySyncStatus status,
    AsyncSnapshot<List<LibraryEntry>> snapshot,
    LibraryFilterResult? result,
  ) {
    final lease = _session.lease;
    return Column(
      children: [
        LibraryStatusBanners(
          loggedIn: _session.isLoggedIn,
          status: status,
          onRetrySync: _session.refresh,
          onDismissError: () => _libraryService.syncStatus.value =
              _libraryService.syncStatus.value.copyWith(clearError: true),
        ),
        Expanded(
          child: FloatingSearchViewport(
            controller: _search,
            clearance: 8,
            controls: lease != null
                ? Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: LibraryQuickFilters(
                      filters: _filters,
                      entries: snapshot.data ?? const [],
                      auth: getIt<ProfileAuthService>(),
                      isCurrent: () =>
                          mounted && identical(lease, _session.lease),
                      onChanged: updateFilters,
                    ),
                  )
                : null,
            enabled: !_showCollections && _session.lease != null,
            field: LibrarySearchBar(
              controller: _searchText,
              focusNode: _search.focus,
              entriesStream: _session.entriesStream,
              onResultSelected: handleResultSelected,
              onChanged: updateQuery,
              showFilterButton: false,
            ),
            child: allRequestedRatingsBlocked(_filters)
                ? ListView(
                    padding: const EdgeInsets.all(12),
                    children: [RestrictedContentNotice(filters: _filters)],
                  )
                : Column(
                    children: [
                      RestrictedContentNotice(filters: _filters),
                      Expanded(
                        child: LibraryBody(
                          loggedIn: _session.isLoggedIn,
                          hasEntriesStream: _session.entriesStream != null,
                          snapshot: snapshot,
                          result: result,
                          tabController: _tabController,
                          scrollControllers: _scrollControllers,
                          onRefresh: _session.refresh,
                          emptyRefreshKey: _emptyRefresh,
                          refreshKeys: _refreshKeys,
                          onLogin: _login,
                          onItemTap: _navigateToSeriesDetail,
                          onResultsScroll: _search.handleResultsScroll,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  PreferredSizeWidget? _buildAppBar(BuildContext context) {
    if (MainScreen.showSearchBarInTopNavBar(context)) return null;

    return LibraryAppBar(
      showLibraryActions: !_showCollections,
      isLandscape: MediaQuery.orientationOf(context) == Orientation.landscape,
      bottom: PreferredSize(
        preferredSize: Size.fromHeight(
          MediaQuery.textScalerOf(context).scale(16) + 32,
        ),
        child: _sectionSelector(),
      ),
    );
  }

  Widget _sectionSelector() {
    final l10n = LocalizationService();
    return LibrarySectionSelector(
      labels: [l10n.translate('library'), l10n.translate('collection_section')],
      selected: _showCollections ? 1 : 0,
      onChanged: _selectSection,
    );
  }

  LibraryTabBar _statusTabs(
    BuildContext context,
    LibraryFilterResult? result,
  ) => LibraryTabBar(
    controller: _tabController,
    counts: result?.counts ?? const {},
    isLandscape: MediaQuery.orientationOf(context) == Orientation.landscape,
  );
}
