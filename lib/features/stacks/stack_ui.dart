import 'dart:async';
import 'dart:math' as math;

import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';
import 'package:mangabaka_app/shared/widgets/app_shortcuts.dart';
import 'package:mangabaka_app/features/series/widgets/title_card_metadata.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/widgets/search/editor_search_clear.dart';
import 'package:flutter/foundation.dart' show setEquals;
import '../../core/widgets/design/mb_pill.dart';
import '../../core/widgets/design/mb_screen_header.dart';
import '../../shared/widgets/floating_search_action.dart';
import '../../shared/widgets/seamless_pagination.dart';
import '../browse/widgets/filters/quick_filter_pill.dart';
import '../browse/models/search_filters.dart';
import '../browse/widgets/filters/restricted_content_notice.dart';
import '../../core/utils/content_rating_filter.dart';

import '../../core/constants/app_constants.dart';
import '../../core/database/database.dart' show LibraryCacheLease;
import '../../core/di/service_locator.dart';
import '../../core/exceptions/app_exceptions.dart';
import '../../core/localization/localization_service.dart';
import '../../core/logging/logging_service.dart';
import '../../core/settings/settings_manager.dart';
import '../../core/settings/settings_enums.dart';
import '../../core/utils/external_url_launcher.dart';
import '../../core/theme/theme_context.dart';
import '../../core/widgets/app_snack_bar.dart';
import '../../core/widgets/design/detailed_editor_field.dart';
import '../../core/widgets/design/mb_cover.dart';
import '../../core/widgets/design/mb_selection_mark.dart';
import '../../core/widgets/design/mb_segmented_selector.dart';
import '../../core/widgets/guarded_draggable_sheet.dart';
import '../library/constants/library_screen_constants.dart';
import '../library/models/library_entry.dart';
import '../library/models/library_entry_edit.dart';
import '../library/services/library_service.dart';
import '../library/widgets/library_notes_editor.dart';
import '../library/widgets/library_status_dropdown.dart';
import '../series/models/series.dart';
import '../series/screens/series_detail_screen.dart';
import '../series/services/series_search_service.dart';
import '../series/services/series_service.dart';
import '../series/widgets/entry_progress_overlay.dart';
import '../series/widgets/entry_list_item_layouts.dart';
import 'stack_controller.dart';
import 'stack_models.dart';
import 'stack_service.dart';
import 'package:mangabaka_app/core/widgets/mb_pull_to_refresh.dart';

part 'stack_overview.dart';
part 'stack_card_presentation.dart';
part 'public_stack_directory.dart';
part 'stack_detail_page.dart';
part 'stack_editor.dart';
part 'stack_bulk_library_editor.dart';

String _t(String key) => LocalizationService().translate(key);
String _count(String key, int count) => _t(key).replaceAll('{count}', '$count');
String _stackSaves(int count) =>
    _count(count == 1 ? 'stack_one_save' : 'stack_save_count', count);

String _stackVotes(int count) =>
    _count(count == 1 ? 'stack_one_vote' : 'stack_vote_count', count);

const _stackEditorInsets = EdgeInsets.fromLTRB(20, 12, 20, 16);

String _error(Object error) =>
    _t(error is StackFailure ? error.code : 'stack_request_failed');

List<String> _ratings() {
  final selected = SettingsManager().contentPreferences;
  return selected.isEmpty ? ['safe'] : selected;
}

List<String> _previewRatings() => stackPreviewRatings().toList(growable: false);

bool _showRating(String rating) => _ratings().contains(rating);

String _title(Series series) =>
    series.getDisplayTitle(SettingsManager().defaultTitleLanguage);

Widget _seriesThumbnail(
  BuildContext context,
  Series? series, {
  double width = 36,
}) {
  final rating = series?.contentRating ?? '';
  return _cover(
    context,
    _showRating(rating) ? series?.coverUrl : null,
    width,
    width * 1.5,
    rating: rating,
  );
}

