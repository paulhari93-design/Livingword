import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'library.dart';
import 'local_files.dart';
import 'prefs.dart';

/// A word from the messages that starts with what is typed, and how often it is used.
class WordHit {
  final String word;
  final int count; // how many times in all the messages of that language
  final int messages; // in how many paragraphs
  const WordHit(this.word, this.count, this.messages);
}

/// One paragraph that has what was searched for.
class ParaHit {
  final String code;
  final int paragraph;
  const ParaHit(this.code, this.paragraph);
}

/// Unpacks the downloaded index (runs in a background isolate).
Uint8List _unpackIndex(String z) => Uint8List.fromList(gzip.decode(base64.decode(z)));

/// The text as it goes into the index — the same as search_text() in
/// tools/search_index.py: curly apostrophes made straight, an apostrophe kept only inside
/// a word (god's), and the invisible joiners in Tamil words removed.
String searchText(String s) => s
    .replaceAll('‘', "'")
    .replaceAll('’', "'")
    .replaceAll('‌', '')
    .replaceAll('‍', '')
    .replaceAll(RegExp(r"'(?![\p{L}\p{N}])|(?<![\p{L}\p{N}])'", unicode: true), ' ');

/// The words of what was typed, the way the index splits text into words.
List<String> searchWords(String typed) => searchText(typed.toLowerCase())
    .split(RegExp(r"[^\p{L}\p{N}\p{M}']+", unicode: true))
    .where((w) => w.isNotEmpty)
    .toList();

/// How words are searched (remembered): false = Exact phrase (the words together, in
/// that order), true = All words (every word somewhere in the same paragraph).
final searchAllWords = _SearchMode();

class _SearchMode extends ValueNotifier<bool> {
  _SearchMode() : super(false) {
    Prefs.instance.getBool('search_all_words').then((v) {
      if (v != null) value = v;
    });
  }
  void set(bool v) {
    value = v;
    Prefs.instance.set('search_all_words', v);
  }
}

/// Recent searches, newest first (remembered on the phone).
class SearchHistory {
  SearchHistory._();
  static const _key = 'search_history';
  static const _max = 30;

  static Future<List<String>> load() async {
    final s = await Prefs.instance.getString(_key);
    if (s == null || s.isEmpty) return [];
    return s.split('\n').where((l) => l.trim().isNotEmpty).toList();
  }

  static Future<void> add(String typed) async {
    final t = typed.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) return;
    final list = await load();
    list.removeWhere((l) => l.toLowerCase() == t.toLowerCase());
    list.insert(0, t);
    await Prefs.instance.set(_key, list.take(_max).join('\n'));
  }

  static Future<void> remove(String typed) async {
    final list = await load();
    list.remove(typed);
    await Prefs.instance.set(_key, list.join('\n'));
  }

  static Future<void> clear() => Prefs.instance.set(_key, null);
}

/// Where to mark [query] in [text]: (start, length), in order.
/// Exact phrase: the phrase as typed. All words: every word.
/// [orFirstWord]: when the phrase isn't there, mark its first word (search results).
List<(int, int)> matchRanges(String text, String query, {bool allWords = false, bool orFirstWord = false}) {
  final out = <(int, int)>[];
  if (!allWords) {
    final q = normalizeQuery(query);
    var at = findMatches(text, q);
    var len = q.length;
    if (at.isEmpty && orFirstWord) {
      final w = searchWords(query);
      if (w.isNotEmpty) {
        at = findMatches(text, w.first);
        len = w.first.length;
      }
    }
    return [for (final m in at) (m, len)];
  }
  for (final w in searchWords(query).toSet()) {
    for (final m in findMatches(text, w)) {
      out.add((m, w.length));
    }
  }
  out.sort((a, b) => a.$1.compareTo(b.$1));
  // No overlaps.
  final clean = <(int, int)>[];
  var end = -1;
  for (final r in out) {
    if (r.$1 >= end) {
      clean.add(r);
      end = r.$1 + r.$2;
    }
  }
  return clean;
}

/// [text] has [query]: the phrase (Exact phrase) or every word (All words).
bool hasMatch(String text, String query, {bool allWords = false}) {
  if (!allWords) return findMatches(text, normalizeQuery(query)).isNotEmpty;
  final w = searchWords(query);
  return w.isNotEmpty && w.every((x) => findMatches(text, x).isNotEmpty);
}

