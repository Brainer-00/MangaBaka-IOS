import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/widgets/design/detailed_editor_field.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';

class ChapterVolumeFilterDialog extends StatefulWidget {
  const ChapterVolumeFilterDialog({super.key, required this.filters});

  final SearchFilters filters;

  @override
  State<ChapterVolumeFilterDialog> createState() =>
      _ChapterVolumeFilterDialogState();
}

class _ChapterVolumeFilterDialogState extends State<ChapterVolumeFilterDialog> {
  final _form = GlobalKey<FormState>();
  final _l10n = LocalizationService();
  TextEditingController _field(num? value) =>
      TextEditingController(text: value?.toString() ?? '');
  late final _chapterMin = _field(widget.filters.chaptersLower);
  late final _chapterMax = _field(widget.filters.chaptersUpper);
  late final _volumeMin = _field(widget.filters.volumesLower);
  late final _volumeMax = _field(widget.filters.volumesUpper);
  static final _decimal = RegExp(r'^\d+(\.\d{1,2})?$');

  @override
  void dispose() {
    _chapterMin.dispose();
    _chapterMax.dispose();
    _volumeMin.dispose();
    _volumeMax.dispose();
    super.dispose();
  }

  num? _number(TextEditingController field) => num.tryParse(field.text.trim());

  String? _validate(String? input) {
    final text = input?.trim() ?? '';
    if (text.isEmpty) return null;
    return _decimal.hasMatch(text) && num.tryParse(text)?.isFinite == true
        ? null
        : _l10n.translate('filter_invalid_bound');
  }

  Widget _range(
    String name,
    TextEditingController low,
    TextEditingController high,
  ) {
    Widget field(
      String label,
      TextEditingController controller,
      String? Function(String?) validator,
    ) => DetailedEditorField(
      label: _l10n.translate(label),
      child: TextFormField(
        controller: controller,
        decoration: detailedEditorDecoration(context),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        validator: validator,
      ),
    );

    Widget minimum() => field('filter_minimum', low, _validate);
    Widget maximum() => field('filter_maximum', high, (text) {
      final error = _validate(text);
      if (error != null) return error;
      final lower = _number(low);
      final upper = _number(high);
      return lower != null && upper != null && lower > upper
          ? _l10n.translate('filter_reversed_bounds')
          : null;
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DetailedEditorLabel(_l10n.translate(name)),
            TextButton(
              onPressed: () {
                low.clear();
                high.clear();
                _form.currentState?.validate();
              },
              child: Text(_l10n.translate('clear')),
            ),
          ],
        ),
        if ((MediaQuery.sizeOf(context).width -
                    MediaQuery.viewInsetsOf(context).horizontal -
                    120)
                .clamp(0.0, 440.0) >=
            MediaQuery.textScalerOf(context).scale(260))
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Expanded(child: minimum()),
              Expanded(child: maximum()),
            ],
          )
        else
          Column(spacing: 12, children: [minimum(), maximum()]),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_l10n.translate('filter_chapters_volumes')),
    scrollable: true,
    insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
    contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
    content: SizedBox(
      width: 440,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            _range('filter_chapter_bounds', _chapterMin, _chapterMax),
            _range('filter_volume_bounds', _volumeMin, _volumeMax),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_l10n.translate('cancel')),
      ),
      TextButton(
        onPressed: () {
          if (_form.currentState?.validate() != true) return;
          Navigator.pop(
            context,
            widget.filters.copyWith(
              chaptersLower: _number(_chapterMin),
              chaptersUpper: _number(_chapterMax),
              volumesLower: _number(_volumeMin),
              volumesUpper: _number(_volumeMax),
            ),
          );
        },
        child: Text(_l10n.translate('apply')),
      ),
    ],
  );
}
