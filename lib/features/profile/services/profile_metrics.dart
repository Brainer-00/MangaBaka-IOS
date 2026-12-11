import 'package:mangabaka_app/features/library/models/library_entry.dart';

typedef Journey = ({LibraryEntry entry, int days});

/// Shared score range keeps the equality line at 45 degrees in score space.
class ScoreDomain {
  const ScoreDomain._(this.minimum, this.maximum, this.step);

  factory ScoreDomain.fit(Iterable<double> values) {
    var lowest = 100.0;
    var highest = 0.0;
    for (final value in values) {
      if (value < lowest) lowest = value;
      if (value > highest) highest = value;
    }
    if (lowest > highest) return const ScoreDomain._(0, 100, 25);
    final step = highest - lowest > 55 ? 25 : 10;
    var min = (((lowest - 4) / step).floor() * step).clamp(0, 100);
    var max = (((highest + 4) / step).ceil() * step).clamp(0, 100);
    if (max - min < step * 2) {
      min = (min - step).clamp(0, 100);
      max = (max + step).clamp(0, 100);
    }
    return ScoreDomain._(min, max, step);
  }

  final int minimum, maximum, step;
  Iterable<int> get ticks sync* {
    for (var value = minimum; value <= maximum; value += step) {
      yield value;
    }
  }

  double fraction(double score) => (score - minimum) / (maximum - minimum);
}

/// Describes the current tracked snapshot, including permitted private entries.
/// Historical totals cannot be reconstructed from these current values.
class ProfileMetrics {
  ProfileMetrics(this.entries, {required DateTime today}) {
    var scores = 0;
    num scoreTotal = 0;
    var completed = 0;
    var started = 0;
    var finished = 0;
    var totalDays = 0;
    num rhythmChapters = 0;
    var rhythmDays = 0;
    DateTime? oldest;
    final daysByPrefix = <String, DateTime?>{};
    DateTime? snapshotDay(String? value) {
      if (value == null || value.length < 10) return null;
      final prefix = value.substring(0, 10);
      return daysByPrefix.putIfAbsent(prefix, () => day(prefix));
    }

    bool before(LibraryEntry left, LibraryEntry right) {
      final series = left.series.id.compareTo(right.series.id);
      return series == 0 ? left.id.compareTo(right.id) < 0 : series < 0;
    }

    for (final entry in entries) {
      final chapter = progress(entry.progressChapter);
      final volume = progress(entry.progressVolume);
      chapters += chapter;
      volumes += volume;
      rereads += progress(entry.numberOfRereads);
      if (entry.state != 'plan_to_read' &&
          entry.state != 'considering' &&
          (entry.progressChapter == 0 || entry.progressVolume == 0) &&
          (entry.progressChapter == null || entry.progressChapter == 0) &&
          (entry.progressVolume == null || entry.progressVolume == 0)) {
        zeroProgress++;
      }
      if (entry.state == 'plan_to_read') planned++;
      if (entry.state == 'completed') completed++;
      final score = entry.rating;
      if (isRated(score)) {
        final rated = score!;
        scores++;
        scoreTotal += rated;
        final current = highest;
        if (current == null ||
            rated > current.rating! ||
            rated == current.rating && before(entry, current)) {
          highest = entry;
        }
      }
      final rereadCount = progress(entry.numberOfRereads);
      final most = mostReread;
      final record = most?.numberOfRereads ?? 0;
      if (rereadCount > record ||
          (most != null && rereadCount == record && before(entry, most))) {
        mostReread = entry;
      }
      final start = snapshotDay(entry.startDate);
      final finish = snapshotDay(entry.finishDate);
      final hasStart = start != null && !start.isAfter(today);
      final hasDatedFinish =
          hasStart &&
          finish != null &&
          !finish.isBefore(start) &&
          !finish.isAfter(today);
      if (hasStart) started++;
      if (hasDatedFinish) finished++;
      final created = snapshotDay(entry.createdAt);
      if (created != null &&
          !created.isAfter(today) &&
          (oldest == null || created.isBefore(oldest))) {
        oldest = created;
      }
      if (entry.state == 'completed' && hasDatedFinish) {
        final days = finish.difference(start).inDays;
        final long = longest;
        if (long == null ||
            days > long.days ||
            days == long.days && before(entry, long.entry)) {
          longest = (entry: entry, days: days);
        }
        final fast = fastest;
        if (fast == null ||
            days < fast.days ||
            days == fast.days && before(entry, fast.entry)) {
          fastest = (entry: entry, days: days);
        }
        totalDays += days;
        if (entry.progressChapter case final progress?
            when progress.isFinite && progress >= 0) {
          rhythmChapters += progress;
          rhythmDays += days + 1;
        }
        datedCompletions++;
      }
    }
    meanScore = scores == 0 ? null : scoreTotal / scores;
    completionRate = entries.isEmpty ? null : 100 * completed / entries.length;
    finishedRate = started == 0 ? null : 100 * finished / started;
    libraryAge = oldest == null ? null : today.difference(oldest).inDays;
    averageDays = datedCompletions == 0 ? null : totalDays / datedCompletions;
    chaptersPerDay = rhythmDays == 0 ? null : rhythmChapters / rhythmDays;
  }

  final List<LibraryEntry> entries;
  num chapters = 0;
  num volumes = 0;
  num rereads = 0;
  int zeroProgress = 0;
  int planned = 0;
  int datedCompletions = 0;
  num? meanScore;
  num? completionRate;
  num? finishedRate;
  num? libraryAge;
  num? averageDays;
  num? chaptersPerDay;
  LibraryEntry? highest;
  LibraryEntry? mostReread;
  Journey? longest;
  Journey? fastest;

  static num progress(num? value) =>
      value != null && value.isFinite && value >= 0 ? value : 0;

  static bool isRated(num? score) =>
      score != null && score.isFinite && score > 0 && score <= 100;

  static DateTime? day(String? value) {
    if (value == null || value.length < 10) return null;
    final prefix = value.substring(0, 10);
    final date = DateTime.tryParse(prefix);
    if (date == null || prefix != date.toIso8601String().substring(0, 10)) {
      return null;
    }
    return DateTime.utc(date.year, date.month, date.day);
  }

  num? knownPercentage(String Function(LibraryEntry) value) {
    var yes = 0;
    var known = 0;
    for (final entry in entries) {
      switch (value(entry).trim().toLowerCase()) {
        case 'true' || 'yes':
          yes++;
          known++;
        case 'false' || 'no':
          known++;
      }
    }
    return known == 0 ? null : 100 * yes / known;
  }

  Map<String, int> count(Iterable<String> Function(LibraryEntry) categories) {
    final values = <String, int>{};
    for (final entry in entries) {
      for (final key in categories(
        entry,
      ).where((key) => key.isNotEmpty).toSet()) {
        values.update(key, (value) => value + 1, ifAbsent: () => 1);
      }
    }
    return values;
  }
}
