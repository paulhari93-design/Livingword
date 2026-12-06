import 'package:flutter/material.dart';

import '../data/profile.dart';
import '../data/reading_mode.dart';
import '../theme/night_mode.dart';
import '../theme/reading_theme.dart';
import '../theme/text_settings.dart';

/// Text & background: a small card at the bottom right with Font and Layout, so the
/// message stays in view. Every choice shows at once on the message behind it; a tap
/// outside the card closes it.
Future<void> showReadingPanel(BuildContext context, {required String lang}) {
  final text = TextSettingsController.of(context);
  final theme = ThemeController.of(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.transparent, // the message stays fully visible
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (ctx, _, __) {
      final size = MediaQuery.sizeOf(ctx);
      final pad = MediaQuery.paddingOf(ctx);
      return Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 12, 12, 12 + pad.bottom),
          child: Material(
            elevation: 10,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: size.width < 420 ? size.width * 0.82 : 340,
              height: size.height * 0.34,
              child: _ReadingPanel(text: text, theme: theme, lang: lang),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, anim, __, child) => FadeTransition(
      opacity: anim,
      child: ScaleTransition(alignment: Alignment.bottomRight, scale: Tween(begin: 0.9, end: 1.0).animate(anim), child: child),
    ),
  );
}

class _ReadingPanel extends StatelessWidget {
  const _ReadingPanel({required this.text, required this.theme, required this.lang});
  final TextSettingsController text;
  final ThemeController theme;
  final String lang;

