import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/features/profile/services/profile_metrics.dart';

void main() {
  test(
    'score axes share bounds and equal values share normalized coordinates',
    () {
      final axis = ScoreDomain.fit([72, 82, 88, 91]);
      expect(axis.ticks, [60, 70, 80, 90, 100]);
      expect(axis.fraction(60), 0);
      expect(axis.fraction(100), 1);
      expect(axis.fraction(80), .5);
    },
  );

  test('empty, equal and extreme values have a nonzero chart range', () {
    expect(ScoreDomain.fit([]).ticks, [0, 25, 50, 75, 100]);
    expect(ScoreDomain.fit([100, 100]).ticks, [80, 90, 100]);
    expect(ScoreDomain.fit([0, 0]).ticks, [0, 10, 20]);
    expect(ScoreDomain.fit([0, 100]).ticks, [0, 25, 50, 75, 100]);
  });
}
