import 'dart:async';

import 'package:flutter/material.dart';

import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/network/backend_health_service.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/design/rating_star.dart';

/// A slim bar that appears at the top of the app while the MangaBaka backend is
/// unreachable, so a screen full of "Failed to load" states reads as an outage
/// rather than a broken app. Collapses to nothing when the backend is healthy.
class BackendHealthBanner extends StatelessWidget {
  const BackendHealthBanner({super.key});

  @override
  Widget build(BuildContext context) {
    if (!getIt.isRegistered<BackendHealthService>()) {
      return const SizedBox.shrink();
    }
    final health = getIt<BackendHealthService>();

    return _HealthNotice(health: health);
  }
}

class _HealthNotice extends StatefulWidget {
  const _HealthNotice({required this.health});

  final BackendHealthService health;

  @override
  State<_HealthNotice> createState() => _HealthNoticeState();
}

class _HealthNoticeState extends State<_HealthNotice>
    with WidgetsBindingObserver {
  Timer? _timer;
  int _seconds = 0;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.health.rateLimits.deadline.addListener(_update);
    _update();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _update();
  }

  void _update() {
    _timer?.cancel();
    final remaining = widget.health.rateLimits.remainingCooldown;
    final micros = remaining.inMicroseconds;
    final seconds = (micros / Duration.microsecondsPerSecond).ceil();
    if (seconds != _seconds) setState(() => _seconds = seconds);
    if (_foreground && seconds > 0) {
      _timer = Timer(
        Duration(
          microseconds: micros - (seconds - 1) * Duration.microsecondsPerSecond,
        ),
        _update,
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.health.rateLimits.deadline.removeListener(_update);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.health.status, LocalizationService()]),
    builder: (context, _) {
      final t = LocalizationService().translate;
      return AnimatedSize(
        duration: AppMotion.durationOf(context, AppMotion.base),
        curve: AppMotion.emphasized,
        alignment: Alignment.topCenter,
        child: _seconds > 0
            ? _DownBar(
                message: t(
                  'api_rate_limit_countdown',
                ).replaceAll('{seconds}', '$_seconds'),
                icon: Icons.timer_outlined,
                onRetry: () async => _update(),
              )
            : widget.health.isDown
            ? _DownBar(
                message: t('backend_unreachable'),
                onRetry: widget.health.checkNow,
              )
            : const SizedBox(width: double.infinity),
      );
    },
  );
}

class _DownBar extends StatelessWidget {
  final Future<void> Function() onRetry;
  final String message;
  final IconData icon;

  const _DownBar({
    required this.onRetry,
    required this.message,
    this.icon = Icons.cloud_off_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = LocalizationService();
    final colors = context.colors;
    final surface = Color.alphaBlend(
      AppConstants.warningColor.withValues(alpha: 0.14),
      colors.background,
    );
    final color = MbPalette.ensureContrast(
      colors.warning,
      surface,
      minimum: 4.5,
    );

    return Material(
      color: Colors.transparent,
      child: SafeArea(
        bottom: false,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          color: surface,
          child: Row(
            children: [
              SemanticYellowIcon(icon: icon, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: AppTypography.sans(
                    color: color,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    height: 1.3,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: onRetry,
                style: TextButton.styleFrom(
                  foregroundColor: color,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 0),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  l10n.translate('retry').toUpperCase(),
                  style: AppTypography.sans(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
