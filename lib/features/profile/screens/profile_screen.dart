import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';
import 'package:mangabaka_app/core/motion/app_haptics.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';
import 'package:mangabaka_app/core/widgets/mb_pull_to_refresh.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/mixins/profile_data_mixin.dart';
import 'package:mangabaka_app/features/profile/screens/settings_screen.dart';
import 'package:mangabaka_app/features/profile/services/owner_profile_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_metrics.dart';
import 'package:mangabaka_app/features/profile/services/snapshot_service.dart';
import 'package:mangabaka_app/features/profile/services/statistics_service.dart';
import 'package:mangabaka_app/features/profile/widgets/login/mb_login_prompt.dart';
import 'package:mangabaka_app/features/profile/widgets/profile_activity.dart';
import 'package:mangabaka_app/features/profile/widgets/profile_editors.dart';
import 'package:mangabaka_app/features/profile/widgets/snapshot/profile_snapshot_section.dart';
import 'package:mangabaka_app/features/profile/widgets/statistics/profile_dashboard.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/screens/full_screen_image_screen.dart';
import 'package:mangabaka_app/features/series/screens/series_detail_screen.dart';
import 'package:mangabaka_app/shared/widgets/app_shortcuts.dart';
import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';
import 'package:url_launcher/url_launcher.dart';

String _t(String key) => LocalizationService().translate(key);

typedef _ProfileContext = ({
  int session,
  int profileGrant,
  int libraryGrant,
  LibraryCacheLease? lease,
  bool signedIn,
});

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.service});

  final OwnerProfileService? service;

  @override
  State<ProfileScreen> createState() => ProfileScreenState();
}

