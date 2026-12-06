import 'package:flutter/material.dart';
import 'package:mangabaka_app/desktop/shell/desktop_shell.dart';
import 'package:mangabaka_app/features/profile/screens/profile_screen.dart';

class DesktopProfileScreen extends StatefulWidget {
  static final stateKey = GlobalKey<DesktopProfileScreenState>();

  const DesktopProfileScreen({super.key});

  @override
  State<DesktopProfileScreen> createState() => DesktopProfileScreenState();
}

class DesktopProfileScreenState extends State<DesktopProfileScreen>
    implements DesktopRefreshable {
  final _profile = GlobalKey<ProfileScreenState>();

  @override
  Future<void> refresh() async {
    await _profile.currentState?.refresh();
  }

  @override
  Widget build(BuildContext context) => ProfileScreen(key: _profile);
}
