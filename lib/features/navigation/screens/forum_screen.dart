import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/widgets/design/mb_screen_header.dart';

class ForumScreen extends StatelessWidget {
  const ForumScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: mbScreenAppBar(
      title: LocalizationService().translate('forum'),
      isRoot: true,
    ),
    body: const SizedBox.shrink(),
  );
}
