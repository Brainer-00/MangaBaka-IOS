import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/network/api_client.dart';
import 'package:mangabaka_app/core/widgets/design/mb_cover.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/widgets/catalogue_series_view.dart';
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
  final Future<({ProfileDetails? latest, bool accepted})> Function(
    String bio,
    List<String> links,
  )
  save;
  final bool Function() current;

  @override
  State<ProfileAboutEditor> createState() => _ProfileAboutEditorState();
}

class _ProfileAboutEditorState extends State<ProfileAboutEditor> {
  String _bio = '';
  List<String> _links = [];
  late ProfileDetails _baseline = widget.initial;
  bool _busy = false;
  String? _saveMessage;
  bool _exitApproved = false;
  final _form = GlobalKey<FormState>();

  static String _lineEndings(String? value) =>
      (value ?? '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');

  static String _normalUrl(String input) {
    final uri = profileWebUri(input);
    if (uri == null) return input;
    return (uri.path.isEmpty ? uri.replace(path: '/') : uri).toString();
  }

  List<String> get _cleanLinks => _links
      .map((link) => link.trim())
      .where((link) => link.isNotEmpty)
      .toList();

  bool get _bioChanged => _lineEndings(_baseline.bio) != _lineEndings(_bio);
  bool get _linksChanged => !listEquals(
    _baseline.links.map((link) => _normalUrl(link.toString())).toList(),
    _cleanLinks.map(_normalUrl).toList(),
  );
  bool get _changed => _bioChanged || _linksChanged;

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
    if (_busy ||
        !_changed ||
        !widget.current() ||
        !_form.currentState!.validate()) {
      return;
    }
    final changedBio = _bioChanged;
    final changedLinks = _linksChanged;
    setState(() {
      _busy = true;
      _saveMessage = null;
    });
    final result = await widget.save(_lineEndings(_bio), _cleanLinks);
    if (!mounted) return;
    if (!widget.current()) {
      setState(() => _busy = false);
      return;
    }
    setState(() {
      _busy = false;
      if (result.latest case final latest?) _baseline = latest;
      _exitApproved = result.latest != null && !_changed;
      if (_exitApproved) return;
      _saveMessage = result.latest == null
          ? 'profile_save_unknown'
          : (changedBio && !_bioChanged || changedLinks && !_linksChanged)
          ? 'profile_save_partial'
          : result.accepted
          ? 'profile_save_unknown'
          : 'profile_save_failed';
    });
    if (_exitApproved) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.current()) {
          Navigator.pop(context);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => _DraftScaffold(
    title: 'profile_edit_about',
    busy: _busy,
    failed: false,
    message: _saveMessage,
    canClose: _exitApproved || !_changed,
    save: widget.current() && !_busy && _changed ? _save : null,
    child: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(
            _t('profile_bio'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          TextFormField(
            initialValue: _bio,
            minLines: 4,
            maxLines: 9,
            maxLength: 2000,
            readOnly: _busy,
            decoration: InputDecoration(hintText: _t('profile_about_empty')),
            onChanged: (text) => setState(() {
              _bio = text;
              _saveMessage = null;
            }),
          ),
          for (var i = 0; i < _links.length; i++)
            TextFormField(
              initialValue: _links[i],
              readOnly: _busy,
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
                _saveMessage = null;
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
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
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
                  child: Semantics(
                    label: _t(
                      image == null
                          ? 'profile_banner_empty'
                          : 'profile_banner_crop',
                    ),
                    image: image != null,
                    child: _BannerPreview(image: image, frame: _frame),
                  ),
                ),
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
              if (image != null)
                TextButton(
                  onPressed: canEdit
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
      return DecoratedBox(
        decoration: BoxDecoration(
          color: context.colors.surfaceRaised,
          border: Border.all(color: context.colors.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: image == null
            ? Center(
                child: Icon(
                  Icons.panorama_outlined,
                  color: context.colors.textMuted,
                ),
              )
            : null,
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

class _DraftScaffold extends StatefulWidget {
  const _DraftScaffold({
    required this.title,
    required this.busy,
    required this.failed,
    required this.canClose,
    required this.save,
    required this.child,
    this.message,
  });

  final String title;
  final bool busy;
  final bool failed;
  final bool canClose;
  final VoidCallback? save;
  final Widget child;
  final String? message;

  @override
  State<_DraftScaffold> createState() => _DraftScaffoldState();
}

class _DraftScaffoldState extends State<_DraftScaffold> {
  bool _confirming = false;

  Future<void> _cancel(BuildContext context) async {
    final route = ModalRoute.of(context);
    if (widget.busy || _confirming || route?.isCurrent != true) return;
    if (widget.canClose) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _confirming = true);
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
    if (!mounted) return;
    setState(() => _confirming = false);
    if (discard == true &&
        route?.isCurrent == true &&
        !widget.busy &&
        context.mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: widget.canClose && !widget.busy,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _cancel(context);
    },
    child: Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: _t('cancel'),
          onPressed: widget.busy || _confirming ? null : () => _cancel(context),
          icon: const Icon(Icons.close),
        ),
        title: Text(_t(widget.title)),
        actions: [
          TextButton(
            onPressed: _confirming ? null : widget.save,
            child: Text(_t('save')),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.busy) const LinearProgressIndicator(),
              if (widget.failed || widget.message != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(_t(widget.message ?? 'profile_save_failed')),
                  ),
                ),
              widget.child,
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
  Timer? _debounce;
  String? _inFlightQuery;

  void _changeQuery(String query) {
    _debounce?.cancel();
    _revision++;
    _inFlightQuery = null;
    setState(() {
      _series = const [];
      _artwork = null;
      _loading = false;
      _failed = false;
    });
    if (query.trim().length >= 2) {
      _debounce = Timer(const Duration(milliseconds: 350), _load);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _api.close();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load([Series? selected]) async {
    if (!widget.current()) return;
    _debounce?.cancel();
    final query = _text.text.trim();
    if (selected == null && (query.length < 2 || query == _inFlightQuery)) {
      return;
    }
    _inFlightQuery = selected == null ? query : null;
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
          query: query,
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
      if (current()) {
        setState(() {
          _loading = false;
          _inFlightQuery = null;
        });
      }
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
            onChanged: _changeQuery,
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
                      CatalogueSeriesView(
                        series: series,
                        builder: (context, series) =>
                            series.contentRating != 'safe'
                            ? const SizedBox.shrink()
                            : ListTile(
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
