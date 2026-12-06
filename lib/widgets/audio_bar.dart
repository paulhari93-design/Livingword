import 'dart:async';
import 'dart:convert';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

import '../data/audio.dart';
import '../data/local_files.dart';
import '../data/prefs.dart';
import '../data/profile.dart';
import '../models/message.dart';
import 'progress_picture.dart';
import '../screens/main_menu_screen.dart' show homeCardColors, homeCardVelvet;
import '../theme/reading_theme.dart';

/// The one player of the whole app. It belongs to no screen, so the audio goes on when
/// the reader opens the Bible or MyNotes, when the app is in the background and on the
/// lock screen (with play / pause there and in the notification).
class AudioEngine extends ChangeNotifier {
  AudioEngine._();
  static final AudioEngine instance = AudioEngine._();

  AudioPlayer? _player;
  String? _key; // 'en/61-0101': the recording loaded now
  Message? _current; // …and its message (for the mini player)
  // The readers open now (by message), and which of them is on screen. When the loaded
  // message's reader is not on screen, the mini player shows.
  final Map<String, ModalRoute<dynamic>> _readers = {};
  final Set<String> _onScreen = {};
  bool _mixed = false; // a Tamil message heard with the English (two recordings in turns)

  AudioPlayer get player {
    final p = _player;
    if (p != null) return p;
    final made = _player = AudioPlayer();
    made.playerStateStream.listen((st) {
      notifyListeners();
      // Where each recording was left: saved when paused, forgotten when heard to the end.
      if (st.processingState == ProcessingState.completed) {
        _savePlace(null);
      } else if (!st.playing) {
        _savePlace(made.position);
      }
    });
    // …and every 10 seconds while it plays (one small number; never slows anything).
    made.positionStream.listen((pos) {
      if ((pos.inSeconds - _savedAt).abs() >= 10) _savePlace(pos);
    });
    return made;
  }

  // ---- Where each recording was left (resume), and the last one heard ("Continue
  // listening" at the top of the 🔊 list).
  String? _placeKey; // 'audio_pos_audio_mx_49-1225.mp3': the recording loaded now
  int _savedAt = -100;

  /// The last recording heard: {c: code, l: lang, t: title, s: seconds, v: VGR text}.
  final recent = ValueNotifier<Map<String, dynamic>?>(null);
  bool _recentLoaded = false;

  Future<void> loadRecent() async {
    if (_recentLoaded) return;
    _recentLoaded = true;
    try {
      final raw = await Prefs.instance.getString('audio_recent');
      if (raw != null) recent.value = (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {}
  }

  void _savePlace(Duration? at) {
    final k = _placeKey, m = _current;
    if (k == null || m == null || _mixed) return;
    final secs = at?.inSeconds ?? 0;
    // (The first seconds are not a place: loading also reports 0, which must not wipe it.)
    if (at != null && secs < 15) return;
    _savedAt = secs;
    try {
      final r = {'c': m.code.toUpperCase(), 'l': m.lang, 't': m.title, 's': secs, if (m.vgrText) 'v': 1};
      if (at != null) {
        Prefs.instance.set(k, secs);
        recent.value = r;
        Prefs.instance.set('audio_recent', jsonEncode(r));
      } else {
        // Heard to the end: next time from the start.
        Prefs.instance.set(k, null);
        if (recent.value?['c'] == r['c']) {
          recent.value = null;
          Prefs.instance.set('audio_recent', null);
        }
      }
    } catch (_) {}
  }

  /// Where the loaded recording was left last time, if it was left part way.
  Future<Duration?> savedPlace() async {
    final k = _placeKey;
    if (k == null || _mixed) return null;
    try {
      final s = await Prefs.instance.getDouble(k);
      if (s == null || s < 15) return null;
      return Duration(seconds: s.round());
    } catch (_) {
      return null;
    }
  }

  /// The picture in the notification, lock screen and Dynamic Island: Brother Branham
  /// with the Pillar of Fire above his head (assets/audio_art.jpg, copied to a file once,
  /// as the system player shows only a file's picture).
  Future<Uri?>? _art;
  Future<Uri?> _artUri() => _art ??= () async {
        try {
          final f = await LocalFiles.instance.file('audio_art_1.jpg');
          if (!await f.exists()) {
            final bytes = await rootBundle.load('assets/audio_art.jpg');
            await f.parent.create(recursive: true);
            await f.writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes), flush: true);
          }
          return Uri.file(f.path);
        } catch (_) {
          return null; // no picture is better than no player
        }
      }();

