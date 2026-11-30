import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/shared/widgets/seamless_pagination.dart';

void main() {
  testWidgets(
    'filtered pages continue within a budget and bottom drag resumes',
    (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final host = GlobalKey<_HostState>();
      await tester.pumpWidget(
        MaterialApp(
          home: _Host(key: host, scroll: scroll),
        ),
      );
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      expect(host.currentState!.requests, 1);
      await tester.drag(find.byType(ListView), const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(host.currentState!.requests, 1);
      for (var i = 0; i < 2; i++) {
        host.currentState!.finish();
        await tester.pump();
        await tester.pump();
      }
      expect(host.currentState!.requests, 3);
      host.currentState!.finish();
      await tester.pump();
      await tester.pump();
      expect(host.currentState!.requests, 3);
      await tester.drag(find.byType(ListView), const Offset(0, 70));
      await tester.pumpAndSettle();
      expect(host.currentState!.requests, 3);
      await tester.drag(find.byType(ListView), const Offset(0, -150));
      await tester.pump();
      expect(host.currentState!.requests, 4);
      host.currentState!.finish(addRow: true);
      await tester.pumpAndSettle();
      final beforeAppend = scroll.position.maxScrollExtent - 60;
      expect(scroll.offset, beforeAppend);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('Eligible result'), findsOneWidget);
      expect(host.currentState!.requests, 4);
    },
  );

  testWidgets(
    'short fill stops on a repeated continuation and resets by generation',
    (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final host = GlobalKey<_HostState>();
      await tester.pumpWidget(
        MaterialApp(
          home: _Host(key: host, scroll: scroll, short: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(host.currentState!.requests, 1);
      host.currentState!.finish(advance: false);
      await tester.pumpAndSettle();
      expect(host.currentState!.requests, 1);

      host.currentState!.restart();
      await tester.pumpAndSettle();
      expect(host.currentState!.requests, 2);
      host.currentState!.finish();
      await tester.pumpAndSettle();
      expect(host.currentState!.requests, 3);
      host.currentState!.finish();
      await tester.pumpAndSettle();
      expect(host.currentState!.requests, 3);
    },
  );
}

class _Host extends StatefulWidget {
  const _Host({super.key, required this.scroll, this.short = false});
  final bool short;
  final ScrollController scroll;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool ready = true;
  bool added = false;
  int nextPage = 2;
  int requests = 0;
  int generation = 0;
  void restart() => setState(() {
    generation++;
    nextPage = 2;
    ready = true;
  });

  void finish({bool addRow = false, bool advance = true}) => setState(() {
    ready = true;
    added = addRow;
    if (advance) nextPage++;
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SeamlessPagination(
      key: ValueKey(generation),
      controller: widget.scroll,
      ready: ready,
      nextPage: added ? null : nextPage,
      itemCount: (widget.short ? 1 : 30) + (added ? 1 : 0),
      onNext: () => setState(() {
        requests++;
        ready = false;
      }),
      child: ListView(
        controller: widget.scroll,
        children: [
          for (var i = 0; i < (widget.short ? 1 : 30); i++)
            SizedBox(height: 60, child: Text('Row $i')),
          if (added) const SizedBox(height: 60, child: Text('Eligible result')),
        ],
      ),
    ),
  );
}
