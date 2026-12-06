import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'local_files.dart';

/// One message paragraph that quotes a Bible verse.
class VerseRef {
  final String code;
  final int paragraph; // its place in the message (from 0)
  const VerseRef(this.code, this.paragraph);
}

/// Which message paragraphs quote each Bible verse — made on the PC by publish_books.bat
/// (tools/verse_refs.py, which finds references exactly as the messages underline them)
/// and downloaded with the messages: one small file per Bible book and language.
class VerseRefs {
  VerseRefs._();
  static final VerseRefs instance = VerseRefs._();

  /// Must match SCHEMA in tools/verse_refs.py.
  static const schema = 1;

  final Map<String, Map<String, List<VerseRef>>> _loaded = {}; // 'ta/43' -> 'ch:v' -> refs

  /// After the messages of [lang] were synced: downloads the Bible books whose list changed.
  Future<void> update(String lang, Future<Map<String, dynamic>?> Function(String path) getDoc) async {
    final meta = await getDoc('catalog/verse_refs_$lang');
    if (meta == null || meta['schema'] != schema) return;
    final cloud = (meta['books'] as Map?)?.cast<String, dynamic>() ?? const {};
    final versionsPath = 'verse_refs/$lang/versions.json';
    final have = ((await LocalFiles.instance.readJson(versionsPath)) as Map?)?.cast<String, dynamic>() ?? {};
    var changed = false;
    for (final e in cloud.entries) {
      if (have[e.key] == e.value) continue;
      final doc = await getDoc('verse_refs_$lang/${e.key}');
      final z = doc?['z'] as String?;
      if (z == null) continue;
      final text = await compute(_unzip, z);
      await LocalFiles.instance.writeString('verse_refs/$lang/${e.key}.json', text);
      have[e.key] = e.value;
      _loaded.remove('$lang/${e.key}');
      changed = true;
    }
    for (final b in have.keys.toList()) {
      if (!cloud.containsKey(b)) {
        have.remove(b);
        await LocalFiles.instance.delete('verse_refs/$lang/$b.json');
        _loaded.remove('$lang/$b');
        changed = true;
      }
    }
    if (changed) {
      await LocalFiles.instance.writeJson(versionsPath, have);
      _byMessage.remove(lang);
    }
  }

  Future<Map<String, List<VerseRef>>> _book(String lang, int book) async {
    final key = '$lang/$book';
    var data = _loaded[key];
    if (data == null) {
      data = {};
      try {
        final j = await LocalFiles.instance.readJson('verse_refs/$lang/$book.json');
        if (j is Map) {
          j.forEach((k, v) {
            data![k as String] = [
              for (final r in v as List) VerseRef(r[0] as String, (r[1] as num).toInt()),
            ];
          });
        }
      } catch (_) {}
      _loaded[key] = data;
    }
    return data;
  }

  /// The message paragraphs of [lang] that quote [book] [chapter]:[verse].
  Future<List<VerseRef>> of(String lang, int book, int chapter, int verse) async {
    final data = await _book(lang, book);
    return data['$chapter:$verse'] ?? const [];
  }

  /// The verses of [book] that a message paragraph (in any of [langs]) quotes, as
  /// chapter × 1000 + verse (the 🔗 beside those verses in the Bible).
  Future<Set<int>> quotedVerses(List<String> langs, int book) async {
    final out = <int>{};
    for (final l in langs) {
      (await _book(l, book)).forEach((k, refs) {
        if (refs.isEmpty) return;
        final i = k.indexOf(':');
        final c = int.tryParse(k.substring(0, i)), v = int.tryParse(k.substring(i + 1));
        if (c != null && v != null) out.add(c * 1000 + v);
      });
    }
    return out;
  }

  /// How many message paragraphs speak of each verse of [book] (chapter × 1000 + verse),
  /// counted in the first of [langs] that has the verse (the list opens in that language).
  Future<Map<int, int>> quotedCounts(List<String> langs, int book) async {
    final out = <int, int>{};
    for (final l in langs) {
      (await _book(l, book)).forEach((k, refs) {
        if (refs.isEmpty) return;
        final i = k.indexOf(':');
        final c = int.tryParse(k.substring(0, i)), v = int.tryParse(k.substring(i + 1));
        if (c != null && v != null) out.putIfAbsent(c * 1000 + v, () => refs.length);
      });
    }
    return out;
  }

  final Map<String, Future<Map<String, Map<int, List<int>>>>> _byMessage = {};

  /// For one message: each paragraph that quotes the Bible -> the verses it quotes, as
  /// book × 1000000 + chapter × 1000 + verse, in Bible order (the 🔗 beside paragraphs).
  Future<Map<int, List<int>>> forMessage(String lang, String code) async {
    try {
      final all = await (_byMessage[lang] ??= _buildByMessage(lang));
      return all[code.toUpperCase()] ?? const {};
    } catch (_) {
      _byMessage.remove(lang);
      return const {};
    }
  }

  Future<Map<String, Map<int, List<int>>>> _buildByMessage(String lang) async {
    final texts = <int, String>{};
    for (var b = 1; b <= 66; b++) {
      final s = await LocalFiles.instance.readString('verse_refs/$lang/$b.json');
      if (s != null) texts[b] = s;
    }
    if (texts.isEmpty) return const {};
    return compute(_invert, texts);
  }

  /// Whether the lists for [lang] are on the phone (downloaded at least once).
  Future<bool> ready(String lang) => LocalFiles.instance.exists('verse_refs/$lang/versions.json');
}

String _unzip(String z) => utf8.decode(gzip.decode(base64.decode(z)));

/// Bible book -> {"c:v": [[code, paragraph], ...]}  to  code -> paragraph -> verses.
Map<String, Map<int, List<int>>> _invert(Map<int, String> texts) {
  final out = <String, Map<int, List<int>>>{};
  texts.forEach((book, text) {
    final j = jsonDecode(text);
    if (j is! Map) return;
    j.forEach((k, refs) {
      final key = k as String;
      final i = key.indexOf(':');
      final c = int.tryParse(key.substring(0, i)), v = int.tryParse(key.substring(i + 1));
      if (c == null || v == null || refs is! List) return;
      final id = book * 1000000 + c * 1000 + v;
      for (final r in refs) {
        final code = (r[0] as String).toUpperCase();
        final p = (r[1] as num).toInt();
        (out.putIfAbsent(code, () => {}).putIfAbsent(p, () => [])).add(id);
      }
    });
  });
  for (final m in out.values) {
    for (final list in m.values) {
      final unique = list.toSet().toList()..sort();
      list
        ..clear()
        ..addAll(unique);
    }
  }
  return out;
}
