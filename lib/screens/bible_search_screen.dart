import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/bible.dart';
import '../data/library.dart';
import '../data/profile.dart';
import '../data/search_db.dart';
import 'bible_reader_screen.dart';
import 'search_screen.dart' show SearchOptionsRow, SearchHistoryList;

/// Word / verse search in the Bible, instant like the message search (its own index,
/// downloaded with the Bible).
///  * One word: the words that start with it, with how often each is used.
///  * More words: the verses that have them together, while typing.
/// Opened from a chapter ([book], [chapter]): it can also search in that book only.
class BibleSearchScreen extends StatefulWidget {
  const BibleSearchScreen({super.key, this.book, this.chapter});
  final BibleBookInfo? book;
  final int? chapter;

  @override
  State<BibleSearchScreen> createState() => _BibleSearchScreenState();
}

class _BibleSearchScreenState extends State<BibleSearchScreen> {
  final _controller = TextEditingController();
  // The language of the Bible tab chosen before (தமிழ் / English / Both: Tamil).
  late final String _lang =
      appProfile.englishOnly || bibleMode.value == BibleMode.english ? 'en' : 'ta';
  bool get _en => _lang == 'en';

  Map<int, BibleBookInfo> _books = {};
  List<(int, int, int)> _hits = [];
  List<WordHit> _words = const [];
  bool _showWords = false;
  String _lastQuery = '';
  // Search only in the book it was opened from.
  bool _inChapter = false;
  bool get _canChapter => widget.book != null;

  static const _max = 2000;
  List<String> _history = [];
  bool _showHistory = false;
  bool get _all => searchAllWords.value;

  Future<void> _loadHistory() async {
    final h = await SearchHistory.load();
    if (mounted) setState(() => _history = h);
  }

  void _remember() => SearchHistory.add(_controller.text).then((_) => _loadHistory());

  void _useHistory(String q) {
    _controller.text = q;
    _controller.selection = TextSelection.collapsed(offset: q.length);
    FocusScope.of(context).unfocus();
    setState(() => _showHistory = false);
    _run(prefix: false);
  }

