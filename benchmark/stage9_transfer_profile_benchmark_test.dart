import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/features/library/import/import_parser.dart';
import 'package:mangabaka_app/features/library/import/mal_export.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/profile/services/profile_metrics.dart';
import 'package:mangabaka_app/features/series/models/series.dart';

int _median(int repetitions, int Function() work, int expected) {
  var check = 0;
  for (var i = 0; i < 10; i++) {
    check += work();
  }
  expect(check, expected * 10);
  final samples = <int>[];
  for (var sample = 0; sample < 7; sample++) {
    final watch = Stopwatch()..start();
    var workCount = 0;
    for (var i = 0; i < repetitions; i++) {
      workCount += work();
    }
    watch.stop();
    samples.add(watch.elapsedMicroseconds);
    expect(workCount, expected * repetitions);
  }
  samples.sort();
  return samples[3];
}

void main() {
  test('file validation and review share the parsed rows', () {
    final source = jsonEncode([
      for (var i = 0; i < ImportParser.maxTitles; i++)
        {'title': 'Fixture $i', 'status': 'reading', 'note': 'A' * 2048},
    ]);
    List<ImportEntry> parse() => ImportParser.parse(
      source,
      format: ImportFormat.json,
      rejectOversized: true,
    );
    final doublePass = _median(25, () {
      final parsed = parse();
      final reviewed = parse();
      return parsed.length + reviewed.length;
    }, 400);
    final singlePass = _median(25, () {
      final parsed = parse();
      return parsed.length + parsed.length;
    }, 400);
    // Windows Flutter test runner. This compares parser CPU only, with the
    // R1 two-pass and R2 one-pass call patterns on exactly the same bytes.
    // ignore: avoid_print
    print(
      'TRANSFER_PARSE bytes=${source.length} rows=200 repetitions=25 '
      'two_pass_us=$doublePass single_pass_us=$singlePass',
    );
  });

  test('metrics use varied dates and large export preserves all public rows', () {
    final today = DateTime.utc(2026, 12, 11);
    String day(int offset) => today
        .subtract(Duration(days: offset))
        .toIso8601String()
        .substring(0, 10);
    final entries = List.generate(
      5000,
      (i) => LibraryEntry(
        id: '$i',
        series: Series.fromJson({
          'id': i + 1,
          'title': 'Fixture $i',
          'state': 'active',
        }),
        state: i.isEven ? 'completed' : 'reading',
        isPrivate: i % 10 == 0,
        rating: i % 2 == 0 ? 80 : 0,
        progressChapter: 12,
        startDate: day(i + 20),
        finishDate: i.isEven ? day(i + 15) : null,
        createdAt: day(i + 25),
      ),
    )..shuffle(Random(12));
    final metrics = ProfileMetrics(entries, today: today);
    expect(metrics.completionRate, 50);
    expect(metrics.finishedRate, 50);
    expect(metrics.libraryAge, 5024);
    expect(metrics.chaptersPerDay, 2);
    expect(metrics.meanScore, 80);
    final metricsUs = _median(
      30,
      () => ProfileMetrics(entries, today: today).datedCompletions,
      2500,
    );
    final export = encodePortableLibrary(entries, includePrivate: false);
    expect(export.excluded, 500);
    final exportUs = _median(
      5,
      () => encodePortableLibrary(entries, includePrivate: false).exported,
      4500,
    );
    // ignore: avoid_print
    print(
      'VARIED_DATE_METRICS rows=5000 distinct_starts=5000 repetitions=30 median_us=$metricsUs',
    );
    // ignore: avoid_print
    print(
      'PORTABLE_EXPORT rows=5000 exported=4500 bytes=${export.bytes.length} repetitions=5 median_us=$exportUs',
    );
  });
}
