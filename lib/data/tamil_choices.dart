import 'package:flutter/foundation.dart';

import 'prefs.dart';

/// Two choices for Tamil messages, made with the button beside த | EN, remembered:
///
///  - paragraphNumbers: MessageHub's books are printed with their own paragraph numbers
///    ('hub', as printed: the default); 'vgr' shows VGR's English numbers instead.
///  - sealsCopy: the Seven Seals (10 messages) are in the app twice, VGR's Tamil ('vgr',
///    the default) and MessageHub's ('hub'); the reader chooses which one to read.
class TamilChoice extends ValueNotifier<String> {
  TamilChoice(this._key, super.value);
  final String _key;

  Future<void> load() async {
    final v = await Prefs.instance.getString(_key);
    if (v != null && (v == 'hub' || v == 'vgr')) value = v;
  }

  Future<void> set(String v) async {
    value = v;
    await Prefs.instance.set(_key, v);
  }
}

final paragraphNumbers = TamilChoice('paragraph_numbers', 'hub');
final sealsCopy = TamilChoice('seals_copy', 'vgr');
