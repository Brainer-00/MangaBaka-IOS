import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:eirenyu/core/theme/app_typography.dart';

const reviewCaptureKey = ValueKey('stage-63d-review-capture');

String? get _captureOutput =>
    Platform.environment['EIRENYU_STAGE12_SCREENSHOTS'] ??
    Platform.environment['EIRENYU_STAGE11_SCREENSHOTS'] ??
    Platform.environment['EIRENYU_STAGE9_SCREENSHOTS'] ??
    Platform.environment['EIRENYU_STAGE8_R4_SCREENSHOTS'] ??
    Platform.environment['EIRENYU_STAGE8_R3_SCREENSHOTS'] ??
    Platform.environment['EIRENYU_STAGE8_R2_SCREENSHOTS'] ??
    Platform.environment['EIRENYU_STAGE8_R1_SCREENSHOTS'] ??
    Platform.environment['EIRENYU_STAGE8_SCREENSHOTS'] ??
    Platform.environment['EIRENYU_STAGE64_SCREENSHOTS'] ??
    Platform.environment['EIRENYU_STAGE63D_SCREENSHOTS'];

Future<void> loadReviewFonts() async {
  if (_captureOutput == null) return;
  for (final (family, paths) in [
    ('BakbakOne', ['assets/fonts/BakbakOne-Regular.ttf']),
    (
      'Outfit',
      [
        'assets/fonts/Outfit-Regular.ttf',
        'assets/fonts/Outfit-Medium.ttf',
        'assets/fonts/Outfit-SemiBold.ttf',
        'assets/fonts/Outfit-Bold.ttf',
      ],
    ),
    ('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']),
  ]) {
    final loader = FontLoader(family);
    for (final path in paths) {
      loader.addFont(rootBundle.load(path));
    }
    await loader.load();
  }
  AppTypography.setTestMode(false);
}

Future<void> captureReviewWidget(WidgetTester tester, String name) async {
  final output = _captureOutput;
  if (output == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(reviewCaptureKey),
  );
  await tester.runAsync(() async {
    await Directory(output).create(recursive: true);
    final image = await boundary.toImage();
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    final captureName =
        Platform.environment['EIRENYU_STAGE8_R4_SCREENSHOTS'] != null
        ? 'r4-$name'
        : Platform.environment['EIRENYU_STAGE8_R3_SCREENSHOTS'] != null
        ? 'r3-$name'
        : Platform.environment['EIRENYU_STAGE8_R2_SCREENSHOTS'] != null
        ? 'r2-$name'
        : Platform.environment['EIRENYU_STAGE8_R1_SCREENSHOTS'] == null
        ? name
        : 'r1-$name';
    await File(
      '$output/$captureName.png',
    ).writeAsBytes(bytes.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> fixturePortraitArtwork(
  WidgetTester tester,
  List<String> urls,
  List<int?> decodeWidths, {
  Size size = const Size(64, 96),
}) async {
  await tester.runAsync(() async {
    final colors = [
      const Color(0xff51638d),
      const Color(0xffa75346),
      const Color(0xff416b64),
      const Color(0xff9c7651),
    ];
    for (final (index, url) in urls.indexed) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final w = size.width;
      final h = size.height;
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(w, h), [
            colors[index % colors.length],
            const Color(0xff162333),
          ]),
      );
      canvas.drawCircle(
        Offset(w * .7, h * .44),
        w * .25,
        Paint()..color = const Color(0xffd3bda6),
      );
      for (var ridge = 0; ridge < 4; ridge++) {
        final y = h * (.53 + ridge * .085);
        canvas.drawPath(
          Path()
            ..moveTo(0, y)
            ..quadraticBezierTo(w * .16, y - h * .27, w * .32, y - h * .07)
            ..quadraticBezierTo(w * .57, y + h * .17, w, y - h * .035)
            ..lineTo(w, h)
            ..lineTo(0, h)
            ..close(),
          Paint()
            ..color = Color.lerp(
              colors[index % colors.length],
              const Color(0xff101921),
              ridge * .22,
            )!,
        );
      }
      final title = TextPainter(
        text: TextSpan(
          text: ['Moonlit', 'Ember', 'Tideland', 'Summit'][index % 4],
          style: TextStyle(
            color: const Color(0xfff0e4d7),
            fontSize: w * .12,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: w * .9);
      title.paint(canvas, Offset(w * .07, h * .09));
      title.dispose();
      final picture = recorder.endRecording();
      final artwork = await picture.toImage(w.toInt(), h.toInt());
      picture.dispose();
      for (final width in decodeWidths) {
        final provider = ResizeImage.resizeIfNeeded(
          width,
          null,
          CachedNetworkImageProvider(url),
        );
        final key = await provider.obtainKey(ImageConfiguration.empty);
        PaintingBinding.instance.imageCache.evict(key);
        PaintingBinding.instance.imageCache.putIfAbsent(
          key,
          () => OneFrameImageStreamCompleter(
            Future.value(ImageInfo(image: artwork.clone())),
          ),
        );
      }
      artwork.dispose();
    }
  });
}
