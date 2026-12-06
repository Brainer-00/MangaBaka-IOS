import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/external_url_launcher.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_screen.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/library/import/mal_export.dart';
import 'package:mangabaka_app/features/library/import/universal_import_screen.dart';
import 'package:mangabaka_app/features/library/import/transfer_origin.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/library/services/mappers/db_to_api_mapper.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';
import 'package:share_plus/share_plus.dart';

String _t(String key) => LocalizationService().translate(key);

class LibraryTransferScreen extends StatelessWidget {
  const LibraryTransferScreen({super.key});

  static void open(BuildContext context) => Navigator.of(
    context,
  ).push(AppTransitions.slideRight(const LibraryTransferScreen()));

  static const _website = 'https://mangabaka.org/my/library/import';

  Future<void> _web(BuildContext context) async {
    if (await ExternalUrlLauncher.launch(_website)) return;
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_t('profile_link_failed'))));
    }
  }

  void _native(
    BuildContext context,
    String label,
    ImportFormat format, {
    bool directAniList = false,
    bool allowExternalIds = true,
  }) {
    Navigator.of(context).push(
      AppTransitions.slideRight(
        BulkImportScreen(
          initialFormat: format,
          sourceLabel: _t(label),
          directAniList: directAniList,
          allowExternalIds: allowExternalIds,
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String key, List<Widget> rows) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 7,
          children: [
            Text(_t(key), style: Theme.of(context).textTheme.titleMedium),
            Material(
              color: context.colors.surface,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: Column(children: rows),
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
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
    leading: _serviceIcon(label, icon),
    title: Text(_t(label)),
    subtitle: Text(_t(detail)),
    trailing: Icon(
      external ? Icons.open_in_new : Icons.chevron_right,
      size: 20,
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
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 42,
        child: logo == null
            ? Icon(fallback)
            : Center(
                child: SizedBox.square(
                  dimension: 35,
                  child: logo == 'myanimelist.png'
                      ? DecoratedBox(
                          decoration: BoxDecoration(
                            color: const Color(0xFFF2F5FF),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Image.asset(
                              'assets/icons/transfer_$logo',
                              fit: BoxFit.contain,
                            ),
                          ),
                        )
                      : Image.asset(
                          'assets/icons/transfer_$logo',
                          fit: BoxFit.contain,
                        ),
                ),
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
        ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _section(context, 'transfer_import_from', [
              _row(
                'transfer_mangabaka',
                'transfer_backup_import',
                Icons.data_object,
                () => _web(context),
                external: true,
              ),
              _row(
                'transfer_mal',
                'transfer_mal_import',
                Icons.code,
                () =>
                    _native(context, 'transfer_mal', ImportFormat.myAnimeList),
              ),
              _row(
                'transfer_anilist',
                'transfer_anilist_import',
                Icons.cloud_download_outlined,
                () => _native(
                  context,
                  'transfer_anilist',
                  ImportFormat.json,
                  directAniList: true,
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
                ),
              ),
              _row(
                'transfer_comick',
                'transfer_csv_import',
                Icons.table_chart_outlined,
                () => _native(context, 'transfer_comick', ImportFormat.csv),
              ),
              _row(
                'transfer_universal',
                'transfer_universal_import',
                Icons.tune,
                () => Navigator.of(context).push(
                  AppTransitions.slideRight(const UniversalImportScreen()),
                ),
              ),
              _row(
                'transfer_titles',
                'transfer_text_import',
                Icons.notes,
                () => _native(context, 'transfer_titles', ImportFormat.plain),
              ),
            ]),
            _section(context, 'transfer_through_mal', [
              _row(
                'transfer_kitsu',
                'transfer_malscraper',
                Icons.code,
                () => _native(
                  context,
                  'transfer_kitsu',
                  ImportFormat.myAnimeList,
                  allowExternalIds: false,
                ),
              ),
              _row(
                'transfer_anime_planet',
                'transfer_malscraper',
                Icons.code,
                () => _native(
                  context,
                  'transfer_anime_planet',
                  ImportFormat.myAnimeList,
                  allowExternalIds: false,
                ),
              ),
            ]),
            _section(context, 'transfer_export_to', [
              _row(
                'transfer_mangabaka',
                'transfer_backup_export',
                Icons.data_object,
                () => _web(context),
                external: true,
              ),
              _row(
                'transfer_mal',
                'transfer_mal_export',
                Icons.code,
                () => Navigator.of(
                  context,
                ).push(AppTransitions.slideRight(const _MalExportScreen())),
              ),
            ]),
            _section(context, 'transfer_reading_apps', [
              _row(
                'transfer_mihon',
                'transfer_mihon_titles',
                Icons.auto_stories_outlined,
                () => _native(context, 'transfer_mihon', ImportFormat.plain),
              ),
              _row(
                'transfer_mihon_tracker',
                'transfer_tracker_website',
                Icons.sync_alt,
                () => _web(context),
                external: true,
              ),
            ]),
          ],
        ),
      ),
    ),
  );
}

class _MalExportScreen extends StatefulWidget {
  const _MalExportScreen();

  @override
  State<_MalExportScreen> createState() => _MalExportScreenState();
}

class _MalExportScreenState extends State<_MalExportScreen> {
  final _library = getIt<LibraryService>();
  final _auth = getIt<ProfileAuthService>();
  bool _private = false;
  bool _busy = false;
  bool _failed = false;
  MalExport? _export;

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
    _invalidate();
  }

  void _invalidate() {
    setState(() {
      _revision++;
      _export = null;
      _busy = false;
    });
  }

  Future<void> _prepare() async {
    final origin = TransferOrigin(_auth, context);
    final lease = _library.currentLease;
    if (lease == null || !origin.current || _busy) return;
    final revision = ++_revision;
    final includePrivate = _private;
    bool current() =>
        origin.current &&
        _revision == revision &&
        identical(_library.currentLease, lease);
    setState(() {
      _export = null;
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
        return rows.map(DbToApiMapper.ownedEntryFromDb).toList(growable: false);
      });
      if (!current()) return;
      final data = await compute(_encode, (
        entries: entries,
        includePrivate: includePrivate,
      ));
      if (current()) setState(() => _export = data);
    } catch (_) {
      if (current()) setState(() => _failed = true);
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
    });
    try {
      const name = 'EirenYu-MyAnimeList.xml';
      if (share) {
        final box = context.findRenderObject() as RenderBox?;
        final origin = box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size;
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile.fromData(
                data.bytes,
                mimeType: 'application/xml',
                name: name,
              ),
            ],
            fileNameOverrides: const [name],
            sharePositionOrigin: origin,
          ),
        );
      } else {
        await FilePicker.saveFile(
          fileName: name,
          bytes: data.bytes,
          mimeType: 'application/xml',
        );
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

  @override
  Widget build(BuildContext context) {
    final result = _export;
    return Scaffold(
      appBar: AppBar(title: Text(_t('transfer_mal_export'))),
      body: WidgetUtils.responsiveConstraint(
        ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(_t('transfer_export_scope')),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_t('transfer_include_private')),
              subtitle: Text(_t('transfer_private_detail')),
              value: _private,
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                      _private = value;
                      _revision++;
                      _export = null;
                    }),
            ),
            FilledButton.icon(
              onPressed: _busy || !_auth.canReadLibrary ? null : _prepare,
              icon: const Icon(Icons.description_outlined),
              label: Text(_t('transfer_prepare')),
            ),
            if (_failed) Text(_t('transfer_export_unavailable')),
            if (result != null) ...[
              const SizedBox(height: 12),
              Text(
                _t('transfer_export_result')
                    .replaceAll('{written}', '${result.exported}')
                    .replaceAll('{excluded}', '${result.excluded}')
                    .replaceAll('{fields}', '${result.omittedFields}'),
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

MalExport _encode(({List<LibraryEntry> entries, bool includePrivate}) input) =>
    encodeMyAnimeList(input.entries, includePrivate: input.includePrivate);
