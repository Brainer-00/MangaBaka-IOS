import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/network/api_client.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/features/profile/services/owner_profile_service.dart';

String _t(String key) => LocalizationService().translate(key);

class ProfileAboutEditor extends StatefulWidget {
  const ProfileAboutEditor({
    super.key,
    required this.initial,
    required this.save,
    required this.current,
  });

  final ProfileDetails initial;
  final Future<bool> Function(String bio, List<String> links) save;
  final bool Function() current;

  @override
  State<ProfileAboutEditor> createState() => _ProfileAboutEditorState();
}

class _ProfileAboutEditorState extends State<ProfileAboutEditor> {
  String _bio = '';
  List<String> _links = [];
  bool _changed = false;
  bool _busy = false;
  bool _failed = false;
  bool _exitApproved = false;
  final _form = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _bio = widget.initial.bio ?? '';
    _links = List.generate(
      5,
      (index) => widget.initial.links.elementAtOrNull(index)?.toString() ?? '',
    );
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate() || !widget.current() || _busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    final success = await widget.save(
      _bio,
      _links
          .map((link) => link.trim())
          .where((link) => link.isNotEmpty)
          .toList(),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = !success;
      _exitApproved = success;
    });
    if (success) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(context);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => _DraftScaffold(
    title: 'profile_edit_about',
    busy: _busy,
    failed: _failed,
    canClose: _exitApproved || !_changed,
    save: widget.current() && !_busy && _changed ? _save : null,
    child: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          TextFormField(
            initialValue: _bio,
            minLines: 4,
            maxLines: 9,
            maxLength: 2000,
            decoration: InputDecoration(
              labelText: _t('profile_bio'),
              alignLabelWithHint: true,
            ),
            onChanged: (text) => setState(() {
              _bio = text;
              _changed = true;
            }),
          ),
          for (var i = 0; i < _links.length; i++)
            TextFormField(
              initialValue: _links[i],
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.link),
                labelText: '${_t('profile_link')} ${i + 1}',
              ),
              validator: (value) {
                final input = value?.trim() ?? '';
                return input.isEmpty ||
                        (input.runes.length <= 500 &&
                            profileWebUri(input) != null)
                    ? null
                    : _t('profile_invalid_link');
              },
              onChanged: (text) => setState(() {
                _links[i] = text;
                _changed = true;
              }),
            ),
        ],
      ),
    ),
  );
}

typedef ProfileBannerFile = ({Uint8List bytes, String extension});

class ProfileBannerEditor extends StatefulWidget {
  const ProfileBannerEditor({
    super.key,
    required this.initial,
    required this.current,
    required this.save,
    required this.remove,
    required this.allowExistingImage,
    required this.allowSafeArtwork,
    required this.granted,
  });

  final ProfileDetails initial;
  final bool allowExistingImage;
  final bool allowSafeArtwork;
  final bool Function() granted;
  final bool Function() current;
  final Future<BannerSaveResult> Function(
    ProfileDetails baseline,
    BannerFrame frame,
    ProfileBannerFile? file,
    int? artworkId,
  )
  save;
  final Future<bool> Function() remove;

  @override
  State<ProfileBannerEditor> createState() => _ProfileBannerEditorState();
}

class _ProfileBannerEditorState extends State<ProfileBannerEditor> {
  late BannerFrame _frame;
  late ProfileDetails _baseline;
  BannerSaveState? _saveState;
  late BannerFrame _gestureFrame;
  Offset _gestureStart = Offset.zero;
  ProfileBannerFile? _file;
  BannerArtwork? _artwork;
  Uri? _existing;
  bool _busy = false;
  bool _failed = false;
  bool _invalidFile = false;
  bool _dirty = false;
  bool _exitApproved = false;
  bool _pendingReadback = false;

  @override
  void initState() {
    super.initState();
    _baseline = widget.initial;
    _frame = _baseline.frame;
    _existing = widget.allowExistingImage ? widget.initial.banner : null;
  }