  bool isFor(Message m) => _key == '${m.lang}/${m.code.toUpperCase()}';

  static String keyOf(Message m) => '${m.lang}/${m.code.toUpperCase()}';

  /// The message whose recording is loaded (playing or paused), if any.
  Message? get current => _key == null ? null : _current;

  /// The mini player: a recording is loaded and no message is on screen (a message
  /// on screen has its own player at the bottom).
  bool get showMini {
    final k = _key;
    if (k == null || _current == null || _onScreen.isNotEmpty) return false;
    final p = _player;
    return p != null && (p.playing || p.position > Duration.zero);
  }

  /// The reader of [m] came on screen ([route]) / went under another screen / closed.
  void readerShown(Message m, ModalRoute<dynamic> route) {
    _readers[keyOf(m)] = route;
    _onScreen.add(keyOf(m));
    // (Called while the reader is being built: tell the others just after.)
    Future.microtask(notifyListeners);
  }

  void readerHidden(Message m) {
    if (_onScreen.remove(keyOf(m))) Future.microtask(notifyListeners);
  }

  void readerClosed(Message m, ModalRoute<dynamic>? route) {
    final k = keyOf(m);
    if (route == null || _readers[k] == route) _readers.remove(k);
    _onScreen.remove(k);
    // (Called while the reader is being taken off the screen, when nothing may be rebuilt:
    // tell the mini player just after.)
    Future.microtask(notifyListeners);
  }

  /// The open reader of the loaded message (under other screens), if there is one.
  ModalRoute<dynamic>? get readerRoute {
    final k = _key;
    final r = k == null ? null : _readers[k];
    return (r != null && r.isActive) ? r : null;
  }

  /// ✕ on the mini player: stop and forget the recording.
  Future<void> close() async {
    final p = _player;
    if (p != null && p.playing) _savePlace(p.position);
    _placeKey = null;
    await _player?.stop();
    _key = null;
    _current = null;
    _mixed = false;
    notifyListeners();
  }

  /// [m] is loaded as English and Tamil in turns.
  bool mixedFor(Message m) => isFor(m) && _mixed;

  MediaItem _item(Message m, String id, Uri? art) => MediaItem(
        id: id,
        title: m.title,
        album: m.code.toUpperCase(),
        artist: 'LivingWord',
        artUri: art,
      );
  bool get playing => _player?.playing ?? false;

  /// Loads [m]'s recording (stopping any other one).
  Future<void> load(Message m, String path) async {
    if (isFor(m) && !_mixed) return;
    final p = player;
    await p.stop();
    _key = null;
    final art = await _artUri();
    final key = '${m.lang}/${m.code.toUpperCase()}';
    await p.setAudioSource(AudioSource.file(path, tag: _item(m, key, art)));
    _key = key;
    _current = m;
    _mixed = false;
    // One place per recording file (a message may have more than one recording).
    final parts = path.replaceAll('\\', '/').split('/');
    _placeKey = 'audio_pos_${parts.length > 1 ? parts[parts.length - 2] : ''}_${parts.last}';
    _savedAt = -100;
    notifyListeners();
  }

  /// Loads a Tamil message as Brother Branham's English and the Tamil in turns: for each
  /// part, its English (from the English recording), then its Tamil (from the Tamil one).
  Future<void> loadMixed(Message m, String tamilPath, String englishPath,
      List<(double, double, double, double)> parts) async {
    if (mixedFor(m)) return;
    final p = player;
    await p.stop();
    _key = null;
    final art = await _artUri();
    final key = '${m.lang}/${m.code.toUpperCase()}';
    Duration d(double s) => Duration(milliseconds: (s * 1000).round());
    final sources = <AudioSource>[];
    for (var k = 0; k < parts.length; k++) {
      final (e0, e1, t0, t1) = parts[k];
      final last = k == parts.length - 1; // the last part: to the end of each recording
      sources.add(ClippingAudioSource(
          child: AudioSource.file(englishPath),
          start: d(e0),
          end: last ? null : d(e1),
          tag: _item(m, '$key#e$k', art)));
      sources.add(ClippingAudioSource(
          child: AudioSource.file(tamilPath),
          start: d(t0),
          end: last ? null : d(t1),
          tag: _item(m, '$key#t$k', art)));
    }
    await p.setAudioSources(sources);
    _key = key;
    _current = m;
    _mixed = true;
    _placeKey = null; // (English and Tamil in turns: no resume)
    notifyListeners();
  }

