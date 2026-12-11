import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/core/widgets/app_snack_bar.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';

class SeriesQuickActionButton extends StatefulWidget {
  final Series series;
  final LibraryEntry? entry;
  final ValueChanged<num?>? onOptimisticProgressChanged;
  final bool Function()? isTrackingSessionCurrent;

  const SeriesQuickActionButton({
    super.key,
    required this.series,
    this.entry,
    this.onOptimisticProgressChanged,
    this.isTrackingSessionCurrent,
  });

  @override
  State<SeriesQuickActionButton> createState() =>
      _SeriesQuickActionButtonState();
}

class _SeriesQuickActionButtonState extends State<SeriesQuickActionButton> {
  num? _optimisticProgress;
  bool _writing = false;

  num? get _total =>
      LibraryEntryDraft.completionChapter(widget.series.totalChapters);
  num get _limit => _total ?? 10000;

  bool get _canWrite =>
      !_writing &&
      widget.isTrackingSessionCurrent?.call() != false &&
      getIt.isRegistered<ProfileAuthService>() &&
      getIt<ProfileAuthService>().canWriteLibrary;

  @override
  void didUpdateWidget(covariant SeriesQuickActionButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry?.progressChapter != widget.entry?.progressChapter) {
      _optimisticProgress = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Only show for series already in the library
    if (widget.entry == null) return const SizedBox.shrink();

    final totalChapters = _total;
    final currentProgress =
        _optimisticProgress ?? widget.entry?.progressChapter ?? 0;
    final colors = context.colors;
    final incrementEnabled = _canWrite && currentProgress < _limit;

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          '$currentProgress${totalChapters != null ? ' / $totalChapters' : ''}',
          style: AppTypography.sans(
            color: colors.accentForeground,
            fontWeight: FontWeight.bold,
            fontSize: 13,
          ),
        ),
        const SizedBox(width: 10),
        WidgetUtils.tooltip(
          message: LocalizationService().translate('update_progress'),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: incrementEnabled
                  ? () => _handlePress(widget.entry!)
                  : null,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                height: 38,
                width: 48,
                decoration: BoxDecoration(
                  color: incrementEnabled
                      ? colors.accent
                      : colors.surfaceRaised,
                  shape: BoxShape.rectangle,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Center(
                  child: Text(
                    '+1',
                    style: AppTypography.sans(
                      color: incrementEnabled
                          ? colors.onAccent
                          : colors.textMuted,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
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

  Future<void> _handlePress(LibraryEntry entry) async {
    if (!_canWrite) return;
    final libraryService = getIt<LibraryService>();

    final currentProgress = _optimisticProgress ?? entry.progressChapter ?? 0;
    if (currentProgress >= _limit) return;
    final newProgress = (currentProgress + 1).clamp(0, _limit);

    setState(() {
      _optimisticProgress = newProgress;
      _writing = true;
    });
    widget.onOptimisticProgressChanged?.call(newProgress);

    try {
      await libraryService.updateLibraryEntryProgress(
        widget.series.id,
        progressChapter: newProgress,
      );
    } catch (e) {
      if (mounted && widget.isTrackingSessionCurrent?.call() != false) {
        setState(() {
          _optimisticProgress = null;
        });
        widget.onOptimisticProgressChanged?.call(null);
        AppSnackBar.show(
          context,
          LocalizationService().translate('an_error_occurred'),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }
}
