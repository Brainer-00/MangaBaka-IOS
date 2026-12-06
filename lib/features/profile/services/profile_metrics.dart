import 'package:mangabaka_app/features/library/models/library_entry.dart';

typedef Journey = ({LibraryEntry entry, int days});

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
    final ordered = entries.toList()
      ..sort((a, b) {
        final series = a.series.id.compareTo(b.series.id);
        return series == 0 ? a.id.compareTo(b.id) : series;
      });
    for (final entry in ordered) {
      final chapter = progress(entry.progressChapter);
      final volume = progress(entry.progressVolume);
      chapters += chapter;
      volumes += volume;
      rereads += progress(entry.numberOfRereads);
      if (entry.state != 'plan_to_read' &&
          entry.state != 'considering' &&
          (entry.progressChapter == 0 || entry.progressVolume == 0) &&
          chapter == 0 &&
          volume == 0) {
        zeroProgress++;
      }
      if (entry.state == 'plan_to_read') planned++;
      if (entry.state == 'completed') completed++;
      final score = entry.rating;
      if (score != null && score.isFinite && score >= 0 && score <= 100) {
        scores++;
        scoreTotal += score;
        if (highest == null || score > highest!.rating!) highest = entry;
      }
      final rereadCount = progress(entry.numberOfRereads);
      if (rereadCount > (mostReread?.numberOfRereads ?? 0)) mostReread = entry;
      final start = day(entry.startDate);
      final finish = day(entry.finishDate);
      final hasStart = start != null && !start.isAfter(today);
      final hasDatedFinish =
          hasStart &&
          finish != null &&
          !finish.isBefore(start) &&
          !finish.isAfter(today);
      if (hasStart) started++;
      if (hasDatedFinish) finished++;
      final created = day(entry.createdAt);
      if (created != null &&
          !created.isAfter(today) &&
          (oldest == null || created.isBefore(oldest))) {
        oldest = created;
      }
      if (entry.state == 'completed' && hasDatedFinish) {
        final days = finish.difference(start).inDays;
        if (longest == null || days > longest!.days) {
          longest = (entry: entry, days: days);
        }
        if (fastest == null || days < fastest!.days) {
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