class ProfileScreenState extends State<ProfileScreen>
    with
        SingleTickerProviderStateMixin,
        WidgetsBindingObserver,
        ProfileDataMixin {
  @override
  final auth = getIt<ProfileAuthService>();
  @override
  final libraryService = getIt<LibraryService>();
  @override
  final snapshotService = getIt<SnapshotService>();
  @override
  late final statisticsService = StatisticsService(getIt<AppDatabase>(), auth);
  late final _service = widget.service ?? OwnerProfileService(auth);
  late final _tabs = MbTabController(length: 3, vsync: this);
  final _settings = SettingsManager();
  final _outerScroll = ScrollController();
  final _avatarHeroTag = 'profile-avatar-${UniqueKey()}';
  final _bannerHeroTag = 'profile-banner-${UniqueKey()}';

  late _ProfileContext _owner;
  late Set<String> _ratings;
  int _revision = 0;
  int _profileRead = 0;
  int _activityRead = 0;
  Future<void>? _activityRequest;
  Future<void>? _refreshRequest;
  bool _activityReset = false;
  int _metricRead = 0;
  StreamSubscription<List<LibraryEntry>>? _librarySubscription;
  ProfileDetails? _details;
  Map<DateTime, int>? _heatmap;
  ProfileMetrics? _metrics;
  final _cards = <String, ActivityCard>{};
  final _filters = <String, String>{};
  final _usedCursors = <String>{};
  String? _cursor;
  bool _profileLoading = false;
  bool _profileFailed = false;
  bool _activityLoading = false;
  bool _activityFailed = false;
  bool _activityRetryRefresh = false;
  bool _activityInitialized = false;
  bool _metricsIncomplete = false;
  bool _avatarHandoff = false;
  bool _upgrading = false;

  _ProfileContext get _currentOwner => (
    session: auth.sessionGeneration,
    profileGrant: auth.profileAuthorizationGeneration,
    libraryGrant: auth.libraryAuthorizationGeneration,
    lease: auth.libraryLease,
    signedIn: auth.isLoggedIn,
  );

  bool _current(int revision) =>
      mounted &&
      revision == _revision &&
      _owner == _currentOwner &&
      setEquals(
        _ratings,
        ContentRatingFilter.allowed(_settings.contentPreferences),
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _owner = _currentOwner;
    _ratings = ContentRatingFilter.allowed(_settings.contentPreferences);
    profile = auth.cachedProfile;
    loading = false;
    auth.addListener(_contextChanged);
    _settings.addListener(_contextChanged);
    libraryService.syncStatus.addListener(_syncChanged);
    if (_owner.signedIn) {
      _watchMetrics();
      unawaited(_loadProfile(refreshIdentity: true));
      unawaited(_loadActivity(reset: true));
      _loadRails();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tabs.reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _avatarHandoff) {
      _avatarHandoff = false;
      unawaited(_loadProfile(refreshIdentity: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    auth.removeListener(_contextChanged);
    _settings.removeListener(_contextChanged);
    libraryService.syncStatus.removeListener(_syncChanged);
    _tabs.dispose();
    _outerScroll.dispose();
    unawaited(_librarySubscription?.cancel());
    if (widget.service == null) _service.dispose();
    super.dispose();
  }

  void _contextChanged() {
    if (!mounted) return;
    final owner = _currentOwner;
    final ratings = ContentRatingFilter.allowed(_settings.contentPreferences);
    if (owner == _owner && setEquals(ratings, _ratings)) {
      if (!identical(profile, auth.cachedProfile)) {
        setState(() => profile = auth.cachedProfile);
      }
      return;
    }
    final accountChanged =
        owner.session != _owner.session || owner.signedIn != _owner.signedIn;
    setState(() {
      _revision++;
      _owner = owner;
      _ratings = ratings;
      profile = auth.cachedProfile;
      _details = null;
      _heatmap = null;
      _metrics = null;
      _metricsIncomplete = false;
      _profileLoading = false;
      _profileFailed = false;
      _avatarHandoff = false;
      _cards.clear();
      _cursor = null;
      _usedCursors.clear();
      _activityInitialized = false;
      _activityLoading = false;
      _activityRequest = null;
      _refreshRequest = null;
      _activityFailed = false;
      if (accountChanged) {
        _filters.clear();
      }
      if (!_ratings.contains(_filters['content_rating'])) {
        _filters.remove('content_rating');
      }
      clearPrivateProfileData();
    });
    if (accountChanged) _tabs.index = 0;
    _watchMetrics();
    if (owner.signedIn) {
      _loadRails();
      unawaited(_loadProfile(refreshIdentity: profile == null));
      unawaited(_loadActivity(reset: true));
    }
  }

  void _watchMetrics() {
    unawaited(_librarySubscription?.cancel());
    if (!auth.canReadLibrary || _owner.lease == null) return;
    final revision = _revision;
    _librarySubscription = libraryService.watchEntriesFromDb().listen(
      (entries) async {
        final read = ++_metricRead;
        final eligible = [
          for (final entry in entries)
            if (_ratings.contains(entry.series.contentRating)) entry,
        ];
        try {
          final date = DateTime.now();
          final today = DateTime.utc(date.year, date.month, date.day);
          final summary = await compute(_metricsFor, (
            entries: eligible,
            today: today,
          ));
          final incomplete = await libraryService.isLibraryIncomplete();
          if (!_current(revision) || read != _metricRead) return;
          setState(() {
            _metrics = summary;
            _metricsIncomplete = incomplete;
          });
        } catch (_) {
          if (_current(revision) && read == _metricRead) {
            setState(() {
              _metrics = null;
              _metricsIncomplete = true;
            });
          }
        }
      },
      onError: (Object _, StackTrace _) {
        if (_current(revision)) {
          setState(() {
            _metrics = null;
            _metricsIncomplete = true;
          });
        }
      },
    );
  }

  void _syncChanged() {
    final revision = _revision;
    unawaited(
      libraryService
          .isLibraryIncomplete()
          .then((incomplete) {
            if (_current(revision) && _metricsIncomplete != incomplete) {
              setState(() => _metricsIncomplete = incomplete);
            }
          })
          .catchError((Object _) {}),
    );
  }

  void _loadRails() {
    unawaited(fetchRecentlyChanged(initial: true));
    unawaited(fetchRecentlyAdded(initial: true));
  }

  Future<void> _loadProfile({bool refreshIdentity = false}) async {
    if (!auth.isLoggedIn || _profileLoading) return;
    final read = ++_profileRead;
    final revision = _revision;
    bool current() => _current(revision) && read == _profileRead;
    setState(() {
      _profileLoading = true;
      _profileFailed = false;
    });
    try {
      if (refreshIdentity) {
        try {
          final identity = await auth.fetchProfile(forceRefresh: true);
          if (current()) setState(() => profile = identity);
        } catch (_) {
          if (current()) setState(() => _profileFailed = true);
        }
      }
      if (!current() || !auth.canReadProfile) return;
      await Future.wait([
        _service.profile(current).then((details) {
          if (current()) setState(() => _details = details);
        }),
        _service.heatmap(_ratings, current).then((heatmap) {
          if (current()) setState(() => _heatmap = heatmap);
        }),
      ]);
    } catch (_) {
      if (current()) setState(() => _profileFailed = true);
    } finally {
      if (current()) setState(() => _profileLoading = false);
    }
  }

  Future<void> _loadActivity({bool reset = false, bool clear = false}) {
    final inFlight = _activityRequest;
    if (!clear && inFlight != null && (!reset || _activityReset)) {
      return inFlight;
    }
    if (!auth.canReadLibrary || (!reset && _cursor == null)) {
      return Future.value();
    }
    _activityReset = reset;
    late final Future<void> request;
    request = _readActivity(reset: reset, clear: clear).whenComplete(() {
      if (identical(_activityRequest, request)) _activityRequest = null;
    });
    return _activityRequest = request;
  }

  Future<void> _readActivity({required bool reset, required bool clear}) async {
    final revision = _revision;
    final read = ++_activityRead;
    var next = reset ? null : _cursor;
    final used = reset ? <String>{} : {..._usedCursors};
    final cards = <String, ActivityCard>{};
    final filters = <String, Object?>{
      for (final entry in _filters.entries)
        if (entry.key != 'content_rating')
          entry.key: entry.key == 'event_type'
              ? entry.value.split(',')
              : entry.value,
    };
    final rating = _filters['content_rating'];
    final ratings = rating == null ? _ratings : _ratings.intersection({rating});
    bool current() => _current(revision) && read == _activityRead;
    setState(() {
      _activityLoading = true;
      _activityFailed = false;
      if (clear) {
        _cards.clear();
        _cursor = null;
        _usedCursors.clear();
        _activityInitialized = false;
      }
    });
    var advanced = false;
    var failed = false;
    try {
      // Empty, policy-filtered and overlapping pages can still have older cards.
      for (var page = 0; page < 4 && current(); page++) {
        final requested = next;
        final result = await _service.activity(
          ratings: ratings,
          filters: filters,
          cursor: requested,
          current: current,
        );
        if (!current()) return;
        if (requested != null) used.add(requested);
        if (result.cursor != null && used.contains(result.cursor)) {
          throw const FormatException('Repeated activity cursor');
        }
        advanced = true;
        next = result.cursor;
        for (final card in result.cards) {
          if (reset || !_cards.containsKey(card.id)) {
            cards.putIfAbsent(card.id, () => card);
          }
        }
        if (cards.isNotEmpty || next == null) break;
      }
      failed = cards.isEmpty && next != null;
    } catch (_) {
      failed = true;
    }
    if (!current()) return;
    setState(() {
      _activityLoading = false;
      _activityFailed = failed;
      _activityRetryRefresh = reset && failed && !clear;
      if (!advanced || (_activityRetryRefresh && cards.isEmpty)) return;
      if (reset) {
        _cards.clear();
      }
      _cards.addAll(cards);
      _usedCursors
        ..clear()
        ..addAll(used);
      _cursor = next;
      _activityInitialized = true;
    });
  }

  void _filter(String key, String? value) {
    if (_filters[key] == value) return;
    if (value == null) {
      _filters.remove(key);
    } else {
      _filters[key] = value;
    }
    unawaited(_loadActivity(reset: true, clear: true));
  }

  Future<void> refresh() {
    final inFlight = _refreshRequest;
    if (inFlight != null) return inFlight;
    late final Future<void> request;
    request = _refreshProfile().whenComplete(() {
      if (identical(_refreshRequest, request)) _refreshRequest = null;
    });
    return _refreshRequest = request;
  }

  Future<void> _refreshProfile() async {
    if (!auth.isLoggedIn) return;
    _loadRails();
    await Future.wait([
      _loadProfile(refreshIdentity: true),
      _loadActivity(reset: true),
      libraryService.syncLibrary().catchError((_) {}),
    ]);
    if (mounted) _syncChanged();
  }

  void _notify(String key) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_t(key))));
    }
  }

  Future<void> _external(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    _notify('profile_link_failed');
  }

  Future<void> _changeAvatar() async {
    _avatarHandoff = true;
    await _external(Uri.parse('https://mangabaka.org/my/settings'));
  }

  Future<bool> _canEdit(ModalRoute<dynamic>? origin) async {
    if (auth.canReadProfile && auth.canWriteProfile) return true;
    if (_upgrading) return false;
    final session = auth.sessionGeneration;
    final grant = auth.profileAuthorizationGeneration;
    _upgrading = true;
    try {
      final requested = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_t('profile_authorize_title')),
          content: Text(_t('profile_authorize_message')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(_t('cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_t('profile_authorize_action')),
            ),
          ],
        ),
      );
      if (!mounted ||
          origin?.isCurrent != true ||
          requested != true ||
          auth.sessionGeneration != session ||
          auth.profileAuthorizationGeneration != grant) {
        return false;
      }
      await auth.upgradeProfilePermissions();
      return mounted &&
          origin?.isCurrent == true &&
          auth.sessionGeneration == session &&
          auth.canReadProfile &&
          auth.canWriteProfile;
    } on AuthCancelledException {
      return false;
    } catch (_) {
      if (mounted &&
          origin?.isCurrent == true &&
          auth.sessionGeneration == session) {
        _notify('profile_authorize_failed');
      }
      return false;
    } finally {
      _upgrading = false;
    }
  }

  Future<void> _edit({required bool banner}) async {
    final origin = ModalRoute.of(context);
    if (!await _canEdit(origin) || !mounted || origin?.isCurrent != true) {
      return;
    }
    final revision = _revision;
    bool granted() =>
        _current(revision) && auth.canReadProfile && auth.canWriteProfile;
    final ProfileDetails initial;
    try {
      initial = _details ?? await _service.profile(granted);
    } catch (_) {
      if (_current(revision)) _notify('profile_details_unavailable');
      return;
    }
    if (!granted() || !mounted || origin?.isCurrent != true) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) {
          final route = ModalRoute.of(routeContext);
          bool current() => granted() && route?.isCurrent == true;
          return ListenableBuilder(
            listenable: Listenable.merge([auth, _settings]),
            builder: (context, _) {
              if (!granted()) {
                return Scaffold(
                  appBar: AppBar(title: Text(_t('profile'))),
                  body: Center(child: Text(_t('profile_authorize_failed'))),
                );
              }
              if (banner) {
                return ProfileBannerEditor(
                  initial: initial,
                  current: current,
                  allowExistingImage:
                      _allowBanner(initial) &&
                      (initial.bannerRating == null ||
                          !WidgetUtils.isRatingBlurred(initial.bannerRating!)),
                  allowSafeArtwork: _ratings.contains('safe'),
                  granted: granted,
                  save: (baseline, frame, file, artworkId) =>
                      _service.saveBanner(
                        baseline: baseline,
                        frame: frame,
                        current: current,
                        readback: () => _readback(current),
                        upload: file == null
                            ? null
                            : (file.bytes, file.extension),
                        artworkId: artworkId,
                      ),
                  remove: () async {
                    try {
                      await _service.removeBanner(current);
                    } catch (_) {}
                    final confirmed = await _readback(current);
                    return confirmed?.bannerAbsent == true;
                  },
                );
              }
              return ProfileAboutEditor(
                initial: initial,
                current: current,
                save: (bio, links) async {
                  var accepted = false;
                  try {
                    await _service.updateAbout(bio, links, current);
                    accepted = true;
                  } catch (_) {}
                  return (
                    latest: current() ? await _readback(current) : null,
                    accepted: accepted,
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Future<ProfileDetails?> _readback(bool Function() current) async {
    _profileRead++;
    try {
      final details = await _service.profile(current);
      if (!current()) return null;
      setState(() {
        _details = details;
        _profileFailed = false;
        _profileLoading = false;
      });
      return details;
    } catch (_) {
      if (current()) setState(() => _profileLoading = false);
      return null;
    }
  }

  bool _allowBanner(ProfileDetails details) =>
      details.bannerRating == null || _ratings.contains(details.bannerRating);

  Widget _bannerBlur(Widget image, String? rating) => ImageFiltered(
    enabled: rating != null && WidgetUtils.isRatingBlurred(rating),
    imageFilter: ui.ImageFilter.blur(sigmaX: 15, sigmaY: 15),
    child: image,
  );

  void _viewProfileImage(Uri image, {required bool banner}) {
    final revision = _revision;
    final changes = Listenable.merge([auth, _settings]);
    bool allowed() {
      if (!_current(revision) || !auth.canReadProfile) return false;
      if (!banner) {
        return profileWebUri(auth.cachedProfile?.avatarUrl, httpsOnly: true) ==
            image;
      }
      final details = _details;
      return details != null &&
          _allowBanner(details) &&
          (details.banner ?? details.croppedBanner) == image;
    }

    if (!allowed()) return;
    final title = _t(
      banner ? 'profile_banner_caption' : 'profile_photo_caption',
    );
    Widget render(BuildContext context, String url) => ListenableBuilder(
      listenable: changes,
      builder: (context, _) {
        if (!allowed()) return const SizedBox.shrink();
        final rating = banner ? _details?.bannerRating : null;
        final width =
            (MediaQuery.sizeOf(context).width *
                    MediaQuery.devicePixelRatioOf(context))
                .round()
                .clamp(480, 1800);
        return _bannerBlur(
          Image.network(
            url,
            fit: BoxFit.contain,
            cacheWidth: width,
            loadingBuilder: (context, child, progress) => progress == null
                ? child
                : const Center(child: CircularProgressIndicator()),
            errorBuilder: (context, _, _) => Center(
              child: Text(
                _t('failed_to_load'),
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ),
          rating,
        );
      },
    );
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => HeroMode(
          enabled: !MediaQuery.disableAnimationsOf(context),
          child: FullScreenImageScreen(
            imageUrls: [image.toString()],
            heroTag: banner ? _bannerHeroTag : _avatarHeroTag,
            titles: [title],
            closeButton: true,
            imageBuilder: render,
            flightShuttleBuilder: (context, _, _, _, _) =>
                render(context, image.toString()),
          ),
        ),
      ),
    );
  }

  void _open(Series series) {
    if (!_ratings.contains(series.contentRating)) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SeriesDetailScreen(series: series),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final identity = auth.canReadProfile ? profile : null;
    final nickname = identity?.nickname?.trim();
    final username = identity?.preferredUsername?.trim();
    final copy =
        username != null &&
            username.isNotEmpty &&
            username != identity?.id &&
            !username.contains('@')
        ? username
        : null;
    final name =
        nickname != null &&
            nickname.isNotEmpty &&
            nickname != identity?.id &&
            !nickname.contains('@')
        ? nickname
        : copy;
    final details = _details;
    final banner = details != null && _allowBanner(details)
        ? details.croppedBanner ?? details.banner
        : null;
    final avatar = profileWebUri(identity?.avatarUrl, httpsOnly: true);
    final shown =
        name ?? _t(identity == null ? 'your_profile' : 'profile_anonymous');
    final colors = context.colors;
    final motion = !MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            clipBehavior: Clip.none,
            alignment: AlignmentDirectional.bottomStart,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 40),
                child: AspectRatio(
                  aspectRatio: 4,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: ColoredBox(
                      color: colors.surfaceRaised,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (banner != null)
                            Semantics(
                              button: true,
                              label: _t('profile_banner_caption'),
                              child: InkWell(
                                onTap: () => _viewProfileImage(
                                  details.banner ?? banner,
                                  banner: true,
                                ),
                                child: HeroMode(
                                  enabled: motion,
                                  child: Hero(
                                    tag: _bannerHeroTag,
                                    transitionOnUserGestures: true,
                                    child: _bannerBlur(
                                      Image.network(
                                        banner.toString(),
                                        fit: details!.frame.zoom < 100
                                            ? BoxFit.contain
                                            : BoxFit.cover,
                                        errorBuilder: (_, _, _) => const Center(
                                          child: Icon(Icons.landscape_outlined),
                                        ),
                                      ),
                                      details.bannerRating,
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else
                            const Center(child: Icon(Icons.landscape_outlined)),
                          if (identity != null)
                            PositionedDirectional(
                              end: 4,
                              top: 4,
                              child: IconButton.filledTonal(
                                onPressed: () => _edit(banner: true),
                                tooltip: _t('profile_edit_banner'),
                                icon: const Icon(Icons.edit_outlined, size: 18),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox.square(
                dimension: 82,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.surfaceRaised,
                    border: Border.all(color: colors.background, width: 4),
                  ),
                  child: ClipOval(
                    child: avatar == null
                        ? const Icon(Icons.person_outline_rounded, size: 38)
                        : Semantics(
                            button: true,
                            label: _t('profile_photo_caption'),
                            child: InkWell(
                              onTap: () =>
                                  _viewProfileImage(avatar, banner: false),
                              child: HeroMode(
                                enabled: motion,
                                child: Hero(
                                  tag: _avatarHeroTag,
                                  transitionOnUserGestures: true,
                                  child: Image.network(
                                    avatar.toString(),
                                    fit: BoxFit.cover,
                                    cacheWidth: 240,
                                    errorBuilder: (_, _, _) => const Icon(
                                      Icons.person_outline_rounded,
                                      size: 38,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
              if (identity != null)
                PositionedDirectional(
                  bottom: 1,
                  start: 64,
                  child: IconButton.filledTonal(
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    onPressed: _changeAvatar,
                    tooltip: _t('profile_edit_avatar_website'),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              Flexible(
                child: Text(
                  shown,
                  textAlign: TextAlign.start,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              if (_profileLoading && identity == null)
                SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.accentOn(colors.background, minimum: 3),
                  ),
                ),
              if (copy != null)
                IconButton(
                  tooltip: _t('profile_copy_username'),
                  icon: const Icon(Icons.content_copy_rounded, size: 18),
                  onPressed: () async {
                    final revision = _revision;
                    if (!_current(revision) ||
                        !auth.canReadProfile ||
                        auth.cachedProfile?.preferredUsername?.trim() != copy) {
                      return;
                    }
                    await Clipboard.setData(ClipboardData(text: copy));
                    if (_current(revision)) {
                      unawaited(AppHaptics.selection());
                      _notify('profile_username_copied');
                    }
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _overview() {
    final details = _details;
    final bio = details?.bio;
    final links = details?.links ?? const <Uri>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        ProfileSectionTitle(
          'profile_about',
          action: IconButton(
            onPressed: () => _edit(banner: false),
            tooltip: _t('profile_edit_about'),
            icon: const Icon(Icons.edit_outlined),
          ),
        ),
        if (bio != null && bio.trim().isNotEmpty)
          MarkdownBody(
            data: bio,
            selectable: true,
            onTapLink: (_, link, _) {
              final uri = profileWebUri(link);
              if (uri != null) _external(uri);
            },
            imageBuilder: (_, _, _) => const SizedBox.shrink(),
          )
        else
          Text(
            _t(
              details == null
                  ? 'profile_details_unavailable'
                  : 'profile_about_empty',
            ),
          ),
        for (final link in links)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => _external(link),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: Text(link.host),
            ),
          ),
        if (_profileFailed)
          Text(
            _t('profile_refresh_failed'),
            style: TextStyle(
              color: MbPalette.ensureContrast(
                context.colors.error,
                context.colors.background,
                minimum: 4.5,
              ),
            ),
          ),
        if (_profileFailed)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => _loadProfile(refreshIdentity: true),
              child: Text(_t('retry')),
            ),
          ),
        const ProfileSectionTitle('profile_at_a_glance'),
        _statsScope(),
        ProfileNumbers(_metrics),
        ProfileSectionTitle(
          'profile_activity_heatmap',
          action: TextButton(
            onPressed: () => _tabs.animateTo(1),
            child: Text(_t('profile_see_activity')),
          ),
        ),
        ProfileHeatmap(days: _heatmap),
        ProfileSnapshotSection(
          recentlyChanged: recentlyChanged
              .where((e) => _ratings.contains(e.series.contentRating))
              .toList(),
          hasMoreChanged: hasMoreChanged,
          onFetchMoreChanged: () => fetchRecentlyChanged(),
          onRetryChanged: changedFailed
              ? () => fetchRecentlyChanged(initial: pageChanged == 1)
              : null,
          recentlyAdded: recentlyAdded
              .where((e) => _ratings.contains(e.series.contentRating))
              .toList(),
          hasMoreAdded: hasMoreAdded,
          onFetchMoreAdded: () => fetchRecentlyAdded(),
          onRetryAdded: addedFailed
              ? () => fetchRecentlyAdded(initial: pageAdded == 1)
              : null,
        ),
      ],
    );
  }

  Widget _statsScope() => Text(
    _t(
      _metrics == null
          ? 'profile_stats_unavailable'
          : _metricsIncomplete
          ? 'profile_stats_stale'
          : 'profile_stats_personal',
    ),
  );

  Widget _activity() {
    final revision = _revision;
    final cards = _cards.values.toList(growable: false);
    return CustomScrollView(
      key: PageStorageKey(('profile-activity', _owner.session)),
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          sliver: SliverToBoxAdapter(
            child: !auth.canReadLibrary
                ? Text(_t('profile_activity_permission'))
                : ProfileActivityFilters(
                    query: _filters,
                    change: (key, value) {
                      if (_current(revision)) _filter(key, value);
                    },
                  ),
          ),
        ),
        if (cards.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              child: Text(
                _t(
                  _activityFailed
                      ? 'profile_activity_failed'
                      : _activityLoading
                      ? 'profile_activity_loading'
                      : _activityInitialized
                      ? 'profile_activity_empty'
                      : 'profile_activity_unavailable',
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverList.builder(
              itemCount: cards.length,
              itemBuilder: (context, index) {
                final card = cards[index];
                final date = card.ended.toLocal();
                final previous = index == 0
                    ? null
                    : cards[index - 1].ended.toLocal();
                return Padding(
                  key: ValueKey(card.id),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 6,
                    children: [
                      if (previous == null ||
                          !DateUtils.isSameDay(previous, date))
                        Text(
                          MaterialLocalizations.of(
                            context,
                          ).formatFullDate(date),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ProfileActivityTile(
                        card: card,
                        open: _open,
                        seriesFiltered:
                            _ratings.length < ContentRatingFilter.all.length ||
                            _filters.keys.any(
                              (key) => const {
                                'content_rating',
                                'type',
                                'status',
                                'publisher_id',
                              }.contains(key),
                            ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        if (_activityFailed)
          SliverToBoxAdapter(
            child: Center(
              child: TextButton(
                onPressed: () => _loadActivity(
                  reset: _activityRetryRefresh || _cursor == null,
                ),
                child: Text(_t('retry')),
              ),
            ),
          ),
        const SliverToBoxAdapter(
          child: SizedBox(height: ScrollToTopViewport.clearance),
        ),
      ],
    );
  }

  Widget _tabScroll(String key, Widget child) => ListView(
    key: PageStorageKey((key, _owner.session)),
    padding: const EdgeInsets.fromLTRB(
      16,
      12,
      16,
      ScrollToTopViewport.clearance,
    ),
    physics: const AlwaysScrollableScrollPhysics(),
    children: [child],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: LocalizationService(),
    builder: (context, _) => Scaffold(
      backgroundColor: context.colors.background,
      appBar: AppBar(
        centerTitle: true,
        title: Text(
          _t('profile').toUpperCase(),
          style: AppTypography.display(
            color: context.colors.text,
            fontSize: 20,
          ),
        ),
        actions: [
          IconButton(
            tooltip: _t('settings'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => SettingsScreen.show(context),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Actions(
        actions: <Type, Action<Intent>>{
          RefreshIntent: CallbackAction<RefreshIntent>(
            onInvoke: (_) {
              unawaited(refresh());
              return null;
            },
          ),
        },
        child: WidgetUtils.responsiveConstraint(
          !auth.isLoggedIn
              ? MBLoginPrompt(
                  onLogin: login,
                  message: _t('login_prompt_profile'),
                )
              : NestedScrollView(
                  key: ValueKey(_owner.session),
                  controller: _outerScroll,
                  headerSliverBuilder: (context, _) => [
                    SliverToBoxAdapter(child: _header(context)),
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _ProfileTabHeader(
                        TabBar(
                          controller: _tabs,
                          isScrollable:
                              MediaQuery.textScalerOf(context).scale(14) > 19,
                          tabAlignment:
                              MediaQuery.textScalerOf(context).scale(14) > 19
                              ? TabAlignment.start
                              : TabAlignment.fill,
                          indicatorSize: TabBarIndicatorSize.tab,
                          indicatorPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 5,
                          ),
                          dividerHeight: 0,
                          labelColor: context.colors.onAccent,
                          unselectedLabelColor: context.colors.textMuted,
                          indicator: BoxDecoration(
                            color: context.colors.accent,
                            borderRadius: BorderRadius.circular(30),
                          ),
                          splashFactory: NoSplash.splashFactory,
                          overlayColor: const WidgetStatePropertyAll(
                            Colors.transparent,
                          ),
                          tabs: [
                            Tab(text: _t('profile_overview')),
                            Tab(text: _t('activity')),
                            Tab(text: _t('statistics')),
                          ],
                        ),
                        context.colors.background,
                      ),
                    ),
                  ],
                  body: TabBarView(
                    controller: _tabs,
                    children: [
                      _surface(_tabScroll('profile-overview', _overview())),
                      _surface(_activity(), paginate: true),
                      _ProfileStatisticsPage(
                        buildPage: () => _surface(
                          _tabScroll(
                            'profile-statistics',
                            _metrics == null
                                ? _statsScope()
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    spacing: 12,
                                    children: [
                                      _statsScope(),
                                      ProfileDashboard(
                                        key: ValueKey(_revision),
                                        metrics: _metrics!,
                                        heatmap: _heatmap,
                                        open: _open,
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    ),
  );

  Widget _surface(Widget content, {bool paginate = false}) =>
      ScrollToTopViewport(
        child: MbPullToRefresh(
          onRefresh: refresh,
          child: NotificationListener<ScrollNotification>(
            onNotification: (event) {
              if (paginate &&
                  event.depth == 0 &&
                  event.metrics.axis == Axis.vertical &&
                  event.metrics.extentAfter < 540 &&
                  !_activityLoading &&
                  !_activityFailed &&
                  _cursor != null) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _tabs.index == 1 && !_activityFailed) {
                    unawaited(_loadActivity());
                  }
                });
              }
              return false;
            },
            child: content,
          ),
        ),
      );
}

ProfileMetrics _metricsFor(
  ({List<LibraryEntry> entries, DateTime today}) input,
) => ProfileMetrics(input.entries, today: input.today);

class _ProfileStatisticsPage extends StatelessWidget {
  const _ProfileStatisticsPage({required this.buildPage});
  final Widget Function() buildPage;
  @override
  Widget build(BuildContext context) => buildPage();
}

class _ProfileTabHeader extends SliverPersistentHeaderDelegate {
  const _ProfileTabHeader(this.tabs, this.background);
  final TabBar tabs;
  final Color background;
  @override
  double get minExtent => tabs.preferredSize.height;
  @override
  double get maxExtent => tabs.preferredSize.height;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => Material(color: background, child: tabs);
  @override
  bool shouldRebuild(_ProfileTabHeader oldDelegate) =>
      oldDelegate.tabs != tabs || oldDelegate.background != background;
}
