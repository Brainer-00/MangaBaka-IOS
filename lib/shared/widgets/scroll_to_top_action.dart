import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

class ScrollToTopAction extends StatelessWidget {
  const ScrollToTopAction({super.key, required this.onPressed});

  static const targetSize = 48.0;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: targetSize,
      child: IconButton(
        tooltip: LocalizationService().translate('scroll_to_top'),
        style: IconButton.styleFrom(
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          padding: EdgeInsets.zero,
          minimumSize: const Size.square(targetSize),
        ),
        onPressed: onPressed,
        icon: Icon(
          Icons.arrow_upward_rounded,
          size: 28,
          color: context.colors.text,
        ),
      ),
    );
  }
}
