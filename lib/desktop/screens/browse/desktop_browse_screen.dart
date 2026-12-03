import 'package:flutter/material.dart';
import 'package:mangabaka_app/desktop/shell/desktop_shell.dart';
import 'package:mangabaka_app/features/browse/screens/browse_screen.dart';

class DesktopBrowseScreen extends StatefulWidget {
  static final stateKey = GlobalKey<DesktopBrowseScreenState>();

  const DesktopBrowseScreen({super.key});

  @override
  State<DesktopBrowseScreen> createState() => DesktopBrowseScreenState();
}

class DesktopBrowseScreenState extends State<DesktopBrowseScreen>
    implements DesktopRefreshable {
  final _browseKey = GlobalKey<BrowseScreenState>();

  BrowseScreenState? get browse => _browseKey.currentState;

  void focusSearch() => browse?.enterSearchMode();

  @override
  Future<void> refresh() async => browse?.refresh();

  @override
  Widget build(BuildContext context) => BrowseScreen(key: _browseKey);
}
