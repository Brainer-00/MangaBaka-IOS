import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/widgets/design/mb_browse_icon.dart';
import 'package:mangabaka_app/core/widgets/design/rating_star.dart';
import 'package:mangabaka_app/features/navigation/models/nav_destinations.dart';

/// Palette preview laid out like Home. The artwork is independent of the theme.
class ThemeMiniaturePreview extends StatelessWidget {
  const ThemeMiniaturePreview({super.key, required this.palette});

  final MbPalette palette;

  static const _recommendations = [
    ('Tokyo Ghoul', 'tokyo_ghoul', 85),
    ('Vinland Saga', 'vinland_saga', 89),
    ('Jujutsu Kaisen', 'jujutsu_kaisen', 81),
  ];

  String _t(String key) => LocalizationService().translate(key);

  TextStyle _style(double size, {bool heading = false, Color? color}) =>
      TextStyle(
        color: color ?? palette.text,
        fontSize: size,
        height: 1.2,
        fontWeight: heading ? FontWeight.w800 : FontWeight.w600,
        letterSpacing: heading ? .4 : 0,
      );

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: AspectRatio(
      aspectRatio: 160 / 328,
      child: DecoratedBox(
        key: const Key('appearance_preview_background'),
        decoration: BoxDecoration(
          color: palette.background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: palette.border),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(1),
            child: MediaQuery.withNoTextScaling(
              child: FittedBox(
                fit: BoxFit.fill,
                child: SizedBox(
                  width: 160,
                  height: 328,
                  child: Column(
                    children: [
                      SizedBox(
                        key: const Key('appearance_preview_header'),
                        height: 42,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          child: Row(
                            children: [
                              Icon(
                                Icons.newspaper,
                                size: 11,
                                color: palette.text,
                              ),
                              Expanded(
                                child: Center(
                                  child: Text(
                                    _t('home').toUpperCase(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: _style(9, heading: true),
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.settings_outlined,
                                size: 11,
                                color: palette.text,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 9),
                      _heading(
                        _t('recommendations_for_you'),
                        trailing: Icon(
                          Icons.arrow_forward,
                          size: 9,
                          color: palette.textMuted,
                        ),
                      ),
                      const SizedBox(height: 9),
                      _recommendationRail(),
                      const SizedBox(height: 15),
                      _heading(
                        _t('publishers'),
                        trailing: Icon(
                          Icons.arrow_forward,
                          size: 9,
                          color: palette.textMuted,
                        ),
                      ),
                      const SizedBox(height: 9),
                      _publisherRail(),
                      const SizedBox(height: 11),
                      _heading(
                        _t('home_top_in'),
                        trailing: Row(
                          spacing: 2,
                          children: [
                            Icon(
                              Icons.refresh,
                              size: 8,
                              color: palette.accentForeground,
                            ),
                            Text(
                              _t('home_top_in_refresh'),
                              style: _style(
                                5.7,
                                color: palette.accentForeground,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      _topRail(),
                      _navigation(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _heading(String title, {required Widget trailing}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 9),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _style(6.5, heading: true),
          ),
        ),
        trailing,
      ],
    ),
  );

  Widget _recommendationRail() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 9),
    child: Row(
      spacing: 5,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (title, asset, score) in _recommendations)
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  key: asset == 'tokyo_ghoul'
                      ? const Key('appearance_preview_cover')
                      : null,
                  height: 66,
                  width: double.infinity,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: palette.surfaceRaised,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Image.asset(
                    'assets/branding/eirenyu/runtime/appearance_$asset.png',
                    fit: BoxFit.cover,
                    cacheWidth: 144,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  title,
                  style: _style(4.9),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Row(
                  spacing: 2,
                  children: [
                    const RatingStar(icon: Icons.star_border_rounded, size: 6),
                    Text('$score', style: _style(4.7)),
                  ],
                ),
              ],
            ),
          ),
      ],
    ),
  );

  Widget _publisherRail() => SizedBox(
    key: const Key('appearance_preview_publishers'),
    height: 61,
    child: ClipRect(
      child: OverflowBox(
        alignment: AlignmentDirectional.centerStart,
        maxWidth: 197,
        minWidth: 197,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 9),
          child: Row(
            spacing: 6,
            children: [
              for (var index = 0; index < 3; index++)
                Container(
                  width: 57,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _skeleton(double.infinity, 29, 4),
                      const SizedBox(height: 6),
                      _skeleton(34, 4, 2),
                      const SizedBox(height: 4),
                      _skeleton(24, 3, 2),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _topRail() => ClipRect(
    child: SizedBox(
      height: 19,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9),
        child: Row(
          spacing: 5,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var index = 0; index < 3; index++)
              Expanded(child: _skeleton(double.infinity, 16, 5)),
          ],
        ),
      ),
    ),
  );

  Widget _skeleton(double width, double height, double radius) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: palette.surfaceRaised,
      borderRadius: BorderRadius.circular(radius),
    ),
  );

  Widget _navigation() => Container(
    key: const Key('appearance_preview_navigation'),
    height: 36,
    color: palette.background,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        Container(
          key: const Key('appearance_preview_active_nav'),
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: palette.accent,
            shape: BoxShape.circle,
          ),
          child: Icon(
            navItems.first.selectedIcon,
            size: 11,
            color: palette.onAccent,
          ),
        ),
        for (final item in navItems.skip(1))
          if (item.labelKey == 'browse')
            MbBrowseIcon(color: palette.textMuted, size: 11)
          else
            Icon(item.icon, size: 11, color: palette.textMuted),
      ],
    ),
  );
}
