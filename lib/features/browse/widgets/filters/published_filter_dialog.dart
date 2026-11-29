import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/widgets/design/detailed_editor_field.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';

class PublishedFilterDialog extends StatefulWidget {
  const PublishedFilterDialog({
    super.key,
    required this.filters,
    this.now = DateTime.now,
  });

  final DateTime Function() now;

  final SearchFilters filters;

  @override
  State<PublishedFilterDialog> createState() => _PublishedFilterDialogState();
}

class _PublishedFilterDialogState extends State<PublishedFilterDialog> {
  final _l10n = LocalizationService();
  final _form = GlobalKey<FormState>();
  late final _started = (
    TextEditingController(
      text:
          widget.filters.publishedStartLower ??
          widget.filters.publishedYearLower?.toString(),
    ),
    TextEditingController(
      text:
          widget.filters.publishedStartUpper ??
          widget.filters.publishedYearUpper?.toString(),
    ),
  );
  late final _finished = (
    TextEditingController(text: widget.filters.publishedEndLower),
    TextEditingController(text: widget.filters.publishedEndUpper),
  );
  late bool _exact = [
    _started.$1,
    _started.$2,
    _finished.$1,
    _finished.$2,
  ].any((field) => field.text.contains('-'));
  bool _showErrors = false;
  ({TextEditingController field, int min, int max})? _dragBounds;

  static const _dateMin = 1679;
  static const _dateMax = 2262;

  static int? _year(String raw) {
    if (!RegExp(r'^\d{4}$').hasMatch(raw)) return null;
    final year = int.parse(raw);
    return year >= _dateMin && year <= _dateMax ? year : null;
  }

  @override
  void initState() {
    super.initState();
    if (_exact) _convert(true);
  }

  @override
  void dispose() {
    for (final range in [_started, _finished]) {
      range.$1.dispose();
      range.$2.dispose();
    }
    super.dispose();
  }

  static DateTime? _date(String raw, {bool upper = false}) {
    if (!RegExp(r'^\d{4}(-\d{2}){0,2}$').hasMatch(raw)) return null;
    final parts = raw.split('-').map(int.parse).toList();
    final year = _year(raw.substring(0, 4));
    if (year == null) return null;
    final month = parts.length >= 2 ? parts[1] : (upper ? 12 : 1);
    if (month < 1 || month > 12) return null;
    final lastDay = DateTime(year, month + 1, 0).day;
    final day = parts.length == 3 ? parts[2] : (upper ? lastDay : 1);
    return day >= 1 && day <= lastDay ? DateTime(year, month, day) : null;
  }

