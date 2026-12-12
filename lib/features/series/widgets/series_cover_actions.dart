import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/motion/app_haptics.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/core/widgets/app_snack_bar.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/library/widgets/library_entry_editor_sheet.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';
import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'package:mangabaka_app/features/stacks/stack_controller.dart';
import 'package:mangabaka_app/features/stacks/stack_ui.dart';
import 'package:mangabaka_app/features/series/widgets/rating_selection_dialog.dart';
import 'package:share_plus/share_plus.dart';

/// Context actions for an actual catalogue cover. Callers supply the cover so
/// the preview uses the same catalogue authority and independent blur policy.
class SeriesCoverActions extends StatelessWidget {
  const SeriesCoverActions({
    super.key,
    required this.series,
    required this.entry,
    required this.openDetails,
    required this.cover,
  });

  final Series series;
  final LibraryEntry? entry;
  final VoidCallback openDetails;
  final Widget cover;

  @override
  Widget build(BuildContext context) {
    final auth = getIt.isRegistered<ProfileAuthService>()
        ? getIt<ProfileAuthService>()
        : null;
    if (auth == null || series.state != 'active' || series.mergedWith != null) {
      return cover;
    }
    final settings = SettingsManager();
    final route = ModalRoute.of(context);
    final signedIn = auth.isLoggedIn;
    final authGeneration = signedIn ? auth.sessionGeneration : null;
    final lease = signedIn ? auth.libraryLease : null;
    final libraryGrant = lease == null
        ? null
        : auth.libraryAuthorizationGeneration;
    final originStackGrant = signedIn
        ? auth.stackAuthorizationGeneration
        : null;
    final canAddToStack =
        signedIn &&
        getIt.isRegistered<StackController>() &&
        auth.canWriteStacks;
    final stackGrant = canAddToStack ? auth.stackAuthorizationGeneration : null;
    final t = LocalizationService().translate;
    Series? eligibleSeries() {
      if (!context.mounted ||
          signedIn != auth.isLoggedIn ||
          (signedIn && authGeneration != auth.sessionGeneration) ||
          (libraryGrant != null &&
              libraryGrant != auth.libraryAuthorizationGeneration) ||
          (originStackGrant != null &&
              originStackGrant != auth.stackAuthorizationGeneration)) {
        return null;
      }
      final latest = getIt.isRegistered<SeriesService>()
          ? SeriesFetchMixin.cachedFor(getIt<SeriesService>(), series.id) ??
                series
          : series;
      return latest.state == 'active' &&
              latest.mergedWith == null &&
              ContentRatingFilter.allowed(
                settings.contentPreferences,
              ).contains(latest.contentRating)
          ? latest
          : null;
    }

    Series? current() => route?.isCurrent == true ? eligibleSeries() : null;

    void viewDetails() {
      if (current() != null) openDetails();
    }

    Widget tappableCover(Widget child) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: viewDetails,
      child: child,
    );

    Future<void> edit({LibraryEditorFocus? field}) async {
      final target = current();
      if (target == null ||
          (libraryGrant != null &&
              auth.libraryAuthorizationGeneration != libraryGrant)) {
        return;
      }
      if (!auth.isLoggedIn) {
        try {
          await auth.login();
        } catch (_) {
          if (context.mounted && route?.isCurrent == true) {
            AppSnackBar.show(context, t('login_failed_retry'), isError: true);
          }
        }
        return;
      }
      if (lease == null ||
          !auth.canWriteLibrary ||
          auth.libraryLease != lease ||
          !getIt.isRegistered<LibraryService>()) {
        return;
      }
      await LibraryEntryEditorSheet.show(
        context,
        library: getIt<LibraryService>(),
        auth: auth,
        lease: lease,
        series: target,
        title: target.preferredTitle,
        defaultState: settings.addLibraryDefaultTab,
        edit: entry != null,
        focus: field,
      );
    }

