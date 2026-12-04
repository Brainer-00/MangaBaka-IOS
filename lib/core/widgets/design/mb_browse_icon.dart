import 'package:flutter/material.dart';

/// Neuicons Browse, from assets/icons/browse.svg (MIT).
class MbBrowseIcon extends StatelessWidget {
  const MbBrowseIcon({super.key, required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    key: const ValueKey('neuicons-browse'),
    size: Size.square(size),
    painter: _BrowsePainter(color),
  );
}

class _BrowsePainter extends CustomPainter {
  const _BrowsePainter(this.color);

  final Color color;

  // Original SVG commands in absolute viewBox coordinates.
  static final _outline = Path()
    ..moveTo(15.716, 4.354)
    ..arcToPoint(
      const Offset(13.016, 17.492),
      radius: const Radius.circular(8.031),
      largeArc: true,
      clockwise: false,
    )
    ..lineTo(16.596, 21.073)
    ..arcToPoint(
      const Offset(21.073, 16.6),
      radius: const Radius.circular(3.164),
      clockwise: false,
    )
    ..lineTo(17.493, 13.02)
    ..arcToPoint(
      const Offset(15.716, 4.354),
      radius: const Radius.circular(8.046),
      clockwise: false,
    )
    ..close()
    ..moveTo(10.034, 16.069)
    ..arcToPoint(
      const Offset(14.3, 14.3),
      radius: const Radius.circular(6.033),
      largeArc: true,
    )
    ..arcToPoint(const Offset(10.034, 16.069), radius: const Radius.circular(6))
    ..close()
    ..moveTo(19.659, 18.012)
    ..arcToPoint(
      const Offset(18.012, 19.659),
      radius: const Radius.circular(1.165),
    )
    ..lineTo(14.826, 16.473)
    ..arcToPoint(
      const Offset(15.716, 15.716),
      radius: const Radius.circular(8.214),
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(16.473, 14.826),
      radius: const Radius.circular(8.214),
      clockwise: false,
    )
    ..close()
    ..moveTo(11.035, 14)
    ..arcToPoint(const Offset(10.035, 15), radius: const Radius.circular(1))
    ..arcToPoint(
      const Offset(5.069, 10.035),
      radius: const Radius.circular(4.972),
    )
    ..arcToPoint(
      const Offset(6.069, 9.018),
      radius: const Radius.circular(1.014),
    )
    ..arcToPoint(const Offset(7.069, 10), radius: const Radius.circular(0.984))
    ..lineTo(7.069, 10.035)
    ..arcToPoint(
      const Offset(10.035, 13),
      radius: const Radius.circular(2.968),
      clockwise: false,
    )
    ..arcToPoint(const Offset(11.035, 14), radius: const Radius.circular(1))
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(_outline, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BrowsePainter oldDelegate) => oldDelegate.color != color;
}
