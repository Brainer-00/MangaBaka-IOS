import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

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
  });

  final int index;
  final int length;
  final ValueChanged<int> onChanged;
  final Widget child;
  final bool enabled;

  @override
  State<SiblingTabSwipe> createState() => _SiblingTabSwipeState();
}

class _SiblingTabSwipeState extends State<SiblingTabSwipe> {
  double _distance = 0;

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
                    ..onStart = (_) {
                      _distance = 0;
                    }
                    ..onUpdate = (details) {
                      _distance += details.primaryDelta ?? 0;
                    }
                    ..onEnd = (details) {
                      if (_distance.abs() < 60 &&
                          (_distance.abs() < 20 ||
                              (details.primaryVelocity ?? 0).abs() < 600)) {
                        return;
                      }
                      final next =
                          widget.index + ((_distance < 0) != rtl ? 1 : -1);
                      if (next >= 0 && next < widget.length) {
                        widget.onChanged(next);
                      }
                    };
                },
              ),
      },
      child: widget.child,
    );
  }
}

class _ContentTabDrag extends HorizontalDragGestureRecognizer {
  _ContentTabDrag({super.debugOwner})
    : super(
        supportedDevices: {PointerDeviceKind.touch, PointerDeviceKind.stylus},
      );

  double width = 0;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      event.position.dx >= 32 &&
      event.position.dx <= width - 32 &&
      super.isPointerAllowed(event);
}
