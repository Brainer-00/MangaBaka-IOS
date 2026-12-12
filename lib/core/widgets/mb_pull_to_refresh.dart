import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';

/// Keeps Flutter's gesture and refresh state machine while drawing EirenYu's
/// refresh artwork over the existing scrollable.
class MbPullToRefresh extends StatefulWidget {
  const MbPullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.notificationPredicate = defaultScrollNotificationPredicate,
    this.visible = true,
    this.reserveArtworkSpace = false,
  });

  final RefreshCallback onRefresh;
  final Widget child;
  final ScrollNotificationPredicate notificationPredicate;
  final bool visible;
  final bool reserveArtworkSpace;

  @override
  State<MbPullToRefresh> createState() => MbPullToRefreshState();
}

/// Marks retained tabs without muting unrelated tickers or delaying a refresh.
class MbRefreshVisibility extends StatelessWidget {
  const MbRefreshVisibility({
    super.key,
    required this.visible,
    required this.child,
  });

  final bool visible;
  final Widget child;

  static bool isVisible(BuildContext context) => _RefreshVisibility.of(context);

  @override
  Widget build(BuildContext context) => _RefreshVisibility(
    visible: _RefreshVisibility.of(context) && visible,
    child: child,
  );
}

class _RefreshVisibility extends InheritedWidget {
  const _RefreshVisibility({required this.visible, required super.child});

  final bool visible;

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_RefreshVisibility>()
          ?.visible ??
      true;

  @override
  bool updateShouldNotify(_RefreshVisibility oldWidget) =>
      visible != oldWidget.visible;
}

