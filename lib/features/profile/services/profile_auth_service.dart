import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/network/backend_health_service.dart';
import 'package:mangabaka_app/features/profile/models/mb_profile.dart';
import 'package:mangabaka_app/features/profile/services/auth/auth_network_client.dart';
import 'package:mangabaka_app/features/profile/services/auth/auth_storage.dart';
import 'package:mangabaka_app/features/profile/services/auth/windows_auth_handler.dart';

class ProfileAuthService extends ChangeNotifier {
  ProfileAuthService({
    AuthStorage? storage,
    AuthNetworkClient? network,
    FlutterAppAuth? appAuth,
    Future<TokenResponse?> Function()? loginTokens,
    Future<TokenResponse?> Function(String refreshToken)? refreshTokens,
    OwnedLibraryDao? library,
  }) : _storage = storage ?? AuthStorage(),
       _network = network ?? AuthNetworkClient(),
       _appAuth = appAuth ?? const FlutterAppAuth(),
       _loginTokens = loginTokens,
       _refreshTokens = refreshTokens,
       _library = library;

  final _logger = LoggingService.logger;

  static const _authorizationEndpoint = '${AppConstants.authBaseUrl}/authorize';
  static const _tokenEndpoint = '${AppConstants.authBaseUrl}/token';
  static const _endSessionEndpoint = '${AppConstants.authBaseUrl}/end-session';

  final FlutterAppAuth _appAuth;
  final AuthStorage _storage;
  final AuthNetworkClient _network;
  final Future<TokenResponse?> Function()? _loginTokens;
  final Future<TokenResponse?> Function(String refreshToken)? _refreshTokens;
  final OwnedLibraryDao? _library;

  MbProfile? _cachedProfile;
  bool _hasSessionCache = false;
  int _sessionGeneration = 0;
  String? _verifiedAccountId;
  LibraryCacheLease? _libraryLease;
  Set<String> _tokenScopes = const {};
  int _stackAuthorizationGeneration = 0;
  int _libraryAuthorizationGeneration = 0;
  int _profileAuthorizationGeneration = 0;
  bool _loginInFlight = false;
  Future<void>? _permissionUpgrade;
  Future<void> _storageTail = Future<void>.value();

  int get sessionGeneration => _sessionGeneration;
  LibraryCacheLease? get libraryLease => _libraryLease;
  bool get canReadStacks => _tokenScopes.contains('stack.read');
  bool get canWriteStacks => _tokenScopes.contains('stack.write');
  bool get canReadLibrary => _tokenScopes.contains('library.read');
  bool get canWriteLibrary => _tokenScopes.contains('library.write');
  bool get canReadProfile => _tokenScopes.contains('profile');
  bool get canWriteProfile => _tokenScopes.contains('profile.write');
  int get stackAuthorizationGeneration => _stackAuthorizationGeneration;
  int get libraryAuthorizationGeneration => _libraryAuthorizationGeneration;
  int get profileAuthorizationGeneration => _profileAuthorizationGeneration;

  void _setTokenScopes(Set<String> scopes, {bool replaceStackGrant = false}) {
    if (canReadProfile != scopes.contains('profile') ||
        canWriteProfile != scopes.contains('profile.write')) {
      _profileAuthorizationGeneration++;
    }
    if (canReadLibrary != scopes.contains('library.read') ||
        canWriteLibrary != scopes.contains('library.write')) {
      _libraryAuthorizationGeneration++;
    }
    if (replaceStackGrant ||
        canReadStacks != scopes.contains('stack.read') ||
        canWriteStacks != scopes.contains('stack.write')) {
      _stackAuthorizationGeneration++;
    }
    _tokenScopes = scopes;
  }

  void _requireGeneration(int generation) {
    if (generation != _sessionGeneration) {
      throw AuthException(message: 'Session changed', code: 'SESSION_CHANGED');
    }
  }

