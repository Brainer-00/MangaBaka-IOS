import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/design/mb_segmented_selector.dart';

class SeriesSegmentedControl extends StatefulWidget {
  final String selectedTab;
  final ValueChanged<String> onTabChanged;
  final double horizontalPadding;
  final ValueNotifier<double>? position;

  const SeriesSegmentedControl({
    super.key,
    required this.selectedTab,
    required this.onTabChanged,
    this.horizontalPadding = 16.0,
    this.position,
  });

  static const tabs = [
    'Info',
    'Covers',
    'Related',
    'Similar',
    'News',
    'Collections',
    'Works',
  ];

  @override
  State<SeriesSegmentedControl> createState() => _SeriesSegmentedControlState();
}

class _SeriesSegmentedControlState extends State<SeriesSegmentedControl>
    with SingleTickerProviderStateMixin {
  late final MbTabController _controller;

  @override
  void initState() {
    super.initState();
    _controller = MbTabController(
      length: SeriesSegmentedControl.tabs.length,
      vsync: this,
      initialIndex: _indexFor(widget.selectedTab),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didUpdateWidget(covariant SeriesSegmentedControl old) {
    super.didUpdateWidget(old);
    final newIndex = _indexFor(widget.selectedTab);
    if (_controller.index != newIndex) {
      _controller.animateTo(newIndex);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int _indexFor(String tab) {
    final i = SeriesSegmentedControl.tabs.indexOf(tab);
    return i < 0 ? 0 : i;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.position case final position?) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
        child: MbSegmentedSelector(
          alignment: AlignmentDirectional.centerStart,
          labels: [
            for (final tab in SeriesSegmentedControl.tabs) tab.toUpperCase(),
          ],
          style: AppTypography.display(fontSize: 13),
          selected: _indexFor(widget.selectedTab),
          position: position,
          onChanged: (index) =>
              widget.onTabChanged(SeriesSegmentedControl.tabs[index]),
        ),
      );
    }
    final colors = context.colors;
    // Same pill strip as the library tabs, so a "one of many" choice looks
    // identical wherever it appears.
    return SelectionContainer.disabled(
      child: TabBar(
        controller: _controller,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        onTap: (index) {
          widget.onTabChanged(SeriesSegmentedControl.tabs[index]);
        },
        // The strip's own indicatorPadding already insets each pill by 5, so
        // the outer padding is reduced to match — clamped, because callers
        // (the wide layout) legitimately pass 0.
        padding: EdgeInsets.symmetric(
          horizontal: (widget.horizontalPadding - 5).clamp(0.0, 64.0),
        ),
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: colors.accent,
          borderRadius: BorderRadius.circular(AppConstants.pillRadius),
        ),
        indicatorPadding: const EdgeInsets.symmetric(
          horizontal: 5,
          vertical: 6,
        ),
        labelPadding: EdgeInsets.zero,
        labelColor: colors.usesCanonicalYellow
            ? colors.onAccent
            : colors.accentOn(colors.accent),
        unselectedLabelColor: MbPalette.ensureContrast(
          colors.text,
          colors.background,
        ),
        labelStyle: AppTypography.display(fontSize: 13),
        unselectedLabelStyle: AppTypography.display(fontSize: 13),
        overlayColor: WidgetStateProperty.all(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        tabs: SeriesSegmentedControl.tabs
            .map(
              (t) => Tab(
                height: 48,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Text(t.toUpperCase()),
                ),
              ),
            )
            .toList(),
      ),
    );
  }
}
