import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/external_url_launcher.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/core/widgets/design/mangabaka_mark.dart';
import 'package:mangabaka_app/core/widgets/design/mb_segmented_selector.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_screen.dart';
import 'package:mangabaka_app/features/library/import/anilist_transfer_screen.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/library/import/mal_export.dart';
import 'package:mangabaka_app/features/library/import/universal_import_screen.dart';
import 'package:mangabaka_app/features/library/import/transfer_origin.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/library/services/mappers/db_to_api_mapper.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:mangabaka_app/shared/widgets/sibling_tab_swipe.dart';
import 'package:share_plus/share_plus.dart';

String _t(String key) => LocalizationService().translate(key);

class LibraryTransferScreen extends StatefulWidget {
  const LibraryTransferScreen({super.key});

  static void open(BuildContext context) => Navigator.of(
    context,
  ).push(AppTransitions.hierarchy(context, const LibraryTransferScreen()));

  @override
  State<LibraryTransferScreen> createState() => _LibraryTransferScreenState();
}

class _LibraryTransferScreenState extends State<LibraryTransferScreen> {
  int _page = 0;
  final _position = ValueNotifier<double>(0);

  void _select(int page) {
    if (_page != page) setState(() => _page = page);
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  static const _website = 'https://mangabaka.org/my/library/import';
  static const _conversion = 'https://malscraper.azurewebsites.net/';

  void _web(BuildContext context, String title, String explanation) =>
      Navigator.of(context).push(
        AppTransitions.hierarchy(
          context,
          _WebsiteTransferScreen(title: title, explanation: explanation),
        ),
      );

  void _native(
    BuildContext context,
    String label,
    ImportFormat format, {
    bool allowExternalIds = true,
    List<String>? extensions,
    String? instructions,
    bool offerTitleFallback = false,
    String? acquisitionUrl,
  }) {
    Navigator.of(context).push(
      AppTransitions.hierarchy(
        context,
        BulkImportScreen(
          initialFormat: format,
          sourceLabel: _t(label),
          allowExternalIds: allowExternalIds,
          allowedExtensions: extensions,
          sourceInstructions: instructions,
          offerTitleFallback: offerTitleFallback,
          acquisitionUrl: acquisitionUrl,
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String key, List<Widget> rows) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Text(_t(key), style: Theme.of(context).textTheme.titleMedium),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (index, row) in rows.indexed) ...[
                    if (index > 0)
                      const Divider(height: 1, indent: 66, endIndent: 14),
                    row,
                  ],
                ],
              ),
            ),
          ],
        ),
      );

  Widget _row(
    String label,
    String detail,
    IconData icon,
    VoidCallback open, {
    bool external = false,
  }) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
    horizontalTitleGap: 12,
    leading: _serviceIcon(label, icon),
    title: Text(_t(label)),
    subtitle: Text(_t(detail)),
    trailing: Icon(
      external ? Icons.open_in_new : Icons.chevron_right,
      size: 18,
    ),
    onTap: open,
  );

  Widget _serviceIcon(String service, IconData fallback) {
    final logo = switch (service) {
      'transfer_mal' => 'myanimelist.png',
      'transfer_anilist' => 'anilist.png',
      'transfer_mihon' || 'transfer_mihon_tracker' => 'mihon.png',
      _ => null,
    };
    final hostedLogo = switch (service) {
      'transfer_mangaupdates' =>
        'https://raw.githubusercontent.com/Oazzies/MangaBaka-App/'
            '60c5e51c29a7451949f676eaf3aa19f902bc0328/assets/import/mangaupdates.png',
      'transfer_comick' =>
        'https://comick.dev/static/icons/unicorn-256_maskable.png',
      'transfer_kitsu' =>
        'https://raw.githubusercontent.com/hummingbird-me/kitsu-web/'
            '2791b69cccfef97070697f6252b5d6e6f12864b0/src/assets/favicon-ios.png',
      _ => null,
    };
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 40,
        child: Builder(
          builder: (context) {
            final glyph = Icon(fallback, color: context.colors.text, size: 20);
            return DecoratedBox(
              decoration: BoxDecoration(
                color: logo == 'myanimelist.png'
                    ? const Color(0xFFF2F5FF)
                    : context.colors.surfaceRaised,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Center(
                child: switch (service) {
                  'transfer_mangabaka' => MangaBakaMark(
                    size: 32,
                    fallback: SizedBox.square(dimension: 32, child: glyph),
                  ),
                  _ when logo != null => ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.asset(
                      'assets/icons/transfer_$logo',
                      height: 32,
                      width: 32,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => glyph,
                    ),
                  ),
                  _ when hostedLogo != null => ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: WidgetUtils.networkImage(
                      url: hostedLogo,
                      width: 32,
                      height: 32,
                      memCacheWidth:
                          (32 * MediaQuery.devicePixelRatioOf(context)).round(),
                      placeholder: glyph,
                      errorWidget: glyph,
                    ),
                  ),
                  _ => glyph,
                },
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: LocalizationService(),
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text(
          _t('library_transfer').toUpperCase(),
          style: AppTypography.display(
            color: context.colors.text,
            fontSize: 20,
          ),
        ),
      ),
      body: WidgetUtils.responsiveConstraint(
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: MbSegmentedSelector(
                labels: [_t('transfer_import_tab'), _t('transfer_export_tab')],
                icons: const [Icons.download_outlined, Icons.upload_outlined],
                track: true,
                fill: true,
                selected: _page,
                position: _position,
                onChanged: _select,
              ),
            ),
            Expanded(
              child: SiblingTabSwipe.pages(
                index: _page,
                length: 2,
                position: _position,
                onChanged: _select,
                pageBuilder: (context, page) => ExcludeFocus(
                  excluding: page != _page,
                  child: _catalogue(context, export: page == 1),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _catalogue(BuildContext context, {required bool export}) => ListView(
    key: PageStorageKey(('transfer-catalogue', export)),
    padding: const EdgeInsets.all(16),
    children: [
      if (!export) ...[
        _section(context, 'transfer_import_from', [
          _row(
            'transfer_mangabaka',
            'transfer_backup_import',
            Icons.data_object,
            () => _web(
              context,
              'transfer_mangabaka',
              'transfer_backup_restore_explanation',
            ),
            external: true,
          ),
          _row(
            'transfer_mal',
            'transfer_mal_import',
            Icons.code,
            () => _native(
              context,
              'transfer_mal',
              ImportFormat.myAnimeList,
              extensions: const ['xml', 'gz'],
              instructions: 'transfer_mal_guide',
              acquisitionUrl: 'https://myanimelist.net/panel.php?go=export',
            ),
          ),
          _row(
            'transfer_anilist',
            'transfer_anilist_import',
            Icons.cloud_download_outlined,
            () => Navigator.of(context).push(
              AppTransitions.hierarchy(context, const AniListTransferScreen()),
            ),
          ),
          _row(
            'transfer_mangaupdates',
            'transfer_mu_import',
            Icons.list_alt_outlined,
            () => _native(
              context,
              'transfer_mangaupdates',
              ImportFormat.mangaUpdates,
              extensions: const ['json', 'gz'],
              instructions: 'transfer_mu_guide',
              acquisitionUrl: 'https://www.mangaupdates.com/my/lists',
            ),
          ),
          _row(
            'transfer_comick',
            'transfer_csv_import',
            Icons.table_chart_outlined,
            () => _native(
              context,
              'transfer_comick',
              ImportFormat.csv,
              extensions: const ['csv', 'gz'],
              instructions: 'transfer_comick_guide',
              offerTitleFallback: true,
              acquisitionUrl: 'https://comick.dev/export',
            ),
          ),
        ]),
        _section(context, 'transfer_files_and_text', [
          _row(
            'transfer_universal',
            'transfer_universal_import',
            Icons.table_rows_outlined,
            () => Navigator.of(context).push(
              AppTransitions.hierarchy(context, const UniversalImportScreen()),
            ),
          ),
          _row(
            'transfer_titles',
            'transfer_text_import',
            Icons.format_align_left_outlined,
            () => _native(context, 'transfer_titles', ImportFormat.plain),
          ),
        ]),
        _section(context, 'transfer_through_mal', [
          _row(
            'transfer_kitsu',
            'transfer_malscraper',
            Icons.transform,
            () => _native(
              context,
              'transfer_kitsu',
              ImportFormat.myAnimeList,
              allowExternalIds: false,
              extensions: const ['xml', 'gz'],
              instructions: 'transfer_kitsu_guide',
              acquisitionUrl: _conversion,
            ),
          ),
          _row(
            'transfer_anime_planet',
            'transfer_malscraper',
            Icons.transform,
            () => _native(
              context,
              'transfer_anime_planet',
              ImportFormat.myAnimeList,
              allowExternalIds: false,
              extensions: const ['xml', 'gz'],
              instructions: 'transfer_anime_planet_guide',
              acquisitionUrl: _conversion,
            ),
          ),
        ]),
      ] else
        _section(context, 'transfer_export_to', [
          _row(
            'transfer_mangabaka',
            'transfer_backup_export',
            Icons.data_object,
            () => _web(
              context,
              'transfer_mangabaka',
              'transfer_backup_export_explanation',
            ),
            external: true,
          ),
          _row(
            'transfer_mal',
            'transfer_mal_export',
            Icons.code,
            () => Navigator.of(
              context,
            ).push(AppTransitions.hierarchy(context, const _MalExportScreen())),
          ),
          _row(
            'transfer_portable_json',
            'transfer_portable_export_title',
            Icons.data_object,
            () => Navigator.of(context).push(
              AppTransitions.hierarchy(
                context,
                const _MalExportScreen(portable: true),
              ),
            ),
          ),
        ]),
      if (!export)
        _section(context, 'transfer_reading_apps', [
          _row(
            'transfer_mihon',
            'transfer_mihon_titles',
            Icons.auto_stories_outlined,
            () => _native(
              context,
              'transfer_mihon',
              ImportFormat.plain,
              extensions: const ['tachibk', 'proto', 'gz'],
              instructions: 'transfer_mihon_titles',
            ),
          ),
          _row(
            'transfer_mihon_tracker',
            'transfer_tracker_website',
            Icons.sync_alt,
            () => _web(
              context,
              'transfer_mihon_tracker',
              'transfer_relink_explanation',
            ),
            external: true,
          ),
        ]),
    ],
  );
}

class _WebsiteTransferScreen extends StatelessWidget {
  const _WebsiteTransferScreen({
    required this.title,
    required this.explanation,
  });

  final String title;
  final String explanation;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        _t(title == 'transfer_mihon_tracker' ? 'transfer_mihon_relink' : title),
      ),
    ),
    body: WidgetUtils.responsiveConstraint(
      ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.language_outlined),
              title: Text(_t('transfer_on_website')),
              subtitle: Text(_t(explanation)),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            icon: const Icon(Icons.open_in_new),
            label: Text(_t('transfer_open_website')),
            onPressed: () async {
              if (await ExternalUrlLauncher.launch(
                    _LibraryTransferScreenState._website,
                  ) ||
                  !context.mounted) {
                return;
              }
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(_t('profile_link_failed'))),
              );
            },
          ),
        ],
      ),
    ),
  );
}

