import 'package:flutter/material.dart';

import '../data/cloud.dart';
import '../data/library.dart';
import '../data/progress.dart';
import '../data/places.dart';
import '../data/audio.dart';
import '../widgets/list_icons.dart';
import '../widgets/audio_bar.dart' show AudioEngine;
import 'main_menu_screen.dart' show homeCardColors, homeCardVelvet;
import '../data/series.dart';
import '../models/message.dart';
import '../theme/reading_theme.dart';
import 'message_lang_switch.dart';
import 'reader_screen.dart';
import 'audio_only_screen.dart';
import 'audio_downloads_screen.dart';
import 'qa_screen.dart';
import 'search_screen.dart';
import 'section_switch.dart';
import '../data/profile.dart';
import '../widgets/more_menu.dart';
import '../widgets/open_message.dart';
import '../l10n.dart';
import '../widgets/busy.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

/// How the list is shown: everything, by year, by first letter (quick search), or by series.
enum _View { all, year, quick, series, audio } // audio: Tamil messages with a recording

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
    AudioEngine.instance.loadRecent();
    SeriesStore.instance.all().then((s) {
      if (mounted) setState(() => _series = s);
    });
    PlaceStore.instance.load().then((_) {
      if (mounted) setState(() {});
    });
    // English: each sermon's length (from its recording).
    AudioStore.english.addListener(_onAudioIndex);
    AudioStore.english.load();
    // Tamil: which messages have a recording (the 🔊 list).
    AudioStore.tamil.addListener(_onAudioIndex);
    AudioStore.tamil.load();
    // …and the English + Tamil recordings put together (🔊, listening only).
    AudioStore.merged.addListener(_onAudioIndex);
    AudioStore.merged.load();
    ReadingProgress.instance.load();
  }

  void _onAudioIndex() {
    if (mounted) setState(() {});
    _checkMerged();
  }

  /// The English + Tamil recordings downloaded on this phone (✓ in the 🔊 list).
  Set<String> _mxHave = const {};
  Future<void> _checkMerged() async {
    final have = (await AudioStore.merged.downloadedSizes()).keys.toSet();
    if (mounted && (have.length != _mxHave.length || !have.containsAll(_mxHave))) {
      setState(() => _mxHave = have);
    }
  }

  /// One English + Tamil recording, from the ⬇ beside it in the list.
  Future<void> _downloadOne(MessageInfo m) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await AudioStore.merged.download(m.code);
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
          content: Text('பதிவிறக்க முடியவில்லை. இணைய இணைப்பைப் பார்த்து மீண்டும் முயலவும்.')));
    }
    await _checkMerged();
  }

  Widget? _downloadState(MessageInfo m) {
    final code = m.code.toUpperCase();
    if (AudioStore.merged.info(code) == null) return null;
    final p = AudioStore.merged.downloads[code];
    if (p != null) {
      return SizedBox(
        width: 40,
        height: 40,
        child: Center(
          child: ValueListenableBuilder<double>(
            valueListenable: p,
            builder: (_, v, __) => SizedBox(
                width: 22, height: 22, child: CircularProgressIndicator(value: v > 0 ? v : null, strokeWidth: 3)),
          ),
        ),
      );
    }
    if (_mxHave.contains(code)) {
      return Icon(Icons.download_done_rounded, color: Theme.of(context).colorScheme.primary);
    }
    return IconButton(
      tooltip: 'பதிவிறக்கு',
      icon: const Icon(Icons.download_rounded),
      onPressed: () => _downloadOne(m),
    );
  }



  @override
  void dispose() {
    messageLang.removeListener(_loadCatalog);
    AudioStore.english.removeListener(_onAudioIndex);
    AudioStore.tamil.removeListener(_onAudioIndex);
    AudioStore.merged.removeListener(_onAudioIndex);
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

  Future<void> _open(MessageInfo info, {bool listenOnly = false, bool fromAudio = false}) async {
    // The English + Tamil put together: just the recording (no text needed).
    if (listenOnly && AudioStore.merged.info(info.code) != null) {
      FocusScope.of(context).unfocus();
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => AudioOnlyScreen(
              message: Message(code: info.code, title: info.title, paragraphs: const [], lang: 'mx'))));
      return;
    }
    // A VGR recording of a message with no Tamil text in the app yet: just the recording.
    if (listenOnly && info.file.isEmpty && AudioStore.tamil.info(info.code) != null) {
      FocusScope.of(context).unfocus();
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => AudioOnlyScreen(
              message: Message(code: info.code, title: info.title, paragraphs: const [], lang: 'ta'))));
      return;
    }
    // 🔊 read-along whose timings follow VGR's own text (the books show MessageHub's).
    Message? vgr;
    if (fromAudio && !listenOnly && !_english) {
      final a = _tamilAudio(info.code);
      if (a != null && a.$2 && (a.$1.info(info.code)?.alt ?? false)) vgr = await a.$1.readAlongText(info.code);
      if (!mounted) return;
    }
    final message = vgr ?? await loadMessage(context, info);
    if (message == null || !mounted) return;
    // One part of a message (from a series): where the reader is in that part, else its start.
    int? start;
    if (info.startParagraph != null && vgr == null) {
      start = info.startParagraph;
      await ReadingProgress.instance.load();
      final p = ReadingProgress.instance.paragraphOf(message.storageId);
      if (p != null && p > start! && (info.endParagraph == null || p < info.endParagraph!)) start = p;
      if (!mounted) return;
    }
    final fromSearch = _query.isNotEmpty;
    FocusScope.of(context).unfocus();
    // 🔊 → "recording only": the recording without the text (the app's text is another
    // translation than the interpreter read).
    await Navigator.of(context).push(
      MaterialPageRoute(
          builder: (_) => listenOnly
              ? AudioOnlyScreen(message: message)
              : ReaderScreen(message: message, initialParagraph: start)),
    );
    // Back from the message: the search box is empty again.
    if (fromSearch && mounted) {
      _searchCtrl.clear();
      setState(() => _query = '');
    }
  }

  bool get _english => messageLang.value == 'en';

  /// How long the recording is (English: the English one; Tamil: the Tamil one), or 0.
  int _seconds(MessageInfo m) => m.lang == 'en'
      ? AudioStore.english.info(m.code)?.seconds ?? 0
      : _tamilAudio(m.code)?.$1.info(m.code)?.seconds ?? 0; // (the recording that plays)

  static String _hm(int secs) => '${secs ~/ 3600}:${((secs % 3600) ~/ 60).toString().padLeft(2, '0')}';
  String _say(String ta, String en) => _english ? en : ta;

  /// 🔊 is for the Tamil list only; in English it is "All".
  _View get _shown => _view == _View.audio && _english ? _View.all : _view;

  /// The messages of the open year / series, the Tamil ones with a recording (🔊), or all.
  List<MessageInfo> _scope() {
    if (_shown == _View.audio) {
      final list = _all
          .where((m) => AudioStore.tamil.info(m.code) != null || AudioStore.merged.info(m.code) != null)
          .toList();
      // Recordings of messages with no Tamil text in the app yet: listening only.
      final have = {for (final m in _all) m.code.toUpperCase()};
      for (final store in [AudioStore.merged, AudioStore.tamil]) {
        for (final code in store.codes) {
          final name = store.info(code)?.name;
          if (name != null && !have.contains(code)) {
            have.add(code);
            list.add(MessageInfo(code: code, title: name, file: ''));
          }
        }
      }
      list.sort((a, b) => a.code.compareTo(b.code));
      return list;
    }
    if (_view == _View.year && _year != null) {
      return _all.where((m) => m.code.startsWith('$_year-')).toList();
    }
    if (_view == _View.quick && _letter != null) {
      return _all.where((m) => firstLetter(m.title) == _letter).toList()
        ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    }
    if (_view == _View.series && _seriesIndex != null && _seriesIndex! < _series.length) {
      final byCode = {for (final m in _all) m.code.toUpperCase(): m};
      final series = _series[_seriesIndex!];
      final out = <MessageInfo>[];
      for (final entry in series.codes) {
        final (code, part) = SeriesInfo.split(entry);
        final m = byCode[code];
        if (m == null) continue;
        if (part == null) {
          out.add(m);
          continue;
        }
        // One part of a message preached in parts: opens at that part.
        final starts = series.at[code]?[_english ? 'en' : 'ta'];
        if (starts == null || part < 1 || part > starts.length) continue;
        out.add(m.asPart(part, _say('பாகம்', 'Part'), starts[part - 1],
            part < starts.length ? starts[part] : null));
      }
      return out;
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
            // Tamil: the messages that can be listened to (a tape).
            if (!_english)
              ButtonSegment(
                  value: _View.audio,
                  tooltip: _say('ஒலிப்பதிவு உள்ளவை', 'With audio'),
                  label: const Icon(Icons.volume_up_rounded, size: 22)),
            // Pictures instead of words: all (an open book), year (a calendar), quick
            // (A-Z), series (books in a row).
            for (final (v, ta, en, icon) in [
              (_View.all, 'அனைத்தும்', 'All', const Icon(Icons.auto_stories_rounded, size: 22) as Widget),
              (_View.series, 'தொகுப்பு', 'Series', const BooksRowIcon()),
              (_View.year, 'ஆண்டு', 'Year', const Icon(Icons.calendar_month_rounded, size: 22)),
              (_View.quick, 'விரைவு', 'Quick', AzIcon(english: _english)),
            ])
              ButtonSegment(value: v, tooltip: _say(ta, en), label: icon),
          ],
          selected: {_shown},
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
  Widget _subtitle(MessageInfo m, ThemeData theme, {bool readAlong = false}) {
    final (p, done) = _readState(m);
    // The code, and on the right where it was preached (e.g. "Oakland CA").
    final place = PlaceStore.instance.of(m.code);
    // How long its recording is (e.g. "Time: 1:42" / "நேரம்: 1:42"), above the place.
    final secs = _seconds(m);
    final time = secs > 0 ? '${_say('நேரம்', 'Time')}: ${_hm(secs)}' : '';
    final codeLine = place.isEmpty && time.isEmpty
        ? Text(m.code)
        : Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(m.code),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (time.isNotEmpty)
                      // 📖: reads along with the text.
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        if (readAlong) ...[
                          Icon(Icons.menu_book_rounded, size: 14, color: theme.colorScheme.primary),
                          const SizedBox(width: 4),
                        ],
                        Text(time, style: theme.textTheme.bodySmall),
                      ]),
                    if (place.isNotEmpty)
                      Text(
                        place,
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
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

  /// A Tamil message's recording, and whether it reads along (📖):
  ///   1. the English + Tamil put together (clear audio) always: with 📖 when it follows
  ///      the text, else just to listen to (Pillar of Cloud);
  ///   2. else VGR's Tamil recording: with 📖 when it follows the text, else to listen to.
  (AudioStore, bool)? _tamilAudio(String code) {
    final mx = AudioStore.merged.info(code), ta = AudioStore.tamil.info(code);
    if (mx != null) return (AudioStore.merged, mx.timed);
    if (ta != null) return (AudioStore.tamil, ta.timed);
    return null;
  }

  static String _clock(int secs) {
    final h = secs ~/ 3600, m = (secs % 3600) ~/ 60, s = secs % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  /// ▶ Continue listening: the last recording heard, from where it was left. Only when no
  /// recording is loaded (the mini player is closed), in the home cards' colours.
  Widget? _continueTile(List<MessageInfo> results, ThemeData theme) {
    if (AudioEngine.instance.current != null) return null;
    final r = AudioEngine.instance.recent.value;
    if (r == null || r['l'] == 'en') return null;
    final code = (r['c'] as String?) ?? '';
    MessageInfo? m;
    for (final x in results) {
      if (x.code.toUpperCase() == code) {
        m = x;
        break;
      }
    }
    if (m == null) return null;
    final info = m;
    final readAlong = _tamilAudio(info.code)?.$2 ?? false;
    final secs = (r['s'] as num?)?.toInt() ?? 0;
    final t = ThemeController.of(context).value;
    final colors = homeCardColors(t);
    final fg = colors.text;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Material(
        elevation: 2,
        color: colors.card,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(gradient: homeCardVelvet(t)),
          child: ListTile(
            leading: Icon(Icons.play_circle_fill_rounded, size: 36, color: fg),
            title: Tr('தொடர்ந்து கேளுங்கள் / Continue listening',
                style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: fg)),
            subtitle: Text('${info.title}\n${info.code} · ▶ ${_clock(secs)}',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(color: fg.withValues(alpha: 0.9))),
            isThreeLine: true,
            onTap: () => _open(info, listenOnly: !readAlong, fromAudio: true),
          ),
        ),
      ),
    );
  }

  /// 🔊 list: every Tamil message with a recording; 📖 beside the time = it reads along
  /// (opens with the text); without 📖 it opens just the player (Pillar of Cloud).
  Widget _audioList(List<MessageInfo> results) {
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListenableBuilder(
        listenable: Listenable.merge([ReadingProgress.instance, AudioEngine.instance.recent, AudioEngine.instance]),
        builder: (context, _) {
          final cont = _continueTile(results, theme);
          final first = cont == null ? 0 : 1;
          return ListView.separated(
          itemCount: results.length + first,
          separatorBuilder: (_, i) => i < first ? const SizedBox.shrink() : const Divider(height: 1),
          itemBuilder: (_, j) {
            if (j < first) return cont!;
            final i = j - first;
            final m = results[i];
            final a = _tamilAudio(m.code);
            final readAlong = a?.$2 ?? false;
            return ListTile(
              leading: const Icon(Icons.volume_up_rounded),
              title: Text(m.title),
              subtitle: _subtitle(m, theme, readAlong: readAlong),
              trailing: readAlong ? null : _downloadState(m),
              onTap: () => _open(m, listenOnly: !readAlong, fromAudio: true),
            );
          },
          );
        },
      ),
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
      final n = _series[i].codes.where((c) => have.contains(SeriesInfo.split(c).$1)).length;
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
    final results = (searching || _shown == _View.all || _shown == _View.audio || _inGroup ? scope : _all)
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
      body = _shown == _View.audio ? _audioList(results) : _messageList(results);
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
              // Bold, in the velvet of the page's theme (like the Bible card, the switch and ▶).
              child: Builder(builder: (context) {
                final v = ThemeController.of(context).value.velvet;
                return ShaderMask(
                  blendMode: BlendMode.srcIn,
                  shaderCallback: (r) => LinearGradient(colors: [v[0], v[2]]).createShader(r),
                  child: Text(lang == 'en' ? 'Spoken Word' : 'உரைக்கப்பட்ட வார்த்தை',
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                );
              }),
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
            if (!appProfile.oneLanguage)
              ValueListenableBuilder<String>(
                valueListenable: messageLang,
                builder: (_, lang, __) =>
                    MessageLangSwitch(
                        value: lang == 'en' ? 'en' : 'ta',
                        onChanged: (v) => whileBusy(context, () => messageLang.set(v))),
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
                  hintText: _shown == _View.audio
                      ? 'தமிழ் ஒலிநாடாவுடன் இருக்கும் செய்திகள்'
                      : _view == _View.all
                      ? (_english
                          ? 'Search ${scope.length} messages by name or code (e.g. 47-0508)'
                          : '${scope.length} - தமிழ் செய்தி புத்தகங்கள்')
                      : (_english
                          ? 'Search by name or code (e.g. 47-0508)'
                          : _view == _View.series
                          ? 'தொகுப்புகள்'
                          : 'தலைப்பு அல்லது வருடக்குறியீடு (47-0508, yesu)'),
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
