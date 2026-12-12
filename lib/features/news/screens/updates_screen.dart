import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/core/widgets/design/mb_screen_header.dart';
import 'package:mangabaka_app/core/widgets/design/mb_segmented_selector.dart';
import 'package:mangabaka_app/core/widgets/mb_pull_to_refresh.dart';
import 'package:mangabaka_app/features/news/models/news.dart';
import 'package:mangabaka_app/features/news/services/news_service.dart';
import 'package:mangabaka_app/features/news/widgets/updates_article_row.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/shared/widgets/sibling_tab_swipe.dart';

class UpdatesScreen extends StatefulWidget {
  const UpdatesScreen({super.key});

  static void open(BuildContext context) => Navigator.of(
    context,
  ).push(AppTransitions.hierarchy(context, const UpdatesScreen()));

  @override
  State<UpdatesScreen> createState() => _UpdatesScreenState();
}

class _UpdatesScreenState extends State<UpdatesScreen> {
  static const _types = [
    (null, 'all'),
    ('default', 'news'),
    ('review', 'updates_reviews'),
    ('releases', 'updates_releases'),
  ];
  int _index = 0;
  final _position = ValueNotifier<double>(0);

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  void _select(int index) {
    if (_index != index) setState(() => _index = index);
  }

  @override
  Widget build(BuildContext context) {
    final t = LocalizationService().translate;
    return Scaffold(
      appBar: mbScreenAppBar(title: t('updates')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(t('updates_caption')),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: MbSegmentedSelector(
                    labels: [for (final (_, label) in _types) t(label)],
                    alignment: AlignmentDirectional.centerStart,
                    selected: _index,
                    position: _position,
                    onChanged: _select,
                  ),
                ),
                Expanded(
                  child: SiblingTabSwipe.pages(
                    index: _index,
                    length: _types.length,
                    position: _position,
                    onChanged: _select,
                    pageBuilder: (context, index) {
                      final active = _index == index;
                      return TickerMode(
                        enabled: active,
                        child: _UpdatesCategory(
                          type: _types[index].$1,
                          active: active,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UpdatesCategory extends StatefulWidget {
  const _UpdatesCategory({required this.type, required this.active});

  final String? type;
  final bool active;

  @override
  State<_UpdatesCategory> createState() => _UpdatesCategoryState();
}

class _UpdatesCategoryState extends State<_UpdatesCategory>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final _news = getIt<NewsService>();
  final _settings = SettingsManager();
  final _scroll = ScrollController();
  final _articles = <String, News>{};
  Future<void>? _pending;
  bool _pendingReset = false;
  int _generation = 0;
  int? _nextPage = 1;
  bool _started = false;
  bool _failed = false;
  bool _refreshFailed = false;
  bool _sparse = false;
  bool _loading = false;
  bool _initial = true;
  late Set<String> _ratings;

  @override
  void initState() {
    super.initState();
    _ratings = ContentRatingFilter.allowed(_settings.contentPreferences);
    _settings.addListener(_policyChanged);
    _scroll.addListener(_paginate);
    if (widget.active) unawaited(_load(reset: true));
  }

  @override
  void didUpdateWidget(_UpdatesCategory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_started) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active && !_started) {
          unawaited(_load(reset: true));
        }
      });
    }
  }

  @override
  void dispose() {
    _settings.removeListener(_policyChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _policyChanged() {
    final allowed = ContentRatingFilter.allowed(_settings.contentPreferences);
    if (allowed.length == _ratings.length && allowed.containsAll(_ratings)) {
      setState(() {});
      return;
    }
    setState(() => _ratings = allowed);
    _restart();
  }

  void _restart() {
    _generation++;
    _pending = null;
    _started = false;
    setState(() {
      _articles.clear();
      _nextPage = 1;
      _failed = false;
      _refreshFailed = false;
      _sparse = false;
      _initial = true;
      _loading = false;
    });
    if (widget.active) unawaited(_load(reset: true));
  }

  void _paginate() {
    if (widget.active &&
        _started &&
        !_failed &&
        !_sparse &&
        _scroll.hasClients &&
        _scroll.position.extentAfter < 420) {
      unawaited(_load());
    }
  }

  Future<void> _load({bool reset = false, bool refresh = false}) {
    if (_pending case final pending?) {
      if (!reset || _pendingReset) return pending;
      // An explicit refresh supersedes an append. Its late result cannot
      // overwrite the new first page or clear the refresh's request.
      _generation++;
    }
    if (_nextPage == null && !reset) return Future.value();
    _started = true;
    _pendingReset = reset;
    setState(() => _loading = true);
    final generation = _generation;
    final type = widget.type;
    final ratings = _ratings;
    bool current() => mounted && generation == _generation;
    late final Future<void> task;
    task =
        () async {
          var page = reset ? 1 : _nextPage;
          final rows = <String, News>{};
          try {
            for (var i = 0; i < 4 && page != null && current(); i++) {
              final result = await _news.fetchUpdates(
                type: type,
                page: page,
                refresh: refresh,
              );
              if (!current()) return;
              for (final article in result.articles) {
                if (!reset && _articles.containsKey(article.id)) continue;
                final seen = <String>{};
                final allowed = article.series
                    .where(
                      (series) =>
                          series.state == 'active' &&
                          series.mergedWith == null &&
                          seen.add(series.id) &&
                          ratings.contains(series.contentRating),
                    )
                    .toList(growable: false);
                if (article.series.isNotEmpty && allowed.isEmpty) continue;
                rows.putIfAbsent(
                  article.id,
                  () => News(
                    id: article.id,
                    title: article.title,
                    url: article.url,
                    author: article.author,
                    source: article.source,
                    publishedAt: article.publishedAt,
                    series: allowed,
                    type: article.type,
                  ),
                );
              }
              page = result.nextPage;
              if (rows.isNotEmpty) break;
            }
            if (!current()) return;
            setState(() {
              if (reset && (rows.isNotEmpty || page == null)) _articles.clear();
              _articles.addAll(rows);
              _nextPage = page;
              _failed = false;
              _sparse = rows.isEmpty && page != null;
              _refreshFailed = false;
            });
          } catch (_) {
            if (current()) {
              setState(() {
                _failed = true;
                _sparse = false;
                _refreshFailed = reset;
              });
            }
          } finally {
            if (current()) {
              setState(() {
                _initial = false;
                _loading = false;
              });
            }
          }
        }().whenComplete(() {
          if (identical(_pending, task)) _pending = null;
        });
    return _pending = task;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final t = LocalizationService().translate;
    String date(News article) {
      final raw = DateTime.tryParse(article.publishedAt)?.toLocal();
      return raw == null
          ? t('updates_unknown_date')
          : MaterialLocalizations.of(context).formatFullDate(raw);
    }

    final rows = _articles.values.toList(growable: false);
    return MbPullToRefresh(
      onRefresh: () => _load(reset: true, refresh: true),
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount:
            rows.length +
            (_initial || _loading || _failed || _sparse || rows.isEmpty
                ? 1
                : 0),
        itemBuilder: (context, index) {
          if (index == rows.length) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: _initial || _loading
                    ? const CircularProgressIndicator()
                    : _failed
                    ? TextButton(
                        onPressed: () => _load(
                          reset: _refreshFailed,
                          refresh: _refreshFailed,
                        ),
                        child: Text(t('retry')),
                      )
                    : _sparse
                    ? TextButton(
                        onPressed: () => _load(),
                        child: Text(t('updates_continue')),
                      )
                    : Text(t('no_results')),
              ),
            );
          }
          final article = rows[index];
          final typeLabel = switch (article.type) {
            'review' => t('updates_reviews'),
            'releases' => t('updates_releases'),
            _ => t('news'),
          };
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (index == 0 || date(rows[index - 1]) != date(article))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
                  child: Text(
                    date(article),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              Semantics(
                label: typeLabel,
                child: UpdatesArticleRow(
                  key: ValueKey(article.id),
                  article: article,
                  typeLabel: typeLabel,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
