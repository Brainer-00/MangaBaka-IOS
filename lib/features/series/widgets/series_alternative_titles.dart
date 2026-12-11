import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mangabaka_app/core/motion/app_haptics.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

class SeriesCopyTitleButton extends StatelessWidget {
  const SeriesCopyTitleButton(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final translate = LocalizationService().translate;
    return IconButton(
      tooltip: translate('series_copy_title'),
      icon: const Icon(Icons.copy_outlined, size: 18),
      onPressed: () async {
        await Clipboard.setData(ClipboardData(text: title));
        await AppHaptics.selection();
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(translate('series_title_copied')),
              duration: const Duration(seconds: 1),
            ),
          );
        }
      },
    );
  }
}

class SeriesAlternativeTitles extends StatefulWidget {
  const SeriesAlternativeTitles({
    super.key,
    required this.series,
    required this.currentTitle,
  });

  final Series series;
  final String currentTitle;

  @override
  State<SeriesAlternativeTitles> createState() =>
      _SeriesAlternativeTitlesState();
}

class _SeriesAlternativeTitlesState extends State<SeriesAlternativeTitles> {
  bool _expanded = false;
  double? _expansionOffset;

  void _toggle(Duration duration) {
    final position = Scrollable.maybeOf(context)?.position;
    if (!_expanded) _expansionOffset = position?.pixels;
    setState(() => _expanded = !_expanded);
    if (!_expanded && duration == Duration.zero) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _restoreAnchor());
    }
  }

  void _restoreAnchor() {
    if (!mounted || _expanded || _expansionOffset == null) return;
    final position = Scrollable.maybeOf(context)?.position;
    final offset = _expansionOffset!;
    _expansionOffset = null;
    if (position == null || !position.hasContentDimensions) return;
    final target = offset.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (position.pixels == target) return;
    final duration = AppMotion.durationOf(context, AppMotion.base);
    if (duration == Duration.zero) {
      position.jumpTo(target);
    } else {
      position.animateTo(target, duration: duration, curve: AppMotion.enter);
    }
  }

  @override
  Widget build(BuildContext context) {
    final series = widget.series;
    final aliases =
        {series.nativeTitle, series.romanizedTitle, ...series.aliases}
          ..removeWhere(
            (alias) => alias.trim().isEmpty || alias == widget.currentTitle,
          );
    if (aliases.isEmpty) return const SizedBox.shrink();
    final translate = LocalizationService().translate;
    final labels = <String, Set<String>>{};
    for (final entry in series.titles) {
      if (entry.language != 'unknown') {
        labels.putIfAbsent(entry.text, () => {}).add(entry.language);
      }
    }
    final duration = AppMotion.durationOf(context, AppMotion.base);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          translate('series_alternative_titles'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        for (final alias in _expanded ? aliases : aliases.take(3))
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(alias),
                    if (labels[alias] case final languages?)
                      Text(
                        languages.map(_languageLabel).join(' · '),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              SeriesCopyTitleButton(alias),
            ],
          ),
        if (aliases.length > 3)
          TextButton(
            onPressed: () => _toggle(duration),
            child: Text(
              translate(
                _expanded
                    ? 'series_show_less_titles'
                    : 'series_show_more_titles',
              ),
            ),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: duration == Duration.zero
          ? content
          : AnimatedSize(
              alignment: Alignment.topCenter,
              duration: duration,
              curve: AppMotion.enter,
              onEnd: _restoreAnchor,
              child: content,
            ),
    );
  }

  String _languageLabel(String code) {
    final translate = LocalizationService().translate;
    final key = switch (code) {
      'en' ||
      'ja' ||
      'ko' ||
      'zh' ||
      'ja-latn' ||
      'ko-latn' ||
      'zh-latn' => 'series_language_$code',
      _ => null,
    };
    return key == null ? code : translate(key);
  }
}