/// Instant search, like The Table: a full-text index (SQLite FTS5) of every paragraph.
///
/// The index is made on the PC by publish_books.bat (tools/search_index.py) and
/// downloaded with the messages, so search is ready the moment the app opens. New or
/// corrected messages are added to the phone's copy here (it takes a moment); the whole
/// index is downloaded again only when many messages have changed.
///
/// All the work with the index (searching, the word lists, adding new messages) is done
/// by a helper in the background ([_worker]), so the screen never waits for it: the app
/// keeps scrolling and typing smoothly even on slow phones.
class SearchDb {
  SearchDb._();
  static final SearchDb instance = SearchDb._();

  /// Must match SCHEMA in tools/search_index.py.
  static const schema = 1;

  /// Download the whole index again when more messages than this have changed.
  static const _redownloadAfter = 25;

  static String _l(String lang) => lang == 'en' ? 'en' : 'ta';

  final Map<String, String> _paths = {};
  final Map<String, bool> _there = {};

  /// The index for [lang] is on the phone.
  bool ready(String lang) => _has(_l(lang));

  /// [l]: 'ta', 'en' (messages) or 'bible_ta', 'bible_en'.
  bool _has(String l) {
    final path = _paths[l];
    if (path == null) return false;
    return _there[l] ??= File(path).existsSync() && File(path).lengthSync() > 0;
  }

  /// Finds where the index files are (call once when the app starts).
  Future<void> init() async {
    final root = (await LocalFiles.instance.root()).path;
    for (final l in const ['ta', 'en', 'bible_ta', 'bible_en']) {
      _paths[l] = '$root/search/$l.db';
    }
    _worker.start();
  }

  // ---------------- keeping it up to date ----------------

  /// After the messages of [lang] were synced: download the index if there is none (or
  /// many messages changed), then add the few new / corrected messages to it.
  /// [getDoc] reads a Firestore document (from Cloud).
  Future<void> update(String lang, Future<Map<String, dynamic>?> Function(String path) getDoc) async {
    final l = _l(lang);
    if (_paths.isEmpty) await init();
    final folder = messageFolder(l);
    final indexList = (await LocalFiles.instance.readJson('$folder/index.json')) as List?;
    if (indexList == null) return;
    // code -> [file, version]
    final local = <String, List<String?>>{
      for (final e in indexList)
        if (e is Map && e['code'] is String) e['code'] as String: [e['file'] as String?, e['version'] as String?],
    };
    final path = _paths[l]!;
    final meta = await getDoc('catalog/search_$l');
    if (meta != null && meta['schema'] == schema) {
      final cloudVersion = meta['version'] as String?;
      var fetch = !_has(l);
      if (!fetch) {
        final have = await _worker.call<String?>('meta', [path, 'version']);
        if (have != cloudVersion) {
          final n = await _worker.call<int?>('changes', [path, {for (final e in local.entries) e.key: e.value[1]}]);
          fetch = (n ?? 0) > _redownloadAfter;
        }
      }
      if (fetch) await _download(l, meta, getDoc);
    }
    if (_has(l)) {
      final root = (await LocalFiles.instance.root()).path;
      await _worker.call<void>('addChanged', [path, '$root/$folder', local], timeout: const Duration(minutes: 5));
    }
  }

