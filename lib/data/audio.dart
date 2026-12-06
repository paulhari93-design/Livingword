import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/message.dart';
import 'cloud.dart';
import 'local_files.dart';
import 'prefs.dart';

/// Why the audio cannot play on in the background (set at start-up if that failed).
String? audioBackgroundError;

/// One message's recording: VGR's link, its length and size.
class AudioInfo {
  const AudioInfo(
      {required this.url,
      required this.seconds,
      required this.bytes,
      required this.version,
      this.timed = true,
      this.mix = false,
      this.alt = false,
      this.name});
  final String url;
  final int seconds;
  final int bytes; // 0 = not known
  final String version; // changes when the timings change
  /// false: the recording reads another translation than the text shown (a Tamil
  /// message whose only Tamil text is not VGR's): it can be listened to, but nothing is
  /// lit and the text does not follow.
  final bool timed;
  /// A Tamil recording that can also be heard with Brother Branham's English: a part in
  /// English, then the Tamil for it, and so on (the switch points come with the timings).
  final bool mix;
  /// The message's name, for a recording whose message has no text in the app yet.
  final String? name;
  /// The timings follow VGR's own Tamil text (sent with them), not the text in the books
  /// (MessageHub's): read along with that text (🔊); in the books, just listen.
  final bool alt;
}

/// Tamil messages: play Brother Branham's English and the Tamil in turns (on), or the
/// Tamil only (off). Remembered; on unless the reader turns it off.
class TamilWithEnglish extends ValueNotifier<bool> {
  TamilWithEnglish() : super(true);
  bool _loaded = false;
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final v = await Prefs.instance.getString('ta_with_en');
      if (v != null) value = v != '0';
    } catch (_) {}
  }

  Future<void> set(bool on) async {
    value = on;
    try {
      await Prefs.instance.set('ta_with_en', on ? '1' : '0');
    } catch (_) {}
  }
}

final tamilWithEnglish = TamilWithEnglish();

/// When each paragraph starts in a recording, and each sentence: (paragraph, start
/// letter, end letter, seconds).
class AudioTimes {
  const AudioTimes(this.paragraphs, this.sentences, [this.switches = const []]);
  final List<double> paragraphs;
  final List<(int, int, int, double)> sentences;
  /// Tamil recordings heard with the English: each part as (English start, English end,
  /// Tamil start, Tamil end), in seconds.
  final List<(double, double, double, double)> switches;
}

/// The recordings of one language (English: VGR's English recordings, for the English
/// text; Tamil: VGR's Tamil recordings, for the Tamil text): which messages have one
/// (audio_index[_ta].json, from catalog/audio[_ta]), the ones downloaded on this phone
/// (audio[_ta]/<code>.m4a), and when each paragraph and sentence starts
/// (audio[_ta]/<code>.times.json). A recording is downloaded only when the reader asks.
class AudioStore extends ChangeNotifier {
  AudioStore._(this.lang);
  final String lang;
  static final english = AudioStore._('en');
  static final tamil = AudioStore._('ta');
  /// Brother Branham's English and the Tamil already put together in turns, one file per
  /// message (catalog/audio_mx; kept on our own storage). Listened to only: no read-along.
  static final merged = AudioStore._('mx');
  static AudioStore of(String lang) => lang == 'en' ? english : (lang == 'mx' ? merged : tamil);

  String get _sfx => lang == 'en' ? '' : (lang == 'mx' ? '_mx' : '_ta');
  bool get _merged => lang == 'mx';
  /// The English + Tamil put together: timings only for those that follow the text.
  bool _noTimesFor(String code) => _merged && !(info(code)?.timed ?? false);
  String get indexFile => 'audio_index$_sfx.json';

  Map<String, AudioInfo> _index = const {};
  bool _loaded = false;

  /// Downloads going on now: code -> 0..1 (they keep going if the reader is closed).
  final Map<String, ValueNotifier<double>> downloads = {};

