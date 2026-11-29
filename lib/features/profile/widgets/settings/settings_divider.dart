import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/theme/theme_context.dart';

class SettingsDivider extends StatelessWidget {
  const SettingsDivider({super.key, this.indent = 48, this.endIndent});

  final double indent;
  final double? endIndent;

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 1,
      color: context.colors.border,
      indent: indent,
      endIndent: endIndent,
    );
  }
}
