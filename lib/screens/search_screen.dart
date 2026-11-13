import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/library.dart';
import '../data/search_db.dart';
import '../data/search_index.dart' as slow;
import '../models/message.dart';
import 'reader_screen.dart';
import '../widgets/open_message.dart';

/// Result returned to the reader when a hit in the *same* message is tapped.
class JumpTo {
  final int paragraph;
  final String query;
  const JumpTo(this.paragraph, this.query);
}

/// Word / sentence search, instant like The Table (it uses the search index that is
/// downloaded with the messages — see SearchDb).
///
///  * Typing one word: the words that start with it, with how many times each is used
///    ("g" → god 66709, got, go …). Tap one to see where it is.
///  * Typing more words: the paragraphs that have them together, while typing
///    ("god is goo" → "God is good"), with the number of places.
///
/// Opened from the reader (with [current]) it also offers "This message".
class SearchScreen extends StatefulWidget {
  final MessageInfo? current;
  const SearchScreen({super.key, this.current});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

/// One place found: which message, which paragraph.
class _Hit {
  final MessageInfo info;
  final int paragraph;
  const _Hit(this.info, this.paragraph);
}

class _SearchScreenState extends State<SearchScreen> {
  String get _lang => (widget.current?.lang ?? messageLang.value) == 'en' ? 'en' : 'ta';
  bool get _english => _lang == 'en';

  final _controller = TextEditingController();
  late bool _onlyCurrent = widget.current != null;

  Map<String, MessageInfo> _byCode = {};
  List<_Hit> _hits = [];
  int _total = 0; // paragraphs found (may be more than shown)
  String _lastQuery = ''; // lower-case, for marking the words in the results
  List<WordHit> _words = const [];
  bool _showWords = false;
  bool _searching = false; // the slow search (no index yet / this message) is running
  List<String> _history = [];
  bool _showHistory = false; // the recent searches list (🕘 button)
  bool get _all => searchAllWords.value;
  Timer? _debounce;
  StreamSubscription? _slowSub;

  static const _maxShown = 1000;

  bool get _fast => SearchDb.instance.ready(_lang);

  @override
  void initState() {
    super.initState();
    Library.instance.catalog(lang: _lang).then((list) {
      if (mounted) setState(() => _byCode = {for (final m in list) m.code: m});
    });
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    final h = await SearchHistory.load();
    if (mounted) setState(() => _history = h);
  }

  void _remember() {
    SearchHistory.add(_controller.text).then((_) => _loadHistory());
  }

  void _setMode(bool all) {
    searchAllWords.set(all);
    setState(() {});
    if (_controller.text.trim().isNotEmpty) _onChanged(_controller.text);
  }

  void _useHistory(String q) {
    _controller.text = q;
    _controller.selection = TextSelection.collapsed(offset: q.length);
    FocusScope.of(context).unfocus();
    setState(() => _showHistory = false);
    _run(prefix: false);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _slowSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _clearResults() {
    _slowSub?.cancel();
    _hits = [];
    _total = 0;
    _lastQuery = '';
    _words = const [];
    _showWords = false;
    _searching = false;
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    if (text.trim().isEmpty) {
      setState(_clearResults);
      return;
    }
    if (_showHistory) setState(() => _showHistory = false);
    if (_onlyCurrent || !_fast) {
      // This message only, or no index yet: search after a short pause.
      _debounce = Timer(const Duration(milliseconds: 250), () => _run(prefix: false));
      return;
    }
    final words = searchWords(text);
    final typingLastWord = !text.endsWith(' ');
    if (words.length == 1 && typingLastWord) {
      // One word: the words that start with it (looked up in the background; only the
      // answer for what is typed now is shown).
      SearchDb.instance.words(_lang, words.first).then((list) {
        if (!mounted || _controller.text != text) return;
        setState(() {
          _clearResults();
          _showWords = true;
          _words = list;
        });
      });
      return;
    }
    // More words: the paragraphs that have them together, as you type.
    _run(prefix: typingLastWord);
  }

  /// A word from the list was tapped: the places where that exact word is used.
  void _pickWord(String word) {
    _controller.text = word;
    _controller.selection = TextSelection.collapsed(offset: word.length);
    FocusScope.of(context).unfocus();
    _run(prefix: false);
    _remember();
  }

  Future<void> _run({required bool prefix}) async {
    _debounce?.cancel();
    _slowSub?.cancel();
    final typed = _controller.text;
    final q = normalizeQuery(typed);
    if (q.isEmpty) {
      setState(_clearResults);
      return;
    }
    final current = widget.current;
    if (_onlyCurrent && current != null) {
      // One message: quick enough to look through right here.
      final List<_Hit> hits;
      if (_all) {
        final m = await Library.instance.message(current);
        hits = [
          for (var i = 0; i < m.paragraphs.length; i++)
            if (hasMatch(m.paragraphs[i], typed, allWords: true)) _Hit(current, i),
        ];
      } else {
        final found = await Library.instance.search(typed, only: current, lang: current.lang);
        hits = [for (final h in found) _Hit(h.info, h.paragraph)];
      }
      if (!mounted || typed != _controller.text) return;
      setState(() {
        _clearResults();
        _hits = hits;
        _total = _hits.length;
        _lastQuery = q;
      });
      return;
    }
    if (_fast) {
      // The index: instant.
      final (found, total) =
          await SearchDb.instance.search(_lang, typed, prefix: prefix, allWords: _all, limit: _maxShown);
      if (!mounted || typed != _controller.text) return;
      setState(() {
        _clearResults();
        _hits = [
          for (final h in found)
            if (_byCode[h.code] != null) _Hit(_byCode[h.code]!, h.paragraph),
        ];
        _total = total;
        _lastQuery = q;
      });
      return;
    }
    // No index on the phone yet (before the first publish with it): the slower way.
    setState(() {
      _clearResults();
      _searching = true;
      _lastQuery = q;
    });
    _slowSub = slow.SearchIndex.instance.searchAll(_lang, typed, limit: 600).listen(
      (batch) {
        if (!mounted) return;
        setState(() {
          _hits = [..._hits, for (final h in batch) _Hit(h.info, h.paragraph)];
          _total = _hits.length;
        });
      },
      onDone: () {
        if (mounted) setState(() => _searching = false);
      },
    );
  }

  Future<void> _open(_Hit hit) async {
    _remember();
    final current = widget.current;
    if (current != null && hit.info.code == current.code) {
      Navigator.of(context).pop(JumpTo(hit.paragraph, _controller.text));
      return;
    }
    final message = await loadMessage(context, hit.info);
    if (message == null || !mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ReaderScreen(
        message: message,
        initialParagraph: hit.paragraph,
        searchQuery: _controller.text,
      ),
    ));
  }

