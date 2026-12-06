import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/quick_filter_pill.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';

String _text(String key) => LocalizationService().translate(key);

Set<String> blockedContentRatings(SearchFilters filters) =>
    ContentRatingFilter.blockedExplicit(
      SettingsManager().contentPreferences,
      included: filters.contentRating,
      excluded: filters.contentRatingNot,
    );

bool allRequestedRatingsBlocked(SearchFilters filters) =>
    blockedContentRatings(filters).isNotEmpty &&
    filters.allowedContent(SettingsManager().contentPreferences).isEmpty;

const contentRatingIcons = <String, IconData>{
  '': Icons.shield_outlined,
  'safe': Icons.verified_user_outlined,
  'suggestive': Icons.shield_outlined,
  'erotica': Icons.visibility_outlined,
  'pornographic': Icons.warning_amber_rounded,
};

class ContentRatingQuickMenu extends StatelessWidget {
  const ContentRatingQuickMenu({
    super.key,
    required this.filters,
    required this.onSelected,
  });

  final SearchFilters filters;
  final ValueChanged<SearchFilters> onSelected;

  @override
  Widget build(BuildContext context) {
    final options = {
      '': _text('any'),
      for (final rating in ContentRatingFilter.all)
        rating: _text('content_rating_$rating'),
    };
    final rating =
        filters.contentRatingNot.isNotEmpty || filters.contentRating.length > 1
        ? null
        : filters.contentRating.firstOrNull ?? '';
    return QuickFilterMenu<String>(
      label: rating == ''
          ? _text('content_rating')
          : options[rating] ?? _text('browse_custom_filter'),
      options: options,
      value: rating,
      defaultValue: '',
      icons: contentRatingIcons,
      onSelected: (value) => onSelected(
        filters.copyWith(
          contentRating: [if (value.isNotEmpty) value],
          contentRatingNot: [],
        ),
      ),
    );
  }
}

Future<bool> confirmRestrictedContent(
  BuildContext context,
  SearchFilters filters, {
  bool Function()? isCurrent,
}) async {
  final blocked = blockedContentRatings(filters);
  if (blocked.isEmpty) return true;
  final auth = getIt.isRegistered<ProfileAuthService>()
      ? getIt<ProfileAuthService>()
      : null;
  final session = auth?.sessionGeneration;
  final grant = auth?.libraryAuthorizationGeneration;
  bool current() =>
      context.mounted &&
      (isCurrent?.call() ?? true) &&
      session == auth?.sessionGeneration &&
      grant == auth?.libraryAuthorizationGeneration;
  final decision = await showDialog<bool>(
    context: context,
    animationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.shield_outlined),
      title: Text(_text('content_restricted_title')),
      content: Text(
        _text('content_restricted_confirm').replaceAll(
          '{ratings}',
          blocked.map((rating) => _text('content_rating_$rating')).join(', '),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(_text('content_restricted_decline')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(_text('content_restricted_enable')),
        ),
      ],
    ),
  );
  if (decision == null || !current()) return false;
  if (decision) {
    final settings = SettingsManager();
    final liveBlocked = blockedContentRatings(filters).intersection(blocked);
    if (liveBlocked.isNotEmpty) {
      await settings.setContentPreferences([
        ...settings.contentPreferences,
        ...liveBlocked,
      ]);
    }
  }
  return current();
}

class RestrictedContentNotice extends StatelessWidget {
  const RestrictedContentNotice({super.key, required this.filters});

  final SearchFilters filters;

  @override
  Widget build(BuildContext context) {
    final blocked = blockedContentRatings(filters);
    if (blocked.isEmpty) return const SizedBox.shrink();
    final names = blocked.map((rating) => _text('content_rating_$rating'));
    final allBlocked = allRequestedRatingsBlocked(filters);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (allBlocked) const Icon(Icons.visibility_off_outlined),
            if (allBlocked)
              Text(
                _text('content_restricted_heading'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            Text(
              _text(
                'content_restricted_notice',
              ).replaceAll('{ratings}', names.join(', ')),
              textAlign: TextAlign.center,
            ),
            TextButton(
              onPressed: () => confirmRestrictedContent(context, filters),
              child: Text(
                names.length == 1
                    ? _text(
                        'content_restricted_enable_rating',
                      ).replaceAll('{rating}', names.single)
                    : _text('content_restricted_enable'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
