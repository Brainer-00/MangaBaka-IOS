import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/widgets/progress_update_dialog.dart';

/// Constrains both the poster and any positioned progress badges in a Column.
class EntryCoverFrame extends StatelessWidget {
  const EntryCoverFrame({
    super.key,
    required this.width,
    required this.height,
    required this.children,
  });

  final double width;
  final double height;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: Stack(children: children),
  );
}

/// The badges laid over a grid cover: how far the reader has got, and how much
/// is left.
///
/// Renders nothing unless the series is in the library and at least one of the
/// two settings is on. The progress badge is tappable and opens the update
/// sheet; the remaining count is informational.
class EntryProgressOverlay extends StatelessWidget {
  final Series series;
  final LibraryEntry? entry;

  /// Width of the cell this sits on, which decides whether the two badges fit
  /// side by side.
  final double cardWidth;

  /// Progress to display instead of the entry's own — used while an optimistic
  /// update is in flight.
  final num? progressOverride;

  final SettingsManager settings;
  final LocalizationService l10n;

  /// Below this the two badges would collide, so they merge into one pill.
  static const double _combineBelowWidth = 145;

  const EntryProgressOverlay({
    super.key,
    required this.series,
    required this.entry,
    required this.cardWidth,
    required this.progressOverride,
    required this.settings,
    required this.l10n,
  });

  /// Solid dark pill with a subtle drop shadow. Const, so it is not
  /// reallocated on every rebuild of every cell in a grid.
  static const BoxDecoration _badge = BoxDecoration(
    color: Color(0xFF121214),
    borderRadius: BorderRadius.all(Radius.circular(20)),
    boxShadow: [
      BoxShadow(color: Color(0x4D000000), blurRadius: 4, offset: Offset(0, 2)),
    ],
  );

  static const EdgeInsets _badgePadding = EdgeInsets.symmetric(
    horizontal: 8,
    vertical: 4,
  );

  static final BorderRadius _badgeRadius = BorderRadius.circular(20);

  bool get _isChapter =>
      settings.libraryProgressType == LibraryProgressType.chapters;

  num get _total {
    final raw = _isChapter ? series.totalChapters : series.finalVolume;
    return num.tryParse(raw) ?? 0;
  }

  num get _progress {
    if (progressOverride != null) return progressOverride!;
    final value = _isChapter ? entry?.progressChapter : entry?.progressVolume;
    return value ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    if (entry == null) return const SizedBox.shrink();

    final total = _total;
    final remaining = total > 0 ? total - _progress : 0;

    final showProgress = settings.showLibraryProgress;
    // Nothing useful to say about what is left when the total is unknown, or
    // when there is none left.
    final showRemaining =
        settings.showRemainingProgress && total > 0 && remaining > 0;

    if (!showProgress && !showRemaining) return const SizedBox.shrink();

    final scaled = MediaQuery.textScalerOf(context).scale(11) > 11;
    if (scaled) {
      return PositionedDirectional(
        top: 8,
        start: 8,
        end: 8,
        child: Wrap(
          alignment: showRemaining
              ? WrapAlignment.spaceBetween
              : WrapAlignment.end,
          spacing: 4,
          runSpacing: 4,
          children: [
            if (showRemaining)
              Container(
                padding: _badgePadding,
                decoration: _badge,
                child: _remainingText(remaining),
              ),
            if (showProgress)
              _tappable(
                context,
                child: Container(
                  padding: _badgePadding,
                  decoration: _badge,
                  child: _progressText(total),
                ),
              ),
          ],
        ),
      );
    }
    if (showProgress && showRemaining && cardWidth < _combineBelowWidth) {
      return _combined(context, remaining: remaining, total: total);
    }
    return _separate(
      context,
      showProgress: showProgress,
      showRemaining: showRemaining,
      remaining: remaining,
      total: total,
    );
  }

  /// One pill spanning the cell, remaining and progress divided by a hairline.
  Widget _combined(
    BuildContext context, {
    required num remaining,
    required num total,
  }) {
    return Positioned(
      top: 8,
      left: 8,
      right: 8,
      child: _tappable(
        context,
        child: Container(
          padding: _badgePadding,
          decoration: _badge,
          // Scales down rather than overflowing on a very narrow cell.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                _remainingText(remaining),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Container(
                    width: 1,
                    height: 10,
                    color: Colors.white.withValues(alpha: 0.3),
                  ),
                ),
                _progressText(total),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Remaining on the left, progress on the right.
  Widget _separate(
    BuildContext context, {
    required bool showProgress,
    required bool showRemaining,
    required num remaining,
    required num total,
  }) {
    return Stack(
      children: [
        if (showRemaining)
          Positioned(
            top: 8,
            left: 8,
            child: Container(
              padding: _badgePadding,
              decoration: _badge,
              child: _remainingText(remaining),
            ),
          ),
        if (showProgress)
          Positioned(
            top: 8,
            right: 8,
            child: _tappable(
              context,
              child: Container(
                padding: _badgePadding,
                decoration: _badge,
                child: _progressText(total),
              ),
            ),
          ),
      ],
    );
  }

  Widget _tappable(BuildContext context, {required Widget child}) {
    final auth = getIt.isRegistered<ProfileAuthService>()
        ? getIt<ProfileAuthService>()
        : null;
    final binding = libraryCardBinding(auth);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: binding == null
            ? null
            : () => _openUpdateDialog(
                context,
                auth!,
                () => binding == libraryCardBinding(auth),
              ),
        borderRadius: _badgeRadius,
        child: child,
      ),
    );
  }

  static String _format(num value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toString();

  Widget _progressText(num total) {
    final prefix = _isChapter ? 'Ch. ' : 'Vol. ';
    return Text(
      '$prefix${_format(_progress)}${total > 0 ? '/${_format(total)}' : ''}',
      style: AppTypography.sans(
        // Completed and unknown use neutral ink on the always-dark pill.
        color: switch (entry!.state) {
          'completed' => Colors.white,
          final state when AppConstants.libraryStates.contains(state) =>
            AppConstants.getColorForState(state),
          _ => Colors.white,
        },
        fontWeight: FontWeight.bold,
        fontSize: 11,
      ),
    );
  }

  Widget _remainingText(num remaining) {
    return Text(
      _format(remaining),
      style: AppTypography.sans(
        color: AppConstants.semanticYellow,
        fontWeight: FontWeight.bold,
        fontSize: 11,
      ),
    );
  }

  void _openUpdateDialog(
    BuildContext context,
    ProfileAuthService auth,
    bool Function() current,
  ) {
    if (!current()) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      enableDrag: false,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (sheetContext) => ListenableBuilder(
        listenable: auth,
        builder: (sheetContext, _) => !current()
            ? const SizedBox.shrink()
            : Padding(
                // Lifts the sheet above the keyboard when the field is focused.
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
                ),
                child: ProgressUpdateDialog(
                  mobileSheet: true,
                  initialValue: _progress,
                  title: l10n.translate(
                    _isChapter ? 'update_chapters' : 'update_volumes',
                  ),
                  maxValue: _isChapter
                      ? series.totalChapters
                      : series.finalVolume,
                  onUpdate: (value) async {
                    if (!current()) return;
                    final library = getIt<LibraryService>();
                    if (_isChapter) {
                      await library.updateLibraryEntryProgress(
                        series.id,
                        progressChapter: value,
                      );
                    } else {
                      await library.updateLibraryEntryProgress(
                        series.id,
                        progressVolume: value,
                      );
                    }
                  },
                ),
              ),
      ),
    );
  }
}
