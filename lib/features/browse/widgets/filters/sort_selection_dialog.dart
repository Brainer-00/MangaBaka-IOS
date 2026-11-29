import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';

class SortSelectionDialog {
  static void show({
    required BuildContext context,
    required LocalizationService l10n,
    required Map<String, String> sortOptions,
    required SearchFilters currentFilters,
    required ValueChanged<String?> onSortSelected,
  }) {
    showModalBottomSheet(
      showDragHandle: true,
      context: context,
      isScrollControlled: true,
      builder: (BuildContext dialogContext) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(dialogContext).size.height * 0.7,
          ),
          decoration: BoxDecoration(
            color: dialogContext.colors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  l10n.translate('sort_by').toUpperCase(),
                  style: AppTypography.display(
                    color: dialogContext.colors.text,
                    fontSize: 18,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SelectionTile(
                        label: sortOptions[''] ?? l10n.translate('default'),
                        isSelected: currentFilters.sortBy == null,
                        onTap: () {
                          onSortSelected(null);
                          Navigator.pop(dialogContext);
                        },
                        isLast: false,
                      ),
                      ...sortOptions.entries.where((e) => e.key.isNotEmpty).map(
                        (e) {
                          final isSelected = currentFilters.sortBy == e.key;
                          final isEntryLast =
                              e.key == sortOptions.entries.last.key;
                          return _SelectionTile(
                            label: e.value,
                            isSelected: isSelected,
                            onTap: () {
                              onSortSelected(e.key);
                              Navigator.pop(dialogContext);
                            },
                            isLast: isEntryLast,
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
              const SafeArea(child: SizedBox(height: 24)),
            ],
          ),
        );
      },
    );
  }
}

class _SelectionTile extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final bool isLast;

  const _SelectionTile({
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 56,
        decoration: BoxDecoration(
          border: isLast
              ? null
              : Border(
                  bottom: BorderSide(color: context.colors.border, width: 1),
                ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: AppTypography.sans(
                  color: isSelected
                      ? context.colors.text
                      : context.colors.textMuted,
                  fontSize: 16,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              isSelected ? Icons.check_circle : Icons.circle_outlined,
              color: isSelected
                  ? context.colors.accentOn(
                      context.colors.surface,
                      minimum: 3.0,
                    )
                  : context.colors.textMuted,
              size: 24,
            ),
          ],
        ),
      ),
    );
  }
}
