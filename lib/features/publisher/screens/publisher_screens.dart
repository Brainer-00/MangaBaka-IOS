import 'package:mangabaka_app/core/theme/catalogue_chart_colors.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/di/service_locator.dart';
import '../../../core/localization/localization_service.dart';
import '../../../core/settings/settings_manager.dart';
import '../../../core/theme/eirenyu_palette.dart';
import '../../../core/theme/theme_context.dart';
import '../../../core/utils/content_rating_filter.dart';
import '../../../core/utils/external_url_launcher.dart';
import '../../../core/utils/widget_utils.dart';
import '../../../core/widgets/design/mb_pill.dart';
import '../../../core/widgets/design/mb_screen_header.dart';
import '../../../shared/transitions/app_transitions.dart';
import '../../../shared/widgets/floating_search_action.dart';
import '../../../shared/widgets/scroll_to_top_action.dart';
import '../../../shared/widgets/seamless_pagination.dart';
import '../../../shared/widgets/sibling_tab_swipe.dart';
import '../../../core/widgets/design/mb_segmented_selector.dart';
import '../../browse/models/search_filters.dart';
import '../../browse/models/sort_options.dart';
import '../../browse/widgets/filters/quick_filter_pill.dart';
import '../../browse/widgets/filters/restricted_content_notice.dart';
import '../../browse/widgets/filters/search_filter_details_section.dart'
    show filterLanguageLabel;
import '../../browse/widgets/results/browse_results_list.dart';
import '../../browse/widgets/search/search_filter_sheet_launcher.dart';
import '../../home/widgets/home_rail.dart';
import '../../series/models/series.dart';
import '../../series/screens/series_detail_screen.dart';
import '../../series/services/metadata_service.dart';
import '../../stacks/stack_controller.dart';
import '../../stacks/stack_models.dart';
import '../../stacks/stack_service.dart';
import '../../stacks/stack_ui.dart';
import '../models/publisher_discovery.dart';
import '../services/publisher_discovery_service.dart';

part 'publisher_detail_page.dart';
part 'publisher_series_page.dart';
part 'publisher_info.dart';

String _t(String key) => LocalizationService().translate(key);
String _number(num value) => NumberFormat.decimalPattern().format(value);

void _openPublisher(
  BuildContext context,
  PublisherCard card,
  PublisherDiscoveryService service,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => PublisherDetailPage(card: card, service: service),
  ),
);

class PublisherHomeRail extends StatelessWidget {
  const PublisherHomeRail({
    super.key,
    required this.service,
    required this.items,
    required this.loading,
    required this.failed,
    required this.onRetry,
  });

  final PublisherDiscoveryService service;
  final List<PublisherCard> items;
  final bool loading;
  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final height = _PublisherTile.height(context, vertical: true);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MbSectionHeader(
            title: _t('publishers'),
            onAction: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => PublisherDirectory(service: service),
              ),
            ),
          ),
          if (failed)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppConstants.horizontalPadding,
              ),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _t(
                      items.isEmpty
                          ? 'failed_to_load'
                          : 'home_showing_saved_results',
                    ),
                  ),
                  TextButton(onPressed: onRetry, child: Text(_t('retry'))),
                ],
              ),
            ),
          if (items.isEmpty && !loading && !failed)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppConstants.horizontalPadding,
              ),
              child: Text(_t('no_results')),
            ),
          if (items.isNotEmpty || loading)
            SizedBox(
              height: height,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppConstants.horizontalPadding,
                ),
                itemCount: items.isEmpty ? 4 : items.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) => SizedBox(
                  width: 150,
                  child: items.isEmpty
                      ? const _PublisherTileSkeleton()
                      : _PublisherTile(
                          items[index],
                          service: service,
                          vertical: true,
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PublisherTileSkeleton extends StatelessWidget {
  const _PublisherTileSkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget block(double width, double height, double radius) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
    return ExcludeSemantics(
      child: Material(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(_PublisherTile._padding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              block(double.infinity, _PublisherTile._logoHeight, 9),
              const SizedBox(height: _PublisherTile._logoGap),
              block(86, 9, 4),
              const SizedBox(height: 7),
              block(54, 7, 4),
            ],
          ),
        ),
      ),
    );
  }
}