  Future<T> _withStorage<T>(Future<T> Function() action) {
    final result = _storageTail.then((_) => action());
    _storageTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  String _fingerprint(String token) =>
      sha256.convert(utf8.encode(token)).toString();

  Future<void> _bindAccount(String id, String accessToken) => _storage.write(
    AuthStorage.kVerifiedAccount,
    jsonEncode({
      'id': id,
      'session': _fingerprint(accessToken),
      'scopes': _tokenScopes.toList(),
    }),
  );

  Future<void> _activateLibrary(String id, int generation) async {
    _requireGeneration(generation);
    if (_verifiedAccountId == id &&
        (_library == null || _libraryLease != null)) {
      return;
    }
    final owner = VerifiedLibraryOwner.fromVerifiedAccountId(id);
    final lease = await _library?.activate(owner);
    if (generation != _sessionGeneration && lease != null) {
      await _library!.invalidate(lease);
    }
    _requireGeneration(generation);
    _libraryLease = lease;
    _verifiedAccountId = id;
  }

  /// True while a desktop sign-in is waiting on the user in their browser.
  ///
  /// Drives the "check your browser" prompt. Only the Windows flow can be
  /// stranded this way; on mobile the system's auth sheet reports its own
  /// dismissal.
  final ValueNotifier<bool> awaitingBrowser = ValueNotifier(false);

  void cancelLogin() => WindowsAuthHandler.cancelPending();

  Future<void> reopenBrowser() => WindowsAuthHandler.reopenBrowser();

  bool get isLoggedIn => _hasSessionCache;

  MbProfile? get cachedProfile => _cachedProfile;

  String get _clientId => dotenv.env['MANGABAKA_APP_CLIENT_ID'] ?? '';

  String get _redirectUri => dotenv.env['MANGABAKA_APP_REDIRECT_URI'] ?? '';

  AuthorizationServiceConfiguration get _serviceConfig =>
      const AuthorizationServiceConfiguration(
        authorizationEndpoint: _authorizationEndpoint,
        tokenEndpoint: _tokenEndpoint,
        endSessionEndpoint: _endSessionEndpoint,
      );

  Future<void> init() async {
    final generation = _sessionGeneration;
    _logger.info('Initializing ProfileAuthService...');

    try {
      final hasCredentials = await hasSession();
      if (generation != _sessionGeneration) return;
      _hasSessionCache = hasCredentials;

      if (_hasSessionCache) {
        _logger.info('Found active session in storage');

        await _withStorage(() async {
          _requireGeneration(generation);
          final token = await _storage.read(AuthStorage.kAccessToken);
          final raw = await _storage.read(AuthStorage.kVerifiedAccount);
          if (token == null || raw == null) return;
          Object? binding;
          try {
            binding = jsonDecode(raw);
          } on FormatException {
            return;
          }
          if (binding is! Map || binding['session'] != _fingerprint(token)) {
            return;
          }
          final id = binding['id'];
          if (id is! String || id.isEmpty || id.trim() != id) return;
          final profile = await _storage.getCachedProfile();
          await _activateLibrary(id, generation);
          _requireGeneration(generation);
          final scopes = binding['scopes'];
          _setTokenScopes(
            scopes is List ? scopes.whereType<String>().toSet() : const {},
          );
          if (profile?.id == id) _cachedProfile = profile;
        });

        if (_cachedProfile != null) {
          _logger.fine('Loaded cached profile');
        }

        // Refresh profile in the background so avatar and details stay current.
        fetchProfile(forceRefresh: true).then(
          (_) {},
          onError: (e) {
            _logger.fine(
              'Background profile refresh on init failed '
              '(${e.runtimeType})',
            );
          },
        );
        notifyListeners();
      } else {
        _logger.fine('No active session found');
      }
    } catch (e) {
      _logger.warning(
        'Failed to load cached profile during init '
        '(${e.runtimeType})',
      );
    }
  }

  Future<bool> hasSession() async {
    final generation = _sessionGeneration;
    final token = await _storage.read(AuthStorage.kAccessToken);
    _requireGeneration(generation);

    if (token != null && token.isNotEmpty) {
      return true;
    }

    await _clearLocalSession(
      notify: _hasSessionCache || _libraryLease != null,
      expectedGeneration: generation,
    );
    return false;
  }

  Future<void> login() async {
    if (_loginInFlight || _permissionUpgrade != null) {
      throw AuthException(message: 'Authorization already in progress');
    }
    _loginInFlight = true;
    final originalGeneration = _sessionGeneration;
    _logger.info('Starting OAuth2 login flow...');

    try {
      final response = await _authorize();

      if (response == null) {
        throw AuthException(
          message: 'Login failed: No response from auth server',
          code: 'EMPTY_AUTH_RESPONSE',
        );
      }

      _logger.info('OAuth2 authorization successful. Persisting tokens...');

      final generation = await _withStorage(() async {
        _requireGeneration(originalGeneration);
        final lease = _detachIdentity();
        final started = _sessionGeneration;
        if (lease != null) {
          try {
            await _library?.invalidate(lease);
          } catch (_) {
            await _forgetCredentials();
            rethrow;
          }
        }
        _requireGeneration(started);
        await _persistTokens(response, isRefresh: false);
        _requireGeneration(started);
        _hasSessionCache = true;
        notifyListeners();
        return _sessionGeneration;
      });

      _requireGeneration(generation);
      await fetchProfile(forceRefresh: true);
      _requireGeneration(generation);

      _logger.info('Login complete');

      notifyListeners();
    } catch (e) {
      if (e is AuthCancelledException) {
        _logger.info('Login cancelled by user');
        rethrow;
      }

      if (e is FlutterAppAuthUserCancelledException) {
        _logger.info('Login cancelled by user');
        throw AuthCancelledException();
      }

      if (e is PlatformException &&
          (e.code == 'authorize_and_exchange_code_failed' ||
              e.code == 'user_cancelled')) {
        final msg = e.message?.toLowerCase() ?? '';

        if (msg.contains('cancelled') ||
            msg.contains('canceled') ||
            msg.contains('user')) {
          _logger.info('Login cancelled by user');
          throw AuthCancelledException();
        }
      }

      _logger.severe('Login flow failed (${e.runtimeType})');

      if (e is AppException) {
        rethrow;
      }

      throw AuthException(message: 'Login failed', code: 'LOGIN_FAILED');
    } finally {
      _loginInFlight = false;
      awaitingBrowser.value = false;
    }
  }

  Future<TokenResponse?> _authorize([
    List<String> scopes = AppConstants.oauthScopes,
  ]) async {
    if (_clientId.isEmpty || _redirectUri.isEmpty) {
      throw AuthException(
        message: 'Missing OAuth client configuration',
        code: 'MISSING_CONFIG',
      );
    }
    if (_redirectUri != AppConstants.oauthRedirectUri) {
      throw AuthException(
        message: 'Invalid OAuth redirect URI',
        code: 'INVALID_OAUTH_REDIRECT_URI',
      );
    }
    if (_loginTokens != null) return _loginTokens();
    if (Platform.isWindows) {
      return WindowsAuthHandler.authorizeAndExchangeCode(
        clientId: _clientId,
        redirectUri: _redirectUri,
        authorizationEndpoint: _authorizationEndpoint,
        tokenEndpoint: _tokenEndpoint,
        scopes: scopes,
        onBrowserOpened: () => awaitingBrowser.value = true,
      );
    }
    return _appAuth.authorizeAndExchangeCode(
      AuthorizationTokenRequest(
        _clientId,
        _redirectUri,
        serviceConfiguration: _serviceConfig,
        scopes: scopes,
        promptValues: const ['consent'],
      ),
    );
  }

  Future<void> upgradeStackPermissions() => _upgradePermissions(
    requested: const {'stack.read', 'stack.write'},
    requiredGrant: 'stack.read',
  );

  Future<void> upgradeProfilePermissions() => _upgradePermissions(
    requested: const {'profile.write'},
    requiredGrant: 'profile.write',
  );

  Future<void> _upgradePermissions({
    required Set<String> requested,
    required String requiredGrant,
  }) async {
    if (_loginInFlight || _permissionUpgrade != null) {
      throw AuthException(message: 'Authorization already in progress');
    }
    final accountId = _verifiedAccountId;
    if (accountId == null) throw AuthException(message: 'Account unavailable');
    final generation = _sessionGeneration;
    final refresh = _refreshInFlight;
    final upgrade = _authorizeAdditionalPermissions(
      accountId,
      generation,
      refresh,
      requested,
      requiredGrant,
    );
    _permissionUpgrade = upgrade;
    try {
      await upgrade;
    } on FlutterAppAuthUserCancelledException {
      throw AuthCancelledException();
    } finally {
      _permissionUpgrade = null;
      awaitingBrowser.value = false;
    }
  }

  Future<void> _authorizeAdditionalPermissions(
    String accountId,
    int generation,
    Future<void>? refresh,
    Set<String> requested,
    String requiredGrant,
  ) async {
    await refresh;
    _requireGeneration(generation);
    var previous = _tokenScopes;
    if (previous.isEmpty) {
      // Older stored sessions may not have a verified scope list yet.
      final currentToken = await _storage.read(AuthStorage.kAccessToken);
      _requireGeneration(generation);
      if (currentToken == null) throw SessionExpiredException();
      final current = await _network.fetchProfile(currentToken);
      _requireGeneration(generation);
      if (current.id != accountId || current.scopes.isEmpty) {
        throw AuthException(
          message: 'The current permissions could not be verified',
          code: 'SCOPE_NOT_GRANTED',
        );
      }
      previous = current.scopes.toSet();
    }
    final response = await _authorize(
      {
        ...AppConstants.oauthScopes.where(
          (scope) => !scope.startsWith('stack.'),
        ),
        ...previous,
        ...requested,
      }.toList(),
    );
    _requireGeneration(generation);
    final token = response?.accessToken;
    if (response == null || token == null || token.isEmpty) {
      throw AuthException(message: 'Authorization did not return credentials');
    }
    final profile = await _network.fetchProfile(token);
    _requireGeneration(generation);
    if (profile.id != accountId) {
      throw AuthException(
        message: 'Authorize with the account already signed in',
        code: 'ACCOUNT_MISMATCH',
      );
    }
    final scopes = _responseScopes(response) ?? profile.scopes.toSet();
    final previousRequired = {
      ...AppConstants.oauthScopes.where((scope) => !scope.startsWith('stack.')),
      ...previous,
    };
    if (!scopes.containsAll(previousRequired) ||
        !scopes.contains(requiredGrant) ||
        response.refreshToken?.isNotEmpty != true) {
      throw AuthException(
        message: 'The requested permissions could not be verified',
        code: 'SCOPE_NOT_GRANTED',
      );
    }
    await _withStorage(() async {
      _requireGeneration(generation);
      await _persistTokens(
        response,
        isRefresh: false,
        scopes: scopes,
        replaceStackGrant: requested.contains('stack.read'),
      );
      _requireGeneration(generation);
      try {
        await _storage.cacheProfile(profile);
        await _bindAccount(accountId, token);
      } catch (_) {
        if (generation == _sessionGeneration) {
          try {
            await _endIdentity();
          } finally {
            await _forgetCredentials();
          }
        }
        throw AuthException(
          message: 'Failed to persist verified authorization',
          code: 'TOKEN_PERSIST_FAILED',
        );
      }
      _requireGeneration(generation);
      _cachedProfile = profile;
      notifyListeners();
    });
  }

  Set<String>? _responseScopes(TokenResponse response) =>
      response.scopes?.where((scope) => scope.isNotEmpty).toSet();

  Future<void> _persistTokens(
    TokenResponse response, {
    required bool isRefresh,
    Set<String>? scopes,
    bool replaceStackGrant = false,
  }) async {
    final accessToken = response.accessToken;

    if (accessToken == null || accessToken.isEmpty) {
      throw AuthException(
        message: 'OAuth token response did not contain an access token',
        code: 'INVALID_TOKEN_RESPONSE',
      );
    }

    try {
      // Incomplete writes must fail closed on restart.
      await _storage.delete(AuthStorage.kVerifiedAccount);
      if (!isRefresh) await _storage.delete(AuthStorage.kProfileCache);
      await _storage.write(AuthStorage.kAccessToken, accessToken);

      final refreshToken = response.refreshToken;
      if (refreshToken != null && refreshToken.isNotEmpty) {
        await _storage.write(AuthStorage.kRefreshToken, refreshToken);
      } else if (!isRefresh) {
        await _storage.delete(AuthStorage.kRefreshToken);
      }

      final idToken = response.idToken;
      if (idToken != null && idToken.isNotEmpty) {
        await _storage.write(AuthStorage.kIdToken, idToken);
      } else if (!isRefresh) {
        await _storage.delete(AuthStorage.kIdToken);
      }

      final exp = response.accessTokenExpirationDateTime
          ?.toUtc()
          .toIso8601String();

      if (exp != null) {
        _logger.fine('Access token expiration stored');

        await _storage.write(AuthStorage.kAccessTokenExp, exp);
      } else {
        await _storage.delete(AuthStorage.kAccessTokenExp);
      }
      _setTokenScopes(
        scopes ??
            _responseScopes(response) ??
            (isRefresh ? _tokenScopes : const {}),
        replaceStackGrant: replaceStackGrant,
      );
      if (isRefresh && _verifiedAccountId != null) {
        await _bindAccount(_verifiedAccountId!, accessToken);
      }
    } catch (e) {
      _logger.severe('Failed to persist tokens (${e.runtimeType})');

      try {
        await _endIdentity();
      } finally {
        await _forgetCredentials();
      }

      throw AuthException(
        message: 'Failed to persist tokens',
        code: 'TOKEN_PERSIST_FAILED',
      );
    }
  }

  /// Guards against concurrent refreshes. With rotating refresh tokens, two
  /// parallel refreshes would race: the first invalidates the token the second
  /// is still using, permanently breaking the session. Callers share one
  /// in-flight refresh instead.
  Future<void>? _refreshInFlight;
  int _successfulRefreshGeneration = 0;

  Future<void> _refresh({required bool force}) {
    final existing = _refreshInFlight;
    if (existing != null) {
      return existing;
    }
    final upgrade = _permissionUpgrade;
    if (upgrade != null) {
      return upgrade
          .then<void>((_) {}, onError: (Object _, StackTrace _) {})
          .then((_) => _refresh(force: force));
    }

    final refresh = _runRefresh(force: force);
    _refreshInFlight = refresh;
    return refresh.whenComplete(() {
      if (identical(_refreshInFlight, refresh)) {
        _refreshInFlight = null;
      }
    });
  }

  Future<void> _refreshIfNeeded() => _refresh(force: false);

  Future<void> _runRefresh({required bool force}) async {
    final generation = _sessionGeneration;
    if (!force) {
      final expRaw = await _storage.read(AuthStorage.kAccessTokenExp);

      if (expRaw == null) {
        _logger.fine('No token expiration found, assuming refresh not needed');
        return;
      }

      final exp = DateTime.tryParse(expRaw);

      if (exp == null) {
        return;
      }

      final now = DateTime.now().toUtc();

      final threshold = exp.subtract(const Duration(minutes: 5));

      if (now.isBefore(threshold)) {
        _logger.fine('Access token still valid');
        return;
      }
    }

    _logger.info(
      force
          ? 'Attempting token refresh after an unauthorized response...'
          : 'Access token expiring soon or already expired. '
                'Attempting refresh...',
    );

    final refreshToken = await _storage.read(AuthStorage.kRefreshToken);
    _requireGeneration(generation);

    if (refreshToken == null || refreshToken.isEmpty) {
      _logger.warning('No refresh token available to perform refresh');

      await _clearLocalSession(expectedGeneration: generation);

      throw SessionExpiredException();
    }

    TokenResponse? response;

    try {
      if (_refreshTokens != null) {
        response = await _refreshTokens(refreshToken);
      } else if (Platform.isWindows) {
        response = await WindowsAuthHandler.refresh(
          clientId: _clientId,
          redirectUri: _redirectUri,
          tokenEndpoint: _tokenEndpoint,
          refreshToken: refreshToken,
        );
      } else {
        response = await _appAuth.token(
          TokenRequest(
            _clientId,
            _redirectUri,
            serviceConfiguration: _serviceConfig,
            refreshToken: refreshToken,
          ),
        );
      }
    } catch (e) {
      _logger.severe('Token refresh failed (${e.runtimeType})');

      if (_isInvalidGrant(e)) {
        await _clearLocalSession(expectedGeneration: generation);
        throw SessionExpiredException();
      }

      // Retain the failure category without exposing native error details.
      throw AuthException(
        message: 'Failed to refresh tokens',
        code: 'TOKEN_REFRESH_FAILED',
        isNetworkFailure:
            e is NetworkException ||
            e is SocketException ||
            e is http.ClientException ||
            e is TimeoutException ||
            (e is ApiException && isServerErrorStatus(e.statusCode)) ||
            (e is FlutterAppAuthPlatformException &&
                e.platformErrorDetails.domain == 'NSURLErrorDomain' &&
                e.platformErrorDetails.error == null),
      );
    }

    if (response == null) {
      throw AuthException(
        message: 'Token refresh failed: No response from auth server',
        code: 'EMPTY_REFRESH_RESPONSE',
      );
    }

    _logger.info('Token refresh successful');

    await _withStorage(() async {
      _requireGeneration(generation);
      final previousScopes = _tokenScopes;
      await _persistTokens(response!, isRefresh: true);
      _requireGeneration(generation);
      _successfulRefreshGeneration++;
      if (!setEquals(previousScopes, _tokenScopes)) notifyListeners();
    });
  }

  /// Recovers from a 401 produced by [rejectedAccessToken].
  ///
  /// A refresh already in progress is joined first. If that refresh replaced
  /// the rejected token, its result is reused; otherwise one forced refresh is
  /// started through the same rotating-token single-flight guard.
  Future<String> recoverAfterUnauthorized(String rejectedAccessToken) async {
    final session = _sessionGeneration;
    final generationAtEntry = _successfulRefreshGeneration;

    while (true) {
      final inFlight = _refreshInFlight;
      if (inFlight != null) {
        await inFlight;
      }

      var currentToken = await _storage.read(AuthStorage.kAccessToken);
      _requireGeneration(session);
      if (currentToken != null &&
          currentToken.isNotEmpty &&
          (currentToken != rejectedAccessToken ||
              _successfulRefreshGeneration > generationAtEntry)) {
        return currentToken;
      }

      // A normal refresh may have started while storage was being read. Join
      // it, then re-check the token before deciding whether force is needed.
      final refreshStartedDuringRead = _refreshInFlight;
      if (refreshStartedDuringRead != null) {
        await refreshStartedDuringRead;
        continue;
      }

      await _refresh(force: true);

      currentToken = await _storage.read(AuthStorage.kAccessToken);
      _requireGeneration(session);
      if (currentToken == null || currentToken.isEmpty) {
        throw AuthException(
          message: 'Failed to recover authentication',
          code: 'TOKEN_REFRESH_FAILED',
        );
      }
      return currentToken;
    }
  }

  /// Detects an unrecoverable `invalid_grant` from either the Windows handler
  /// (typed [ApiException]) or flutter_appauth (a [PlatformException] whose
  /// payload carries the OAuth error).
  bool _isInvalidGrant(Object e) {
    if (e is ApiException) {
      return e.code == 'INVALID_GRANT' || e.code == 'INVALID_TOKEN';
    }

    if (e is FlutterAppAuthPlatformException) {
      final error = e.platformErrorDetails.error?.toLowerCase();
      return error == 'invalid_grant' || error == 'invalid_token';
    }

    if (e is PlatformException) {
      if (_isExplicitInvalidTokenError(e.code)) {
        return true;
      }

      final details = e.details;
      if (details is Map) {
        final error = details['error'];
        return error is String && _isExplicitInvalidTokenError(error);
      }

      return details is String && _isExplicitInvalidTokenError(details);
    }

    return false;
  }

  bool _isExplicitInvalidTokenError(String value) {
    final normalized = value.toLowerCase();
    return normalized == 'invalid_grant' || normalized == 'invalid_token';
  }

  Future<void> _forgetCredentials() async {
    try {
      await _storage.delete(AuthStorage.kVerifiedAccount);
    } catch (e) {
      _logger.warning(
        'Failed to clear verified account binding (${e.runtimeType})',
      );
    }
    await _storage.deleteAll();
  }

  LibraryCacheLease? _detachIdentity({bool notify = true}) {
    final lease = _libraryLease;
    _sessionGeneration++;
    _refreshInFlight = null;
    _libraryLease = null;
    _verifiedAccountId = null;
    _cachedProfile = null;
    _setTokenScopes(const {});
    _hasSessionCache = false;

    if (notify) {
      notifyListeners();
    }
    return lease;
  }

  Future<void> _endIdentity() async {
    final lease = _detachIdentity();
    if (lease != null) await _library?.invalidate(lease);
  }

  Future<void> _clearLocalSession({
    bool notify = true,
    int? expectedGeneration,
  }) async {
    final generation = expectedGeneration ?? _sessionGeneration;
    _requireGeneration(generation);
    final lease = _detachIdentity(notify: notify);
    await _withStorage(() async {
      try {
        if (lease != null) await _library?.invalidate(lease);
      } finally {
        await _forgetCredentials();
      }
    });
  }

  Future<MbProfile> fetchProfile({bool forceRefresh = false}) async {
    final generation = _sessionGeneration;
    try {
      if (!forceRefresh && _cachedProfile != null) {
        return _cachedProfile!;
      }

      await _refreshIfNeeded();

      var accessToken = await _storage.read(AuthStorage.kAccessToken);
      _requireGeneration(generation);

      if (accessToken == null || accessToken.isEmpty) {
        throw AuthException(message: 'Not logged in', code: 'NOT_LOGGED_IN');
      }

      MbProfile profile;
      try {
        profile = await _network.fetchProfile(accessToken);
      } on AuthException catch (e) {
        if (e.code != 'AUTH_FAILED') {
          rethrow;
        }
        _requireGeneration(generation);
        final recoveredToken = await recoverAfterUnauthorized(accessToken);
        profile = await _network.fetchProfile(recoveredToken);
        accessToken = recoveredToken;
      }

      return await _withStorage(() async {
        _requireGeneration(generation);
        if (profile.id.isEmpty || profile.id.trim() != profile.id) {
          throw AuthException(
            message: 'Could not verify account identity',
            code: 'INVALID_ACCOUNT',
          );
        }
        if (_verifiedAccountId != null && _verifiedAccountId != profile.id) {
          try {
            await _endIdentity();
          } finally {
            await _forgetCredentials();
          }
          throw AuthException(
            message: 'Could not verify account identity',
            code: 'INVALID_ACCOUNT',
          );
        }
        final token = await _storage.read(AuthStorage.kAccessToken);
        if (token == null || token.isEmpty) throw SessionExpiredException();
        if (token != accessToken) {
          throw AuthException(
            message: 'Credentials changed during profile read',
          );
        }
        if (_tokenScopes.isEmpty && profile.scopes.isNotEmpty) {
          _setTokenScopes(profile.scopes.toSet());
        }
        await _storage.cacheProfile(profile);
        await _bindAccount(profile.id, token);
        await _activateLibrary(profile.id, generation);
        _requireGeneration(generation);
        _cachedProfile = profile;
        notifyListeners();
        return profile;
      });
    } catch (e) {
      _logger.severe('Failed to fetch profile (${e.runtimeType})');

      if (e is AppException) {
        rethrow;
      }

      throw AuthException(
        message: 'Failed to fetch profile',
        code: 'PROFILE_FETCH_FAILED',
      );
    }
  }

  Future<String> getValidAccessToken() async {
    final generation = _sessionGeneration;
    try {
      await _refreshIfNeeded();

      final token = await _storage.read(AuthStorage.kAccessToken);
      _requireGeneration(generation);

      if (token == null || token.isEmpty) {
        throw AuthException(message: 'Not logged in', code: 'NOT_LOGGED_IN');
      }

      return token;
    } catch (e) {
      _logger.severe(
        'Failed to get valid access token '
        '(${e.runtimeType})',
      );

      if (e is AppException) {
        rethrow;
      }

      throw AuthException(
        message: 'Failed to get valid access token',
        code: 'ACCESS_TOKEN_FAILED',
      );
    }
  }

  Future<void> logout() async {
    try {
      await _clearLocalSession();
    } catch (e) {
      _logger.severe('Failed to logout (${e.runtimeType})');

      throw AuthException(message: 'Failed to logout', code: 'LOGOUT_FAILED');
    }
  }
}
