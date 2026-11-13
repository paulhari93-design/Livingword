import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../data/bible.dart';
import '../data/bible_progress.dart';
import '../data/mark_mirror.dart';
import '../data/prefs.dart';
import '../data/reader_store.dart';
import '../models/highlight.dart';
import '../services/pdf_export.dart';
import '../theme/reading_theme.dart';
import '../theme/text_settings.dart';
import '../widgets/marker_text.dart';
import '../widgets/marking.dart';
import 'bible_mode_switch.dart';
import 'bible_search_screen.dart';
import 'bible_books_screen.dart' show ChapterProgressLine;
import '../data/bookmarks.dart';
import '../services/share_quote.dart';
import 'notes_screen.dart';
import 'read_along.dart';
import 'section_switch.dart';
import 'split_app_screen.dart';
import '../data/profile.dart';
import '../data/reading_mode.dart';
import '../data/verse_refs.dart';
import '../widgets/book_justify.dart';
import '../widgets/page_reader.dart';
import '../widgets/reading_panel.dart';
import '../widgets/more_menu.dart';
import '../widgets/verse_messages.dart';
import '../l10n.dart';

/// Reads one book of the Bible in Tamil, English (KJV), or both.
/// Swipe left/right (or use the arrows) to change chapter.
/// The 🔗 after a verse that the messages quote: tap it for those message paragraphs.
List<TextSpan> verseLinkSpans(TapGestureRecognizer tap, Color color, double size) => [
      const TextSpan(text: '  '),
      TextSpan(
        text: String.fromCharCode(Icons.link.codePoint),
        recognizer: tap,
        style: TextStyle(
          fontFamily: Icons.link.fontFamily,
          package: Icons.link.fontPackage,
          color: color,
          fontSize: size,
          fontStyle: FontStyle.normal,
          fontWeight: FontWeight.normal,
          backgroundColor: Colors.transparent,
        ),
      ),
    ];

/// The 🔗 after verses (turned off: the verse's "Messages" button shows the same).
const _verseLinks = false;

/// The languages whose messages are looked in for a verse's 🔗.
List<String> get _linkLangs => appProfile.englishOnly ? const ['en'] : const ['en', 'ta'];

class BibleReaderScreen extends StatefulWidget {
  final BibleBookInfo book;
  final int initialChapter; // 1-based
  final int? initialVerse; // 1-based: open with this verse at the top (Scripture links, bookmarks)

  const BibleReaderScreen({super.key, required this.book, this.initialChapter = 1, this.initialVerse});

  @override
  State<BibleReaderScreen> createState() => _BibleReaderScreenState();
}

class _BibleReaderScreenState extends State<BibleReaderScreen> {
  static const double _minFont = 14;
  static const double _maxFont = 40;

  final _store = ReaderStore();
  late final PageController _pages = PageController(initialPage: widget.initialChapter - 1);
  late int _chapter = widget.initialChapter;
  double _fontSize = 20;
  int? _resumeToken;

  // Read along (split view): position = chapter * 1000 + verse.
  final Map<int, GlobalKey<_ChapterPageState>> _pageKeys = {};
  int? _half;
  ReadAlongTarget? _readAlong;
  bool _followingChapter = false;

