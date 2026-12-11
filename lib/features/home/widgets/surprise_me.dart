import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/services/mix_service.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/quick_filter_pill.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/restricted_content_notice.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/features/home/controllers/surprise_pick_controller.dart';
import 'package:mangabaka_app/features/home/services/home_service.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';
import 'package:mangabaka_app/shared/widgets/floating_search_action.dart';

part 'rounded_dice.dart';

class SurpriseMeViewport extends StatefulWidget {
  const SurpriseMeViewport({
    super.key,
    required this.service,
    required this.child,
  });

  final HomeService service;
  final Widget child;

  @override
  State<SurpriseMeViewport> createState() => _SurpriseMeViewportState();
}

class _SurpriseMeViewportState extends State<SurpriseMeViewport> {
  final _history = SurpriseHistory();
  bool _presenting = false;

  Future<void> _show() async {
    if (_presenting) return;
    _presenting = true;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final wide = MediaQuery.sizeOf(context).width >= 640;
    Widget buildPicker(BuildContext context) =>
        _SurpriseMePicker(service: widget.service, history: _history);
    try {
      if (wide) {
        await showDialog<void>(
          context: context,
          animationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
          builder: (context) => Dialog(
            constraints: const BoxConstraints(maxWidth: 460),
            child: buildPicker(context),
          ),
        );
      } else {
        await showModalBottomSheet<void>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          showDragHandle: true,
          sheetAnimationStyle: reduceMotion
              ? AnimationStyle.noAnimation
              : const AnimationStyle(
                  duration: AppMotion.slow,
                  reverseDuration: AppMotion.base,
                ),
          builder: buildPicker,
        );
      }
    } finally {
      _presenting = false;
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      Positioned.fill(
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.all(FloatingSearchAction.margin),
          child: Align(
            alignment: AlignmentDirectional.bottomEnd,
            child: Tooltip(
              message: LocalizationService().translate('surprise_me'),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  key: const ValueKey('home-surprise-me'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: _show,
                  child: const SizedBox.square(
                    dimension: 60,
                    child: _RollingDice(
                      animation: AlwaysStoppedAnimation(1),
                      paintKey: ValueKey('surprise-stationary-dice'),
                    ),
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

class _SurpriseMePicker extends StatefulWidget {
  const _SurpriseMePicker({required this.service, required this.history});

  final HomeService service;
  final SurpriseHistory history;

  @override
  State<_SurpriseMePicker> createState() => _SurpriseMePickerState();
}

class _SurpriseMePickerState extends State<_SurpriseMePicker>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _dice = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
    value: 1,
  );
  late final SurprisePickController _picker;
  ModalRoute<dynamic>? _route;
  bool _rolling = false;
  bool _signingIn = false;
  bool _signInFailed = false;
  bool _confirmingAdult = false;
  bool _foreground = true;

  String _t(String key) => LocalizationService().translate(key);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _picker = SurprisePickController(
      home: widget.service,
      auth: getIt<ProfileAuthService>(),
      library: getIt.isRegistered<LibraryService>()
          ? getIt<LibraryService>()
          : null,
      history: widget.history,
      mix: getIt.isRegistered<MixService>() ? getIt<MixService>() : null,
      routeActive: () =>
          _foreground &&
          (_route?.isActive ?? false) &&
          _route?.animation?.status != AnimationStatus.reverse,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_roll());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _picker.cancelPendingRoll();
      if (_dice.isAnimating) _dice.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (MediaQuery.disableAnimationsOf(context) && _dice.isAnimating) {
      _dice.value = 1;
    }
  }

  Future<void> _roll({bool dismiss = false}) async {
    if (!_foreground || _rolling || _picker.working) return;
    setState(() => _rolling = true);
    try {
      final settled = MediaQuery.disableAnimationsOf(context)
          ? null
          : _dice.forward(from: 0).orCancel.onError<TickerCanceled>((_, _) {});
      await _picker.roll(dismiss: dismiss, beforeReveal: settled);
      if (settled != null) await settled;
    } finally {
      if (mounted) {
        setState(() => _rolling = false);
      }
    }
  }

  Future<void> _signIn() async {
    setState(() {
      _signingIn = true;
      _signInFailed = false;
    });
    try {
      await _picker.auth.login();
    } catch (_) {
      if (mounted) setState(() => _signInFailed = true);
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  Future<void> _toggleAdult(bool value) async {
    if (_confirmingAdult) return;
    if (!value) {
      _picker.setFilters(format: _picker.format, includeAdult: false);
      return;
    }
    setState(() => _confirmingAdult = true);
    try {
      final accepted = await confirmRestrictedContent(
        context,
        SearchFilters(contentRating: SurprisePickController.adultRatings),
        isCurrent: () =>
            _route?.isActive == true &&
            _route?.animation?.status != AnimationStatus.reverse,
      );
      if (!mounted || !accepted) return;
      final allowed = ContentRatingFilter.allowed(
        SettingsManager().contentPreferences,
        included: SurprisePickController.adultRatings,
      );
      if (allowed.isNotEmpty) {
        _picker.setFilters(format: _picker.format, includeAdult: true);
      }
    } finally {
      if (mounted) setState(() => _confirmingAdult = false);
    }
  }

  Widget _filters() {
    final formats = {
      '': _t('any'),
      for (final format in SurprisePickController.formats)
        format: _t('type_$format'),
    };
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        QuickFilterMenu<String>(
          label: _picker.format == null
              ? _t('browse_format')
              : formats[_picker.format]!,
          value: _picker.format ?? '',
          options: formats,
          active: _picker.format != null,
          onSelected: (format) => _picker.setFilters(
            format: format.isEmpty ? null : format,
            includeAdult: _picker.includeAdult,
          ),
        ),
        MergeSemantics(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_t('surprise_include_adult')),
              const SizedBox(width: 4),
              Switch(
                value: _picker.includeAdult,
                onChanged: _confirmingAdult ? null : _toggleAdult,
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dice.dispose();
    _picker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: ListenableBuilder(
      listenable: _picker,
      builder: (context, _) {
        final status = _picker.status;
        final selected = _picker.pick;
        final pending =
            status == SurpriseStatus.pending ||
            (_rolling && _dice.isAnimating && selected == null);
        // Remove prior-account content immediately. Only the current pick's
        // entrance animates, so a fading-out result cannot retain private data.
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _t('surprise_pick'),
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              _filters(),
              const SizedBox(height: 12),
              if (_picker.dismissalSaved)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _t(
                        _picker.auth.isLoggedIn
                            ? 'surprise_dismiss_saved'
                            : 'surprise_dismiss_saved_guest',
                      ),
                    ),
                  ),
                ),
              if (pending)
                Semantics(
                  liveRegion: true,
                  child: Column(
                    children: [
                      SizedBox(
                        height: 116,
                        child: Center(child: _RollingDice(animation: _dice)),
                      ),
                      Text(
                        _t('surprise_finding_pick'),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
                )
              else if (selected != null)
                MbEntrance(
                  key: ValueKey(selected.series.id),
                  offset: 6,
                  child: _result(context, selected),
                )
              else ...[
                Text(
                  _t(switch (status) {
                    SurpriseStatus.exhausted => 'surprise_exhausted',
                    SurpriseStatus.unavailable => 'surprise_unavailable',
                    SurpriseStatus.failed => 'surprise_failed',
                    SurpriseStatus.historyUnavailable =>
                      'surprise_history_unavailable',
                    _ => 'surprise_choose_another',
                  }),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _rolling || _picker.working ? null : _roll,
                  icon: const Icon(Icons.casino_outlined),
                  label: Text(_t('surprise_roll_again')),
                ),
              ],
            ],
          ),
        );
      },
    ),
  );

  Widget _result(BuildContext context, SurprisePick pick) {
    final series = pick.series;
    final addStatus = _picker.addStatus;
    final adding = addStatus == SurpriseAddStatus.pending;
    final rating = double.tryParse(series.rating);
    final metadata = [
      if (series.type.isNotEmpty) _t('type_${series.type}'),
      if (series.status.isNotEmpty && series.status != 'unknown')
        _t('status_${series.status}'),
    ];
    final theme = Theme.of(context);
    final colors = context.colors;
    final reasons = pick.reason;
    final core =
        reasons?.topTags
            .where((tag) => tag.weight == 'core')
            .map((tag) => tag.name)
            .take(3)
            .join(', ') ??
        '';
    final defining =
        reasons?.topTags
            .where((tag) => tag.weight == 'defining')
            .map((tag) => tag.name)
            .take(3)
            .join(', ') ??
        '';
    final themes =
        reasons?.topTags.map((tag) => tag.name).take(3).join(', ') ?? '';
    final suppressed =
        reasons?.suppressedTags.map((tag) => tag.name).take(3).join(', ') ?? '';
    final signedIn = _picker.auth.isLoggedIn;
    final primaryLabel = switch (addStatus) {
      SurpriseAddStatus.added => 'surprise_added_to_library',
      SurpriseAddStatus.existing => 'surprise_already_in_library',
      SurpriseAddStatus.pending => 'surprise_adding',
      SurpriseAddStatus.uncertain => 'surprise_add_uncertain',
      _ => signedIn ? 'surprise_quick_add' : 'surprise_sign_in_to_add',
    };
    final canPressAdd =
        !adding &&
        !_signingIn &&
        (addStatus == SurpriseAddStatus.idle ||
            addStatus == SurpriseAddStatus.failed);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SeriesDetailScreen(series: series),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MbCover(
                  url: series.coverUrl,
                  width: 94,
                  contentRating: series.contentRating,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        series.preferredTitle,
                        style: theme.textTheme.titleLarge,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (metadata.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Text(metadata.join(' · ')),
                      ],
                      if (rating != null) ...[
                        const SizedBox(height: 5),
                        Text(
                          '${_t('card_community_rating')} ${rating.toStringAsFixed(rating % 1 == 0 ? 0 : 1)}/100',
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (pick.source != SurpriseSource.personalized)
          Text(
            _t(switch (pick.source) {
              SurpriseSource.tasteMix => 'surprise_taste_mix',
              SurpriseSource.signedOut => 'surprise_public_guest',
              SurpriseSource.coldStart => 'surprise_public_cold',
              _ => 'surprise_public_exploration',
            }),
          )
        else ...[
          if (core.isNotEmpty)
            _reasonLine(
              Icons.add_circle_outline,
              colors.success,
              '${_t('surprise_core_themes')} $core',
            ),
          if (defining.isNotEmpty)
            _reasonLine(
              Icons.add_circle_outline,
              colors.success,
              '${_t('surprise_defining_themes')} $defining',
            ),
          if (core.isEmpty && defining.isEmpty && themes.isNotEmpty)
            _reasonLine(
              Icons.add_circle_outline,
              colors.success,
              '${_t('surprise_matching_tags')} $themes',
            ),
          if (pick.seedTitles.isNotEmpty)
            _reasonLine(
              Icons.link_rounded,
              colors.success,
              '${_t('surprise_related_to')} ${pick.seedTitles.join(', ')}',
            ),
          if (suppressed.isNotEmpty)
            _reasonLine(
              Icons.remove_circle_outline,
              colors.error,
              '${_t('surprise_suppressed_tags')} $suppressed',
            ),
          if (themes.isEmpty && suppressed.isEmpty && pick.seedTitles.isEmpty)
            Text(
              _t(
                reasons?.type == 'hidden_gem'
                    ? 'surprise_reason_hidden'
                    : 'surprise_reason_neutral',
              ),
            ),
        ],
        const SizedBox(height: 14),
        if (addStatus == SurpriseAddStatus.failed || _signInFailed)
          Text(
            _t('surprise_add_failed'),
            style: TextStyle(color: colors.error),
          ),
        if (signedIn && !_picker.canAdd) Text(_t('surprise_write_required')),
        if (_picker.dismissalFailed)
          Text(
            _t('surprise_dismiss_failed'),
            style: TextStyle(color: colors.error),
          ),
        FilledButton.icon(
          onPressed: !canPressAdd
              ? null
              : signedIn
              ? (_picker.canAdd ? _picker.quickAdd : null)
              : _signIn,
          icon: Icon(
            addStatus == SurpriseAddStatus.added ||
                    addStatus == SurpriseAddStatus.existing
                ? Icons.check_rounded
                : Icons.add_rounded,
          ),
          label: Text(_t(primaryLabel)),
        ),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          children: [
            Tooltip(
              message: _t(
                signedIn ? 'surprise_dismiss_local' : 'surprise_dismiss_guest',
              ),
              child: TextButton(
                onPressed: adding ? null : () => _roll(dismiss: true),
                child: Text(_t('surprise_not_interested')),
              ),
            ),
            OutlinedButton.icon(
              onPressed: adding ? null : _roll,
              icon: const Icon(Icons.casino_outlined, size: 18),
              label: Text(_t('surprise_roll_again')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _reasonLine(IconData icon, Color color, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

class _RollingDice extends StatelessWidget {
  const _RollingDice({
    required this.animation,
    this.paintKey = const ValueKey('surprise-rounded-dice'),
  });

  final Animation<double> animation;
  final Key paintKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ink = colors.accentOn(colors.surfaceRaised, minimum: 4.5);
    return RepaintBoundary(
      child: CustomPaint(
        key: paintKey,
        size: const Size.square(60),
        painter: _RoundedDice(animation, colors.surfaceRaised, ink),
      ),
    );
  }
}