  /// A short piece of the paragraph around the match, with the match marked.
  Widget _snippet(String t, TextStyle base) {
    // Where it is: the phrase (or else its first word), or every word (All words).
    final at = matchRanges(t, _lastQuery, allWords: _all, orFirstWord: true);
    final first = at.isEmpty ? 0 : at.first.$1;
    final s = math.max(0, first - 40);
    final e = math.min(t.length, first + (at.isEmpty ? 0 : at.first.$2) + 80);
    final piece = (s > 0 ? '…' : '') + t.substring(s, e) + (e < t.length ? '…' : '');
    final spans = <TextSpan>[];
    var pos = 0;
    for (final (m, len) in matchRanges(piece, _lastQuery, allWords: _all, orFirstWord: true)) {
      spans.add(TextSpan(text: piece.substring(pos, m)));
      spans.add(TextSpan(
        text: piece.substring(m, m + len),
        style: const TextStyle(backgroundColor: Color(0xFFFFB74D), color: Colors.black, fontWeight: FontWeight.bold),
      ));
      pos = m + len;
    }
    spans.add(TextSpan(text: piece.substring(pos)));
    return Text.rich(TextSpan(style: base, children: spans), maxLines: 3, overflow: TextOverflow.ellipsis);
  }

  /// The paragraph's text (read from the message when the row comes on screen).
  Widget _hitText(_Hit h, TextStyle base) {
    return FutureBuilder<Message>(
      future: Library.instance.message(h.info),
      builder: (context, snap) {
        final m = snap.data;
        if (m == null || h.paragraph >= m.paragraphs.length) {
          return SizedBox(height: 40, child: Align(alignment: Alignment.centerLeft, child: Text('…', style: base)));
        }
        return _snippet(m.paragraphs[h.paragraph], base);
      },
    );
  }

