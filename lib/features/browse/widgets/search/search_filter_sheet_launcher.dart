import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/models/sort_options.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/search_filter_bottom_sheet.dart';

/// Presents [SearchFilterBottomSheet] the way the current layout calls for.
///
/// Portrait raises it as a bottom sheet. Landscape shows the same content in a
/// centred dialog instead: a sheet on a short, wide window ends up a letterbox
/// strip with almost no room for the filters themselves.
class SearchFilterSheetLauncher {
  SearchFilterSheetLauncher._();

  /// Widest the landscape dialog grows. Past this the filter rows stretch into
  /// unreadably long lines.
  static const double _maxDialogWidth = 600;

  static void show(
    BuildContext context, {
    required SearchFilters initialFilters,
    required ValueChanged<SearchFilters> onApply,
    bool showLibrarySorts = false,
    SearchFilterContext filterContext = SearchFilterContext.browse,
    bool categoriesOnly = false,
    ({List<Map<String, dynamic>> genres, List<Map<String, dynamic>> tags})?
    localCategories,
    ({Listenable changes, bool Function() isCurrent})? scope,
    ({bool selected, bool available, ValueChanged<bool> onApply})? exclusion,
  }) {
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    Widget sheet({bool dialog = false}) {
      final content = SearchFilterBottomSheet(
        isDialog: dialog,
        initialFilters: initialFilters,
        onApply: onApply,
        showLibrarySorts: showLibrarySorts,
        filterContext: filterContext,
        categoriesOnly: categoriesOnly,
        localCategories: localCategories,
        scope: scope,
        exclusion: exclusion,
      );
      if (scope == null) return content;
      return ListenableBuilder(
        listenable: scope.changes,
        child: content,
        builder: (_, child) =>
            scope.isCurrent() ? child! : const SizedBox.shrink(),
      );
    }

    if (isLandscape) {
      showDialog(
        context: context,
        animationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 20,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxDialogWidth),
            child: sheet(dialog: true),
          ),
        ),
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: reduceMotion
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: AppMotion.slow,
              reverseDuration: AppMotion.base,
            ),
      backgroundColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppConstants.largeRadius),
        ),
      ),
      builder: (_) => sheet(),
    );
  }
}
