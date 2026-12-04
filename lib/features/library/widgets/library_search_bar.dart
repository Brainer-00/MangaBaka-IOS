import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/widgets/search/ghost_text_editing_controller.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/widgets/search/autocomplete_ranking.dart';
import 'package:mangabaka_app/features/browse/widgets/search/search_bar_shell.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/library/services/library_autocomplete_service.dart';
import 'package:mangabaka_app/features/series/models/autocomplete_series_result.dart';

/// The Library search field.
///
/// Shares all of its behaviour with the Browse field through
/// [SearchBarShell]; what differs is the source. Suggestions come from the
/// entries already in memory rather than the network, so they resolve
/// synchronously and there is nothing to debounce, rate-limit or fail.
class LibrarySearchBar extends StatefulWidget {
  final ValueChanged<String> onChanged;
  final SearchFilters? initialFilters;
  final ValueChanged<SearchFilters>? onFilterApplied;
  final FocusNode? focusNode;

  /// The library's current entries. Suggestions are matched against whatever
  /// this last delivered, so the field can only ever suggest something the
  /// user actually has.
  final Stream<List<LibraryEntry>>? entriesStream;

  final ValueChanged<AutocompleteSeriesResult>? onResultSelected;
  final VoidCallback? onBackTap;
  final bool showFilterButton;
  final String initialQuery;
  final GhostTextEditingController? controller;

  const LibrarySearchBar({
    super.key,
    required this.onChanged,
    this.initialFilters,
    this.onFilterApplied,
    this.focusNode,
    this.entriesStream,
    this.onResultSelected,
    this.onBackTap,
    this.showFilterButton = true,
    this.initialQuery = '',
    this.controller,
  });

  @override
  State<LibrarySearchBar> createState() => _LibrarySearchBarState();
}

class _LibrarySearchBarState extends State<LibrarySearchBar> {
  final LibraryAutocompleteService _autocomplete = LibraryAutocompleteService();
  late final _text =
      widget.controller ??
      (GhostTextEditingController()..text = widget.initialQuery);

  StreamSubscription<List<LibraryEntry>>? _entriesSubscription;
  LibraryAutocompleteIndex _autocompleteIndex =
      const LibraryAutocompleteIndex.empty();

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(LibrarySearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.entriesStream != oldWidget.entriesStream) _subscribe();
  }

  @override
  void dispose() {
    _entriesSubscription?.cancel();
    _text.clearGhost();
    if (widget.controller == null) _text.dispose();
    super.dispose();
  }

  /// Held as a subscription rather than a bare `listen`, so a rebuilt stream
  /// or a disposed field does not leave a listener writing into dead state.
  void _subscribe() {
    _entriesSubscription?.cancel();
    _autocompleteIndex = const LibraryAutocompleteIndex.empty();
    _entriesSubscription = widget.entriesStream?.listen((entries) {
      if (mounted) {
        _autocompleteIndex = _autocomplete.buildIndex(entries);
      }
    });
  }

  void _requestSuggestions(
    String query,
    ValueChanged<List<AutocompleteSeriesResult>> onResults,
  ) {
    if (query.trim().isEmpty) {
      onResults(const []);
      return;
    }
    final results = _autocomplete.searchIndexed(query, _autocompleteIndex);
    // The library matcher already scores prefixes, so re-ranking on them here
    // would fight its ordering; exact match and title length still apply.
    AutocompleteRanking.sort(results, query, preferPrefixMatches: false);
    onResults(results);
  }

  @override
  Widget build(BuildContext context) {
    return SearchBarShell(
      controller: _text,
      hintKey: 'library_search_placeholder',
      focusNode: widget.focusNode,
      onChanged: widget.onChanged,
      onResultSelected: widget.onResultSelected,
      onBackTap: widget.onBackTap,
      initialFilters: widget.initialFilters,
      onFilterApplied: widget.onFilterApplied,
      showLibrarySorts: true,
      showFilterButton: widget.showFilterButton,
      floatingAction: widget.controller != null,
      requestSuggestions: _requestSuggestions,
      suggestionsEnabled: () => SettingsManager().autoSuggestLibrary,
      rebuildOn: SettingsManager(),
    );
  }
}