class MbPullToRefreshState extends State<MbPullToRefresh>
    with SingleTickerProviderStateMixin {
  final _indicator = GlobalKey<RefreshIndicatorState>();
  late final _reveal = AnimationController(vsync: this);
  RefreshIndicatorStatus? _status;
  double _pullDistance = 0;
  bool _refreshing = false;
  bool _artworkVisible = false;

  bool get _reduceMotion => MediaQuery.disableAnimationsOf(context);

  Future<void> show() async {
    if (_artworkVisible) await _indicator.currentState?.show();
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  void _onStatus(RefreshIndicatorStatus? status) {
    _status = status;
    switch (status) {
      case RefreshIndicatorStatus.drag:
        _pullDistance = 0;
        _reveal.value = 0;
      case RefreshIndicatorStatus.snap:
        if (!_artworkVisible || _reduceMotion) {
          _reveal.value = 1;
        } else {
          _reveal.animateTo(
            1,
            duration: AppMotion.fast,
            curve: AppMotion.enter,
          );
        }
      case RefreshIndicatorStatus.canceled:
        _hide();
      default:
        break;
    }
  }

  bool _observePull(ScrollNotification notification) {
    if (_status != RefreshIndicatorStatus.drag &&
        _status != RefreshIndicatorStatus.armed) {
      return false;
    }
    if (notification.metrics.axis != Axis.vertical ||
        !widget.notificationPredicate(notification)) {
      return false;
    }
    final delta = switch (notification) {
      ScrollUpdateNotification(:final scrollDelta, dragDetails: Object()) =>
        scrollDelta,
      OverscrollNotification(:final overscroll, dragDetails: Object()) =>
        overscroll,
      _ => null,
    };
    if (delta != null) {
      final direction = notification.metrics.axisDirection;
      _pullDistance += direction == AxisDirection.down ? -delta : delta;
      _reveal.value = (_pullDistance / 80).clamp(0.0, 1.0);
    }
    return false;
  }

  Widget _layoutWithArtwork(Widget child) => LayoutBuilder(
    builder: (context, limits) {
      final height = math.min(
        math.min(96.0, limits.maxHeight / 3),
        limits.maxWidth / ErenSprite.aspectRatio,
      );
      return Column(
        children: [
          if (_artworkVisible && height > 0)
            AnimatedBuilder(
              animation: _reveal,
              builder: (context, _) {
                final progress = _reveal.value;
                if (progress == 0) return const SizedBox.shrink();
                // The viewport moves with the clipping edge, so newly
                // available results can render during the exit safely.
                return ClipRect(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    heightFactor: progress,
                    child: Opacity(opacity: progress, child: _artwork(height)),
                  ),
                );
              },
            ),
          Expanded(child: child),
        ],
      );
    },
  );

  void _hide() {
    if (!_artworkVisible || _reduceMotion) {
      _reveal.value = 0;
    } else if (_reveal.value > 0) {
      _reveal.animateBack(0, duration: AppMotion.fast, curve: AppMotion.exit);
    }
  }

  Future<void> _refresh() async {
    _status = RefreshIndicatorStatus.refresh;
    setState(() => _refreshing = true);
    try {
      await widget.onRefresh();
    } catch (error) {
      // Feature callbacks own user-facing errors. Record unexpected failures
      // here so Flutter's unawaited refresh completion cannot leak an error.
      LoggingService.logger.warning('Pull-to-refresh callback failed', error);
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
        _hide();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final retainedTabVisible = _RefreshVisibility.of(context);
    final routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    _artworkVisible =
        widget.visible && retainedTabVisible && routeVisible && tickerEnabled;
    if (!_artworkVisible && _reveal.isAnimating) {
      _reveal.value = _status == RefreshIndicatorStatus.snap ? 1 : 0;
    }
    return Stack(
      children: [
        RefreshIndicator.noSpinner(
          key: _indicator,
          onRefresh: _refresh,
          onStatusChange: _onStatus,
          notificationPredicate: widget.notificationPredicate,
          child: NotificationListener<ScrollNotification>(
            onNotification: _observePull,
            child: widget.reserveArtworkSpace
                ? _layoutWithArtwork(widget.child)
                : widget.child,
          ),
        ),
        if (_artworkVisible && !widget.reserveArtworkSpace)
          Positioned.fill(
            child: IgnorePointer(
              child: SafeArea(
                bottom: false,
                child: AnimatedBuilder(
                  animation: _reveal,
                  builder: (context, _) {
                    final progress = _reveal.value;
                    if (progress == 0) return const SizedBox.shrink();
                    return LayoutBuilder(
                      builder: (context, limits) {
                        final height = math.min(
                          math.min(96.0, limits.maxHeight - 8),
                          limits.maxWidth / ErenSprite.aspectRatio,
                        );
                        if (height <= 0) return const SizedBox.shrink();
                        return Align(
                          alignment: Alignment.topCenter,
                          child: Transform.translate(
                            offset: Offset(
                              0,
                              _reduceMotion ? 8 : 8 - (1 - progress) * 28,
                            ),
                            child: Opacity(
                              opacity: progress,
                              child: _artwork(height),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _artwork(double height) => Semantics(
    container: true,
    liveRegion: _refreshing,
    label: _refreshing
        ? MaterialLocalizations.of(context).refreshIndicatorSemanticLabel
        : null,
    child: SizedBox(
      width: height * ErenSprite.aspectRatio,
      height: height,
      child: ErenSprite(animate: _refreshing && !_reduceMotion),
    ),
  );
}

/// Shares the exact refresh artwork and image-cache key with initial loaders.
class ErenSprite extends StatefulWidget {
  const ErenSprite({super.key, required this.animate, this.artworkKey});

  static const _asset = ExactAssetImage(
    'assets/branding/eirenyu/runtime/eren_refresh.webp',
  );
  static const _width = 120.0;
  static const _height = 128.0;
  static const aspectRatio = _width / _height;
  static const _columns = 6;
  static const _frameCount = 24;
  static const _frameTime = Duration(milliseconds: 50);
  static final _frames = List<Rect>.generate(
    _frameCount,
    (i) => Rect.fromLTWH(
      (i % _columns) * _width,
      (i ~/ _columns) * _height,
      _width,
      _height,
    ),
    growable: false,
  );

  final bool animate;
  final Key? artworkKey;

  @override
  State<ErenSprite> createState() => ErenSpriteState();
}

class ErenSpriteState extends State<ErenSprite>
    with SingleTickerProviderStateMixin {
  final _frame = ValueNotifier(0);
  ImageInfo? _image;
  ImageStream? _stream;
  late final _listener = ImageStreamListener(_onImage, onError: _onError);
  late final Ticker _ticker = createTicker(_onTick);
  late final AppLifecycleListener _lifecycle;
  bool _appVisible = true;

  @override
  void initState() {
    super.initState();
    _onLifecycle(SchedulerBinding.instance.lifecycleState);
    // Register only while the character is visible.
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ErenSprite._asset.resolve(
      createLocalImageConfiguration(context),
    );
    if (_stream?.key == next.key) return;
    _stream?.removeListener(_listener);
    _stream = next..addListener(_listener);
  }

  @override
  void didUpdateWidget(ErenSprite oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateTicker();
  }

  void _onImage(ImageInfo image, bool synchronous) {
    if (image.image.width != ErenSprite._width * ErenSprite._columns ||
        image.image.height !=
            ErenSprite._height *
                (ErenSprite._frameCount ~/ ErenSprite._columns)) {
      image.dispose();
      _onError(StateError('Invalid refresh atlas dimensions'), null);
      return;
    }
    final previous = _image;
    setState(() => _image = image);
    previous?.dispose();
    _updateTicker();
  }

  void _onError(Object error, StackTrace? _) {
    LoggingService.logger.warning('Refresh artwork unavailable', error);
  }

  void _onLifecycle(AppLifecycleState? state) {
    _appVisible =
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
    _updateTicker();
  }

  void _updateTicker() {
    if (widget.animate && _appVisible && _image != null) {
      if (!_ticker.isActive) _ticker.start();
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    _frame.value =
        (elapsed.inMilliseconds ~/ ErenSprite._frameTime.inMilliseconds) %
        ErenSprite._frameCount;
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _lifecycle.dispose();
    _ticker.dispose();
    _frame.dispose();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) {
      return const Icon(Icons.refresh_rounded, size: 32);
    }
    return RepaintBoundary(
      child: CustomPaint(
        key: widget.artworkKey ?? const ValueKey('mb-refresh-artwork'),
        painter: _RefreshPainter(image.image, _frame),
      ),
    );
  }
}

class _RefreshPainter extends CustomPainter {
  _RefreshPainter(this.image, this.frame) : super(repaint: frame);

  final ui.Image image;
  final ValueNotifier<int> frame;
  static final _paint = Paint()..filterQuality = FilterQuality.none;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawImageRect(
    image,
    ErenSprite._frames[frame.value],
    Offset.zero & size,
    _paint,
  );

  @override
  bool shouldRepaint(_RefreshPainter oldDelegate) => image != oldDelegate.image;
}
