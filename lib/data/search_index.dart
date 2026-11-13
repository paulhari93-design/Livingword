import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import 'library.dart';
import 'local_files.dart';

/// A word from the messages that starts with what is typed, and how often it is used.
class WordHit {
  final String word;
  final int count; // how many times in all the messages of that language
  final int messages; // in how many messages
  const WordHit(this.word, this.count, this.messages);
}

/// The words of a text, lower-case: English letters (with ' inside, e.g. "god's"),
/// Tamil letters with their vowel signs, and other letters. Written by hand (no
/// regular expression) because it runs over every word of every message.
void forEachWord(String text, void Function(String word) onWord) {
  final n = text.length;
  var start = -1;
  for (var i = 0; i <= n; i++) {
    final c = i < n ? text.codeUnitAt(i) : 32;
    final inWord = (c >= 0x61 && c <= 0x7A) || // a-z
        (c >= 0x41 && c <= 0x5A) || // A-Z
        (c >= 0x30 && c <= 0x39) || // 0-9
        (c >= 0x0B80 && c <= 0x0BFF) || // Tamil
        (c >= 0xC0 && c <= 0x24F && c != 0xD7 && c != 0xF7) || // accented letters
        c == 0x200C || c == 0x200D || // joiners inside Tamil words
        ((c == 0x27 || c == 0x2019) && start >= 0 && i + 1 < n && _isLetter(text.codeUnitAt(i + 1)));
    if (inWord) {
      if (start < 0) start = i;
    } else if (start >= 0) {
      if (i - start >= 2) {
        onWord(text.substring(start, i).toLowerCase().replaceAll('’', "'").replaceAll('‌', '').replaceAll('‍', ''));
      }
      start = -1;
    }
  }
}

bool _isLetter(int c) =>
    (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x0B80 && c <= 0x0BFF);

/// Fast search, like a concordance:
///  * every word used in the messages, with how often it is used and in which messages,
///    is worked out once in the background and kept on the phone. So the words that
///    start with what is typed show at once, and a sentence search only has to open
///    the messages that contain all its words;
///  * the sentence search itself runs in a background isolate and sends results as it
///    goes, so the screen never freezes and the first results come at once.
class SearchIndex {
  SearchIndex._();
  static final SearchIndex instance = SearchIndex._();

  final Map<String, _Vocab> _vocab = {}; // lang -> word index
  final Map<String, Future<_Vocab?>> _building = {};

  /// Starts making the word index for [lang] in the background (if needed).
  void warmUp(String lang) {
    vocab(lang);
  }

  /// The word index already in memory for [lang], without waiting (null if not ready).
  bool isReady(String lang) => _vocab[lang == 'en' ? 'en' : 'ta'] != null;

  /// The word index for [lang]: from memory, from the phone, or made now.
  /// Made again by itself when messages are added, removed or corrected.
  Future<_Vocab?> vocab(String lang) {
    final l = lang == 'en' ? 'en' : 'ta';
    return _building[l] ??= _load(l).whenComplete(() => _building.remove(l));
  }

  Future<_Vocab?> _load(String lang) async {
    try {
      final folder = messageFolder(lang);
      final indexText = await LocalFiles.instance.readString('$folder/index.json');
      if (indexText == null) return null;
      final stamp = _fnv(indexText);
      final have = _vocab[lang];
      if (have != null && have.stamp == stamp) return have;

      // Saved on the phone from last time?
      try {
        final saved = await LocalFiles.instance.readJson('search/words_$lang.json');
        final bin = await LocalFiles.instance.file('search/words_$lang.bin');
        if (saved is Map && saved['stamp'] == stamp && saved['v'] == _version && await bin.exists()) {
          final v = _Vocab.from(stamp, saved, await bin.readAsBytes());
          _vocab[lang] = v;
          return v;
        }
      } catch (_) {}

      // Make it in the background (reading every message once).
      final root = (await LocalFiles.instance.root()).path;
      final files = [
        for (final e in (jsonDecode(indexText) as List))
          if (e is Map && e['file'] is String) '$root/$folder/${e['file']}',
      ];
      final data = await compute(_buildVocab, files);
      final postings = data.remove('p') as Uint8List;
      data['stamp'] = stamp;
      data['v'] = _version;
      final v = _Vocab.from(stamp, data, postings);
      _vocab[lang] = v;
      try {
        await (await LocalFiles.instance.file('search/words_$lang.bin')).writeAsBytes(postings, flush: true);
        await LocalFiles.instance.writeJson('search/words_$lang.json', data);
      } catch (_) {}
      return v;
    } catch (_) {
      return null;
    }
  }

