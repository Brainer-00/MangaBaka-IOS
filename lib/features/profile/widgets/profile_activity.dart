import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';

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
    required this.change,
  });

  final Map<String, String> query;
  final void Function(String key, String? value) change;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      spacing: 8,
      children: [
        _menu('window', 'profile_activity_grouping', {
          '3h': _t('profile_activity_3h'),
          '1d': _t('profile_activity_1d'),
        }, defaultLabel: 'profile_activity_preferred'),
        _menu('event_type', 'profile_activity_event', {
          for (final value in [
            'state_change',
            'rating_change',
            'progress_update',
          ])
            value: _t('profile_event_$value'),
          'entry_added,entry_removed': _t('profile_activity_added_removed'),
        }),
      ],
    ),
  );

  Widget _menu(
    String key,
    String label,
    Map<String, String> values, {
    String defaultLabel = 'profile_activity_all',
  }) => PopupMenuButton<String>(
    tooltip: _t(label),
    position: PopupMenuPosition.under,
    offset: const Offset(0, 4),
    menuPadding: const EdgeInsets.symmetric(vertical: 4),
    constraints: const BoxConstraints(minWidth: 112, maxWidth: 220),
    onSelected: (value) => change(key, value.isEmpty ? null : value),
    itemBuilder: (_) => [
      CheckedPopupMenuItem(
        value: '',
        checked: query[key] == null,
        child: Text(_t(defaultLabel)),
      ),
      for (final value in values.entries)
        CheckedPopupMenuItem(
          value: value.key,
          checked: query[key] == value.key,
          child: Text(value.value),
        ),
    ],
    child: _FilterLabel(values[query[key]] ?? _t(label), Icons.expand_more),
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