    final actions = <({String label, IconData icon, VoidCallback onTap})>[
      (
        label: 'cover_view_details',
        icon: Icons.menu_book_outlined,
        onTap: viewDetails,
      ),
      if (!auth.isLoggedIn || (lease != null && auth.canWriteLibrary)) ...[
        if (entry != null)
          (
            label: 'update_progress',
            icon: Icons.update_outlined,
            onTap: () => edit(field: LibraryEditorFocus.progress),
          ),
        (
          label: entry == null ? 'add_to_library' : 'cover_edit_entry',
          icon: Icons.edit_outlined,
          onTap: edit,
        ),
      ],
      if (canAddToStack)
        (
          label: 'stack_add_to',
          icon: Icons.playlist_add,
          onTap: () {
            if (current() case final target?
                when auth.canWriteStacks &&
                    stackGrant == auth.stackAuthorizationGeneration) {
              AddToStackAction.open(context, target);
            }
          },
        ),
      if (lease != null && auth.canWriteLibrary)
        (
          label: 'cover_rate_series',
          icon: Icons.star_border_rounded,
          onTap: () {
            if (entry == null) {
              unawaited(edit(field: LibraryEditorFocus.rating));
              return;
            }
            if (current() == null ||
                !getIt.isRegistered<LibraryService>() ||
                libraryGrant != auth.libraryAuthorizationGeneration) {
              return;
            }
            unawaited(
              RatingSelectionDialog.showForLibraryEntry(
                context,
                library: getIt<LibraryService>(),
                auth: auth,
                lease: lease,
                entry: entry!,
                current: () => eligibleSeries() != null,
              ),
            );
          },
        ),
      if (series.canonicalWebsiteUri != null)
        (
          label: 'share_series',
          icon: Icons.ios_share_outlined,
          onTap: () {
            if (current()?.canonicalWebsiteUri case final uri?) {
              final box = context.findRenderObject() as RenderBox?;
              if (box == null || !box.hasSize) return;
              SharePlus.instance.share(
                ShareParams(
                  uri: uri,
                  sharePositionOrigin:
                      box.localToGlobal(Offset.zero) & box.size,
                ),
              );
            }
          },
        ),
    ];

    Future<void> showActions([Offset? position]) async {
      if (current() == null) return;
      final box = context.findRenderObject() as RenderBox?;
      final overlay =
          Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
      if (box == null || overlay == null || !box.hasSize || !overlay.hasSize) {
        return;
      }
      final rect = position == null
          ? box.localToGlobal(Offset.zero, ancestor: overlay) & box.size
          : Rect.fromLTWH(
              overlay.globalToLocal(position).dx,
              overlay.globalToLocal(position).dy,
              0,
              0,
            );
      final result = await showMenu<int>(
        context: context,
        position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
        popUpAnimationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        items: [
          for (final (index, action) in actions.indexed)
            PopupMenuItem(
              value: index,
              child: Row(
                spacing: 12,
                children: [
                  Icon(action.icon, size: 20),
                  Flexible(child: Text(t(action.label))),
                ],
              ),
            ),
        ],
      );
      if (result != null && current() != null) actions[result].onTap();
    }

    final native =
        Theme.of(context).platform == TargetPlatform.iOS &&
        !MediaQuery.disableAnimationsOf(context) &&
        eligibleSeries() != null;
    return Semantics(
      onLongPress: () => showActions(),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.f10, shift: true): () =>
              showActions(),
        },
        child: Focus(
          child: GestureDetector(
            onSecondaryTapUp: (event) => showActions(event.globalPosition),
            onLongPress: native
                ? null
                : () {
                    unawaited(AppHaptics.lightImpact());
                    unawaited(showActions());
                  },
            child: native
                ? CupertinoContextMenu.builder(
                    enableHapticFeedback: settings.haptics,
                    actions: [
                      for (final action in actions)
                        CupertinoContextMenuAction(
                          trailingIcon: action.icon,
                          child: Builder(
                            builder: (context) => Text(
                              t(action.label),
                              style: AppTypography.sans(
                                fontSize: 16,
                                color: CupertinoColors.label.resolveFrom(
                                  context,
                                ),
                              ),
                            ),
                          ),
                          onPressed: () {
                            Navigator.of(context, rootNavigator: true).pop();
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (current() != null) action.onTap();
                            });
                          },
                        ),
                    ],
                    builder: (context, animation) {
                      // Gesture and Hero stay on the tile. The root menu
                      // cannot lay out a tile that depends on grid constraints
                      // or an offscreen sliver, so it owns a bounded cover.
                      if (animation.value <
                          CupertinoContextMenu.animationOpensAt) {
                        return tappableCover(
                          CatalogueSeriesView(
                            series: series,
                            builder: (_, latest) => ListenableBuilder(
                              listenable: Listenable.merge([auth, settings]),
                              builder: (_, _) =>
                                  eligibleSeries() == null ||
                                      latest.contentRating !=
                                          series.contentRating ||
                                      latest.coverUrl != series.coverUrl
                                  ? const SizedBox.shrink()
                                  : cover,
                            ),
                          ),
                        );
                      }
                      return ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: 152,
                          maxHeight: 228,
                        ),
                        child: AspectRatio(
                          aspectRatio: 2 / 3,
                          child: CatalogueSeriesView(
                            series: series,
                            builder: (_, _) => ListenableBuilder(
                              listenable: Listenable.merge([auth, settings]),
                              builder: (_, _) {
                                final latest = eligibleSeries();
                                if (latest == null) {
                                  return const SizedBox.shrink();
                                }
                                return MbCover(
                                  key: const ValueKey('series-context-preview'),
                                  url: latest.coverUrl,
                                  width: 152,
                                  contentRating: latest.contentRating,
                                );
                              },
                            ),
                          ),
                        ),
                      );
                    },
                  )
                : tappableCover(cover),
          ),
        ),
      ),
    );
  }
}