  void _followPosition(int position, double fraction) {
    final chapter = position ~/ 1000, verse = position % 1000;
    if (chapter < 1 || chapter > widget.book.chapterCount) return;
    if (chapter != _chapter && _pages.hasClients) {
      _followingChapter = true;
      _pages.jumpToPage(chapter - 1);
      _followingChapter = false;
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => _pageKeys[chapter]?.currentState?.followVerse(verse, fraction));
    } else {
      _pageKeys[chapter]?.currentState?.followVerse(verse, fraction);
    }
  }

  BibleMode get _mode => bibleMode.value;
  List<List<String>>? _tamil;
  List<List<String>>? _english;

  // Both languages are always loaded: marks made in one are copied to the other.
  // Both languages are loaded (marks are copied between them) — English only for English-only readers.
  bool get _needTamil => !appProfile.englishOnly;
  bool get _needEnglish => true;
  bool get _ready => (_tamil != null || !_needTamil) && _english != null;

  @override
  void initState() {
    super.initState();
    bibleMode.addListener(_onModeChanged);
    bibleSplit.addListener(_onModeChanged);
    pageMode.addListener(_onPageModeChanged);
    HighlightEvents.instance.addListener(_onMarksChanged);
    _loadAllMarks();
    _loadQuoted();
    // Reopen here next time the app starts (not inside the split view).
    if (!appSplitOpen.value) _resumeToken = ResumeTracker.opened('bible');
    _loadTexts();
    _remember();
  }

  /// Remembers this place, so the Bible button in the Messages comes back here.
  void _remember() {
    Prefs.instance.set('last_bible', '${widget.book.number}:$_chapter');
    final ta = _tamil, en = _english;
    String? first(List<List<String>>? book) =>
        book != null && _chapter - 1 < book.length && book[_chapter - 1].isNotEmpty ? book[_chapter - 1][0] : null;
    setReadingPreview(ta: first(ta), en: first(en));
  }

  void _onModeChanged() {
    if (!mounted) return;
    setState(() {});
    _loadTexts();
  }

  Future<void> _loadTexts() async {
    if (_needTamil && _tamil == null) {
      final t = await Bible.instance.chapters(widget.book, BibleLang.tamil);
      if (mounted) setState(() => _tamil = t);
    }
    if (_needEnglish && _english == null) {
      final e = await Bible.instance.chapters(widget.book, BibleLang.english);
      if (mounted) setState(() => _english = e);
    }
    if (mounted) _remember();
    // Opened at a verse: bring it to the top once the chapter is laid out.
    final v = widget.initialVerse;
    if (v != null && v > 1 && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _pageKeys[widget.initialChapter]?.currentState?.followVerse(v - 1, 0);
        });
      });
    }
  }

  @override
  void dispose() {
    final token = _resumeToken;
    if (token != null) ResumeTracker.closed(token);
    final ra = _readAlong, half = _half;
    if (ra != null && half != null) ReadAlong.instance.detach(half, ra);
    bibleMode.removeListener(_onModeChanged);
    pageMode.removeListener(_onPageModeChanged);
    HighlightEvents.instance.removeListener(_onMarksChanged);
    _ts?.removeListener(_textChanged);
    bibleSplit.removeListener(_onModeChanged);
    for (final t in _linkTaps.values) {
      t.dispose();
    }
    _pages.dispose();
    _flipView?.dispose();
    if (_systemBarsHidden) SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  // Text settings for this part of the screen (a split-view half has its own).
  TextSettingsController? _ts;
  TextSettingsController get ts => _ts ?? textSettings;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final half = SplitHalf.of(context);
    if (half != null && _readAlong == null) {
      _half = half;
      _readAlong = ReadAlongTarget(kind: 'bible', key: '${widget.book.number}', follow: _followPosition);
      ReadAlong.instance.attach(half, _readAlong!);
    }
    final c = TextSettingsController.of(context);
    if (!identical(c, _ts)) {
      _ts?.removeListener(_textChanged);
      _ts = c;
      c.addListener(_textChanged);
      _fontSize = c.value.size;
    }
  }

  void _textChanged() {
    if (mounted) setState(() => _fontSize = ts.value.size);
  }

  void _goTo(int chapter) {
    if (chapter < 1 || chapter > widget.book.chapterCount) return;
    if (_inPages) {
      _pagesToChapter(chapter);
      return;
    }
    _pages.animateToPage(chapter - 1, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  /// Saves the chapter on screen as a PDF (in the chosen language), with its marks.
  Future<void> _savePdf() async {
    final ta = _tamil, en = _english;
    if (en == null) return;
    final c = _chapter;
    final taVerses = ta != null && c - 1 < ta.length ? ta[c - 1] : const <String>[];
    final enVerses = c - 1 < en.length ? en[c - 1] : const <String>[];
    final taMarks = await _store.loadHighlights('bible_ta_${widget.book.number}_$c');
    final enMarks = await _store.loadHighlights('bible_en_${widget.book.number}_$c');
    final showTa = _mode != BibleMode.english, showEn = _mode != BibleMode.tamil;
    final title = '$_bookName $c';
    final blocks = <PdfBlock>[
      PdfBlock(TextSpan(text: title, style: PdfExport.title), align: TextAlign.center, lineBelow: true),
    ];
    final count = math.max(showTa ? taVerses.length : 0, showEn ? enVerses.length : 0);
    for (var v = 0; v < count; v++) {
      final parts = <InlineSpan>[
        TextSpan(
          text: '${v + 1}  ',
          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: Color(0xFF406F8A)),
        ),
      ];
      if (showTa && v < taVerses.length) {
        parts.add(TextSpan(
            children: markedSpans(taVerses[v], taMarks.where((h) => h.paragraph == v),
                chosenColor: Colors.transparent)));
      }
      if (showTa && showEn) parts.add(const TextSpan(text: '\n'));
      if (showEn && v < enVerses.length) {
        parts.add(TextSpan(
          style: showTa ? const TextStyle(fontStyle: FontStyle.italic, color: Color(0xFF333333)) : null,
          children: markedSpans(enVerses[v], enMarks.where((h) => h.paragraph == v),
              chosenColor: Colors.transparent),
        ));
      }
      blocks.add(PdfBlock(TextSpan(style: PdfExport.body, children: parts), spaceAfter: showTa && showEn ? 12 : 8));
    }
    if (!mounted) return;
    await PdfExport.saveWithMessages(
      context,
      fileName: PdfExport.fileName('${widget.book.english} $c'),
      blocks: blocks,
    );
  }

  String get _bookName => switch (_mode) {
        BibleMode.tamil => widget.book.tamil,
        BibleMode.english => widget.book.english,
        BibleMode.both => '${widget.book.tamil} · ${widget.book.english}',
      };

  /// The books of the Bible in a list that scrolls up and down; the open one is marked.
  Future<void> _pickBook() async {
    final books = await Bible.instance.books();
    if (!mounted || books.isEmpty) return;
    String name(BibleBookInfo b) => switch (_mode) {
          BibleMode.tamil => b.tamil,
          BibleMode.english => b.english,
          BibleMode.both => '${b.tamil} · ${b.english}',
        };
    final en = _mode == BibleMode.english;
    const rowH = 48.0, headH = 40.0;
    final at = books.indexWhere((b) => b.number == widget.book.number);
    // Start with the open book near the top (the New Testament has its own heading).
    final offset = math.max(0.0, at * rowH + (at >= 39 ? headH : 0) - 2 * rowH);
    // ☰ A side bar from the left (like the chapters of a book in the messages): the 66
    // books, the open one marked; tap one to open it.
    final scroll = ScrollController(initialScrollOffset: offset);
    var otOpen = true, ntOpen = true;
    final picked = await showGeneralDialog<BibleBookInfo>(
      context: context,
      barrierDismissible: true,
      barrierLabel: en ? 'Books' : 'புத்தகங்கள்',
      barrierColor: Colors.black45,
      transitionDuration: const Duration(milliseconds: 220),
      transitionBuilder: (ctx, anim, _, child) => SlideTransition(
        position: Tween(begin: const Offset(-1, 0), end: Offset.zero)
            .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
        child: child,
      ),
      pageBuilder: (ctx, _, __) {
        final theme = Theme.of(ctx);
        final width = math.min(MediaQuery.sizeOf(ctx).width * 0.86, 420.0);
        return Align(
          alignment: Alignment.centerLeft,
          child: Material(
            color: theme.colorScheme.surface,
            elevation: 12,
            child: SizedBox(
              width: width,
              height: double.infinity,
              child: SafeArea(
                // Each testament folds with the arrow beside its name.
                child: StatefulBuilder(builder: (ctx, setPanel) {
                  Widget head(String t, bool open, VoidCallback onTap) => SizedBox(
                        height: headH,
                        child: InkWell(
                          onTap: onTap,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 16, right: 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(t,
                                      style: theme.textTheme.titleSmall?.copyWith(
                                          fontWeight: FontWeight.w800, color: theme.colorScheme.primary)),
                                ),
                                AnimatedRotation(
                                  turns: open ? 0 : -0.25,
                                  duration: const Duration(milliseconds: 180),
                                  child: Icon(Icons.keyboard_arrow_down, color: theme.colorScheme.primary),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                  Widget row(BibleBookInfo b) => SizedBox(
                        height: rowH,
                        child: Material(
                          color: b.number == widget.book.number
                              ? theme.colorScheme.primaryContainer.withValues(alpha: 0.6)
                              : Colors.transparent,
                          child: InkWell(
                            onTap: () => Navigator.of(ctx).pop(b),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 28),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(name(b),
                                        overflow: TextOverflow.ellipsis,
                                        style: b.number == widget.book.number
                                            ? theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w700)
                                            : theme.textTheme.bodyLarge),
                                  ),
                                  Text('${b.chapterCount}', style: theme.textTheme.bodySmall),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                  return Scrollbar(
                    controller: scroll,
                    child: ListView(
                      controller: scroll,
                      children: [
                        head(en ? 'Old Testament' : 'பழைய ஏற்பாடு', otOpen,
                            () => setPanel(() => otOpen = !otOpen)),
                        if (otOpen)
                          for (final b in books)
                            if (b.number < 40) row(b),
                        head(en ? 'New Testament' : 'புதிய ஏற்பாடு', ntOpen,
                            () => setPanel(() => ntOpen = !ntOpen)),
                        if (ntOpen)
                          for (final b in books)
                            if (b.number >= 40) row(b),
                      ],
                    ),
                  );
                }),
              ),
            ),
          ),
        );
      },
    );
    if (picked == null || picked.number == widget.book.number || !mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => BibleReaderScreen(book: picked, initialChapter: 1),
    ));
  }

  Future<void> _pickChapter() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => GridView.builder(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 64, mainAxisSpacing: 8, crossAxisSpacing: 8),
        itemCount: widget.book.chapterCount,
        itemBuilder: (_, i) => Stack(
          children: [
            Positioned.fill(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () => Navigator.of(ctx).pop(i + 1),
                child: Text('${i + 1}'),
              ),
            ),
            // How far this chapter is read.
            Positioned(
              left: 8,
              right: 8,
              bottom: 6,
              child: IgnorePointer(child: ChapterProgressLine(widget.book.number, i + 1)),
            ),
          ],
        ),
      ),
    );
    if (picked != null) {
      if (_inPages) {
        _pagesToChapter(picked);
      } else {
        _pages.jumpToPage(picked - 1);
      }
    }
  }

  // ---------------- page mode (the default, like the Messages) ----------------

  /// Pages instead of scrolling: the whole book is laid out on pages, chapter after
  /// chapter; swipe left / right to turn. Not in the split view.
  // The Bible always scrolls (no page mode).
  bool get _inPages => false;

  final _reader = GlobalKey<PageReaderState>();
  // Like the Messages: the pages open full screen; a tap shows the top bar and the page
  // shrinks into a row of pages (with a slider and the chapter buttons); tap again to read.
  bool _bars = false;
  bool _systemBarsHidden = false; // the phone's status bar is hidden (full screen)
  int _pageNo = 0, _pageCount = 0;
  PageController? _flipView;
  int _flipPage = 0;
  int _flipStart = 0; // the page that was open when the row of pages opened
  int? _backPage; // "Back to …": the page read before jumping to another one

  /// A tap on the page: let go of the chosen words, or open / close the row of pages.
  void _onPageTap() {
    if (_psel != null) {
      setState(() => _psel = null);
    } else if (_bars) {
      _closePageView();
    } else {
      _openPageView();
    }
  }

  /// Page mode: turn to [chapter]; with the row of pages open, it moves there too.
  void _pagesToChapter(int chapter) {
    final st = _reader.currentState;
    if (st == null) return;
    st.goToParagraph(chapter * 1000);
    if (_bars) {
      final page = st.pageOfParagraph(chapter * 1000);
      setState(() => _flipPage = page);
      if (_flipView?.hasClients ?? false) _flipView!.jumpToPage(page);
    }
  }

  void _openPageView() {
    _flipView?.dispose();
    _flipPage = _pageNo;
    _flipStart = _pageNo;
    _flipView = PageController(initialPage: _pageNo, viewportFraction: 0.68);
    setState(() => _bars = true);
  }

  /// Back to full-screen reading, on [page] (or the page that was open).
  void _closePageView({int? page}) {
    if (page != null && page != _pageNo) {
      _backPage = _pageNo; // remember where the reading was, for "Back to …"
      _reader.currentState?.goTo(page);
    }
    setState(() => _bars = false);
  }

  /// Hides the phone's status bar while reading pages full screen; shows it otherwise.
  void _syncSystemBars() {
    final hide = mounted && _inPages && _ready && !_bars;
    if (hide == _systemBarsHidden) return;
    _systemBarsHidden = hide;
    SystemChrome.setEnabledSystemUIMode(hide ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
  }
  double _topInset = 0;
  final Map<int, List<Highlight>> _taMarksAll = {}, _enMarksAll = {};
  int _marksVersion = 0;
  List<PageBlock>? _blocks;
  String? _blocksKey;

  void _onPageModeChanged() {
    if (!mounted) return;
    setState(() {});
    if (_inPages) {
      _loadAllMarks(); // marks may have changed while scrolling
    } else {
      // Back to scrolling: show the chapter that was being read.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pages.hasClients) _pages.jumpToPage(_chapter - 1);
      });
    }
  }

  void _onMarksChanged() {
    final id = HighlightEvents.instance.last ?? '';
    if (id.startsWith('bible_') && id.contains('_${widget.book.number}_')) _loadAllMarks();
  }

  /// The verses of this book that messages quote (a 🔗 after each, on the pages).
  Set<int> _quoted = const {};
  final Map<int, TapGestureRecognizer> _linkTaps = {};

  Future<void> _loadQuoted() async {
    final q = await VerseRefs.instance.quotedVerses(_linkLangs, widget.book.number);
    if (mounted && q.isNotEmpty) setState(() => _quoted = q);
  }

  TapGestureRecognizer _linkTap(int c, int v) => _linkTaps.putIfAbsent(
      c * 1000 + v,
      () => TapGestureRecognizer()
        ..onTap = () => showVerseMessages(context,
            book: widget.book.number,
            chapter: c,
            verse: v,
            bookTamil: widget.book.tamil,
            bookEnglish: widget.book.english,
            english: _mode == BibleMode.english));

  /// Every chapter's marks (shown on the pages).
  Future<void> _loadAllMarks() async {
    final b = widget.book.number;
    for (var c = 1; c <= widget.book.chapterCount; c++) {
      _taMarksAll[c] = await _store.loadHighlights('bible_ta_${b}_$c');
      _enMarksAll[c] = await _store.loadHighlights('bible_en_${b}_$c');
    }
    if (mounted) setState(() => _marksVersion++);
  }

  /// Flat text runs (each with its whole style) for one verse, so any part of it can
  /// be cut out for a page.
  List<TextSpan> _verseRuns(int c, int v, TextStyle base, Color numberColor) {
    final t = ts.value;
    final showTa = _mode != BibleMode.english && _tamil != null && v < (_tamil![c - 1].length);
    final showEn = _mode != BibleMode.tamil && v < _english![c - 1].length;
    final both = showTa && showEn;
    final runs = <TextSpan>[
      TextSpan(
          text: '${v + 1}  ',
          style: base.copyWith(fontSize: _fontSize * 0.75, fontWeight: FontWeight.bold, color: numberColor)),
    ];
    void add(String text, List<Highlight> marks, TextStyle style) {
      for (final r in markedSpans(text, marks.where((h) => h.paragraph == v), chosen: null, chosenColor: Colors.transparent)) {
        runs.add(TextSpan(text: r.text, style: r.style == null ? style : style.merge(r.style)));
      }
    }

    final taS = showTa ? runs.first.text!.length : -1;
    final taE = showTa ? taS + _tamil![c - 1][v].length : -1;
    final enS = showEn ? (both ? taE + 1 : runs.first.text!.length) : -1;
    final enE = showEn ? enS + _english![c - 1][v].length : -1;
    _layout[c * 1000 + v] = (taS, taE, enS, enE);
    if (showTa) {
      add(_tamil![c - 1][v], _taMarksAll[c] ?? const [],
          base.copyWith(fontFamily: t.family('ta'), fontFamilyFallback: t.fallback('ta'), fontStyle: t.fontStyle('ta')));
    }
    if (both) runs.add(TextSpan(text: '\n', style: base));
    if (showEn) {
      add(
          _english![c - 1][v],
          _enMarksAll[c] ?? const [],
          base.copyWith(
            fontFamily: t.family('en'),
            fontFamilyFallback: t.fallback('en'),
            fontStyle: both ? FontStyle.italic : t.fontStyle('en'),
            fontSize: both ? _fontSize * 0.9 : null,
            color: both ? base.color?.withValues(alpha: 0.75) : null,
          ));
    }
    if (_verseLinks && _quoted.contains(c * 1000 + v + 1)) {
      runs.addAll(verseLinkSpans(_linkTap(c, v + 1), numberColor, _fontSize * 0.85));
    }
    return runs;
  }

  /// The part [s]..[e] of a verse's runs.
  static List<InlineSpan> _cut(List<TextSpan> runs, int s, int e) {
    final out = <InlineSpan>[];
    var at = 0;
    for (final r in runs) {
      final text = r.text ?? '';
      final a = math.max(s, at), b = math.min(e, at + text.length);
      if (a < b) out.add(TextSpan(text: text.substring(a - at, b - at), style: r.style, recognizer: r.recognizer));
      at += text.length;
    }
    return out;
  }

  /// The book as blocks for the pages: each chapter's heading, then its verses
  /// (paragraph number = chapter × 1000 + verse).
  List<PageBlock> _pageBlocks(TextStyle base, Color numberColor) {
    final t = ts.value;
    final key = '${_mode.name}|$_fontSize|${base.color?.toARGB32()}|${t.tamilFont}|${t.englishFont}|'
        '${t.lineHeight}|${t.justify}|${t.color}|$_marksVersion|${_quoted.length}';
    if (key == _blocksKey && _blocks != null) return _blocks!;
    final blocks = <PageBlock>[];
    final total = widget.book.chapterCount;
    final both = _mode == BibleMode.both && _tamil != null;
    for (var c = 1; c <= total; c++) {
      if (c - 1 >= _english!.length) break;
      blocks.add(PageBlock(
        '$_bookName $c',
        base.copyWith(fontSize: _fontSize + 3, fontWeight: FontWeight.w700),
        align: TextAlign.center,
        spaceAfter: 14,
      ));
      final count = math.max(_mode != BibleMode.english && _tamil != null ? _tamil![c - 1].length : 0,
          _mode != BibleMode.tamil ? _english![c - 1].length : 0);
      for (var v = 0; v < count; v++) {
        final runs = _verseRuns(c, v, base, numberColor);
        final text = runs.map((r) => r.text ?? '').join();
        final id = c * 1000 + v;
        _blockText[id] = text;
        blocks.add(PageBlock(text, base,
            align: t.align,
            spaceAfter: both ? 18 : 12,
            paragraph: id,
            spans: (s, e) => _cutChosen(id, runs, s, e)));
      }
    }
    _blocksKey = key;
    return _blocks = blocks;
  }

  void _onPagesMoved(int page, int count, int paragraph, double fraction) {
    if (page != _lastPage) {
      _lastPage = page;
      if (_psel != null) setState(() => _psel = null); // turning the page lets go of the chosen words
    }
    if (page != _pageNo || count != _pageCount) {
      setState(() {
        _pageNo = page;
        _pageCount = count;
      });
    }
    final c = paragraph ~/ 1000;
    if (c >= 1 && c != _chapter) {
      setState(() => _chapter = c);
      _remember();
    }
    // Progress lines: how far into this chapter the page reaches.
    final st = _reader.currentState;
    if (st != null) {
      final last = st.lastParagraphOf(page);
      final lc = last ~/ 1000, lv = last % 1000;
      final verses = lc >= 1 && lc - 1 < _english!.length ? _english![lc - 1].length : 0;
      if (verses > 0) BibleProgress.instance.update(widget.book.number, lc, (lv + 1) / verses);
      for (var k = c; k < lc; k++) {
        if (k >= 1) BibleProgress.instance.update(widget.book.number, k, 1);
      }
    }
  }


  // ---- page mode: choosing words to highlight (long press, like the Messages) ----

  final Map<int, (int, int, int, int)> _layout = {}; // verse id -> Tamil / English start, end
  final Map<int, String> _blockText = {}; // verse id -> its text on the page
  final Map<String, BuildContext> _pieceCtx = {}; // "id:start:end" -> where it is drawn
  ({int p1, int s1, int p2, int e2})? _psel; // chosen: from verse id p1 char s1 to p2 char e2
  (int, int, int)? _anchor;
  Offset? _magnifierAt;
  bool _toolbarColours = false;
  int _lastPage = -1;

  (int, int)? _pselIn(int id) {
    final s = _psel;
    final len = _blockText[id]?.length ?? 0;
    if (s == null || id < s.p1 || id > s.p2) return null;
    final a = id == s.p1 ? s.s1 : 0, b = id == s.p2 ? s.e2 : len;
    return a < b ? (a, b) : null;
  }

  /// Part of a verse for a page, with the chosen words tinted.
  List<InlineSpan> _cutChosen(int id, List<TextSpan> runs, int s, int e) {
    final chosen = _pselIn(id);
    if (chosen == null) return _cut(runs, s, e);
    final tint = Theme.of(context).colorScheme.primary.withValues(alpha: 0.28);
    final out = <InlineSpan>[];
    var at = 0;
    for (final r in runs) {
      final text = r.text ?? '';
      final a = math.max(s, at), b = math.min(e, at + text.length);
      if (a < b) {
        final cuts = {a, b, chosen.$1.clamp(a, b), chosen.$2.clamp(a, b)}.toList()..sort();
        for (var k = 0; k + 1 < cuts.length; k++) {
          final x = cuts[k], y = cuts[k + 1];
          if (x >= y) continue;
          final inside = x >= chosen.$1 && y <= chosen.$2;
          out.add(TextSpan(
            text: text.substring(x - at, y - at),
            style: inside ? (r.style ?? const TextStyle()).copyWith(backgroundColor: tint) : r.style,
            recognizer: r.recognizer,
          ));
        }
      }
      at += text.length;
    }
    return out;
  }

  static RenderParagraph? _paragraphOf(BuildContext c) {
    if (!c.mounted) return null;
    RenderObject? r = c.findRenderObject();
    while (r != null && r is! RenderParagraph) {
      RenderObject? child;
      r.visitChildren((x) => child ??= x);
      r = child;
    }
    final p = r as RenderParagraph?;
    return p != null && p.attached && p.hasSize ? p : null;
  }

  List<(int, int, int, RenderParagraph)> _visibleText() {
    final out = <(int, int, int, RenderParagraph)>[];
    for (final (p, s, e) in _reader.currentState?.visiblePieces ?? const <(int, int, int)>[]) {
      final c = _pieceCtx['$p:$s:$e'];
      final r = c == null ? null : _paragraphOf(c);
      if (r != null) out.add((p, s, e, r));
    }
    return out;
  }

  (int, int, int)? _wordAt(Offset global) {
    (int, int, int)? best;
    var bestD = double.infinity;
    for (final (p, s, e, r) in _visibleText()) {
      final rect = r.localToGlobal(Offset.zero) & r.size;
      if (rect.width < 3 || rect.height < 3) continue;
      final dx = global.dx < rect.left ? rect.left - global.dx : (global.dx > rect.right ? global.dx - rect.right : 0.0);
      final dy = global.dy < rect.top ? rect.top - global.dy : (global.dy > rect.bottom ? global.dy - rect.bottom : 0.0);
      final d = dx + dy * 3;
      if (d >= bestD) continue;
      final inside = Offset(global.dx.clamp(rect.left + 1, rect.right - 1), global.dy.clamp(rect.top + 1, rect.bottom - 1));
      final shown = shownText(r);
      final sp = r.getPositionForOffset(r.globalToLocal(inside));
      final w = r.getWordBoundary(sp);
      // (Drawn text -> verse text: a word split over two lines has a separator in it.)
      final pos = TextPosition(offset: shownToText(shown, sp.offset));
      var ws = shownToText(shown, w.start), we = shownToText(shown, w.end);
      final text = _blockText[p] ?? '';
      final atSplit = (w.end < shown.length && shown[w.end] == bookBreak) ||
          (w.start > 0 && shown[w.start - 1] == bookBreak);
      while (atSplit && ws > 0 && s + ws - 1 < text.length && text[s + ws - 1].trim().isNotEmpty) {
        ws--;
      }
      while (atSplit && s + we < e && s + we < text.length && text[s + we].trim().isNotEmpty) {
        we++;
      }
      while (we > ws && s + we - 1 < text.length && text[s + we - 1].trim().isEmpty) {
        we--;
      }
      if (we <= ws) {
        ws = pos.offset.clamp(0, e - s).toInt();
        we = (ws + 1).clamp(0, e - s).toInt();
      }
      bestD = d;
      best = (p, s + ws, s + we);
    }
    return best;
  }

  void _bSelectStart(Offset global) {
    final w = _wordAt(global);
    if (w == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _anchor = w;
      _toolbarColours = false;
      _magnifierAt = global;
      _psel = (p1: w.$1, s1: w.$2, p2: w.$1, e2: w.$3);
    });
  }

  void _bSelectMove(Offset global) {
    final a = _anchor;
    final w = _wordAt(global);
    if (a == null || w == null) return;
    final before = w.$1 < a.$1 || (w.$1 == a.$1 && w.$2 < a.$2);
    setState(() {
      _magnifierAt = global;
      _psel = before ? (p1: w.$1, s1: w.$2, p2: a.$1, e2: a.$3) : (p1: a.$1, s1: a.$2, p2: w.$1, e2: w.$3);
    });
  }

  (Offset, double)? _caret(int p, int offset, {bool atEnd = false}) {
    for (final (pp, s, e, r) in _visibleText()) {
      if (pp != p || offset < s || offset > e) continue;
      final pos = TextPosition(
          offset: textToShown(shownText(r), offset - s),
          affinity: atEnd ? TextAffinity.upstream : TextAffinity.downstream);
      final local = r.getOffsetForCaret(pos, Rect.zero);
      final h = r.getFullHeightForCaret(pos) ?? (_fontSize * 1.6);
      return (r.localToGlobal(local), h);
    }
    return null;
  }

  void _bDragHandle(bool isStart, Offset global, double lineHeight) {
    final sel = _psel;
    if (sel == null) return;
    final aim = global + Offset(0, isStart ? lineHeight * 0.5 + 16 : -(lineHeight * 0.5 + 16));
    final w = _wordAt(aim);
    if (w == null) return;
    var (p1, s1, p2, e2) = (sel.p1, sel.s1, sel.p2, sel.e2);
    if (isStart) {
      (p1, s1) = (w.$1, w.$2);
    } else {
      (p2, e2) = (w.$1, w.$3);
    }
    if (p1 > p2 || (p1 == p2 && s1 >= e2)) {
      final t = (p1, s1);
      (p1, s1) = (p2, e2 == 0 ? 0 : e2 - 1);
      (p2, e2) = (t.$1, t.$2 + 1);
    }
    setState(() {
      _magnifierAt = global;
      _psel = (p1: p1, s1: s1, p2: p2, e2: e2);
    });
  }

  /// Each chosen part, as (Tamil? false / English? true, chapter, verse, start, end) in the verse.
  void _forEachChosen(void Function(bool en, int c, int v, int s, int e) f) {
    final sel = _psel;
    if (sel == null) return;
    final ids = _layout.keys.where((id) => id >= sel.p1 && id <= sel.p2).toList()..sort();
    for (final id in ids) {
      final r = _pselIn(id);
      if (r == null) continue;
      final (taS, taE, enS, enE) = _layout[id]!;
      void part(bool en, int a, int b) {
        if (a < 0) return;
        final x = math.max(r.$1, a) - a, y = math.min(r.$2, b) - a;
        if (x < y) f(en, id ~/ 1000, id % 1000, x, y);
      }

      part(false, taS, taE);
      part(true, enS, enE);
    }
  }

  List<String> _versesOf(int c, bool en) => en ? _english![c - 1] : (_tamil?[c - 1] ?? const []);
  List<Highlight> _marksOf(int c, bool en) => (en ? _enMarksAll : _taMarksAll).putIfAbsent(c, () => []);

  List<(int, int, int)> _mirrorIn(int c, bool en, int v, int s, int e) {
    final ta = _versesOf(c, false), eng = _versesOf(c, true);
    if (ta.isEmpty || eng.isEmpty) return const [];
    final align = List<int>.generate(ta.length, (i) => math.min(i, eng.length - 1));
    return mirrorRange(fromTamil: !en, align: align, from: _versesOf(c, en), to: _versesOf(c, !en), p: v, s: s, e: e);
  }

  void _saveChapters(Set<int> chapters) {
    final b = widget.book.number;
    for (final c in chapters) {
      _store.saveHighlights('bible_ta_${b}_$c', _marksOf(c, false));
      _store.saveHighlights('bible_en_${b}_$c', _marksOf(c, true));
    }
  }

  void _bApply(MarkStyle style, [HighlightColor color = HighlightColor.yellow]) {
    final changed = <int>{};
    _forEachChosen((en, c, v, s, e) {
      final on = applyMark(_marksOf(c, en), _versesOf(c, en), v, s, e, style, color);
      for (final r in _mirrorIn(c, en, v, s, e)) {
        applyMark(_marksOf(c, !en), _versesOf(c, !en), r.$1, r.$2, r.$3, style, color, add: on);
      }
      changed.add(c);
    });
    _saveChapters(changed);
    setState(() {
      _psel = null;
      _marksVersion++;
    });
  }

  void _bDelete() {
    final changed = <int>{};
    _forEachChosen((en, c, v, s, e) {
      _marksOf(c, en).removeWhere((h) => h.overlaps(v, s, e));
      for (final r in _mirrorIn(c, en, v, s, e)) {
        _marksOf(c, !en).removeWhere((h) => h.overlaps(r.$1, r.$2, r.$3));
      }
      changed.add(c);
    });
    _saveChapters(changed);
    setState(() {
      _psel = null;
      _marksVersion++;
    });
  }

  bool _chosenHasMarks() {
    var found = false;
    _forEachChosen((en, c, v, s, e) {
      if (_marksOf(c, en).any((h) => h.overlaps(v, s, e))) found = true;
    });
    return found;
  }

  /// "John 3:16" / "John 3:16-18" for the chosen words, and their text.
  (String, String, bool) _chosenText() {
    final parts = <String>[];
    int? c1, v1, c2, v2;
    var en = false;
    _forEachChosen((e, c, v, s, x) {
      final t = _versesOf(c, e)[v].substring(s, x).trim();
      if (t.isNotEmpty) parts.add(t);
      c1 ??= c;
      v1 ??= v;
      c2 = c;
      v2 = v;
      if (parts.length == 1) en = e;
    });
    if (c1 == null) return ('', '', false);
    final ref = c1 == c2
        ? (v1 == v2 ? '$_bookName $c1:${v1! + 1}' : '$_bookName $c1:${v1! + 1}-${v2! + 1}')
        : '$_bookName $c1:${v1! + 1} – $c2:${v2! + 1}';
    return (parts.join(' '), ref, en);
  }

  void _bCopy() {
    final (text, ref, _) = _chosenText();
    Clipboard.setData(ClipboardData(text: '$ref\n$text'));
    setState(() => _psel = null);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_mode == BibleMode.tamil ? 'நகலெடுக்கப்பட்டது' : 'Copied'),
        duration: const Duration(seconds: 1)));
  }

  void _bNote() {
    final (text, ref, _) = _chosenText();
    sendToNotes(context, text, ref);
    setState(() => _psel = null);
  }

  /// The messages that quote the chosen verse(s).
  void _bMessages() {
    final sel = _psel;
    if (sel == null) return;
    final c = sel.p1 ~/ 1000, v = sel.p1 % 1000 + 1;
    final last = sel.p2 ~/ 1000 == c ? sel.p2 % 1000 + 1 : v;
    setState(() => _psel = null);
    showVerseMessages(context,
        book: widget.book.number,
        chapter: c,
        verse: v,
        lastVerse: last,
        bookTamil: widget.book.tamil,
        bookEnglish: widget.book.english,
        english: _mode == BibleMode.english);
  }

  void _bShare() {
    final (text, ref, en) = _chosenText();
    ShareQuote.share(context,
        quote: text, source: '$ref${en ? ' (KJV)' : ''}', style: ts.value.style(context, en ? 'en' : 'ta', Colors.black));
    setState(() => _psel = null);
  }

  Future<void> _bBookmark() async {
    final sel = _psel;
    if (sel == null) return;
    final c = sel.p1 ~/ 1000, v = sel.p1 % 1000;
    final en = _mode == BibleMode.english;
    final verses = _versesOf(c, en);
    final text = v < verses.length ? verses[v] : '';
    final r = await BookmarkStore.instance.add(Bookmark(
      kind: 'bible',
      lang: en ? 'en' : 'ta',
      code: '${widget.book.number}',
      place: c,
      verse: v,
      title: '$_bookName $c:${v + 1}',
      snippet: text.length > 140 ? '${text.substring(0, 140)}…' : text,
      at: DateTime.now(),
    ));
    if (!mounted) return;
    setState(() => _psel = null);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(BookmarkStore.message(r, en)),
      duration: Duration(seconds: r == BookmarkResult.full ? 4 : 1),
    ));
  }

  /// One verse (or part of it) on a page: long press chooses words; a tap lets go of
  /// the chosen words, or shows / hides the bars.
  Widget _biblePiece(PageBlock b, int start, int end) {
    final id = b.paragraph;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (_) => _onPageTap(),
      onLongPressStart: (d) => _bSelectStart(d.globalPosition),
      onLongPressMoveUpdate: (d) => _bSelectMove(d.globalPosition),
      onLongPressEnd: (_) => setState(() => _magnifierAt = null),
      child: Builder(builder: (c) {
        _pieceCtx['$id:$start:$end'] = c;
        return pageText(c, b.span(start, end), b.align, continues: end < b.text.length);
      }),
    );
  }

  /// The handles, magnifier and toolbar for the chosen words.
  List<Widget> _bibleSelection(ThemeData theme) {
    final sel = _psel;
    if (sel == null) {
      _toolbarColours = false;
      return const [];
    }
    final out = <Widget>[];
    final screen = MediaQuery.sizeOf(context);
    final handleColor = theme.colorScheme.primary;
    (Offset, double)? a, b;
    try {
      a = _caret(sel.p1, sel.s1);
      b = _caret(sel.p2, sel.e2, atEnd: true);
    } catch (_) {}
    Widget handle(bool isStart, (Offset, double) at) {
      final (pt, h) = at;
      const knob = 16.0, pad = 14.0;
      return Positioned(
        left: pt.dx - knob / 2 - pad,
        top: (isStart ? pt.dy - knob : pt.dy) - pad,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (d) => _bDragHandle(isStart, d.globalPosition, h),
          onPanEnd: (_) => setState(() => _magnifierAt = null),
          child: Padding(
            padding: const EdgeInsets.all(pad),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isStart) Container(width: knob, height: knob, decoration: BoxDecoration(color: handleColor, shape: BoxShape.circle)),
                Container(width: 2.5, height: h, color: handleColor),
                if (!isStart) Container(width: knob, height: knob, decoration: BoxDecoration(color: handleColor, shape: BoxShape.circle)),
              ],
            ),
          ),
        ),
      );
    }

    if (a != null) out.add(handle(true, a));
    if (b != null) out.add(handle(false, b));
    final mag = _magnifierAt;
    if (mag != null) {
      const d = 104.0;
      out.add(Positioned(
        left: (mag.dx - d / 2).clamp(4.0, screen.width - d - 4),
        top: (mag.dy - d - 46).clamp(4.0, screen.height - d - 4),
        child: const IgnorePointer(
          child: RawMagnifier(
            size: Size(d, d),
            magnificationScale: 1.6,
            focalPointOffset: Offset(0, d / 2 + 40),
            decoration: MagnifierDecoration(
              shape: CircleBorder(side: BorderSide(color: Color(0xFF9E9E9E), width: 1)),
              shadows: [BoxShadow(color: Color(0x55000000), blurRadius: 10, offset: Offset(0, 3))],
            ),
          ),
        ),
      ));
      return out;
    }
    final ta = _mode == BibleMode.tamil;
    String say(String t, String e) => ta ? t : e;
    const barH = 64.0;
    final width = math.min(screen.width - 24, 420.0);
    double top;
    if (a != null && a.$1.dy - barH - 12 > 40) {
      top = a.$1.dy - barH - 12;
    } else if (b != null) {
      top = math.min(b.$1.dy + b.$2 + 26, screen.height - barH - 24);
    } else {
      top = screen.height - barH - 40;
    }
    Widget tool(IconData icon, String label, VoidCallback onTap) => InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: Colors.white, size: 22),
                const SizedBox(height: 3),
                Text(label, style: const TextStyle(color: Colors.white, fontSize: 11)),
              ],
            ),
          ),
        );
    Widget colour(HighlightColor c) => InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _bApply(MarkStyle.color, c),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(width: 24, height: 24, decoration: BoxDecoration(color: c.dot, shape: BoxShape.circle)),
                const SizedBox(height: 3),
                Text(c.label, style: const TextStyle(color: Colors.white, fontSize: 11)),
              ],
            ),
          ),
        );
    final items = _toolbarColours
        ? <Widget>[
            IconButton(
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              onPressed: () => setState(() => _toolbarColours = false),
            ),
            for (final c in HighlightColor.offered) colour(c),
          ]
        : <Widget>[
            if (_chosenHasMarks()) tool(Icons.delete_outline, say('நீக்கு', 'Delete'), _bDelete),
            tool(Icons.circle, say('ஹைலைட்', 'Highlight'), () => setState(() => _toolbarColours = true)),
            tool(Icons.format_bold, say('தடித்த', 'Bold'), () => _bApply(MarkStyle.bold)),
            tool(Icons.note_add_outlined, say('குறிப்பு', 'Note'), _bNote),
            tool(Icons.copy, say('நகல்', 'Copy'), _bCopy),
            tool(Icons.bookmark_add_outlined, say('புக்மார்க்', 'Bookmark'), _bBookmark),
            tool(Icons.share_outlined, say('பகிர்', 'Share'), _bShare),
            tool(Icons.forum_outlined, say('செய்திகள்', 'Messages'), _bMessages),
          ];
    out.add(Positioned(
      left: (screen.width - width) / 2,
      top: top,
      width: width,
      child: Material(
        color: const Color(0xFF222222),
        elevation: 8,
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          height: barH,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            children: [for (final w in items) Center(child: w)],
          ),
        ),
      ),
    ));
    return out;
  }

  Widget _buildPages(BuildContext context, AppBar bar, Widget? chapterButtons) {
    final theme = Theme.of(context);
    final textColor = ts.value.textColor(context, theme.colorScheme.onSurface);
    final base = ts.value.style(context, _mode == BibleMode.english ? 'en' : 'ta', textColor, fontSize: _fontSize);
    final inset = MediaQuery.viewPaddingOf(context).top;
    if (inset > _topInset) _topInset = inset; // (kept, so the pages never move)
    final barH = MediaQuery.paddingOf(context).top +
        kToolbarHeight +
        (appProfile.englishOnly ? 0 : 52);
    final start = widget.initialVerse != null && widget.initialVerse! > 0
        ? _chapter * 1000 + widget.initialVerse! - 1
        : _chapter * 1000;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: PageReader(
              key: _reader,
              blocks: _pageBlocks(base, theme.colorScheme.primary),
              padding: EdgeInsets.fromLTRB(22, _topInset + 20, 22, 36),
              initialParagraph: start,
              sideways: true,
              animate: pageMode.value.animate,
              background: theme.scaffoldBackgroundColor,
              onTap: _onPageTap,
              onPage: _onPagesMoved,
              pieceBuilder: _biblePiece,
              swipeEnabled: _psel == null,
            ),
          ),
          // Book, chapter and page at the bottom while reading full screen.
          if (!_bars && _pageCount > 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: IgnorePointer(
                child: Text(
                  '$_bookName $_chapter  ·  ${_pageNo + 1} / $_pageCount',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: textColor.withValues(alpha: 0.55)),
                ),
              ),
            ),
          // Tap: the page shrinks into the row of pages (as in the Messages).
          if (_bars) Positioned.fill(child: _pageView(theme, barH, chapterButtons)),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            left: 0,
            right: 0,
            top: _bars ? 0 : -barH - 4,
            height: barH,
            child: bar,
          ),
          // Chosen words (long press): handles, magnifier and the toolbar above them.
          ..._bibleSelection(theme),
        ],
      ),
    );
  }

  /// The small "Back to …" card: a picture of that page; tap to go back to it.
  Widget _backCard(ThemeData theme, PageReaderState st, int page, Size size) {
    final en = _mode != BibleMode.tamil;
    const w = 74.0;
    final h = size.height > 0 ? w * size.height / size.width : 120.0;
    return GestureDetector(
      onTap: () {
        if (page == _flipStart && _flipPage != _flipStart) {
          // Still choosing: show that page in the row again.
          _flipView?.animateToPage(page, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
        } else {
          _backPage = null;
          _closePageView(page: page);
        }
      },
      child: Container(
        width: w,
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          border: Border.all(color: theme.colorScheme.onSurface, width: 1.5),
          boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 8)],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: w,
              height: h * 0.62,
              child: ClipRect(
                child: FittedBox(
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    width: size.width,
                    height: size.height,
                    child: IgnorePointer(child: st.buildPage(page, plain: true)),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Text(
                en ? 'Back to ${page + 1}' : 'பக்கம் ${page + 1}-க்கு',
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The row of pages (as in the Messages, without the bookmark ribbon): the page
  /// shrinks and its neighbours show beside it; tap one to read it. Below: the chapter
  /// buttons and a slider over all the pages of the book.
  Widget _pageView(ThemeData theme, double barHeight, Widget? chapterButtons) {
    final st = _reader.currentState;
    final ctrl = _flipView;
    if (st == null || ctrl == null || _pageCount == 0) return const SizedBox.shrink();
    final size = st.pageSize;
    final en = _mode != BibleMode.tamil;
    final count = _pageCount;
    final label = en ? 'Page ${_flipPage + 1} of $count' : 'பக்கம் ${_flipPage + 1} / $count';
    // Moved away in this view: back to where it opened; else the page read before a jump.
    final int? back = _flipPage != _flipStart
        ? _flipStart
        : (_backPage != null && _backPage != _pageNo && _backPage! < count ? _backPage : null);
    final dark = theme.brightness == Brightness.dark;
    final around = Color.lerp(theme.scaffoldBackgroundColor, dark ? Colors.white : Colors.black, 0.10)!;
    return GestureDetector(
      // Tap beside the pages: back to the page that was open.
      onTap: _closePageView,
      child: Container(
        color: around,
        child: Column(
          children: [
            SizedBox(height: barHeight),
            Expanded(
              child: Stack(
                children: [
                  // Opening: the page shrinks from full size into the row of pages.
                  Positioned.fill(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      builder: (context, t, child) => Transform.scale(scale: 1.45 - 0.45 * t, child: child),
                      child: PageView.builder(
                        controller: ctrl,
                        itemCount: count,
                        onPageChanged: (i) => setState(() => _flipPage = i),
                        itemBuilder: (_, i) => Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
                          child: Center(
                            child: AspectRatio(
                              aspectRatio: size.height > 0 ? size.width / size.height : 0.5,
                              child: GestureDetector(
                                onTap: () => _closePageView(page: i), // open this page
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: theme.scaffoldBackgroundColor,
                                    borderRadius: BorderRadius.circular(6),
                                    border: i == _pageNo
                                        ? Border.all(color: theme.colorScheme.primary, width: 2)
                                        : null,
                                    boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 10)],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: FittedBox(
                                      fit: BoxFit.contain,
                                      child: SizedBox(
                                        width: size.width,
                                        height: size.height,
                                        child: IgnorePointer(child: st.buildPage(i, plain: true)),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // "Back to …": the page you came from.
                  if (back != null)
                    Positioned(left: 12, bottom: 10, child: _backCard(theme, st, back, size)),
                ],
              ),
            ),
            Material(
              color: theme.scaffoldBackgroundColor,
              elevation: 6,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (chapterButtons != null) MediaQuery.removePadding(
                      context: context,
                      removeBottom: true,
                      child: chapterButtons,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                      child: Row(
                        children: [
                          Text(label, style: theme.textTheme.bodySmall),
                          Expanded(
                            child: count < 2
                                ? const SizedBox(height: 48)
                                : Slider(
                                    value: _flipPage.toDouble().clamp(0, count - 1),
                                    min: 0,
                                    max: (count - 1).toDouble(),
                                    onChanged: (v) {
                                      setState(() => _flipPage = v.round());
                                      ctrl.jumpToPage(v.round());
                                    },
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The top bar: book and chapter (tap to pick a chapter), Messages, ⋮, Tamil / English.
  AppBar _bar(int total) {
    return AppBar(
        // The book being read (always shown: a long name gets a little smaller) and
        // chapter ▾. The books open from ☰ in front of தமிழ் | English | Both.
        titleSpacing: 0,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (appProfile.englishOnly)
              IconButton(
                tooltip: 'Books',
                icon: Icon(Icons.toc, color: Theme.of(context).colorScheme.primary),
                onPressed: _pickBook,
              ),
            Flexible(
              child: InkWell(
                onTap: _pickBook,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(_bookName, maxLines: 1),
                ),
              ),
            ),
            InkWell(
              onTap: total > 1 ? _pickChapter : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(' $_chapter'),
                  if (total > 1) const Icon(Icons.arrow_drop_down),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.manage_search),
            tooltip: _mode == BibleMode.tamil ? 'வேதாகமத் தேடல்' : 'Search the Bible',
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const BibleSearchScreen())),
          ),
          const GoToMessagesButton(),
          // அ (Tamil) / T (English): font, size, page colour, layout — shows at once.
          IconButton(
            tooltip: _mode == BibleMode.tamil ? 'எழுத்து' : 'Text',
            icon: Text(_mode == BibleMode.tamil ? 'அ' : 'T',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            onPressed: () => showReadingPanel(context, lang: _mode == BibleMode.tamil ? 'ta' : 'en'),
          ),
          MoreMenu(
            bible: true, // Tamil tab → Tamil menu; English or Both → English
            onPdf: _savePdf,
            // Opens this chapter in the top half; main menu below.
            splitTop: (_) => BibleReaderScreen(book: widget.book, initialChapter: _chapter),
          ),
        ],
        bottom: appProfile.englishOnly
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(52),
                child: BibleModeSwitch(
                  leading: IconButton(
                    tooltip: _mode == BibleMode.tamil ? 'புத்தகங்கள்' : 'Books',
                    icon: Icon(Icons.toc, color: Theme.of(context).colorScheme.primary),
                    onPressed: _pickBook,
                  ),
                ),
              ),
      );
  }

  /// Previous / next chapter at the bottom.
  Widget? _chapterButtons(ThemeData theme, int total) {
    return total <= 1
          ? null
          : SafeArea(
              top: false, // (it made a big empty space above the buttons in the page view)
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    TextButton.icon(
                      onPressed: _chapter > 1 ? () => _goTo(_chapter - 1) : null,
                      icon: const Icon(Icons.chevron_left),
                      label: Text(_mode == BibleMode.english ? 'Previous' : 'முந்தைய'),
                    ),
                    const Spacer(),
                    Text('$_chapter / $total', style: theme.textTheme.bodyMedium),
                    const Spacer(),
                    TextButton(
                      onPressed: _chapter < total ? () => _goTo(_chapter + 1) : null,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_mode == BibleMode.english ? 'Next' : 'அடுத்து'),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textColor = ts.value.textColor(context, theme.colorScheme.onSurface);
    final numberColor = theme.colorScheme.primary;
    final total = widget.book.chapterCount;
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncSystemBars());
    if (_inPages && _ready) return _buildPages(context, _bar(total), _chapterButtons(theme, total));

    return Scaffold(
      appBar: _bar(total),
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : PageView.builder(
              controller: _pages,
              itemCount: total,
              onPageChanged: (i) {
                setState(() => _chapter = i + 1);
                _remember();
                // Read along: the other half turns to the same chapter.
                final half = _half;
                if (half != null && !_followingChapter) ReadAlong.instance.moved(half, (i + 1) * 1000, 0);
              },
              itemBuilder: (_, i) => _ChapterPage(
                key: _pageKeys.putIfAbsent(i + 1, () => GlobalKey<_ChapterPageState>()),
                book: widget.book.number,
                bookTamil: widget.book.tamil,
                bookEnglish: widget.book.english,
                chapter: i + 1,
                title: '$_bookName ${i + 1}',
                tamil: _tamil != null && i < _tamil!.length ? _tamil![i] : const [],
                english: i < _english!.length ? _english![i] : const [],
                showTamil: _mode != BibleMode.english,
                showEnglish: _mode != BibleMode.tamil,
                split: false,
                fontSize: _fontSize,
                textColor: textColor,
                numberColor: numberColor,
                onUserScroll: _half == null
                    ? null
                    : (v, f) => ReadAlong.instance.moved(_half!, (i + 1) * 1000 + v, f),
              ),
            ),
      bottomNavigationBar: _chapterButtons(Theme.of(context), total),
    );
  }
}

/// One chapter: title + numbered verses (Tamil, English, or both), with its own scroll bar.
/// Tap a line to choose it (tap more lines to stretch the choice), then colour, bold or
/// underline it. Marks are copied to the same verse in the other language.
class _ChapterPage extends StatefulWidget {
  const _ChapterPage({
    super.key,
    required this.book,
    required this.bookTamil,
    required this.bookEnglish,
    required this.chapter,
    required this.title,
    required this.tamil,
    required this.english,
    required this.showTamil,
    required this.showEnglish,
    required this.split,
    required this.fontSize,
    required this.textColor,
    required this.numberColor,
    this.onUserScroll,
  });

  final int book;
  final String bookTamil;
  final String bookEnglish;
  final int chapter;
  final String title;
  final List<String> tamil;
  final List<String> english;
  final bool showTamil;
  final bool showEnglish;
  final bool split; // in "Both": split view instead of verse-under-verse
  final double fontSize;
  final Color textColor;
  final Color numberColor;
  final void Function(int verse, double fraction)? onUserScroll; // read along

  @override
  State<_ChapterPage> createState() => _ChapterPageState();
}

class _ChapterPageState extends State<_ChapterPage> {
  final _scroll = ScrollController();
  final _store = ReaderStore();
  List<Highlight> _taMarks = [];
  List<Highlight> _enMarks = [];

  // Chosen lines: language, from verse v1 char s1 to verse v2 char e2 (verses 0-based).
  ({bool en, int v1, int s1, int v2, int e2})? _sel;

  String get _taKey => 'bible_ta_${widget.book}_${widget.chapter}';
  String get _enKey => 'bible_en_${widget.book}_${widget.chapter}';

  @override
  void initState() {
    super.initState();
    _loadMarks();
    VerseRefs.instance.quotedVerses(_linkLangs, widget.book).then((q) {
      final mine = q.where((id) => id ~/ 1000 == widget.chapter).map((id) => id % 1000).toSet();
      if (mounted && mine.isNotEmpty) setState(() => _quoted = mine);
    });
    HighlightEvents.instance.addListener(_onHighlightsDeleted);
    for (final c in [_scroll, _scrollTa, _scrollEn]) {
      c.addListener(_trackProgress);
    }
  }

  /// How far down the chapter the reader has seen (the bottom of the screen), for the
  /// progress lines in the book list and chapter grid. A chapter that fits on one
  /// screen counts as read when it is shown.
  void _trackProgress() {
    if (!mounted) return;
    var best = 0.0;
    for (final c in [_scroll, _scrollTa, _scrollEn]) {
      if (!c.hasClients) continue;
      final pos = c.position;
      final total = pos.maxScrollExtent + pos.viewportDimension;
      if (total <= 0) continue;
      final f = pos.maxScrollExtent <= 0 ? 1.0 : (pos.pixels + pos.viewportDimension) / total;
      if (f > best) best = f;
    }
    if (best > 0) BibleProgress.instance.update(widget.book, widget.chapter, best);
  }

  void _onHighlightsDeleted() {
    final id = HighlightEvents.instance.last;
    if (id == _taKey || id == _enKey) _loadMarks();
  }

  Future<void> _loadMarks() async {
    final ta = await _store.loadHighlights(_taKey);
    final en = await _store.loadHighlights(_enKey);
    if (mounted) {
      setState(() {
        _taMarks = ta;
        _enMarks = en;
      });
    }
  }

  /// Verses of this chapter that messages quote (a 🔗 after each).
  Set<int> _quoted = const {};
  final Map<int, TapGestureRecognizer> _linkTaps = {};

  TapGestureRecognizer _linkTap(int verse) => _linkTaps.putIfAbsent(
      verse,
      () => TapGestureRecognizer()
        ..onTap = () => showVerseMessages(context,
            book: widget.book,
            chapter: widget.chapter,
            verse: verse,
            bookTamil: widget.bookTamil,
            bookEnglish: widget.bookEnglish,
            english: !widget.showTamil));

  @override
  void dispose() {
    for (final t in _linkTaps.values) {
      t.dispose();
    }
    HighlightEvents.instance.removeListener(_onHighlightsDeleted);
    _scroll.dispose();
    _scrollTa.dispose();
    _scrollEn.dispose();
    super.dispose();
  }

  List<String> _texts(bool en) => en ? widget.english : widget.tamil;
  List<Highlight> _marks(bool en) => en ? _enMarks : _taMarks;

  void _save() {
    _store.saveHighlights(_taKey, _taMarks);
    _store.saveHighlights(_enKey, _enMarks);
  }

  // ---------------- choosing lines ----------------

  (int, int)? _selIn(bool en, int v) {
    final sel = _sel;
    if (sel == null || sel.en != en || v < sel.v1 || v > sel.v2) return null;
    final text = _texts(en)[v];
    final s = v == sel.v1 ? sel.s1 : 0;
    final e = v == sel.v2 ? sel.e2 : text.length;
    return e > s ? (s, e) : null;
  }

  void _forEachSelected(void Function(bool en, int v, int s, int e) action) {
    final sel = _sel;
    if (sel == null) return;
    for (var v = sel.v1; v <= sel.v2; v++) {
      final r = _selIn(sel.en, v);
      if (r != null) action(sel.en, v, r.$1, r.$2);
    }
  }

  void _onTap(bool en, int v, int offset) {
    final cur = _sel;
    final inside = _selIn(en, v);
    if (inside != null && offset >= inside.$1 && offset < inside.$2) {
      setState(() => _sel = null);
      return;
    }
    final c = clauseAtOffset(_texts(en)[v], offset);
    if (c == null) return;
    if (cur == null || cur.en != en) {
      setState(() => _sel = (en: en, v1: v, s1: c.$1, v2: v, e2: c.$2));
      return;
    }
    final before = v < cur.v1 || (v == cur.v1 && c.$1 < cur.s1);
    final after = v > cur.v2 || (v == cur.v2 && c.$2 > cur.e2);
    setState(() => _sel = (
          en: en,
          v1: before ? v : cur.v1,
          s1: before ? c.$1 : cur.s1,
          v2: after ? v : cur.v2,
          e2: after ? c.$2 : cur.e2,
        ));
  }

  /// The same verse in the other language, same share of its lines.
  List<(int, int, int)> _mirror(bool en, int v, int s, int e) {
    final ta = widget.tamil, eng = widget.english;
    if (ta.isEmpty || eng.isEmpty) return const [];
    final align = List<int>.generate(ta.length, (i) => math.min(i, eng.length - 1));
    return mirrorRange(
      fromTamil: !en,
      align: align,
      from: _texts(en),
      to: _texts(!en),
      p: v,
      s: s,
      e: e,
    );
  }

  void _apply(MarkStyle style, [HighlightColor color = HighlightColor.yellow]) {
    setState(() {
      _forEachSelected((en, v, s, e) {
        final on = applyMark(_marks(en), _texts(en), v, s, e, style, color);
        for (final r in _mirror(en, v, s, e)) {
          applyMark(_marks(!en), _texts(!en), r.$1, r.$2, r.$3, style, color, add: on);
        }
      });
      _sel = null;
    });
    _save();
  }

  void _clear() {
    setState(() {
      _forEachSelected((en, v, s, e) {
        _marks(en).removeWhere((h) => h.overlaps(v, s, e));
        for (final r in _mirror(en, v, s, e)) {
          _marks(!en).removeWhere((h) => h.overlaps(r.$1, r.$2, r.$3));
        }
      });
      _sel = null;
    });
    _save();
  }

  /// 📝 Adds the chosen verses to the prepared note, e.g. "Genesis 1:1-3".
  void _sendToNotes() {
    final sel = _sel;
    if (sel == null) return;
    final parts = <String>[];
    _forEachSelected((en, v, s, e) {
      final t = _texts(en)[v].substring(s, e).trim();
      parts.add(sel.v1 == sel.v2 ? t : '${v + 1} $t');
    });
    final name = sel.en ? widget.bookEnglish : widget.bookTamil;
    final verses = sel.v1 == sel.v2 ? '${sel.v1 + 1}' : '${sel.v1 + 1}-${sel.v2 + 1}';
    sendToNotes(context, parts.join(' '), '$name ${widget.chapter}:$verses');
    setState(() => _sel = null);
  }

  /// 🔖 Bookmarks the first chosen verse.
  Future<void> _bookmark() async {
    final sel = _sel;
    if (sel == null) return;
    final name = sel.en ? widget.bookEnglish : widget.bookTamil;
    final text = _texts(sel.en)[sel.v1];
    final added = await BookmarkStore.instance.add(Bookmark(
      kind: 'bible',
      lang: sel.en ? 'en' : 'ta',
      code: '${widget.book}',
      place: widget.chapter,
      verse: sel.v1,
      title: '$name ${widget.chapter}:${sel.v1 + 1}',
      snippet: text.length > 140 ? '${text.substring(0, 140)}…' : text,
      at: DateTime.now(),
    ));
    if (!mounted) return;
    setState(() => _sel = null);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(BookmarkStore.message(added, sel.en)),
      duration: Duration(seconds: added == BookmarkResult.full ? 4 : 1),
    ));
  }

  /// Shares the chosen verses as a picture.
  /// The messages that quote the chosen verse(s).
  void _messages() {
    final sel = _sel;
    if (sel == null) return;
    setState(() => _sel = null);
    showVerseMessages(context,
        book: widget.book,
        chapter: widget.chapter,
        verse: sel.v1 + 1,
        lastVerse: sel.v2 + 1,
        bookTamil: widget.bookTamil,
        bookEnglish: widget.bookEnglish,
        english: sel.en);
  }

  void _share() {
    final sel = _sel;
    if (sel == null) return;
    final parts = <String>[];
    _forEachSelected((en, v, s, e) => parts.add(_texts(en)[v].substring(s, e).trim()));
    final name = sel.en ? widget.bookEnglish : widget.bookTamil;
    final verses = sel.v1 == sel.v2 ? '${sel.v1 + 1}' : '${sel.v1 + 1}-${sel.v2 + 1}';
    final ts = TextSettingsController.of(context).value;
    ShareQuote.share(
      context,
      quote: parts.join(' '),
      source: '$name ${widget.chapter}:$verses${sel.en ? ' (KJV)' : ''}',
      style: ts.style(context, sel.en ? 'en' : 'ta', Colors.black),
    );
    setState(() => _sel = null);
  }

  void _copy() {
    final parts = <String>[];
    _forEachSelected((en, v, s, e) => parts.add('${v + 1}  ${_texts(en)[v].substring(s, e)}'));
    Clipboard.setData(ClipboardData(text: '${widget.title}\n${parts.join('\n')}'));
    setState(() => _sel = null);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)),
    );
  }

  // ---------------- layout ----------------

  /// One verse. [onlyEnglish]: in the split view, show just one language (true = English).
  Widget _verse(int i, {bool? onlyEnglish}) {
    final v = i - 1;
    final showTa = onlyEnglish != true && widget.showTamil && v < widget.tamil.length;
    final showEn = onlyEnglish != false && widget.showEnglish && v < widget.english.length;
    final both = showTa && showEn;
    final chosenColor = Theme.of(context).colorScheme.primary.withValues(alpha: 0.25);
    final englishColor = both ? widget.textColor.withValues(alpha: 0.75) : widget.textColor;

    final numberText = '$i  ';
    final children = <InlineSpan>[
      TextSpan(
        text: numberText,
        style: TextStyle(
            fontSize: widget.fontSize * 0.75, fontWeight: FontWeight.bold, color: widget.numberColor),
      ),
    ];
    final taStart = numberText.length;
    final taEnd = showTa ? taStart + widget.tamil[v].length : taStart;
    if (showTa) {
      children.add(TextSpan(
        style: TextStyle(
            fontFamily: TextSettingsController.of(context).value.family('ta'),
            fontFamilyFallback: TextSettingsController.of(context).value.fallback('ta'),
            fontStyle: TextSettingsController.of(context).value.fontStyle('ta')),
        children: markedSpans(widget.tamil[v], _taMarks.where((h) => h.paragraph == v),
            chosen: _selIn(false, v), chosenColor: chosenColor),
      ));
    }
    if (both) children.add(const TextSpan(text: '\n'));
    final enStart = both ? taEnd + 1 : taStart;
    if (showEn) {
      children.add(TextSpan(
        style: TextStyle(
          fontSize: both ? widget.fontSize * 0.9 : null,
          fontStyle: both ? FontStyle.italic : TextSettingsController.of(context).value.fontStyle('en'),
          color: both ? englishColor : null,
          fontFamily: TextSettingsController.of(context).value.family('en'),
          fontFamilyFallback: TextSettingsController.of(context).value.fallback('en'),
        ),
        children: markedSpans(widget.english[v], _enMarks.where((h) => h.paragraph == v),
            chosen: _selIn(true, v), chosenColor: chosenColor),
      ));
    }
    if (_verseLinks && _quoted.contains(i) && onlyEnglish != false) {
      children.addAll(verseLinkSpans(_linkTap(i), widget.numberColor, widget.fontSize * 0.85));
    }

    final key = _textKeys.putIfAbsent('$onlyEnglish-$v', () => GlobalKey());

    // Which language and character is at a touch point.
    (bool, int) at(Offset local) {
      final box = key.currentContext?.findRenderObject();
      final off = box is RenderParagraph ? box.getPositionForOffset(local).offset : 0;
      if (showTa && off >= taStart && off <= taEnd) {
        return (false, math.max(0, math.min(off - taStart, widget.tamil[v].length - 1)));
      }
      if (showEn && off >= enStart) {
        return (true, math.max(0, math.min(off - enStart, widget.english[v].length - 1)));
      }
      return (!showTa, 0); // the verse number
    }

    return Padding(
      key: onlyEnglish == null
          ? _verseKeys.putIfAbsent(v, () => GlobalKey())
          : _paneKeys[onlyEnglish]!.putIfAbsent(v, () => GlobalKey()),
      padding: EdgeInsets.only(bottom: both ? 18 : 12),
      // Long press = choose the line (the highlight / bold bar appears); with lines chosen,
      // long press more lines to stretch the choice. A tap lets go of the chosen lines.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          if (_sel != null) setState(() => _sel = null);
        },
        onLongPressStart: (d) {
          final (en, off) = at(d.localPosition);
          HapticFeedback.selectionClick();
          _onTap(en, v, off);
        },
        // Highlights look drawn with a marker pen.
        child: MarkerText(
          span: TextSpan(
            style: TextStyle(fontSize: widget.fontSize, height: 1.6, color: widget.textColor),
            children: children,
          ),
          builder: (s) => Text.rich(key: key, s),
        ),
      ),
    );
  }

  final Map<String, GlobalKey> _textKeys = {};

  // ---------------- read along (split view) ----------------

  final Map<int, GlobalKey> _verseKeys = {};
  bool _userScrolling = false;
  bool _jumpingTo = false;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || widget.onUserScroll == null) return false;
    if (n is UserScrollNotification) {
      _userScrolling = n.direction != ScrollDirection.idle;
    } else if (n is ScrollStartNotification && n.dragDetails != null) {
      _userScrolling = true;
    }
    if (n is ScrollUpdateNotification && _userScrolling && !_jumpingTo) {
      final (v, f) = _topVerse();
      widget.onUserScroll!(v, f);
    }
    return false;
  }

  /// The verse at the top (0-based) and how far into it.
  (int, double) _topVerse() {
    if (!_scroll.hasClients) return (0, 0);
    final viewport = _scroll.position.context.storageContext.findRenderObject();
    if (viewport is! RenderBox) return (0, 0);
    final top = viewport.localToGlobal(Offset.zero).dy;
    final verses = _verseKeys.keys.toList()..sort();
    for (final v in verses) {
      final box = _verseKeys[v]!.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final boxTop = box.localToGlobal(Offset.zero).dy;
      if (boxTop + box.size.height > top) {
        return (v, box.size.height <= 0 ? 0 : ((top - boxTop) / box.size.height).clamp(0.0, 1.0));
      }
    }
    return (0, 0);
  }

  /// Scrolls so that verse [v] (at [fraction]) is at the top.
  void followVerse(int v, double fraction) {
    if (_userScrolling || !_scroll.hasClients || _verseKeys.isEmpty) return;
    final last = _verseKeys.keys.reduce(math.max);
    final box = _verseKeys[math.min(v, last)]?.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    final start = viewport.getOffsetToReveal(box, 0).offset;
    final target = (start + fraction * box.size.height)
        .clamp(_scroll.position.minScrollExtent, _scroll.position.maxScrollExtent);
    _jumpingTo = true;
    _scroll.jumpTo(target);
    _jumpingTo = false;
  }

  // ---------------- split view: Tamil above, English below ----------------

  final _scrollTa = ScrollController();
  final _scrollEn = ScrollController();
  final Map<bool, Map<int, GlobalKey>> _paneKeys = {false: {}, true: {}};
  final Map<bool, bool> _dragging = {false: false, true: false};
  bool _jumping = false;

  ScrollController _paneScroll(bool en) => en ? _scrollEn : _scrollTa;

  bool _onPaneScroll(bool en, ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is UserScrollNotification) {
      _dragging[en] = n.direction != ScrollDirection.idle;
    } else if (n is ScrollStartNotification && n.dragDetails != null) {
      _dragging[en] = true;
    }
    if (n is ScrollUpdateNotification && _dragging[en]! && !_jumping) {
      final (v, f) = _paneTop(en);
      _paneFollow(!en, v, f);
    }
    return false;
  }

  /// The verse at the top of a half, and how far into it (0..1).
  (int, double) _paneTop(bool en) {
    final c = _paneScroll(en);
    if (!c.hasClients) return (0, 0);
    final viewport = c.position.context.storageContext.findRenderObject();
    if (viewport is! RenderBox) return (0, 0);
    final top = viewport.localToGlobal(Offset.zero).dy;
    final keys = _paneKeys[en]!;
    final verses = keys.keys.toList()..sort();
    for (final v in verses) {
      final box = keys[v]!.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final boxTop = box.localToGlobal(Offset.zero).dy;
      if (boxTop + box.size.height > top) {
        return (v, box.size.height <= 0 ? 0 : ((top - boxTop) / box.size.height).clamp(0.0, 1.0));
      }
    }
    return (0, 0);
  }

  /// Moves a half so that verse [v] (at [fraction]) is at the top.
  void _paneFollow(bool en, int v, double fraction) {
    if (_dragging[en]!) return;
    final c = _paneScroll(en);
    if (!c.hasClients) return;
    final keys = _paneKeys[en]!;
    if (keys.isEmpty) return;
    final last = keys.keys.reduce(math.max);
    final box = keys[math.min(v, last)]?.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    final start = viewport.getOffsetToReveal(box, 0).offset;
    final target = (start + fraction * box.size.height)
        .clamp(c.position.minScrollExtent, c.position.maxScrollExtent);
    _jumping = true;
    c.jumpTo(target);
    _jumping = false;
  }

  Widget _chapterTitle() => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Text(widget.title,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: widget.fontSize + 4, fontWeight: FontWeight.w700, color: widget.textColor)),
      );

  Widget _pane(bool en) {
    final c = _paneScroll(en);
    final count = en ? widget.english.length : widget.tamil.length;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) => _onPaneScroll(en, n),
      child: RawScrollbar(
        controller: c,
        thumbVisibility: true,
        interactive: true,
        thickness: 8,
        minThumbLength: 40,
        radius: const Radius.circular(8),
        crossAxisMargin: 3,
        thumbColor: widget.textColor.withValues(alpha: 0.35),
        child: SingleChildScrollView(
          controller: c,
          padding: EdgeInsets.fromLTRB(20, 10, 24, _sel == null ? 40 : 110),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _chapterTitle(),
              for (var i = 1; i <= count; i++) _verse(i, onlyEnglish: en),
            ],
          ),
        ),
      ),
    );
  }

  /// Long press / double tap: offer to send the chosen verses (or this line) to MyNotes.
  Future<void> _offerNotes(int v, (bool, int) place, Offset global) async {
    final (en, offset) = place;
    if (_selIn(en, v) == null) {
      final c = clauseAtOffset(_texts(en)[v], offset);
      if (c == null) return;
      setState(() => _sel = (en: en, v1: v, s1: c.$1, v2: v, e2: c.$2));
    }
    final size = MediaQuery.of(context).size;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(global.dx, global.dy, size.width - global.dx, size.height - global.dy),
      items: const [
        PopupMenuItem(
          value: 'notes',
          child: ListTile(
            leading: Icon(Icons.note_add_outlined),
            title: Tr('குறிப்பில் சேர் / Send to notes'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ],
    );
    if (choice == 'notes') _sendToNotes();
  }

  @override
  Widget build(BuildContext context) {
    // Count what is on the screen as soon as the chapter is shown.
    WidgetsBinding.instance.addPostFrameCallback((_) => _trackProgress());
    final count = math.max(
      widget.showTamil ? widget.tamil.length : 0,
      widget.showEnglish ? widget.english.length : 0,
    );

    final split = widget.showTamil && widget.showEnglish && widget.split;
    return Stack(
      children: [
        if (split)
          Column(
            children: [
              Expanded(child: _pane(false)),
              Container(height: 7, color: widget.numberColor.withValues(alpha: 0.55)),
              Expanded(child: _pane(true)),
            ],
          )
        else
        NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: RawScrollbar(
            controller: _scroll,
            thumbVisibility: true,
            interactive: true,
            thickness: 8,
            minThumbLength: 56,
            radius: const Radius.circular(8),
            crossAxisMargin: 3,
            thumbColor: widget.textColor.withValues(alpha: 0.35),
            child: SingleChildScrollView(
              controller: _scroll,
              padding: EdgeInsets.fromLTRB(20, 12, 24, _sel == null ? 48 : 110),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _chapterTitle(),
                  for (var i = 1; i <= count; i++) _verse(i),
                ],
              ),
            ),
          ),
        ),
        if (_sel != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: MarkBar(
              onColor: (c) => _apply(MarkStyle.color, c),
              onBold: () => _apply(MarkStyle.bold),
              onCopy: _copy,
              onSendToNotes: _sendToNotes,
              onBookmark: _bookmark,
              onShare: _share,
              onMessages: _messages,
              onClear: _clear,
              onClose: () => setState(() => _sel = null),
            ),
          ),
      ],
    );
  }
}
