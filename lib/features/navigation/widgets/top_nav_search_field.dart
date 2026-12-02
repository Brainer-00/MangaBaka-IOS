import 'package:flutter/material.dart';
import 'package:mangabaka_app/features/browse/models/browse_type.dart';
import 'package:mangabaka_app/features/browse/screens/browse_screen.dart';
import 'package:mangabaka_app/features/browse/widgets/search/mb_search_bar.dart';
import 'package:mangabaka_app/features/navigation/models/nav_destinations.dart';

/// The Browse field hosted in the wide top nav bar.
class TopNavSearchField {
  TopNavSearchField._();

  /// Builds the field for [tabIndex], or null when that tab has no search or
  /// its screen is not mounted yet.
  ///
  /// A null is expected on the first frame after a tab switch — the target
  /// screen has not built — and the nav bar simply leaves the slot empty until
  /// the screen calls `MainScreenState.updateTopNavBar`.
  static Widget? build(int tabIndex) {
    switch (tabIndex) {
      case NavTabs.browse:
        return _browse();
      default:
        return null;
    }
  }

  static Widget? _browse() {
    final state = BrowseScreen.browseScreenKey.currentState;
    if (state == null) return null;
    final controller = state.controller;
    return MBSearchBar(
      focusNode: state.searchFocusNode,
      controller: controller.searchController,
      initialFilters: controller.currentFilters,
      suggestionsAllowed: controller.currentType == BrowseType.series,
      onScanTap: state.handleBarcodeScan,
      onResultSelected: state.handleResultSelected,
      onChanged: controller.updateSearchQuery,
      onSubmitted: (_) => controller.searchSeries(),
      onFilterApplied: controller.updateFilters,
    );
  }
}
