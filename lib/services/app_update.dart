import 'package:flutter/foundation.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../data/news.dart';

/// New versions of the app on Google Play: noticed when the app opens, shown as a
/// pop-up and in ⋮ → Notifications, and installed from inside the app.
class AppUpdate {
  AppUpdate._();

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Asks Google Play whether a newer version is there (phones from Play only).
  static Future<void> check() async {
    if (!_android) return;
    try {
      final installed = int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;
      await NewsStore.instance.removeAppUpdatesUpTo(installed);
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability == UpdateAvailability.updateAvailable) {
        final code = info.availableVersionCode ?? installed + 1;
        if (code > installed) await NewsStore.instance.addAppUpdate(code);
      }
    } catch (_) {
      // Not installed from Google Play (e.g. while testing), or no internet.
    }
  }

  /// Installs the new version (Google Play's own update screen). False if it could not.
  static Future<bool> start() async {
    if (!_android) return false;
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability != UpdateAvailability.updateAvailable) return false;
      await InAppUpdate.performImmediateUpdate();
      return true;
    } catch (_) {
      return false;
    }
  }
}
