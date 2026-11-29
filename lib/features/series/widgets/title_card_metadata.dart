import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/design/rating_star.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

typedef TitleCardTrackingState = ({LibraryEntry? entry, bool absenceVerified});

/// Keeps each card's watch bound to one verified Library lease and series ID.
class TitleCardTracking extends StatefulWidget {
  const TitleCardTracking({
    super.key,
    required this.seriesId,
    required this.builder,
    this.fallbackEntry,
  });

  final String seriesId;
  final (LibraryCardBinding, LibraryEntry)? fallbackEntry;
  final Widget Function(BuildContext, TitleCardTrackingState) builder;

  @override
  State<TitleCardTracking> createState() => _TitleCardTrackingState();
}

class _TitleCardTrackingState extends State<TitleCardTracking> {
  late final ProfileAuthService? _auth =
      getIt.isRegistered<ProfileAuthService>()
      ? getIt<ProfileAuthService>()
      : null;
  late final LibraryService? _library = getIt.isRegistered<LibraryService>()
      ? getIt<LibraryService>()
      : null;
  LibraryCardBinding? _binding;
  LibraryCardBinding? get _currentBinding =>
      _library == null ? null : libraryCardBinding(_auth);
  bool _signedIn = false;
  Stream<LibraryCardSnapshot?>? _stream;

  @override
  void initState() {
    super.initState();
    _auth?.addListener(_authChanged);
    _bind();
  }

  void _bind() {
    _binding = _currentBinding;
    _signedIn = _auth?.isLoggedIn ?? false;
    _stream = _binding != null
        ? _library?.watchCardEntryFromDb(widget.seriesId)
        : null;
  }

  void _authChanged() {
    if (_binding == _currentBinding &&
        _signedIn == (_auth?.isLoggedIn ?? false)) {
      return;
    }
    setState(_bind);
  }

  @override
  void didUpdateWidget(TitleCardTracking oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seriesId != widget.seriesId) _bind();
  }

  @override
  void dispose() {
    _auth?.removeListener(_authChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stream = _stream;
    if (stream == null) {
      return widget.builder(context, (
        entry: null,
        absenceVerified: !_signedIn,
      ));
    }
    return StreamBuilder<LibraryCardSnapshot?>(
      key: ObjectKey(stream),
      stream: stream,
      builder: (context, snapshot) {
        final live = _binding == _currentBinding;
        final fallback = widget.fallbackEntry;
        final waiting = snapshot.connectionState == ConnectionState.waiting;
        final entry = live && !snapshot.hasError
            ? snapshot.data?.entry ??
                  (waiting && fallback != null && fallback.$1 == _binding
                      ? fallback.$2
                      : null)
            : null;
        return widget.builder(context, (
          entry: entry,
          absenceVerified:
              live &&
              !snapshot.hasError &&
              snapshot.connectionState == ConnectionState.active &&
              snapshot.data != null &&
              entry == null,
        ));
      },
    );
  }
}

class TitleCardRating extends StatelessWidget {
  const TitleCardRating({
    super.key,
    required this.series,
    required this.tracking,
    this.fontSize = 11,
  });

  final Series series;
  final TitleCardTrackingState tracking;
  final double fontSize;

  double? get value {
    final entry = tracking.entry;
    if (entry != null) return entry.rating?.toDouble();
    return tracking.absenceVerified ? double.tryParse(series.rating) : null;
  }

  @override
  Widget build(BuildContext context) {
    final score = value;
    if (score == null || !score.isFinite || score < 0 || score > 100) {
      return const SizedBox.shrink();
    }
    final personal = tracking.entry != null;
    final number = score.toStringAsFixed(0);
    final label = LocalizationService().translate(
      personal ? 'card_personal_rating' : 'card_community_rating',
    );
    return Semantics(
      label: '$label, $number',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RatingStar(
            size: fontSize + 4,
            icon: personal ? Icons.star_rounded : Icons.star_border_rounded,
          ),
          const SizedBox(width: 3),
          Text(
            number,
            style: AppTypography.sans(
              fontSize: fontSize,
              color: context.colors.text,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class TitleCardRatingBadge extends StatelessWidget {
  const TitleCardRatingBadge({super.key, required this.rating});

  final TitleCardRating rating;

  @override
  Widget build(BuildContext context) => rating.value == null
      ? const SizedBox.shrink()
      : DecoratedBox(
          decoration: BoxDecoration(
            color: context.colors.surfaceRaised,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: FittedBox(fit: BoxFit.scaleDown, child: rating),
          ),
        );
}
