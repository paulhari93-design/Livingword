import 'package:flutter/material.dart';

import '../data/bible.dart';
import '../l10n.dart';
import '../widgets/busy.dart';

/// [ தமிழ் | English | Both ] switch used on the book list and in the reader.
class BibleModeSwitch extends StatelessWidget {
  const BibleModeSwitch({super.key, this.leading});

  /// Shown in front of the switch (the reader's ☰ for the books).
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BibleMode>(
      valueListenable: bibleMode,
      builder: (_, mode, __) => Padding(
        padding: EdgeInsets.fromLTRB(leading == null ? 12 : 4, 0, 12, 8),
        child: Row(children: [
          if (leading != null) leading!,
          Expanded(child: SegmentedButton<BibleMode>(
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: BibleMode.tamil, label: Text('தமிழ்')),
              const ButtonSegment(value: BibleMode.english, label: Text('English')),
              ButtonSegment(
                value: BibleMode.both,
                // When "Both" is chosen, ⋮ inside it picks Normal or Split view.
                label: const Text('Both'),
              ),
            ],
            selected: {mode},
            onSelectionChanged: (s) => whileBusy(context, () => bibleMode.set(s.first)),
          )),
        ]),
      ),
    );
  }
}

/// "Both ⋮": the ⋮ opens Normal view / Split view.
class _BothLabel extends StatelessWidget {
  const _BothLabel();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Both'),
        ValueListenableBuilder<bool>(
          valueListenable: bibleSplit,
          builder: (_, split, __) => PopupMenuButton<bool>(
            tooltip: 'View',
            padding: EdgeInsets.zero,
            iconSize: 20,
            icon: const Icon(Icons.more_vert, size: 20),
            onSelected: bibleSplit.set,
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: false,
                checked: !split,
                child: const Tr('சாதாரண பார்வை / Normal view'),
              ),
              CheckedPopupMenuItem(
                value: true,
                checked: split,
                child: const Tr('பிரிக்கப்பட்ட பார்வை / Split view'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
