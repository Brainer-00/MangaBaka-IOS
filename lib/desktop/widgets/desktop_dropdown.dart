import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

class DesktopDropdownItem<T> {
  final T value;
  final String label;
  final IconData? icon;
  final Color? iconColor;
  final Widget? leading;
  final Widget? trailing;

  const DesktopDropdownItem({
    required this.value,
    required this.label,
    this.icon,
    this.iconColor,
    this.leading,
    this.trailing,
  });
}

/// A desktop dropdown styled around the app's pill-button design system.
/// The button itself is a clean pill button (with hover, icon, display text, and chevron).
/// When clicked, a dropdown menu matching the app styling opens below it.
class DesktopDropdown<T> extends StatefulWidget {
  /// Optional label prefix. When omitted or empty, only [valueLabel] is shown.
  final String? label;
  final String valueLabel;
  final IconData? icon;
  final Widget? leading;
  final List<DesktopDropdownItem<T>> items;
  final T? selected;
  final ValueChanged<T> onSelected;

  /// Custom background color for the button. Defaults to the raised surface.
  final Color? backgroundColor;

  /// Custom text & icon color for the button. Defaults to theme text.
  final Color? foregroundColor;

  /// Custom background color for the dropdown menu. Defaults to theme surface.
  final Color? menuBackgroundColor;

  /// Optional border for the button itself. Defaults to null.
  final BoxBorder? border;

  /// Exact width for the dropdown button.
  final double? width;

  /// Minimum width for the dropdown menu. Defaults to 160.
  final double minWidth;

  final EdgeInsetsGeometry padding;
  final double radius;

  const DesktopDropdown({
    super.key,
    this.label,
    required this.valueLabel,
    this.icon,
    this.leading,
    required this.items,
    required this.selected,
    required this.onSelected,
    this.backgroundColor,
    this.menuBackgroundColor,
    this.foregroundColor,
    this.border,
    this.width,
    this.minWidth = 160,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    this.radius = AppConstants.pillRadius,
  });

  @override
  State<DesktopDropdown<T>> createState() => _DesktopDropdownState<T>();
}

