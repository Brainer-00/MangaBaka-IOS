import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/database/database.dart'
    show LibraryCacheLease;
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/screens/browse_results_screen.dart';
import 'package:mangabaka_app/features/browse/utils/browse_navigation.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/controllers/series_filter_drawer_controller.dart';
import 'package:mangabaka_app/features/series/mixins/series_detail_actions_mixin.dart';
import 'package:mangabaka_app/features/series/mixins/series_detail_data_mixin.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';
import 'package:mangabaka_app/features/series/widgets/series_detail_body.dart';
import 'package:mangabaka_app/features/series/widgets/series_detail_fab.dart';
import 'package:mangabaka_app/features/series/widgets/series_filter_drawer.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';

export 'package:mangabaka_app/core/widgets/dotted_border_painter.dart';

/// The series detail page.
///
/// Owns three things and delegates the rest: the route-transition gate that
/// keeps off-screen work from competing with the push animation, the library
/// entry stream, and the filter-drawer controller. Layout lives in
/// [SeriesDetailBody]; filter state lives in [SeriesFilterDrawerController].
class SeriesDetailScreen extends StatefulWidget {
  final Series series;
  final String? heroTagPrefix;

  const SeriesDetailScreen({
    super.key,
    required this.series,
    this.heroTagPrefix,
  });

  /// The nearest detail screen's state, so descendant chips can start a filter
  /// or a search without every layer in between forwarding a callback.
  static SeriesDetailScreenState? of(BuildContext context) =>
      context.findAncestorStateOfType<SeriesDetailScreenState>();

  @override
  State<SeriesDetailScreen> createState() => SeriesDetailScreenState();
}

