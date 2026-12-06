import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'local_files.dart';
import 'prefs.dart';
import 'profile.dart';
import 'tamil_roman.dart';

/// One book of the Bible, as listed in bible/books.json.
class BibleBookInfo {
  final int number; // 1..66
  final String english;
  final String tamil;
  final int chapterCount;
  final String file;

  const BibleBookInfo({
    required this.number,
    required this.english,
    required this.tamil,
    required this.chapterCount,
    required this.file,
  });

  bool get isOldTestament => number <= 39;

  factory BibleBookInfo.fromJson(Map<String, dynamic> j) => BibleBookInfo(
        number: j['n'] as int,
        english: j['en'] as String,
        tamil: j['ta'] as String,
        chapterCount: j['ch'] as int,
        file: j['f'] as String,
      );

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return tamil.contains(q) || english.toLowerCase().contains(q) || romanMatch(tamil, q);
  }
}

/// Which Bible text to show.
enum BibleLang { tamil, english }

/// How the reader shows the text: Tamil, English (KJV), or both under each other.
enum BibleMode { tamil, english, both }

/// The chosen Bible language, shared by the book list and the reader, and remembered.
class BibleModeController extends ValueNotifier<BibleMode> {
  BibleModeController() : super(BibleMode.tamil) {
    _load();
    // Changing the language (English only / English + Tamil) changes what is shown.
    appProfile.addListener(notifyListeners);
  }
  static const _key = 'bible_mode';

  /// English only: always the English Bible (KJV), whatever was chosen before.
  @override
  BibleMode get value => appProfile.englishOnly
      ? BibleMode.english
      : (appProfile.tamilOnly ? BibleMode.tamil : super.value); // Tamil only: always the Tamil Bible

  Future<void> _load() async {
    try {
      final saved = await Prefs.instance.getString(_key);
      value = BibleMode.values.firstWhere((m) => m.name == saved, orElse: () => BibleMode.tamil);
    } catch (_) {}
  }

  Future<void> set(BibleMode mode) async {
    value = mode;
    try {
      await Prefs.instance.set(_key, mode.name);
    } catch (_) {}
  }
}

final bibleMode = BibleModeController();

/// In "Both": true = split view (Tamil above, English below, each scrolling),
/// false = normal view (each Tamil verse with its English under it). Remembered.
class BibleSplitController extends ValueNotifier<bool> {
  BibleSplitController() : super(true) {
    _load();
  }
  static const _key = 'bible_split';

  Future<void> _load() async {
    final saved = await Prefs.instance.getBool(_key);
    if (saved != null) value = saved;
  }

  Future<void> set(bool split) async {
    value = split;
    await Prefs.instance.set(_key, split);
  }
}

final bibleSplit = BibleSplitController();

/// Loads the downloaded Tamil Bible and English KJV from the phone (cached after first load).
/// Sources: github.com/aruljohn/Bible-tamil and github.com/aruljohn/Bible-kjv (MIT licence).
class Bible {
  Bible._();
  static final Bible instance = Bible._();

  List<BibleBookInfo>? _books;
  final Map<String, List<List<String>>> _chapters = {}; // 'lang-book' -> chapters -> verses

  Future<List<BibleBookInfo>> books() async {
    if (_books != null) return _books!;
    final raw = await LocalFiles.instance.readString('bible/books.json');
    if (raw == null) return const [];
    _books = (jsonDecode(raw) as List)
        .map((e) => BibleBookInfo.fromJson(e as Map<String, dynamic>))
        .toList();
    return _books!;
  }

  /// All chapters of a book; each chapter is a list of verse texts (verse 1 at index 0).
  Future<List<List<String>>> chapters(BibleBookInfo book, [BibleLang lang = BibleLang.tamil]) async {
    final key = '${lang.name}-${book.number}';
    final cached = _chapters[key];
    if (cached != null) return cached;
    final folder = lang == BibleLang.tamil ? 'bible/ta' : 'bible/en';
    final raw = await LocalFiles.instance.readString('$folder/${book.file}');
    if (raw == null) return const [];
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final list = (data['c'] as List).map((c) => (c as List).cast<String>()).toList();
    _chapters[key] = list;
    return list;
  }
}
