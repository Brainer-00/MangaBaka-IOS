import 'package:flutter/material.dart';
import 'package:mangabaka_app/features/library/import/library_transfer_screen.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/features/profile/screens/settings_screen.dart';

class LibraryAppBar extends StatelessWidget implements PreferredSizeWidget {
  final bool isLandscape;
  final bool showLibraryActions;
  final PreferredSizeWidget bottom;

  const LibraryAppBar({
    super.key,
    required this.isLandscape,
    required this.showLibraryActions,
    required this.bottom,
  });

  @override
  Size get preferredSize =>
      Size.fromHeight(kToolbarHeight + bottom.preferredSize.height);

  @override
  Widget build(BuildContext context) {
    final l10n = LocalizationService();
    final settings = SettingsManager();
    final style = settings.resolvedLibraryListStyle;

    return AppBar(
      centerTitle: true,
      title: Text(
        l10n.translate('library').toUpperCase(),
        style: AppTypography.display(color: context.colors.text, fontSize: 20),
      ),
      actions: [
        // Landscape has the width for a layout toggle; in portrait the same
        // control lives in settings rather than crowding the bar.
        if (showLibraryActions && isLandscape) ...[
          WidgetUtils.tooltip(
            message: l10n.translate('toggle_layout'),
            child: IconButton(
              icon: Icon(style.icon, color: context.colors.text),
              onPressed: () => _cycleStyle(settings, style),
            ),
          ),
          const SizedBox(width: 8),
        ],
        if (showLibraryActions)
          WidgetUtils.tooltip(
            message: l10n.translate('library_transfer'),
            child: IconButton(
              icon: const Icon(Icons.import_export_rounded),
              onPressed: () => LibraryTransferScreen.open(context),
            ),
          ),
        IconButton(
          icon: const Icon(Icons.settings_outlined),
          onPressed: () => SettingsScreen.show(context),
        ),
        const SizedBox(width: 4),
      ],
      bottom: bottom,
    );
  }

  /// Advances to the next list style, writing to whichever setting the library
  /// is currently reading from.
  void _cycleStyle(SettingsManager settings, AppListStyle current) {
    final next = current.next;
    if (settings.separateListStyles) {
      settings.setLibraryListStyle(next);
    } else {
      settings.setListStyle(next);
    }
  }
}
