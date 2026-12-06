import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
import 'dart:async';

import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/publisher/screens/publisher_screens.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_discovery_service.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/features/profile/services/owner_profile_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

String _t(String key) => LocalizationService().translate(key);

class ProfileActivityTile extends StatelessWidget {
  const ProfileActivityTile({
    super.key,
    required this.card,
    required this.open,
    this.seriesFiltered = false,
  });

  final ActivityCard card;
  final ValueChanged<Series> open;
  final bool seriesFiltered;

  String _state(String? state) =>
      state == null || state.isEmpty ? _t('status_unknown') : _t(state);

  String _transition<T>(String key, ActivityChange<T> change) => _t(key)
      .replaceAll('{from}', change.from?.toString() ?? '—')
      .replaceAll('{to}', change.to?.toString() ?? '—');

  @override
  Widget build(BuildContext context) {
    final card = this.card;
    final local = MaterialLocalizations.of(context);
    String time(DateTime value) => local.formatTimeOfDay(
      TimeOfDay.fromDateTime(value.toLocal()),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final at = time(card.ended);
    final start = time(card.started);
    final when = card.started == card.ended ? at : '$start – $at';
    final updates = _t(
      'profile_updates',
    ).replaceAll('{count}', '${card.updates}');
    switch (card) {
      case BulkActivityCard():
        return Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.layers_outlined),
            title: Text(
              _t(
                'profile_bulk_${card.action}',
              ).replaceAll('{count}', '${card.count}'),
            ),
            subtitle: Text(
              [when, if (seriesFiltered) _t('profile_bulk_scope')].join('\n'),
            ),
          ),
        );
      case SeriesActivityCard():
        final state = card.state;
        final lines = [
          if (state != null)
            if (state.to == null)
              _t('profile_activity_removed')
            else if (state.from == null)
              _t(
                'profile_activity_added',
              ).replaceAll('{state}', _state(state.to))
            else
              '${_state(state.from)} → ${_state(state.to)}',
          if (card.rating case final rating?)
            _transition('profile_activity_rating', rating),
          if (card.chapter case final chapter?)
            _transition('profile_activity_chapter', chapter),
          if (card.volume case final volume?)
            _transition('profile_activity_volume', volume),
          '$when · $updates',
        ];
        return CatalogueSeriesView(
          series: card.series,
          builder: (context, series) => Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              onTap: () => open(series),
              leading: MbCover(
                url: series.coverUrl,
                contentRating: series.contentRating,
                width: 36,
                height: 48,
                radius: 5,
                memCacheWidth: 80,
              ),
              title: Text(series.preferredTitle),
              subtitle: Text(lines.join('\n')),
              trailing: card.isPrivate
                  ? Tooltip(
                      message: _t('profile_private_entry'),
                      child: const Icon(Icons.lock_outline, size: 19),
                    )
                  : const Icon(Icons.chevron_right),
            ),
          ),
        );
    }
  }
}

class ProfileActivityFilters extends StatelessWidget {
  const ProfileActivityFilters({
    super.key,
    required this.query,
    required this.ratings,
    required this.change,
    required this.names,
    required this.current,
    required this.contextChanges,
    required this.select,
  });

  final Map<String, String> query;
  final Map<String, String> names;
  final Listenable contextChanges;
  final bool Function() current;
  final void Function(String key, String id, String name) select;
  final Set<String> ratings;
  final void Function(String key, String? value) change;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 6,
    children: [
      _menu('window', 'profile_activity_grouping', {
        '3h': _t('profile_activity_3h'),
        '1d': _t('profile_activity_1d'),
      }, defaultLabel: 'profile_activity_preferred'),
      _menu('event_type', 'profile_activity_event', {
        for (final value in [
          'entry_added',
          'entry_removed',
          'state_change',
          'rating_change',
          'progress_update',
        ])
          value: _t('profile_event_$value'),
      }),
      _menu('type', 'profile_media_type', {
        for (final value in [
          'manga',
          'manhwa',
          'manhua',
          'novel',
          'oel',
          'other',
        ])
          value: _t('type_$value'),
      }),
      _menu('content_rating', 'profile_content_rating', {
        for (final value in ratings) value: _t('content_rating_$value'),
      }),
      _menu('status', 'profile_publication_status', {
        for (final value in [
          'releasing',
          'completed',
          'upcoming',
          'hiatus',
          'cancelled',
        ])
          value: _t('status_$value'),
      }),
      _id(context, 'series_id', 'profile_filter_series'),
      _id(context, 'publisher_id', 'profile_filter_publisher'),
    ],
  );

  Widget _menu(
    String key,
    String label,
    Map<String, String> values, {
    String defaultLabel = 'profile_activity_all',
  }) => PopupMenuButton<String>(
    tooltip: _t(label),
    initialValue: query[key] ?? '',
    onSelected: (value) => change(key, value.isEmpty ? null : value),
    itemBuilder: (_) => [
      PopupMenuItem(value: '', child: Text(_t(defaultLabel))),
      for (final value in values.entries)
        PopupMenuItem(value: value.key, child: Text(value.value)),
    ],
    child: _FilterLabel(values[query[key]] ?? _t(label), Icons.expand_more),
  );

  Widget _id(BuildContext context, String key, String label) {
    final name = names[key];
    return InputChip(
      label: Text(name ?? _t(label), overflow: TextOverflow.ellipsis),
      avatar: Icon(
        key == 'series_id' ? Icons.menu_book_outlined : Icons.business_outlined,
      ),
      onDeleted: name == null ? null : () => change(key, null),
      onPressed: () async {
        final value = await showModalBottomSheet<_ActivityChoice>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => ListenableBuilder(
            listenable: contextChanges,
            builder: (context, _) => current()
                ? ActivityFilterPicker(
                    publisher: key == 'publisher_id',
                    label: label,
                    ratings: ratings,
                    current: current,
                  )
                : Center(child: Text(_t('profile_activity_permission'))),
          ),
        );
        if (context.mounted && current() && value != null) {
          select(key, value.id, value.name);
        }
      },
    );
  }
}