class SeriesDetailScreenState extends State<SeriesDetailScreen>
    with
        TickerProviderStateMixin,
        SeriesDetailActionsMixin,
        SeriesDetailDataMixin {
  static final _logger = LoggingService.logger;

  late final LibraryService _libraryService;
  late final SeriesService _seriesService;
  late final SeriesFilterDrawerController _filterDrawer;

  Stream<LibraryEntry?>? _entryStream;
  String _selectedTab = 'Info';
  final sectionPosition = ValueNotifier<double>(0);
  Future<void>? _refreshing;
  LibraryCacheLease? _refreshLease;

  /// Completes once the route push transition has settled. The body renders
  /// straight away from the [Series] we were handed, but work the user cannot
  /// see yet is held until this fires so it never competes with the slide:
  /// network results, filter metadata, and the below-the-fold tags card.
  final Completer<void> _canApplyData = Completer<void>();
  bool _routeAnimListenerAttached = false;

  @override
  Future<void> whenReadyToApplyData() => _canApplyData.future;

  /// Completes once the push transition has settled.
  ///
  /// The body itself renders immediately, but content below the fold has no
  /// reason to compete with the slide for frames — it can't be seen yet. The
  /// tags card uses this to hold its build until the page has landed.
  Future<void> get transitionSettled => _canApplyData.future;

  SearchFilters? get drawerFilters => _filterDrawer.filters;

  @override
  LibraryService get libraryService => _libraryService;

  @override
  SeriesService get seriesService => _seriesService;

  @override
  Series get series => fullSeries ?? widget.series;

  @override
  String get selectedTab => _selectedTab;

  @override
  void initState() {
    super.initState();
    _logger.info('Series detail screen initialized');

    _libraryService = getIt<LibraryService>();
    _seriesService = getIt<SeriesService>();
    _entryStream = _libraryService.watchEntryFromDb(widget.series.id);
    fullSeries = _seriesService.cache[widget.series.id] ?? widget.series;
    _seriesService.catalogueChanges.addListener(_catalogueChanged);

    _filterDrawer = SeriesFilterDrawerController(vsync: this);

    // Filter metadata only feeds the drawer, which cannot be open yet. Load it
    // once the push transition has settled so it never competes with the first
    // frame.
    _canApplyData.future.then((_) {
      if (mounted) _filterDrawer.loadMetadata();
    });

    // The fetch, by contrast, starts immediately: results that arrive during
    // the transition mean no skeleton is shown at all.
    fetchFullData()
        .then((_) {
          _logger.info('Full series data fetch complete');
        })
        .catchError((Object e) {
          _logger.severe('Full series data fetch failed (${e.runtimeType})');
        });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_routeAnimListenerAttached) return;
    _routeAnimListenerAttached = true;

    final animation = ModalRoute.of(context)?.animation;
    if (animation == null ||
        animation.status == AnimationStatus.completed ||
        animation.status == AnimationStatus.dismissed) {
      // No transition to wait on (already settled, or pushed without one).
      _completeCanApplyData();
      return;
    }

    void listener(AnimationStatus status) {
      if (status != AnimationStatus.completed &&
          status != AnimationStatus.dismissed) {
        return;
      }
      animation.removeStatusListener(listener);
      _completeCanApplyData();
    }

    animation.addStatusListener(listener);
  }

  void _catalogueChanged() {
    final latest = _seriesService.catalogueChanges.value;
    if (latest == null || latest.id != widget.series.id || !mounted) return;
    setState(() => fullSeries = latest);
  }

  @override
  void dispose() {
    sectionPosition.dispose();
    _seriesService.catalogueChanges.removeListener(_catalogueChanged);
    // Unblock any fetch still awaiting the transition gate so its async
    // continuation isn't left suspended forever.
    _completeCanApplyData();
    _filterDrawer.dispose();
    super.dispose();
  }

  void _completeCanApplyData() {
    if (_canApplyData.isCompleted) return;
    _canApplyData.complete();
  }

  // ─── Chip interactions ───────────────────────────────────────────────────
  //
  // Called by descendant widgets through [SeriesDetailScreen.of]. Tap runs the
  // search straight away; long-press adds to the filter drawer instead.

  void handleTagTap(String tagName) {
    // Fall back to the raw name when the id is not known yet — the search
    // endpoint accepts either, and the alternative is a dead chip.
    final tagId = _filterDrawer.resolveTagId(tagName) ?? tagName;
    BrowseNavigation.searchByTags(context, [tagId]);
  }

  void handleTagLongPress(String tagName) =>
      _filterDrawer.toggleTagByName(tagName);

  void handleGenreTap(String genreKey) =>
      BrowseNavigation.searchByGenre(context, genreKey);

  void handleGenreLongPress(String genreKey) =>
      _filterDrawer.toggleGenre(genreKey);

  void handleTypeToggle(String typeKey) => _filterDrawer.toggleType(typeKey);

  void handleStatusToggle(String statusKey) =>
      _filterDrawer.toggleStatus(statusKey);

  void handleStaffToggle(String staffName) =>
      _filterDrawer.toggleStaff(staffName);

  void handlePublisherToggle(String publisherName) =>
      _filterDrawer.togglePublisher(publisherName);

  void handleYearToggle(int year) => _filterDrawer.toggleYear(year);

  void executeSearchWithFilters(SearchFilters filters) =>
      BrowseNavigation.searchWithFilters(context, filters);

  void _navigateToAuthorSeries(String authorName) {
    _logger.info('Navigating to series by author');
    Navigator.push(
      context,
      AppTransitions.hierarchy(
        context,
        BrowseResultsScreen(
          sortType: authorName,
          sortBy: 'popularity_desc',
          staff: authorName,
        ),
      ),
    );
  }

  void _navigateToPublisherSeries(String publisherName) {
    _logger.info('Navigating to series by publisher');
    Navigator.push(
      context,
      AppTransitions.hierarchy(
        context,
        BrowseResultsScreen(
          sortType: publisherName,
          sortBy: 'popularity_desc',
          publisher: publisherName,
        ),
      ),
    );
  }

  Future<void> _retryFetch() {
    final auth = getIt<ProfileAuthService>();
    final lease = auth.libraryLease;
    final running = _refreshing;
    if (running != null && identical(_refreshLease, lease)) return running;
    _refreshLease = lease;
    late final Future<void> request;
    request =
        (
              fetchFullData(refresh: true),
              lease == null ? Future.value(true) : _refreshEntry(lease),
            ).wait
            .then((results) {
              if (mounted &&
                  identical(request, _refreshing) &&
                  identical(lease, auth.libraryLease) &&
                  !results.$2) {
                setState(() => fetchError = true);
              }
            })
            .whenComplete(() {
              if (identical(request, _refreshing)) _refreshing = null;
            });
    return _refreshing = request;
  }

  Future<bool> _refreshEntry(LibraryCacheLease lease) async {
    try {
      await _libraryService.fetchAuthoritativeLibraryEntry(
        widget.series.id,
        lease: lease,
      );
      return true;
    } catch (error) {
      _logger.warning('Series Library refresh failed (${error.runtimeType})');
      return false;
    }
  }

  void _onTabChanged(String tab) {
    _logger.info('Series detail tab switched to: $tab');
    setState(() => _selectedTab = tab);
    fetchTabData(tab);
  }

  @override
  Widget build(BuildContext context) {
    final auth = getIt<ProfileAuthService>();
    return ListenableBuilder(
      listenable: Listenable.merge([
        LocalizationService(),
        auth,
        _filterDrawer,
      ]),
      builder: (context, _) {
        final rating = series.contentRating;
        final allowed = SettingsManager().contentPreferences;
        final unavailable =
            series.state == 'merged' ||
            series.state == 'deleted' ||
            series.mergedWith != null;
        if (unavailable ||
            (rating.isNotEmpty &&
                allowed.isNotEmpty &&
                !allowed.contains(rating))) {
          return Scaffold(
            appBar: AppBar(),
            body: Center(
              child: Text(
                LocalizationService().translate(
                  unavailable
                      ? 'stack_series_unavailable'
                      : 'content_restricted_heading',
                ),
              ),
            ),
          );
        }
        final lease = auth.libraryLease;
        bool isCurrent() =>
            lease != null && identical(lease, auth.libraryLease);
        return PopScope(
          // Back closes the filter drawer before it leaves the page.
          canPop: !_filterDrawer.isOpen,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_filterDrawer.isOpen) _filterDrawer.close();
          },
          // The wide layout carries its own add button in the sidebar; the FAB
          // is the phone/tablet-portrait affordance only. Measured from the
          // page's own constraints, as the body does, so the two always agree
          // on which layout is showing (the desktop sidebar takes width too).
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isWide =
                  constraints.maxWidth > SeriesDetailBody.wideBreakpoint;
              return Scaffold(
                backgroundColor: context.colors.background,
                body: Stack(
                  children: [
                    Positioned.fill(
                      child: SeriesDetailBody(
                        key: ObjectKey(lease),
                        state: this,
                        entryStream: _entryStream,
                        isTrackingSessionCurrent: isCurrent,
                        settings: SettingsManager(),
                        l10n: LocalizationService(),
                        onRetry: _retryFetch,
                        onTabChanged: _onTabChanged,
                        onAuthorTap: _navigateToAuthorSeries,
                        onPublisherTap: _navigateToPublisherSeries,
                      ),
                    ),
                    // Positioned, like the body: a non-positioned child would
                    // make the Stack size itself to that child instead of to the
                    // incoming constraints, collapsing the page.
                    if (_filterDrawer.isOpen)
                      Positioned.fill(
                        child: SeriesFilterDrawer(
                          controller: _filterDrawer,
                          onSearch: executeSearchWithFilters,
                        ),
                      ),
                  ],
                ),
                floatingActionButton: isWide
                    ? null
                    : SeriesDetailFAB(
                        key: ObjectKey(lease),
                        entryStream: _entryStream,
                        editorOpen: libraryEditorOpen,
                        onAdd: () {
                          if (isCurrent()) addSeriesToLibrary();
                        },
                      ),
              );
            },
          ),
        );
      },
    );
  }
}
