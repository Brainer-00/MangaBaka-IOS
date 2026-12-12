import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/logging/logging_service.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_controller.dart';
import 'package:mangabaka_app/features/library/import/bulk_import_screen.dart';
import 'package:mangabaka_app/features/library/import/import_correction_memory.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_search_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/library_identity.dart';
import '../../support/review_capture.dart';

String _cover(int id) => 'https://example.org/import-fixture-$id.webp';

Series _series(
  int id,
  String title, {
  String state = 'active',
  String rating = 'safe',
}) => Series.fromJson({
  'id': id,
  'title': title,
  'romanized_title': '$title: Collected Edition',
  'state': state,
  'content_rating': rating,
  'type': 'manga',
  'year': 2019 + id,
  'authors': ['Fixture Author'],
  'cover': {'x250': _cover(id)},
});

final _wrong = _series(1, 'Paper Moon');
final _other = _series(2, 'Cedar Pavilion');
final _correct = _series(3, 'Paper Moons');

String _source(String title, {int id = 101}) => jsonEncode([
  {
    'title': title,
    'source': 'anilist',
    'source_id': id,
    'state': 'reading',
    'progress_chapter': 14.5,
    'progress_volume': 2,
    'rating': 89,
    'number_of_rereads': 1,
    'start_date': '2026-11-01',
    'finish_date': '2026-12-01',
    'note': 'Fixture note',
    'priority': 20,
    'is_private': true,
  },
]);

ImportBatchReport _report(List<ReviewedImportRow> rows) =>
    (created: rows.length, skipped: 0, failed: 0, uncertain: 0);

class _Search extends Fake implements SeriesSearchService {
  final queries = <String>[];

