import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/settings/settings_enums.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

class ListStylePreviewThumbnails extends StatelessWidget {
  final AppListStyle style;

  const ListStylePreviewThumbnails({super.key, required this.style});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: SettingsManager(),
    builder: (context, _) => _preview(context),
  );

  Widget _preview(BuildContext context) {
    switch (style) {
      case AppListStyle.comfortable:
        return _buildComfortable(context);
      case AppListStyle.compact:
        return _buildComfortable(context);
      case AppListStyle.minimalList:
        return _buildMinimal(context);
      case AppListStyle.coverOnlyGrid:
        return _buildCoverOnlyGrid(context);
      case AppListStyle.compactGrid:
        return _buildCompactGrid(context);
    }
  }

  Widget _buildComfortable(BuildContext context) {
    return ListView(
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      children: List.generate(
        5,
        (index) => Container(
          margin: const EdgeInsets.only(bottom: 5),
          height: 25,
          decoration: BoxDecoration(
            color: context.colors.surface,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(
              color: context.colors.border.withValues(alpha: 0.1),
              width: 0.5,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 18,
                height: double.infinity,
                decoration: BoxDecoration(
                  color: context.colors.surfaceRaised,
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(3),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _titleWithRating(context, 24),
                    const SizedBox(height: 3),
                    Container(
                      width: 22,
                      height: 2,
                      decoration: BoxDecoration(
                        color: context.colors.accent.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ],
                ),
              ),
              if (SettingsManager().showQuickProgress) _increment(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMinimal(BuildContext context) {
    return ListView(
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      children: List.generate(
        8,
        (index) => Container(
          margin: const EdgeInsets.only(bottom: 3),
          height: 16,
          decoration: BoxDecoration(
            color: context.colors.surface,
            borderRadius: BorderRadius.circular(2),
            border: Border.all(
              color: context.colors.border.withValues(alpha: 0.1),
              width: 0.5,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 12,
                height: double.infinity,
                decoration: BoxDecoration(
                  color: context.colors.surfaceRaised,
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(2),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(child: _titleWithRating(context, 30)),
              if (SettingsManager().showQuickProgress) _increment(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _increment(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 3),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.accent,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
        child: Text(
          '+1',
          style: TextStyle(
            color: context.colors.onAccent,
            height: 1,
            fontSize: 5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );

  Widget _buildCoverOnlyGrid(BuildContext context) {
    return GridView.count(
      crossAxisCount: 3,
      mainAxisSpacing: 4,
      crossAxisSpacing: 4,
      childAspectRatio: 0.7,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      children: List.generate(
        12,
        (index) => Container(
          decoration: BoxDecoration(
            color: context.colors.surface,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(
              color: context.colors.border.withValues(alpha: 0.1),
              width: 0.5,
            ),
          ),
          child: _cover(context),
        ),
      ),
    );
  }

  Widget _buildCompactGrid(BuildContext context) {
    return GridView.count(
      crossAxisCount: 3,
      mainAxisSpacing: 4,
      crossAxisSpacing: 4,
      childAspectRatio: 0.62,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      children: List.generate(
        12,
        (index) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: context.colors.surface,
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(
                    color: context.colors.border.withValues(alpha: 0.1),
                    width: 0.5,
                  ),
                ),
                child: _cover(context),
              ),
            ),
            const SizedBox(height: 3),
            Center(
              child: Container(
                width: 16,
                height: 2,
                decoration: BoxDecoration(
                  color: context.colors.textMuted.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _titleWithRating(BuildContext context, double width) => Row(
    children: [
      Container(
        width: width,
        height: 3,
        decoration: BoxDecoration(
          color: context.colors.textMuted.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(1.5),
        ),
      ),
      const SizedBox(width: 3),
      const Icon(Icons.star_rounded, size: 7, color: AppConstants.starColor),
    ],
  );

  Widget _cover(BuildContext context) => ColoredBox(
    color: context.colors.surfaceRaised,
    child: Align(
      alignment: AlignmentDirectional.bottomStart,
      child: const Padding(
        padding: EdgeInsets.all(2),
        child: Icon(Icons.star_rounded, size: 7, color: AppConstants.starColor),
      ),
    ),
  );
}
