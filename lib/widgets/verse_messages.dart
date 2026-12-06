import 'package:flutter/material.dart';

import '../data/library.dart';
import '../data/places.dart';
import '../data/profile.dart';
import '../data/verse_refs.dart';
import '../models/message.dart';
import '../screens/reader_screen.dart';
import '../theme/text_settings.dart';
import 'open_message.dart';

/// "Messages" on a Bible verse: the message paragraphs that quote it (from the
/// references in the messages, the same ones that are underlined there). Tap one to open
/// the message at that paragraph.
Future<void> showVerseMessages(
  BuildContext context, {
  required int book,
  required int chapter,
  required int verse,
  int? lastVerse,
  required String bookTamil,
  required String bookEnglish,
  required bool english, // the Bible is shown in English: English messages first
}) async {
  final langs = appProfile.englishOnly ? const ['en'] : (english ? const ['en', 'ta'] : const ['ta', 'en']);
  final last = (lastVerse == null || lastVerse < verse) ? verse : lastVerse;
  final found = <String, List<(MessageInfo, int)>>{};
  for (final l in langs) {
    final infos = {for (final m in await Library.instance.catalog(lang: l)) m.code.toUpperCase(): m};
    final seen = <String>{};
    final list = <(MessageInfo, int)>[];
    for (var v = verse; v <= last; v++) {
      for (final r in await VerseRefs.instance.of(l, book, chapter, v)) {
        final info = infos[r.code.toUpperCase()];
        if (info == null || !seen.add('${r.code}/${r.paragraph}')) continue;
        list.add((info, r.paragraph));
      }
    }
    list.sort((a, b) {
      final c = a.$1.code.compareTo(b.$1.code);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });
    found[l] = list;
  }
  if (!context.mounted) return;
  final range = last > verse ? '$verse-$last' : '$verse';
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _VerseMessagesSheet(
      found: found,
      langs: langs,
      titleTa: '$bookTamil $chapter:$range — செய்திகளில்',
      titleEn: '$bookEnglish $chapter:$range — Cross References',
    ),
  );
}

class _VerseMessagesSheet extends StatefulWidget {
  const _VerseMessagesSheet({required this.found, required this.langs, required this.titleTa, required this.titleEn});
  final Map<String, List<(MessageInfo, int)>> found;
  final List<String> langs;
  final String titleTa, titleEn;

  @override
  State<_VerseMessagesSheet> createState() => _VerseMessagesSheetState();
}

class _VerseMessagesSheetState extends State<_VerseMessagesSheet> {
  late String _lang = widget.langs.first;
  final _pager = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _setLang(String l) {
    setState(() {
      _lang = l;
      _page = 0;
    });
    if (_pager.hasClients) _pager.jumpToPage(0);
  }

  void _go(int step, int count) {
    final to = (_page + step).clamp(0, count - 1);
    _pager.animateToPage(to, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final en = _lang == 'en';
    final list = widget.found[_lang] ?? const [];
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Icon(Icons.link, size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      en ? widget.titleEn : widget.titleTa,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.langs.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: SegmentedButton<String>(
                  segments: [
                    for (final l in widget.langs)
                      ButtonSegment(
                        value: l,
                        label: Text(l == 'en'
                            ? 'English (${widget.found['en']?.length ?? 0})'
                            : 'தமிழ் (${widget.found['ta']?.length ?? 0})'),
                      ),
                  ],
                  selected: {_lang},
                  onSelectionChanged: (s) => _setLang(s.first),
                ),
              ),
            if (list.isEmpty)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    en ? 'No message quotes this verse.' : 'இந்த வசனத்தை எந்தச் செய்தியும் மேற்கோள் காட்டவில்லை.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else ...[
              // ‹  3 / 41  ›  (swipe or tap the arrows)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    onPressed: _page > 0 ? () => _go(-1, list.length) : null,
                  ),
                  Text('${_page + 1} / ${list.length}',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _page < list.length - 1 ? () => _go(1, list.length) : null,
                  ),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: PageView.builder(
                  key: ValueKey(_lang),
                  controller: _pager,
                  itemCount: list.length,
                  onPageChanged: (p) => setState(() => _page = p),
                  itemBuilder: (_, i) => _Para(info: list[i].$1, paragraph: list[i].$2),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One quoting paragraph, whole: the message, its paragraph number and the text, with
/// a button to open the message at that paragraph.
class _Para extends StatelessWidget {
  const _Para({required this.info, required this.paragraph});
  final MessageInfo info;
  final int paragraph;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ts = TextSettingsController.of(context).value;
    final en = info.lang == 'en';
    return FutureBuilder<Message>(
      future: Library.instance.message(info),
      builder: (context, snap) {
        final m = snap.data;
        String number = '${paragraph + 1}';
        String text = '';
        if (m != null && paragraph < m.paragraphs.length) {
          final p = m.paragraphs[paragraph];
          final n = RegExp(r'^\s*(\d{1,4}(?:-\d{1,4})?)').firstMatch(p);
          if (n != null) number = n.group(1)!;
          text = p.replaceFirst(RegExp(r'^\s*\d{1,4}(?:-\d{1,4})?[.\s]*'), '');
        }
        final place = PlaceStore.instance.of(info.code);
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          children: [
            Text(info.title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text('${info.code} · ¶ $number${place.isEmpty ? '' : ' · $place'}',
                style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.primary)),
            const SizedBox(height: 10),
            if (snap.connectionState != ConnectionState.done && m == null)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else
              Text(text, style: ts.style(context, info.lang, theme.colorScheme.onSurface)),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.menu_book_outlined),
                label: Text(en ? 'Open in the message' : 'செய்தியில் திற'),
                onPressed: () async {
                  final message = await loadMessage(context, info);
                  if (message == null || !context.mounted) return;
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) =>
                        ReaderScreen(message: message, initialParagraph: paragraph, flashParagraph: true),
                  ));
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
