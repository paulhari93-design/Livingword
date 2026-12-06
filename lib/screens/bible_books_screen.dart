import 'package:flutter/material.dart';

import '../data/bible.dart';
import '../data/bible_progress.dart';
import '../theme/reading_theme.dart';
import 'bible_mode_switch.dart';
import 'bible_search_screen.dart';
import 'bible_reader_screen.dart';
import 'section_switch.dart';
import '../data/prefs.dart';
import '../data/profile.dart';
import '../widgets/bible_picker.dart';
import '../widgets/more_menu.dart';
import '../l10n.dart';

/// Bible: Old / New Testament tabs, each with its books and the chosen book's chapters
/// side by side, and a book-name filter.
class BibleBooksScreen extends StatefulWidget {
  const BibleBooksScreen({super.key});

  @override
  State<BibleBooksScreen> createState() => _BibleBooksScreenState();
}

class _BibleBooksScreenState extends State<BibleBooksScreen> {
  List<BibleBookInfo> _books = [];
  String _query = '';

  // The book and chapter read last (marked, and chosen first in its testament).
  int? _lastBook;
  int? _lastChapter;
  bool _lastLoaded = false;

  @override
  void initState() {
    super.initState();
    BibleProgress.instance.load();
    _loadLast();
    Bible.instance.books().then((b) {
      if (mounted) setState(() => _books = b);
    });
  }

  Future<void> _loadLast() async {
    final saved = await Prefs.instance.getString('last_bible');
    final parts = (saved ?? '').split(':');
    if (!mounted) return;
    if (!_lastLoaded) setState(() => _lastLoaded = true);
    if (parts.length != 2) return;
    setState(() {
      _lastBook = int.tryParse(parts[0]);
      _lastChapter = int.tryParse(parts[1]);
    });
  }

  Future<void> _openChapter(BibleBookInfo book, int chapter) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => BibleReaderScreen(book: book, initialChapter: chapter),
    ));
    _loadLast(); // the place read now is marked when coming back
  }

  /// One testament: its books on the left, the chosen book's chapters on the right.
  Widget _list(bool oldTestament, BibleMode mode) {
    final english = mode == BibleMode.english;
    final items = _books.where((b) => b.isOldTestament == oldTestament && b.matches(_query)).toList();
    if (_books.isEmpty) return const Center(child: CircularProgressIndicator());
    if (items.isEmpty) return Center(child: Text(english ? 'No book found' : 'புத்தகம் கிடைக்கவில்லை'));
    // Chosen first: the first book found by the name typed; else the book read last.
    BibleBookInfo? last;
    if (_query.trim().isEmpty) {
      for (final b in items) {
        if (b.number == _lastBook) last = b;
      }
    }
    return BibleBooksChapters(
      key: ValueKey('$oldTestament|$_query|$_lastBook|$_lastChapter'),
      books: items,
      book: last ?? items.first,
      openBook: _lastBook,
      chapter: _lastChapter,
      onPick: _openChapter,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BibleMode>(
      valueListenable: bibleMode,
      builder: (context, mode, _) {
        final english = mode == BibleMode.english;
        return DefaultTabController(
          // Opens on the testament of the book read last.
          key: ValueKey(_lastLoaded),
          initialIndex: (_lastBook ?? 1) >= 40 ? 1 : 0,
          length: 2,
          child: Scaffold(
            appBar: AppBar(
              title: Text(english ? 'Holy Bible' : 'பரிசுத்த வேதாகமம்'),
              actions: [
                // Instant word / verse search in the Bible.
                IconButton(
                  icon: const Icon(Icons.manage_search),
                  tooltip: english ? 'Search the Bible' : 'வேதாகமத் தேடல்',
                  onPressed: () => Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => const BibleSearchScreen())),
                ),
                const GoToMessagesButton(),
                const MoreMenu(bible: true),
              ],
              bottom: PreferredSize(
                preferredSize: Size.fromHeight(appProfile.oneLanguage ? 48 : 104),
                child: Column(
                  children: [
                    if (!appProfile.oneLanguage) const BibleModeSwitch(),
                    TabBar(
                      tabs: [
                        Tab(text: english ? 'Old Testament' : 'பழைய ஏற்பாடு'),
                        Tab(text: english ? 'New Testament' : 'புதிய ஏற்பாடு'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            body: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  child: TextField(
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: tr('புத்தகத்தின் பெயர் / Book name'),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                Expanded(
                  child: TabBarView(children: [_list(true, mode), _list(false, mode)]),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A thin line at the bottom of a chapter button: how far that chapter is read.
class ChapterProgressLine extends StatelessWidget {
  const ChapterProgressLine(this.book, this.chapter, {super.key});
  final int book;
  final int chapter;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: BibleProgress.instance,
        builder: (context, _) {
          final f = BibleProgress.instance.chapter(book, chapter);
          if (f < 0.02) return const SizedBox.shrink();
          final theme = Theme.of(context);
          final read = f >= BibleProgress.done;
          return LinearProgressIndicator(
            value: read ? 1 : f,
            minHeight: 3,
            borderRadius: BorderRadius.circular(2),
            color: theme.colorScheme.primary,
            backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.15),
          );
        },
      );
}
