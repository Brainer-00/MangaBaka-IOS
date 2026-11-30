import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

/// Visibility and focus for an inline field paired with the floating action.
/// The only query value is the text field's controller.
class FloatingSearchController extends ChangeNotifier {
  final query = TextEditingController();
  final focus = FocusNode();
  bool _visible = false;
  bool get visible => _visible;

  bool toggle() {
    if (_visible) return close();
    _visible = true;
    notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_visible && focus.context != null) focus.requestFocus();
    });
    return false;
  }

  bool close() {
    final hadQuery = query.text.trim().isNotEmpty;
    query.clear();
    focus.unfocus();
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
    query.dispose();
    focus.dispose();
    super.dispose();
  }
}

/// Place within the results viewport after applying its safe-area insets.
class FloatingSearchAction extends StatelessWidget {
  const FloatingSearchAction({
    super.key,
    required this.active,
    required this.onPressed,
    this.diameter = 54,
  });

  static const double margin = 12;
  final double diameter;

  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = LocalizationService().translate(
      active ? 'floating_search_clear' : 'floating_search_focus',
    );
    return TextFieldTapRegion(
      child: Tooltip(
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
                      : const Duration(milliseconds: 180),
                  child: Icon(
                    active ? Icons.close_rounded : Icons.search_rounded,
                    key: ValueKey(active),
                    size: diameter / 2,
                    color: colors.accentOn(colors.surfaceRaised, minimum: 3),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
