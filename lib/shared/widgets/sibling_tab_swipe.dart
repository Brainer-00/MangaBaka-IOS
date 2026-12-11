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
  }) : pageBuilder = null;

  const SiblingTabSwipe.pages({
    super.key,
    required this.index,
    required this.length,
    required this.onChanged,
    required this.pageBuilder,
    this.enabled = true,
  }) : child = null;

  final int index;
  final int length;
  final ValueChanged<int> onChanged;
  final Widget? child;
  final IndexedWidgetBuilder? pageBuilder;
  final bool enabled;

  @override
  State<SiblingTabSwipe> createState() => _SiblingTabSwipeState();
}

class _SiblingTabSwipeState extends State<SiblingTabSwipe> {
  double _distance = 0;
  late final _pages = PageController(initialPage: widget.index);
  bool _dragging = false;
  double _dragStartPixels = 0;

  @override
  void didUpdateWidget(covariant SiblingTabSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index || (!widget.enabled && _dragging)) {
      _dragging = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _settle(widget.index);
      });
    }
  }

  void _settle(int index) {
    if (widget.pageBuilder == null || !_pages.hasClients) return;
    final duration = AppMotion.durationOf(context, AppMotion.base);
    if (duration == Duration.zero) {
      _pages.jumpToPage(index);
    } else {
      _pages.animateToPage(index, duration: duration, curve: AppMotion.enter);
    }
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
                    ..pointerCanceled = () {
                      if (!_dragging) return;
                      _dragging = false;
                      _settle(widget.index);
                    }
                    ..onStart = (_) {
                      _distance = 0;
                      _dragging = true;
                      if (widget.pageBuilder != null && _pages.hasClients) {
                        _dragStartPixels = _pages.position.pixels;
                      }
                    }
                    ..onUpdate = (details) {
                      if (!_dragging) return;
                      _distance += details.primaryDelta ?? 0;
                      if (widget.pageBuilder != null && _pages.hasClients) {
                        final position = _pages.position;
                        _pages.jumpTo(
                          (_dragStartPixels + (rtl ? _distance : -_distance))
                              .clamp(
                                position.minScrollExtent,
                                position.maxScrollExtent,
                              ),
                        );
                      }
                    }
                    ..onEnd = (details) {
                      if (!_dragging) return;
                      _dragging = false;
                      final threshold = widget.pageBuilder == null
                          ? 60.0
                          : _pages.position.viewportDimension * .26;
                      if (_distance.abs() < threshold &&
                          (_distance.abs() < 20 ||
                              (details.primaryVelocity ?? 0).abs() < 600)) {
                        _settle(widget.index);
                        return;
                      }
                      final next =
                          widget.index + ((_distance < 0) != rtl ? 1 : -1);
                      if (next >= 0 && next < widget.length) {
                        widget.onChanged(next);
                      } else {
                        _settle(widget.index);
                      }
                    }
                    ..onCancel = () {
                      _dragging = false;
                      _settle(widget.index);
                    };
                },
              ),
      },
      child: widget.pageBuilder == null
          ? widget.child
          : PageView.builder(
              controller: _pages,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: widget.length,
              itemBuilder: widget.pageBuilder!,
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
  VoidCallback? pointerCanceled;

  @override
  void handleEvent(PointerEvent event) {
    // Flutter reports onEnd for an accepted drag even on an OS cancellation.
    if (event is PointerCancelEvent) pointerCanceled?.call();
    super.handleEvent(event);
  }

  @override
  bool isPointerAllowed(PointerEvent event) =>
      event.position.dx >= 32 &&
      event.position.dx <= width - 32 &&
      super.isPointerAllowed(event);
}
