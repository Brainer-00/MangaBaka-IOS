import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/number_utils.dart';
import 'package:mangabaka_app/features/library/constants/library_screen_constants.dart';

/// The library's status tabs, with the selected pill taking on that status's
/// colour and interpolating between them as the user swipes.
///
/// The colour follows the swipe rather than snapping at the halfway point, so
/// the pill reads as one object travelling between tabs.
class LibraryTabBar extends StatefulWidget implements PreferredSizeWidget {
  final TabController controller;

  /// Entry counts per tab key. Missing keys read as zero.
  final Map<String, int> counts;

  final bool isLandscape;

  static const double _height = 48;

  const LibraryTabBar({
    super.key,
    required this.controller,
    required this.counts,
    required this.isLandscape,
  });

  @override
  Size get preferredSize => const Size.fromHeight(_height);

  @override
  State<LibraryTabBar> createState() => _LibraryTabBarState();
}

class _LibraryTabBarState extends State<LibraryTabBar> {
  Color? _lastColor;
  Color? _fromColor;
  int? _target;
  double _origin = 0;

  @override
  void didUpdateWidget(LibraryTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _target = null;
      _lastColor = null;
    }
  }

  Color _sourceColor(String key) => key == LibraryScreenConstants.allKey
      ? EirenYuPalette.crimsonMoon
      : AppConstants.getColorForState(key);

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final l10n = LocalizationService();
    final showCounts = SettingsManager().showLibraryTabCounts;
    final tabs = LibraryScreenConstants.tabs;

    return AnimatedBuilder(
      // The controller's animation drives the colour blend; without it the
      // pill would only recolour once the swipe had settled.
      animation: controller.animation ?? controller,
      builder: (context, _) {
        final position =
            controller.animation?.value ?? controller.index.toDouble();
        final maxIndex = tabs.length - 1;
        final lower = position.floor().clamp(0, maxIndex);
        final upper = position.ceil().clamp(0, maxIndex);
        final t = (position - lower).clamp(0.0, 1.0);

        final background = context.colors.background;
        Color visibleStatus(int index) {
          final key = tabs[index].key;
          final source = _sourceColor(key);
          return key == 'paused'
              ? source
              : MbPalette.ensureContrast(source, background, minimum: 3);
        }

        Color indicatorColor;
        if (controller.indexIsChanging) {
          if (_target != controller.index) {
            _target = controller.index;
            _origin = position == controller.index
                ? controller.previousIndex.toDouble()
                : position;
            _fromColor = _lastColor ?? visibleStatus(controller.previousIndex);
          }
          final destination = controller.index.toDouble();
          final totalDistance = (destination - _origin).abs();
          final progress = totalDistance == 0
              ? 1.0
              : (1 - (destination - position).abs() / totalDistance).clamp(
                  0.0,
                  1.0,
                );
          indicatorColor = Color.lerp(
            _fromColor,
            visibleStatus(controller.index),
            progress,
          )!;
        } else {
          _target = null;
          indicatorColor = Color.lerp(
            visibleStatus(lower),
            visibleStatus(upper),
            t,
          )!;
        }
        _lastColor = indicatorColor;

        return TabBar(
          controller: controller,
          isScrollable: true,
          // Centred in landscape, where the tabs do not fill the width and a
          // left-aligned row leaves a conspicuous gap.
          tabAlignment: widget.isLandscape
              ? TabAlignment.center
              : TabAlignment.start,
          dividerColor: Colors.transparent,
          indicatorSize: TabBarIndicatorSize.tab,
          indicator: BoxDecoration(
            color: indicatorColor,
            borderRadius: BorderRadius.circular(AppConstants.pillRadius),
          ),
          indicatorPadding: const EdgeInsets.symmetric(
            horizontal: 5,
            vertical: 6,
          ),
          labelPadding: EdgeInsets.zero,
          overlayColor: WidgetStateProperty.all(Colors.transparent),
          splashFactory: NoSplash.splashFactory,
          tabs: [
            for (var i = 0; i < tabs.length; i++)
              _LibraryTab(
                label: l10n.translate(tabs[i].key),
                count: showCounts ? (widget.counts[tabs[i].key] ?? 0) : null,
                // 1.0 when fully selected, 0.0 when fully unselected, and
                // partway through a swipe for the two tabs either side of it.
                selectionWeight: (1.0 - (position - i).abs()).clamp(0.0, 1.0),
                indicatorColor: indicatorColor,
              ),
          ],
        );
      },
    );
  }
}

class _LibraryTab extends StatelessWidget implements PreferredSizeWidget {
  final String label;

  /// Null hides the count entirely.
  final int? count;

  final double selectionWeight;
  final Color indicatorColor;

  const _LibraryTab({
    required this.label,
    required this.count,
    required this.selectionWeight,
    required this.indicatorColor,
  });

  @override
  Size get preferredSize => const Size.fromHeight(48);

  @override
  Widget build(BuildContext context) {
    // The label sits on the coloured pill once selected, so it crosses to that
    // status's ink as the pill arrives under it.
    final colors = context.colors;
    final onColor = MbPalette.readableOn(indicatorColor);
    final effectiveBackground = Color.alphaBlend(
      indicatorColor.withValues(alpha: selectionWeight),
      colors.background,
    );
    final labelColor = MbPalette.ensureContrast(
      Color.lerp(colors.text, onColor, selectionWeight)!,
      effectiveBackground,
      minimum: 4.5,
    );
    final countColor = MbPalette.ensureContrast(
      Color.lerp(colors.textMuted, onColor, selectionWeight)!,
      effectiveBackground,
      minimum: 4.5,
    );

    return Tab(
      height: 48,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              label.toUpperCase(),
              style: AppTypography.display(fontSize: 13, color: labelColor),
            ),
            if (count != null) ...[
              const SizedBox(width: 8),
              Text(
                NumberUtils.formatCount(count!),
                style: AppTypography.display(
                  fontSize: 12,
                  // Dimmer than the label: a count is secondary information,
                  // and at full strength it competes with the tab name.
                  color: countColor,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