  /// The list of words that start with what is typed, the typed part in colour.
  Widget _wordList(ThemeData theme) {
    final typed = searchWords(_controller.text);
    final q = typed.isEmpty ? '' : typed.first;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (_words.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(_english ? 'No word starts with “$q”' : '“$q” என்று தொடங்கும் சொல் இல்லை'),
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
                  Text(_english ? '${w.count} hits' : '${w.count} முறை', style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _scopeTab(ThemeData theme, bool only, String label) {
    final on = _onlyCurrent == only;
    final c = theme.colorScheme.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: on
          ? null
          : () {
              setState(() => _onlyCurrent = only);
              _onChanged(_controller.text);
            },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: on ? c : Colors.transparent, width: 2.5)),
        ),
        child: Text(label,
            style: theme.textTheme.titleSmall?.copyWith(
              color: on ? c : theme.colorScheme.onSurfaceVariant,
              fontWeight: on ? FontWeight.w700 : FontWeight.w500,
            )),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final messageCount = _hits.map((h) => h.info.code).toSet().length;
    final summary = _hits.isEmpty
        ? (_english ? 'No results' : 'எதுவும் கிடைக்கவில்லை')
        : _english
            ? '$_total places in $messageCount message${messageCount == 1 ? '' : 's'}'
                '${_total > _hits.length ? ' (first ${_hits.length} shown)' : ''}'
            : '$messageCount செய்திகளில் $_total இடங்கள்'
                '${_total > _hits.length ? ' (முதல் ${_hits.length})' : ''}';

    return Scaffold(
      appBar: AppBar(title: Text(_english ? 'Search' : 'தேடல் / Search')),
      body: Column(
        children: [
          // This message / All messages: tabs right above the search box (like The Table).
          if (widget.current != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              child: Row(
                children: [
                  _scopeTab(theme, true, _english ? 'This message' : 'இந்தச் செய்தி'),
                  const SizedBox(width: 8),
                  _scopeTab(theme, false, _english ? 'All messages' : 'எல்லாச் செய்திகளும்'),
                ],
              ),
            ),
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
                hintText: _english ? 'English word or sentence' : 'தமிழ் சொல் அல்லது வாக்கியம்',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    _controller.clear();
                    setState(_clearResults);
                  },
                ),
              ),
            ),
          ),
          SearchOptionsRow(
            english: _english,
            allWords: _all,
            historyOpen: _showHistory,
            onHistory: () {
              FocusScope.of(context).unfocus();
              _loadHistory();
              setState(() => _showHistory = !_showHistory);
            },
            onMode: _setMode,
          ),
          if (_lastQuery.isNotEmpty && !_showWords && (!_searching || _hits.isNotEmpty))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                    '${_all ? (_english ? 'All words' : 'எல்லாச் சொற்களும்') : (_english ? 'Exact phrase' : 'சரியான வாக்கியம்')}'
                    ' · $summary${_searching ? ' …' : ''}',
                    style: theme.textTheme.bodySmall),
              ),
            ),
          if (_searching) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _showHistory || (_controller.text.trim().isEmpty && _history.isNotEmpty)
                ? SearchHistoryList(
                    english: _english,
                    items: _history,
                    onPick: _useHistory,
                    onRemove: (q) => SearchHistory.remove(q).then((_) => _loadHistory()),
                    onClear: () => SearchHistory.clear().then((_) => _loadHistory()),
                  )
                : _showWords
                ? _wordList(theme)
                : ListView.separated(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: _hits.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final h = _hits[i];
                      return ListTile(
                        title: _onlyCurrent
                            ? null
                            : Text('${h.info.code}  ${h.info.title}',
                                style: theme.textTheme.labelLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: _hitText(h, theme.textTheme.bodyMedium!.copyWith(height: 1.5)),
                        trailing: Text('¶${h.paragraph + 1}', style: theme.textTheme.bodySmall),
                        onTap: () => _open(h),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// 🕘 recent searches · Exact phrase · All words — under the search box.
class SearchOptionsRow extends StatelessWidget {
  final bool english;
  final bool allWords;
  final bool historyOpen;
  final VoidCallback onHistory;
  final ValueChanged<bool> onMode;
  const SearchOptionsRow({
    super.key,
    required this.english,
    required this.allWords,
    required this.historyOpen,
    required this.onHistory,
    required this.onMode,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget chip(bool all, String label, IconData icon) => Padding(
          padding: const EdgeInsets.only(left: 6),
          child: ChoiceChip(
            avatar: Icon(icon, size: 18),
            label: Text(label),
            selected: allWords == all,
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => onMode(all),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 12, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: english ? 'Recent searches' : 'முந்தைய தேடல்கள்',
            icon: Icon(Icons.history, color: historyOpen ? theme.colorScheme.primary : null),
            onPressed: onHistory,
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  chip(false, english ? 'Exact phrase' : 'சரியான வாக்கியம்', Icons.format_quote),
                  chip(true, english ? 'All words' : 'எல்லாச் சொற்களும்', Icons.grain),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The recent searches; tap one to search it again.
class SearchHistoryList extends StatelessWidget {
  final bool english;
  final List<String> items;
  final ValueChanged<String> onPick;
  final ValueChanged<String> onRemove;
  final VoidCallback onClear;
  const SearchHistoryList({
    super.key,
    required this.english,
    required this.items,
    required this.onPick,
    required this.onRemove,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (items.isEmpty) {
      return Center(child: Text(english ? 'No recent searches' : 'முந்தைய தேடல் எதுவும் இல்லை'));
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(english ? 'Recent searches' : 'முந்தைய தேடல்கள்', style: theme.textTheme.labelLarge),
              ),
              TextButton(onPressed: onClear, child: Text(english ? 'Clear all' : 'எல்லாம் நீக்கு')),
            ],
          ),
        ),
        for (final q in items)
          ListTile(
            dense: true,
            leading: const Icon(Icons.history, size: 20),
            title: Text(q, style: theme.textTheme.titleMedium),
            trailing: IconButton(
              icon: const Icon(Icons.close, size: 18),
              tooltip: english ? 'Remove' : 'நீக்கு',
              onPressed: () => onRemove(q),
            ),
            onTap: () => onPick(q),
          ),
      ],
    );
  }
}
