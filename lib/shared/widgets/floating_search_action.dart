import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

/// Visibility and focus for an inline field paired with the floating action.
/// The only query value is the text field's controller.
class FloatingSearchController extends ChangeNotifier {
  FloatingSearchController({
    TextEditingController? query,
    this.ownsQuery = true,
  }) : query = query ?? TextEditingController();

  final TextEditingController query;
  final bool ownsQuery;
  final focus = FocusNode();
  bool _visible = false;
  int _focusRequest = 0;
  bool get visible => _visible;

  bool toggle() {
    if (_visible) return close();
    open();
    return false;
  }

  bool get _canFocus {
    final context = focus.context;
    return _visible &&
        context != null &&
        context.mounted &&
        focus.canRequestFocus &&
        ModalRoute.of(context)?.isCurrent != false;
  }

  void open() {
    final request = ++_focusRequest;
    if (_visible && _canFocus) {
      focus.requestFocus();
      return;
    }
    if (!_visible) {
      _visible = true;
      notifyListeners();
    }
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (request == _focusRequest && _canFocus) focus.requestFocus();
    });
    binding.ensureVisualUpdate();
  }

  bool close() {
    final hadQuery = query.text.trim().isNotEmpty;
    query.clear();
    focus.unfocus();
    _focusRequest++;
    if (_visible) {
      _visible = false;
      notifyListeners();
    }
    return hadQuery;
  }

  bool handleResultsScroll(ScrollNotification notification) {
    if (!_visible ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical ||
        notification is! UserScrollNotification ||
        notification.direction == ScrollDirection.idle) {
      return false;
    }
    if (query.text.trim().isEmpty) {
      close();
    } else {
      focus.unfocus();
    }
    return false;
  }

  @override
  void dispose() {
    _visible = false;
    if (ownsQuery) query.dispose();
    focus.dispose();
    super.dispose();
  }
}

/// Pairs an inline field with the single search action in its results viewport.
/// Existing scroll-to-top and refresh controls stay inside [child].
class FloatingSearchViewport extends StatelessWidget {
  const FloatingSearchViewport({
    super.key,
    required this.controller,
    required this.child,
    this.label,
    this.field,
    this.controls,
    this.clearance = 0,
    this.enabled = true,
    this.onChanged,
    this.onClose,
  }) : assert(label != null || field != null);

  final FloatingSearchController controller;
  final Widget child;
  final String? label;
  final Widget? field;
  final Widget? controls;
  final double clearance;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    child: child,
    builder: (context, results) {
      final visible = enabled && controller.visible;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(end: visible ? 1.0 : 0.0),
            duration: AppMotion.durationOf(context, AppMotion.base),
            curve: AppMotion.emphasized,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child:
                  field ??
                  TextField(
                    controller: controller.query,
                    focusNode: controller.focus,
                    textInputAction: TextInputAction.search,
                    onChanged: onChanged,
                    onSubmitted: (_) => controller.focus.unfocus(),
                    decoration: InputDecoration(
                      hintText: label,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      filled: true,
                      fillColor: context.colors.surfaceRaised,
                      isDense: true,
                    ),
                  ),
            ),
            builder: (context, fraction, field) => Offstage(
              offstage: !visible && fraction == 0,
              child: ExcludeFocus(
                excluding: !visible,
                child: ExcludeSemantics(
                  excluding: !visible || fraction < 1,
                  child: IgnorePointer(
                    ignoring: !visible,
                    child: ClipRect(
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: fraction,
                        child: field,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          ?controls,
          if (clearance > 0) SizedBox(height: clearance),
          Expanded(
            child: Stack(
              clipBehavior: Clip.hardEdge,
              fit: StackFit.expand,
              children: [
                NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (visible) {
                      controller.handleResultsScroll(notification);
                    }
                    return false;
                  },
                  child: results!,
                ),
                if (enabled)
                  Positioned.fill(
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.all(
                          FloatingSearchAction.margin,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.bottomEnd,
                          child: FloatingSearchAction(
                            active: visible,
                            onPressed: () {
                              if (visible) {
                                controller.close();
                                onClose?.call();
                              } else {
                                controller.open();
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// Place within the results viewport after applying its safe-area insets.
class FloatingSearchAction extends StatelessWidget {
  const FloatingSearchAction({
    super.key,
    required this.active,
    required this.onPressed,
    this.diameter = defaultDiameter,
  });

  static const double defaultDiameter = 54;
  static const double margin = 12;
  static const double clearance = defaultDiameter + margin * 2;
  final double diameter;

  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = LocalizationService().translate(
      active ? 'floating_search_clear' : 'floating_search_focus',
    );
    return TextFieldTapRegion(
      child: FloatingViewportAction(
        label: label,
        icon: active ? Icons.close_rounded : Icons.search_rounded,
        onPressed: onPressed,
        diameter: diameter,
      ),
    );
  }
}

/// The floating action treatment used in the lower end of a results viewport.
class FloatingViewportAction extends StatelessWidget {
  const FloatingViewportAction({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    required this.diameter,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: label,
      child: Material(
        color: colors.surfaceRaised,
        elevation: 3,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox.square(
            dimension: diameter,
            child: Center(
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : AppMotion.fast,
                child: Icon(
                  icon,
                  key: ValueKey(icon),
                  size: diameter / 2,
                  color: colors.accentOn(colors.surfaceRaised, minimum: 3),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
