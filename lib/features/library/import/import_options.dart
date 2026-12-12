import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';

class ImportFieldOptions {
  const ImportFieldOptions({
    this.omitted = const {
      ImportTrackingField.note,
      ImportTrackingField.readLink,
    },
    this.forcePrivate = false,
  });

  final Set<ImportTrackingField> omitted;
  final bool forcePrivate;

  bool includes(ImportTrackingField field) => !omitted.contains(field);

  bool privateEntry(ImportTracking? source) =>
      forcePrivate || source?.isPrivate != false;

  T? value<T>(ImportTracking? source, ImportTrackingField field) =>
      includes(field) ? source?.valueOf(field) as T? : null;
}

typedef ImportReviewOptions = ({
  ImportFieldOptions fields,
  bool useSourceStates,
  String defaultState,
});

class ImportOptionsDialog extends StatefulWidget {
  const ImportOptionsDialog({
    super.key,
    required this.initial,
    required this.available,
    required this.hasSourceStates,
    required this.hasPublicEntries,
  });

  final ImportReviewOptions initial;
  final Set<ImportTrackingField> available;
  final bool hasSourceStates;
  final bool hasPublicEntries;

  @override
  State<ImportOptionsDialog> createState() => _ImportOptionsDialogState();
}

class _ImportOptionsDialogState extends State<ImportOptionsDialog> {
  late final _omitted = widget.initial.fields.omitted.toSet();
  late bool _forcePrivate = widget.initial.fields.forcePrivate;
  late bool _useSourceStates = widget.initial.useSourceStates;
  late String _defaultState = widget.initial.defaultState;

  @override
  Widget build(BuildContext context) {
    final t = LocalizationService().translate;
    final fields = ImportTrackingField.values.where(widget.available.contains);

    Widget toggleField(ImportTrackingField field) => CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(t(field.label)),
      value: !_omitted.contains(field),
      onChanged: (selected) => setState(() {
        if (selected == true) {
          _omitted.remove(field);
        } else {
          _omitted.add(field);
        }
      }),
    );

    return AlertDialog(
      title: Text(t('transfer_import_options')),
      scrollable: true,
      content: SizedBox(
        width: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _defaultState,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: t('transfer_default_state'),
              ),
              items: [
                for (final state in LibraryEntryDraft.states)
                  DropdownMenuItem(value: state, child: Text(t(state))),
              ],
              onChanged: (value) {
                if (value != null) _defaultState = value;
              },
            ),
            const SizedBox(height: 8),
            if (widget.hasSourceStates)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(t('import_use_statuses')),
                subtitle: Text(t('transfer_options_status_help')),
                value: _useSourceStates,
                onChanged: (value) => setState(() => _useSourceStates = value),
              ),
            const Divider(),
            Text(
              t('transfer_review_privacy'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(t('transfer_options_privacy_help')),
            if (widget.hasPublicEntries)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(t('transfer_options_force_private')),
                value: _forcePrivate,
                onChanged: (value) => setState(() => _forcePrivate = value),
              ),
            if (fields.any((field) => !field.sensitive)) ...[
              const Divider(),
              Text(
                t('transfer_options_tracking'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              for (final field in fields.where((field) => !field.sensitive))
                toggleField(field),
            ],
            if (fields.any((field) => field.sensitive)) ...[
              const SizedBox(height: 12),
              Text(t('transfer_options_sensitive')),
              for (final field in fields.where((field) => field.sensitive))
                toggleField(field),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop<ImportReviewOptions>(context, (
            fields: ImportFieldOptions(
              omitted: Set.unmodifiable(_omitted),
              forcePrivate: _forcePrivate,
            ),
            useSourceStates: _useSourceStates,
            defaultState: _defaultState,
          )),
          child: Text(t('apply')),
        ),
      ],
    );
  }
}
