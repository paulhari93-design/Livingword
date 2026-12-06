import 'package:flutter/material.dart';

import '../data/prefs.dart';

/// Night mode (Text & background → Layout): a warm, dimmer light over the whole app,
/// easier on the eyes at night. One switch for the whole app; remembered.
class NightMode extends ValueNotifier<bool> {
  NightMode() : super(false);
  static const _key = 'night_mode';

  Future<void> load() async => value = await Prefs.instance.getBool(_key) ?? false;

  Future<void> set(bool on) async {
    value = on;
    await Prefs.instance.set(_key, on);
  }
}

final nightMode = NightMode();

/// The warm light itself: drawn over everything, never in the way of a tap. Only a
/// see-through colour is painted (no extra drawing work), so the app stays as fast.
class NightFilter extends StatelessWidget {
  const NightFilter({super.key});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder<bool>(
        valueListenable: nightMode,
        builder: (_, on, __) => AnimatedOpacity(
          opacity: on ? 1 : 0,
          duration: const Duration(milliseconds: 300),
          child: on
              ? const ColoredBox(
                  // Amber (less blue light) with a little dimming.
                  color: Color(0x47B35A00),
                  child: SizedBox.expand(),
                )
              : const SizedBox.expand(),
        ),
      ),
    );
  }
}
