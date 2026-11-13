import 'package:flutter/material.dart';

import '../data/cloud.dart';
import '../data/library.dart';
import '../data/progress.dart';
import '../data/places.dart';
import '../data/series.dart';
import '../models/message.dart';
import '../theme/reading_theme.dart';
import 'message_lang_switch.dart';
import 'reader_screen.dart';
import 'qa_screen.dart';
import 'search_screen.dart';
import 'section_switch.dart';
import '../data/profile.dart';
import '../widgets/more_menu.dart';
import '../widgets/open_message.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

/// How the list is shown: everything, by year, by first letter (quick search), or by series.
enum _View { all, year, quick, series }

/// Tamil letters in alphabet order, and the vowel signs in order — used only to put the
/// boxes of the Quick search grid in a sensible order.
const _tamilOrder = [
  'அ', 'ஆ', 'இ', 'ஈ', 'உ', 'ஊ', 'எ', 'ஏ', 'ஐ', 'ஒ', 'ஓ', 'ஔ', //
  'க', 'ங', 'ச', 'ஞ', 'ட', 'ண', 'த', 'ந', 'ப', 'ம', 'ய', 'ர', 'ல', 'வ', 'ழ', 'ள', 'ற', 'ன', //
  'ஜ', 'ஶ', 'ஷ', 'ஸ', 'ஹ',
];
const _tamilSigns = ['', 'ா', 'ி', 'ீ', 'ு', 'ூ', 'ெ', 'ே', 'ை', 'ொ', 'ோ', 'ௌ', '்'];

/// The first letter of a title, exactly as it is written, for the Quick search grid:
/// A–Z for English; for Tamil the whole first letter with its vowel sign (வி, கொ, ஷா,
/// ஸ்ரீ …). The boxes are made from the titles themselves, so each new first letter
/// gets its own box automatically. Anything else (a number, a quote mark) goes under '#'.
String firstLetter(String title) {
  final t = title.trimLeft().replaceFirst(RegExp(r'^[^\p{L}]+', unicode: true), '');
  if (t.isEmpty) return '#';
  if (t.startsWith('ஸ்ரீ')) return 'ஸ்ரீ';
  final code = t.codeUnitAt(0);
  if (code >= 0x0B80 && code <= 0x0BFF) {
    // The letter plus the vowel signs / dot that belong to it.
    var end = 1;
    while (end < t.length) {
      final c = t.codeUnitAt(end);
      if ((c >= 0x0BBE && c <= 0x0BCD) || c == 0x0BD7) {
        end++;
      } else {
        break;
      }
    }
    return t.substring(0, end);
  }
  final u = t[0].toUpperCase();
  return RegExp(r'^[A-Z]$').hasMatch(u) ? u : '#';
}

/// Sort order of the boxes: Tamil (by letter, then vowel sign), then A–Z, '#' last.
int _letterRank(String l) {
  if (l == '#') return 1 << 30;
  if (l == 'ஸ்ரீ') return 33 * 20 + 19; // after ஸ…
  final base = _tamilOrder.indexOf(l.substring(0, 1));
  if (base >= 0) {
    final sign = _tamilSigns.indexOf(l.substring(1));
    return base * 20 + (sign < 0 ? 15 : sign);
  }
  return 100000 + l.codeUnitAt(0);
}

class _HomeScreenState extends State<HomeScreen> {
  List<MessageInfo> _all = [];
  String _query = '';
  final _searchCtrl = TextEditingController();
  bool _loading = true;

  // Remembered while the app is open.
  static _View _view = _View.all;
  static String? _year; // '65' = the year opened in the Year view
  static String? _letter; // the letter opened in the Quick search view
  static int? _seriesIndex; // the series opened in the Series view
  List<SeriesInfo> _series = [];

  @override
  void initState() {
    super.initState();
    messageLang.addListener(_loadCatalog);
    _loadCatalog();
    SeriesStore.instance.all().then((s) {
      if (mounted) setState(() => _series = s);
    });
    PlaceStore.instance.load().then((_) {
      if (mounted) setState(() {});
    });
    ReadingProgress.instance.load();
  }