  @override
  void initState() {
    super.initState();
    SearchDb.instance.init().then((_) => mounted ? setState(() {}) : null);
    Bible.instance.books().then((list) {
      if (mounted) setState(() => _books = {for (final b in list) b.number: b});
    });
    _loadHistory();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _clear() {
    _hits = [];
    _words = const [];
    _showWords = false;
    _lastQuery = '';
  }

  void _onChanged(String text) {
    if (text.trim().isEmpty) {
      setState(_clear);
      return;
    }
    if (_showHistory) setState(() => _showHistory = false);
    final words = searchWords(text);
    // One word: the words that start with it (in the whole Bible); in one book, its verses.
    if (words.length == 1 && !text.endsWith(' ') && !_inChapter) {
      SearchDb.instance.bibleWords(_lang, words.first).then((list) {
        if (!mounted || _controller.text != text) return;
        setState(() {
          _clear();
          _showWords = true;
          _words = list;
        });
      });
      return;
    }
    _run(prefix: !text.endsWith(' '));
  }

  Future<void> _run({required bool prefix}) async {
    final typed = _controller.text;
    final lang = _lang;
    final chapter = _inChapter;
    final found = await SearchDb.instance.bibleSearch(lang, typed,
        prefix: prefix,
        allWords: _all,
        limit: _max,
        book: chapter ? widget.book!.number : null);
    if (!mounted || typed != _controller.text || lang != _lang || chapter != _inChapter) return;
    setState(() {
      _clear();
      _hits = found;
      _lastQuery = normalizeQuery(typed);
    });
  }

  void _pickWord(String w) {
    _controller.text = w;
    _controller.selection = TextSelection.collapsed(offset: w.length);
    FocusScope.of(context).unfocus();
    _run(prefix: false);
    _remember();
  }

  String _bookName(int n) {
    final b = _books[n];
    if (b == null) return '$n';
    return _en ? b.english : b.tamil;
  }

  /// The verse with the searched words marked.
  Widget _verse((int, int, int) h, TextStyle base) {
    final book = _books[h.$1];
    if (book == null) return const SizedBox.shrink();
    return FutureBuilder<List<List<String>>>(
      future: Bible.instance.chapters(book, _en ? BibleLang.english : BibleLang.tamil),
      builder: (context, snap) {
        final ch = snap.data;
        if (ch == null || h.$2 > ch.length || h.$3 > ch[h.$2 - 1].length) {
          return Text('…', style: base);
        }
        final t = ch[h.$2 - 1][h.$3 - 1];
        final spans = <TextSpan>[];
        var pos = 0;
        for (final (m, len) in matchRanges(t, _lastQuery, allWords: _all, orFirstWord: true)) {
          spans.add(TextSpan(text: t.substring(pos, m)));
          spans.add(TextSpan(
            text: t.substring(m, math.min(t.length, m + len)),
            style: const TextStyle(backgroundColor: Color(0xFFFFB74D), color: Colors.black, fontWeight: FontWeight.bold),
          ));
          pos = math.min(t.length, m + len);
        }
        spans.add(TextSpan(text: t.substring(pos)));
        return Text.rich(TextSpan(style: base, children: spans));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ready = SearchDb.instance.bibleReady(_lang);
    final typed = searchWords(_controller.text);
    final q = typed.isEmpty ? '' : typed.first;

    Widget body;
    if (!ready) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _en
                ? 'Bible search will be ready after its index downloads.\nOpen the app once with internet, then try again.'
                : 'வேதாகமத் தேடல் அதன் குறியீடு பதிவிறக்கம் ஆனபின் தயாராகும்.\nஇணையத்துடன் ஒருமுறை ஆப்பைத் திறந்து, மீண்டும் முயலவும்.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    } else if (_showWords) {
      body = ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          if (_words.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(_en ? 'No word starts with “$q”' : '“$q” என்று தொடங்கும் சொல் இல்லை'),
            ),
          for (final w in _words)
            InkWell(
              onTap: () => _pickWord(w.word),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                child: Row(
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(
                              text: w.word.substring(0, math.min(q.length, w.word.length)),
                              style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
                          TextSpan(text: w.word.substring(math.min(q.length, w.word.length))),
                        ]),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    Text(_en ? '${w.count} hits' : '${w.count} முறை', style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
            ),
        ],
      );
    } else {
      body = ListView.separated(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: _hits.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (_, i) {
          final h = _hits[i];
          return ListTile(
            title: Text('${_bookName(h.$1)} ${h.$2}:${h.$3}',
                style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary)),
            subtitle: _verse(h, theme.textTheme.bodyMedium!.copyWith(height: 1.5)),
            onTap: () {
              _remember();
              final book = _books[h.$1];
              if (book == null) return;
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => BibleReaderScreen(book: book, initialChapter: h.$2, initialVerse: h.$3),
              ));
            },
          );
        },
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(_en ? 'Search the Bible' : 'வேதாகமத் தேடல்')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              controller: _controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
              onSubmitted: (_) {
                _run(prefix: false);
                _remember();
              },
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: _en ? 'Word or verse (e.g. so loved the world)' : 'சொல் அல்லது வசனம் (எ.கா. அன்பு)',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    _controller.clear();
                    setState(_clear);
                  },
                ),
              ),
            ),
          ),
          SearchOptionsRow(
            english: _en,
            allWords: _all,
            historyOpen: _showHistory,
            onHistory: () {
              FocusScope.of(context).unfocus();
              _loadHistory();
              setState(() => _showHistory = !_showHistory);
            },
            onMode: (all) {
              searchAllWords.set(all);
              setState(() {});
              if (_controller.text.trim().isNotEmpty) _onChanged(_controller.text);
            },
          ),
          if (_canChapter)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: true, label: Text(_en ? 'This book' : 'இந்த புஸ்தகம்')),
                  ButtonSegment(value: false, label: Text(_en ? 'All books' : 'எல்லா புஸ்தகங்கள்')),
                ],
                selected: {_inChapter},
                onSelectionChanged: (s) {
                  setState(() => _inChapter = s.first);
                  _onChanged(_controller.text);
                },
              ),
            ),
          if (_lastQuery.isNotEmpty && !_showWords && ready)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${_all ? (_en ? 'All words' : 'எல்லாச் சொற்களும்') : (_en ? 'Exact phrase' : 'சரியான வாக்கியம்')} · ' +
                  (_hits.isEmpty
                      ? (_en ? 'No verses found' : 'வசனம் எதுவும் கிடைக்கவில்லை')
                      : (_en ? '${_hits.length} verses' : '${_hits.length} வசனங்கள்') +
                          (_hits.length >= _max ? '+' : '')),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ),
          Expanded(
            child: ready && (_showHistory || (_controller.text.trim().isEmpty && _history.isNotEmpty))
                ? SearchHistoryList(
                    english: _en,
                    items: _history,
                    onPick: _useHistory,
                    onRemove: (q) => SearchHistory.remove(q).then((_) => _loadHistory()),
                    onClear: () => SearchHistory.clear().then((_) => _loadHistory()),
                  )
                : body,
          ),
        ],
      ),
    );
  }
}
