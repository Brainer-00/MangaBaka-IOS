import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';

/// Gives the vertical content a horizontal sibling gesture. Descendant rails
/// can win their own horizontal drag and the screen edges stay available to Back.
class SiblingTabSwipe extends StatefulWidget {
  const SiblingTabSwipe({
    super.key,
    required this.index,
    required this.length,
    required this.onChanged,
    required this.child,
    this.enabled = true,
  }) : pageBuilder = null,
       position = null;

  const SiblingTabSwipe.pages({
    super.key,
    required this.index,
    required this.length,
    required this.onChanged,
    required this.pageBuilder,
    this.position,
    this.enabled = true,
  }) : child = null;

  final int index;
  final int length;
  final ValueChanged<int> onChanged;
  final Widget? child;
  final IndexedWidgetBuilder? pageBuilder;
  final bool enabled;
  final ValueNotifier<double>? position;

  @override
  State<SiblingTabSwipe> createState() => _SiblingTabSwipeState();
}

class _SiblingTabSwipeState extends State<SiblingTabSwipe> {
  double _distance = 0;
  late final _pages = PageController(initialPage: widget.index);
  bool _dragging = false;
  Drag? _pageDrag;
  bool _settlingGesture = false;

  @override
  void initState() {
    super.initState();
    _pages.addListener(_publishPosition);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _publishPosition();
    });
  }

  void _publishPosition() {
    if (!_pages.hasClients || !_pages.position.hasContentDimensions) return;
    if (_pages.page case final page?) widget.position?.value = page;
  }

  @override
  void didUpdateWidget(covariant SiblingTabSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index ||
        (!widget.enabled && (_dragging || _settlingGesture))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _returnToSelection();
      });
    }
  }

  void _returnToSelection() {
    _dragging = false;
    _settlingGesture = false;
    _pageDrag?.cancel();
    final index = widget.index;
    if (widget.pageBuilder == null || !_pages.hasClients) return;
    if ((_pages.page ?? index.toDouble()) == index) return;
    final duration = AppMotion.durationOf(context, AppMotion.base);
    if (duration == Duration.zero) {
      _pages.jumpToPage(index);
    } else {
      _pages.animateToPage(index, duration: duration, curve: AppMotion.enter);
    }
  }

  bool _pageScrollEnded(ScrollEndNotification notification) {
    if (!_settlingGesture || notification.depth != 0) return false;
    _settlingGesture = false;
    final page = (notification.metrics as PageMetrics).page?.round();
    if (page != null && page != widget.index && widget.enabled) {
      widget.onChanged(page);
    }
    return false;
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final width = MediaQuery.sizeOf(context).width;
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        if (widget.enabled && widget.length > 1)
          _ContentTabDrag:
              GestureRecognizerFactoryWithHandlers<_ContentTabDrag>(
                () => _ContentTabDrag(debugOwner: this),
                (gesture) {
                  gesture
                    ..width = width
                    ..rtl = rtl
                    ..pointerCanceled = _returnToSelection
                    ..onStart = (details) {
                      _distance = 0;
                      _dragging = true;
                      _settlingGesture = false;
                      if (widget.pageBuilder != null && _pages.hasClients) {
                        _pageDrag = _pages.position.drag(
                          details,
                          () => _pageDrag = null,
                        );
                      }
                    }
                    ..onUpdate = (details) {
                      if (!_dragging) return;
                      _distance += details.primaryDelta ?? 0;
                      _pageDrag?.update(details);
                    }
                    ..onEnd = (details) {
                      if (!_dragging) return;
                      _dragging = false;
                      if (_pageDrag case final drag?) {
                        if (AppMotion.durationOf(context, AppMotion.base) !=
                            Duration.zero) {
                          _settlingGesture = true;
                          drag.end(details);
                          return;
                        }
                        drag.cancel();
                      }
                      final threshold = widget.pageBuilder == null
                          ? 60.0
                          : _pages.position.viewportDimension * .26;
                      if (_distance.abs() < threshold &&
                          (_distance.abs() < 20 ||
                              (details.primaryVelocity ?? 0).abs() < 600)) {
                        _returnToSelection();
                        return;
                      }
                      final next =
                          widget.index + ((_distance < 0) != rtl ? 1 : -1);
                      if (next >= 0 && next < widget.length) {
                        widget.onChanged(next);
                      } else {
                        _returnToSelection();
                      }
                    }
                    ..onCancel = () {
                      if (_dragging) _returnToSelection();
                    };
                },
              ),
      },
      child: widget.pageBuilder == null
          ? widget.child
          : NotificationListener<ScrollEndNotification>(
              onNotification: _pageScrollEnded,
              child: PageView.builder(
                controller: _pages,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: widget.length,
                itemBuilder: widget.pageBuilder!,
              ),
            ),
    );
  }
}

class _ContentTabDrag extends HorizontalDragGestureRecognizer {
  _ContentTabDrag({super.debugOwner})
    : super(
        supportedDevices: {PointerDeviceKind.touch, PointerDeviceKind.stylus},
      );

  double width = 0;
  bool rtl = false;
  VoidCallback? pointerCanceled;

  @override
  void handleEvent(PointerEvent event) {
    // Flutter reports onEnd for an accepted drag even on an OS cancellation.
    if (event is PointerCancelEvent) pointerCanceled?.call();
    super.handleEvent(event);
  }

  @override
  bool isPointerAllowed(PointerEvent event) =>
      (rtl ? width - event.localPosition.dx : event.localPosition.dx) >= 32 &&
      super.isPointerAllowed(event);
}