  /// Pauses, if [m]'s recording is the one playing.
  void pauseIfFor(Message m) {
    if (isFor(m)) _player?.pause();
  }
}

/// downloaded: on the phone, the player not made yet (it is made when play is pressed,
/// so opening a message or switching Tamil / English stays quick).
enum AudioStatus { loading, none, notDownloaded, downloading, downloaded, ready, failed }

/// The audio of one message in the reader: VGR's recording in the message's own language
/// (English text: the English recording; Tamil text: the Tamil recording, never the
/// English voice), downloaded only when asked.
class AudioController extends ChangeNotifier {
  AudioController(this.message) : store = AudioStore.of(message.lang) {
    store.addListener(_onStore); // a download started / finished
    AudioEngine.instance.addListener(_onStore); // playing / paused (also from the lock screen)
    if (message.lang == 'ta') {
      AudioStore.english.addListener(_onStore); // the English recording's download
      tamilWithEnglish.addListener(_onMixChanged);
    }
    _init();
  }

  void _useStore(AudioStore s) {
    if (identical(s, store)) return;
    store.removeListener(_onStore);
    store = s;
    store.addListener(_onStore);
  }

  void _onStore() {
    if (_disposed) return;
    // The list of recordings came (or changed) after the message was opened.
    if (status == AudioStatus.none && info != null) {
      _init();
      return;
    }
    notifyListeners();
  }

  final Message message;
  /// Where the recording comes from. Tamil: the English + Tamil put together when it has
  /// read-along timings (clear, no English underneath); otherwise VGR's Tamil recording.
  AudioStore store;
  AudioStatus status = AudioStatus.loading;
  /// The app's player, when it has this message's recording.
  AudioPlayer? get _player => AudioEngine.instance.isFor(message) ? AudioEngine.instance.player : null;
  List<double>? starts; // when each paragraph starts (seconds)
  List<(int, int, int, double)> _sentences = const []; // each sentence's time
  // English and Tamil in turns: each part (English start, end, Tamil start, end), and
  // where each piece (English, Tamil, English, …) starts when they are played one after
  // the other.
  List<(double, double, double, double)> _parts = const [];
  List<double> _cum = const [0];
  bool _ready = false; // this message's timings are read
  bool _disposed = false;

  /// No recording, and ▶ was pressed: the bar says so.
  bool saidNone = false;
  void sayNone() {
    saidNone = true;
    notifyListeners();
  }

  AudioPlayer? get player => _player;
  bool get playing => _player?.playing ?? false;
  AudioInfo? get info => store.info(message.code);
  ValueNotifier<double>? get progress =>
      store.downloads[message.code.toUpperCase()] ?? (mixOn ? _english.downloads[message.code.toUpperCase()] : null);

  AudioStore get _english => AudioStore.english;

  /// A Tamil message that can be heard with Brother Branham's English in turns.
  bool get mixAvailable => message.lang == 'ta' && (info?.mix ?? false) && _english.info(message.code) != null;

  /// …and the reader wants that (the switch in the bar).
  bool get mixOn => mixAvailable && tamilWithEnglish.value;

  /// Playing English and Tamil in turns now.
  bool get _mixedNow => AudioEngine.instance.mixedFor(message) && _parts.isNotEmpty;

  /// Both recordings needed now are on the phone.
  Future<bool> _haveFiles() async =>
      await store.downloaded(message.code) && (!mixOn || await _english.downloaded(message.code));

  /// How much is still to be downloaded (bytes; 0 = not known).
  Future<int> bytesToDownload() async {
    var b = 0;
    if (!await store.downloaded(message.code)) b += info?.bytes ?? 0;
    if (mixOn && !await _english.downloaded(message.code)) b += _english.info(message.code)?.bytes ?? 0;
    return b;
  }

  /// The switch in the bar was turned: carry on from the same place in the other way.
  Future<void> _onMixChanged() async {
    if (_disposed || info == null || status == AudioStatus.downloading) return;
    final loaded = _player != null && _ready;
    final wasPlaying = playing;
    final t = loaded ? _taNow() : null;
    _ready = false;
    if (!await _haveFiles()) {
      _player?.pause();
      _set(AudioStatus.notDownloaded); // ▶ asks to download the English recording
      return;
    }
    if (!loaded) {
      _set(AudioStatus.downloaded);
      return;
    }
    if (!await _open()) return;
    if (t != null) await _seekTamil(t);
    if (wasPlaying) _player?.play();
  }

