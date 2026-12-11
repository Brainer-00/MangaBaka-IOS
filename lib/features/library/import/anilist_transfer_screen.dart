import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/widgets/design/mb_screen_header.dart';
import 'package:mangabaka_app/features/library/import/anilist_connection.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_screen.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/library/import/import_sources.dart';
import 'package:mangabaka_app/features/library/import/transfer_origin.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/shared/transitions/app_transitions.dart';

class AniListTransferScreen extends StatefulWidget {
  const AniListTransferScreen({
    super.key,
    this.createImporter,
    this.createConnection,
  });

  final AniListImporter Function()? createImporter;
  final AniListConnection Function(String owner, AniListImporter importer)?
  createConnection;

  @override
  State<AniListTransferScreen> createState() => _AniListTransferScreenState();
}

class _AniListTransferScreenState extends State<AniListTransferScreen> {
  final _auth = getIt<ProfileAuthService>();
  final _user = TextEditingController();
  late TransferIdentity _identity;
  AniListImporter? _importer;
  AniListConnection? _connection;
  bool _busy = false;
  bool _authorizing = false;
  String? _error;
  Timer? _cooldownTimer;
  late final AppLifecycleListener _lifecycle;
  bool get _supportsConnect => defaultTargetPlatform == TargetPlatform.iOS;
  String _t(String key) => LocalizationService().translate(key);