class PublisherLogo extends StatelessWidget {
  const PublisherLogo(
    this.card, {
    super.key,
    required this.width,
    required this.height,
  });
  final PublisherCard card;
  final double width;
  final double height;

  String _imageUrl(Uri? url) {
    if (url == null) return '';
    // MangaBaka returns sanitized SVGs as the raw URL at every size. Its
    // image CDN can rasterize these same public publisher logos for Flutter.
    if (url.host == 'uploads.mangabaka.org' &&
        url.path.startsWith('/publisher-logo/') &&
        url.path.endsWith('.svg')) {
      final source = base64Url
          .encode(utf8.encode(url.toString()))
          .replaceAll('=', '');
      return 'https://cdn.mangabaka.dev/imgproxy/plain/x150@1/$source.webp';
    }
    return url.toString();
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      Icons.business_outlined,
      color: context.colors.textMuted,
    );
    final image = _imageUrl(card.logo);
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            // A neutral midtone gives transparent white and black marks contrast.
            color: image.isEmpty
                ? context.colors.surfaceRaised
                : const Color(0xff767676),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: context.colors.textMuted.withValues(alpha: .22),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: WidgetUtils.networkImage(
              url: image,
              fit: BoxFit.contain,
              errorWidget: fallback,
            ),
          ),
        ),
      ),
    );
  }
}

class _PublisherTile extends StatelessWidget {
  const _PublisherTile(
    this.card, {
    required this.service,
    this.vertical = false,
  });
  final PublisherCard card;
  final PublisherDiscoveryService service;
  final bool vertical;

  static const _padding = 9.0;
  static const _logoHeight = 77.0;
  static const _logoGap = 7.0;

