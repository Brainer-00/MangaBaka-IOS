import 'package:flutter/material.dart';
import 'package:eirenyu/core/constants/app_constants.dart';
import 'package:eirenyu/core/theme/theme_context.dart';

class SettingsGroup extends StatelessWidget {
  final List<Widget> children;

  const SettingsGroup({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(AppConstants.largeRadius),
      ),
      child: Column(children: children),
    );
  }
}
