import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/features/browse/controllers/mix_controller.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/services/mix_service.dart';
import 'package:mangabaka_app/features/browse/utils/browse_helpers.dart';
import 'package:mangabaka_app/features/browse/widgets/mix/mix_seed_chip.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/shared/widgets/seamless_pagination.dart';

class MixSeedPicker extends StatefulWidget {
  const MixSeedPicker({super.key, required this.mix});

  final MixController mix;

  @override
  State<MixSeedPicker> createState() => _MixSeedPickerState();
}

class _MixSeedPickerState extends State<MixSeedPicker> {
  final _search = getIt<SeriesSearchService>();
  final _settings = SettingsManager();
  final _l10n = LocalizationService();
  final _field = TextEditingController();
  final _scroll = ScrollController();
  final _results = <String, Series>{};
  late Set<String> _ratings;
  Timer? _debounce;
  String _query = '';
  int _generation = 0;
  int? _next;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _ratings = ContentRatingFilter.allowed(_settings.contentPreferences);
    _settings.addListener(_settingsChanged);
  }

  void _settingsChanged() {
    final ratings = ContentRatingFilter.allowed(_settings.contentPreferences);
    if (ratings.length == _ratings.length && ratings.containsAll(_ratings)) {
      return;
    }
    _ratings = ratings;
    _replace(_query);
  }

  void _replace(String input) {
    _debounce?.cancel();
    _generation++;
    _query = input.trim();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _results.clear();
      _failed = false;
      _next = _query.isEmpty ? null : 1;
      _loading = _next != null;
    });
    if (_next != null) {
      _debounce = Timer(const Duration(milliseconds: 250), () {
        _loading = false;
        unawaited(_load());
      });
    }
  }

  Future<void> _load() async {
    final page = _next;
    if (_loading || page == null) return;
    final generation = _generation;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final result = await _search.searchCatalogue(
        query: _query,
        filters: SearchFilters(),
        sortBy: 'relevance_desc',
        page: page,
        allowedRatings: _ratings,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        for (final series in result.items) {
          if (series.mergedWith == null &&
              (series.state.isEmpty || series.state == 'active') &&
              _ratings.contains(series.contentRating)) {
            _results.putIfAbsent(series.id, () => series);
          }
        }
        _next = result.nextPage;
      });
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _failed = true);
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _settings.removeListener(_settingsChanged);
    _field.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.mix,
    builder: (context, _) {
      final items = _query.isEmpty
          ? widget.mix.seedSuggestions
                .map(BrowseHelpers.convertAutocompleteToSeries)
                .toList()
          : _results.values.toList();
      return Scaffold(
        appBar: AppBar(
          title: Text(_l10n.translate('mix_add_seed')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_l10n.translate('mix_picker_done')),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    widget.mix.atSeedLimit
                        ? _l10n
                              .translate('mix_seed_limit')
                              .replaceAll('{count}', '${MixService.maxSeeds}')
                        : '${widget.mix.seeds.length} / ${MixService.maxSeeds}',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ),
              if (widget.mix.seeds.isNotEmpty)
                SingleChildScrollView(
                  key: const PageStorageKey('mix-picker-selected-seeds'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                  child: Row(
                    children: [
                      for (final seed in widget.mix.seeds)
                        MixSeedChip(
                          key: ValueKey('mix-picker-seed-${seed.id}'),
                          seed: seed,
                          onRemove: () => widget.mix.removeSeed(seed),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: TextField(
                  controller: _field,
                  textInputAction: TextInputAction.search,
                  onChanged: _replace,
                  onSubmitted: (_) => FocusScope.of(context).unfocus(),
                  decoration: InputDecoration(
                    hintText: _l10n.translate('mix_seed_search_hint'),
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(
                      onPressed: () {
                        _field.clear();
                        _replace('');
                      },
                      tooltip: _l10n.translate('clear_search'),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                ),
              ),
              if (_loading && items.isEmpty)
                const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: SeamlessPagination(
                  key: ValueKey(_generation),
                  controller: _scroll,
                  ready: !_loading && !_failed,
                  nextPage: _next,
                  itemCount: items.length,
                  onNext: _load,
                  child: ListView.builder(
                    controller: _scroll,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: items.isEmpty || _failed
                        ? items.length + 1
                        : items.length,
                    itemBuilder: (context, index) {
                      if (index == items.length) {
                        if (_failed) {
                          return Center(
                            child: TextButton(
                              onPressed: _load,
                              child: Text(_l10n.translate('retry')),
                            ),
                          );
                        }
                        if (_loading || _next != null) {
                          return const SizedBox.shrink();
                        }
                        return ListTile(
                          title: Text(
                            _l10n.translate(
                              _query.isEmpty
                                  ? 'mix_picker_prompt'
                                  : 'no_results',
                            ),
                          ),
                        );
                      }
                      final item = items[index];
                      return CatalogueSeriesView(
                        key: ValueKey(item.id),
                        series: item,
                        builder: (context, series) {
                          final id = int.tryParse(series.id);
                          final selected = id != null && widget.mix.isSeed(id);
                          final enabled =
                              id != null &&
                              !selected &&
                              !widget.mix.atSeedLimit;
                          final metadata = [
                            if (series.type.isNotEmpty)
                              _l10n.translate('type_${series.type}'),
                            if (series.year.isNotEmpty && series.year != '0')
                              series.year,
                          ];
                          return ListTile(
                            key: ValueKey(series.id),
                            enabled: selected || enabled,
                            selected: selected,
                            leading: MbCover(
                              url: series.coverUrl,
                              contentRating: series.contentRating,
                              width: 36,
                              height: 50,
                              radius: 5,
                              memCacheWidth: 80,
                            ),
                            title: Text(series.preferredTitle),
                            subtitle: metadata.isEmpty
                                ? null
                                : Text(metadata.join(' · ')),
                            trailing: TweenAnimationBuilder<double>(
                              tween: Tween(end: selected ? 1 : 0),
                              duration: AppMotion.durationOf(
                                context,
                                AppMotion.fast,
                              ),
                              curve: AppMotion.enter,
                              builder: (context, value, _) => SizedBox.square(
                                dimension: 24,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Opacity(
                                      opacity: 1 - value,
                                      child: Icon(
                                        Icons.add_circle_outline,
                                        color: enabled || selected
                                            ? context.colors.textMuted
                                            : Theme.of(context).disabledColor,
                                      ),
                                    ),
                                    Opacity(
                                      opacity: value,
                                      child: Icon(
                                        Icons.check_circle_outline,
                                        color: context.colors.accentOn(
                                          context.colors.background,
                                          minimum: 3,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            onTap: enabled
                                ? () => widget.mix.addSeed(series)
                                : null,
                          );
                        },
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
