import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/desktop/desktop_layout.dart';
import 'package:mangabaka_app/desktop/widgets/desktop_list_controls.dart';
import 'package:mangabaka_app/features/browse/controllers/mix_controller.dart';
import 'package:mangabaka_app/features/browse/screens/mix_seed_picker.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_filters.dart';
import 'package:mangabaka_app/shared/widgets/seamless_pagination.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_dna_section.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_options_section.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_results_sliver.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_section_header.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_seed_section.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';

class MixScreen extends StatefulWidget {
  const MixScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<MixScreen> createState() => _MixScreenState();
}

class _MixScreenState extends State<MixScreen> {
  late final MixController _controller;
  final _portraitScroll = ScrollController();
  final _landscapeScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _controller = MixController();
  }

  @override
  void dispose() {
    _controller.dispose();
    _portraitScroll.dispose();
    _landscapeScroll.dispose();
    super.dispose();
  }

  void _pickSeeds() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => MixSeedPicker(mix: _controller)),
    );
  }

  void _navigateToDetail(Series series) {
    Navigator.push(
      context,
      AppTransitions.slideUp(SeriesDetailScreen(series: series)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = LocalizationService();
    return ListenableBuilder(
      listenable: Listenable.merge([_controller, l10n]),
      builder: (context, _) {
        final isLandscape =
            MediaQuery.orientationOf(context) == Orientation.landscape;
        return isLandscape ? _buildLandscape(l10n) : _buildPortrait(l10n);
      },
    );
  }

  Widget _buildPortrait(LocalizationService l10n) {
    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: widget.embedded
          ? null
          : AppBar(
              backgroundColor: context.colors.background,
              surfaceTintColor: Colors.transparent,
              leading: _backButton(),
              title: _title(l10n),
              centerTitle: true,
              actions: _actions(),
            ),
      body: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: _resultsViewport(_portraitScroll, [
          if (widget.embedded && _controller.hasSeeds)
            SliverToBoxAdapter(child: _embeddedActions()),
          SliverToBoxAdapter(child: _seedSection(l10n)),
          SliverToBoxAdapter(child: _optionsSection(l10n)),
          if (_controller.dna.isNotEmpty)
            SliverToBoxAdapter(child: _dnaSection(l10n)),
          ..._resultSections(l10n),
        ]),
      ),
    );
  }

  Widget _resultsViewport(ScrollController scroll, List<Widget> slivers) {
    return ScrollToTopViewport(
      controller: scroll,
      child: SeamlessPagination(
        key: ValueKey(_controller.resultGeneration),
        controller: scroll,
        ready: !_controller.loadingPage && _controller.error == null,
        nextPage: _controller.nextPage,
        itemCount: _controller.results.length,
        onNext: _controller.loadMore,
        child: CustomScrollView(controller: scroll, slivers: slivers),
      ),
    );
  }

  List<Widget> _resultSections(
    LocalizationService l10n, {
    bool withControls = true,
  }) => [
    if (_controller.hasSeeds) ...[
      if (withControls)
        SliverToBoxAdapter(child: MixFilters(controller: _controller)),
      if (_controller.results.isNotEmpty)
        SliverToBoxAdapter(child: _resultsHeader(l10n)),
      const SliverToBoxAdapter(child: SizedBox(height: 8)),
    ],
    _resultsSliver(l10n),
    if (_controller.error != null && _controller.results.isNotEmpty)
      SliverToBoxAdapter(
        child: Center(
          child: TextButton(
            onPressed: _controller.loadMore,
            child: Text(l10n.translate('retry')),
          ),
        ),
      ),
    const SliverToBoxAdapter(
      child: SizedBox(height: ScrollToTopViewport.clearance),
    ),
  ];

  Widget _buildLandscape(LocalizationService l10n) {
    // The control panel is proportional but bounded: below ~280px the seed
    // chips wrap badly, above ~360px it steals width the results need.
    final leftWidth = (MediaQuery.sizeOf(context).width * 0.38).clamp(
      280.0,
      360.0,
    );

    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: widget.embedded
          ? null
          : AppBar(
              backgroundColor: context.colors.background,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              leading: _backButton(),
              title: _title(l10n),
              centerTitle: true,
              actions: _actions(),
            ),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: leftWidth,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.embedded && _controller.hasSeeds)
                    _embeddedActions(),
                  _seedSection(l10n),
                  _optionsSection(l10n),
                  if (_controller.dna.isNotEmpty) _dnaSection(l10n),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
          VerticalDivider(width: 1, thickness: 1, color: context.colors.border),
          Expanded(
            child: Column(
              children: [
                if (_controller.hasSeeds) MixFilters(controller: _controller),
                const SizedBox(height: 8),
                Expanded(
                  child: _resultsViewport(
                    _landscapeScroll,
                    _resultSections(l10n, withControls: false),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _backButton() => IconButton(
    icon: Icon(Icons.arrow_back, color: context.colors.text, size: 22),
    onPressed: () => Navigator.pop(context),
  );

  Widget _title(LocalizationService l10n) => Text(
    l10n.translate('mix').toUpperCase(),
    style: AppTypography.display(
      color: context.colors.text,
      fontWeight: FontWeight.w500,
      fontSize: 22,
    ),
  );

  List<Widget> _actions() => [
    if (_controller.hasSeeds)
      Padding(
        padding: const EdgeInsets.only(right: 8),
        child: IconButton(
          icon: Icon(
            Icons.backspace_outlined,
            color: context.colors.textMuted,
            size: 22,
          ),
          onPressed: _controller.clearSeeds,
          tooltip: LocalizationService().translate('mix_clear_seeds'),
        ),
      ),
  ];

  Widget _embeddedActions() =>
      Row(mainAxisAlignment: MainAxisAlignment.end, children: _actions());

  Widget _seedSection(LocalizationService l10n) => MixSeedSection(
    controller: _controller,
    l10n: l10n,
    onSeedTap: _navigateToDetail,
    onPickSeeds: _pickSeeds,
  );

  Widget _optionsSection(LocalizationService l10n) =>
      MixOptionsSection(controller: _controller, l10n: l10n);

  Widget _dnaSection(LocalizationService l10n) =>
      MixDnaSection(dna: _controller.dna, l10n: l10n);

  Widget _resultsHeader(LocalizationService l10n) {
    final header = MixSectionHeader(
      icon: Icons.auto_awesome_rounded,
      title: l10n.translate('mix_results'),
      trailing: l10n
          .translate('mix_results_loaded')
          .replaceAll('{count}', '${_controller.results.length}'),
      trailingFontSize: 16,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      // The same list-style toggle Browse carries, so a mix can be read as a
      // grid or a list without a trip to settings. It writes the Browse style,
      // which is what the results below already follow.
      child: DesktopLayout.isActive(context)
          ? Row(
              children: [
                Expanded(child: header),
                const DesktopListStyleToggle(scope: DesktopListScope.browse),
              ],
            )
          : header,
    );
  }

  Widget _resultsSliver(LocalizationService l10n) => MixResultsSliver(
    controller: _controller,
    l10n: l10n,
    onSeriesTap: _navigateToDetail,
  );
}