  Future<void> load({bool again = false}) async {
    if (_loaded && !again) return;
    try {
      final data = await LocalFiles.instance.readJson(indexFile);
      if (data is Map) {
        _index = {
          for (final e in data.entries)
            e.key.toString().toUpperCase(): AudioInfo(
              url: (e.value as Map)['u'] as String,
              seconds: ((e.value as Map)['d'] as num?)?.toInt() ?? 0,
              bytes: ((e.value as Map)['b'] as num?)?.toInt() ?? 0,
              version: (e.value as Map)['v']?.toString() ?? '',
              timed: ((e.value as Map)['h'] as num?)?.toInt() != 0,
              mix: ((e.value as Map)['e'] as num?)?.toInt() == 1,
              name: (e.value as Map)['n'] as String?,
              alt: ((e.value as Map)['a'] as num?)?.toInt() == 1,
            ),
        };
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  /// The recording of a message (by its code), or null when there is none.
  AudioInfo? info(String code) => _index[code.toUpperCase()];

  // (The English + Tamil put together are MP3 files.)
  String _audioPath(String code) =>
      'audio$_sfx/${code.toUpperCase()}.${_merged && (info(code)?.url.toLowerCase().endsWith('.mp3') ?? false) ? 'mp3' : 'm4a'}';
  String _timesPath(String code) => 'audio$_sfx/${code.toUpperCase()}.times.json';

  Future<File> audioFile(String code) => LocalFiles.instance.file(_audioPath(code));

  /// The recording and its timings are both on the phone.
  Future<bool> downloaded(String code) async =>
      await LocalFiles.instance.exists(_audioPath(code)) &&
      (_noTimesFor(code) || await LocalFiles.instance.exists(_timesPath(code)) || await _timesLater(code));

  /// A recording downloaded before its read-along timings were published: just fetch the
  /// timings (the recording stays).
  Future<bool> _timesLater(String code) async {
    if (!_merged) return false;
    try {
      await _fetchTimes(code).timeout(const Duration(seconds: 8));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// When each English paragraph and sentence starts, or null if not on the phone.
  Future<AudioTimes?> times(String code) async {
    if (_noTimesFor(code)) return const AudioTimes([], []);
    try {
      var j = await LocalFiles.instance.readJson(_timesPath(code));
      if (j is! Map) return null;
      // English in turns published since this was downloaded: fetch the switch points now
      // (otherwise this first play would be the Tamil only).
      final i0 = info(code);
      if (i0 != null && i0.mix && ((j['x'] as String?) ?? '').isEmpty) {
        try {
          await _fetchTimes(code).timeout(const Duration(seconds: 8));
          final again = await LocalFiles.instance.readJson(_timesPath(code));
          if (again is Map) j = again;
        } catch (_) {} // offline: the Tamil only this time
      }
      // Newer timings were published: fetch them again (the recording stays).
      final i = info(code);
      if (i != null &&
          (j['v'] != i.version ||
              (i.timed && ((j['s'] as String?) ?? '').isEmpty) ||
              (i.mix && ((j['x'] as String?) ?? '').isEmpty))) {
        unawaited(_fetchTimes(code).catchError((_) {}));
      }
      final t = (j['t'] as String?) ?? '';
      // (No times: a recording offered without highlighting.)
      final paragraphs = t.isEmpty ? <double>[] : t.split(',').map(double.parse).toList();
      final sentences = <(int, int, int, double)>[];
      for (final x in ((j['s'] as String?) ?? '').split(';')) {
        final f = x.split('.');
        if (f.length < 4) continue;
        sentences.add((int.parse(f[0]), int.parse(f[1]), int.parse(f[2]), double.parse('${f[3]}.${f.length > 4 ? f[4] : 0}')));
      }
      final switches = <(double, double, double, double)>[];
      for (final x in ((j['x'] as String?) ?? '').split(';')) {
        final f = x.split(',');
        if (f.length != 4) continue;
        switches.add((double.parse(f[0]), double.parse(f[1]), double.parse(f[2]), double.parse(f[3])));
      }
      return AudioTimes(paragraphs, sentences, switches);
    } catch (_) {
      return null;
    }
  }

  /// For every recording on the phone: fetch its timings again if newer ones were
  /// published (a new version, or the switch points for English + Tamil). Called while
  /// online (with the cloud sync), so everything then works offline as well.
  Future<void> refreshTimings() async {
    await load();
    for (final e in _index.entries) {
      try {
        final j = await LocalFiles.instance.readJson(_timesPath(e.key));
        if (j is! Map) continue; // not downloaded: it gets the newest when downloaded
        final stale = j['v'] != e.value.version ||
            (e.value.timed && ((j['s'] as String?) ?? '').isEmpty) ||
            (e.value.mix && ((j['x'] as String?) ?? '').isEmpty);
        if (stale) await _fetchTimes(e.key);
      } catch (_) {}
    }
  }

  Future<void> _fetchTimes(String code) async {
    final doc = await Cloud.instance.audioTimes(code.toUpperCase(), lang);
    final t = doc?['t'] as String?;
    if (doc == null || t == null || (t.isEmpty && (info(code)?.timed ?? true))) throw StateError('No timings for $code');
    await LocalFiles.instance.writeJson(_timesPath(code), {
      'v': doc['v']?.toString() ?? '',
      't': t,
      's': doc['s'] ?? '',
      'x': doc['x'] ?? '',
      if (doc['p'] != null) 'p': doc['p'],
    });
  }

  /// The text the timings follow, when it is VGR's own (see [AudioInfo.alt]): from the
  /// timings on the phone, else fetched. null when not available (e.g. offline).
  Future<Message?> readAlongText(String code) async {
    if (!(info(code)?.alt ?? false)) return null;
    Future<Message?> fromLocal() async {
      final j = await LocalFiles.instance.readJson(_timesPath(code));
      if (j is! Map || j['v'] != info(code)?.version) return null;
      final p = j['p'] as String?;
      if (p == null || p.isEmpty) return null;
      final text = utf8.decode(gzip.decode(base64.decode(p)));
      return Message.fromJson(jsonDecode(text) as Map<String, dynamic>, lang: 'ta', vgrText: true);
    }

    try {
      final m = await fromLocal();
      if (m != null) return m;
    } catch (_) {}
    try {
      await _fetchTimes(code).timeout(const Duration(seconds: 15));
      return await fromLocal();
    } catch (_) {
      return null;
    }
  }

  /// Downloads the recording (and its timings). Progress in [downloads][code].
  Future<void> download(String code) async {
    final key = code.toUpperCase();
    final i = info(key);
    if (i == null) throw StateError('No recording for $code');
    if (downloads.containsKey(key)) return _waitFor(key);
    final progress = downloads[key] = ValueNotifier<double>(0);
    notifyListeners();
    final file = await audioFile(key);
    final part = File('${file.path}.part');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
    try {
      if (!_noTimesFor(key)) await _fetchTimes(key);
      final req = await client.getUrl(Uri.parse(i.url));
      req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (Linux; Android) LivingWord');
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('Server said ${res.statusCode}');
      final total = res.contentLength > 0 ? res.contentLength : i.bytes;
      final sink = part.openWrite();
      var got = 0;
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) progress.value = (got / total).clamp(0.0, 0.99);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      await part.rename(file.path);
      progress.value = 1;
    } catch (e) {
      if (await part.exists()) await part.delete();
      rethrow;
    } finally {
      client.close();
      downloads.remove(key);
      notifyListeners();
    }
  }

  /// Every message that has a recording here (by code).
  Iterable<String> get codes => _index.keys;

  /// The recordings downloaded on this phone: code -> bytes on the phone.
  Future<Map<String, int>> downloadedSizes() async {
    await load();
    final out = <String, int>{};
    for (final code in _index.keys) {
      try {
        final f = await audioFile(code);
        if (await f.exists()) out[code] = await f.length();
      } catch (_) {}
    }
    return out;
  }

  /// Deletes a downloaded recording (and its timings) to free space; it can be downloaded
  /// again any time.
  Future<void> remove(String code) async {
    await LocalFiles.instance.delete(_audioPath(code));
    await LocalFiles.instance.delete(_timesPath(code));
    notifyListeners();
  }

  Future<void> _waitFor(String key) async {
    while (downloads.containsKey(key)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }
}

/// "Download all": the English + Tamil recordings (listening only), one after another.
/// Goes on while the app is open, also when its screen is closed; can be stopped.
class DownloadAllAudio extends ChangeNotifier {
  DownloadAllAudio._();
  static final instance = DownloadAllAudio._();

  bool running = false;
  bool _stop = false;
  int done = 0, total = 0;
  String? error;

  Future<void> start(List<String> codes) async {
    if (running) return;
    final store = AudioStore.merged;
    running = true;
    _stop = false;
    error = null;
    final have = await store.downloadedSizes();
    final todo = [for (final c in codes) if (!have.containsKey(c.toUpperCase())) c];
    total = todo.length;
    done = 0;
    notifyListeners();
    var failures = 0;
    for (final code in todo) {
      if (_stop) break;
      try {
        await store.download(code);
        failures = 0;
      } catch (e) {
        // A bad moment of the network: try the next; many in a row: stop and say so.
        if (++failures >= 3) {
          error = '$e';
          break;
        }
      }
      done++;
      notifyListeners();
    }
    running = false;
    notifyListeners();
  }

  void stop() {
    _stop = true;
    notifyListeners();
  }
}