  /// Words that start with [prefix] (most used first). Null while the index is being made.
  Future<List<WordHit>?> words(String lang, String prefix, {int limit = 60}) async {
    final v = await vocab(lang);
    if (v == null) return null;
    return v.startingWith(prefix.trim().toLowerCase().replaceAll('’', "'"), limit);
  }

  /// Searches the messages of [lang] for [query] in a background isolate. Only the
  /// messages that have every word of the query are opened. Results arrive in batches;
  /// cancel the subscription to stop (the isolate is killed).
  Stream<List<SearchHit>> searchAll(String lang, String query, {int limit = 600}) {
    final q = normalizeQuery(query);
    late StreamController<List<SearchHit>> out;
    Isolate? isolate;
    ReceivePort? port;
    var cancelled = false;

    Future<void> start() async {
      final v = _vocab[lang == 'en' ? 'en' : 'ta']; // only if already made (no waiting)
      final infos = await Library.instance.catalog(lang: lang);
      if (cancelled) return;
      if (q.isEmpty || infos.isEmpty) {
        await out.close();
        return;
      }
      // Which messages can have it: those with every word of the query (the last word
      // may still be being typed, so words starting with it count too).
      List<int> which = [for (var i = 0; i < infos.length; i++) i];
      if (v != null && v.messageCount == infos.length) {
        final words = <String>[];
        forEachWord(q, words.add);
        Set<int>? keep;
        for (var k = 0; k < words.length; k++) {
          final last = k == words.length - 1;
          final has = v.messagesWith(words[k], prefix: last);
          keep = keep == null ? has : keep.intersection(has);
          if (keep.isEmpty) break;
        }
        if (keep != null) which = keep.toList()..sort();
      }
      if (which.isEmpty) {
        await out.close();
        return;
      }
      final root = (await LocalFiles.instance.root()).path;
      final folder = messageFolder(lang == 'en' ? 'en' : 'ta');
      final files = [for (final i in which) '$root/$folder/${infos[i].file}'];
      port = ReceivePort();
      port!.listen((msg) {
        if (msg is List) {
          final batch = <SearchHit>[
            for (final h in msg.cast<List>())
              SearchHit(
                info: infos[which[h[0] as int]],
                paragraph: h[1] as int,
                text: h[2] as String,
                matchStart: h[3] as int,
                count: h[4] as int,
              ),
          ];
          if (!out.isClosed) out.add(batch);
        } else {
          // Finished: onExit sends null.
          port?.close();
          if (!out.isClosed) out.close();
        }
      });
      if (cancelled) return;
      isolate = await Isolate.spawn(_searchMain, [port!.sendPort, files, q, limit], onExit: port!.sendPort);
      if (cancelled) isolate?.kill(priority: Isolate.immediate);
    }

    out = StreamController<List<SearchHit>>(
      onListen: start,
      onCancel: () {
        cancelled = true;
        isolate?.kill(priority: Isolate.immediate);
        port?.close();
      },
    );
    return out.stream;
  }

  static const _version = 2;
}

/// The word index: every word in sorted order, how often it is used, in how many
/// messages, and which messages (packed small: the gaps between message numbers).
class _Vocab {
  _Vocab(this.stamp, this.words, this.counts, this.messages, this.offsets, this.postings, this.messageCount);
  final String stamp;
  final List<String> words; // sorted
  final List<int> counts;
  final List<int> messages;
  final List<int> offsets; // where each word's message list starts in [postings]
  final Uint8List postings;
  final int messageCount;

  factory _Vocab.from(String stamp, Map data, Uint8List postings) => _Vocab(
        stamp,
        (data['w'] as List).cast<String>(),
        (data['c'] as List).cast<int>(),
        (data['m'] as List).cast<int>(),
        (data['o'] as List).cast<int>(),
        postings,
        data['n'] as int,
      );

