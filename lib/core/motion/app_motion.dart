import 'package:flutter/material.dart';

/// Motion tokens for the Ink & Amber system.
///
/// One vocabulary of durations and curves so every transition in the app feels
/// like it came from the same hand. Durations are deliberately short — this is
/// a browsing app, and motion that reads as "snappy" survives repetition where
/// motion that reads as "cinematic" starts to feel slow by the tenth time.
abstract final class AppMotion {
  /// Press feedback, hovers, colour swaps.
  static const Duration fast = Duration(milliseconds: 140);

  /// The default: entrances, expansions, most state changes.
  static const Duration base = Duration(milliseconds: 260);

  /// Page transitions and larger surfaces (sheets, dialogs).
  static const Duration slow = Duration(milliseconds: 360);

  /// Standard decelerate — anything entering the screen.
  static const Curve enter = Curves.easeOutCubic;

  /// Anything leaving the screen.
  static const Curve exit = Curves.easeInCubic;

  /// Emphasised in-out for things that move and settle.
  static const Curve emphasized = Curves.easeInOutCubic;

  /// A slight overshoot, for elements that should feel physical (press
  /// release, the amber selection disc).
  static const Curve overshoot = Curves.easeOutBack;

  /// Per-item delay in a staggered list. Capped by [staggerCap] so a long
  /// list never leaves the last rows waiting.
  static const Duration stagger = Duration(milliseconds: 32);

  /// Highest stagger index that still receives a delay.
  static const int staggerCap = 8;

  static Duration staggerDelay(int index) =>
      stagger * index.clamp(0, staggerCap);

  static Duration durationOf(BuildContext context, Duration duration) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;

  static ChipAnimationStyle chipStyle(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return ChipAnimationStyle(
      enableAnimation: reduced
          ? AnimationStyle.noAnimation
          : const AnimationStyle(duration: fast),
      selectAnimation: reduced
          ? AnimationStyle.noAnimation
          : const AnimationStyle(duration: base),
      avatarDrawerAnimation: reduced
          ? AnimationStyle.noAnimation
          : const AnimationStyle(duration: fast),
    );
  }
}

/// Retains Flutter's tab positions and swipe behavior while using app timing
/// for programmatic and tapped selections.
class MbTabController extends TabController {
  MbTabController({
    required super.length,
    required super.vsync,
    super.initialIndex,
  }) : super(animationDuration: AppMotion.base);

  bool reduceMotion = false;

  @override
  void animateTo(
    int value, {
    Duration? duration,
    Curve curve = AppMotion.emphasized,
  }) {
    super.animateTo(
      value,
      duration: reduceMotion ? Duration.zero : duration ?? AppMotion.base,
      curve: curve,
    );
  }
}

/// Fade-and-rise entrance, optionally staggered by [index].
///
/// Used for list rows, rails and card grids so content arrives rather than
/// simply appearing. Runs once on first build.
class MbEntrance extends StatefulWidget {
  final Widget child;
  final int index;
  final Duration duration;

  /// Distance in logical pixels the child rises through.
  final double offset;

  const MbEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.duration = AppMotion.base,
    this.offset = 14,
  });

  @override
  State<MbEntrance> createState() => _MbEntranceState();
}

class _MbEntranceState extends State<MbEntrance>
    with SingleTickerProviderStateMixin {
  late final Duration _delay = AppMotion.staggerDelay(widget.index);

  // The stagger is expressed as a leading Interval on a single controller
  // rather than a delayed start. A pending Timer would outlive the widget on
  // dispose (and fails widget tests outright); an Interval is cancelled with
  // the controller for free.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _delay + widget.duration,
  );

  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _controller,
    curve: Interval(
      _delay.inMicroseconds /
          (_delay + widget.duration).inMicroseconds.clamp(1, 1 << 31),
      1.0,
      curve: AppMotion.enter,
    ),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else if (_controller.isDismissed && !_controller.isAnimating) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curved,
      builder: (context, child) {
        return Opacity(
          opacity: _curved.value,
          child: Transform.translate(
            offset: Offset(0, (1 - _curved.value) * widget.offset),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Wraps a tappable surface with a subtle scale-down while held.
///
/// The design system's buttons are flat blocks of colour, so they have no
/// depth cue of their own; this supplies the "it moved when I touched it"
/// feedback that flat surfaces otherwise lack.
class MbTappable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Scale at full press. Larger surfaces want a shallower dip.
  final double pressedScale;

  const MbTappable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.96,
  });

  @override
  State<MbTappable> createState() => _MbTappableState();
}

class _MbTappableState extends State<MbTappable> {
  bool _pressed = false;

  @override
  void didUpdateWidget(covariant MbTappable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onTap == null && widget.onLongPress == null) _pressed = false;
  }

  void _set(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final pressed = enabled && _pressed;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => _set(true) : null,
      onTapUp: enabled ? (_) => _set(false) : null,
      onTapCancel: enabled ? () => _set(false) : null,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              _set(false);
              widget.onLongPress?.call();
            },
      child: AnimatedScale(
        scale: pressed && !reduceMotion ? widget.pressedScale : 1.0,
        duration: reduceMotion ? Duration.zero : AppMotion.fast,
        curve: AppMotion.emphasized,
        child: Opacity(
          opacity: pressed && reduceMotion ? 0.78 : 1,
          child: widget.child,
        ),
      ),
    );
  }
}
