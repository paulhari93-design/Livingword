import 'package:flutter/material.dart';

/// A loading circle over the whole app while something is changed (Tamil ↔ English, the
/// Bible's language...), so a short wait never looks like the app has stopped.
///
///   await whileBusy(context, () async { ... });
///
/// The circle is drawn before the work starts, and stays until the new screen has been
/// drawn (when the work opens one).
Future<T> whileBusy<T>(BuildContext context, Future<T> Function() work, {bool opensScreen = false}) async {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  OverlayEntry? entry;
  if (overlay != null) {
    entry = OverlayEntry(builder: (_) => const _Busy());
    overlay.insert(entry);
    // Let the circle be drawn before the work takes the screen's time.
    await WidgetsBinding.instance.endOfFrame;
  }
  try {
    return await work();
  } finally {
    if (entry != null) {
      // The next screen (or the changed one) is drawn first, then the circle goes.
      if (opensScreen) await Future<void>.delayed(const Duration(milliseconds: 220));
      await WidgetsBinding.instance.endOfFrame;
      entry.remove();
    }
  }
}

class _Busy extends StatelessWidget {
  const _Busy();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AbsorbPointer(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.12),
        child: Center(
          child: Container(
            width: 64,
            height: 64,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(16)),
            child: CircularProgressIndicator(strokeWidth: 3, color: cs.primary),
          ),
        ),
      ),
    );
  }
}