  /// Index of the first word >= [s].
  int _lower(String s) {
    var lo = 0, hi = words.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (words[mid].compareTo(s) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  List<WordHit> startingWith(String prefix, int limit) {
    if (prefix.isEmpty) return const [];
    final found = <WordHit>[];
    for (var i = _lower(prefix); i < words.length && words[i].startsWith(prefix); i++) {
      found.add(WordHit(words[i], counts[i], messages[i]));
    }
    // The exact word first, then the most used.
    found.sort((a, b) {
      if (a.word == prefix) return -1;
      if (b.word == prefix) return 1;
      return b.count.compareTo(a.count);
    });
    return found.length > limit ? found.sublist(0, limit) : found;
  }

  /// The messages that have [word] (or, with [prefix], any word starting with it).
  Set<int> messagesWith(String word, {bool prefix = false}) {
    final result = <int>{};
    for (var i = _lower(word); i < words.length; i++) {
      final w = words[i];
      if (prefix ? !w.startsWith(word) : w != word) break;
      // Unpack the gaps between message numbers.
      var p = offsets[i];
      final end = i + 1 < offsets.length ? offsets[i + 1] : postings.length;
      var msg = -1;
      while (p < end) {
        var gap = 0, shift = 0;
        int b;
        do {
          b = postings[p++];
          gap |= (b & 0x7F) << shift;
          shift += 7;
        } while ((b & 0x80) != 0);
        msg += gap;
        result.add(msg);
      }
    }
    return result;
  }
}

/// (In the background.) Counts every word of every message and notes which messages
/// have it.
Map<String, Object> _buildVocab(List<String> files) {
  final count = <String, int>{};
  final where = <String, List<int>>{};
  for (var f = 0; f < files.length; f++) {
    try {
      final j = jsonDecode(File(files[f]).readAsStringSync()) as Map<String, dynamic>;
      for (final p in (j['paragraphs'] as List)) {
        forEachWord(p as String, (w) {
          count[w] = (count[w] ?? 0) + 1;
          final list = where[w];
          if (list == null) {
            where[w] = [f];
          } else if (list.last != f) {
            list.add(f);
          }
        });
      }
    } catch (_) {}
  }
  final words = count.keys.toList()..sort();
  final bytes = BytesBuilder(copy: false);
  final buf = <int>[];
  final offsets = <int>[];
  var size = 0;
  for (final w in words) {
    offsets.add(size);
    buf.clear();
    var prev = -1;
    for (final m in where[w]!) {
      var gap = m - prev;
      prev = m;
      while (gap >= 0x80) {
        buf.add((gap & 0x7F) | 0x80);
        gap >>= 7;
      }
      buf.add(gap);
    }
    bytes.add(Uint8List.fromList(buf));
    size += buf.length;
  }
  return {
    'w': words,
    'c': [for (final w in words) count[w]!],
    'm': [for (final w in words) where[w]!.length],
    'o': offsets,
    'n': files.length,
    'p': bytes.takeBytes(),
  };
}

/// (In the background.) Looks for [q] in every paragraph of the given messages and sends
/// back [file number, paragraph, text, first match, count] in batches.
void _searchMain(List args) {
  final send = args[0] as SendPort;
  final files = (args[1] as List).cast<String>();
  final q = args[2] as String;
  final limit = args[3] as int;
  var sent = 0;
  var batch = <List<Object>>[];
  final watch = Stopwatch()..start();
  var first = true;
  for (var f = 0; f < files.length && sent < limit; f++) {
    try {
      final j = jsonDecode(File(files[f]).readAsStringSync()) as Map<String, dynamic>;
      final paras = (j['paragraphs'] as List).cast<String>();
      for (var i = 0; i < paras.length && sent < limit; i++) {
        final matches = findMatches(paras[i], q);
        if (matches.isNotEmpty) {
          batch.add([f, i, paras[i], matches.first, matches.length]);
          sent++;
        }
      }
    } catch (_) {}
    // Send the first results at once, then what was found every fifth of a second.
    if (batch.isNotEmpty && (first || watch.elapsedMilliseconds > 200 || sent >= limit)) {
      send.send(batch);
      batch = [];
      first = false;
      watch.reset();
    }
  }
  if (batch.isNotEmpty) send.send(batch);
  // The isolate ends here; onExit tells the app it is done.
}

/// A short stable fingerprint of a text (to know when the messages changed).
String _fnv(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return '${s.length}-${h.toRadixString(16)}';
}