  void _set(AudioStatus s) {
    if (_disposed) return;
    status = s;
    notifyListeners();
  }

  Future<void> _init() async {
    if (message.lang == 'ta') {
      await AudioStore.merged.load();
      // The clear English + Tamil recording, when there is one (with or without read-along).
      if (AudioStore.merged.info(message.code) != null) _useStore(AudioStore.merged);
    }
    await store.load();
    if (message.lang == 'ta') {
      await tamilWithEnglish.load();
      await _english.load();
    }
    // Playing (or paused) already, e.g. the reader went back and opened it again.
    if (AudioEngine.instance.isFor(message) && await _open()) return;
    if (info == null) {
      _set(AudioStatus.none);
      return;
    }
    if (store.downloads.containsKey(message.code.toUpperCase()) ||
        (mixOn && _english.downloads.containsKey(message.code.toUpperCase()))) {
      _set(AudioStatus.downloading);
      return _afterDownload(play: false);
    }
    _set(await _haveFiles() ? AudioStatus.downloaded : AudioStatus.notDownloaded);
  }

  /// Download the recording (the reader said yes), then play it.
  Future<void> download() async {
    _set(AudioStatus.downloading);
    try {
      if (!await store.downloaded(message.code)) await store.download(message.code);
      // With the English: Brother Branham's English recording too.
      if (mixOn && !await _english.downloaded(message.code)) await _english.download(message.code);
    } catch (_) {
      _set(AudioStatus.failed);
      return;
    }
    await _afterDownload(play: true);
  }

  Future<void> _afterDownload({required bool play}) async {
    // (A download started earlier may still be going on.)
    while (store.downloads.containsKey(message.code.toUpperCase()) ||
        _english.downloads.containsKey(message.code.toUpperCase())) {
      notifyListeners();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (_disposed) return;
    }
    if (!await _haveFiles()) {
      _set(AudioStatus.failed);
    } else if (play) {
      await start(null);
    } else {
      _set(AudioStatus.downloaded);
    }
  }

  /// Makes the player (the first time play is pressed).
  Future<bool> _open() async {
    if (_ready && _player != null && AudioEngine.instance.mixedFor(message) == (mixOn && _parts.isNotEmpty)) return true;
    final times = await store.times(message.code);
    if (times == null) {
      _set(AudioStatus.notDownloaded);
      return false;
    }
    starts = _otherText ? const <double>[] : _fit(times.paragraphs);
    // The sentences fit only the same text (it may have been corrected since).
    if (!_otherText && times.paragraphs.length == message.paragraphs.length) _sentences = times.sentences;
    _parts = times.switches;
    if (_parts.isNotEmpty) {
      final cum = <double>[0];
      for (final (e0, e1, t0, t1) in _parts) {
        cum.add(cum.last + (e1 - e0));
        cum.add(cum.last + (t1 - t0));
      }
      _cum = cum;
    }
    try {
      final tamil = (await store.audioFile(message.code)).path;
      if (mixOn && _parts.isNotEmpty && await _english.downloaded(message.code)) {
        await AudioEngine.instance.loadMixed(message, tamil, (await _english.audioFile(message.code)).path, _parts);
      } else {
        await AudioEngine.instance.load(message, tamil);
      }
    } catch (_) {
      _set(AudioStatus.failed);
      return false;
    }
    _ready = true;
    _set(AudioStatus.ready);
    return true;
  }

  /// The paragraph times for this text: as published; if the text has a different number
  /// of paragraphs now (corrected since), by position.
  List<double> _fit(List<double> t) {
    final n = message.paragraphs.length;
    if (t.length == n || t.isEmpty) return t;
    return [for (var i = 0; i < n; i++) t[(i * t.length / n).floor().clamp(0, t.length - 1)]];
  }

  /// Play; the first time from [paragraph] (where the reader is), else where it stopped.
  Future<void> start(int? paragraph) async {
    if (!await _open()) return;
    final p = _player!;
    final s = starts;
    if (paragraph != null && s != null && paragraph > 0 && paragraph < s.length && position == Duration.zero) {
      await _seekTamil(s[paragraph]);
    } else if (position == Duration.zero) {
      // From the start: where it was left last time, unless that was near the end.
      final at = await AudioEngine.instance.savedPlace();
      final d = duration;
      if (at != null && (d == null || at < d - const Duration(seconds: 20))) await seekTo(at);
    }
    p.play();
  }

