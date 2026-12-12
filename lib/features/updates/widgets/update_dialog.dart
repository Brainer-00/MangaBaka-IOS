import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:eirenyu/core/localization/localization_service.dart';
import 'package:eirenyu/core/theme/eirenyu_palette.dart';
import 'package:eirenyu/core/theme/theme_context.dart';
import 'package:eirenyu/core/utils/external_url_launcher.dart';
import 'package:eirenyu/features/updates/models/app_release.dart';
import 'package:eirenyu/features/updates/services/update_service.dart';

class UpdateDialog extends StatelessWidget {
  const UpdateDialog({super.key, required this.release});

  final AppRelease release;

  static Future<void> show(BuildContext context, AppRelease release) =>
      showDialog<void>(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (_) => UpdateDialog(release: release),
      );

  @override
  Widget build(BuildContext context) {
    final t = LocalizationService().translate;
    final colors = context.colors;
    final type = Theme.of(context).textTheme;
    final tint = Color.alphaBlend(
      colors.accent.withValues(alpha: .13),
      colors.surface,
    );
    final accent = MbPalette.ensureContrast(
      colors.accent,
      colors.surface,
      minimum: 4.5,
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      constraints: const BoxConstraints(maxWidth: 420),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tint,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(13),
                          child: Icon(
                            Icons.download_rounded,
                            size: 26,
                            color: MbPalette.ensureContrast(
                              colors.accent,
                              tint,
                              minimum: 3,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Semantics(
                      header: true,
                      child: Text(
                        t('app_update_available'),
                        style: type.headlineSmall,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      t('app_update_announcement_subtitle'),
                      style: type.bodyMedium?.copyWith(color: colors.textMuted),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 10,
                      children: [
                        Text(
                          'v${AppConstants.appVersion}',
                          style: type.titleMedium?.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                        const Icon(Icons.arrow_forward_rounded, size: 16),
                        Text(
                          'v${release.version}',
                          style: type.titleMedium?.copyWith(
                            color: accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Divider(color: colors.border),
                    const SizedBox(height: 10),
                    Text(t('app_update_whats_new'), style: type.titleMedium),
                    const SizedBox(height: 10),
                    ReleaseNotes(release: release),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            GetIpaButton(release: release),
            Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  t('app_update_later'),
                  style: TextStyle(color: colors.textMuted),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class GetIpaButton extends StatelessWidget {
  const GetIpaButton({super.key, required this.release});

  final AppRelease release;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: colors.accent,
          foregroundColor: colors.onAccent,
          disabledBackgroundColor: colors.accent,
          disabledForegroundColor: colors.onAccent,
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        icon: const Icon(Icons.download_rounded, size: 20),
        label: Text(LocalizationService().translate('app_update_get_ipa')),
        onPressed: () => openUpdateRelease(context, release),
      ),
    );
  }
}

class ReleaseNotes extends StatefulWidget {
  const ReleaseNotes({
    super.key,
    required this.release,
    this.collapsible = true,
  });

  final AppRelease release;
  final bool collapsible;

  @override
  State<ReleaseNotes> createState() => _ReleaseNotesState();
}

class _ReleaseNotesState extends State<ReleaseNotes> {
  bool _expanded = false;
  bool _hasMore = false;

  bool _measure(ScrollMetricsNotification notification) {
    if (!_expanded && widget.collapsible) {
      final hasMore = notification.metrics.maxScrollExtent > .5;
      if (hasMore != _hasMore) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_expanded && hasMore != _hasMore) {
            setState(() => _hasMore = hasMore);
          }
        });
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final t = LocalizationService().translate;
    final theme = Theme.of(context);
    final body = widget.release.body.trim();
    if (body.isEmpty) return Text(t('app_update_no_notes'));
    final markdown = MarkdownBody(
      data: body,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
        a: theme.textTheme.bodyMedium,
        listBullet: theme.textTheme.bodyMedium?.copyWith(
          color: context.colors.accentOn(context.colors.surface, minimum: 4.5),
        ),
      ),
      imageBuilder: (_, title, alt) => Text(alt ?? title ?? ''),
    );
    if (!widget.collapsible) return markdown;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedSize(
          alignment: Alignment.topLeft,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : AppConstants.shortAnimationDuration,
          child: _expanded
              ? markdown
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 112),
                  child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: _measure,
                    child: SingleChildScrollView(
                      primary: false,
                      physics: const NeverScrollableScrollPhysics(),
                      child: markdown,
                    ),
                  ),
                ),
        ),
        if (_hasMore)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: context.colors.accentOn(
                context.colors.surface,
                minimum: 4.5,
              ),
              padding: const EdgeInsets.only(right: 10),
            ),
            onPressed: () => setState(() => _expanded = !_expanded),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    t(
                      _expanded
                          ? 'app_update_read_less'
                          : 'app_update_read_more',
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  _expanded ? Icons.expand_less : Icons.expand_more,
                  size: 20,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

Future<void> openUpdateRelease(BuildContext context, AppRelease release) async {
  final uri = UpdateService.releasePage(release);
  if (uri == null) return;
  await openUpdatePage(context, uri);
}

Future<void> openUpdatePage(BuildContext context, Uri uri) async {
  if (await ExternalUrlLauncher.launchUri(uri, allowedHosts: {'github.com'})) {
    return;
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(LocalizationService().translate('app_update_open_error')),
    ),
  );
}