  Future<void> _pick() async {
    setState(() {
      _busy = true;
      _invalidFile = false;
    });
    try {
      final result = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'gif', 'avif'],
      );
      if (!mounted || !widget.current() || result == null) return;
      final file = result;
      final size = file.lengthSync() ?? await file.length();
      final path = file.path;
      final extension = file.extension?.toLowerCase();
      if (path == null ||
          extension == null ||
          size == null ||
          size <= 0 ||
          size > OwnerProfileService.maxBannerBytes) {
        throw const FormatException();
      }
      if (!mounted || !widget.current()) return;
      final reader = await File(path).open();
      final Uint8List bytes;
      try {
        bytes = await reader.read(OwnerProfileService.maxBannerBytes + 1);
      } finally {
        await reader.close();
      }
      if (!mounted || !widget.current()) return;
      if (bytes.isEmpty || bytes.length > OwnerProfileService.maxBannerBytes) {
        throw const FormatException();
      }
      // Decode a preview to reject malformed and unsupported files before sending.
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 900,
        allowUpscaling: false,
      );
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      if (!mounted || !widget.current()) return;
      setState(() {
        _file = (bytes: bytes, extension: extension);
        _artwork = null;
        _dirty = true;
      });
    } catch (_) {
      if (mounted && widget.current()) setState(() => _invalidFile = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseArtwork() async {
    final selected = await Navigator.of(context).push<BannerArtwork>(
      MaterialPageRoute(
        builder: (_) => _CatalogueBannerPicker(current: widget.granted),
      ),
    );
    if (!mounted || !widget.current() || selected == null) return;
    setState(() {
      _artwork = selected;
      _file = null;
      _dirty = true;
    });
  }

  Future<void> _save() async {
    if (!widget.current() || _busy) return;
    setState(() {
      _failed = false;
      _busy = true;
    });
    final result = await widget.save(_baseline, _frame, _file, _artwork?.id);
    if (!mounted || !widget.current()) return;
    setState(() {
      _busy = false;
      _saveState = result.state;
      _exitApproved = result.state == BannerSaveState.verified;
      _pendingReadback = result.requiresReload;
      if (result.discardUpload) {
        _file = null;
        if (result.confirmed case final confirmed?
            when !result.requiresReload) {
          _baseline = confirmed;
          _existing = confirmed.banner;
        }
      }
    });
    _closeAfterSave();
  }

  Future<void> _remove() async {
    if (_busy || !widget.current()) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_t('profile_remove_banner')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t('profile_remove')),
          ),
        ],
      ),
    );
    if (!mounted || !widget.current() || confirmed != true) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    final success = await widget.remove();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = !success;
      _exitApproved = success;
    });
    _closeAfterSave();
  }

  void _closeAfterSave() {
    if (!_exitApproved) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final shown = _artwork?.url ?? _existing;
    final ImageProvider? image = _file != null
        ? ResizeImage(
            MemoryImage(_file!.bytes),
            width: 1200,
            allowUpscaling: false,
          )
        : shown == null
        ? null
        : NetworkImage(shown.toString());
    final canEdit = !_busy && widget.current() && !_pendingReadback;
    return _DraftScaffold(
      title: 'profile_edit_banner',
      busy: _busy,
      failed: _failed,
      canClose: _exitApproved || !_dirty,
      save: _dirty && canEdit ? _save : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          AspectRatio(
            aspectRatio: 4,
            child: LayoutBuilder(
              builder: (context, constraints) => GestureDetector(
                onScaleStart: !canEdit || image == null
                    ? null
                    : (details) {
                        _gestureStart = details.localFocalPoint;
                        _gestureFrame = _frame;
                      },
                onScaleUpdate: !canEdit || image == null
                    ? null
                    : (details) {
                        final drag = details.localFocalPoint - _gestureStart;
                        setState(() {
                          _dirty = true;
                          _frame = BannerFrame(
                            x:
                                (_gestureFrame.x -
                                        drag.dx * 100 / constraints.maxWidth)
                                    .clamp(0, 100),
                            y:
                                (_gestureFrame.y -
                                        drag.dy * 100 / constraints.maxHeight)
                                    .clamp(0, 100),
                            zoom: (_gestureFrame.zoom * details.scale).clamp(
                              10,
                              300,
                            ),
                          );
                        });
                      },
                child: _BannerPreview(image: image, frame: _frame),
              ),
            ),
          ),
          if (_saveState case final state?
              when state != BannerSaveState.verified)
            Text(
              _t('profile_banner_${state.name}'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (image != null) Text(_t('profile_banner_instructions')),
          if (image != null)
            Slider(
              value: _frame.zoom,
              min: 10,
              max: 300,
              divisions: 290,
              label: '${_frame.zoom.round()}%',
              semanticFormatterCallback: (value) => '${value.round()}%',
              onChanged: !canEdit
                  ? null
                  : (zoom) => setState(() {
                      _dirty = true;
                      _frame = BannerFrame(
                        x: _frame.x,
                        y: _frame.y,
                        zoom: zoom,
                      );
                    }),
            ),
          if (_invalidFile) Text(_t('profile_banner_invalid')),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: canEdit ? _pick : null,
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(_t('profile_choose_banner')),
              ),
              if (widget.allowSafeArtwork)
                OutlinedButton.icon(
                  onPressed: canEdit ? _chooseArtwork : null,
                  icon: const Icon(Icons.image_search),
                  label: Text(_t('profile_choose_artwork')),
                ),
              TextButton(
                onPressed: canEdit && image != null
                    ? () => setState(() {
                        _dirty = true;
                        _frame = const BannerFrame();
                      })
                    : null,
                child: Text(_t('reset')),
              ),
              if (widget.initial.banner != null)
                TextButton(
                  onPressed: canEdit ? _remove : null,
                  child: Text(_t('profile_remove_banner')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BannerPreview extends StatefulWidget {
  const _BannerPreview({required this.image, required this.frame});
  final ImageProvider? image;
  final BannerFrame frame;

  @override
  State<_BannerPreview> createState() => _BannerPreviewState();
}

class _BannerPreviewState extends State<_BannerPreview> {
  ImageStream? _stream;
  Size? _natural;
  late final _listener = ImageStreamListener((info, sync) {
    final size = Size(
      info.image.width.toDouble(),
      info.image.height.toDouble(),
    );
    info.dispose();
    if (sync) {
      _natural = size;
    } else if (mounted) {
      setState(() => _natural = size);
    }
  }, onError: (Object _, StackTrace? _) {});

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_BannerPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.image != oldWidget.image) _resolve();
  }

  void _resolve() {
    final stream = widget.image?.resolve(
      createLocalImageConfiguration(context),
    );
    if (_stream?.key == stream?.key) return;
    _stream?.removeListener(_listener);
    _stream = stream;
    _natural = null;
    stream?.addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.image;
    final natural = _natural;
    final frame = widget.frame;
    if (image == null || natural == null || natural.isEmpty) {
      return ColoredBox(
        color: context.colors.surfaceRaised,
        child: const Center(child: Icon(Icons.landscape_outlined)),
      );
    }
    return LayoutBuilder(
      builder: (context, limits) {
        final width = limits.maxWidth;
        final height = limits.maxHeight;
        final scale =
            math.max(width / natural.width, height / natural.height) *
            frame.zoom /
            100;
        final imageWidth = natural.width * scale;
        final imageHeight = natural.height * scale;
        final extraX = width - imageWidth;
        final extraY = height - imageHeight;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (extraX > 0 || extraY > 0)
              ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: Image(
                  image: image,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            Positioned(
              width: imageWidth,
              height: imageHeight,
              left: extraX * (extraX > 0 ? .5 : frame.x / 100),
              top: extraY * (extraY > 0 ? .5 : frame.y / 100),
              child: Image(
                image: image,
                fit: BoxFit.fill,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DraftScaffold extends StatelessWidget {
  const _DraftScaffold({
    required this.title,
    required this.busy,
    required this.failed,
    required this.canClose,
    required this.save,
    required this.child,
  });

  final String title;
  final bool busy;
  final bool failed;
  final bool canClose;
  final VoidCallback? save;
  final Widget child;

  Future<void> _cancel(BuildContext context) async {
    if (busy) return;
    if (canClose) {
      Navigator.of(context).pop();
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_t('profile_discard')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t('profile_discard_action')),
          ),
        ],
      ),
    );
    if (discard == true && context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: canClose && !busy,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _cancel(context);
    },
    child: Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: _t('cancel'),
          onPressed: busy ? null : () => _cancel(context),
          icon: const Icon(Icons.close),
        ),
        title: Text(_t(title)),
        actions: [TextButton(onPressed: save, child: Text(_t('save')))],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (busy) const LinearProgressIndicator(),
              if (failed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Text(_t('profile_save_failed')),
                ),
              child,
            ],
          ),
        ),
      ),
    ),
  );
}