  // ---- Where the audio is. With English and Tamil in turns there are many pieces one
  // after the other; these turn that into one line (the bar) and into the Tamil
  // recording's time (for the highlighting and the text following).

  /// Where in the whole (all pieces together).
  Duration get position {
    final p = _player;
    if (p == null) return Duration.zero;
    if (!_mixedNow) return p.position;
    final i = (p.currentIndex ?? 0).clamp(0, _cum.length - 2);
    return Duration(milliseconds: (_cum[i] * 1000).round()) + p.position;
  }

  /// How long the whole is.
  Duration? get duration {
    final p = _player;
    if (p == null) return null;
    if (!_mixedNow) return p.duration;
    return Duration(milliseconds: (_cum.last * 1000).round());
  }

  Stream<Duration>? get positionStream => _player?.positionStream.map((_) => position);

  /// Go to a place in the whole.
  Future<void> seekTo(Duration to) async {
    final p = _player;
    if (p == null) return;
    if (to < Duration.zero) to = Duration.zero;
    if (!_mixedNow) return p.seek(to);
    final s = to.inMilliseconds / 1000;
    var i = 0;
    while (i + 2 < _cum.length && _cum[i + 1] <= s) {
      i++;
    }
    await p.seek(Duration(milliseconds: ((s - _cum[i]) * 1000).round()), index: i);
  }

  /// The Tamil recording's time now (while the English of a part plays: the start of
  /// that part's Tamil, so the words about to be translated are lit).
  double _taNow() {
    final p = _player;
    if (p == null) return 0;
    final pos = p.position.inMilliseconds / 1000;
    if (!_mixedNow) return pos;
    final i = (p.currentIndex ?? 0).clamp(0, _parts.length * 2 - 1);
    final part = _parts[i ~/ 2];
    return i.isOdd ? part.$3 + pos : part.$3;
  }

  /// Go to a time of the Tamil recording (with the English: to the start of that part,
  /// its English first).
  Future<void> _seekTamil(double t) async {
    final p = _player;
    if (p == null) return;
    if (!_mixedNow) return p.seek(Duration(milliseconds: (t * 1000).round()));
    var k = 0;
    while (k + 1 < _parts.length && _parts[k].$4 <= t) {
      k++;
    }
    await p.seek(Duration.zero, index: 2 * k);
  }

  /// On the phone (or already playing): "play from here" can be offered.
  bool get canPlay => status == AudioStatus.downloaded || status == AudioStatus.ready;

  /// The recording follows the text (sentences light up, "play from here" works).
  bool get timed => !_otherText && (store.info(message.code)?.timed ?? true);

  /// The timings follow VGR's own text but this is the books' (MessageHub's) text: just listen.
  bool get _otherText => message.lang == 'ta' && !message.vgrText && (store.info(message.code)?.alt ?? false);

  /// Play from the sentence at [offset] in [paragraph] (the chosen line).
  Future<void> startAt(int paragraph, int offset) async {
    if (!await _open()) return;
    final p = _player!;
    double? t;
    // The sentence the chosen line is in (or the first one after it).
    for (final (para, _, end, time) in _sentences) {
      if (para > paragraph) break;
      if (para == paragraph && offset < end) {
        t = time;
        break;
      }
    }
    final s = starts;
    t ??= (s != null && paragraph < s.length) ? s[paragraph] : null;
    if (t != null) await _seekTamil(t);
    p.play();
  }

  void pause() => _player?.pause();

  void skip(int seconds) {
    if (_player == null) return;
    seekTo(position + Duration(seconds: seconds));
  }

  /// Where the recording is now, as (paragraph, how far into it 0..1).
  (int, double)? whereNow() {
    final p = _player, s = starts;
    if (p == null || s == null || s.isEmpty) return null;
    final t = _taNow();
    var lo = 0, hi = s.length - 1, k = 0;
    while (lo <= hi) {
      final m = (lo + hi) >> 1;
      if (s[m] <= t) {
        k = m;
        lo = m + 1;
      } else {
        hi = m - 1;
      }
    }
    final end = k + 1 < s.length
        ? s[k + 1]
        : _mixedNow
            ? (info?.seconds ?? 0).toDouble()
            : (p.duration?.inMilliseconds ?? 0) / 1000;
    final f = end > s[k] ? ((t - s[k]) / (end - s[k])).clamp(0.0, 1.0) : 0.0;
    return (k, f);
  }