class _MalExportScreen extends StatefulWidget {
  const _MalExportScreen({this.portable = false});

  final bool portable;

  @override
  State<_MalExportScreen> createState() => _MalExportScreenState();
}

class _MalExportScreenState extends State<_MalExportScreen> {
  final _library = getIt<LibraryService>();
  final _auth = getIt<ProfileAuthService>();
  bool _private = false;
  bool _includeMemberships = false;
  bool _includeReadLinks = false;
  bool _busy = false;
  bool _failed = false;
  MalExport? _export;
  bool get _portable => widget.portable;
  final _states = <String>{};
  ({int id, String name})? _list;
  ShareResultStatus? _delivery;

  @override
  void initState() {
    super.initState();
    _identity = transferIdentity(_auth);
    _auth.addListener(_authChanged);
    _library.syncStatus.addListener(_invalidate);
  }

  @override
  void dispose() {
    _auth.removeListener(_authChanged);
    _library.syncStatus.removeListener(_invalidate);
    super.dispose();
  }

  int _revision = 0;
  late TransferIdentity _identity;

  void _authChanged() {
    final identity = transferIdentity(_auth);
    if (identity == _identity) return;
    _identity = identity;
    _private = false;
    _includeMemberships = false;
    _includeReadLinks = false;
    _states.clear();
    _list = null;
    _invalidate();
  }