  @override
  void dispose() {
    messageLang.removeListener(_loadCatalog);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    final lang = messageLang.value == 'en' ? 'en' : 'ta'; // 'both' lists the Tamil titles
    var list = await Library.instance.catalog(lang: lang);
    if (!mounted) return;
    setState(() {
      _all = list;
      _loading = list.isEmpty; // show the spinner while fetching from the cloud
    });
    if (list.isNotEmpty) return;
    // Nothing on the phone yet in this language: fetch it now.
    try {
      await Cloud.instance.syncMessages();
    } catch (_) {}
    Library.instance.reload();
    list = await Library.instance.catalog(lang: lang);
    if (!mounted || (messageLang.value == 'en' ? 'en' : 'ta') != lang) return;
    setState(() {
      _all = list;
      _loading = false;
    });
  }

  /// Pull down on the list to check for new messages.
  Future<void> _refresh() async {
    try {
      await Cloud.instance.syncMessages();
    } catch (_) {}
    Library.instance.reload();
    SeriesStore.instance.reload();
    await PlaceStore.instance.load(again: true);
    final list = await Library.instance.catalog();
    final series = await SeriesStore.instance.all();
    if (mounted) {
      setState(() {
        _all = list;
        _series = series;
      });
    }
  }

  Future<void> _open(MessageInfo info) async {
    final message = await loadMessage(context, info);
    if (message == null || !mounted) return;
    final fromSearch = _query.isNotEmpty;
    FocusScope.of(context).unfocus();
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ReaderScreen(message: message)),
    );
    // Back from the message: the search box is empty again.
    if (fromSearch && mounted) {
      _searchCtrl.clear();
      setState(() => _query = '');
    }
  }

  bool get _english => messageLang.value == 'en';
  String _say(String ta, String en) => _english ? en : ta;

  /// The messages of the open year / series (or all of them).
  List<MessageInfo> _scope() {
    if (_view == _View.year && _year != null) {
      return _all.where((m) => m.code.startsWith('$_year-')).toList();
    }
    if (_view == _View.quick && _letter != null) {
      return _all.where((m) => firstLetter(m.title) == _letter).toList()
        ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    }
    if (_view == _View.series && _seriesIndex != null && _seriesIndex! < _series.length) {
      final byCode = {for (final m in _all) m.code.toUpperCase(): m};
      return [
        for (final c in _series[_seriesIndex!].codes)
          if (byCode[c] != null) byCode[c]!,
      ];
    }
    return _all;
  }

  bool get _inGroup =>
      (_view == _View.year && _year != null) ||
      (_view == _View.quick && _letter != null) ||
      (_view == _View.series && _seriesIndex != null && _seriesIndex! < _series.length);

  void _closeGroup() => setState(() {
        _year = null;
        _letter = null;
        _seriesIndex = null;
      });

  Widget _viewSwitch() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: SizedBox(
        width: double.infinity,
        child: SegmentedButton<_View>(
          showSelectedIcon: false,
          segments: [
            for (final (v, ta, en) in [
              (_View.all, 'அனைத்தும்', 'All'),
              (_View.year, 'ஆண்டு', 'Year'),
              (_View.quick, 'விரைவு', 'Quick'),
              (_View.series, 'தொகுப்பு', 'Series'),
            ])
              ButtonSegment(
                value: v,
                // Shrinks to fit, so four buttons fit on a phone even in Tamil.
                label: FittedBox(fit: BoxFit.scaleDown, child: Text(_say(ta, en), maxLines: 1)),
              ),
          ],
          selected: {_view},
          onSelectionChanged: (v) => setState(() {
            _view = v.first;
            _year = null;
            _letter = null;
            _seriesIndex = null;
          }),
        ),
      ),
    );
  }

  /// How far a message is read (0..1), and whether it was read to the end.
  (double, bool) _readState(MessageInfo m) {
    final id = m.lang == 'en' ? 'en_${m.code}' : m.code;
    final p = ReadingProgress.instance.of(id);
    final done = p >= ReadingProgress.done || (p < 0.02 && ReadingProgress.instance.timesRead(id) > 0);
    return (done ? 1.0 : p, done);
  }

  /// Under each message: a thin line showing how far it is read (full when read).
  Widget _subtitle(MessageInfo m, ThemeData theme) {
    final (p, done) = _readState(m);
    // The code, and on the right where it was preached (e.g. "Oakland CA").
    final place = PlaceStore.instance.of(m.code);
    final codeLine = place.isEmpty
        ? Text(m.code)
        : Row(
            children: [
              Text(m.code),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  place,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          );
    if (p < 0.02) return codeLine;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        codeLine,
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: LinearProgressIndicator(
                value: p,
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
                backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.15),
              ),
            ),
            const SizedBox(width: 8),
            Text('${(p * 100).round()}%', style: theme.textTheme.labelSmall),
          ],
        ),
      ],
    );
  }

  Widget _messageList(List<MessageInfo> results) {
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListenableBuilder(
        listenable: ReadingProgress.instance,
        builder: (context, _) => ListView.separated(
          itemCount: results.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final m = results[i];
            return ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: Text(m.title),
              subtitle: _subtitle(m, theme),
              // ✓ when read to the end.
              trailing: _readState(m).$2
                  ? Icon(Icons.check_circle, color: theme.colorScheme.primary, size: 22)
                  : null,
              onTap: () => _open(m),
            );
          },
        ),
      ),
    );
  }

  /// Years 1947–1965 that have messages in this language.
  Widget _yearList() {
    final counts = <String, int>{};
    for (final m in _all) {
      final y = m.code.length >= 2 ? m.code.substring(0, 2) : '';
      if (RegExp(r'^\d\d$').hasMatch(y)) counts[y] = (counts[y] ?? 0) + 1;
    }
    final years = counts.keys.toList()..sort();
    final theme = Theme.of(context);
    // A grid of years: 4 across on a phone, more on a wider screen.
    return LayoutBuilder(builder: (context, box) {
      final across = (box.maxWidth / 90).floor().clamp(4, 8);
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: across,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.05,
        ),
        itemCount: years.length,
        itemBuilder: (_, i) {
          final y = years[i];
          return Material(
            color: theme.colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _year = y),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FittedBox(
                    child: Text('19$y',
                        style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700, color: theme.colorScheme.primary)),
                  ),
                  const SizedBox(height: 2),
                  // Shrinks to fit the tile (Tamil is longer, and some phones use big text).
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(_say('${counts[y]} செய்திகள்', '${counts[y]} messages'),
                          maxLines: 1, style: theme.textTheme.bodySmall),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    });
  }

  /// Quick search: the first letters of the titles, each with how many messages start
  /// with it. Made from the list itself, so a new message's letter appears by itself.
  Widget _letterGrid() {
    final counts = <String, int>{};
    for (final m in _all) {
      final l = firstLetter(m.title);
      counts[l] = (counts[l] ?? 0) + 1;
    }
    final letters = counts.keys.toList()..sort((a, b) => _letterRank(a).compareTo(_letterRank(b)));
    final theme = Theme.of(context);
    return LayoutBuilder(builder: (context, box) {
      final across = (box.maxWidth / 80).floor().clamp(4, 9);
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: across,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.05,
        ),
        itemCount: letters.length,
        itemBuilder: (_, i) {
          final l = letters[i];
          return Material(
            color: theme.colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _letter = l),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FittedBox(
                    child: Text(l,
                        style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700, color: theme.colorScheme.primary)),
                  ),
                  const SizedBox(height: 2),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(_say('${counts[l]} செய்திகள்', '${counts[l]} messages'),
                          maxLines: 1, style: theme.textTheme.bodySmall),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    });
  }

  /// Series that have at least one message in this language.
  Widget _seriesList() {
    final have = {for (final m in _all) m.code.toUpperCase()};
    final rows = <(int, int)>[]; // (series index, how many here)
    for (var i = 0; i < _series.length; i++) {
      final n = _series[i].codes.where(have.contains).length;
      if (n > 0) rows.add((i, n));
    }
    if (rows.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_say('தொகுப்புகள் இன்னும் இல்லை', 'No series yet'), textAlign: TextAlign.center),
        ),
      );
    }
    return ListView.separated(
      itemCount: rows.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, k) {
        final (i, n) = rows[k];
        return ListTile(
          leading: const Icon(Icons.collections_bookmark_outlined),
          title: Text(_series[i].name(_english ? 'en' : 'ta')),
          subtitle: Text(_say('$n செய்திகள்', '$n messages')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => setState(() => _seriesIndex = i),
        );
      },
    );
  }

  /// "← 1965" / "← The Seven Seals": back to the list of years / series.
  Widget _groupHeader(ThemeData theme) {
    final title = _view == _View.year
        ? '19$_year'
        : _view == _View.quick
            ? '$_letter'
            : _series[_seriesIndex!].name(_english ? 'en' : 'ta');
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: InkWell(
        onTap: _closeGroup,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              const Icon(Icons.arrow_back, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(title,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scope = _scope();
    final searching = _query.trim().isNotEmpty;
    final results = (searching || _view == _View.all || _inGroup ? scope : _all)
        .where((m) => m.matches(_query))
        .toList();

    Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (!searching && !_inGroup && _view == _View.year) {
      body = _yearList();
    } else if (!searching && !_inGroup && _view == _View.quick) {
      body = _letterGrid();
    } else if (!searching && !_inGroup && _view == _View.series) {
      body = _seriesList();
    } else if (results.isEmpty) {
      body = Center(
        child: Text(
            _query.isEmpty && _english
                ? 'English messages are not available yet.\nCheck your internet connection and try again.'
                : _english
                    ? 'No messages found'
                    : 'செய்திகள் எதுவும் கிடைக்கவில்லை',
            textAlign: TextAlign.center),
      );
    } else {
      body = _messageList(results);
    }

    return PopScope(
      // Back inside a year / series goes to the list of years / series first.
      canPop: !_inGroup,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _inGroup) _closeGroup();
      },
      child: Scaffold(
        appBar: AppBar(
          title: ValueListenableBuilder<String>(
            valueListenable: messageLang,
            // Shrinks the title to fit, so the whole Tamil name is always visible.
            builder: (_, lang, __) => FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(lang == 'en' ? 'Spoken Word' : 'உரைக்கப்பட்ட வார்த்தை'),
            ),
          ),
          actions: [
            IconButton(
              tooltip: 'Search words in all messages',
              icon: const Icon(Icons.manage_search),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SearchScreen()),
              ),
            ),
            const GoToBibleButton(),
            const MoreMenu(),
          ],
        ),
        body: Column(
          children: [
            const SizedBox(height: 8),
            if (!appProfile.englishOnly)
              ValueListenableBuilder<String>(
                valueListenable: messageLang,
                builder: (_, lang, __) =>
                    MessageLangSwitch(value: lang == 'en' ? 'en' : 'ta', onChanged: messageLang.set),
              ),
            _viewSwitch(),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  // In "All": how many messages there are, e.g. "Search 1204 messages…";
                  // in Year / Quick / Series no number.
                  hintText: _view == _View.all
                      ? (_english
                          ? 'Search ${scope.length} messages by name or code (e.g. 47-0508)'
                          : '${scope.length} செய்திகள் · தலைப்பு அல்லது வருடக்குறியீடு தேடல் (47-0508)')
                      : (_english
                          ? 'Search by name or code (e.g. 47-0508)'
                          : 'தலைப்பு அல்லது வருடக்குறியீடு தேடல் (47-0508)'),
                  hintMaxLines: 2,
                  // While searching: how many were found.
                  suffixText: searching ? '${results.length} / ${scope.length}' : null,
                  // ✕ at the end: clears the search in one tap.
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close),
                          tooltip: _english ? 'Clear' : 'அழி',
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        ),
                  border: const OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            if (_inGroup) _groupHeader(theme),
            // Questions And Answers: every question of the series in one list.
            if (_inGroup && _view == _View.series && _series[_seriesIndex!].en == 'Questions And Answers')
              ListTile(
                leading: Icon(Icons.quiz_outlined, color: theme.colorScheme.primary),
                title: Text(_say('அனைத்து கேள்வி பதில்கள்', 'All Questions and Answers'),
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => QaQuestionsScreen(messages: scope, english: _english),
                )),
              ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}
