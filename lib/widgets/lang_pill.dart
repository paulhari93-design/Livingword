import 'package:flutter/material.dart';

/// A small language switch for the top corner of a chapter or a message:
/// [ த | EN ] (or [ த | EN | த+EN ] in the Bible). Does the same as the big switch.
class LangPill<T> extends StatelessWidget {
  const LangPill({super.key, required this.items, required this.value, required this.onChanged});

  /// (value, label, tooltip)
  final List<(T, String, String)> items;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 32,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outline),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) Container(width: 1, color: cs.outline),
              Tooltip(
                message: items[i].$3,
                child: Material(
                  color: items[i].$1 == value ? cs.secondaryContainer : Colors.transparent,
                  child: InkWell(
                    onTap: items[i].$1 == value ? null : () => onChanged(items[i].$1),
                    child: Container(
                      alignment: Alignment.center,
                      constraints: const BoxConstraints(minWidth: 38),
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      child: Text(
                        items[i].$2,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1,
                          fontWeight: items[i].$1 == value ? FontWeight.w800 : FontWeight.w500,
                          color: items[i].$1 == value ? cs.onSecondaryContainer : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
