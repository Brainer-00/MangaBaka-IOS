part of 'surprise_me.dart';

typedef _Point3 = ({double x, double y, double z});
typedef _Facet = ({List<_Point3> vertices, _Point3 center, _Point3 normal});

class _RoundedDice extends CustomPainter {
  _RoundedDice(this.animation, this.face, this.ink) : super(repaint: animation);

  final Animation<double> animation;
  final Color face;
  final Color ink;

  static const _half = 17.0;
  static const _radius = 5.0;
  static const _core = _half - _radius;
  static const _steps = [
    -17.0,
    -15.8,
    -14.5,
    -13.2,
    -12.0,
    12.0,
    13.2,
    14.5,
    15.8,
    17.0,
  ];
  static const _faces = [
    (0, 1.0, 3),
    (0, -1.0, 4),
    (1, 1.0, 2),
    (1, -1.0, 5),
    (2, 1.0, 1),
    (2, -1.0, 6),
  ];
  static final _facets = [
    for (final (axis, sign, _) in _faces)
      for (var i = 0; i < _steps.length - 1; i++)
        for (var j = 0; j < _steps.length - 1; j++)
          _facet(
            axis,
            sign,
            _steps[i],
            _steps[i + 1],
            _steps[j],
            _steps[j + 1],
          ),
  ];
  static final _pips = [
    for (final (axis, sign, value) in _faces)
      for (final (u, v) in _pipPositions(value))
        (
          center: _onFace(axis, sign * (_half + .2), u, v),
          normal: _onFace(axis, sign, 0, 0),
          vertices: [
            for (var step = 0; step < 16; step++)
              _onFace(
                axis,
                sign * (_half + .2),
                u + 2.35 * math.cos(step * math.pi / 8),
                v + 2.35 * math.sin(step * math.pi / 8),
              ),
          ],
        ),
  ];
  static final _mesh = <_Facet>[..._facets, ..._pips];

  static _Point3 _onFace(int axis, double depth, double u, double v) =>
      switch (axis) {
        0 => (x: depth, y: u, z: v),
        1 => (x: u, y: depth, z: v),
        _ => (x: u, y: v, z: depth),
      };

  // A rounded box is the inner cube expanded along each outward normal.
  static (_Point3 point, _Point3 normal) _rounded(_Point3 point) {
    final x = point.x.clamp(-_core, _core);
    final y = point.y.clamp(-_core, _core);
    final z = point.z.clamp(-_core, _core);
    final dx = point.x - x;
    final dy = point.y - y;
    final dz = point.z - z;
    final length = math.sqrt(dx * dx + dy * dy + dz * dz);
    final normal = (x: dx / length, y: dy / length, z: dz / length);
    return (
      (
        x: x + _radius * normal.x,
        y: y + _radius * normal.y,
        z: z + _radius * normal.z,
      ),
      normal,
    );
  }

  static _Facet _facet(
    int axis,
    double sign,
    double left,
    double right,
    double top,
    double bottom,
  ) {
    final depth = _half * sign;
    final (center, normal) = _rounded(
      _onFace(axis, depth, (left + right) / 2, (top + bottom) / 2),
    );
    return (
      vertices: [
        for (final (u, v) in [
          (left, top),
          (right, top),
          (right, bottom),
          (left, bottom),
        ])
          _rounded(_onFace(axis, depth, u, v)).$1,
      ],
      center: center,
      normal: normal,
    );
  }

  static List<(double, double)> _pipPositions(int value) => [
    if (value.isOdd) (0.0, 0.0),
    if (value >= 2) ...[(-7.0, -7.0), (7.0, 7.0)],
    if (value >= 4) ...[(7.0, -7.0), (-7.0, 7.0)],
    if (value == 6) ...[(-7.0, 0.0), (7.0, 0.0)],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final time = animation.value;
    final spin = AppMotion.enter.transform(time) * 2 * math.pi;
    final lift =
        math.sin(math.pi * time) * 9 +
        math.sin(math.pi * ((time - .8) / .2).clamp(0, 1)) * 1.5;
    final xAngle = spin + .46;
    final yAngle = -spin - .56;
    final zAngle = spin + .16;
    final cx = math.cos(xAngle), sx = math.sin(xAngle);
    final cy = math.cos(yAngle), sy = math.sin(yAngle);
    final cz = math.cos(zAngle), sz = math.sin(zAngle);
    _Point3 rotate(_Point3 point) {
      final y = point.y * cx - point.z * sx;
      final z = point.y * sx + point.z * cx;
      final x = point.x * cy + z * sy;
      return (x: x * cz - y * sz, y: x * sz + y * cz, z: z * cy - point.x * sy);
    }

    const distance = 134.0;
    final center = Offset(size.width / 2, size.height / 2 - lift + 1);
    Offset project(_Point3 point) {
      final p = rotate(point);
      final scale = distance / (distance - p.z);
      return center + Offset(p.x * scale, p.y * scale);
    }

    final shadow = Paint()
      ..color = Colors.black.withValues(alpha: .23 - lift * .009)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.4);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width / 2 + 2, size.height - 3),
        width: 35 - lift * .75,
        height: 5,
      ),
      shadow,
    );
    final visible = <({double z, List<_Point3> points, Color color})>[];
    for (final facet in _mesh) {
      final p = rotate(facet.center);
      final n = rotate(facet.normal);
      if (n.z * (distance - p.z) - n.x * p.x - n.y * p.y <= 0) continue;
      final pip = facet.vertices.length == 16;
      final light = (-.44 * n.x - .6 * n.y + .66 * n.z).clamp(-1.0, 1.0);
      final shade = light * .25 - .06;
      final color = pip
          ? ink
          : Color.lerp(
              face,
              shade < 0 ? Colors.black : Colors.white,
              shade.abs(),
            )!;
      visible.add((z: p.z, points: facet.vertices, color: color));
    }
    visible.sort((a, b) => a.z.compareTo(b.z));
    final paint = Paint();
    for (final facet in visible) {
      final path = Path()
        ..addPolygon(facet.points.map(project).toList(growable: false), true);
      canvas.drawPath(
        path,
        paint
          ..isAntiAlias = facet.points.length == 16
          ..color = facet.color,
      );
    }
  }

  @override
  bool shouldRepaint(_RoundedDice oldDelegate) =>
      oldDelegate.animation != animation ||
      oldDelegate.face != face ||
      oldDelegate.ink != ink;
}