double _lineHeight(BuildContext context, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: 'Ag', style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final height = painter.height.ceilToDouble();
  painter.dispose();
  return height;
}

class _StackNotice extends StatelessWidget {
  const _StackNotice(this.message, {this.retry, this.label = 'retry'});

  final String message;
  final VoidCallback? retry;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Wrap(
      spacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(message),
        if (retry != null) TextButton(onPressed: retry, child: Text(_t(label))),
      ],
    ),
  );
}

class _StackLoading extends StatelessWidget {
  const _StackLoading({
    required this.caption,
    required this.artworkKey,
    this.visible = true,
  });

  final String caption;
  final Key artworkKey;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    final active =
        visible &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    return Center(
      child: Semantics(
        liveRegion: true,
        label: caption,
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                SizedBox(
                  width: 96 * ErenSprite.aspectRatio,
                  height: 96,
                  child: ErenSprite(
                    animate: active && !MediaQuery.disableAnimationsOf(context),
                    artworkKey: artworkKey,
                  ),
                ),
                Text(
                  caption,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StackPermission extends StatefulWidget {
  const _StackPermission(this.controller, this.owner, {this.write = false});

  final StackController controller;
  final LibraryCacheLease owner;
  final bool write;

  @override
  State<_StackPermission> createState() => _StackPermissionState();
}

class _StackPermissionState extends State<_StackPermission> {
  bool _busy = false;
  String? _message;

  Future<void> _authorize() async {
    final controller = widget.controller;
    if (_busy || !controller.live(widget.owner)) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await controller.service.auth.upgradeStackPermissions();
      if (mounted &&
          controller.live(widget.owner) &&
          (widget.write ? !controller.canWrite : !controller.canRead)) {
        setState(() => _message = _t('stack_permission_required'));
      }
    } on AuthCancelledException {
      // Cancellation leaves the current authorization available.
    } catch (_) {
      if (mounted && controller.live(widget.owner)) {
        setState(() => _message = _t('stack_authorize_failed'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _StackNotice(
        _t(widget.write ? 'stack_write_permission' : 'stack_read_permission'),
        retry: _busy ? null : _authorize,
        label: 'stack_authorize',
      ),
      if (_busy) const LinearProgressIndicator(),
      if (_message case final message?) _StackNotice(message),
    ],
  );
}

Future<bool> _confirm(
  BuildContext context,
  StackController controller,
  StackAccess access,
  String action,
  String message, {
  bool Function()? available,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final current = controller.liveAccess(access) && controller.canWrite;
          final live = current && (available?.call() ?? true);
          return AlertDialog(
            scrollable: true,
            title: Text(_t(action)),
            content: Text(
              live
                  ? message
                  : _t(
                      current
                          ? 'stack_unavailable'
                          : 'stack_authorization_changed',
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(_t('cancel')),
              ),
              TextButton(
                onPressed: live ? () => Navigator.pop(context, true) : null,
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                child: Text(_t(action)),
              ),
            ],
          );
        },
      ),
    ) ??
    false;

Future<T?> _sheet<T>(BuildContext context, Widget child) =>
    showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      constraints: const BoxConstraints(maxWidth: 640),
      backgroundColor: Colors.transparent,
      builder: (_) => child,
    );

Widget _editorSheet(
  BuildContext context, {
  required bool compact,
  required bool Function() canDrag,
  required Future<void> Function() dismiss,
  required Widget Function(ScrollController) body,
}) {
  Widget buildBody(BuildContext _, ScrollController scroll, Widget? handle) =>
      Column(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          ?handle,
          if (compact)
            Flexible(child: body(scroll))
          else
            Expanded(child: body(scroll)),
        ],
      );
  return Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: compact
        ? GuardedDraggableSheet.compact(
            canDrag: canDrag,
            onDismiss: dismiss,
            builder: buildBody,
          )
        : GuardedDraggableSheet(
            openExtent: .94,
            dismissExtent: .4,
            canDrag: canDrag,
            onDismiss: dismiss,
            builder: buildBody,
          ),
  );
}