class _CatalogueBannerPicker extends StatefulWidget {
  const _CatalogueBannerPicker({required this.current});
  final bool Function() current;

  @override
  State<_CatalogueBannerPicker> createState() => _CatalogueBannerPickerState();
}

class _CatalogueBannerPickerState extends State<_CatalogueBannerPicker> {
  final _api = ApiClient(healthContext: 'profile-artwork');
  final _text = TextEditingController();
  List<Series> _series = const [];
  List<BannerArtwork>? _artwork;
  bool _loading = false;
  bool _failed = false;
  int _revision = 0;

  @override
  void dispose() {
    _api.close();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load([Series? selected]) async {
    if (!widget.current()) return;
    final revision = ++_revision;
    bool current() =>
        mounted &&
        revision == _revision &&
        widget.current() &&
        ModalRoute.of(context)?.isCurrent == true;
    setState(() {
      _loading = true;
      _failed = false;
      _artwork = null;
    });
    try {
      if (selected == null) {
        final page = await getIt<SeriesSearchService>().searchCatalogue(
          query: _text.text.trim(),
          filters: SearchFilters(),
          sortBy: 'relevance_desc',
          page: 1,
          allowedRatings: const {'safe'},
        );
        if (current()) {
          setState(
            () => _series = page.items
                .where(
                  (series) =>
                      series.state == 'active' &&
                      series.mergedWith == null &&
                      series.contentRating == 'safe' &&
                      int.tryParse(series.id) != null,
                )
                .toList(),
          );
        }
      } else {
        final artwork = await catalogBannerArtwork(_api, selected.id);
        if (current()) setState(() => _artwork = artwork);
      }
    } catch (_) {
      if (current()) setState(() => _failed = true);
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_t('profile_choose_artwork'))),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: _text,
            textInputAction: TextInputAction.search,
            onSubmitted: (query) {
              if (query.trim().isNotEmpty) _load();
            },
            decoration: InputDecoration(
              hintText: _t('mix_seed_search_hint'),
              suffixIcon: IconButton(
                icon: const Icon(Icons.search),
                tooltip: _t('browse_search'),
                onPressed: () {
                  if (_text.text.trim().isNotEmpty) _load();
                },
              ),
            ),
          ),
        ),
        if (_loading) const LinearProgressIndicator(),
        if (_failed) Text(_t('profile_artwork_unavailable')),
        if (_artwork?.isEmpty == true) Text(_t('profile_artwork_unavailable')),
        Expanded(
          child: ListView(
            children: _artwork == null
                ? [
                    for (final series in _series)
                      ListTile(
                        leading: MbCover(
                          url: series.coverUrl,
                          contentRating: series.contentRating,
                          width: 32,
                          height: 44,
                          radius: 4,
                          memCacheWidth: 80,
                        ),
                        title: Text(series.preferredTitle),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _loading ? null : () => _load(series),
                      ),
                  ]
                : [
                    for (final art in _artwork!)
                      ListTile(
                        leading: MbCover(
                          url: art.url.toString(),
                          contentRating: 'safe',
                          width: 72,
                          height: 42,
                          radius: 4,
                          memCacheWidth: 160,
                        ),
                        title: Text(_t('profile_use_artwork')),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          if (widget.current()) Navigator.pop(context, art);
                        },
                      ),
                  ],
          ),
        ),
      ],
    ),
  );
}
