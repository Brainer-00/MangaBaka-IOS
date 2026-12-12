import 'package:flutter/material.dart';

import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:eirenyu/core/di/service_locator.dart';
import 'package:eirenyu/core/generated/app_version.dart';
import 'package:eirenyu/core/localization/localization_service.dart';
import 'package:eirenyu/core/theme/theme_context.dart';
import 'package:eirenyu/core/widgets/design/github_logo.dart';
import 'package:eirenyu/features/updates/services/update_service.dart';
import 'package:eirenyu/features/updates/widgets/update_dialog.dart';

class AppUpdateContent extends StatefulWidget {
  const AppUpdateContent({super.key});

  @override
  State<AppUpdateContent> createState() => _AppUpdateContentState();
}

class _AppUpdateContentState extends State<AppUpdateContent> {
  UpdateResult? _result;
  bool _checking = false;

  Future<void> _check() async {
    setState(() => _checking = true);
    final result = await getIt<UpdateService>().checkForUpdate();
    if (!mounted) return;
    setState(() {
      _result = result;
      _checking = false;
    });
  }

  Future<void> _showNotes() async {
    if (_result == null) await _check();
    if (!mounted) return;
    final t = LocalizationService().translate;
    final release = _result?.release ?? _result?.installedRelease;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(t('app_update_whats_new')),
        content: SizedBox(
          width: 420,
          child: release == null
              ? Text(t('app_update_notes_unavailable'))
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Text('EirenYu v${release.version}'),
                    ReleaseNotes(release: release, collapsible: false),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('close')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = LocalizationService().translate;
    final type = Theme.of(context).textTheme;
    final colors = context.colors;
    final muted = type.bodyMedium?.copyWith(color: colors.textMuted);
    final release = _checking ? null : _result?.release;
    final (status, explanation, icon) = _checking
        ? ('app_update_checking', null, Icons.sync)
        : switch (_result?.status) {
            UpdateStatus.available => (
              'app_update_available',
              'app_update_ready',
              Icons.cloud_download_outlined,
            ),
            UpdateStatus.upToDate => (
              'app_update_confirmed',
              'app_update_current_status',
              Icons.check_circle_outline,
            ),
            UpdateStatus.offline => (
              'app_update_offline_title',
              'app_update_offline',
              Icons.cloud_off_outlined,
            ),
            UpdateStatus.rateLimited => (
              'app_update_rate_title',
              'app_update_rate_limited',
              Icons.schedule,
            ),
            UpdateStatus.invalidResponse => (
              'app_update_failed_title',
              'app_update_invalid',
              Icons.error_outline,
            ),
            UpdateStatus.unavailable => (
              'app_update_failed_title',
              'app_update_unavailable',
              Icons.info_outline,
            ),
            null => ('app_update_manual_hint', null, Icons.info_outline),
          };
    final accent = colors.accentOn(colors.surface, minimum: 3);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 26),
        Text(
          'EirenYu',
          textAlign: TextAlign.center,
          style: type.headlineMedium,
        ),
        const SizedBox(height: 6),
        Text(
          'v${AppConstants.appVersion} · ${t('app_update_build')} ${GeneratedAppVersion.buildNumber}',
          textAlign: TextAlign.center,
          style: muted,
        ),
        const SizedBox(height: 28),
        Material(
          color: colors.surface,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 15,
                      horizontal: 4,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_checking)
                          SizedBox.square(
                            dimension: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: accent,
                            ),
                          )
                        else
                          Icon(
                            icon,
                            size: 22,
                            color: _result?.status == UpdateStatus.upToDate
                                ? colors.success
                                : accent,
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 3,
                            children: [
                              Text(
                                release == null
                                    ? t(status)
                                    : '${t('app_update_new_version')} ${release.version}',
                                style: type.titleMedium,
                              ),
                              if (explanation != null)
                                Text(t(explanation), style: muted),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (release != null) ...[
                  GetIpaButton(release: release),
                  const SizedBox(height: 8),
                ],
                Divider(height: 1, color: colors.border),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: const Icon(Icons.refresh, size: 22),
                  title: Text(t('app_update_check')),
                  trailing: const Icon(Icons.chevron_right, size: 20),
                  onTap: _checking ? null : _check,
                ),
                Divider(height: 1, color: colors.border),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: const Icon(Icons.description_outlined, size: 22),
                  title: Text(t('app_update_whats_new')),
                  trailing: const Icon(Icons.chevron_right, size: 20),
                  onTap: _checking ? null : _showNotes,
                ),
                Divider(height: 1, color: colors.border),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: GithubLogo(size: 22, color: colors.textMuted),
                  title: Text(t('app_update_history')),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () =>
                      openUpdatePage(context, UpdateService.releaseHistory),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          t('app_update_distribution'),
          textAlign: TextAlign.center,
          style: muted,
        ),
      ],
    );
  }
}