  @override
  void initState() {
    super.initState();
    _identity = transferIdentity(_auth);
    _auth.addListener(_accountChanged);
    _lifecycle = AppLifecycleListener(
      onResume: _updateCooldown,
      onPause: _stopCooldown,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _prepare();
    });
  }

  void _accountChanged() {
    final next = transferIdentity(_auth);
    if (next == _identity) return;
    _identity = next;
    _discard();
    _user.clear();
    setState(() => _error = null);
    _prepare();
  }

  void _discard() {
    _stopCooldown();
    if (_authorizing) unawaited(AniListConnection.cancelBrowser());
    _authorizing = false;
    _importer?.dispose();
    _importer = null;
    _connection = null;
    _busy = false;
  }

  void _prepare() {
    final owner = _identity.lease?.owner.id;
    if (owner == null || !_auth.canReadLibrary) return;
    final importer = widget.createImporter?.call() ?? AniListImporter();
    _importer = importer;
    if (!_supportsConnect) {
      setState(() {});
      _updateCooldown();
      return;
    }
    final connection =
        widget.createConnection?.call(owner, importer) ??
        AniListConnection(ownerId: owner, importer: importer);
    _connection = connection;
    unawaited(
      _run((origin) => connection.restore(current: () => origin.current)),
    );
  }

  Future<void> _run(Future<void> Function(TransferOrigin) action) async {
    if (_busy || _importer == null) return;
    final origin = TransferOrigin(_auth, context);
    if (!origin.current) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(origin);
    } on ImportSourceException catch (failure) {
      if (origin.authorized) setState(() => _error = failure.key);
    } catch (_) {
      if (origin.authorized) setState(() => _error = 'anilist_auth_failed');
    } finally {
      if (origin.authorized) {
        setState(() => _busy = false);
        _updateCooldown();
      }
    }
  }

  void _stopCooldown() {
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
  }

  void _updateCooldown() {
    if (!mounted || _importer == null) return;
    _stopCooldown();
    final remaining = _importer!.remainingCooldown;
    setState(() {});
    if (remaining > Duration.zero) {
      _cooldownTimer = Timer(
        remaining < const Duration(seconds: 1)
            ? remaining
            : const Duration(seconds: 1),
        _updateCooldown,
      );
    }
  }

  Future<void> _connect() => _run((origin) async {
    _authorizing = true;
    try {
      await _connection!.connect(current: () => origin.current);
    } finally {
      if (origin.authorized) _authorizing = false;
    }
  });

  Future<void> _load({required bool connected}) => _run((origin) async {
    FocusScope.of(context).unfocus();
    final user = _user.text.trim();
    final report = await (connected
        ? _connection!.loadLibrary(current: () => origin.current)
        : _importer!.fetch(user, current: () => origin.current));
    if (!mounted || !origin.writable) return;
    Navigator.of(context).push(
      AppTransitions.hierarchy(
        context,
        BulkImportScreen(
          sourceLabel: _t('transfer_anilist'),
          initialFormat: ImportFormat.json,
          initialInput: report,
          preparedSource: true,
        ),
      ),
    );
  });

  @override
  void dispose() {
    _auth.removeListener(_accountChanged);
    _lifecycle.dispose();
    _discard();
    _user.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connection = _connection;
    final viewer = connection?.account;
    final avatar = viewer?.avatar;
    final cooldown = _importer?.remainingCooldown ?? Duration.zero;
    final waiting = cooldown > Duration.zero;
    final enabled = _importer != null && !_busy && !waiting;
    final reconnect = _error == 'anilist_reconnect_required';
    return Scaffold(
      appBar: AppBar(title: Text(_t('transfer_anilist'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 32),
        children: [
          MbSectionHeader(
            title: _t('anilist_source_heading'),
            padding: const EdgeInsets.only(bottom: 10),
          ),
          Text(_t('anilist_history_limits')),
          const SizedBox(height: 18),
          if (_busy) ...[
            Semantics(liveRegion: true, child: Text(_t('anilist_loading'))),
            const SizedBox(height: 8),
            const LinearProgressIndicator(minHeight: 2),
            const SizedBox(height: 12),
          ],
          if (waiting || _error != null && _error != 'anilist_limited') ...[
            Semantics(
              liveRegion: true,
              child: Text(
                waiting
                    ? _t('anilist_retry_in').replaceAll(
                        '{seconds}',
                        '${(cooldown.inMilliseconds + 999) ~/ 1000}',
                      )
                    : _t(_error!),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (connection != null) ...[
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    leading: avatar != null
                        ? CircleAvatar(
                            foregroundImage: ResizeImage(
                              NetworkImage(avatar),
                              width: 112,
                            ),
                            child: const Icon(Icons.person_outline),
                          )
                        : const CircleAvatar(child: Icon(Icons.person_outline)),
                    title: Text(viewer?.name ?? _t('anilist_connect')),
                    subtitle: Text(
                      _t(
                        reconnect
                            ? 'anilist_connection_expired'
                            : viewer == null
                            ? 'anilist_disconnected'
                            : 'anilist_connected',
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if (viewer != null)
                          FilledButton(
                            onPressed:
                                enabled && _auth.canWriteLibrary && !reconnect
                                ? () => _load(connected: true)
                                : null,
                            child: Text(_t('anilist_load')),
                          ),
                        OutlinedButton(
                          onPressed: enabled ? _connect : null,
                          child: Text(
                            _t(
                              viewer == null
                                  ? 'anilist_connect'
                                  : 'anilist_switch',
                            ),
                          ),
                        ),
                        if (viewer != null || reconnect)
                          TextButton(
                            onPressed: !_busy
                                ? () => _run((_) => connection.disconnect())
                                : null,
                            child: Text(_t('anilist_disconnect')),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
          ],
          Text(
            _t('anilist_public_heading'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(_t('anilist_public_limit')),
          const SizedBox(height: 12),
          TextField(
            enabled: enabled,
            controller: _user,
            autocorrect: false,
            textInputAction: TextInputAction.go,
            decoration: InputDecoration(labelText: _t('import_username')),
            onSubmitted: (_) {
              if (enabled && _auth.canWriteLibrary) _load(connected: false);
            },
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: enabled && _auth.canWriteLibrary
                ? () => _load(connected: false)
                : null,
            child: Text(_t('anilist_load_public')),
          ),
          if (_identity.lease == null) Text(_t('login_prompt_profile')),
          const SizedBox(height: 18),
          Text(_t('anilist_field_coverage')),
        ],
      ),
    );
  }
}
