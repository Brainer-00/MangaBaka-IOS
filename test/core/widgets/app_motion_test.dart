import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';

Widget _host(Widget child, {required bool reduced}) => MaterialApp(
  builder: (context, home) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
    child: home!,
  ),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets(
    'entrance animates normally and settles immediately when motion is reduced',
    (tester) async {
      const entrance = MbEntrance(child: Text('Ready'));
      final opacity = find.descendant(
        of: find.byType(MbEntrance),
        matching: find.byType(Opacity),
      );
      double current() => tester.widget<Opacity>(opacity).opacity;
      await tester.pumpWidget(_host(entrance, reduced: false));
      expect(current(), 0);
      await tester.pump(const Duration(milliseconds: 80));
      expect(current(), allOf(greaterThan(0), lessThan(1)));
      await tester.pumpWidget(_host(entrance, reduced: true));
      expect(current(), 1);
      await tester.pumpWidget(_host(entrance, reduced: false));
      await tester.pump();
      expect(current(), 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_host(entrance, reduced: true));
      expect(current(), 1);
      await tester.pump(const Duration(milliseconds: 60));
      expect(current(), 1);
    },
  );

  testWidgets('press switches from scaling to immediate opacity feedback', (
    tester,
  ) async {
    var taps = 0;
    final surface = MbTappable(
      onTap: () => taps++,
      child: const SizedBox.square(dimension: 60),
    );
    final scale = find.descendant(
      of: find.byType(MbTappable),
      matching: find.byType(ScaleTransition),
    );
    final opacity = find.descendant(
      of: find.byType(MbTappable),
      matching: find.byType(Opacity),
    );
    double currentScale() => tester.widget<ScaleTransition>(scale).scale.value;
    double currentOpacity() => tester.widget<Opacity>(opacity).opacity;
    await tester.pumpWidget(_host(surface, reduced: false));
    final held = await tester.startGesture(
      tester.getCenter(find.byType(MbTappable)),
    );
    await tester.pump(const Duration(milliseconds: 110));
    await tester.pump(const Duration(milliseconds: 70));
    expect(currentScale(), lessThan(1));
    expect(currentOpacity(), 1);
    await tester.pumpWidget(_host(surface, reduced: true));
    await tester.pump();
    expect(currentScale(), 1);
    expect(currentOpacity(), lessThan(1));
    await held.up();
    await tester.pump();
    expect(currentScale(), 1);
    expect(currentOpacity(), 1);
    expect(taps, 1);
    final cancelled = await tester.startGesture(
      tester.getCenter(find.byType(MbTappable)),
    );
    await tester.pump(const Duration(milliseconds: 110));
    expect(currentScale(), 1);
    expect(currentOpacity(), lessThan(1));
    await cancelled.cancel();
    await tester.pump();
    expect(currentOpacity(), 1);
    expect(taps, 1);
  });
}