  bool get _en => lang == 'en' || appProfile.englishOnly;
  String _say(String ta, String en) => _en ? en : ta;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: SizedBox.expand(
        child: Column(
          children: [
            TabBar(tabs: [
              Tab(text: _say('எழுத்துரு', 'Font')),
              Tab(text: _say('அமைப்பு', 'Layout')),
            ]),
            Expanded(
              child: ListenableBuilder(
                listenable: Listenable.merge([text, theme, pageMode, nightMode]),
                builder: (context, _) => TabBarView(children: [_font(context), _layout(context)]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(BuildContext context, String s) => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 6),
        child: Text(s, style: Theme.of(context).textTheme.labelLarge),
      );

  // ---- Font: the fonts for this language, and the size ----
  Widget _font(BuildContext context) {
    final t = text.value;
    final scheme = Theme.of(context).colorScheme;
    final fonts = lang == 'en' ? englishFonts : tamilFonts;
    final chosen = lang == 'en' ? t.englishFont : t.tamilFont;
    final sample = lang == 'en' ? 'Aa' : 'அஆ';
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      children: [
        SizedBox(
          height: 72,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: fonts.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, i) {
              final f = fonts[i];
              final on = f.id == chosen;
              return InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => lang == 'en' ? text.setEnglishFont(f.id) : text.setTamilFont(f.id),
                child: Container(
                  width: 72,
                  padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: on ? scheme.primary : scheme.outlineVariant, width: on ? 2.5 : 1),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Some fonts are very tall (their letters reach far above and below):
                      // the sample shrinks to fit the tile, so the name always shows under it.
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(sample,
                              style: TextStyle(
                                  fontFamily: f.family,
                                  fontStyle: f.italic ? FontStyle.italic : null,
                                  fontSize: 22,
                                  height: 1.15,
                                  color: on ? scheme.primary : null)),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(f.label.split(' / ').last.split(' · ').first,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: on ? scheme.primary : null)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        _label(context, _say('எழுத்து அளவு', 'Size')),
        Row(
          children: [
            // Tap the small A for smaller text, the big A for bigger text.
            IconButton(
              tooltip: _say('சிறிய எழுத்து', 'Smaller text'),
              onPressed: t.size > TextSettingsController.minSize ? () => text.setSize(t.size - 1) : null,
              icon: const Text('A', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            ),
            Expanded(
              child: Slider(
                min: TextSettingsController.minSize,
                max: TextSettingsController.maxSize,
                divisions: 12,
                value: t.size,
                label: t.size.round().toString(),
                onChanged: (v) => text.setSize(v, save: false),
                onChangeEnd: (v) => text.setSize(v),
              ),
            ),
            IconButton(
              tooltip: _say('பெரிய எழுத்து', 'Bigger text'),
              onPressed: t.size < TextSettingsController.maxSize ? () => text.setSize(t.size + 1) : null,
              icon: const Text('A', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
        _label(context, _say('எழுத்து நிறம்', 'Text colour')),
        Wrap(
          spacing: 10,
          children: [
            for (final c in textColors)
              InkWell(
                customBorder: const CircleBorder(),
                onTap: () => text.setColor(c.id),
                child: Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: c.id == t.color ? scheme.primary : scheme.outline,
                      width: c.id == t.color ? 3 : 1,
                    ),
                  ),
                  child: Text(_en ? 'A' : 'அ',
                      style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: c.forBrightness(Theme.of(context).brightness) ?? scheme.onSurface)),
                ),
              ),
          ],
        ),
      ],
    );
  }

  // ---- Layout: page colour, line spacing, alignment, text colour, pages / scrolling ----
  Widget _layout(BuildContext context) {
    final t = text.value;
    final scheme = Theme.of(context).colorScheme;
    final pm = pageMode.value;
    Widget seg<T>(List<(T, IconData, String)> items, T value, ValueChanged<T> onPick) => SegmentedButton<T>(
          showSelectedIcon: false,
          segments: [
            for (final (v, icon, label) in items) ButtonSegment(value: v, icon: Icon(icon), label: Text(label)),
          ],
          selected: {value},
          onSelectionChanged: (s) => onPick(s.first),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      children: [
        _label(context, _say('பக்க நிறம்', 'Page colour')),
        Wrap(
          spacing: 10,
          children: [
            for (final th in ReadingTheme.values)
              InkWell(
                customBorder: const CircleBorder(),
                onTap: () => theme.set(th),
                child: Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: th.background,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: th == theme.value ? scheme.primary : scheme.outline,
                      width: th == theme.value ? 3 : 1,
                    ),
                  ),
                  child: Text(_en ? 'A' : 'அ', style: TextStyle(color: th.text, fontWeight: FontWeight.w600)),
                ),
              ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.nightlight_round),
          title: Text(_say('இரவு முறை', 'Night mode')),
          subtitle: Text(_say('இரவில் கண்களுக்கு இதமான மிதமான ஒளி', 'A warm, softer light for the eyes at night')),
          value: nightMode.value,
          onChanged: nightMode.set,
        ),
        _label(context, _say('வரி இடைவெளி', 'Line spacing')),
        seg<double>([
          (lineSpacings[0], Icons.density_small, _say('குறைவு', 'Compact')),
          (lineSpacings[1], Icons.density_medium, _say('இயல்பு', 'Standard')),
          (lineSpacings[2], Icons.density_large, _say('அதிகம்', 'Large')),
        ], lineSpacings.contains(t.lineHeight) ? t.lineHeight : lineSpacings[1], text.setLineHeight),
        _label(context, _say('வரிசைப்படுத்தல்', 'Alignment')),
        seg<bool>([
          (false, Icons.format_align_left, _say('இடது', 'Left')),
          (true, Icons.format_align_justify, _say('இருபுறமும்', 'Justified')),
        ], t.justify, text.setJustify),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(_say('புத்தக முறை', 'Book mode')),
          subtitle: Text(_say('அணைத்தால்: உருட்டி வாசித்தல்', 'Off: scrolling')),
          value: pm.on,
          onChanged: setPageTurning,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(_say('பக்கம் திருப்பும் அசைவு', 'Page turn animation')),
          value: pm.animate,
          onChanged: pm.on ? (v) => pageMode.set(pm.copyWith(animate: v)) : null,
        ),
      ],
    );
  }
}
