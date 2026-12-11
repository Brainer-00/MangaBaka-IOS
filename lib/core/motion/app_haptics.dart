import 'package:flutter/services.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';

abstract final class AppHaptics {
  static Future<void> selection() async {
    if (SettingsManager().haptics) await HapticFeedback.selectionClick();
  }

  static Future<void> lightImpact() async {
    if (SettingsManager().haptics) await HapticFeedback.lightImpact();
  }
}