typedef _ActivityChoice = ({String id, String name, Widget thumbnail});

class ActivityFilterPicker extends StatefulWidget {
  const ActivityFilterPicker({
    super.key,
    required this.publisher,
    required this.label,
    required this.ratings,
    required this.current,
  });

  final bool publisher;
  final String label;
  final Set<String> ratings;
  final bool Function() current;

  @override
  State<ActivityFilterPicker> createState() => _ActivityFilterPickerState();
}

class _ActivityFilterPickerState extends State<ActivityFilterPicker> {
  Timer? _debounce;
  int _revision = 0;
  bool _loading = false;
  bool _failed = false;
  String _query = '';
  List<_ActivityChoice> _results = [];

  void _search(String value) {
    _debounce?.cancel();
    final revision = ++_revision;
    final query = value.trim();
    setState(() {
      _query = query;
      _loading = query.length >= 2;
      _failed = false;
      _results = [];
    });
    if (!_loading) return;
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      bool current() => mounted && widget.current() && revision == _revision;
      if (!current()) return;
      try {
        final List<_ActivityChoice> results;
        if (widget.publisher) {
          final page = await getIt<PublisherDiscoveryService>().directory(
            query: query,
            limit: 20,
          );
          results = [
            for (final item in page.items)
              (
                id: '${item.id}',
                name: item.name,
                thumbnail: PublisherLogo(item, width: 36, height: 42),
              ),
          ];
        } else {
          final page = await getIt<SeriesSearchService>().searchCatalogue(
            query: query,
            filters: SearchFilters(),
            sortBy: 'relevance_desc',
            page: 1,
            allowedRatings: widget.ratings,
          );
          results = [
            for (final item in page.items)
              if (widget.ratings.contains(item.contentRating) &&
                  item.state == 'active' &&
                  item.mergedWith == null)
                (
                  id: item.id,
                  name: item.title,
                  thumbnail: MbCover(
                    url: item.coverUrl,
                    contentRating: item.contentRating,
                    width: 36,
                    height: 48,
                  ),
                ),
          ];
        }
        if (current()) setState(() => _results = results);
      } catch (_) {
        if (current()) setState(() => _failed = true);
      } finally {
        if (current()) setState(() => _loading = false);
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: FractionallySizedBox(
      heightFactor: .85,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          spacing: 12,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _t(widget.label),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            TextField(
              autofocus: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: _t(
                  widget.publisher
                      ? 'search_publishers_hint'
                      : 'profile_search_titles',
                ),
              ),
              onChanged: _search,
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_failed)
              TextButton(
                onPressed: () => _search(_query),
                child: Text(_t('retry')),
              ),
            if (!_loading && !_failed && _query.length >= 2 && _results.isEmpty)
              Text(_t('no_results')),
            Expanded(
              child: ListView.builder(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: _results.length,
                itemBuilder: (context, index) {
                  final result = _results[index];
                  return ListTile(
                    leading: result.thumbnail,
                    title: Text(result.name),
                    onTap: () {
                      if (widget.current()) Navigator.pop(context, result);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _FilterLabel extends StatelessWidget {
  const _FilterLabel(this.label, this.icon);
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Chip(
    label: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [Text(label), Icon(icon, size: 17)],
    ),
  );
}
