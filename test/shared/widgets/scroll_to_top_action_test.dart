import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/shared/widgets/scroll_to_top_action.dart';

void main() {
  testWidgets(
    'arrow follows the active tab, uses the 48-point threshold and clears bottom content',
    (tester) async {
      final controllers = [ScrollController(), ScrollController()];
      addTearDown(() {
        for (final controller in controllers) {
          controller.dispose();
        }
      });
      var tab = 0;
      var selecting = false;
      late StateSetter change;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: const SizedBox(height: 56),
            body: StatefulBuilder(
              builder: (context, setState) {
                change = setState;
                return ScrollToTopViewport(
                  controller: controllers[tab],
                  enabled: !selecting,
                  child: IndexedStack(
                    key: ValueKey(tab),
                    index: tab,
                    sizing: StackFit.expand,
                    children: [
                      for (final (index, controller) in controllers.indexed)
                        ListView.builder(
                          key: PageStorageKey('results-$index'),
                          controller: controller,
                          itemCount: 30,
                          itemExtent: 56,
                          padding: const EdgeInsets.only(
                            bottom: ScrollToTopViewport.clearance,
                          ),
                          itemBuilder: (context, row) =>
                              Text('Tab $index row $row'),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      final arrow = find.byType(ScrollToTopAction);
      controllers[0].jumpTo(48);
      await tester.pumpAndSettle();
      expect(arrow, findsNothing);
      controllers[0].jumpTo(49);
      await tester.pumpAndSettle();
      expect(tester.getSize(arrow), const Size(48, 48));
      expect(tester.getCenter(arrow).dx, 400);
      expect(tester.getBottomLeft(arrow).dy, lessThan(600 - 56));
      expect(
        tester.widget<Icon>(find.byIcon(Icons.arrow_upward_rounded)).size,
        28,
      );

      change(() => tab = 1);
      await tester.pumpAndSettle();
      expect(arrow, findsNothing);
      controllers[1].jumpTo(100);
      await tester.pumpAndSettle();
      change(() => selecting = true);
      await tester.pumpAndSettle();
      expect(arrow, findsNothing);
      change(() => selecting = false);
      await tester.pumpAndSettle();
      expect(arrow, findsOneWidget);
      await tester.tap(arrow);
      await tester.pumpAndSettle();
      expect(controllers[1].offset, 0);
      expect(controllers[0].offset, 49);
      change(() => tab = 0);
      await tester.pumpAndSettle();
      expect(arrow, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'arrow detects a vertical list without an injected controller and uses reduced motion',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScrollToTopViewport(
              child: ListView.builder(
                itemExtent: 60,
                itemCount: 35,
                padding: const EdgeInsets.only(
                  bottom: ScrollToTopViewport.clearance,
                ),
                itemBuilder: (context, index) => Text('Result $index'),
              ),
            ),
          ),
        ),
      );
      final target = find.byType(ScrollToTopAction);
      final list = find.byType(Scrollable);
      final position = tester.state<ScrollableState>(list).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(target, findsOneWidget);
      expect(
        tester.getBottomLeft(find.text('Result 34')).dy,
        lessThan(tester.getTopLeft(target).dy),
      );
      await tester.tap(target);
      expect(position.pixels, position.minScrollExtent);
      await tester.pumpAndSettle();
      expect(target, findsNothing);
    },
  );
}
