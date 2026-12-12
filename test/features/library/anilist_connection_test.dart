import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/features/library/import/anilist_connection.dart';
import 'package:mangabaka_app/features/library/import/import_sources.dart';

final now = DateTime.utc(2026, 12, 11);

String _token(DateTime expiry) =>
    'e30.${base64Url.encode(utf8.encode(jsonEncode({'exp': expiry.millisecondsSinceEpoch ~/ 1000}))).replaceAll('=', '')}.fixture';

void main() {
  test('callback accepts only the active state and unexpired token', () {
    final token = _token(now.add(const Duration(days: 10)));
    final valid =
        'access_token=$token&state=expected&token_type=Bearer&expires_in=60';
    expect(AniListConnection.parseCallback(valid, 'expected', now), (
      token,
      now.add(const Duration(minutes: 1)),
    ));
    const destination = 'io.github.brainer00.mangabaka-ios://anilistredirect';
    expect(
      AniListConnection.parseRedirect(
        '$destination#$valid',
        'expected',
        now,
      ).$1,
      token,
    );
    for (final other in [
      'https://anilistredirect',
      'io.github.brainer00.mangabaka-ios://mangabakaredirect',
      '$destination/extra',
      '$destination?query=extra',
      '$destination:123',
    ]) {
      expect(
        () => AniListConnection.parseRedirect('$other#$valid', 'expected', now),
        throwsA(isA<ImportSourceException>()),
      );
    }
    for (final fragment in [
      valid.replaceFirst('state=expected', 'state=unknown'),
      '$valid&access_token=$token',
      'state=expected&error=access_denied',
      'state=expected&access_token=${_token(now)}',
    ]) {
      expect(
        () => AniListConnection.parseCallback(fragment, 'expected', now),
        throwsA(isA<ImportSourceException>()),
      );
    }
  });

  test('provider errors are allowlisted only after validating state', () {
    for (final (fragment, key) in [
      ('error=unsupported_grant_type&state=expected', 'anilist_grant_rejected'),
      ('error=access_denied&state=expected', 'anilist_access_denied'),
      ('error=unsupported_grant_type&state=foreign', 'anilist_auth_failed'),
      (
        'error=unsupported_grant_type&state=expected&state=other',
        'anilist_auth_failed',
      ),
      ('error=sensitive-server-response&state=expected', 'anilist_auth_failed'),
    ]) {
      expect(
        () => AniListConnection.parseCallback(
          '$fragment&error_description=sensitive-description',
          'expected',
          now,
        ),
        throwsA(
          isA<ImportSourceException>().having((error) => error.key, 'key', key),
        ),
      );
    }
  });

  test('verified account data and credentials stay with their owner', () async {
    final token = _token(now.add(const Duration(minutes: 9)));
    final storage = <String, String>{};
    var sent = 0;
    final importer = AniListImporter(
      rateLimits: RateLimitCoordinator(),
      client: MockClient((request) async {
        sent++;
        expect(request.headers['authorization'], 'Bearer $token');
        expect(request.url.host, 'graphql.anilist.co');
        final body = jsonDecode(request.body) as Map;
        final query = body['query'] as String;
        return http.Response(
          jsonEncode({
            'data': {
              'Viewer': {'id': 7, 'name': 'fixture-user'},
              if (query.contains('MediaListCollection'))
                'MediaListCollection': {
                  'hasNextChunk': false,
                  'user': {'id': 7},
                  'lists': [
                    {
                      'entries': [
                        {
                          'media': {
                            'id': 10,
                            'title': {'romaji': 'Title'},
                          },
                          'status': 'CURRENT',
                          'score': 86.5,
                          'private': true,
                          'notes': 'example note',
                        },
                      ],
                    },
                  ],
                },
            },
          }),
          200,
        );
      }),
    );
    addTearDown(importer.dispose);
    AniListConnection connection(String owner) => AniListConnection(
      ownerId: owner,
      importer: importer,
      now: () => now,
      authorize: (state) async =>
          'io.github.brainer00.mangabaka-ios://anilistredirect#state=$state&access_token=$token',
      read: (key) async => storage[key],
      save: (key, value) async {
        if (value == null) {
          storage.remove(key);
        } else {
          storage[key] = value;
        }
      },
    );
    final first = connection('mangabaka-a');
    final second = connection('mangabaka-b');
    await first.connect(current: () => false);
    expect(sent, 0);
    expect(storage, isEmpty);
    await first.connect(current: () => true);
    expect(first.account?.id, 7);
    await second.restore(current: () => true);
    expect(second.account, isNull);
    expect(sent, 1);
    final collection = await first.loadLibrary();
    final entry = collection.entries.single;
    expect(collection.userId, 7);
    expect(entry.title, 'Title');
    expect(entry.state, 'reading');
    expect(entry.reference, (source: 'anilist', id: '10'));
    expect(entry.tracking?.rating, 87);
    expect(entry.tracking?.isPrivate, isTrue);
    expect(entry.tracking?.note, 'example note');
    await first.disconnect();
    expect(storage, isEmpty);
    expect(first.account, isNull);
  });

  test(
    '429 suppresses later AniList requests without replaying them',
    () async {
      var sent = 0;
      final limits = RateLimitCoordinator(clock: () => now);
      final client = AniListImporter(
        rateLimits: limits,
        client: MockClient((_) async {
          sent++;
          return http.Response('', 429, headers: {'Retry-After': '70'});
        }),
      );
      addTearDown(client.dispose);
      for (var attempt = 0; attempt < 2; attempt++) {
        await expectLater(
          client.fetch('public'),
          throwsA(isA<ImportSourceException>()),
        );
      }
      expect(sent, 1);
      expect(limits.remainingCooldown, const Duration(seconds: 70));
    },
  );

  test(
    'account change during secure storage restores the prior credential',
    () async {
      final token = _token(now.add(const Duration(minutes: 9)));
      final writing = Completer<void>();
      final release = Completer<void>();
      var current = true;
      const previous = 'previous fixture';
      String? stored = previous;
      final importer = AniListImporter(
        client: MockClient(
          (_) async => http.Response(
            '{"data":{"Viewer":{"id":9,"name":"fixture-reader"}}}',
            200,
          ),
        ),
      );
      addTearDown(importer.dispose);
      final connection = AniListConnection(
        ownerId: 'credential-race-fixture',
        importer: importer,
        now: () => now,
        authorize: (state) async =>
            'io.github.brainer00.mangabaka-ios://anilistredirect#state=$state&access_token=$token',
        read: (_) async => stored,
        save: (_, value) async {
          stored = value;
          if (value != previous && !writing.isCompleted) {
            writing.complete();
            await release.future;
          }
        },
      );
      final connect = connection.connect(current: () => current);
      await writing.future;
      current = false;
      release.complete();
      await connect;
      expect(stored, previous);
      expect(connection.account, isNull);
    },
  );

  test('disconnect invalidates an outstanding native callback', () async {
    final result = Completer<String?>();
    final browser = Completer<String>();
    var requests = 0;
    final writes = <String?>[];
    final importer = AniListImporter(
      client: MockClient((_) async {
        requests++;
        return http.Response('', 500);
      }),
    );
    addTearDown(importer.dispose);
    final connection = AniListConnection(
      ownerId: 'late-callback-fixture',
      importer: importer,
      now: () => now,
      authorize: (state) {
        browser.complete(state);
        return result.future;
      },
      read: (_) async => null,
      save: (_, value) async => writes.add(value),
    );
    final connect = connection.connect(current: () => true);
    final state = await browser.future;
    await connection.disconnect();
    final token = _token(now.add(const Duration(minutes: 9)));
    result.complete(
      'io.github.brainer00.mangabaka-ios://anilistredirect#state=$state&access_token=$token',
    );
    await connect;
    expect(connection.account, isNull);
    expect(writes, [null]);
    expect(requests, 0);
  });
}