  @override
  Future<List<Series>> searchSeriesByName(
    String query, {
    String? sortBy,
    String? type,
    Map<String, dynamic>? extraParams,
  }) async {
    queries.add(query);
    return [_correct];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (!getIt.isRegistered<LoggingService>()) {
      getIt.registerSingleton(LoggingService());
    }
    await prepareWidgetLibraryIdentity();
    await LocalizationService().init();
    await loadReviewFonts();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  BulkImportController controller({
    ImportCorrectionMemory? memory,
    Future<List<Series>> Function(String)? match,
    Future<Series> Function(String)? resolve,
    bool Function()? current,
    Future<ImportBatchReport> Function(List<ReviewedImportRow>)? submit,
  }) {
    final result = BulkImportController(
      ratings: {'safe'},
      correctionMemory: memory,
      match: match ?? (_) async => [_wrong],
      resolveCandidate: resolve ?? (id) async => id == '3' ? _correct : _wrong,
      isCurrent: current,
      isInLibrary: (_) async => false,
      addBatch: (_, _) async => throw StateError('Expected reviewed insert'),
      submitRows: submit ?? (rows) async => _report(rows),
    );
    addTearDown(result.dispose);
    return result;
  }

  test(
    'replacement of a confident provider-ID match preserves every tracking field',
    () async {
      final c = controller(
        submit: (rows) async {
          final picked = rows.single;
          expect(picked.series.id, _correct.id);
          expect(picked.state, 'reading');
          final tracking = picked.row.tracking!;
          expect(
            [
              tracking.chapter,
              tracking.volume,
              tracking.rating,
              tracking.rereads,
              tracking.start,
              tracking.finish,
              tracking.note,
              tracking.priority,
              tracking.isPrivate,
            ],
            [
              14.5,
              2,
              89,
              1,
              '2026-11-01',
              '2026-12-01',
              'Fixture note',
              20,
              true,
            ],
          );
          return _report(rows);
        },
      );
      await c.start(_source('Imported title'), format: ImportFormat.json);
      final row = c.rows.single;
      expect(row.reference, (source: 'anilist', id: '101'));
      expect(row.match?.id, _wrong.id);
      expect(row.selected, isTrue);
      await c.replaceMatch(row, _correct);
      expect(row.matchOrigin, ImportMatchOrigin.corrected);
      expect(await c.addSelected(), 1);
    },
  );

  test(
    'ambiguity remains unresolved after one candidate is filtered; skip stays explicit',
    () async {
      final c = controller(
        match: (title) async => title == 'Ambiguous'
            ? [_wrong, _series(4, 'Restricted', rating: 'erotica')]
            : title == 'Skip'
            ? [_other]
            : [],
      );
      await c.start('Ambiguous\nSkip\nUnmatched', format: ImportFormat.plain);
      expect(c.rows.first.matchReviewed, isFalse);
      c.skip(c.rows[1]);
      expect(c.rows[1].status, ImportRowStatus.skipped);
      await c.replaceMatch(c.rows.last, _correct);
      expect(c.selection, [('3', 'plan_to_read')]);
      expect(await c.addSelected(), 1);
      expect(c.report, (
        created: 1,
        existing: 0,
        skipped: 1,
        unresolved: 1,
        failed: 0,
        uncertain: 0,
      ));
    },
  );

  test(
    'duplicate replacement never selects two rows for the same target',
    () async {
      final c = controller(match: (_) async => []);
      await c.start('First\nSecond', format: ImportFormat.plain);
      await c.replaceMatch(c.rows.first, _correct);
      await c.replaceMatch(c.rows.last, _correct);
      expect(c.rows.last.status, ImportRowStatus.duplicate);
      expect(c.selection, [('3', 'plan_to_read')]);
      expect(await c.addSelected(), 1);
    },
  );

  test(
    'remembered matches are account-bound and validated every time',
    () async {
      final memory = ImportCorrectionMemory('account-a');
      final first = controller(memory: memory);
      final input = _source('Imported title');
      await first.start(input, format: ImportFormat.json);
      await first.replaceMatch(first.rows.single, _correct, remember: true);
      expect(first.rows.single.hasSavedCorrection, isTrue);

      final otherAccount = controller(
        memory: ImportCorrectionMemory('account-b'),
      );
      await otherAccount.start(input, format: ImportFormat.json);
      expect(otherAccount.rows.single.match?.id, _wrong.id);
      final returning = controller(memory: memory);
      await returning.start(input, format: ImportFormat.json);
      expect(returning.rows.single.matchOrigin, ImportMatchOrigin.remembered);
      expect(returning.rows.single.match?.id, _correct.id);

      for (final invalid in [
        _series(3, 'Merged', state: 'merged'),
        _series(3, 'Deleted', state: 'deleted'),
        _series(3, 'Restricted', rating: 'erotica'),
        _series(7, 'Different ID'),
      ]) {
        final invalidated = controller(
          memory: memory,
          resolve: (_) async => invalid,
        );
        await invalidated.start(input, format: ImportFormat.json);
        expect(invalidated.rows.single.matchReviewed, isFalse);
        expect(invalidated.selection, isEmpty);
      }

      final renamed = controller(memory: memory);
      await renamed.start(
        _source('Changed source title'),
        format: ImportFormat.json,
      );
      expect(renamed.rows.single.hasSavedCorrection, isTrue);
      expect(renamed.selection, isEmpty);
      expect(await renamed.forgetCorrection(renamed.rows.single), isTrue);
      expect(await memory.load(), isEmpty);
    },
  );

  test(
    'account switch and eligibility change fence an in-flight replacement',
    () async {
      for (final switchAccount in [true, false]) {
        var current = true;
        final held = Completer<Series>();
        final memory = ImportCorrectionMemory('account-a');
        final c = controller(
          memory: memory,
          current: () => current,
          resolve: (_) => held.future,
        );
        await c.start(_source('Imported title'), format: ImportFormat.json);
        final job = c.replaceMatch(c.rows.single, _correct, remember: true);
        if (switchAccount) {
          current = false;
        } else {
          c.updateRatings({'suggestive'});
        }
        held.complete(_correct);
        await job;
        expect(c.selection, isEmpty);
        expect(await memory.load(), isEmpty);
        expect(await c.addSelected(), 0);
      }
    },
  );

  testWidgets('review opens both pickers and renders local memory controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final search = _Search();
    getIt.registerSingleton<ProfileAuthService>(SignedInWidgetAuth());
    getIt.registerSingleton<SeriesSearchService>(search);
    addTearDown(() async {
      await getIt.unregister<SeriesSearchService>();
      await getIt.unregister<ProfileAuthService>();
    });
    final memory = ImportCorrectionMemory('fixture-account');
    final c = controller(
      memory: memory,
      match: (title) async =>
          title == 'Two editions' ? [_wrong, _other] : [_other],
    );
    final source = jsonDecode(_source('Two editions')) as List;
    source.addAll(jsonDecode(_source('Confident ID', id: 102)) as List);
    await c.start(jsonEncode(source), format: ImportFormat.json);
    await fixturePortraitArtwork(
      tester,
      [for (var i = 1; i <= 3; i++) _cover(i)],
      [120],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(showTooltips: true, palette: EirenYuPalette.dark),
        builder: (_, child) =>
            RepaintBoundary(key: reviewCaptureKey, child: child),
        home: Scaffold(
          appBar: AppBar(title: const Text('Review matches')),
          body: ListenableBuilder(
            listenable: c,
            builder: (_, _) =>
                ImportReviewView(controller: c, onConfirm: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await captureReviewWidget(tester, 'stage9-import-review');
    final pickers = find.byTooltip('Choose a different match');
    await tester.tap(pickers.first);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Paper Moon'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Paper Moon'),
        matching: find.byIcon(Icons.check),
      ),
      findsNothing,
    );
    await captureReviewWidget(tester, 'stage9-import-ambiguous-picker');
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(pickers.last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Paper Moons');
    await tester.pump(const Duration(milliseconds: 401));
    await tester.pumpAndSettle();
    expect(search.queries, ['Paper Moons']);
    final searchResult = find.widgetWithText(ListTile, 'Paper Moons');
    expect(searchResult, findsOneWidget);
    await captureReviewWidget(tester, 'stage9-import-manual-picker');
    await tester.tap(find.text('Remember this match'));
    await tester.tap(searchResult);
    await tester.pumpAndSettle();
    expect(c.rows.last.match?.id, _correct.id);
    await tester.tap(pickers.last);
    await tester.pumpAndSettle();
    expect(find.text('Forget saved match'), findsOneWidget);
    await captureReviewWidget(tester, 'stage9-import-correction-memory');
    await tester.tap(find.text('Forget saved match'));
    await tester.pumpAndSettle();
    expect(c.rows.last.hasSavedCorrection, isFalse);
  });
}
