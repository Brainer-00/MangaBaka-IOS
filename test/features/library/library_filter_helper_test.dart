import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/core/constants/app_constants.dart';
import 'package:mangabaka_app/features/library/constants/library_screen_constants.dart';
import 'package:mangabaka_app/features/library/models/library_entry_edit.dart';
import 'package:mangabaka_app/features/library/helpers/library_filter_helper.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';

import '../../support/library_identity.dart';

void main() {
  setUpAll(prepareWidgetLibraryIdentity);
  group('LibraryFilterHelper', () {
    final mockSeries = Series(
      id: '1',
      title: 'One Piece',
      state: 'reading',
      nativeTitle: '',
      romanizedTitle: '',
      secondaryTitles: [],
      coverUrl: '',
      rawCoverUrl: '',
      authors: [],
      artists: [],
      description: '',
      year: '1997',
      status: 'ongoing',
      isLicensed: 'yes',
      hasAnime: 'yes',
      contentRating: 'safe',
      type: 'manga',
      rating: '95',
      finalVolume: '',
      totalChapters: '1000',
      links: [],
      publishers: [],
      genres: ['Action', 'Adventure'],
      tags: [],
      lastUpdated: '',
    );

    final mockEntry = LibraryEntry(
      id: '1',
      state: 'reading',
      rating: 10,
      series: mockSeries,
    );

    test(
      'orders genuine Library timestamps, with creation fallback and stable ties',
      () {
        LibraryEntry make(
          int id,
          String title, {
          String? created,
          String? updated,
        }) => LibraryEntry(
          id: '$id',
          state: 'reading',
          createdAt: created,
          updatedAt: updated,
          series: Series.fromJson({
            'id': id,
            'title': title,
            'content_rating': 'safe',
          }),
        );
        final entries = [
          make(19, 'Alpha', updated: '2026-08-01T00:71:00Z'),
          make(7, 'Echo', created: '2026-08-01T00:00:00Z', updated: 'invalid'),
          make(8, 'Delta', updated: '2026-04-01T02:00:00+02:00'),
          make(
            5,
            'Bravo',
            created: '2026-09-01',
            updated: '2026-04-01T00:00:00Z',
          ),
          make(12, 'Charlie', updated: '2026-02-30'),
        ];
        Iterable<String> order([String? sort]) => LibraryFilterHelper(
          allEntries: entries,
          query: '',
          contentPreferences: ['safe'],
          filters: SearchFilters(sortBy: sort),
        ).getByTab('reading').map((entry) => entry.series.id);
        expect(order(), ['7', '5', '8', '12', '19']);
        expect(order('created_at').take(2), ['5', '7']);
        expect(order('name_asc'), ['19', '5', '12', '8', '7']);
      },
    );

    test(
      'completion preserves fractional totals and rejects absent or invalid totals',
      () {
        expect(LibraryEntryDraft.completionChapter(' 11.5 '), 11.5);
        expect(LibraryEntryDraft.completionChapter('10000'), 10000);
        for (final value in [
          '',
          'NaN',
          'Infinity',
          '0',
          '-2',
          '10000.1',
          '0x10',
        ]) {
          expect(LibraryEntryDraft.completionChapter(value), isNull);
        }
      },
    );

    test('filters by query correctly', () {
      final helper = LibraryFilterHelper(
        allEntries: [mockEntry],
        query: 'Piece',
        contentPreferences: ['safe'],
      );

      final result = helper.getFilteredAndSorted();
      expect(result, hasLength(1));

      final helperNoMatch = LibraryFilterHelper(
        allEntries: [mockEntry],
        query: 'Naruto',
        contentPreferences: ['safe'],
      );
      expect(helperNoMatch.getFilteredAndSorted(), isEmpty);
    });

    test('filters by tab (state) correctly', () {
      final helper = LibraryFilterHelper(
        allEntries: [mockEntry],
        query: '',
        contentPreferences: ['safe'],
      );

      expect(helper.getByTab('reading'), hasLength(1));
      expect(helper.getByTab('completed'), isEmpty);
    });

    test('filters by content rating correctly', () {
      final helper = LibraryFilterHelper(
        allEntries: [mockEntry],
        query: '',
        contentPreferences: ['erotica'], // Only erotica
      );

      expect(helper.getFilteredAndSorted(), isEmpty);
    });

    test('filters by status correctly using SearchFilters', () {
      final helper = LibraryFilterHelper(
        allEntries: [mockEntry],
        query: '',
        contentPreferences: ['safe'],
        filters: SearchFilters(status: ['ongoing']),
      );

      expect(helper.getFilteredAndSorted(), hasLength(1));

      final helperNoMatch = LibraryFilterHelper(
        allEntries: [mockEntry],
        query: '',
        contentPreferences: ['safe'],
        filters: SearchFilters(status: ['completed']),
      );
      expect(helperNoMatch.getFilteredAndSorted(), isEmpty);
    });

    test('derives tab partitions and counts from one filtered result', () {
      final entries = [
        mockEntry,
        LibraryEntry(id: '2', state: 'completed', series: mockSeries),
        LibraryEntry(id: '3', state: 'unknown', series: mockSeries),
      ];
      final helper = LibraryFilterHelper(
        allEntries: entries,
        query: '',
        contentPreferences: ['safe'],
      );

      expect(helper.result.filtered, hasLength(3));
      expect(helper.getByTab('reading'), hasLength(2));
      expect(helper.getByTab('completed'), hasLength(1));
      expect(helper.getByTab('all'), same(helper.result.filtered));
      expect(helper.counts['all'], 3);
      expect(helper.counts['reading'], 2);
      expect(helper.counts['completed'], 1);
      expect(helper.counts, isNot(contains('unknown')));
      expect(helper.getByTab('reading'), same(helper.getByTab('reading')));
    });

    test('All combines the seven states with the same filters and sort', () {
      const states = [
        'reading',
        'paused',
        'completed',
        'plan_to_read',
        'dropped',
        'rereading',
        'considering',
      ];
      expect(LibraryScreenConstants.tabs.map((tab) => tab.key), [
        'all',
        ...states,
      ]);
      final entries = [
        for (var i = 0; i < states.length; i++)
          LibraryEntry(
            id: '$i',
            state: states[i],
            series: Series.fromJson({
              'id': '$i',
              'title': 'Match $i',
              'content_rating': 'safe',
              'type': 'manga',
              'status': 'ongoing',
              'genres': ['Action'],
              'tags': ['Adventure'],
              'rating': '85',
            }),
          ),
      ];
      final restricted = LibraryEntry(
        id: 'restricted',
        state: 'on_hold',
        series: Series.fromJson({
          'id': 'restricted',
          'title': 'Match restricted',
          'content_rating': 'erotica',
        }),
      );
      final helper = LibraryFilterHelper(
        allEntries: [...entries, restricted],
        query: 'Match',
        contentPreferences: ['safe'],
        filters: SearchFilters(
          type: ['manga'],
          status: ['ongoing'],
          genre: ['action'],
          tag: ['adventure'],
          ratingLower: 80,
          sortBy: 'name_desc',
        ),
      );
      expect(helper.getByTab('all'), entries.reversed);
      expect(helper.counts['all'], states.length);
      for (var i = 0; i < states.length; i++) {
        expect(helper.getByTab(states[i]), [entries[i]]);
        expect(helper.counts[states[i]], 1);
      }
    });

    test(
      'All is absent from tracking states and rejected by the edit payload',
      () {
        expect(AppConstants.libraryStates, isNot(contains('all')));
        expect(LibraryEntryDraft.states, isNot(contains('all')));
        expect(
          () => LibraryEntryDraft(
            lease: testLibraryLease,
            seriesId: '1',
            state: const EntryField.set('all'),
          ).toJson(),
          throwsArgumentError,
        );
      },
    );

    test('preserves every supported sort mode without changing membership', () {
      const sortModes = [
        'random',
        'name_asc',
        'name_desc',
        'popularity_desc',
        'rating_desc',
        'score_desc',
        'popularity_asc',
        'rating_asc',
        'score_asc',
        'last_updated',
        'created_at',
        'updated_at',
        'chapters_desc',
        'chapters_asc',
        'unread_desc',
        'unread_asc',
      ];
      for (final sortBy in sortModes) {
        final helper = LibraryFilterHelper(
          allEntries: [mockEntry],
          query: '',
          contentPreferences: ['safe'],
          filters: SearchFilters(sortBy: sortBy),
        );
        expect(helper.getFilteredAndSorted(), hasLength(1), reason: sortBy);
      }
    });
  });
}
