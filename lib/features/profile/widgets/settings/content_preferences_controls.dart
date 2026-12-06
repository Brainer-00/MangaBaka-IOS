import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/widgets/filters/restricted_content_notice.dart';

class ContentPreferencesControls extends StatelessWidget {
  const ContentPreferencesControls({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = SettingsManager();
    final l10n = LocalizationService().translate;
    return ListenableBuilder(
      listenable: Listenable.merge([settings, LocalizationService()]),
      builder: (context, _) {
        final colors = context.colors;
        final selectedFill = colors.usesCanonicalYellow
            ? colors.accent
            : colors.accentOn(colors.background, minimum: 3.2);
        final included = ContentRatingFilter.allowed(
          settings.contentPreferences,
        );
        final blurred = settings.blurredContentRatings.toSet();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                const Spacer(),
                SizedBox(
                  width: 60,
                  child: Text(
                    l10n('content_include'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.text),
                  ),
                ),
                SizedBox(
                  width: 64,
                  child: Text(
                    l10n('content_blur'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.text),
                  ),
                ),
              ],
            ),
            for (final category in ContentRatingFilter.all)
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: context.colors.border),
                  ),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  child: Row(
                    children: [
                      Icon(
                        contentRatingIcons[category],
                        size: 21,
                        color: context.colors.textMuted,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          l10n('content_rating_$category'),
                          style: TextStyle(color: colors.text),
                        ),
                      ),
                      SizedBox(
                        width: 60,
                        child: Center(
                          child: Checkbox(
                            activeColor: selectedFill,
                            checkColor: MbPalette.readableOn(selectedFill),
                            semanticLabel:
                                '${l10n('content_include')} ${l10n('content_rating_$category')}',
                            value: included.contains(category),
                            onChanged:
                                included.length == 1 &&
                                    included.contains(category)
                                ? null
                                : (value) async {
                                    if (value == true &&
                                        const {
                                          'erotica',
                                          'pornographic',
                                        }.contains(category)) {
                                      final route = ModalRoute.of(context);
                                      await confirmRestrictedContent(
                                        context,
                                        SearchFilters(
                                          contentRating: [category],
                                        ),
                                        isCurrent: () =>
                                            route?.isCurrent ?? true,
                                      );
                                    } else {
                                      await settings.setContentPreferences([
                                        for (final item
                                            in ContentRatingFilter.all)
                                          if (item == category
                                              ? value == true
                                              : included.contains(item))
                                            item,
                                      ]);
                                    }
                                  },
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 64,
                        child: Semantics(
                          label:
                              '${l10n('content_blur')} ${l10n('content_rating_$category')}',
                          child: Center(
                            child: Switch(
                              value: blurred.contains(category),
                              onChanged: (value) =>
                                  settings.setBlurredContentRatings([
                                    for (final item in ContentRatingFilter.all)
                                      if (item == category
                                          ? value
                                          : blurred.contains(item))
                                        item,
                                  ]),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