  void _invalidate() {
    setState(() {
      _revision++;
      _export = null;
      _delivery = null;
      _busy = false;
    });
  }

  Future<void> _prepare() async {
    final origin = TransferOrigin(_auth, context);
    final lease = _library.currentLease;
    if (lease == null || !origin.current || _busy) return;
    final revision = ++_revision;
    final includePrivate = _private;
    final portable = _portable;
    final includeMemberships = portable && _includeMemberships;
    final includeReadLinks = portable && _includeReadLinks;
    final states = Set<String>.of(_states);
    final list = _list?.id;
    bool current() =>
        origin.current &&
        _revision == revision &&
        identical(_library.currentLease, lease);
    setState(() {
      _export = null;
      _delivery = null;
      _busy = true;
      _failed = false;
    });
    try {
      final entries = await _library.database.transaction(() async {
        final state = await _library.owned.readState(lease.owner);
        if (state == null ||
            !state.active ||
            !state.initialized ||
            state.generation != lease.generation ||
            state.feedCursor == null ||
            state.feedNeedsCatchUp ||
            state.bootstrapPending ||
            _library.syncStatus.value.isSyncing ||
            await _library.isLibraryIncomplete()) {
          throw StateError('Complete Library snapshot unavailable');
        }
        if (!current()) throw StateError('Export origin changed');
        final rows = await _library.owned.listEntries(lease.owner);
        if (!current()) throw StateError('Export origin changed');
        return rows
            .map(DbToApiMapper.ownedEntryFromDb)
            .where((entry) {
              if (states.isNotEmpty && !states.contains(entry.state)) {
                return false;
              }
              if (list == null) return true;
              final memberships = entry.listIds;
              if (memberships == null) {
                throw StateError('Incomplete list membership');
              }
              return memberships.contains(list);
            })
            .toList(growable: false);
      });
      if (!current()) return;
      final catalog = includeMemberships
          ? await _library.importTargetLists(lease)
          : const <AccountLibraryList>[];
      if (!current()) return;
      final data = await compute(_encode, (
        entries: entries,
        includePrivate: includePrivate,
        includeReadLinks: includeReadLinks,
        portable: portable,
        listNames: {
          for (final item in catalog)
            if (includePrivate || !item.isPrivate) item.id: item.name,
        },
      ));
      if (current()) setState(() => _export = data);
    } catch (error) {
      if (current()) {
        LoggingService.logger.warning(
          'Library file preparation failed (${error.runtimeType})',
        );
        setState(() => _failed = true);
      }
    } finally {
      if (origin.authorized && _revision == revision) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _deliver({required bool share}) async {
    final origin = TransferOrigin(_auth, context);
    final data = _export;
    if (data == null || data.exported == 0 || !origin.current || _busy) {
      return;
    }
    final revision = _revision;
    setState(() {
      _busy = true;
      _failed = false;
      _delivery = null;
    });
    try {
      final name = _portable
          ? 'EirenYu-Library.json'
          : 'EirenYu-MyAnimeList.xml';
      final mime = _portable ? 'application/json' : 'application/xml';
      final delivery = share
          ? await _share(data, name, mime)
          : (await FilePicker.saveFile(
                      fileName: name,
                      bytes: data.bytes,
                      mimeType: mime,
                    ) ==
                    null
                ? ShareResultStatus.dismissed
                : ShareResultStatus.success);
      if (origin.current && revision == _revision) {
        setState(() => _delivery = delivery);
      }
    } catch (_) {
      if (origin.current && revision == _revision) {
        setState(() => _failed = true);
      }
    } finally {
      if (origin.authorized && revision == _revision) {
        setState(() => _busy = false);
      }
    }
  }

  Future<ShareResultStatus> _share(
    MalExport data,
    String name,
    String mime,
  ) async {
    final box = context.findRenderObject() as RenderBox?;
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(data.bytes, mimeType: mime, name: name)],
        fileNameOverrides: [name],
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
    return result.status;
  }

  Future<void> _chooseScope() async {
    final origin = TransferOrigin(_auth, context);
    final lease = origin.identity.lease;
    if (lease == null || !origin.current || _busy) return;
    setState(() => _busy = true);
    try {
      final lists = await _library.importTargetLists(lease);
      if (!mounted || !origin.current) return;
      final selected = await showDialog<({int id, String name})>(
        context: context,
        builder: (dialog) => SimpleDialog(
          title: Text(_t('transfer_export_list')),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, (id: 0, name: '')),
              child: Text(_t('transfer_export_all_lists')),
            ),
            for (final collection in lists)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog, (
                  id: collection.id,
                  name: collection.name,
                )),
                child: Text(collection.name),
              ),
          ],
        ),
      );
      if (origin.current && selected != null) {
        _list = selected.id == 0 ? null : selected;
        _invalidate();
      }
    } catch (_) {
      if (origin.current) setState(() => _failed = true);
    } finally {
      if (origin.authorized) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _export;
    final colors = context.colors;
    final chipLabel = ChipTheme.of(context).labelStyle;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _t(
            _portable
                ? 'transfer_portable_export_title'
                : 'transfer_mal_export',
          ),
        ),
      ),
      body: WidgetUtils.responsiveConstraint(
        ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: Icon(
                  _portable ? Icons.data_object_outlined : Icons.code_outlined,
                ),
                title: Text(
                  _t(_portable ? 'transfer_portable_json' : 'transfer_mal_xml'),
                ),
                subtitle: Text(
                  _t(
                    _portable ? 'transfer_json_fields' : 'transfer_xml_fields',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: Text(_t('transfer_export_list')),
              subtitle: Text(_list?.name ?? _t('transfer_export_all_lists')),
              trailing: const Icon(Icons.chevron_right),
              onTap: _busy || !_auth.canReadLibrary ? null : _chooseScope,
            ),
            const SizedBox(height: 12),
            Text(
              _t('transfer_export_states'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (_states.isEmpty)
              Text(
                _t('transfer_all_states_hint'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            Wrap(
              spacing: 8,
              children: [
                for (final status in LibraryEntryDraft.states)
                  FilterChip(
                    label: Text(_t(status)),
                    selected: _states.contains(status),
                    labelStyle: chipLabel?.copyWith(
                      color: _states.contains(status)
                          ? colors.onAccent
                          : colors.text,
                    ),
                    checkmarkColor: colors.onAccent,
                    onSelected: _busy
                        ? null
                        : (selected) {
                            selected
                                ? _states.add(status)
                                : _states.remove(status);
                            _invalidate();
                          },
                  ),
              ],
            ),
            const Divider(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_t('transfer_include_private')),
              subtitle: Text(
                _t(
                  _portable
                      ? 'transfer_private_json'
                      : 'transfer_private_detail',
                ),
              ),
              value: _private,
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                      _private = value;
                      _revision++;
                      _export = null;
                      _delivery = null;
                    }),
            ),
            if (_portable)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_t('transfer_include_memberships')),
                subtitle: Text(_t('transfer_membership_privacy')),
                value: _includeMemberships,
                onChanged: _busy
                    ? null
                    : (value) {
                        _includeMemberships = value;
                        _invalidate();
                      },
              ),
            if (_portable)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_t('transfer_include_read_links')),
                subtitle: Text(_t('transfer_export_links_help')),
                value: _includeReadLinks,
                onChanged: _busy
                    ? null
                    : (value) {
                        _includeReadLinks = value;
                        _invalidate();
                      },
              ),
            FilledButton.icon(
              onPressed: _busy || !_auth.canReadLibrary ? null : _prepare,
              icon: const Icon(Icons.description_outlined),
              label: Text(_t('transfer_prepare')),
            ),
            if (_failed) Text(_t('transfer_export_unavailable')),
            if (_delivery case final delivery?)
              Text(
                _t(switch (delivery) {
                  ShareResultStatus.success => 'transfer_export_complete',
                  ShareResultStatus.dismissed => 'transfer_export_canceled',
                  ShareResultStatus.unavailable =>
                    'transfer_export_unconfirmed',
                }),
              ),
            if (result != null) ...[
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.fact_check_outlined),
                  title: Text(_t('transfer_export_preview')),
                  subtitle: Text(
                    _t('transfer_export_result')
                        .replaceAll('{written}', '${result.exported}')
                        .replaceAll('{excluded}', '${result.excluded}')
                        .replaceAll('{fields}', '${result.omittedFields}'),
                  ),
                ),
              ),
              if (result.fieldLoss.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(_t('transfer_export_field_loss')),
                  children: [
                    for (final field in result.fieldLoss.entries)
                      ListTile(
                        dense: true,
                        title: Text(_t(field.key)),
                        trailing: Text('${field.value}'),
                      ),
                  ],
                ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: _busy || result.exported == 0
                        ? null
                        : () => _deliver(share: false),
                    icon: const Icon(Icons.save_alt),
                    label: Text(_t('transfer_save_file')),
                  ),
                  TextButton.icon(
                    onPressed: _busy || result.exported == 0
                        ? null
                        : () => _deliver(share: true),
                    icon: const Icon(Icons.ios_share),
                    label: Text(_t('transfer_share_file')),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

MalExport _encode(
  ({
    List<LibraryEntry> entries,
    bool includePrivate,
    bool includeReadLinks,
    bool portable,
    Map<int, String> listNames,
  })
  input,
) => input.portable
    ? encodePortableLibrary(
        input.entries,
        includePrivate: input.includePrivate,
        includeReadLinks: input.includeReadLinks,
        listNames: input.listNames,
      )
    : encodeMyAnimeList(input.entries, includePrivate: input.includePrivate);
