import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:eirenyu/core/database/database.dart';
import 'package:eirenyu/core/di/service_locator.dart';
import 'package:eirenyu/core/exceptions/app_exceptions.dart';
import 'package:eirenyu/core/logging/logging_service.dart';
import 'package:eirenyu/features/profile/models/mb_profile.dart';
import 'package:eirenyu/features/profile/services/auth/auth_network_client.dart';
import 'package:eirenyu/features/profile/services/auth/auth_storage.dart';
import 'package:eirenyu/features/profile/services/profile_auth_service.dart';

class MemoryAuthStorage extends AuthStorage {
  final values = <String, String>{};
  String? failOnWriteKey;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String? value) async {
    if (key == failOnWriteKey) {
      throw PlatformException(code: 'write-failed');
    }
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<void> deleteAll() async => values.clear();
}

class FakeAuthNetworkClient extends AuthNetworkClient {
  @override
  Future<MbProfile> fetchProfile(String accessToken) async {
    return MbProfile(id: 'user-1', role: 'user', scopes: ['openid']);
  }
}

class SequencedAuthNetworkClient extends AuthNetworkClient {
  SequencedAuthNetworkClient(this.results);

  final List<Object> results;
  final tokens = <String>[];

  @override
  Future<MbProfile> fetchProfile(String accessToken) async {
    tokens.add(accessToken);
    final result = results.removeAt(0);
    if (result is MbProfile) return result;
    throw result;
  }
}

class _ProfileNetwork extends AuthNetworkClient {
  _ProfileNetwork(this.handler);
  final Future<MbProfile> Function(String token) handler;

  @override
  Future<MbProfile> fetchProfile(String accessToken) => handler(accessToken);
}

TokenResponse tokenResponse({
  String? accessToken = 'access-new',
  String? refreshToken,
  String? idToken,
  DateTime? expiration,
  List<String>? scopes = const ['openid'],
}) {
  return TokenResponse(
    accessToken,
    refreshToken,
    expiration,
    idToken,
    'Bearer',
    scopes,
    const {},
  );
}