class _DesktopDropdownState<T> extends State<DesktopDropdown<T>>
    with SingleTickerProviderStateMixin {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _overlayEntry;
  bool _isOpen = false;
  bool _isHovered = false;
  late final _menuAnimation = AnimationController(vsync: this);
  late final _menuEase = _menuAnimation.drive(
    CurveTween(curve: AppMotion.enter),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refreshOverlay();
  }

  @override
  void didUpdateWidget(covariant DesktopDropdown<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _refreshOverlay();
  }

  void _refreshOverlay() {
    if (!_isOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isOpen) _overlayEntry?.markNeedsBuild();
    });
  }

  @override
  void dispose() {
    _closeMenu(notify: false);
    _menuAnimation.dispose();
    super.dispose();
  }

  void _toggleMenu() {
    if (_isOpen) {
      _closeMenu();
    } else {
      _openMenu();
    }
  }

  void _openMenu() {
    if (_isOpen) return;
    _menuAnimation.duration = AppMotion.durationOf(
      context,
      const Duration(milliseconds: 200),
    );
    _menuAnimation.reverseDuration = AppMotion.durationOf(
      context,
      AppMotion.fast,
    );
    if (_overlayEntry != null) {
      setState(() => _isOpen = true);
      _overlayEntry?.markNeedsBuild();
      _menuAnimation.forward();
      return;
    }

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final targetSize = renderBox.size;
    final targetRect = renderBox.localToGlobal(Offset.zero) & targetSize;
    final screenSize = MediaQuery.sizeOf(context);

    // Determine whether to open downward or flip upward if space is tight
    final spaceBelow = screenSize.height - targetRect.bottom;
    final spaceAbove = targetRect.top;
    final openUpward = spaceBelow < 220 && spaceAbove > spaceBelow;

    setState(() => _isOpen = true);

    _overlayEntry = OverlayEntry(
      builder: (ctx) => IgnorePointer(
        ignoring: !_isOpen,
        child: _DesktopDropdownOverlay<T>(
          animation: _menuEase,
          layerLink: _layerLink,
          targetSize: targetSize,
          targetRect: targetRect,
          openUpward: openUpward,
          items: widget.items,
          selected: widget.selected,
          backgroundColor: widget.menuBackgroundColor ?? context.colors.surface,
          colors: context.colors,
          minWidth: widget.minWidth,
          onSelected: (val) {
            _closeMenu();
            widget.onSelected(val);
          },
          onDismiss: _closeMenu,
        ),
      ),
    );

    overlay.insert(_overlayEntry!);
    _menuAnimation.forward();
  }

  void _removeMenu() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  void _closeMenu({bool notify = true}) {
    if (!notify) {
      _removeMenu();
      return;
    }
    if (!_isOpen) return;
    setState(() => _isOpen = false);
    _overlayEntry?.markNeedsBuild();
    _menuAnimation.reverse().whenCompleteOrCancel(() {
      if (mounted && !_isOpen) _removeMenu();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bg = widget.backgroundColor ?? colors.surfaceRaised;
    final hoverBg = widget.backgroundColor != null
        ? bg
        : Color.lerp(bg, colors.border, 0.45) ?? colors.border;
    final effectiveBg = _isOpen
        ? (widget.backgroundColor != null ? bg : colors.border)
        : (_isHovered ? hoverBg : bg);
    final fg = MbPalette.ensureContrast(
      widget.foregroundColor ?? colors.text,
      effectiveBg,
      minimum: 4.5,
    );

    final displayText = (widget.label != null && widget.label!.isNotEmpty)
        ? '${widget.label} · ${widget.valueLabel}'
        : widget.valueLabel;

    Widget content = CompositedTransformTarget(
      link: _layerLink,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: GestureDetector(
          onTap: _toggleMenu,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.emphasized,
            padding: widget.padding,
            decoration: BoxDecoration(
              color: effectiveBg,
              borderRadius: BorderRadius.circular(widget.radius),
              border: widget.border,
            ),
            child: Row(
              mainAxisSize: widget.width != null
                  ? MainAxisSize.max
                  : MainAxisSize.min,
              children: [
                if (widget.leading != null) ...[
                  widget.leading!,
                  const SizedBox(width: 8),
                ] else if (widget.icon != null) ...[
                  Icon(widget.icon, size: 17, color: fg),
                  const SizedBox(width: 8),
                ],
                if (widget.width != null)
                  Expanded(
                    child: Text(
                      displayText.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.display(color: fg, fontSize: 12.5),
                    ),
                  )
                else
                  Text(
                    displayText.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.display(color: fg, fontSize: 12.5),
                  ),
                const SizedBox(width: 8),
                AnimatedRotation(
                  turns: _isOpen ? 0.5 : 0.0,
                  duration: AppMotion.fast,
                  curve: AppMotion.emphasized,
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (widget.width != null) {
      return SizedBox(width: widget.width, child: content);
    }

    return content;
  }
}

class _DesktopDropdownOverlay<T> extends StatelessWidget {
  final Animation<double> animation;
  final LayerLink layerLink;
  final Size targetSize;
  final Rect targetRect;
  final bool openUpward;
  final List<DesktopDropdownItem<T>> items;
  final T? selected;
  final Color backgroundColor;
  final MbPalette colors;
  final double minWidth;
  final ValueChanged<T> onSelected;
  final VoidCallback onDismiss;

  const _DesktopDropdownOverlay({
    required this.animation,
    required this.layerLink,
    required this.targetSize,
    required this.targetRect,
    required this.openUpward,
    required this.items,
    required this.selected,
    required this.backgroundColor,
    required this.colors,
    required this.minWidth,
    required this.onSelected,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final menuRadius = BorderRadius.circular(14);
    final menuWidth = math.max(targetSize.width, minWidth);

    return Stack(
      children: [
        // Transparent barrier to capture clicks outside and close
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: onDismiss,
          ),
        ),
        // Dropdown menu positioned just below/above the button with matching styling
        Positioned(
          left: targetRect.left,
          top: openUpward ? null : targetRect.bottom + 4,
          bottom: openUpward
              ? (MediaQuery.sizeOf(context).height - targetRect.top + 4)
              : null,
          child: Material(
            color: Colors.transparent,
            child: FadeTransition(
              opacity: animation,
              child: SizeTransition(
                sizeFactor: animation,
                alignment: openUpward
                    ? Alignment.bottomCenter
                    : Alignment.topCenter,
                child: Container(
                  key: const Key('desktop_dropdown_menu'),
                  width: menuWidth,
                  constraints: const BoxConstraints(maxHeight: 320),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: backgroundColor,
                    borderRadius: menuRadius,
                    border: Border.all(color: colors.border, width: 1),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.5),
                        blurRadius: 18,
                        offset: Offset(0, openUpward ? -8 : 8),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (int i = 0; i < items.length; i++)
                            _DropdownRow<T>(
                              item: items[i],
                              isSelected: items[i].value == selected,
                              colors: colors,
                              menuBackground: backgroundColor,
                              onTap: () => onSelected(items[i].value),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DropdownRow<T> extends StatefulWidget {
  final DesktopDropdownItem<T> item;
  final bool isSelected;
  final VoidCallback onTap;
  final MbPalette colors;
  final Color menuBackground;

  const _DropdownRow({
    required this.item,
    required this.isSelected,
    required this.onTap,
    required this.colors,
    required this.menuBackground,
  });

  @override
  State<_DropdownRow<T>> createState() => _DropdownRowState<T>();
}

class _DropdownRowState<T> extends State<_DropdownRow<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isSelected = widget.isSelected;
    final item = widget.item;
    final colors = widget.colors;
    final activeColor = item.iconColor ?? colors.accent;
    final rowColor = isSelected
        ? Color.alphaBlend(
            activeColor.withValues(alpha: 0.14),
            widget.menuBackground,
          )
        : (_hovered ? colors.surfaceRaised : widget.menuBackground);
    final activeForeground = MbPalette.ensureContrast(
      activeColor,
      rowColor,
      minimum: 4.5,
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: isSelected
                ? activeColor.withValues(alpha: 0.14)
                : (_hovered ? colors.surfaceRaised : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              if (item.leading != null) ...[
                item.leading!,
                const SizedBox(width: 10),
              ] else if (item.icon != null) ...[
                Icon(
                  item.icon,
                  size: 17,
                  color: isSelected
                      ? activeForeground
                      : MbPalette.ensureContrast(
                          item.iconColor ?? colors.textMuted,
                          rowColor,
                          minimum: 3.0,
                        ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.sans(
                    color: isSelected
                        ? activeForeground
                        : MbPalette.ensureContrast(
                            colors.text,
                            rowColor,
                            minimum: 4.5,
                          ),
                    fontSize: 13.5,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              if (item.trailing != null) ...[
                const SizedBox(width: 8),
                item.trailing!,
              ] else if (isSelected) ...[
                const SizedBox(width: 8),
                Icon(Icons.check_rounded, size: 16, color: activeForeground),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
