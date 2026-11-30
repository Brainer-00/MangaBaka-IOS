import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

class ScrollToTopAction extends StatelessWidget {
  const ScrollToTopAction({super.key, required this.onPressed});

  static const targetSize = 48.0;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: targetSize,
      child: IconButton(
        tooltip: LocalizationService().translate('scroll_to_top'),
        style: IconButton.styleFrom(
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          padding: EdgeInsets.zero,
          minimumSize: const Size.square(targetSize),
        ),
        onPressed: onPressed,
        icon: Icon(
          Icons.arrow_upward_rounded,
          size: 28,
          color: context.colors.text,
        ),
      ),
    );
  }
}

/// Wraps the viewport with the app's bottom-center action. Pass an explicit
/// controller when the viewport can swap between retained scroll positions.
class ScrollToTopViewport extends StatefulWidget {
  const ScrollToTopViewport({
    super.key,
    required this.child,
    this.controller,
    this.enabled = true,
    this.bottom = 12,
    this.minimumWidth = ScrollToTopAction.targetSize,
  });

  static const threshold = 48.0;
  static const clearance = 64.0;
  final Widget child;
  final ScrollController? controller;
  final bool enabled;
  final double bottom;
  final double minimumWidth;

  @override
  State<ScrollToTopViewport> createState() => _ScrollToTopViewportState();
}

class _ScrollToTopViewportState extends State<ScrollToTopViewport> {
  ScrollPosition? _position;
  bool _visible = false;
  bool _scheduled = false;

  ScrollPosition? get _currentPosition {
    final controller = widget.controller;
    if (controller == null) return _position;
    return controller.positions.length == 1 ? controller.position : null;
  }

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_scheduleUpdate);
    _scheduleUpdate();
  }

  @override
  void didUpdateWidget(ScrollToTopViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.child.key != widget.child.key) {
      oldWidget.controller?.removeListener(_scheduleUpdate);
      widget.controller?.addListener(_scheduleUpdate);
      _position = null;
      _visible = false;
      _scheduleUpdate();
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_scheduleUpdate);
    super.dispose();
  }

  void _scheduleUpdate() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final position = _currentPosition;
      final visible =
          position != null &&
          position.hasContentDimensions &&
          position.pixels - position.minScrollExtent >
              ScrollToTopViewport.threshold;
      if (visible != _visible) setState(() => _visible = visible);
    });
  }

  bool _observe(ScrollNotification notification) {
    if (notification.depth == 0 &&
        notification.metrics.axis == Axis.vertical &&
        notification.context?.mounted == true) {
      _observePosition(notification.context!);
    }
    return false;
  }

  void _observePosition(BuildContext context) {
    if (widget.controller == null) {
      _position = Scrollable.maybeOf(context)?.position;
    }
    _scheduleUpdate();
  }

  void _goToTop() {
    final position = _currentPosition;
    if (position == null) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(position.minScrollExtent);
    } else {
      unawaited(
        position.animateTo(
          position.minScrollExtent,
          duration: const Duration(milliseconds: 270),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      left: false,
      right: false,
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.passthrough,
          alignment: Alignment.bottomCenter,
          children: [
            NotificationListener<ScrollMetricsNotification>(
              onNotification: (notification) {
                if (notification.depth == 0 &&
                    notification.metrics.axis == Axis.vertical &&
                    notification.context.mounted) {
                  _observePosition(notification.context);
                }
                return false;
              },
              child: NotificationListener<ScrollNotification>(
                onNotification: _observe,
                child: widget.child,
              ),
            ),
            if (_visible &&
                widget.enabled &&
                MediaQuery.viewInsetsOf(context).bottom == 0 &&
                View.of(context).viewInsets.bottom == 0 &&
                constraints.maxWidth >= widget.minimumWidth)
              Positioned(
                bottom: widget.bottom,
                child: ScrollToTopAction(onPressed: _goToTop),
              ),
          ],
        ),
      ),
    );
  }
}
