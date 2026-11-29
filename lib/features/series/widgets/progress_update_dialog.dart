import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/widgets/guarded_draggable_sheet.dart';
import 'package:flutter/services.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/app_snack_bar.dart';

class ProgressUpdateDialog extends StatefulWidget {
  final bool mobileSheet;
  final num initialValue;
  final String title;
  final String maxValue;
  final Future<void> Function(num) onUpdate;

  const ProgressUpdateDialog({
    super.key,
    required this.initialValue,
    required this.title,
    required this.maxValue,
    required this.onUpdate,
    this.mobileSheet = false,
  });

  @override
  State<ProgressUpdateDialog> createState() => _ProgressUpdateDialogState();
}

class _ProgressUpdateDialogState extends State<ProgressUpdateDialog>
    with EditorDismissal<ProgressUpdateDialog> {
  @override
  bool get exitLocked => _isSubmitting;

  @override
  bool get hasPendingEdits =>
      _controller.text != widget.initialValue.toString();
  num? _currentValue;
  late TextEditingController _controller;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _currentValue = widget.initialValue;
    _controller = TextEditingController(text: _currentValue.toString());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _updateValue(num newValue) {
    if (newValue < 0 || _isSubmitting) return;
    setState(() {
      _currentValue = newValue;
      _controller.text = newValue.toString();
    });
  }

  Future<void> _save() async {
    final value = _currentValue;
    if (_isSubmitting || value == null) return;
    FocusScope.of(context).unfocus();
    setState(() => _isSubmitting = true);
    try {
      await widget.onUpdate(value);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      AppSnackBar.show(
        context,
        LocalizationService().translate('failed_to_update'),
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = LocalizationService();
    final colors = context.colors;

    Widget content([ScrollController? scroll]) => Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppConstants.largeRadius),
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        24,
        12,
        24,
        24 + MediaQuery.of(context).padding.bottom,
      ),
      child: SingleChildScrollView(
        controller: scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!widget.mobileSheet)
              Center(
                child: Container(
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            SizedBox(height: widget.mobileSheet ? 4 : 24),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: colors.accent.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.menu_book_rounded,
                    color: colors.accentOn(
                      Color.alphaBlend(
                        colors.accent.withValues(alpha: 0.1),
                        colors.surface,
                      ),
                    ),
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title.toUpperCase(),
                        style: AppTypography.display(
                          color: colors.text,
                          fontSize: 18,
                        ),
                      ),
                      if (widget.maxValue != 'null' &&
                          widget.maxValue.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          '${l10n.translate('total')}: ${widget.maxValue}',
                          style: AppTypography.sans(
                            color: colors.textMuted,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            TextFieldTapRegion(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colors.background,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: colors.border, width: 1.5),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _IconButton(
                      icon: Icons.remove,
                      onPressed: () => _updateValue((_currentValue ?? 0) - 1),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        enabled: !_isSubmitting,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onTapOutside: (_) => FocusScope.of(context).unfocus(),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                          TextInputFormatter.withFunction((oldValue, newValue) {
                            return RegExp(
                                  r'^\d*(?:[.,]\d*)?$',
                                ).hasMatch(newValue.text)
                                ? newValue
                                : oldValue;
                          }),
                        ],
                        textAlign: TextAlign.center,
                        style: AppTypography.display(
                          color: colors.text,
                          fontSize: 22,
                        ),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        onChanged: (value) {
                          final parsed = num.tryParse(
                            value.replaceAll(',', '.'),
                          );
                          setState(() => _currentValue = parsed);
                        },
                      ),
                    ),
                    _IconButton(
                      icon: Icons.add,
                      onPressed: () => _updateValue((_currentValue ?? 0) + 1),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 12,
              overflowSpacing: 8,
              children: [
                TextButton(
                  onPressed: _isSubmitting ? null : requestEditorDismissal,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                  ),
                  child: Text(
                    l10n.translate('cancel'),
                    style: AppTypography.sans(
                      color: colors.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FilledButton(
                  onPressed: _isSubmitting || _currentValue == null
                      ? null
                      : _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.accent,
                    foregroundColor: colors.onAccent,
                    disabledBackgroundColor: _isSubmitting
                        ? colors.accent
                        : colors.surfaceRaised,
                    disabledForegroundColor: _isSubmitting
                        ? colors.onAccent
                        : colors.textMuted,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        AppConstants.pillRadius,
                      ),
                    ),
                    elevation: 0,
                  ),
                  child: _isSubmitting
                      ? SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.onAccent,
                          ),
                        )
                      : Text(
                          l10n.translate('save'),
                          style: AppTypography.sans(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return guardEditorDismissal(
      widget.mobileSheet
          ? GuardedDraggableSheet.compact(
              canDrag: () => !exitLocked,
              onDismiss: requestEditorDismissal,
              builder: (_, scroll, handle) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ?handle,
                  Flexible(child: content(scroll)),
                ],
              ),
            )
          : content(),
    );
  }
}

class _IconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onPressed;

  const _IconButton({required this.icon, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.surfaceRaised,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12.0),
          child: Icon(icon, color: context.colors.text, size: 20),
        ),
      ),
    );
  }
}
