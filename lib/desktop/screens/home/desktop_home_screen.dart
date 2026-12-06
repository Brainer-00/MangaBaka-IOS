import 'package:mangabaka_app/features/news/screens/updates_screen.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/desktop/desktop_layout.dart';
import 'package:mangabaka_app/desktop/screens/home/desktop_trending_board.dart';
import 'package:mangabaka_app/desktop/screens/home/desktop_upcoming_rail.dart';
import 'package:mangabaka_app/desktop/shell/desktop_shell.dart';
import 'package:mangabaka_app/desktop/widgets/desktop_carousel.dart';
import 'package:mangabaka_app/desktop/widgets/desktop_cover_card.dart';
import 'package:mangabaka_app/desktop/widgets/desktop_surfaces.dart';
import 'package:mangabaka_app/features/home/controllers/home_controller.dart';
import 'package:mangabaka_app/features/home/screens/home_discovery_screen.dart';
import 'package:mangabaka_app/features/home/screens/recommendations_screen.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/home/widgets/surprise_me.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/publisher/screens/publisher_screens.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_discovery_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/stacks/stack_controller.dart';
import 'package:mangabaka_app/features/stacks/stack_service.dart';
import 'package:mangabaka_app/features/stacks/stack_ui.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';

/// Desktop presentation of the shared Home feed.
class DesktopHomeScreen extends StatefulWidget {
  static final GlobalKey<DesktopHomeScreenState> stateKey =
      GlobalKey<DesktopHomeScreenState>();

  const DesktopHomeScreen({
    super.key,
    this.homeService,
    this.publicStacks,
    this.publisherDiscovery,
  });

  final HomeService? homeService;
  final PublicStackReader? publicStacks;
  final PublisherDiscoveryService? publisherDiscovery;

  @override
  State<DesktopHomeScreen> createState() => DesktopHomeScreenState();
}

class DesktopHomeScreenState extends State<DesktopHomeScreen>
    implements DesktopRefreshable {
  final _scroll = ScrollController();
  late final HomeController _home;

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
    );
  }

  @override
  void dispose() {
    _home.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Future<void> refresh() => _home.refresh();

  void _open(HomeDiscovery discovery, {TopGenre? category}) {
    Navigator.of(context).push(
      AppTransitions.slideRight(
        HomeDiscoveryScreen(
          home: _home,
          discovery: discovery,
          category: category,
        ),
      ),
    );
  }

  static const double _railMinWidth = 1100;
  static const double _railWidth = 320;

  @override
  Widget build(BuildContext context) {
    final l10n = LocalizationService();
    return ListenableBuilder(
      listenable: Listenable.merge([l10n, _home]),
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final showRail = constraints.maxWidth >= _railMinWidth;
            final feed = ScrollToTopViewport(
              controller: _scroll,
              child: ListView(
                key: const PageStorageKey('desktop-home-feed'),
                controller: _scroll,
                padding: const EdgeInsets.only(
                  bottom: ScrollToTopViewport.clearance,
                ),
                children: [
                  DesktopPageHeader(
                    title: l10n.translate('home'),
                    subtitle: l10n.translate('home_subtitle'),
                    actions: [
                      DesktopIconButton(
                        icon: Icons.newspaper_outlined,
                        tooltip: l10n.translate('updates'),
                        onPressed: () => UpdatesScreen.open(context),
                      ),

                      DesktopIconButton(
                        icon: Icons.refresh_rounded,
                        filled: true,
                        tooltip: '${l10n.translate('retry')}  (Ctrl+R)',
                        onPressed: refresh,
                      ),
                    ],
                  ),
                  if (_home.manualRefreshDeferred)
                    _padded(Text(l10n.translate('home_refresh_pending'))),
                  if (_home.showForYou)
                    _rail(
                      l10n.translate('recommendations_for_you'),
                      _home.forYou,
                      series: _home.preview,
                      onViewAll: () => Navigator.of(context).push(
                        AppTransitions.slideRight(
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
                    const SizedBox(height: 8),
                    TopInHeader(home: _home),
                    for (final category in _home.selection)
                      _rail(
                        category.name,
                        _home.genre(category.tagId),
                        onViewAll: () =>
                            _open(HomeDiscovery.topIn, category: category),
                      ),
                  ],
                  _padded(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DesktopTrendingBoard(
                          series: _home.items(_home.trending),
                          unavailable: _home.trending.failed,
                          loading:
                              _home.trending.loading &&
                              _home.items(_home.trending).isEmpty,
                          selectedType: _home.trendingType,
                          window: _home.trendingWindow,
                          onTypeChanged: (type) =>
                              _home.selectTrending(type, _home.trendingWindow),
                          onWindowChanged: (days) =>
                              _home.selectTrending(_home.trendingType, days),
                          onViewAll: () => _open(HomeDiscovery.trending),
                        ),
                        if (_home.trending.failed &&
                            _home.items(_home.trending).isNotEmpty)
                          Text(_failure(_home.trending), style: _subtitleStyle),
                      ],
                    ),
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
                    onViewAll: () => _open(HomeDiscovery.rising),
                  ),
                  _rail(l10n.translate('hidden_gems'), _home.hiddenGems),
                  _rail(
                    l10n.translate('new_releases'),
                    _home.newReleases,
                    onViewAll: () => _open(HomeDiscovery.newReleases),
                  ),
                ],
              ),
            );

            return SurpriseMeViewport(
              service: _home.service,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: feed),
                  if (showRail)
                    Container(
                      width: _railWidth,
                      decoration: BoxDecoration(
                        border: Border(
                          left: BorderSide(color: AppConstants.borderColor),
                        ),
                      ),
                      child: const DesktopUpcomingRail(),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _padded(Widget child) => Padding(
    padding: const EdgeInsets.fromLTRB(
      DesktopTokens.pagePadding,
      0,
      DesktopTokens.pagePadding,
      DesktopTokens.sectionGap,
    ),
    child: child,
  );

  String _failure(HomeLoad<List<Series>> load) =>
      LocalizationService().translate(
        _home.items(load).isEmpty
            ? 'failed_to_load'
            : 'home_showing_saved_results',
      );

  TextStyle get _subtitleStyle => TextStyle(color: context.colors.textMuted);

  Widget _rail(
    String title,
    HomeLoad<List<Series>> load, {
    List<Series>? series,
    String? subtitle,
    VoidCallback? onViewAll,
  }) {
    final items = series ?? _home.items(load);
    final loading =
        items.isEmpty && (load.loading || !load.failed && load.value == null);
    if (!loading && !load.failed && items.isEmpty && onViewAll == null) {
      return const SizedBox.shrink();
    }
    const width = 156.0;
    return _padded(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (loading || items.isNotEmpty)
            DesktopCarousel(
              title: title,
              loading: loading,
              onViewAll: onViewAll,
              itemCount: items.length,
              itemWidth: width,
              height: width * 1.5 + 70,
              itemBuilder: (context, i) => DesktopCoverCard(
                series: items[i],
                width: width,
                heroTag: 'home_${title}_$i',
              ),
            )
          else
            DesktopSectionTitle(
              title: title,
              trailing: onViewAll == null
                  ? null
                  : DesktopPillButton(
                      label: LocalizationService().translate('view_all'),
                      onPressed: onViewAll,
                    ),
            ),
          if (subtitle != null) Text(subtitle, style: _subtitleStyle),
          if (load.failed) Text(_failure(load), style: _subtitleStyle),
        ],
      ),
    );
  }
}
