import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'prefs.dart';
import 'profile.dart';

/// One newly published message — or a new version of the app (kind 'app').
class NewsItem {
  final String code; // message code; for 'app': the new version's number
  final String title;
  final String lang; // 'ta' or 'en' ('all' for 'app')
  final DateTime at;
  final String kind; // 'msg' or 'app'
  final bool shown; // the pop-up about it was shown already
  /// A newly translated Tamil message (marked so when publishing); otherwise an
  /// additional message (other translators' books, VGR, English …).
  final bool translated;
  const NewsItem({
    required this.code,
    required this.title,
    required this.lang,
    required this.at,
    this.kind = 'msg',
    this.shown = false,
    this.translated = false,
  });

  bool get isApp => kind == 'app';
  String get key => '$kind/$lang/$code';

  NewsItem asShown() =>
      NewsItem(code: code, title: title, lang: lang, at: at, kind: kind, shown: true, translated: translated);

  Map<String, dynamic> toJson() =>
      {'c': code, 't': title, 'l': lang, 'a': at.millisecondsSinceEpoch, 'k': kind, 's': shown, 'n': translated};
  factory NewsItem.fromJson(Map<String, dynamic> j) => NewsItem(
        code: j['c'] as String,
        title: j['t'] as String,
        lang: j['l'] as String? ?? 'ta',
        at: DateTime.fromMillisecondsSinceEpoch((j['a'] as num?)?.toInt() ?? 0),
        kind: j['k'] as String? ?? 'msg',
        // Saved before pop-ups existed: don't pop them up now.
        shown: j['s'] as bool? ?? true,
        translated: j['n'] as bool? ?? false,
      );
}

/// "Notifications" in the ⋮ menu: the messages published lately, and whether the
/// reader has looked at them yet (orange dot on ⋮ until they do).
class NewsStore extends ChangeNotifier {
  NewsStore._();
  static final NewsStore instance = NewsStore._();

  static const _max = 60;
  List<NewsItem> _items = [];
  bool _unseen = false;
  bool _loaded = false;

  /// Newest first; only the languages this profile reads.
  List<NewsItem> get items => appProfile.englishOnly
      ? _items.where((i) => i.lang == 'en' || i.isApp).toList()
      : List.unmodifiable(_items);

  /// News whose pop-up has not been shown yet.
  List<NewsItem> get toAnnounce => items.where((i) => !i.shown).toList();

  /// True when something new was published that the reader has not opened yet.
  bool get unseen => _unseen && items.isNotEmpty;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await Prefs.instance.getString('news');
      if (raw != null) {
        _items = (jsonDecode(raw) as List).map((e) => NewsItem.fromJson(e as Map<String, dynamic>)).toList();
      }
      _unseen = await Prefs.instance.getBool('news_unseen') ?? false;
    } catch (_) {}
    notifyListeners();
  }

  /// Called after a check for new messages found some.
  Future<void> add(List<NewsItem> fresh) async {
    if (fresh.isEmpty) return;
    await load();
    final keys = {for (final f in fresh) f.key};
    _items = [
      ...fresh,
      ..._items.where((i) => !keys.contains(i.key)),
    ].take(_max).toList();
    _unseen = true;
    notifyListeners();
    await _save();
  }

  /// A new app version is on Google Play (once per version).
  Future<void> addAppUpdate(int versionCode) async {
    await load();
    if (_items.any((i) => i.isApp && i.code == '$versionCode')) return;
    _items.removeWhere((i) => i.isApp); // only the newest version matters
    await add([
      NewsItem(code: '$versionCode', title: 'LivingWord', lang: 'all', at: DateTime.now(), kind: 'app'),
    ]);
  }

  /// The app was updated (this version or newer is installed): that news goes.
  Future<void> removeAppUpdatesUpTo(int installedVersionCode) async {
    await load();
    final before = _items.length;
    _items.removeWhere((i) => i.isApp && (int.tryParse(i.code) ?? 0) <= installedVersionCode);
    if (_items.length == before) return;
    if (items.isEmpty) _unseen = false;
    notifyListeners();
    await _save();
  }

  /// The pop-up was closed with ×: the news stays in Notifications (orange dot),
  /// but does not pop up again.
  Future<void> markShown(Iterable<NewsItem> news) async {
    final keys = {for (final n in news) n.key};
    _items = [for (final i in _items) keys.contains(i.key) ? i.asShown() : i];
    notifyListeners();
    await _save();
  }

  /// The pop-up was closed with OK: the reader has seen it; it leaves Notifications.
  Future<void> dismiss(Iterable<NewsItem> news) async {
    final keys = {for (final n in news) n.key};
    _items.removeWhere((i) => keys.contains(i.key));
    if (items.isEmpty) _unseen = false;
    notifyListeners();
    await _save();
  }

  /// A message was opened: it is no longer news, so it leaves Notifications.
  Future<void> markRead(String code, String lang) async {
    await load();
    final before = _items.length;
    _items.removeWhere((i) => !i.isApp && i.lang == lang && i.code.toUpperCase() == code.toUpperCase());
    if (_items.length == before) return;
    if (items.isEmpty) _unseen = false;
    notifyListeners();
    await _save();
  }

  /// The reader opened Notifications and saw the names: they are cleared (for the
  /// languages this profile reads), and the orange dot goes away.
  Future<List<NewsItem>> takeAll() async {
    await load();
    final shown = items;
    final english = appProfile.englishOnly;
    _items = english ? _items.where((i) => i.lang != 'en' && !i.isApp).toList() : [];
    _unseen = false;
    notifyListeners();
    await _save();
    return shown;
  }

  Future<void> _save() async {
    await Prefs.instance.set('news', jsonEncode(_items.map((i) => i.toJson()).toList()));
    await Prefs.instance.set('news_unseen', _unseen);
  }
}