void main() {
  late MemoryAuthStorage storage;
  late ProfileAuthService auth;

  setUp(() async {
    await resetServiceLocator();
    getIt.registerSingleton<LoggingService>(LoggingService());
    storage = MemoryAuthStorage();
    dotenv.loadFromString(
      envString:
          'EIRENYU_APP_CLIENT_ID=${AppConstants.oauthClientId}\n'
          'EIRENYU_APP_REDIRECT_URI='
          'io.github.brainer00.eirenyu://oauthredirect',
    );
    auth = ProfileAuthService(
      storage: storage,
      network: FakeAuthNetworkClient(),
    );
  });

  ProfileAuthService serviceForLogin(TokenResponse response) {
    return ProfileAuthService(
      storage: storage,
      network: FakeAuthNetworkClient(),
      loginTokens: () async => response,
    );
  }

  test(
    'rejects a mismatched public registration before opening OAuth',
    () async {
      dotenv.loadFromString(
        envString:
            'EIRENYU_APP_CLIENT_ID=unrelated-registration\n'
            'EIRENYU_APP_REDIRECT_URI=${AppConstants.oauthRedirectUri}',
      );
      final service = ProfileAuthService(
        storage: storage,
        network: FakeAuthNetworkClient(),
        loginTokens: () async => fail('Browser must stay closed'),
      );
      addTearDown(service.dispose);

      await expectLater(
        service.login(),
        throwsA(
          isA<AuthException>().having(
            (error) => error.code,
            'code',
            'INVALID_OAUTH_CLIENT_ID',
          ),
        ),
      );
      expect(service.isLoggedIn, isFalse);
      expect(storage.values, isEmpty);
    },
  );

  group('Stack permission upgrade', () {
    const original = [
      'openid',
      'profile',
      'library.read',
      'library.write',
      'offline_access',
    ];

    late AppDatabase database;
    late bool first;
    late Future<TokenResponse?> Function() replacement;
    late Future<TokenResponse?> Function(String) refresh;
    late String replacementOwner;

    setUp(() async {
      database = AppDatabase.forTesting(NativeDatabase.memory());
      first = true;
      replacementOwner = 'user-1';
      refresh = (_) async => throw StateError('Unexpected token refresh');
      auth = ProfileAuthService(
        storage: storage,
        library: database.ownedLibraryDao,
        network: _ProfileNetwork(
          (token) async => MbProfile(
            id: token == 'legacy' ? 'user-1' : replacementOwner,
            role: 'user',
            scopes: original,
          ),
        ),
        loginTokens: () async {
          if (!first) return replacement();
          first = false;
          return tokenResponse(
            accessToken: 'legacy',
            refreshToken: 'legacy-refresh',
            scopes: original,
          );
        },
        refreshTokens: (token) => refresh(token),
      );
      await auth.login();
      expect(auth.canReadStacks, isFalse);
      expect(auth.canWriteStacks, isFalse);
    });

    tearDown(() async {
      auth.dispose();
      await database.close();
    });

    test(
      'same account can grant read and write without losing its lease',
      () async {
        final lease = auth.libraryLease;
        replacement = () async => tokenResponse(
          refreshToken: 'upgraded-refresh',
          scopes: [...original, 'stack.read', 'stack.write'],
        );
        await auth.upgradeStackPermissions();
        expect(auth.canReadStacks, isTrue);
        expect(auth.canWriteStacks, isTrue);
        expect(auth.libraryLease, same(lease));
        expect(storage.values[AuthStorage.kRefreshToken], 'upgraded-refresh');

        final restarted = ProfileAuthService(
          storage: storage,
          network: FakeAuthNetworkClient(),
          library: database.ownedLibraryDao,
        );
        await restarted.init();
        expect(restarted.canReadStacks, isTrue);
        expect(restarted.canWriteStacks, isTrue);
      },
    );

    test('read-only permission stays read-only', () async {
      replacement = () async => tokenResponse(
        refreshToken: 'upgraded-refresh',
        scopes: [...original, 'stack.read'],
      );
      await auth.upgradeStackPermissions();
      expect(auth.canReadStacks, isTrue);
      expect(auth.canWriteStacks, isFalse);
    });

    test(
      'replacement retains existing Stack and previously granted permissions',
      () async {
        const all = [...original, 'stack.read', 'stack.write', 'badges'];
        replacement = () async => tokenResponse(
          accessToken: 'full-grant',
          refreshToken: 'full-refresh',
          scopes: all,
        );
        final lease = auth.libraryLease;
        final initial = auth.stackAuthorizationGeneration;
        await auth.upgradeStackPermissions();
        final full = auth.stackAuthorizationGeneration;
        expect(full, greaterThan(initial));
        for (final omitted in ['stack.write', 'badges', 'library.write']) {
          replacement = () async => tokenResponse(
            accessToken: 'partial-grant',
            refreshToken: 'partial-refresh',
            scopes: all.where((scope) => scope != omitted).toList(),
          );
          await expectLater(
            auth.upgradeStackPermissions(),
            throwsA(
              isA<AuthException>().having(
                (error) => error.code,
                'code',
                'SCOPE_NOT_GRANTED',
              ),
            ),
          );
          expect(auth.stackAuthorizationGeneration, full);
          expect(auth.libraryLease, same(lease));
          expect(await auth.getValidAccessToken(), 'full-grant');
          expect(auth.canReadStacks && auth.canWriteStacks, isTrue);
        }
        replacement = () async => tokenResponse(
          accessToken: 'new-full-grant',
          refreshToken: 'new-full-refresh',
          scopes: all,
        );
        await auth.upgradeStackPermissions();
        expect(auth.stackAuthorizationGeneration, greaterThan(full));
        expect(auth.libraryLease, same(lease));
      },
    );

    test(
      'refresh tracks Stack loss and restoration without changing the Library lease',
      () async {
        const stackScopes = [...original, 'stack.read', 'stack.write'];
        replacement = () async => tokenResponse(
          accessToken: 'with-stacks',
          refreshToken: 'with-stacks-refresh',
          scopes: stackScopes,
        );
        await auth.upgradeStackPermissions();
        final lease = auth.libraryLease;
        final session = auth.sessionGeneration;
        final granted = auth.stackAuthorizationGeneration;
        refresh = (token) async {
          expect(token, 'with-stacks-refresh');
          return tokenResponse(
            accessToken: 'library-only',
            refreshToken: 'library-only-refresh',
            scopes: original,
          );
        };
        expect(
          await auth.recoverAfterUnauthorized('with-stacks'),
          'library-only',
        );
        final loss = auth.stackAuthorizationGeneration;
        expect(loss, greaterThan(granted));
        expect(auth.canReadStacks || auth.canWriteStacks, isFalse);
        expect(await auth.getValidAccessToken(), 'library-only');
        expect(auth.libraryLease, same(lease));
        expect(auth.sessionGeneration, session);
        refresh = (token) async {
          expect(token, 'library-only-refresh');
          return tokenResponse(
            accessToken: 'stacks-restored',
            refreshToken: 'stacks-restored-refresh',
            scopes: stackScopes,
          );
        };
        expect(
          await auth.recoverAfterUnauthorized('library-only'),
          'stacks-restored',
        );
        expect(auth.stackAuthorizationGeneration, greaterThan(loss));
        expect(auth.canReadStacks && auth.canWriteStacks, isTrue);
        expect(auth.libraryLease, same(lease));
        expect(auth.sessionGeneration, session);
      },
    );

    for (final cancelled in [true, false]) {
      test(
        'cancelled or denied consent preserves Library access ($cancelled)',
        () async {
          final lease = auth.libraryLease;
          replacement = () async => throw (cancelled
              ? AuthCancelledException()
              : AuthException(message: 'Access denied', code: 'ACCESS_DENIED'));
          await expectLater(
            auth.upgradeStackPermissions(),
            throwsA(isA<AppException>()),
          );
          expect(auth.libraryLease, same(lease));
          expect(auth.isLoggedIn, isTrue);
          expect(await auth.getValidAccessToken(), 'legacy');
          expect(auth.canReadStacks, isFalse);
        },
      );
    }

    test(
      'another account and unverified scopes both retain existing credentials',
      () async {
        final lease = auth.libraryLease;
        replacementOwner = 'other';
        replacement = () async => tokenResponse(
          refreshToken: 'not-adopted',
          scopes: [...original, 'stack.read', 'stack.write'],
        );
        await expectLater(
          auth.upgradeStackPermissions(),
          throwsA(
            isA<AuthException>().having(
              (error) => error.code,
              'code',
              'ACCOUNT_MISMATCH',
            ),
          ),
        );
        replacementOwner = 'user-1';
        replacement = () async =>
            tokenResponse(refreshToken: 'not-adopted', scopes: null);
        await expectLater(
          auth.upgradeStackPermissions(),
          throwsA(
            isA<AuthException>().having(
              (error) => error.code,
              'code',
              'SCOPE_NOT_GRANTED',
            ),
          ),
        );
        expect(auth.libraryLease, same(lease));
        expect(await auth.getValidAccessToken(), 'legacy');
        expect(auth.canReadStacks, isFalse);
      },
    );

    test('logout invalidates a pending permission callback', () async {
      final started = Completer<void>();
      final callback = Completer<TokenResponse?>();
      replacement = () {
        started.complete();
        return callback.future;
      };
      final upgrade = auth.upgradeStackPermissions();
      final failure = expectLater(
        upgrade,
        throwsA(
          isA<AuthException>().having(
            (error) => error.code,
            'code',
            'SESSION_CHANGED',
          ),
        ),
      );
      await started.future;
      await auth.logout();
      callback.complete(
        tokenResponse(
          refreshToken: 'not-adopted',
          scopes: [...original, 'stack.read', 'stack.write'],
        ),
      );
      await failure;
      expect(auth.isLoggedIn, isFalse);
      expect(auth.libraryLease, isNull);
      expect(storage.values, isEmpty);
    });
  });

  group('verified Library identity', () {
    MbProfile identity(String id) =>
        MbProfile(id: id, role: 'user', scopes: ['openid']);

    test(
      'verified session restarts offline, while an unrelated token cannot reuse its owner',
      () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final dao = db.ownedLibraryDao;
        final first = ProfileAuthService(
          storage: storage,
          library: dao,
          loginTokens: () async => tokenResponse(accessToken: 'A'),
          network: _ProfileNetwork((_) async => identity('account-a')),
        );
        await first.login();
        final lease = first.libraryLease!;
        await dao.finishFullImport(
          lease,
          completeSeriesIds: {},
          watermark: 'retained',
        );

        final restarted = ProfileAuthService(
          storage: storage,
          library: dao,
          network: _ProfileNetwork((_) async => throw StateError('Offline')),
        );
        await restarted.init();
        expect(restarted.libraryLease?.owner.id, 'account-a');
        expect(
          restarted.libraryLease?.generation,
          greaterThan(lease.generation),
        );
        expect((await dao.readState(lease.owner))!.watermark, 'retained');
        storage.values[AuthStorage.kAccessToken] = 'unrelated-token';
        final unverified = ProfileAuthService(
          storage: storage,
          library: dao,
          network: _ProfileNetwork((_) async => throw StateError('Offline')),
        );
        await unverified.init();
        expect(unverified.libraryLease, isNull);
        expect(unverified.cachedProfile, isNull);
        expect((await dao.readState(lease.owner))!.watermark, 'retained');
      },
    );

    test('late profile from signed-out A cannot replace B', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      var next = 'A';
      var delayA = false;
      final started = Completer<void>();
      final lateProfile = Completer<MbProfile>();
      final auth = ProfileAuthService(
        storage: storage,
        library: db.ownedLibraryDao,
        loginTokens: () async => tokenResponse(accessToken: next),
        network: _ProfileNetwork((token) async {
          if (token == 'A' && delayA) {
            started.complete();
            return lateProfile.future;
          }
          return identity(token);
        }),
      );
      await auth.login();
      final leaseA = auth.libraryLease!;
      delayA = true;
      final stale = expectLater(
        auth.fetchProfile(forceRefresh: true),
        throwsA(isA<AuthException>()),
      );
      await started.future;
      final logout = auth.logout();
      expect(auth.libraryLease, isNull);
      await logout;
      next = 'B';
      await auth.login();
      lateProfile.complete(identity('A'));
      await stale;
      expect(auth.libraryLease?.owner.id, 'B');
      expect(auth.cachedProfile?.id, 'B');
      expect(
        (await db.ownedLibraryDao.readState(leaseA.owner))!.active,
        isFalse,
      );
    });

    test(
      'same-session refresh retains binding and invalid grant revokes it',
      () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        var rejected = false;
        var next = 'A';
        final auth = ProfileAuthService(
          storage: storage,
          library: db.ownedLibraryDao,
          loginTokens: () async =>
              tokenResponse(accessToken: next, refreshToken: 'refresh-$next'),
          refreshTokens: (_) async {
            if (rejected) {
              throw ApiException(
                message: 'expired',
                statusCode: 400,
                code: 'INVALID_GRANT',
              );
            }
            return tokenResponse(
              accessToken: 'A-rotated',
              refreshToken: 'refresh-a-rotated',
            );
          },
          network: _ProfileNetwork(
            (token) async => identity(token == 'B' ? 'B' : 'A'),
          ),
        );
        await auth.login();
        final leaseA = auth.libraryLease;
        expect(await auth.recoverAfterUnauthorized('A'), 'A-rotated');
        expect(auth.libraryLease, same(leaseA));
        rejected = true;
        await expectLater(
          auth.recoverAfterUnauthorized('A-rotated'),
          throwsA(isA<SessionExpiredException>()),
        );
        expect(auth.libraryLease, isNull);
        next = 'B';
        await auth.login();
        expect(auth.libraryLease?.owner.id, 'B');
      },
    );
  });

  group('token persistence', () {
    test('login stores a supplied refresh token', () async {
      auth = serviceForLogin(tokenResponse(refreshToken: 'refresh-new'));
      await auth.login();
      expect(storage.values[AuthStorage.kRefreshToken], 'refresh-new');
    });

    test(
      'initial login without optional tokens removes stale values',
      () async {
        storage.values.addAll({
          AuthStorage.kRefreshToken: 'refresh-old',
          AuthStorage.kIdToken: 'id-old',
          AuthStorage.kAccessTokenExp: 'expiry-old',
        });
        auth = serviceForLogin(tokenResponse());
        await auth.login();
        expect(storage.values[AuthStorage.kRefreshToken], isNull);
        expect(storage.values[AuthStorage.kIdToken], isNull);
        expect(storage.values[AuthStorage.kAccessTokenExp], isNull);
      },
    );

    test('refresh with a rotated refresh token replaces the old one', () async {
      storage.values[AuthStorage.kRefreshToken] = 'refresh-old';
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) async => tokenResponse(refreshToken: 'refresh-new'),
      );
      storage.values[AuthStorage.kAccessToken] = 'access-old';
      storage.values[AuthStorage.kAccessTokenExp] = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 1))
          .toIso8601String();
      await auth.getValidAccessToken();
      expect(storage.values[AuthStorage.kRefreshToken], 'refresh-new');
    });

    test('refresh without optional tokens preserves old values', () async {
      storage.values.addAll({
        AuthStorage.kRefreshToken: 'refresh-old',
        AuthStorage.kIdToken: 'id-old',
      });
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) async => tokenResponse(),
      );
      storage.values[AuthStorage.kAccessToken] = 'access-old';
      storage.values[AuthStorage.kAccessTokenExp] = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 1))
          .toIso8601String();
      await auth.getValidAccessToken();
      expect(storage.values[AuthStorage.kRefreshToken], 'refresh-old');
      expect(storage.values[AuthStorage.kIdToken], 'id-old');
    });

    test('refresh without expiration removes the old expiration', () async {
      storage.values.addAll({
        AuthStorage.kAccessToken: 'access-old',
        AuthStorage.kRefreshToken: 'refresh-old',
        AuthStorage.kAccessTokenExp: DateTime.now()
            .toUtc()
            .subtract(const Duration(minutes: 1))
            .toIso8601String(),
      });
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) async => tokenResponse(),
      );
      await auth.getValidAccessToken();
      expect(storage.values[AuthStorage.kAccessTokenExp], isNull);
    });

    test('missing or empty access token is rejected before writes', () async {
      storage.values[AuthStorage.kAccessToken] = 'access-old';
      for (final invalid in <String?>[null, '']) {
        auth = serviceForLogin(tokenResponse(accessToken: invalid));
        await expectLater(
          auth.login(),
          throwsA(
            isA<AuthException>().having(
              (error) => error.code,
              'code',
              'INVALID_TOKEN_RESPONSE',
            ),
          ),
        );
        expect(storage.values[AuthStorage.kAccessToken], 'access-old');
      }
    });

    test(
      'partial persistence failure clears the entire local session',
      () async {
        storage.values[AuthStorage.kProfileCache] = 'cached-profile';
        storage.failOnWriteKey = AuthStorage.kRefreshToken;
        auth = serviceForLogin(tokenResponse(refreshToken: 'refresh-new'));
        await expectLater(
          auth.login(),
          throwsA(
            isA<AuthException>().having(
              (error) => error.code,
              'code',
              'TOKEN_PERSIST_FAILED',
            ),
          ),
        );
        expect(storage.values, isEmpty);
        expect(await auth.hasSession(), isFalse);
        expect(auth.isLoggedIn, isFalse);
      },
    );
  });

  group('refresh failures', () {
    Future<void> seedExpiredSession() async {
      storage.values.addAll({
        AuthStorage.kAccessToken: 'access-old',
        AuthStorage.kRefreshToken: 'refresh-old',
        AuthStorage.kAccessTokenExp: DateTime.now()
            .toUtc()
            .subtract(const Duration(minutes: 1))
            .toIso8601String(),
      });
    }

    Future<void> expectSessionExpiredFor(Object error) async {
      await seedExpiredSession();
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) async => throw error,
      );

      await expectLater(
        auth.getValidAccessToken(),
        throwsA(isA<SessionExpiredException>()),
      );
      expect(storage.values, isEmpty);
    }

    Future<void> expectRefreshFailedAndSessionPreserved(
      Object error, {
      bool networkFailure = false,
    }) async {
      await seedExpiredSession();
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) async => throw error,
      );

      await expectLater(
        auth.getValidAccessToken(),
        throwsA(
          isA<AuthException>()
              .having(
                (exception) => exception.code,
                'code',
                'TOKEN_REFRESH_FAILED',
              )
              .having(
                (exception) => exception.isNetworkFailure,
                'isNetworkFailure',
                networkFailure,
              ),
        ),
      );
      expect(storage.values[AuthStorage.kAccessToken], 'access-old');
      expect(storage.values[AuthStorage.kRefreshToken], 'refresh-old');
    }

    test('generic PlatformException code invalid_grant expires session', () {
      return expectSessionExpiredFor(PlatformException(code: 'INVALID_GRANT'));
    });

    test('generic PlatformException details invalid_token expires session', () {
      return expectSessionExpiredFor(
        PlatformException(
          code: 'refresh_failed',
          details: const {'error': 'Invalid_Token'},
        ),
      );
    });

    test('generic PlatformException message mention preserves session', () {
      return expectRefreshFailedAndSessionPreserved(
        PlatformException(
          code: 'refresh_failed',
          message: 'Provider mentioned invalid_grant in prose',
        ),
      );
    });

    test('arbitrary generic PlatformException preserves session', () {
      return expectRefreshFailedAndSessionPreserved(
        PlatformException(code: '401', details: const {'status': 401}),
      );
    });

    test(
      'native offline token refresh keeps the session and network category',
      () {
        return expectRefreshFailedAndSessionPreserved(
          FlutterAppAuthPlatformException(
            code: 'token_failed',
            platformErrorDetails: FlutterAppAuthPlatformErrorDetails(
              domain: 'NSURLErrorDomain',
            ),
          ),
          networkFailure: true,
        );
      },
    );

    test('socket failure refreshing a token preserves the session', () {
      return expectRefreshFailedAndSessionPreserved(
        const SocketException('offline'),
        networkFailure: true,
      );
    });

    test('typed AppAuth invalid_grant expires session', () {
      return expectSessionExpiredFor(
        FlutterAppAuthPlatformException(
          code: 'token_failed',
          platformErrorDetails: FlutterAppAuthPlatformErrorDetails(
            error: 'invalid_grant',
          ),
        ),
      );
    });

    test('typed AppAuth invalid_token expires session', () {
      return expectSessionExpiredFor(
        FlutterAppAuthPlatformException(
          code: 'token_failed',
          platformErrorDetails: FlutterAppAuthPlatformErrorDetails(
            error: 'invalid_token',
          ),
        ),
      );
    });

    test('other typed AppAuth OAuth error preserves session', () {
      return expectRefreshFailedAndSessionPreserved(
        FlutterAppAuthPlatformException(
          code: 'token_failed',
          platformErrorDetails: FlutterAppAuthPlatformErrorDetails(
            error: 'temporarily_unavailable',
          ),
        ),
      );
    });

    test('explicit invalid_grant clears session and expires it', () async {
      await seedExpiredSession();
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) async => throw ApiException(
          message: 'refresh failed',
          statusCode: 400,
          code: 'INVALID_GRANT',
        ),
      );
      await expectLater(
        auth.getValidAccessToken(),
        throwsA(isA<SessionExpiredException>()),
      );
      expect(storage.values, isEmpty);
    });

    test('explicit invalid_token clears session and expires it', () async {
      await seedExpiredSession();
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) async => throw ApiException(
          message: 'refresh failed',
          statusCode: 401,
          code: 'INVALID_TOKEN',
        ),
      );
      await expectLater(
        auth.getValidAccessToken(),
        throwsA(isA<SessionExpiredException>()),
      );
      expect(storage.values, isEmpty);
    });

    for (final statusCode in [400, 401]) {
      test('unrelated HTTP $statusCode preserves session', () async {
        await seedExpiredSession();
        auth = ProfileAuthService(
          storage: storage,
          refreshTokens: (_) async => throw ApiException(
            message: 'refresh failed',
            statusCode: statusCode,
            code: 'TOKEN_REFRESH_FAILED',
          ),
        );
        await expectLater(
          auth.getValidAccessToken(),
          throwsA(
            isA<AuthException>().having(
              (error) => error.code,
              'code',
              'TOKEN_REFRESH_FAILED',
            ),
          ),
        );
        expect(storage.values[AuthStorage.kAccessToken], 'access-old');
        expect(storage.values[AuthStorage.kRefreshToken], 'refresh-old');
      });
    }

    test('generic refresh failure preserves session', () async {
      await seedExpiredSession();
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) async => throw StateError('temporary failure'),
      );
      await expectLater(
        auth.getValidAccessToken(),
        throwsA(
          isA<AuthException>().having(
            (error) => error.code,
            'code',
            'TOKEN_REFRESH_FAILED',
          ),
        ),
      );
      expect(storage.values[AuthStorage.kAccessToken], 'access-old');
    });
  });

  group('unauthorized recovery', () {
    final profile = MbProfile(
      id: 'user-1',
      role: 'user',
      scopes: const ['openid'],
    );

    void seedSession({bool includeRefreshToken = true}) {
      storage.values[AuthStorage.kAccessToken] = 'access-old';
      if (includeRefreshToken) {
        storage.values[AuthStorage.kRefreshToken] = 'refresh-old';
      }
      storage.values[AuthStorage.kAccessTokenExp] = DateTime.now()
          .toUtc()
          .add(const Duration(hours: 1))
          .toIso8601String();
    }

    test(
      'profile 401 forces refresh and retries once with new token',
      () async {
        seedSession();
        final network = SequencedAuthNetworkClient([
          AuthException(message: 'Unauthorized', code: 'AUTH_FAILED'),
          profile,
        ]);
        var refreshCalls = 0;
        auth = ProfileAuthService(
          storage: storage,
          network: network,
          refreshTokens: (_) async {
            refreshCalls++;
            return tokenResponse(refreshToken: 'refresh-new');
          },
        );

        expect(await auth.fetchProfile(forceRefresh: true), same(profile));
        expect(network.tokens, ['access-old', 'access-new']);
        expect(refreshCalls, 1);
      },
    );

    for (final code in ['INVALID_GRANT', 'INVALID_TOKEN']) {
      test('profile 401 followed by $code clears the session', () async {
        seedSession();
        final network = SequencedAuthNetworkClient([
          AuthException(message: 'Unauthorized', code: 'AUTH_FAILED'),
        ]);
        auth = ProfileAuthService(
          storage: storage,
          network: network,
          refreshTokens: (_) async => throw ApiException(
            message: 'Refresh rejected',
            statusCode: 400,
            code: code,
          ),
        );

        await expectLater(
          auth.fetchProfile(forceRefresh: true),
          throwsA(isA<SessionExpiredException>()),
        );
        expect(storage.values, isEmpty);
      });
    }

    test('a second profile 401 stops without another refresh', () async {
      seedSession();
      final network = SequencedAuthNetworkClient([
        AuthException(message: 'Unauthorized', code: 'AUTH_FAILED'),
        AuthException(message: 'Unauthorized', code: 'AUTH_FAILED'),
      ]);
      var refreshCalls = 0;
      auth = ProfileAuthService(
        storage: storage,
        network: network,
        refreshTokens: (_) async {
          refreshCalls++;
          return tokenResponse();
        },
      );

      await expectLater(
        auth.fetchProfile(forceRefresh: true),
        throwsA(
          isA<AuthException>().having(
            (error) => error.code,
            'code',
            'AUTH_FAILED',
          ),
        ),
      );
      expect(network.tokens, ['access-old', 'access-new']);
      expect(refreshCalls, 1);
    });

    test('non-401 profile failure does not force refresh', () async {
      seedSession();
      var refreshCalls = 0;
      auth = ProfileAuthService(
        storage: storage,
        network: SequencedAuthNetworkClient([
          AuthException(message: 'Server failed', code: 'PROFILE_FETCH_FAILED'),
        ]),
        refreshTokens: (_) async {
          refreshCalls++;
          return tokenResponse();
        },
      );

      await expectLater(
        auth.fetchProfile(forceRefresh: true),
        throwsA(
          isA<AuthException>().having(
            (error) => error.code,
            'code',
            'PROFILE_FETCH_FAILED',
          ),
        ),
      );
      expect(refreshCalls, 0);
    });

    test('transient forced-refresh failure preserves the session', () async {
      seedSession();
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) async => throw StateError('temporary failure'),
      );

      await expectLater(
        auth.recoverAfterUnauthorized('access-old'),
        throwsA(
          isA<AuthException>().having(
            (error) => error.code,
            'code',
            'TOKEN_REFRESH_FAILED',
          ),
        ),
      );
      expect(storage.values[AuthStorage.kAccessToken], 'access-old');
      expect(storage.values[AuthStorage.kRefreshToken], 'refresh-old');
    });

    test('missing refresh token expires the session', () async {
      seedSession(includeRefreshToken: false);
      auth = ProfileAuthService(storage: storage);

      await expectLater(
        auth.recoverAfterUnauthorized('access-old'),
        throwsA(isA<SessionExpiredException>()),
      );
      expect(storage.values, isEmpty);
    });

    test('concurrent recovery shares one rotating-token refresh', () async {
      seedSession();
      final response = Completer<TokenResponse?>();
      var refreshCalls = 0;
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) {
          refreshCalls++;
          return response.future;
        },
      );

      final first = auth.recoverAfterUnauthorized('access-old');
      final second = auth.recoverAfterUnauthorized('access-old');
      await Future<void>.delayed(Duration.zero);
      expect(refreshCalls, 1);

      response.complete(tokenResponse());
      expect(await Future.wait([first, second]), ['access-new', 'access-new']);
      expect(refreshCalls, 1);
    });

    test(
      'concurrent recovery shares refresh when access token is unchanged',
      () async {
        seedSession();
        final response = Completer<TokenResponse?>();
        var refreshCalls = 0;
        auth = ProfileAuthService(
          storage: storage,
          refreshTokens: (_) {
            refreshCalls++;
            return response.future;
          },
        );

        final first = auth.recoverAfterUnauthorized('access-old');
        final second = auth.recoverAfterUnauthorized('access-old');
        await Future<void>.delayed(Duration.zero);
        expect(refreshCalls, 1);

        response.complete(
          tokenResponse(
            accessToken: 'access-old',
            refreshToken: 'refresh-rotated',
          ),
        );

        expect(await Future.wait([first, second]), [
          'access-old',
          'access-old',
        ]);
        expect(refreshCalls, 1);
        expect(storage.values[AuthStorage.kRefreshToken], 'refresh-rotated');
      },
    );

    test('already-replaced rejected token does not refresh again', () async {
      seedSession();
      storage.values[AuthStorage.kAccessToken] = 'access-newer';
      var refreshCalls = 0;
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) async {
          refreshCalls++;
          return tokenResponse();
        },
      );

      expect(await auth.recoverAfterUnauthorized('access-old'), 'access-newer');
      expect(refreshCalls, 0);
    });

    test('recovery reuses a token produced by an in-flight refresh', () async {
      seedSession();
      storage.values[AuthStorage.kAccessTokenExp] = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 1))
          .toIso8601String();
      final response = Completer<TokenResponse?>();
      var refreshCalls = 0;
      auth = ProfileAuthService(
        storage: storage,
        refreshTokens: (_) {
          refreshCalls++;
          return response.future;
        },
      );

      final normalRefresh = auth.getValidAccessToken();
      await Future<void>.delayed(Duration.zero);
      final recovery = auth.recoverAfterUnauthorized('access-old');
      response.complete(tokenResponse());

      expect(await normalRefresh, 'access-new');
      expect(await recovery, 'access-new');
      expect(refreshCalls, 1);
    });
  });

  test('missing access token does not count as a session', () async {
    storage.values[AuthStorage.kRefreshToken] = 'orphaned';
    expect(await auth.hasSession(), isFalse);
    expect(storage.values, isEmpty);
  });

  test('explicit logout clears local credentials', () async {
    storage.values[AuthStorage.kAccessToken] = 'access';
    await auth.logout();
    expect(storage.values, isEmpty);
    expect(auth.isLoggedIn, isFalse);
  });

  test('typed AppAuth cancellation maps to AuthCancelledException', () async {
    auth = ProfileAuthService(
      storage: storage,
      network: FakeAuthNetworkClient(),
      loginTokens: () async => throw FlutterAppAuthUserCancelledException(
        code: 'user_cancelled',
        platformErrorDetails: FlutterAppAuthPlatformErrorDetails(),
      ),
    );

    await expectLater(auth.login(), throwsA(isA<AuthCancelledException>()));
  });
}
