import 'package:flutter/foundation.dart';

import 'prefs.dart';

/// Which language the user reads: English only, Tamil, or Tamil + English.
/// (Tamil: the screens are in Tamil and messages / Bible open in Tamil; English is still
/// there in the language switch.)
enum AppProfile { englishOnly, tamilEnglish, tamilOnly }

/// The chosen profile (null until the user has chosen, on first install). Remembered.
class ProfileController extends ValueNotifier<AppProfile?> {
  ProfileController() : super(null);
  static const _key = 'profile';

  bool get englishOnly => value == AppProfile.englishOnly;
  bool get tamilOnly => value == AppProfile.tamilOnly;
  /// English only or Tamil only: no language switches anywhere.
  bool get oneLanguage => englishOnly || tamilOnly;

  Future<void> load() async {
    final saved = await Prefs.instance.getString(_key);
    value = AppProfile.values.where((p) => p.name == saved).firstOrNull;
  }

  Future<void> set(AppProfile p) async {
    value = p;
    await Prefs.instance.set(_key, p.name);
  }
}

final appProfile = ProfileController();
