import 'package:flutter/material.dart';
import 'package:mangabaka_app/features/browse/screens/browse_screen.dart';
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
    return BrowseScreen.browseScreenKey.currentState?.searchField();
  }
}