  Future<bool> _download(String l, Map<String, dynamic> meta,
      Future<Map<String, dynamic>?> Function(String path) getDoc) async {
    try {
      final version = meta['version'] as String;
      final chunks = (meta['chunks'] as num).toInt();
      final parts = <String>[];
      for (var i = 0; i < chunks; i++) {
        final doc = await getDoc('search_$l/${version}_${i.toString().padLeft(3, '0')}');
        final z = doc?['z'] as String?;
        if (z == null) return false;
        parts.add(z);
      }
      final bytes = await compute(_unpackIndex, parts.join());
      final path = _paths[l]!;
      final tmp = File('$path.tmp');
      await tmp.parent.create(recursive: true);
      await tmp.writeAsBytes(bytes, flush: true);
      // The helper lets go of the old file first; then the new one takes its place.
      await _worker.call<void>('close', [path]);
      await tmp.rename(path);
      _there.remove(l);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------------- searching ----------------

  /// Words that start with [prefix], most used first (empty if there is no index yet).
  Future<List<WordHit>> words(String lang, String prefix, {int limit = 60}) async {
    final l = _l(lang);
    final p = searchWords(prefix);
    if (!_has(l) || p.length != 1) return const [];
    return await _worker.call<List<WordHit>>('words', [_paths[l]!, p.first, limit]) ?? const [];
  }

  /// The search expression for the index. [prefix]: the last word may be unfinished
  /// ("god is goo" finds "god is good").
  /// [allWords]: every word anywhere in the paragraph instead of the exact phrase.
  static String? _match(String typed, {required bool prefix, bool allWords = false}) {
    final w = searchWords(typed);
    if (w.isEmpty) return null;
    if (allWords) {
      return [for (var i = 0; i < w.length; i++) '"${w[i]}"${prefix && i == w.length - 1 ? ' *' : ''}']
          .join(' AND ');
    }
    return '"${w.join(' ')}"${prefix ? ' *' : ''}';
  }

  /// Paragraphs that have [typed] (all its words, together and in order), and how many
  /// paragraphs have it in all (the list stops at [limit]).
  Future<(List<ParaHit>, int)> search(String lang, String typed,
      {bool prefix = true, bool allWords = false, int limit = 1000}) async {
    final l = _l(lang);
    final m = _match(typed, prefix: prefix, allWords: allWords);
    if (!_has(l) || m == null) return (const <ParaHit>[], 0);
    return await _worker.call<(List<ParaHit>, int)>('search', [_paths[l]!, m, limit]) ??
        (const <ParaHit>[], 0);
  }

  // ---------------- the Bible ----------------
  //
  // One index per language, made on the PC (tools/search_index.py, sync_bible_search).
  // Each verse is a row whose number says where it is:
  //   book * 1000000 + chapter * 1000 + verse   (John 3:16 = 43003016)

  static String _b(String lang) => lang == 'en' ? 'bible_en' : 'bible_ta';

  /// The Bible index for [lang] is on the phone.
  bool bibleReady(String lang) => _has(_b(lang));

  /// Downloads the Bible indexes for [langs] when missing or changed.
  Future<void> updateBible(List<String> langs, Future<Map<String, dynamic>?> Function(String path) getDoc) async {
    if (_paths.isEmpty) await init();
    for (final lang in langs) {
      final key = _b(lang);
      try {
        final meta = await getDoc('catalog/search_$key');
        if (meta == null || meta['schema'] != schema) continue;
        final version = meta['version'] as String?;
        final have = await LocalFiles.instance.readString('search/$key.version');
        if (have == version && _has(key)) continue;
        if (await _download(key, meta, getDoc)) {
          await LocalFiles.instance.writeString('search/$key.version', version ?? '');
        }
      } catch (_) {}
    }
  }

  /// Words in the Bible that start with [prefix], most used first.
  Future<List<WordHit>> bibleWords(String lang, String prefix, {int limit = 60}) async {
    final key = _b(lang);
    final p = searchWords(prefix);
    if (!_has(key) || p.length != 1) return const [];
    return await _worker.call<List<WordHit>>('words', [_paths[key]!, p.first, limit]) ?? const [];
  }

  /// Verses that have [typed]: (book, chapter, verse), in Bible order. With [book]: only in
  /// that book ([chapter] too: only in that chapter).
  Future<List<(int, int, int)>> bibleSearch(String lang, String typed,
      {bool prefix = true, bool allWords = false, int limit = 2000, int? book, int? chapter}) async {
    final key = _b(lang);
    final m = _match(typed, prefix: prefix, allWords: allWords);
    if (!_has(key) || m == null) return const [];
    // A verse's row number is book * 1000000 + chapter * 1000 + verse.
    final from = book == null ? null : book * 1000000 + (chapter ?? 0) * 1000;
    final to = from == null ? null : from + (chapter == null ? 999999 : 999);
    return await _worker.call<List<(int, int, int)>>(
            'verses', [_paths[key]!, m, limit, if (from != null) ...[from, to]]) ??
        const [];
  }
}

// ---------------- the helper in the background ----------------

final _worker = _Worker();

/// Runs every job on the index in a background isolate, one after another (so a file is
/// never replaced while it is being read). A job that fails gives null.
class _Worker {
  SendPort? _to;
  Future<void>? _starting;
  final Map<int, Completer<Object?>> _waiting = {};
  var _next = 0;

  void start() => _starting ??= _spawn();

  Future<void> _spawn() async {
    final from = ReceivePort();
    final ready = Completer<SendPort>();
    from.listen((msg) {
      if (msg is SendPort) {
        ready.complete(msg);
      } else if (msg is List && msg.length == 2) {
        _waiting.remove(msg[0] as int)?.complete(msg[1]);
      }
    });
    try {
      await Isolate.spawn(_workerMain, from.sendPort);
      _to = await ready.future.timeout(const Duration(seconds: 10));
    } catch (_) {
      _starting = null; // try again next time
    }
  }

  Future<T?> call<T>(String op, List<Object?> args, {Duration timeout = const Duration(seconds: 60)}) async {
    start();
    await _starting;
    final to = _to;
    if (to == null) return null;
    final id = _next++;
    final c = Completer<Object?>();
    _waiting[id] = c;
    to.send([id, op, args]);
    try {
      final r = await c.future.timeout(timeout);
      return r is T ? r : null;
    } catch (_) {
      _waiting.remove(id);
      return null;
    }
  }
}

void _workerMain(SendPort out) {
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  final open = <String, Database>{};

  Database? db(String path) {
    final d = open[path];
    if (d != null) return d;
    if (!File(path).existsSync()) return null;
    final n = sqlite3.open(path);
    n.execute('CREATE VIRTUAL TABLE IF NOT EXISTS temp.v USING fts5vocab(main, p, row)');
    open[path] = n;
    return n;
  }

  // The word list made on the PC (instant); older indexes have none (slower, still fine).
  bool hasWordTable(Database d) =>
      d.select("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'words'").isNotEmpty;

  Object? run(String op, List args) {
    switch (op) {
      case 'close':
      {
        open.remove(args[0] as String)?.dispose();
        return null;
      }
      case 'meta':
      {
        final d = db(args[0] as String);
        if (d == null) return null;
        final r = d.select('SELECT v FROM meta WHERE k = ?', [args[1]]);
        return r.isEmpty ? null : r.first['v'] as String?;
      }
      case 'changes':
      {
        final d = db(args[0] as String);
        if (d == null) return 0;
        final local = (args[1] as Map).cast<String, String?>();
        final have = {
          for (final r in d.select('SELECT code, version FROM msgs')) r['code'] as String: r['version'] as String?,
        };
        var n = 0;
        for (final e in local.entries) {
          if (have[e.key] != e.value) n++;
        }
        n += have.keys.where((c) => !local.containsKey(c)).length;
        n += d.select('SELECT COUNT(DISTINCT code) AS n FROM m WHERE dead = 1').first['n'] as int;
        return n;
      }
      case 'addChanged':
      {
        final d = db(args[0] as String);
        if (d == null) return null;
        _addChanged(d, args[1] as String, (args[2] as Map).cast<String, List>(), hasWordTable(d));
        return null;
      }
      case 'words':
      {
        final d = db(args[0] as String);
        if (d == null) return const <WordHit>[];
        final w = args[1] as String;
        final table = hasWordTable(d) ? 'words' : 'temp.v';
        final rows = d.select(
            'SELECT term, doc, cnt FROM $table WHERE term >= ? AND term < ? ORDER BY cnt DESC LIMIT ?',
            [w, '$w￿', args[2]]);
        final list = [for (final r in rows) WordHit(r['term'] as String, r['cnt'] as int, r['doc'] as int)];
        // The exact word first.
        final i = list.indexWhere((h) => h.word == w);
        if (i > 0) list.insert(0, list.removeAt(i));
        return list;
      }
      case 'search':
      {
        final d = db(args[0] as String);
        if (d == null) return (const <ParaHit>[], 0);
        final rows = d.select(
            'SELECT m.code AS code, m.para AS para FROM p JOIN m ON m.rowid = p.rowid '
            'WHERE p MATCH ? AND m.dead = 0 ORDER BY p.rowid LIMIT ?',
            [args[1], args[2]]);
        final hits = [for (final r in rows) ParaHit(r['code'] as String, r['para'] as int)];
        var total = hits.length;
        if (total >= (args[2] as int)) {
          total = d.select(
              'SELECT COUNT(*) AS n FROM p JOIN m ON m.rowid = p.rowid WHERE p MATCH ? AND m.dead = 0',
              [args[1]]).first['n'] as int;
        }
        return (hits, total);
      }
      case 'verses':
      {
        final d = db(args[0] as String);
        if (d == null) return const <(int, int, int)>[];
        final rows = args.length > 3
            ? d.select('SELECT rowid AS r FROM p WHERE p MATCH ? AND rowid BETWEEN ? AND ? ORDER BY rowid LIMIT ?',
                [args[1], args[3], args[4], args[2]])
            : d.select('SELECT rowid AS r FROM p WHERE p MATCH ? ORDER BY rowid LIMIT ?', [args[1], args[2]]);
        return [
          for (final r in rows)
            ((r['r'] as int) ~/ 1000000, ((r['r'] as int) ~/ 1000) % 1000, (r['r'] as int) % 1000),
        ];
      }
    }
    return null;
  }

  inbox.listen((msg) {
    final m = msg as List;
    Object? result;
    try {
      result = run(m[1] as String, m[2] as List);
    } catch (_) {
      result = null;
    }
    out.send([m[0], result]);
  });
}

/// Adds new and corrected messages to the index, and hides removed / old ones.
/// [folder]: where the message files are; [local]: code -> [file, version].
void _addChanged(Database db, String folder, Map<String, List> local, bool wordTable) {
  final have = {
    for (final r in db.select('SELECT code, version FROM msgs')) r['code'] as String: r['version'] as String?,
  };
  final add = [
    for (final e in local.entries)
      if (have[e.key] != e.value[1]) e.key,
  ];
  final gone = [for (final c in have.keys) if (!local.containsKey(c)) c];
  if (add.isEmpty && gone.isEmpty) return;
  final texts = <String, List<String>>{};
  for (final code in add) {
    try {
      final j = jsonDecode(File('$folder/${local[code]![0]}').readAsStringSync());
      texts[code] = ((j as Map)['paragraphs'] as List).cast<String>();
    } catch (_) {}
  }
  try {
    db.execute('BEGIN');
    for (final code in [...gone, ...texts.keys]) {
      db.execute('UPDATE m SET dead = 1 WHERE code = ?', [code]);
      db.execute('DELETE FROM msgs WHERE code = ?', [code]);
    }
    var next = (db.select('SELECT COALESCE(MAX(rowid), 0) AS r FROM m').first['r'] as int) + 1;
    final insP = db.prepare('INSERT INTO p(rowid, t) VALUES (?, ?)');
    final insM = db.prepare('INSERT INTO m(rowid, code, para, dead) VALUES (?, ?, ?, 0)');
    final newWords = <String>{};
    for (final code in add) {
      final paras = texts[code];
      if (paras == null) continue;
      for (var i = 0; i < paras.length; i++) {
        insP.execute([next, searchText(paras[i])]);
        insM.execute([next, code, i]);
        if (wordTable) newWords.addAll(searchWords(paras[i]));
        next++;
      }
      db.execute('INSERT INTO msgs(code, version) VALUES (?, ?)', [code, local[code]![1]]);
    }
    insP.dispose();
    insM.dispose();
    // The word list follows (counts of the words in the new messages).
    if (newWords.isNotEmpty) {
      final get = db.prepare('SELECT cnt, doc FROM temp.v WHERE term = ?');
      final put = db.prepare('INSERT OR REPLACE INTO words(term, cnt, doc) VALUES (?, ?, ?)');
      for (final w in newWords) {
        final r = get.select([w]);
        if (r.isNotEmpty) put.execute([w, r.first['cnt'], r.first['doc']]);
      }
      get.dispose();
      put.dispose();
    }
    db.execute('COMMIT');
  } catch (_) {
    try {
      db.execute('ROLLBACK');
    } catch (_) {}
  }
}
