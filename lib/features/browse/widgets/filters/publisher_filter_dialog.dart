import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/widgets/design/detailed_editor_field.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/publisher/models/publisher.dart';
import 'package:mangabaka_app/features/publisher/services/publisher_search_service.dart';

class PublisherFilterDialog extends StatefulWidget {
  const PublisherFilterDialog({super.key, required this.filters});

  final SearchFilters filters;

  @override
  State<PublisherFilterDialog> createState() => _PublisherFilterDialogState();
}

class _PublisherFilterDialogState extends State<PublisherFilterDialog> {
  final _l10n = LocalizationService();
  late final _text = TextEditingController(
    text: widget.filters.publisher.firstOrNull,
  );
  late final _selected = Map<int, String>.of(
    widget.filters.publisherSelections,
  );
  List<Publisher> _suggestions = const [];
  Timer? _debounce;
  int _generation = 0;
  bool _loading = false;
  bool _failed = false;
  bool _searched = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _generation++;
    _text.dispose();
    super.dispose();
  }

  void _search(String input, {bool immediate = false}) {
    _debounce?.cancel();
    final generation = ++_generation;
    final query = input.trim();
    setState(() {
      _suggestions = const [];
      _failed = false;
      _searched = query.length >= 2;
      _loading = _searched;
    });
    if (!_loading) return;
    if (immediate) {
      unawaited(_load(query, generation));
    } else {
      _debounce = Timer(const Duration(milliseconds: 300), () {
        unawaited(_load(query, generation));
      });
    }
  }

  Future<void> _load(String query, int generation) async {
    try {
      final suggestions = await getIt<PublisherSearchService>().suggest(query);
      if (!mounted || generation != _generation) return;
      setState(() {
        _suggestions = suggestions;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _choose(Publisher publisher) {
    final id = int.parse(publisher.id);
    if (_selected.length >= 100 && !_selected.containsKey(id)) return;
    _selected[id] = publisher.name;
    _text.clear();
    _search('');
  }

  String? _flag(String? country) {
    if (country == null ||
        country == 'ZZ' ||
        !RegExp(r'^[A-Z]{2}$').hasMatch(country)) {
      return null;
    }
    return String.fromCharCodes(
      country.codeUnits.map((code) => 0x1f1e6 + code - 65),
    );
  }

  Widget _results() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_failed) {
      return Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(_l10n.translate('filter_publisher_error')),
          TextButton(
            onPressed: () => _search(_text.text, immediate: true),
            child: Text(_l10n.translate('retry')),
          ),
        ],
      );
    }
    if (_suggestions.isEmpty) {
      return DetailedEditorLabel(_l10n.translate('filter_publisher_empty'));
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 200),
      child: SingleChildScrollView(
        key: const ValueKey('publisher-suggestions'),
        primary: false,
        child: Column(
          children: [
            for (final publisher in _suggestions) _suggestion(publisher),
          ],
        ),
      ),
    );
  }

  Widget _suggestion(Publisher publisher) {
    final id = int.parse(publisher.id);
    final flag = _flag(publisher.countryOfOrigin);
    final count = publisher.seriesCount;
    final countText = count == null
        ? null
        : MaterialLocalizations.of(context).formatDecimal(count);
    return ListTile(
      minTileHeight: 48,
      contentPadding: detailedEditorFieldInset,
      leading: SizedBox(
        width: 24,
        child: flag == null ? null : ExcludeSemantics(child: Text(flag)),
      ),
      title: Text(publisher.name, style: TextStyle(color: context.colors.text)),
      trailing: countText == null
          ? null
          : Text(
              countText,
              textAlign: TextAlign.end,
              semanticsLabel: _l10n
                  .translate('series_count')
                  .replaceAll('{count}', countText),
              style: TextStyle(color: context.colors.textMuted),
            ),
      onTap: _selected.length < 100 || _selected.containsKey(id)
          ? () => _choose(publisher)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_l10n.translate('filter_publisher_name')),
    scrollable: true,
    contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
    content: SizedBox(
      width: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          DetailedEditorField(
            label: _l10n.translate('filter_publisher_name'),
            child: TextField(
              controller: _text,
              onChanged: _search,
              decoration: detailedEditorDecoration(context).copyWith(
                hintText: _l10n.translate('search_publishers_hint'),
                suffixIcon: IconButton(
                  tooltip: _l10n.translate('clear'),
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () {
                    _text.clear();
                    _search('');
                  },
                ),
              ),
            ),
          ),
          if (_searched) _results(),
          if (_selected.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final publisher in _selected.entries)
                  InputChip(
                    label: Text(
                      publisher.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onDeleted: () =>
                        setState(() => _selected.remove(publisher.key)),
                  ),
              ],
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_l10n.translate('cancel')),
      ),
      TextButton(
        onPressed: () => Navigator.pop(
          context,
          widget.filters.copyWith(
            publisher: [if (_text.text.trim().isNotEmpty) _text.text.trim()],
            publisherSelections: Map<int, String>.unmodifiable(_selected),
          ),
        ),
        child: Text(_l10n.translate('apply')),
      ),
    ],
  );
}
