import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/widgets/mb_pull_to_refresh.dart';

import '../../support/review_capture.dart';

const _asset = 'assets/branding/eirenyu/runtime/eren_refresh.webp';
final _artwork = find.byKey(const ValueKey('mb-refresh-artwork'));
final _control = find.byType(MbPullToRefresh);
const _scroll = ValueKey('outer-scroll');
const _inlineProgress = ValueKey('inline-progress');

class _RecordingCanvas extends Fake implements Canvas {
  Rect? source;

  @override
  void drawImageRect(ui.Image image, Rect src, Rect dst, Paint paint) {
    source = src;
  }
}

class _MissingArtwork extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) => key == _asset
      ? Future.error(StateError('Missing atlas'))
      : rootBundle.load(key);
}

Widget _app({
  required RefreshCallback onRefresh,
  Widget? child,
  ValueNotifier<bool>? visible,
  bool reducedMotion = false,
  bool reserveArtworkSpace = false,
  TargetPlatform platform = TargetPlatform.android,
  AssetBundle? bundle,
}) => MaterialApp(
  theme: ThemeData(platform: platform, fontFamily: 'Outfit'),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
    child: RepaintBoundary(key: reviewCaptureKey, child: child),
  ),
  home: Scaffold(
    body: Builder(
      builder: (context) {
        final control = MbPullToRefresh(
          onRefresh: onRefresh,
          reserveArtworkSpace: reserveArtworkSpace,
          child:
              child ??
              ListView(
                key: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(height: 64, child: Text('Cached content')),
                  LinearProgressIndicator(key: _inlineProgress, value: 0.4),
                ],
              ),
        );
        if (bundle != null) {
          return DefaultAssetBundle(bundle: bundle, child: control);
        }
        if (visible == null) return control;
        return ValueListenableBuilder<bool>(
          valueListenable: visible,
          child: control,
          builder: (_, shown, child) =>
              MbRefreshVisibility(visible: shown, child: child!),
        );
      },
    ),
  ),
);

Future<void> _precache(WidgetTester tester) async {
  await tester.runAsync(() async {
    await precacheImage(const AssetImage(_asset), tester.element(_control));
  });
  await tester.pump();
}

Future<void> _pull(
  WidgetTester tester, {
  Offset start = const Offset(180, 140),
}) async {
  await tester.dragFrom(start, const Offset(0, 370));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 170));
  await tester.pump();
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpAndSettle(const Duration(milliseconds: 20));
}

Rect _frame(WidgetTester tester) {
  final canvas = _RecordingCanvas();
  tester
      .widget<CustomPaint>(_artwork)
      .painter!
      .paint(canvas, const Size(90, 96));
  return canvas.source!;
}

