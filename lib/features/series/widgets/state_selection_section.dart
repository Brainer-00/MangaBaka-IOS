import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/features/library/widgets/library_status_dropdown.dart';

class StateSelectionSection extends StatelessWidget {
  final String? currentState;
  final Function(String) onStateChanged;

  const StateSelectionSection({
    super.key,
    required this.currentState,
    required this.onStateChanged,
  });

  @override
  Widget build(BuildContext context) {
    final activeState = currentState;
    if (activeState == null) {
      return const SizedBox.shrink();
    }

    return ListenableBuilder(
      listenable: LocalizationService(),
      builder: (context, _) =>
          LibraryStatusDropdown(value: activeState, onChanged: onStateChanged),
    );
  }
}
