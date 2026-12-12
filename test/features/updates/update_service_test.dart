import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:eirenyu/features/updates/services/update_service.dart';

Map<String, dynamic> _releaseJson({
  String tag = 'v99.0.0',
  bool draft = false,
  bool prerelease = false,
  List<Map<String, dynamic>>? assets,
}) => {
  'tag_name': tag,
  'name': 'Release $tag',
  'body': 'Changelog',
  'html_url': 'https://github.com/Brainer-00/EirenYu/releases/tag/$tag',
  'draft': draft,
  'prerelease': prerelease,
  'published_at': '2026-01-01T00:00:00Z',
  'assets': assets ?? [_ipa(tag)],
};

Map<String, dynamic> _ipa(String tag) => {
  'name': 'EirenYu-$tag-unsigned.ipa',
  'browser_download_url':
      'https://github.com/Brainer-00/EirenYu/releases/download/$tag/'
      'EirenYu-$tag-unsigned.ipa',
  'state': 'uploaded',
  'size': 1234,
};

http.Client _clientWith(int status, Object body) => MockClient(
  (request) async => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  ),
);

void main() {
  group('UpdateService release responses', () {
    test('returns release on 200', () async {
      final client = _clientWith(200, [_releaseJson()]);
      final svc = UpdateService(client: client);
      final result = await svc.checkForUpdate();
      expect(result.status, UpdateStatus.available);
      expect(result.release!.tagName, 'v99.0.0');
      svc.dispose();
    });

    test('skips draft releases', () async {
      final client = _clientWith(200, [
        _releaseJson(tag: 'v99.0.0', draft: true),
        _releaseJson(tag: 'v98.0.0'),
      ]);
      final svc = UpdateService(client: client);
      final result = await svc.checkForUpdate();
      expect(result.release?.tagName, 'v98.0.0');
      svc.dispose();
    });

    test(
      'requests a release window large enough to see past prereleases',
      () async {
        late Uri requestedUri;
        final client = MockClient((request) async {
          requestedUri = request.url;
          return http.Response(jsonEncode(<dynamic>[]), 200);
        });
        final svc = UpdateService(client: client, currentVersion: '1.0.0');

        await svc.checkForUpdate();

        expect(requestedUri.queryParameters['per_page'], '30');
        expect(requestedUri.host, 'api.github.com');
        expect(requestedUri.path, '/repos/Brainer-00/EirenYu/releases');
        svc.dispose();
      },
    );

    test('distinguishes service failure from up to date', () async {
      final client = _clientWith(500, {'error': 'server error'});
      final svc = UpdateService(client: client);
      final result = await svc.checkForUpdate();
      expect(result.status, UpdateStatus.unavailable);
      svc.dispose();
    });

    test('distinguishes offline from up to date', () async {
      final client = MockClient(
        (_) async => throw const SocketException('no network'),
      );
      final svc = UpdateService(client: client);
      final result = await svc.checkForUpdate();
      expect(result.status, UpdateStatus.offline);
      svc.dispose();
    });

    test('empty release list has no available update', () async {
      final client = _clientWith(200, <dynamic>[]);
      final svc = UpdateService(client: client);
      final result = await svc.checkForUpdate();
      expect(result.status, UpdateStatus.unavailable);
      svc.dispose();
    });
  });

  group('UpdateService.checkForUpdate', () {
    test('installed notes remain available when its IPA is missing', () async {
      final service = UpdateService(
        client: _clientWith(200, [_releaseJson(tag: 'v2.0.0', assets: [])]),
        currentVersion: '2.0.0',
      );
      addTearDown(service.dispose);
      final result = await service.checkForUpdate();
      expect(result.status, UpdateStatus.unavailable);
      expect(result.release, isNull);
      expect(result.installedRelease?.tagName, 'v2.0.0');
    });
    test('returns release when newer than installed', () async {
      final client = _clientWith(200, [_releaseJson(tag: 'v99.0.0')]);
      final svc = UpdateService(client: client);
      final result = await svc.checkForUpdate();
      expect(result.status, UpdateStatus.available);
      svc.dispose();
    });

    test('older releases do not confirm the installed version', () async {
      final client = _clientWith(200, [_releaseJson(tag: 'v0.1.0')]);
      final svc = UpdateService(client: client);
      final result = await svc.checkForUpdate();
      expect(result.status, UpdateStatus.unavailable);
      svc.dispose();
    });

    test('stable installation ignores newer GitHub prerelease', () async {
      final client = _clientWith(200, [
        _releaseJson(tag: 'v1.1.0-pre-release-3', prerelease: true),
        _releaseJson(tag: 'v1.0.1'),
      ]);
      final svc = UpdateService(client: client, currentVersion: '1.0.0');

      final result = await svc.checkForUpdate();

      expect(result.release?.tagName, 'v1.0.1');
      svc.dispose();
    });

    test(
      'stable installation ignores prerelease tag when GitHub flag is false',
      () async {
        final client = _clientWith(200, [
          _releaseJson(tag: 'v1.1.0-pre-release-3'),
        ]);
        final svc = UpdateService(client: client, currentVersion: '1.0.0');

        final result = await svc.checkForUpdate();

        expect(result.status, UpdateStatus.unavailable);
        svc.dispose();
      },
    );

    test(
      'stable installation skips misclassified prerelease before stable',
      () async {
        final client = _clientWith(200, [
          _releaseJson(tag: 'v1.2.0-pre-release-4'),
          _releaseJson(tag: 'v1.0.1'),
        ]);
        final svc = UpdateService(client: client, currentVersion: '1.0.0');

        final result = await svc.checkForUpdate();

        expect(result.release?.tagName, 'v1.0.1');
        svc.dispose();
      },
    );

    test(
      'stable installation returns null when only prereleases are newer',
      () async {
        final client = _clientWith(200, [
          _releaseJson(tag: 'v1.1.0-pre-release-3', prerelease: true),
        ]);
        final svc = UpdateService(client: client, currentVersion: '1.0.0');

        final result = await svc.checkForUpdate();

        expect(result.status, UpdateStatus.unavailable);
        svc.dispose();
      },
    );

    test('prerelease installation can receive a newer prerelease', () async {
      final client = _clientWith(200, [
        _releaseJson(tag: 'v1.1.0-pre-release-3', prerelease: true),
      ]);
      final svc = UpdateService(
        client: client,
        currentVersion: '1.1.0-pre-release-2',
      );

      final result = await svc.checkForUpdate();

      expect(result.release?.tagName, 'v1.1.0-pre-release-3');
      svc.dispose();
    });

    test(
      'prerelease installation accepts prerelease tag when GitHub flag is false',
      () async {
        final client = _clientWith(200, [
          _releaseJson(tag: 'v1.1.0-pre-release-3'),
        ]);
        final svc = UpdateService(
          client: client,
          currentVersion: '1.1.0-pre-release-2',
        );

        final result = await svc.checkForUpdate();

        expect(result.release?.tagName, 'v1.1.0-pre-release-3');
        svc.dispose();
      },
    );

    test(
      'prerelease installation can receive stable release of same base',
      () async {
        final client = _clientWith(200, [_releaseJson(tag: 'v1.1.0')]);
        final svc = UpdateService(
          client: client,
          currentVersion: '1.1.0-pre-release-2',
        );

        final result = await svc.checkForUpdate();

        expect(result.release?.tagName, 'v1.1.0');
        svc.dispose();
      },
    );

    test(
      'chooses highest eligible version rather than first API item',
      () async {
        final client = _clientWith(200, [
          _releaseJson(tag: 'v1.0.1'),
          _releaseJson(tag: 'v1.3.0'),
          _releaseJson(tag: 'v1.2.0'),
        ]);
        final svc = UpdateService(client: client, currentVersion: '1.0.0');

        final result = await svc.checkForUpdate();

        expect(result.release?.tagName, 'v1.3.0');
        svc.dispose();
      },
    );

    test('same and older eligible releases do not trigger an update', () async {
      final client = _clientWith(200, [
        _releaseJson(tag: 'v1.0.0'),
        _releaseJson(tag: 'v0.9.9'),
      ]);
      final svc = UpdateService(client: client, currentVersion: '1.0.0+15');

      final result = await svc.checkForUpdate();

      expect(result.status, UpdateStatus.upToDate);
      expect(result.installedRelease?.tagName, 'v1.0.0');
      svc.dispose();
    });

    test(
      'malformed release entries are skipped without aborting the check',
      () async {
        final malformed = _releaseJson(tag: 'not-a-version')..['draft'] = 'no';
        final client = _clientWith(200, [
          malformed,
          _releaseJson(tag: ''),
          'not an object',
          _releaseJson(tag: 'v1.0.2'),
        ]);
        final svc = UpdateService(client: client, currentVersion: '1.0.0');

        final result = await svc.checkForUpdate();

        expect(result.release?.tagName, 'v1.0.2');
        svc.dispose();
      },
    );
  });

  test(
    'a launch checks once and manual checks share only active requests',
    () async {
      final response = Completer<http.Response>();
      var requests = 0;
      final service = UpdateService(
        client: MockClient((request) {
          requests++;
          expect(request.followRedirects, isFalse);
          return response.future;
        }),
      );
      addTearDown(service.dispose);

      final launch = service.checkOnLaunch();
      final manual = service.checkForUpdate();
      expect(await service.checkOnLaunch(), isNull);
      response.complete(http.Response(jsonEncode([_releaseJson()]), 200));
      expect(await launch, same(await manual));
      expect(requests, 1);
      expect((await service.checkForUpdate()).status, UpdateStatus.available);
      expect(requests, 2);
    },
  );

  test(
    'checks the exact release page and only accepts uploaded iOS IPA assets',
    () async {
      final service = UpdateService(
        client: _clientWith(200, [
          _releaseJson(tag: 'v99.0.0', assets: []),
          _releaseJson(
            tag: 'v98.0.0',
            assets: [_ipa('v98.0.0')..['state'] = 'new'],
          ),
          _releaseJson(tag: 'v97.0.0', assets: [_ipa('v97.0.0')..['size'] = 0]),
          _releaseJson(
            tag: 'v96.0.0',
            assets: [_ipa('v96.0.0')..['name'] = 'Other.ipa'],
          ),
          _releaseJson(
            tag: 'v95.0.0',
            assets: [
              _ipa('v95.0.0')
                ..['browser_download_url'] = 'https://example.org/file.ipa',
            ],
          ),
          _releaseJson(tag: 'v94.0.0')
            ..['html_url'] =
                'https://github.com/other/repo/releases/tag/v94.0.0',
          _releaseJson(tag: 'v93.0.0')
            ..['html_url'] =
                'https://github.com:444/Brainer-00/EirenYu/releases/tag/v93.0.0',
          _releaseJson(tag: 'v92.0.0')
            ..['html_url'] =
                'https://github.com/Brainer-00/EirenYu/releases/tag/v92.0.0?download=1',
          _releaseJson(tag: 'v91.0.0'),
        ]),
      );
      addTearDown(service.dispose);
      final result = await service.checkForUpdate();
      expect(result.release?.tagName, 'v91.0.0');
      expect(
        UpdateService.releasePage(result.release!).toString(),
        'https://github.com/Brainer-00/EirenYu/releases/tag/v91.0.0',
      );
    },
  );

  test('recognizes a rate limit and respects the retry interval', () async {
    var requests = 0;
    final service = UpdateService(
      client: MockClient((_) async {
        requests++;
        return http.Response(
          '{}',
          403,
          headers: {'x-ratelimit-remaining': '0', 'retry-after': '60'},
        );
      }),
    );
    addTearDown(service.dispose);
    expect((await service.checkForUpdate()).status, UpdateStatus.rateLimited);
    expect((await service.checkForUpdate()).status, UpdateStatus.rateLimited);
    expect(requests, 1);
  });

  test('distinguishes malformed JSON from an empty release list', () async {
    final service = UpdateService(
      client: MockClient((_) async => http.Response('[', 200)),
    );
    addTearDown(service.dispose);
    expect(
      (await service.checkForUpdate()).status,
      UpdateStatus.invalidResponse,
    );
  });
}
