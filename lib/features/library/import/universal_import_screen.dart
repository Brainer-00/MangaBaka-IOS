import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_screen.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/library/import/import_sources.dart';
import 'package:mangabaka_app/features/library/import/universal_import_document.dart';
import 'package:mangabaka_app/features/library/import/transfer_origin.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';

String _t(String key) => LocalizationService().translate(key);

class UniversalImportScreen extends StatefulWidget {
  const UniversalImportScreen({super.key});

  @override
  State<UniversalImportScreen> createState() => _UniversalImportScreenState();
}

class _UniversalImportScreenState extends State<UniversalImportScreen> {
  final _auth = getIt<ProfileAuthService>();
  final _mapping = <String, String>{};
  UniversalImportDocument? _source;
  String? _label;
  int _revision = 0;
  late TransferIdentity _identity;
  bool _loading = false;
  bool _failed = false;

  static const _fields = {
    'title': 'transfer_map_title',
    'status': 'profile_reading_state',
    'rating': 'profile_mean_score',
    'progress_chapter': 'profile_chapters',
    'progress_volume': 'profile_volumes',
    'number_of_rereads': 'profile_rereads',
    'start_date': 'transfer_map_start',
    'finish_date': 'transfer_map_finish',
    'note': 'transfer_map_note',
    'read_link': 'transfer_read_link',
    'priority': 'transfer_map_priority',
    'is_private': 'profile_private_entry',
    'source': 'transfer_map_source',
    'source_id': 'transfer_map_source_id',
    'mangabaka_id': 'transfer_map_mangabaka_id',
    'source_lists': 'transfer_source_lists_detail',
  };

  @override
  void initState() {
    super.initState();
    _identity = transferIdentity(_auth);
    _auth.addListener(_reset);
  }

  void _reset() {
    final identity = transferIdentity(_auth);
    if (identity == _identity) return;
    _identity = identity;
    setState(() {
      _revision++;
      _source = null;
      _label = null;
      _mapping.clear();
      _loading = false;
      _failed = false;
    });
  }

  @override
  void dispose() {
    _auth.removeListener(_reset);
    super.dispose();
  }

  Future<void> _load({required bool clipboard}) async {
    final origin = TransferOrigin(_auth, context);
    if (!origin.current || _loading) return;
    final revision = ++_revision;
    setState(() {
      _loading = true;
      _failed = false;
    });
    bool current() => origin.current && _revision == revision;
    try {
      final String? text;
      final String label;
      if (clipboard) {
        text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
        label = _t('transfer_paste');
      } else {
        final file = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: ['csv', 'json', 'gz'],
        );
        if (file == null || !current()) return;
        label = file.name;
        final length = file.lengthSync() ?? await file.length();
        if (!current()) return;
        if (length == null) throw const FormatException();
        text = await readBoundedImportFile(
          declaredSize: length,
          readBytes: file.readAsBytes,
        );
      }
      if (!current() || text == null || text.isEmpty) return;
      if (text.length > ImportFileReader.maxDecompressedBytes) {
        throw const FormatException();
      }
      final source = await compute(UniversalImportDocument.parse, text);
      if (!current()) return;
      setState(() {
        _source = source;
        _label = label;
        _mapping
          ..clear()
          ..addEntries(
            _fields.keys
                .where(source.columns.contains)
                .map((key) => MapEntry(key, key)),
          );
      });
    } catch (_) {
      if (current()) setState(() => _failed = true);
    } finally {
      if (origin.authorized && _revision == revision) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _review() async {
    final origin = TransferOrigin(_auth, context);
    final source = _source;
    if (source == null || !origin.writable || _loading) return;
    final revision = ++_revision;
    final label = _label ?? _t('transfer_universal');
    setState(() => _loading = true);
    bool current() => origin.writable && _revision == revision;
    try {
      final entries = await compute(_reviewEntries, (
        source,
        Map<String, String>.of(_mapping),
      ));
      if (!mounted || !current()) return;
      Navigator.of(context).push(
        AppTransitions.hierarchy(
          context,
          BulkImportScreen(
            initialFormat: ImportFormat.json,
            sourceLabel: _t('transfer_universal'),
            mappedSource: (label: label, entries: List.unmodifiable(entries)),
          ),
        ),
      );
    } catch (_) {
      if (current()) setState(() => _failed = true);
    } finally {
      if (origin.authorized && _revision == revision) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    final first = source?.rows.firstOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(_t('transfer_universal'))),
      body: WidgetUtils.responsiveConstraint(
        ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(_t('transfer_mapping_help')),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton.icon(
                  onPressed: _loading || !_auth.canReadLibrary
                      ? null
                      : () => _load(clipboard: false),
                  icon: const Icon(Icons.folder_open),
                  label: Text(_t('import_open_file')),
                ),
                TextButton.icon(
                  onPressed: _loading || !_auth.canReadLibrary
                      ? null
                      : () => _load(clipboard: true),
                  icon: const Icon(Icons.content_paste),
                  label: Text(_t('transfer_paste')),
                ),
              ],
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_failed) Text(_t('transfer_mapping_failed')),
            if (source != null) ...[
              const SizedBox(height: 8),
              Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: ListTile(
                  leading: const Icon(Icons.table_rows_outlined),
                  title: Text(_label ?? _t('transfer_universal')),
                  subtitle: Text(
                    source.rows.length == 1
                        ? _t('transfer_mapping_one_row')
                        : _t(
                            'transfer_mapping_rows',
                          ).replaceAll('{count}', '${source.rows.length}'),
                  ),
                ),
              ),
              for (final field in _fields.entries)
                Padding(
                  key: ValueKey((source, field.key)),
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: DropdownButtonFormField<String>(
                    initialValue: _mapping[field.key] ?? '',
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: _t(field.value),
                      helperText: first?[_mapping[field.key]]?.toString(),
                      helperMaxLines: 1,
                    ),
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(_t('transfer_no_mapping')),
                      ),
                      for (final column in source.columns)
                        DropdownMenuItem(
                          value: column,
                          child: Text(column, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: _loading
                        ? null
                        : (column) => setState(() {
                            _failed = false;
                            if (column == null || column.isEmpty) {
                              _mapping.remove(field.key);
                            } else {
                              _mapping[field.key] = column;
                            }
                          }),
                  ),
                ),
              FilledButton.icon(
                onPressed:
                    _loading ||
                        _mapping['title'] == null ||
                        !_auth.canWriteLibrary
                    ? null
                    : _review,
                icon: const Icon(Icons.fact_check_outlined),
                label: Text(_t('transfer_review_mapped')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

List<ImportEntry> _reviewEntries(
  (UniversalImportDocument, Map<String, String>) input,
) => ImportParser.parse(
  jsonEncode(input.$1.normalize(input.$2)),
  format: ImportFormat.json,
  rejectOversized: true,
  titleLimit: ImportParser.maxReviewTitles,
);
