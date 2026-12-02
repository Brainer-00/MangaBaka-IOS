import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/motion/app_motion.dart';

class EditorSearchClear extends StatelessWidget {
  const EditorSearchClear({
    super.key,
    required this.controller,
    required this.onCleared,
    required this.focus,
    this.enabled = true,
    this.foregroundColor,
  });

  final TextEditingController controller;
  final VoidCallback onCleared;
  final FocusNode focus;
  final bool enabled;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
    child: ValueListenableBuilder(
      valueListenable: controller,
      builder: (context, value, _) => AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : AppMotion.fast,
        child: value.text.isEmpty
            ? const SizedBox(width: 48)
            : IconButton(
                color: foregroundColor,
                tooltip: LocalizationService().translate(
                  'floating_search_clear',
                ),
                onPressed: !enabled
                    ? null
                    : () {
                        controller.clear();
                        focus.unfocus();
                        onCleared();
                      },
                icon: const Icon(Icons.close_rounded),
              ),
      ),
    ),
  );
}
