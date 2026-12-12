import 'package:mangabaka_app/features/news/screens/updates_screen.dart';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/core/widgets/design/mb_screen_header.dart';
import 'package:mangabaka_app/core/widgets/mb_pull_to_refresh.dart';
import 'package:mangabaka_app/features/home/controllers/home_controller.dart';
import 'package:mangabaka_app/features/home/screens/home_discovery_screen.dart';
import 'package:mangabaka_app/features/home/screens/recommendations_screen.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/home/widgets/surprise_me.dart';
import 'package:mangabaka_app/features/home/widgets/home_rail.dart';
import 'package:mangabaka_app/features/home/widgets/home_trending_section.dart';
import 'package:mangabaka_app/features/profile/screens/settings_screen.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/publisher/screens/publisher_screens.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_discovery_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/stacks/stack_controller.dart';
import 'package:mangabaka_app/features/stacks/stack_service.dart';
import 'package:mangabaka_app/features/stacks/stack_ui.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.homeService,
    this.random,
    this.publicStacks,
    this.publisherDiscovery,
  });

  /// Optional for deterministic tests. Ownership transfers to this screen.
  final HomeService? homeService;
  final PublicStackReader? publicStacks;
  final PublisherDiscoveryService? publisherDiscovery;
  final Random? random;

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen> {
  final _scroll = ScrollController();
  final _refresh = GlobalKey<MbPullToRefreshState>();
  late final HomeController _home;

  void reselect() => _refresh.currentState?.show();

  @override
  void initState() {
    super.initState();
    _home = HomeController(
      widget.homeService ?? HomeService(),
      getIt<ProfileAuthService>(),
      publisherDiscovery:
          widget.publisherDiscovery ??
          (widget.homeService == null &&
                  getIt.isRegistered<PublisherDiscoveryService>()
              ? getIt<PublisherDiscoveryService>()
              : null),
      publicStacks:
          widget.publicStacks ??
          (widget.homeService == null && getIt.isRegistered<StackController>()
              ? getIt<StackController>().service.publicReads
              : null),
      random: widget.random,
    );
  }

  @override
  void dispose() {
    _home.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _open(HomeDiscovery discovery, {TopGenre? category}) {
    Navigator.of(context).push(
      AppTransitions.hierarchy(
        context,
        HomeDiscoveryScreen(
          home: _home,
          discovery: discovery,
          category: category,
        ),
      ),
    );
  }

  HomeRail _rail(
    String title,
    HomeLoad<List<Series>> load, {
    Key? key,
    List<Series>? items,
    String? subtitle,
    bool showWhenEmpty = false,
    VoidCallback? onViewAll,
  }) {
    final series = items ?? _home.items(load);
    return HomeRail(
      key: key,
      title: title,
      subtitle: subtitle,
      series: series,
      loading:
          (load.loading || !load.failed && load.value == null) &&
          series.isEmpty,
      failed: load.failed,
      showWhenEmpty: showWhenEmpty,
      onViewAll: onViewAll,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = LocalizationService();
    return ListenableBuilder(
      listenable: Listenable.merge([l10n, _home]),
      builder: (context, _) {
        final initial =
            _home.publisherDiscovery == null &&
            _home.selection.isEmpty &&
            !_home.showForYou &&
            (_home.publicStacks == null ||
                _home.stacks.loading && _home.stacks.value == null) &&
            [
              _home.trending,
              _home.rising,
              _home.hiddenGems,
              _home.newReleases,
            ].every((rail) => rail.loading && rail.value == null);
        return Scaffold(
          backgroundColor: context.colors.background,
          appBar: mbScreenAppBar(
            title: l10n.translate('home'),
            isRoot: true,
            leading: IconButton(
              tooltip: l10n.translate('updates'),
              icon: const Icon(Icons.newspaper_outlined),
              onPressed: () => UpdatesScreen.open(context),
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => SettingsScreen.show(context),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: SurpriseMeViewport(
            service: _home.service,
            child: ScrollToTopViewport(
              controller: _scroll,
              child: MbPullToRefresh(
                key: _refresh,
                onRefresh: _home.refresh,
                child: WidgetUtils.responsiveConstraint(
                  ListView(
                    key: const PageStorageKey('home-feed'),
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(
                      top: 8,
                      bottom: ScrollToTopViewport.clearance,
                    ),
                    children: [
                      if (_home.manualRefreshDeferred)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(l10n.translate('home_refresh_pending')),
                        ),
                      if (initial)
                        const _HomeInitialShell(
                          key: ValueKey('home-initial-shell'),
                        )
                      else
                        Column(
                          key: const ValueKey('home-established-content'),
                          children: [
                            if (_home.showForYou)
                              _rail(
                                l10n.translate('recommendations_for_you'),
                                _home.forYou,
                                key: const ValueKey('home-for-you-rail'),
                                items: _home.preview,
                                showWhenEmpty: true,
                                onViewAll: () => Navigator.of(context).push(
                                  AppTransitions.detail(
                                    context,
                                    RecommendationsScreen(
                                      service: _home.service,
                                      preview: _home.preview,
                                      previewOwner: _home.owner,
                                    ),
                                  ),
                                ),
                              ),
                            if (_home.publisherDiscovery case final discovery?)
                              PublisherHomeRail(
                                key: const ValueKey('home-publishers-rail'),
                                service: discovery,
                                items: _home.publishers.value ?? const [],
                                loading: _home.publishers.loading,
                                failed: _home.publishers.failed,
                                onRetry: _home.retryPublishers,
                              ),
                            if (_home.selection.isNotEmpty) ...[
                              TopInHeader(home: _home),
                              for (final genre in _home.selection)
                                _rail(
                                  genre.name,
                                  _home.genre(genre.tagId),
                                  key: ValueKey(
                                    'home-top-genre-${genre.tagId}',
                                  ),
                                  showWhenEmpty: true,
                                  onViewAll: () => _open(
                                    HomeDiscovery.topIn,
                                    category: genre,
                                  ),
                                ),
                            ],
                            HomeTrendingSection(
                              series: _home.items(_home.trending),
                              loading:
                                  _home.trending.loading &&
                                  _home.items(_home.trending).isEmpty,
                              failed: _home.trending.failed,
                              selectedType: _home.trendingType,
                              window: _home.trendingWindow,
                              onTypeChanged: (type) => _home.selectTrending(
                                type,
                                _home.trendingWindow,
                              ),
                              onWindowChanged: (days) => _home.selectTrending(
                                _home.trendingType,
                                days,
                              ),
                              onViewAll: () => _open(HomeDiscovery.trending),
                            ),
                            if (_home.publicStacks case final reader?)
                              PublicStackRail(
                                reader: reader,
                                items: _home.stackItems,
                                loading: _home.stacks.loading,
                                failed: _home.stacks.failed,
                                trustedCovers: _home.stackCoversCurrent,
                              ),
                            _rail(
                              l10n.translate('rising_in_libraries'),
                              _home.rising,
                              subtitle: risingSubtitle(_home.risingWindow),
                              showWhenEmpty: true,
                              onViewAll: () => _open(HomeDiscovery.rising),
                            ),
                            _rail(
                              l10n.translate('hidden_gems'),
                              _home.hiddenGems,
                            ),
                            _rail(
                              l10n.translate('new_releases'),
                              _home.newReleases,
                              showWhenEmpty: true,
                              onViewAll: () => _open(HomeDiscovery.newReleases),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HomeInitialShell extends StatelessWidget {
  const _HomeInitialShell({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.horizontalPadding,
        vertical: 24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 148,
            height: 18,
            decoration: BoxDecoration(
              color: context.colors.surfaceRaised,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 214,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: 3,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, _) => Container(
                width: 118,
                decoration: BoxDecoration(
                  color: context.colors.surfaceRaised,
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