void main() {
  setUpAll(loadReviewFonts);
  for (final reduceMotion in [false, true]) {
    testWidgets(
      'artwork retracts outside the results viewport (reduce motion: $reduceMotion)',
      (tester) async {
        final pending = Completer<void>();
        final visible = ValueNotifier(true);
        addTearDown(visible.dispose);
        var calls = 0;
        await tester.pumpWidget(
          _app(
            reducedMotion: reduceMotion,
            reserveArtworkSpace: true,
            visible: visible,
            onRefresh: () => ++calls == 1 ? pending.future : Future.value(),
          ),
        );
        await _precache(tester);
        final viewport = find.byKey(_scroll);
        final before = tester.getTopLeft(viewport).dy;
        final original = tester.element(viewport);
        await _pull(tester);
        expect(calls, 1);
        expect(tester.getTopLeft(viewport).dy, greaterThan(before));
        expect(
          tester.getBottomLeft(_artwork).dy,
          lessThanOrEqualTo(tester.getTopLeft(viewport).dy),
        );
        pending.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        if (!reduceMotion) {
          expect(_artwork, findsOneWidget);
          expect(
            tester.getBottomLeft(_artwork).dy,
            lessThanOrEqualTo(tester.getTopLeft(viewport).dy),
          );
          await captureReviewWidget(tester, 'stage11-refresh-exit-frame');
        }
        await tester.pump(const Duration(milliseconds: 240));
        expect(_artwork, findsNothing);
        expect(tester.getTopLeft(viewport).dy, before);
        expect(tester.element(viewport), same(original));

        await _pull(tester);
        expect(calls, 2);
        visible.value = false;
        await tester.pump();
        expect(_artwork, findsNothing);
        expect(tester.getTopLeft(viewport).dy, before);
        visible.value = true;
        await tester.pump(const Duration(milliseconds: 240));
        expect(_artwork, findsNothing);
        expect(tester.element(viewport), same(original));
      },
    );
  }

  testWidgets('subthreshold pull reveals the character then cancels', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(_app(onRefresh: () async => calls++));
    await _precache(tester);
    final gesture = await tester.startGesture(const Offset(180, 140));
    await gesture.moveBy(const Offset(0, 48));
    await tester.pump();
    expect(_artwork, findsOneWidget);
    expect(_frame(tester).topLeft, Offset.zero);
    await gesture.up();
    await _finish(tester);
    expect(calls, 0);
    expect(_artwork, findsNothing);
  });

  testWidgets('actual Future controls playback and repeated pulls coalesce', (
    tester,
  ) async {
    final pending = Completer<void>();
    var calls = 0;
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      _app(
        onRefresh: () {
          calls++;
          return pending.future;
        },
      ),
    );
    await _precache(tester);
    final inline = tester.widget(find.byKey(_inlineProgress));
    await _pull(tester);
    expect(calls, 1);
    expect(find.bySemanticsLabel('Refresh'), findsOneWidget);
    expect(find.text('Cached content'), findsOneWidget);
    expect(tester.getSize(_artwork).height, 96);
    final initial = _frame(tester);
    await tester.pump(const Duration(milliseconds: 150));
    expect(_frame(tester), isNot(initial));
    await tester.pump(const Duration(milliseconds: 1200));
    final loopFrame = _frame(tester);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(_frame(tester), loopFrame);
    await _pull(tester);
    expect(calls, 1);
    pending.complete();
    await _finish(tester);
    expect(_artwork, findsNothing);
    expect(find.bySemanticsLabel('Refresh'), findsNothing);
    expect(tester.widget(find.byKey(_inlineProgress)), same(inline));
    expect(tester.binding.hasScheduledFrame, isFalse);
    semantics.dispose();
  });

  testWidgets('fast success and failure allow another pull without a delay', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      _app(
        onRefresh: () async {
          calls++;
          if (calls == 1) throw StateError('Failed request');
        },
      ),
    );
    await _precache(tester);
    for (final expectedCalls in [1, 2]) {
      await _pull(tester);
      expect(calls, expectedCalls);
      await _finish(tester);
      expect(_artwork, findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'a hidden retained tab pauses artwork without losing the Future',
    (tester) async {
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      final pending = Completer<void>();
      var calls = 0;
      await tester.pumpWidget(
        _app(
          visible: visible,
          onRefresh: () {
            calls++;
            return pending.future;
          },
        ),
      );
      await _precache(tester);
      await _pull(tester);
      expect(_artwork, findsOneWidget);
      visible.value = false;
      await _finish(tester);
      expect(_artwork, findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      visible.value = true;
      await tester.pump();
      expect(_artwork, findsOneWidget);
      expect(calls, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      pending.completeError(StateError('Finished after removal'));
      await _finish(tester);
      expect(tester.takeException(), isNull);
      expect(tester.binding.hasScheduledFrame, isFalse);
    },
  );

  testWidgets('reduced motion uses one static frame and no idle ticker', (
    tester,
  ) async {
    final pending = Completer<void>();
    await tester.pumpWidget(
      _app(onRefresh: () => pending.future, reducedMotion: true),
    );
    await _precache(tester);
    await _pull(tester);
    expect(_frame(tester).topLeft, Offset.zero);
    await tester.pump(const Duration(milliseconds: 250));
    expect(_frame(tester).topLeft, Offset.zero);
    expect(tester.binding.hasScheduledFrame, isFalse);
    pending.complete();
    await _finish(tester);
    expect(_artwork, findsNothing);
  });

  for (final (count, platform) in [
    (0, TargetPlatform.android),
    (1, TargetPlatform.iOS),
    (40, TargetPlatform.android),
  ]) {
    testWidgets('count $count can refresh with $platform physics', (
      tester,
    ) async {
      var calls = 0;
      await tester.pumpWidget(
        _app(
          platform: platform,
          onRefresh: () async => calls++,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: count,
            itemBuilder: (_, index) =>
                SizedBox(height: 70, child: Text('$index')),
          ),
        ),
      );
      await _precache(tester);
      await _pull(tester);
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(_artwork, findsNothing);
    });
  }

  testWidgets('nested viewport cannot trigger the outer refresh', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      _app(
        onRefresh: () async => calls++,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: 300,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: 20,
                itemBuilder: (_, index) =>
                    SizedBox(height: 45, child: Text('$index')),
              ),
            ),
            const SizedBox(height: 350, child: Text('Outer list')),
          ],
        ),
      ),
    );
    await _precache(tester);
    await _pull(tester);
    await _finish(tester);
    expect(calls, 0);
    expect(_artwork, findsNothing);
    await _pull(tester, start: const Offset(180, 350));
    await _finish(tester);
    expect(calls, 1);
  });

  testWidgets('undecodable artwork leaves a safe refresh fallback', (
    tester,
  ) async {
    final pending = Completer<void>();
    await tester.pumpWidget(
      _app(onRefresh: () => pending.future, bundle: _MissingArtwork()),
    );
    await _pull(tester);
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    expect(_artwork, findsNothing);
    expect(tester.takeException(), isNull);
    pending.complete();
    await _finish(tester);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
  });

  testWidgets('runtime atlas decodes to 24 transparent 120-by-128 frames', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final bytes = await rootBundle.load(_asset);
      final codec = await ui.instantiateImageCodec(bytes.buffer.asUint8List());
      final image = (await codec.getNextFrame()).image;
      try {
        expect(codec.frameCount, 1);
        expect((image.width, image.height), (720, 512));
        final rgba = (await image.toByteData())!.buffer.asUint8List();
        for (var i = 0; i < 24; i++) {
          final left = i % 6 * 120;
          final top = i ~/ 6 * 128;
          int alpha(int x, int y) =>
              rgba[((top + y) * image.width + left + x) * 4 + 3];
          expect([
            alpha(0, 0),
            alpha(119, 0),
            alpha(0, 127),
            alpha(119, 127),
          ], everyElement(0));
          expect(alpha(52, 44), greaterThanOrEqualTo(250));
        }
      } finally {
        image.dispose();
        codec.dispose();
      }
    });
  });
}
