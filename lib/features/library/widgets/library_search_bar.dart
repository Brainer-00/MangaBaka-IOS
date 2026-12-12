import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/widgets/search/ghost_text_editing_controller.dart';
import 'package:mangabaka_app/features/browse/models/search_filters.dart';
import 'package:mangabaka_app/features/browse/widgets/search/search_bar_shell.dart';

/// The Library search field.
///
class LibrarySearchBar extends StatefulWidget {
  final ValueChanged<String> onChanged;
  final SearchFilters? initialFilters;
  final ValueChanged<SearchFilters>? onFilterApplied;
  final FocusNode? focusNode;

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
    this.onBackTap,
    this.showFilterButton = true,
    this.initialQuery = '',
    this.controller,
  });

  @override
  State<LibrarySearchBar> createState() => _LibrarySearchBarState();
}

class _LibrarySearchBarState extends State<LibrarySearchBar> {
  late final _text =
      widget.controller ??
      (GhostTextEditingController()..text = widget.initialQuery);

  @override
  void dispose() {
    if (widget.controller == null) _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SearchBarShell(
      controller: _text,
      hintKey: 'library_search_placeholder',
      focusNode: widget.focusNode,
      onChanged: widget.onChanged,
      onBackTap: widget.onBackTap,
      initialFilters: widget.initialFilters,
      onFilterApplied: widget.onFilterApplied,
      showLibrarySorts: true,
      showFilterButton: widget.showFilterButton,
      floatingAction: widget.controller != null,
      requestSuggestions: (_, deliver) => deliver(const []),
      suggestionsEnabled: () => false,
    );
  }
}