  /// The sentence being spoken now: (paragraph, start letter, end letter).
  (int, int, int)? speakingNow() {
    final p = _player;
    if (p == null) return null;
    final t = _taNow();
    final ss = _sentences;
    if (ss.isNotEmpty) {
      var lo = 0, hi = ss.length - 1, k = -1;
      while (lo <= hi) {
        final m = (lo + hi) >> 1;
        if (ss[m].$4 <= t + 0.15) {
          k = m;
          lo = m + 1;
        } else {
          hi = m - 1;
        }
      }
      if (k < 0) return null;
      final (para, a, b, _) = ss[k];
      if (para >= message.paragraphs.length) return null;
      final len = message.paragraphs[para].length;
      return (para, a.clamp(0, len), b.clamp(0, len));
    }
    return null; // (no sentence times: nothing is lit, the text still follows)
  }

  @override
  void dispose() {
    _disposed = true;
    store.removeListener(_onStore);
    AudioEngine.instance.removeListener(_onStore);
    if (message.lang == 'ta') {
      AudioStore.english.removeListener(_onStore);
      tamilWithEnglish.removeListener(_onMixChanged);
    }
    // (The player is the app's: the audio goes on until it is paused.)
    super.dispose();
  }
}

/// The bar at the bottom of the reader (scrolling, not book mode).
class AudioBar extends StatelessWidget {
  const AudioBar({super.key, required this.audio, required this.onPlay});
  final AudioController audio;
  final VoidCallback onPlay; // play from where the reader is

  bool get _en => audio.message.lang == 'en' || appProfile.englishOnly;

  /// 15:24, or 01:53:52 for a recording of an hour or more.
  static String _clock(Duration d, bool long) {
    String two(int n) => n.toString().padLeft(2, '0');
    final m = d.inMinutes % 60, sec = d.inSeconds % 60;
    return long ? '${two(d.inHours)}:${two(m)}:${two(sec)}' : '${two(d.inMinutes)}:${two(sec)}';
  }
  String _say(String ta, String en) => _en ? en : ta;