  static double height(BuildContext context, {required bool vertical}) {
    final theme = Theme.of(context).textTheme;
    double lineHeight(TextStyle? style) {
      final text = TextPainter(
        text: TextSpan(text: 'Ag', style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final height = text.height.ceilToDouble();
      text.dispose();
      return height;
    }

    final label =
        2 * lineHeight(theme.titleSmall) + lineHeight(theme.bodySmall);
    final body = vertical
        ? _logoHeight + _logoGap + label
        : math.max(56.0, label);
    return 2 * _padding + body + 4;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          card.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.titleSmall,
        ),
        if (card.seriesCount case final count?)
          Text(
            _t('stack_series_count').replaceAll('{count}', _number(count)),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.bodySmall,
          ),
      ],
    );
    return Material(
      color: context.colors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _openPublisher(context, card, service),
        child: Padding(
          padding: const EdgeInsets.all(_padding),
          child: vertical
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PublisherLogo(card, width: double.infinity, height: 77),
                    const SizedBox(height: _logoGap),
                    label,
                  ],
                )
              : Row(
                  children: [
                    PublisherLogo(card, width: 56, height: 56),
                    const SizedBox(width: 12),
                    Expanded(child: label),
                    const Icon(Icons.chevron_right, size: 18),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Owns a single search/filter generation. The request builder always
/// reconstructs continuation requests with the current query and scope.
class _PublisherResults<T> extends ChangeNotifier {
  final items = <Object, T>{};
  int generation = 0;
  int? next = 1;
  int? total;
  bool loading = true;
  bool failed = false;
  Timer? _debounce;
  int? _loadingGeneration;
  bool _disposed = false;
  bool get debouncing => _debounce?.isActive == true;

  void restart(VoidCallback load, {bool debounce = false}) {
    _debounce?.cancel();
    generation++;
    items.clear();
    next = 1;
    total = null;
    loading = true;
    failed = false;
    notifyListeners();
    if (debounce) {
      _debounce = Timer(const Duration(milliseconds: 325), load);
    } else {
      load();
    }
  }

  Future<void> fetch(
    Future<PublisherPage<T>> Function(int page) request,
    Object Function(T) id,
  ) async {
    final page = next;
    if (_disposed || page == null || _loadingGeneration == generation) return;
    _debounce?.cancel();
    final current = generation;
    _loadingGeneration = current;
    loading = true;
    failed = false;
    notifyListeners();
    try {
      final data = await request(page);
      if (_disposed || generation != current) return;
      for (final item in data.items) {
        items.putIfAbsent(id(item), () => item);
      }
      total = data.total;
      next = data.nextPage;
    } catch (_) {
      if (_disposed || generation != current) return;
      failed = true;
    } finally {
      if (!_disposed && generation == current) {
        _loadingGeneration = null;
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    super.dispose();
  }
}

class PublisherDirectory extends StatefulWidget {
  const PublisherDirectory({super.key, required this.service});
  final PublisherDiscoveryService service;

  @override
  State<PublisherDirectory> createState() => _PublisherDirectoryState();
}

class _PublisherDirectoryState extends State<PublisherDirectory> {
  final _scroll = ScrollController();
  final _search = FloatingSearchController();
  final _results = _PublisherResults<PublisherCard>();
  var _sort = PublisherSort.most;
  var _language = '';
  Set<String> _languages = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_fetch());
  }

  Future<void> _fetch() => _results.fetch(
    (page) => widget.service.directory(
      query: _search.query.text,
      languages: _languages,
      sort: _sort,
      page: page,
    ),
    (item) => item.id,
  );

  void _restart({bool debounce = false}) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _results.restart(_fetch, debounce: debounce);
  }

  static const _principalLanguages = {
    '': 'All',
    'en': 'English',
    'ja': 'Japanese',
    'ko': 'Korean',
    'zh': 'Chinese',
    'other': 'Other',
  };

  Future<void> _selectLanguage(String language) async {
    if (language == 'other') {
      final result = await showDialog<Set<String>>(
        context: context,
        builder: (_) => _OtherPublisherLanguages(
          selected: _language == 'other' ? _languages : const {},
        ),
      );
      if (!mounted || result == null || result.isEmpty) return;
      _languages = result;
    } else {
      _languages = switch (language) {
        '' => const {},
        'zh' => PublisherDiscoveryService.chineseLanguages,
        'ja' => const {'ja', 'ja-Latn'},
        'ko' => const {'ko', 'ko-Latn'},
        _ => {language},
      };
    }
    _language = language;
    _restart();
  }

  @override
  void dispose() {
    _results.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: mbScreenAppBar(title: _t('publishers')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge([_results, _search]),
        builder: (context, _) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_search.visible)
                    TextField(
                      controller: _search.query,
                      focusNode: _search.focus,
                      textInputAction: TextInputAction.search,
                      inputFormatters: [LengthLimitingTextInputFormatter(200)],
                      onChanged: (_) => _restart(debounce: true),
                      onSubmitted: (_) {
                        if (_results.debouncing) unawaited(_fetch());
                      },
                      decoration: const InputDecoration(
                        hintText: 'Search publishers or aliases',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  MbPillStrip(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    pills: [
                      QuickFilterMenu(
                        label: _language.isEmpty
                            ? 'Language'
                            : _principalLanguages[_language]!,
                        value: _language,
                        options: _principalLanguages,
                        active: _language.isNotEmpty,
                        onSelected: _selectLanguage,
                      ),
                      QuickFilterMenu(
                        label: _sort.label,
                        value: _sort,
                        options: {
                          for (final sort in PublisherSort.values)
                            sort: sort.label,
                        },
                        active: _sort != PublisherSort.most,
                        onSelected: (value) {
                          if (_sort == value) return;
                          _sort = value;
                          _restart();
                        },
                      ),
                    ],
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ClearFiltersAction(
                      active:
                          _language.isNotEmpty || _sort != PublisherSort.most,
                      onPressed: () {
                        _sort = PublisherSort.most;
                        if (_language.isNotEmpty) {
                          _selectLanguage('');
                        } else {
                          _restart();
                        }
                      },
                    ),
                  ),
                  if (_results.total case final total?)
                    Text(
                      total == 1
                          ? '1 publisher'
                          : '${_number(total)} publishers',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (_results.failed)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(
                        onPressed: _fetch,
                        child: Text(_t('retry')),
                      ),
                    ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ScrollToTopViewport(
                          controller: _scroll,
                          minimumWidth: 160,
                          child: NotificationListener<ScrollNotification>(
                            onNotification: _search.handleResultsScroll,
                            child: SeamlessPagination(
                              key: ValueKey(_results.generation),
                              controller: _scroll,
                              ready:
                                  !_results.loading &&
                                  !_results.failed &&
                                  _results.next != null,
                              nextPage: _results.next,
                              itemCount: _results.items.length,
                              onNext: _fetch,
                              child: _directoryItems(),
                            ),
                          ),
                        ),
                        PositionedDirectional(
                          end: 0,
                          bottom: FloatingSearchAction.margin,
                          child: FloatingSearchAction(
                            active: _search.visible,
                            onPressed: () {
                              if (_search.toggle()) _restart();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _directoryItems() {
    final items = _results.items.values.toList();
    if (items.isEmpty) return _emptyResults(_scroll, _results);
    return LayoutBuilder(
      builder: (context, bounds) {
        final columns = (bounds.maxWidth / 255).floor().clamp(1, 4);
        return GridView.builder(
          controller: _scroll,
          padding: const EdgeInsets.only(top: 8, bottom: 78),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: _PublisherTile.height(context, vertical: false),
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) =>
              _PublisherTile(items[index], service: widget.service),
        );
      },
    );
  }
}

Widget _emptyResults<T>(
  ScrollController scroll,
  _PublisherResults<T> results,
) => LayoutBuilder(
  builder: (_, bounds) => SingleChildScrollView(
    controller: scroll,
    child: SizedBox(
      height: bounds.maxHeight,
      child: Center(
        child: results.loading && results.next == 1
            ? const CircularProgressIndicator()
            : Text(_t(results.failed ? 'failed_to_load' : 'no_results')),
      ),
    ),
  ),
);

class _OtherPublisherLanguages extends StatefulWidget {
  const _OtherPublisherLanguages({required this.selected});
  final Set<String> selected;

  @override
  State<_OtherPublisherLanguages> createState() =>
      _OtherPublisherLanguagesState();
}

class _OtherPublisherLanguagesState extends State<_OtherPublisherLanguages> {
  late final _selected = {...widget.selected};
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final options =
        PublisherDiscoveryService.supportedLanguages
            .difference({
              'en',
              'ja',
              'ja-Latn',
              'ko',
              'ko-Latn',
              'unknown',
              ...PublisherDiscoveryService.chineseLanguages,
            })
            .where(
              (code) =>
                  code.toLowerCase().contains(_query) ||
                  _languageName(code).toLowerCase().contains(_query),
            )
            .toList()
          ..sort((a, b) => _languageName(a).compareTo(_languageName(b)));

    return AlertDialog(
      title: const Text('Other languages'),
      content: SizedBox(
        width: 380,
        height: 380,
        child: Column(
          children: [
            TextField(
              decoration: const InputDecoration(hintText: 'Search languages'),
              onChanged: (value) =>
                  setState(() => _query = value.trim().toLowerCase()),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final code = options[index];
                  return CheckboxListTile(
                    title: Text(_languageName(code)),
                    subtitle: Text(code),
                    value: _selected.contains(code),
                    onChanged: (selected) => setState(() {
                      if (selected == true) {
                        _selected.add(code);
                      } else {
                        _selected.remove(code);
                      }
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_t('cancel')),
        ),
        FilledButton(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.pop(context, _selected),
          child: Text(_t('apply')),
        ),
      ],
    );
  }
}
