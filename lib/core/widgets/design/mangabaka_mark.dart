import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/utils/widget_utils.dart';

/// The service's published icon, served by MangaBaka.
class MangaBakaMark extends StatelessWidget {
  const MangaBakaMark({super.key, required this.size, this.fallback});

  final double size;
  final Widget? fallback;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(size / 5),
      child: WidgetUtils.networkImage(
        url: 'https://mangabaka.org/images/logo.png',
        width: size,
        height: size,
        memCacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
        placeholder: fallback ?? SizedBox.square(dimension: size),
        errorWidget: fallback ?? SizedBox.square(dimension: size),
      ),
    ),
  );
}