  Future<void> _askDownload(BuildContext context) async {
    final bytes = await audio.bytesToDownload();
    if (!context.mounted) return;
    final mb = bytes > 0 ? ' (${(bytes / 1048576).round()} MB)' : '';
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(_say('ஒலியைப் பதிவிறக்கவா?', 'Download the audio?')),
        content: Text(_say(
          audio.mixOn
              ? 'இந்த செய்தியின் ஆங்கில மற்றும் தமிழ் ஒலிப்பதிவுகள்$mb. ஒரு முறை பதிவிறக்கினால், இணையம் இல்லாமலும் கேட்கலாம்.'
              : 'இந்த செய்தியின் ஒலிப்பதிவு$mb. ஒரு முறை பதிவிறக்கினால், இணையம் இல்லாமலும் கேட்கலாம்.',
          'The recording of this message$mb. Once downloaded, it plays without internet.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(_say('வேண்டாம்', 'Not now'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(_say('பதிவிறக்கு', 'Download'))),
        ],
      ),
    );
    if (yes == true) audio.download();
  }

  @override
  Widget build(BuildContext context) {
    // Just the controls, on the page's own colour (no grey block).
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 74,
          child: ListenableBuilder(listenable: audio, builder: (context, _) => _content(context)),
        ),
      ),
    );
  }

  ///   ━━━━━━━━●━━━━━━━━━━
  ///      ⟲10    ▶    10⟳     — the same in every state; what isn't possible yet is greyed.
  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    final p = audio.status == AudioStatus.ready ? audio.player : null;
    final VoidCallback? play = switch (audio.status) {
      AudioStatus.ready => audio.playing ? audio.pause : onPlay,
      AudioStatus.downloaded => onPlay,
      AudioStatus.notDownloaded || AudioStatus.failed => () => _askDownload(context),
      AudioStatus.none => audio.saidNone ? null : audio.sayNone,
      _ => null,
    };
    // The line above the buttons: the progress bar, or a short word instead of it.
    Widget line;
    if (audio.status == AudioStatus.downloading) {
      line = const SizedBox.shrink();
    } else if (audio.status == AudioStatus.none && audio.saidNone) {
      line = Center(child: Text(_say('தமிழ் ஒலிப்பதிவு இல்லை', 'No English recording'), style: theme.textTheme.titleSmall));
    } else if (audio.status == AudioStatus.failed) {
      line = Center(child: Text(_say('பதிவிறக்க முடியவில்லை', 'Could not download'), style: theme.textTheme.bodySmall));
    } else {
      line = StreamBuilder<Duration>(
        stream: p == null ? null : audio.positionStream,
        builder: (_, snap) {
          final pos = snap.data ?? Duration.zero;
          final dur = (p == null ? null : audio.duration) ?? Duration(seconds: audio.info?.seconds ?? 0);
          final max = dur.inMilliseconds <= 0 ? 1.0 : dur.inMilliseconds.toDouble();
          // Time heard on the left, the whole length on the right (00:15:24 ━━●━━ 01:53:52).
          final long = dur.inHours > 0;
          final timeStyle = theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          );
          return Row(
            children: [
              Text(_clock(pos > dur && dur > Duration.zero ? dur : pos, long), style: timeStyle),
              const SizedBox(width: 10),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    overlayShape: SliderComponentShape.noOverlay,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  ),
                  child: Slider(
                    max: max,
                    value: pos.inMilliseconds.toDouble().clamp(0.0, max).toDouble(),
                    onChanged: p == null ? null : (v) => audio.seekTo(Duration(milliseconds: v.round())),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(dur > Duration.zero ? _clock(dur, long) : '--:--', style: timeStyle),
            ],
          );
        },
      );
    }
    // In the middle: ▶ / ⏸, or while downloading the picture of the Lord filling in
    // (it shows the % itself).
    final Widget centre;
    if (audio.status == AudioStatus.downloading) {
      final pr = audio.progress;
      centre = SizedBox(
        height: 46,
        child: pr == null
            ? const ProgressPicture(progress: 0)
            : ValueListenableBuilder<double>(valueListenable: pr, builder: (_, v, __) => ProgressPicture(progress: v)),
      );
    } else {
      centre = _PlayButton(onTap: play, playing: audio.playing, tooltip: _say('கேள்', 'Listen'));
    }
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: SizedBox(height: 18, child: line)),
        Stack(
          alignment: Alignment.center,
          children: [
            Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: _say('10 வினாடி பின்', 'Back 10 seconds'),
              onPressed: p == null ? null : () => audio.skip(-10),
              icon: const Icon(Icons.replay_10_rounded),
            ),
            const SizedBox(width: 16),
            centre,
            const SizedBox(width: 16),
            IconButton(
              tooltip: _say('10 வினாடி முன்', 'Forward 10 seconds'),
              onPressed: p == null ? null : () => audio.skip(10),
              icon: const Icon(Icons.forward_10_rounded),
            ),
          ],
        ),
            // Tamil messages: Brother Branham's English and the Tamil in turns (on), or the
            // Tamil only (off).
            if (audio.mixAvailable)
              Positioned(left: 8, child: _MixSwitch(on: audio.mixOn, onChanged: tamilWithEnglish.set)),
          ],
        ),
      ],
    );
  }
}

/// The small switch at the left of the bar: "EN + தமிழ்".
class _MixSwitch extends StatelessWidget {
  const _MixSwitch({required this.on, required this.onChanged});
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: on ? 'ஆங்கிலமும் தமிழும் மாறி மாறி' : 'தமிழ் மட்டும்',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => onChanged(!on),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 24,
                child: FittedBox(
                  child: IgnorePointer(child: Switch(value: on, onChanged: (_) {})),
                ),
              ),
              Text('EN + தமிழ்',
                  style: TextStyle(fontSize: 10, color: on ? scheme.primary : scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}

/// ▶ / ⏸ in the colours of the home page's cards (they follow the chosen theme).
class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.onTap, required this.playing, required this.tooltip});
  final VoidCallback? onTap;
  final bool playing;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // drawn again when the theme (page colour) changes
    final t = ThemeController.of(context).value;
    final colors = homeCardColors(t);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: tooltip,
        child: Opacity(
          opacity: onTap == null ? 0.45 : 1,
          child: Material(
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            elevation: 2,
            child: Ink(
              decoration: BoxDecoration(shape: BoxShape.circle, gradient: homeCardVelvet(t)),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: colors.text, size: 28),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