  static String _iso(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  void _convert(bool exact) {
    for (final range in [_started, _finished]) {
      final low = _date(range.$1.text.trim());
      final high = _date(range.$2.text.trim(), upper: true);
      if (low != null) range.$1.text = exact ? _iso(low) : low.year.toString();
      if (high != null) {
        range.$2.text = exact ? _iso(high) : high.year.toString();
      }
    }
  }

  void _toggle(bool enabled) {
    if (!_validateDraft()) return;
    setState(() {
      _convert(enabled);
      _exact = enabled;
      _showErrors = false;
      _dragBounds = null;
    });
  }

  void _clear(TextEditingController field) => setState(field.clear);

  DateTime? _parseBound(String input, {required bool upper}) {
    if (_exact ? input.length != 10 : input.length != 4) return null;
    return _date(input, upper: upper);
  }

  bool _validateDraft() {
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isEmpty) return true;
    setState(() => _showErrors = true);
    final field = invalid.first.context;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (field.mounted) Scrollable.ensureVisible(field, alignment: 0.2);
    });
    return false;
  }

  Widget _range(
    String title,
    (TextEditingController, TextEditingController) fields, {
    bool hasFinishHint = false,
  }) {
    final (low, high) = fields;
    final label = _l10n.translate(title);
    final lowerYear = _year(low.text.trim());
    final upperYear = _year(high.text.trim());
    final bounds = [1950, widget.now().year + 1, ?lowerYear, ?upperYear]
      ..sort();
    final drag = _dragBounds;
    final min = drag != null && drag.field == low ? drag.min : bounds.first;
    final max = drag != null && drag.field == low ? drag.max : bounds.last;
    final upper = (upperYear ?? max).clamp(min, max);
    final lower = (lowerYear ?? min).clamp(min, upper);

    Widget field(
      String key,
      TextEditingController controller, {
      bool upper = false,
    }) {
      final name = _l10n.translate(key);
      final clear = _l10n.translate('clear');
      return DetailedEditorField(
        label: name,
        child: TextFormField(
          controller: controller,
          keyboardType: _exact ? TextInputType.datetime : TextInputType.number,
          onChanged: (_) => setState(() {}),
          decoration: detailedEditorDecoration(context).copyWith(
            hintText: _exact ? 'YYYY-MM-DD' : _l10n.translate('any'),
            suffixIconConstraints: const BoxConstraints.tightFor(
              width: 48,
              height: 48,
            ),
            suffixIcon: controller.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: '$clear $name',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => _clear(controller),
                  ),
          ),
          validator: (value) {
            final input = value?.trim() ?? '';
            if (input.isEmpty) return null;
            final date = _parseBound(input, upper: upper);
            if (date == null) {
              return _l10n.translate(
                _exact ? 'filter_invalid_bound' : 'filter_invalid_year',
              );
            }
            final start = _parseBound(low.text.trim(), upper: false);
            if (upper && start != null && date.isBefore(start)) {
              return _l10n.translate('filter_reversed_bounds');
            }
            return null;
          },
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DetailedEditorLabel(label),
            TextButton(
              onPressed: () => setState(() {
                low.clear();
                high.clear();
              }),
              child: Text(_l10n.translate('clear')),
            ),
          ],
        ),
        if (hasFinishHint)
          DetailedEditorLabel(
            _l10n.translate('filter_finished_publishing_hint'),
          ),
        if ((MediaQuery.sizeOf(context).width -
                    MediaQuery.viewInsetsOf(context).horizontal -
                    120)
                .clamp(0.0, 440.0) >=
            MediaQuery.textScalerOf(context).scale(_exact ? 344 : 280))
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Expanded(child: field('filter_from', low)),
              Expanded(child: field('filter_to', high, upper: true)),
            ],
          )
        else
          Column(
            spacing: 12,
            children: [
              field('filter_from', low),
              field('filter_to', high, upper: true),
            ],
          ),
        if (!_exact)
          RangeSlider(
            values: RangeValues(lower.toDouble(), upper.toDouble()),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: max - min,
            labels: RangeLabels('$lower', '$upper'),
            semanticFormatterCallback: (value) => '$label ${value.round()}',
            // Keep the scale stable if a drag moves away from an extended year.
            onChangeStart: (_) =>
                _dragBounds = (field: low, min: min, max: max),
            onChangeEnd: (_) => setState(() => _dragBounds = null),
            onChanged: (range) => setState(() {
              final from = range.start.round();
              final to = range.end.round();
              if (from != lower) low.text = from == min ? '' : '$from';
              if (to != upper) high.text = to == max ? '' : '$to';
            }),
          ),
      ],
    );
  }

  String? _value(TextEditingController field) {
    final value = field.text.trim();
    return value.isEmpty ? null : value;
  }

  void _apply() {
    if (!_validateDraft()) return;
    Navigator.pop(
      context,
      widget.filters.copyWith(
        publishedYearLower: _exact ? null : _year(_started.$1.text.trim()),
        publishedYearUpper: _exact ? null : _year(_started.$2.text.trim()),
        publishedStartLower: _exact ? _value(_started.$1) : null,
        publishedStartUpper: _exact ? _value(_started.$2) : null,
        publishedEndLower: _value(_finished.$1),
        publishedEndUpper: _value(_finished.$2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_l10n.translate('filter_published')),
    scrollable: true,
    insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
    contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
    content: SizedBox(
      width: 440,
      child: Form(
        key: _form,
        autovalidateMode: _showErrors
            ? AutovalidateMode.always
            : AutovalidateMode.disabled,
        child: Column(
          spacing: 12,
          mainAxisSize: MainAxisSize.min,
          children: [
            _range('filter_started_publishing', _started),
            const Divider(),
            _range(
              'filter_finished_publishing',
              _finished,
              hasFinishHint: true,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_l10n.translate('filter_use_exact_dates')),
              value: _exact,
              onChanged: _toggle,
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_l10n.translate('cancel')),
      ),
      TextButton(onPressed: _apply, child: Text(_l10n.translate('apply'))),
    ],
  );
}
