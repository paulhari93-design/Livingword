import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/bible.dart';
import '../screens/bible_books_screen.dart' show ChapterProgressLine;

/// Book and chapter on one screen: the books on the left, the chosen book's chapters on
/// the right (3 in a row). Tap a book to see its chapters, tap a chapter to open it.
///
///   final (book, chapter) = await pickBibleChapter(context, book: open, chapter: 3) ?? ...;
Future<(BibleBookInfo, int)?> pickBibleChapter(BuildContext context,
    {required BibleBookInfo book, int? chapter}) async {
  final books = await Bible.instance.books();
  if (!context.mounted || books.isEmpty) return null;
  return Navigator.of(context).push<(BibleBookInfo, int)>(MaterialPageRoute(
    builder: (_) => _BiblePicker(books: books, book: book, openBook: chapter == null ? null : book.number, chapter: chapter),
  ));
}

class _BiblePicker extends StatelessWidget {
  const _BiblePicker({required this.books, required this.book, this.openBook, this.chapter});
  final List<BibleBookInfo> books;
  final BibleBookInfo book;
  final int? openBook;
  final int? chapter;

  @override
  Widget build(BuildContext context) {
    final en = bibleMode.value == BibleMode.english;
    return Scaffold(
      appBar: AppBar(title: Text(en ? book.english : book.tamil)),
      body: SafeArea(
        top: false,
        child: BibleBooksChapters(
          books: books,
          book: book,
          openBook: openBook,
          chapter: chapter,
          heading: true,
          onPick: (b, c) => Navigator.of(context).pop((b, c)),
        ),
      ),
    );
  }
}

/// The books on the left and the chosen book's chapters on the right (3 in a row).
/// [heading]: a line above them with the testament (tap: go to the other one) and
/// "Chapter" (not needed under the Old / New Testament tabs).
class BibleBooksChapters extends StatefulWidget {
  const BibleBooksChapters({
    super.key,
    required this.books,
    required this.book,
    required this.onPick,
    this.openBook,
    this.chapter,
    this.heading = false,
  });
  final List<BibleBookInfo> books;
  final BibleBookInfo book; // chosen first
  final int? openBook; // the book last read (its chapter is marked)
  final int? chapter;
  final bool heading;
  final void Function(BibleBookInfo book, int chapter) onPick;

  @override
  State<BibleBooksChapters> createState() => _BibleBooksChaptersState();
}

class _BibleBooksChaptersState extends State<BibleBooksChapters> {
  static const _rowH = 64.0;
  late BibleBookInfo _book = widget.book;
  late final ScrollController _books;
  late final ValueNotifier<bool> _old;

  @override
  void initState() {
    super.initState();
    final at = math.max(0, widget.books.indexWhere((b) => b.number == widget.book.number));
    // The chosen book near the top.
    _books = ScrollController(initialScrollOffset: math.max(0.0, (at - 2) * _rowH));
    _old = ValueNotifier(widget.books.isEmpty ? true : widget.books[math.max(0, math.min(at - 2, widget.books.length - 1))].isOldTestament);
    _books.addListener(_testament);
  }

  /// The heading says the testament of the books at the top of the list.
  void _testament() {
    if (widget.books.isEmpty) return;
    final i = math.min(math.max(0, (_books.offset / _rowH + 0.5).floor()), widget.books.length - 1);
    _old.value = widget.books[i].isOldTestament;
  }

  /// Tap the heading: go to the other testament.
  void _otherTestament() {
    final i = _old.value ? widget.books.indexWhere((b) => !b.isOldTestament) : 0;
    if (i < 0) return;
    _books.animateTo(math.min(i * _rowH, _books.position.maxScrollExtent),
        duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _books.dispose();
    _old.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final mode = bibleMode.value;
    final en = mode == BibleMode.english;
    String name(BibleBookInfo b) => en ? b.english : b.tamil;

    final heading = theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700);
    final bookList = ListView.builder(
      controller: _books,
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 24),
      itemExtent: _rowH,
      itemCount: widget.books.length,
      itemBuilder: (_, i) {
        final b = widget.books[i];
        final on = b.number == _book.number;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Material(
            color: on ? cs.primaryContainer : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => setState(() => _book = b),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name(b),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                                  color: on ? cs.onPrimaryContainer : null)),
                          if (mode == BibleMode.both)
                            Text(b.english,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall
                                    ?.copyWith(color: on ? cs.onPrimaryContainer : null)),
                        ],
                      ),
                    ),
                    if (on) Icon(Icons.check, size: 22, color: cs.onPrimaryContainer),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    final reading = widget.openBook == _book.number ? widget.chapter : null;
    final chapters = GridView.builder(
      key: ValueKey(_book.number), // a new book starts at its first chapter
      padding: const EdgeInsets.fromLTRB(6, 10, 10, 24),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8),
      itemCount: _book.chapterCount,
      itemBuilder: (_, i) {
        final c = i + 1;
        final on = c == reading;
        return Material(
          color: on ? cs.primary : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: on ? cs.primary : cs.outline, width: 1.2),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.onPick(_book, c),
            child: Stack(
              children: [
                Center(
                  child: Text('$c',
                      style: theme.textTheme.titleLarge?.copyWith(color: on ? cs.onPrimary : null)),
                ),
                // How far this chapter is read.
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 6,
                  child: IgnorePointer(child: ChapterProgressLine(_book.number, c)),
                ),
              ],
            ),
          ),
        );
      },
    );

    final sideBySide = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: 11, child: bookList),
        Expanded(flex: 10, child: chapters),
      ],
    );
    if (!widget.heading) return sideBySide;
    return Column(
      children: [
        SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(
                flex: 11,
                child: InkWell(
                  onTap: _otherTestament,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 22),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _old,
                        builder: (_, old, __) => Text(
                          old
                              ? (en ? 'Old Testament' : 'பழைய ஏற்பாடு')
                              : (en ? 'New Testament' : 'புதிய ஏற்பாடு'),
                          style: heading,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                flex: 10,
                child: Center(child: Text(en ? 'Chapter' : 'அதிகாரம்', style: heading)),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: sideBySide),
      ],
    );
  }
}
