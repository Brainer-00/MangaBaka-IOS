import 'package:mangabaka_app/features/series/widgets/unblur_warning.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/features/series/screens/full_screen_image_screen.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';

class SeriesHeroCover extends StatefulWidget {
  final Series series;
  final double height;
  final double width;
  final String? heroTagPrefix;

  const SeriesHeroCover({
    super.key,
    required this.series,
    required this.height,
    required this.width,
    this.heroTagPrefix,
  });

  @override
  State<SeriesHeroCover> createState() => _SeriesHeroCoverState();
}

class _SeriesHeroCoverState extends State<SeriesHeroCover> {
  bool _hovered = false;
  bool _focused = false;
  late final FocusNode _focusNode = FocusNode(debugLabel: 'Series cover');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final highlighted = _hovered || _focused;
    return HeroMode(
      enabled: !MediaQuery.disableAnimationsOf(context),
      child: Hero(
        transitionOnUserGestures: true,
        flightShuttleBuilder: (_, _, _, _, _) =>
            SeriesCoverFlight(series: widget.series),
        tag: widget.heroTagPrefix != null
            ? '${widget.heroTagPrefix}_${widget.series.id}'
            : 'series_cover_${widget.series.id}',
        child: FocusableActionDetector(
          focusNode: _focusNode,
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          onFocusChange: (focused) => setState(() => _focused = focused),
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                _openCover(context);
                return null;
              },
            ),
          },
          child: Semantics(
            button: true,
            label: widget.series.preferredTitle,
            onTap: () => _openCover(context),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: GestureDetector(
                onTap: () => _openCover(context),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 50),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: highlighted
                        ? Border.all(
                            color: colors.accentOn(
                              colors.background,
                              minimum: 3.0,
                            ),
                            width: 2,
                          )
                        : Border.all(color: Colors.transparent, width: 2),
                    boxShadow: [
                      BoxShadow(
                        color: AppConstants.primaryBackground.withValues(
                          alpha: highlighted ? 0.4 : 0.6,
                        ),
                        blurRadius: highlighted ? 28 : 20,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: ListenableBuilder(
                      listenable: SettingsManager(),
                      builder: (context, _) {
                        final isBlurred = SettingsManager()
                            .blurredContentRatings
                            .contains(
                              widget.series.contentRating.toLowerCase(),
                            );
                        return WidgetUtils.networkImage(
                          url: widget.series.coverUrl,
                          height: widget.height,
                          width: widget.width,
                          fit: BoxFit.cover,
                          memCacheWidth: 400,
                          blurred: isBlurred,
                          placeholder: Container(color: colors.surfaceRaised),
                          errorWidget: Icon(
                            Icons.broken_image,
                            color: colors.textMuted,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openCover(BuildContext context) async {
    final imageUrl = widget.series.rawCoverUrl.isNotEmpty
        ? widget.series.rawCoverUrl
        : widget.series.coverUrl;
    if (imageUrl.isNotEmpty) {
      if (WidgetUtils.isRatingBlurred(widget.series.contentRating) &&
          !await confirmUnblur(context)) {
        return;
      }
      if (!context.mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => FullScreenImageScreen(
            imageUrls: [imageUrl],
            heroTag: widget.heroTagPrefix != null
                ? '${widget.heroTagPrefix}_${widget.series.id}'
                : 'series_cover_${widget.series.id}',
          ),
        ),
      );
    }
  }
}

/// A Hero can outlive the source's image widget while it is on the overlay.
/// Keep catalogue policy and the origin's authorization live for that frame.
class SeriesCoverFlight extends StatelessWidget {
  SeriesCoverFlight({super.key, required this.series})
    : _auth = getIt.isRegistered<ProfileAuthService>()
          ? getIt<ProfileAuthService>()
          : null {
    _identity = _readIdentity();
  }

  final Series series;
  final ProfileAuthService? _auth;
  late final (bool, int, int, int)? _identity;

  (bool, int, int, int)? _readIdentity() => switch (_auth) {
    final auth? => (
      auth.isLoggedIn,
      auth.sessionGeneration,
      auth.libraryAuthorizationGeneration,
      auth.stackAuthorizationGeneration,
    ),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final artwork = CatalogueSeriesView(
      series: series,
      builder: (_, current) => MbCover(
        url: current.coverUrl,
        width: double.infinity,
        height: double.infinity,
        memCacheWidth: 300,
        contentRating: current.contentRating,
      ),
    );
    final auth = _auth;
    if (auth == null) return artwork;
    return ListenableBuilder(
      listenable: auth,
      child: artwork,
      builder: (_, child) =>
          _readIdentity() == _identity ? child! : const SizedBox.shrink(),
    );
  }
}
