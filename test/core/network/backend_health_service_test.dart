import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/network/backend_health_service.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';

void main() {
  BackendHealthService build({http.Client? client, int failureThreshold = 3}) {
    return BackendHealthService(
      client: client ?? MockClient((_) async => http.Response('ok', 200)),
      failureThreshold: failureThreshold,
      probeInterval: const Duration(milliseconds: 50),
    );
  }

  test('starts in the unknown state', () {
    final health = build();
    expect(health.status.value, BackendHealthStatus.unknown);
    health.dispose();
  });

  test('a success moves it to healthy', () {
    final health = build();
    health.reportSuccess();
    expect(health.status.value, BackendHealthStatus.healthy);
    health.dispose();
  });

  test('goes down only after the failure threshold is reached', () {
    final health = build(failureThreshold: 3);

    health.reportServerFailure(context: 'x', statusCode: 530);
    health.reportServerFailure(context: 'x', statusCode: 502);
    expect(health.status.value, BackendHealthStatus.unknown);

    health.reportServerFailure(context: 'x', statusCode: 500);
    expect(health.status.value, BackendHealthStatus.down);

    health.dispose();
  });

  test('a 429 does not count toward the backend being down', () {
    final health = build(failureThreshold: 2);
    health.reportServerFailure(context: 'x', statusCode: 429);
    health.reportServerFailure(context: 'x', statusCode: 429);
    health.reportServerFailure(context: 'x', statusCode: 429);
    expect(health.status.value, BackendHealthStatus.unknown);
    health.dispose();
  });

  test('transport errors count toward the threshold', () {
    final health = build(failureThreshold: 2);
    health.reportServerFailure(context: 'x', error: 'SocketException');
    health.reportServerFailure(context: 'x', error: 'timeout');
    expect(health.status.value, BackendHealthStatus.down);
    health.dispose();
  });

  test('a real request succeeding brings it back up', () {
    final health = build(failureThreshold: 1);
    health.reportServerFailure(context: 'x', statusCode: 530);
    expect(health.status.value, BackendHealthStatus.down);

    health.reportSuccess();
    expect(health.status.value, BackendHealthStatus.healthy);
    health.dispose();
  });

  test('recovery probe brings it back up when the origin answers', () async {
    final health = build(
      failureThreshold: 1,
      client: MockClient((_) async => http.Response('not found', 404)),
    );
    health.reportServerFailure(context: 'x', statusCode: 530);
    expect(health.status.value, BackendHealthStatus.down);

    // A 404 still proves the origin is reachable.
    await health.checkNow();
    expect(health.status.value, BackendHealthStatus.healthy);
    health.dispose();
  });

  test('recovery probe keeps it down while the origin still 5xxs', () async {
    final health = build(
      failureThreshold: 1,
      client: MockClient((_) async => http.Response('bad gateway', 502)),
    );
    health.reportServerFailure(context: 'x', statusCode: 530);
    expect(health.status.value, BackendHealthStatus.down);

    await health.checkNow();
    expect(health.status.value, BackendHealthStatus.down);
    health.dispose();
  });

  test('reportApiOutcome is a no-op when the service is not registered', () {
    // getIt has nothing registered in this test — must not throw.
    reportApiOutcome(ok: false, context: 'x', statusCode: 500);
    reportApiOutcome(ok: true, context: 'x', statusCode: 200);
  });

  test(
    'a held probe is discarded when the app goes to the background',
    () async {
      final first = Completer<http.Response>();
      final started = Completer<void>();
      final resumed = Completer<void>();
      var calls = 0;
      final health = BackendHealthService(
        failureThreshold: 1,
        rateLimits: RateLimitCoordinator(),
        client: MockClient((_) async {
          if (++calls == 1) {
            started.complete();
            return first.future;
          }
          resumed.complete();
          return http.Response('unavailable', 502);
        }),
      );
      addTearDown(health.dispose);
      health.reportServerFailure(context: 'fixture', statusCode: 502);
      final probe = health.checkNow();
      await started.future;
      health.updateLifecycle(AppLifecycleState.paused);
      await health.checkNow();
      expect(calls, 1);
      health.updateLifecycle(AppLifecycleState.resumed);
      first.complete(http.Response('success from previous foreground', 200));
      await probe;
      await resumed.future;
      expect(calls, 2);
      expect(health.isDown, isTrue);
    },
  );

  test(
    'probe rate limit gates local retries and preserves a longer deadline',
    () async {
      var now = DateTime.utc(2026, 12, 11);
      final limits = RateLimitCoordinator(clock: () => now);
      var calls = 0;
      final health = BackendHealthService(
        rateLimits: limits,
        client: MockClient(
          (_) async => ++calls == 1
              ? http.Response('', 429, headers: {'Retry-After': '12'})
              : http.Response('', 200),
        ),
      );
      addTearDown(health.dispose);
      await health.checkNow();
      final deadline = limits.deadline.value;
      limits.updateFromRetryAfter('2');
      await health.checkNow();
      expect(calls, 1);
      expect(limits.deadline.value, deadline);
      expect(health.status.value, BackendHealthStatus.unknown);
      now = now.add(const Duration(seconds: 12));
      await health.checkNow();
      expect(calls, 2);
      expect(health.status.value, BackendHealthStatus.healthy);
    },
  );

  test('isServerErrorStatus only flags 5xx', () {
    expect(isServerErrorStatus(200), isFalse);
    expect(isServerErrorStatus(404), isFalse);
    expect(isServerErrorStatus(429), isFalse);
    expect(isServerErrorStatus(500), isTrue);
    expect(isServerErrorStatus(530), isTrue);
  });
}
