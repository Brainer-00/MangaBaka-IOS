import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_controller.dart';
import 'package:mangabaka_app/core/exceptions/app_exceptions.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

Series _series(String id, String title) =>
    Series.fromJson({'id': id, 'title': title, 'state': 'active'});

void main() {
  for (final size in [200, 500, 1050]) {
    test(
      'reviews $size rows without scheduling the entire source at once',
      () async {
        var requests = 0;
        var active = 0;
        var peak = 0;
        final membershipBatches = <int>[];
        final writes = <int>[];
        final c = BulkImportController(
          rejectOversized: true,
          match: (title) async {
            requests++;
            active++;
            peak = math.max(peak, active);
            await Future<void>.value();
            active--;
            return [_series(title.split(' ').last, title)];
          },
          isInLibrary: (_) async => false,
          checkMembership: (batch, _) async {
            membershipBatches.add(batch.length);
            return {};
          },
          addBatch: (_, _) async =>
              throw StateError('Expected reviewed writes'),
          submitRows: (batch) async {
            writes.add(batch.length);
            return (created: batch.length, skipped: 0, failed: 0, uncertain: 0);
          },
        );
        addTearDown(c.dispose);
        await c.start(
          '''${List.generate(size, (i) => 'Title ${i + 1}').join('\n')}
TITLE 1''',
        );
        expect(c.rows, hasLength(size));
        if (size > 200) {
          expect(requests, 50);
          expect(c.remainingToMatch, size - 50);
          expect(await c.addSelected(), 0);
          expect(writes, isEmpty);
        }
        while (c.remainingToMatch > 0) {
          await c.continueMatching();
        }
        expect(c.selectedCount, size);
        expect(requests, size);
        expect(peak, 4);
        expect(membershipBatches.reduce(math.max), size > 200 ? 50 : 200);
        expect(await c.addSelected(), size);
        expect(writes.reduce(math.max), 100);
        expect(c.report?.created, size);
      },
    );
  }

  test(
    'a throttled match leaves unread rows queued for explicit retry',
    () async {
      var requests = 0;
      var limited = true;
      final c = BulkImportController(
        match: (title) async {
          requests++;
          if (limited) {
            throw ApiException(message: 'Fixture rate limit', statusCode: 429);
          }
          return [];
        },
        isInLibrary: (_) async => false,
        addBatch: (_, _) async => 0,
      );
      addTearDown(c.dispose);
      await c.start(List.generate(12, (i) => 'Title $i').join('\n'));
      expect(requests, 4);
      expect(c.remainingToMatch, 12);
      expect(
        c.rows.every((row) => row.status == ImportRowStatus.pending),
        isTrue,
      );
      limited = false;
      await c.continueMatching();
      expect(requests, 16);
      expect(c.remainingToMatch, 0);
      expect(c.notFoundCount, 12);
    },
  );

  group('parseTitles', () {
    test('strips list markers, blanks and repeats', () {
      final titles = BulkImportController.parseTitles(
        '1. Frieren\r\n- One Piece\n\n* Berserk\n2) frieren\n  Monster  \n',
      );
      expect(titles, ['Frieren', 'One Piece', 'Berserk', 'Monster']);
    });

    test('caps the list length', () {
      final text = List.generate(500, (i) => 'Title $i').join('\n');
      expect(
        BulkImportController.parseTitles(text),
        hasLength(BulkImportController.maxTitles),
      );
    });
  });

  group('matching and adding', () {
    late List<List<String>> batches;

    BulkImportController build({
      Map<String, List<Series>> matches = const {},
      Set<String> inLibrary = const {},
      Set<String> failing = const {},
    }) {
      batches = [];
      return BulkImportController(
        match: (title) async {
          if (failing.contains(title)) throw Exception('boom');
          return matches[title] ?? const [];
        },
        isInLibrary: (id) async => inLibrary.contains(id),
        addBatch: (ids, state) async {
          batches.add([...ids, state]);
          return ids.length;
        },
      );
    }

    test(
      'classifies each line and preselects only what can be added',
      () async {
        final c = build(
          matches: {
            'Frieren': [_series('1', 'Frieren')],
            'Berserk': [_series('2', 'Berserk')],
          },
          inLibrary: {'2'},
          failing: {'Broken'},
        );
        await c.start('Frieren\nBerserk\nNope\nBroken');

        final byQuery = {for (final r in c.rows) r.query: r};
        expect(byQuery['Frieren']!.status, ImportRowStatus.matched);
        expect(byQuery['Frieren']!.selected, isTrue);
        expect(byQuery['Berserk']!.status, ImportRowStatus.inLibrary);
        expect(byQuery['Berserk']!.selected, isFalse);
        expect(byQuery['Nope']!.status, ImportRowStatus.notFound);
        expect(byQuery['Broken']!.status, ImportRowStatus.failed);
        expect(c.selectedCount, 1);
        expect(c.isMatching, isFalse);
      },
    );

    test('adds only the selected rows, in the chosen state', () async {
      final c = build(
        matches: {
          'A': [_series('1', 'A')],
          'B': [_series('2', 'B')],
        },
      );
      await c.start('A\nB');
      c.setTargetState('reading');
      c.toggle(c.rows[1]);

      final created = await c.addSelected();

      expect(created, 1);
      expect(batches, [
        ['1', 'reading'],
      ]);
    });

    test('a row whose source named a state is added in that state', () async {
      final c = build(
        matches: {
          'A': [_series('1', 'A')],
          'B': [_series('2', 'B')],
          'C': [_series('3', 'C')],
        },
      );
      await c.start('title,status\nA,Completed\nB,\nC,Dropped');
      c.setTargetState('reading');

      final created = await c.addSelected();

      expect(created, 3);
      // B named no state, so it takes the one chosen for the import.
      expect(batches, [
        ['1', 'completed'],
        ['2', 'reading'],
        ['3', 'dropped'],
      ]);
    });

    test(
      'ignoring the file statuses puts every row in the chosen state',
      () async {
        final c = build(
          matches: {
            'A': [_series('1', 'A')],
            'B': [_series('2', 'B')],
          },
        );
        await c.start('title,status\nA,Completed\nB,Dropped', useStates: false);
        c.setTargetState('paused');

        await c.addSelected();

        expect(batches, [
          ['1', '2', 'paused'],
        ]);
      },
    );

    test('reset returns to the input step', () async {
      final c = build(
        matches: {
          'A': [_series('1', 'A')],
        },
      );
      await c.start('A');
      expect(c.hasRows, isTrue);

      c.reset();

      expect(c.hasRows, isFalse);
      expect(c.isMatching, isFalse);
    });

    test('choosing another candidate re-checks the library', () async {
      final c = build(
        matches: {
          'A': [_series('1', 'A'), _series('9', 'A2')],
        },
        inLibrary: {'9'},
      );
      await c.start('A');

      await c.choose(c.rows.single, 1);

      expect(c.rows.single.match!.id, '9');
      expect(c.rows.single.status, ImportRowStatus.inLibrary);
      expect(c.rows.single.selected, isFalse);
    });

    test(
      'uses one bounded membership lookup for many matched candidates',
      () async {
        var membershipCalls = 0;
        final candidates = {
          for (var i = 0; i < 200; i++) 'Title $i': [_series('$i', 'Title $i')],
        };
        final controller = BulkImportController(
          match: (title) async => candidates[title] ?? const [],
          isInLibrary: (_) async =>
              fail('single membership lookup should not run'),
          existingSeriesIds: (ids) async {
            membershipCalls++;
            expect(ids, hasLength(200));
            return {'1', '99'};
          },
          addBatch: (_, _) async => 0,
        );

        await controller.start(
          List.generate(200, (index) => 'Title $index').join('\n'),
        );

        expect(membershipCalls, 1);
        expect(
          controller.rows.where(
            (row) => row.status == ImportRowStatus.inLibrary,
          ),
          hasLength(2),
        );
        expect(
          controller.rows.where((row) => row.status == ImportRowStatus.matched),
          hasLength(198),
        );
      },
    );

    test('empty matches do not perform a membership lookup', () async {
      var membershipCalls = 0;
      final controller = BulkImportController(
        match: (_) async => const [],
        isInLibrary: (_) async =>
            fail('single membership lookup should not run'),
        existingSeriesIds: (_) async {
          membershipCalls++;
          return {};
        },
        addBatch: (_, _) async => 0,
      );

      await controller.start('Missing');

      expect(membershipCalls, 0);
      expect(controller.rows.single.status, ImportRowStatus.notFound);
    });
  });
}
