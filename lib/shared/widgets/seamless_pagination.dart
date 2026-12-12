import 'package:flutter/material.dart';

/// Requests one page near the end of a list. Layout can fill a short viewport
/// twice without user movement, even when eligible results are initially empty.
class SeamlessPagination extends StatefulWidget {
  const SeamlessPagination({
    super.key,
    required this.controller,
    required this.ready,
    required this.nextPage,
    required this.itemCount,
    required this.onNext,
    required this.child,
    this.generation,
  });

  final ScrollController controller;
  final bool ready;
  final int? nextPage;
  final int itemCount;
  final VoidCallback onNext;
  final Widget child;
  final int? generation;

  @override
  State<SeamlessPagination> createState() => _SeamlessPaginationState();
}

class _SeamlessPaginationState extends State<SeamlessPagination> {
  static const _shortPageBudget = 2;
  static const _filteredPageBudget = 2;
  int _layoutRequests = 0;
  int _filteredRequests = 0;
  int? _requestedPage;
  int? _requestedItemCount;
  bool _allowContinuation = false;
  bool _scheduled = false;
  bool _forwardScroll = false;
  bool _usedBottomGesture = false;
  double _previousOffset = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
    _schedule();
  }

  @override
  void didUpdateWidget(SeamlessPagination oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
      _previousOffset = widget.controller.hasClients
          ? widget.controller.offset
          : 0;
    }
    final newGeneration = widget.generation != oldWidget.generation;
    if (newGeneration) {
      _layoutRequests = 0;
      _filteredRequests = 0;
      _requestedPage = null;
      _requestedItemCount = null;
      _allowContinuation = false;
      _forwardScroll = false;
      _usedBottomGesture = false;
    }
    if (widget.ready &&
        (newGeneration ||
            !oldWidget.ready ||
            widget.nextPage != oldWidget.nextPage)) {
      _schedule();
    }
  }

  void _onScroll() {
    if (!widget.controller.hasClients) return;
    final position = widget.controller.position;
    final offset = position.pixels;
    final previous = _previousOffset;
    _previousOffset = offset;
    if (!position.hasContentDimensions ||
        previous < position.minScrollExtent ||
        previous > position.maxScrollExtent ||
        position.outOfRange) {
      return;
    }
    if (offset > previous && widget.ready) {
      _forwardScroll = true;
      _layoutRequests = 0;
      _filteredRequests = 0;
      _schedule();
    } else if (offset < previous) {
      _forwardScroll = false;
      _allowContinuation = false;
    }
  }

  void _schedule() {
    if (_scheduled || !widget.ready) return;
    _scheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _scheduled = false;
      final fromScroll = _forwardScroll;
      _forwardScroll = false;
      if (!mounted || !widget.ready || !widget.controller.hasClients) return;
      final position = widget.controller.position;
      final nextPage = widget.nextPage;
      if (!position.hasContentDimensions ||
          nextPage == null ||
          nextPage <= (_requestedPage ?? 0)) {
        return;
      }
      final threshold = (position.viewportDimension * 0.75).clamp(240, 700);
      if (fromScroll && position.extentAfter <= threshold) {
        _request(nextPage);
      } else if (position.maxScrollExtent <= 1 &&
          _layoutRequests < _shortPageBudget) {
        _layoutRequests++;
        _request(nextPage);
      } else if (position.maxScrollExtent > 1 &&
          position.extentAfter <= threshold &&
          _allowContinuation &&
          _requestedItemCount == widget.itemCount &&
          _filteredRequests < _filteredPageBudget) {
        _filteredRequests++;
        _request(nextPage);
      }
    });
    binding.ensureVisualUpdate();
  }

  void _request(int page) {
    _requestedPage = page;
    _requestedItemCount = widget.itemCount;
    _allowContinuation = true;
    widget.onNext();
  }

  bool _onNotification(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification) {
      _usedBottomGesture = false;
    }
    final forwardDrag = switch (notification) {
      OverscrollNotification(:final dragDetails, :final overscroll) =>
        dragDetails != null && overscroll > 0,
      ScrollUpdateNotification(:final dragDetails, :final scrollDelta) =>
        dragDetails != null && (scrollDelta ?? 0) > 0,
      _ => false,
    };
    if (forwardDrag &&
        !_usedBottomGesture &&
        widget.ready &&
        notification.metrics.extentAfter <= 1) {
      _usedBottomGesture = true;
      _layoutRequests = 0;
      _filteredRequests = 0;
      _forwardScroll = true;
      _schedule();
    }
    return false;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        if (notification.depth == 0 &&
            notification.metrics.axis == Axis.vertical) {
          _schedule();
        }
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: _onNotification,
        child: ScrollConfiguration(
          behavior: behavior.copyWith(
            physics: AlwaysScrollableScrollPhysics(
              parent: behavior.getScrollPhysics(context),
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
