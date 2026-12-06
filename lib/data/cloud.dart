import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../firebase_options.dart';
import 'library.dart';
import 'local_files.dart';
import 'search_db.dart';
import 'verse_refs.dart';
import 'news.dart';
import 'places.dart';
import 'audio.dart';
import 'series.dart';
import 'profile.dart';

/// Unpacks a compressed message (runs in a background isolate).
String _unpack(String z) => utf8.decode(gzip.decode(base64.decode(z)));

/// A new message on the cloud that is not on the phone yet (waiting for the reader to
/// choose "Download now").
class PendingMessage {
  final String code;
  final String title;
  final String lang;
  final bool translated; // marked "newly translated" when published
  const PendingMessage(this.code, this.title, this.lang, this.translated);
}

/// Result of checking the cloud for messages.
class SyncResult {
  final List<String> newTitles; // brand-new messages (shown to the user)
  final List<String> newCodes;
  final int corrected; // existing messages that were silently updated
  final List<PendingMessage> pending; // new ones not downloaded (fetchNew: false)
  const SyncResult(
      {this.newTitles = const [], this.newCodes = const [], this.corrected = 0, this.pending = const []});
  bool get hasNew => newTitles.isNotEmpty;
}

/// Downloads messages and the Bible from Firestore into the phone's private folder.
///
/// Firestore layout (written by tools/publish_books.py):
///   catalog/messages   {items: [{code, title, version}]}
///   messages/<code>    {code, title, version, json}
///   catalog/bible      {version, books}            books = books.json as text
///   bible_ta/<NN>      {json}
///   bible_en/<NN>      {json}
class Cloud {
  Cloud._();
  static final Cloud instance = Cloud._();

  static const _timeout = Duration(seconds: 30);

  bool get available => Firebase.apps.isNotEmpty || firebaseOptions != null;

  /// Makes sure Firebase is connected (it may not have finished when the app opened).
  /// If Firebase itself can't start on this phone, the plain web way is used instead.
  Future<void> _ready() async {
    if (Firebase.apps.isNotEmpty) return;
    final options = firebaseOptions;
    if (options != null) {
      try {
        await Firebase.initializeApp(options: options).timeout(const Duration(seconds: 20));
      } catch (_) {}
    }
    if (Firebase.apps.isEmpty) {
      if (options == null) throw StateError('Could not connect to the server');
      _useWeb = true;
    }
  }

  // ---------------- the plain web way (fallback) ----------------
  //
  // Some mobile networks (seen in Zimbabwe) block the special connection Firestore
  // normally uses, so the app said "the client is offline" although the internet
  // worked. Then the app reads the same documents over ordinary HTTPS (Firestore's
  // REST API), which works wherever web pages work. Once that was needed, it is used
  // for the rest of the time the app is open.

  bool _useWeb = false;

  String get _restBase {
    final o = firebaseOptions!;
    return 'https://firestore.googleapis.com/v1/projects/${o.projectId}/databases/(default)/documents';
  }

  /// A web request, tried again up to 4 times when a weak connection breaks
  /// ("connection abort", time-out, server busy).
  Future<dynamic> _restCall(String method, String url, {Object? body}) async {
    const waits = [2, 5, 10, 20]; // seconds before each new try
    for (var attempt = 0;; attempt++) {
      try {
        return await _restOnce(method, url, body: body);
      } catch (e) {
        final retry = e is SocketException ||
            e is HttpException ||
            e is TimeoutException ||
            e is HandshakeException ||
            e is _Busy;
        if (!retry || attempt >= waits.length) rethrow;
        await Future<void>.delayed(Duration(seconds: waits[attempt]));
      }
    }
  }

  Future<dynamic> _restOnce(String method, String url, {Object? body}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
    try {
      final req = await client.openUrl(method, Uri.parse(url)).timeout(_timeout);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(const Duration(minutes: 3));
      final text = await res.transform(utf8.decoder).join().timeout(const Duration(minutes: 3));
      if (res.statusCode == 404) return null;
      if (res.statusCode == 429 || res.statusCode >= 500) throw _Busy();
      if (res.statusCode >= 300) throw StateError('Server said ${res.statusCode}');
      return jsonDecode(text);
    } finally {
      client.close();
    }
  }

  /// One document by the web way (null if it isn't there).
  Future<Map<String, dynamic>?> _restGet(String path) async {
    final j = await _restCall('GET', '$_restBase/$path?key=${firebaseOptions!.apiKey}');
    if (j is! Map) return null;
    return _restFields(j['fields'] as Map?);
  }

  /// All documents of a collection by the web way: (id, data).
  Future<List<(String, Map<String, dynamic>)>> _restList(String collection) async {
    final out = <(String, Map<String, dynamic>)>[];
    String? page;
    do {
      final url = '$_restBase/$collection?pageSize=20&key=${firebaseOptions!.apiKey}'
          '${page == null ? '' : '&pageToken=${Uri.encodeQueryComponent(page)}'}';
      final j = await _restCall('GET', url);
      if (j is! Map) break;
      for (final d in (j['documents'] as List? ?? const [])) {
        final name = (d as Map)['name'] as String;
        out.add((name.substring(name.lastIndexOf('/') + 1), _restFields(d['fields'] as Map?)));
      }
      page = j['nextPageToken'] as String?;
    } while (page != null);
    return out;
  }

  static Map<String, dynamic> _restFields(Map? fields) => {
        for (final e in (fields ?? const {}).entries) e.key as String: _restValue(e.value as Map),
      };

  static dynamic _restValue(Map v) {
    if (v.containsKey('stringValue')) return v['stringValue'];
    if (v.containsKey('integerValue')) return int.tryParse('${v['integerValue']}');
    if (v.containsKey('doubleValue')) return (v['doubleValue'] as num).toDouble();
    if (v.containsKey('booleanValue')) return v['booleanValue'];
    if (v.containsKey('timestampValue')) return v['timestampValue'];
    if (v.containsKey('arrayValue')) {
      return [for (final e in ((v['arrayValue'] as Map)['values'] as List? ?? const [])) _restValue(e as Map)];
    }
    if (v.containsKey('mapValue')) return _restFields((v['mapValue'] as Map)['fields'] as Map?);
    return null;
  }

  static Map<String, dynamic> _toRest(Object? v) {
    if (v == null) return {'nullValue': null};
    if (v is bool) return {'booleanValue': v};
    if (v is int) return {'integerValue': '$v'};
    if (v is double) return {'doubleValue': v};
    if (v is DateTime) return {'timestampValue': v.toUtc().toIso8601String()};
    if (v is Map) {
      return {
        'mapValue': {
          'fields': {for (final e in v.entries) '${e.key}': _toRest(e.value)},
        },
      };
    }
    if (v is List) {
      return {
        'arrayValue': {'values': [for (final e in v) _toRest(e)]},
      };
    }
    return {'stringValue': '$v'};
  }

  /// The connection Firestore normally uses did not work (offline / blocked)?
  static bool _blocked(Object e) =>
      e is TimeoutException ||
      (e is FirebaseException && (e.code == 'unavailable' || e.code == 'deadline-exceeded'));

  /// A document's data: the normal way, or the web way when the normal way is blocked.
  Future<Map<String, dynamic>?> _getData(String path) async {
    if (!_useWeb) {
      try {
        return (await _get(path)).data();
      } catch (e) {
        if (!_blocked(e)) rethrow;
        _useWeb = true;
      }
    }
    return _restGet(path);
  }

  bool _configured = false;

  FirebaseFirestore get _db {
    final db = FirebaseFirestore.instance;
    if (!_configured) {
      _configured = true;
      // Don't keep a second copy of every downloaded message in Firestore's own cache:
      // the app saves them itself. (That cache made the phone very slow while hundreds
      // of new messages arrived.)
      try {
        db.settings = const Settings(persistenceEnabled: false);
      } catch (_) {}
    }
    return db;
  }

  Future<DocumentSnapshot<Map<String, dynamic>>> _get(String path) =>
      _db.doc(path).get(const GetOptions(source: Source.server)).timeout(_timeout);

  // ---------------- messages ----------------

  bool _syncing = false;

  /// Downloads new messages (Tamil and English) and silently replaces corrected ones.
  /// [onProgress] gets (done, total) while downloading.
  Future<SyncResult>? _running;

  ///
  /// [fetchNew] false: only corrections are downloaded; new messages are returned in
  /// [SyncResult.pending] so the reader can choose "Download now" or "Later" (their
  /// search index comes with them, when they are downloaded).
  Future<SyncResult> syncMessages({void Function(int done, int total)? onProgress, bool fetchNew = true}) async {
    // If a check is already running, wait for that one instead of starting another.
    while (_running != null) {
      try {
        await _running;
      } catch (_) {}
    }
    final run = _syncAll(onProgress: onProgress, fetchNew: fetchNew);
    _running = run;
    try {
      return await run;
    } finally {
      if (identical(_running, run)) _running = null;
    }
  }

  Future<SyncResult> _syncAll({void Function(int done, int total)? onProgress, bool fetchNew = true}) async {
    _syncing = true;
    try {
      await _ready();
      // The series list (Year / Series tab): small, updated when it changes.
      try {
        await _syncSeries();
      } catch (_) {}
      // Where each message was preached (shown in the message list).
      try {
        await _syncPlaces();
      } catch (_) {}
      // Which messages have a recording (the audio player).
      try {
        await _syncAudio();
      } catch (_) {}
      // English-only readers: just the English messages.
      if (appProfile.englishOnly) return await _syncLang('en', onProgress: onProgress, fetchNew: fetchNew);
      // Tamil first (it must succeed); English is optional (may not be uploaded yet).
      final ta = await _syncLang('ta', onProgress: onProgress, fetchNew: fetchNew);
      var en = const SyncResult();
      try {
        en = await _syncLang('en', onProgress: onProgress, fetchNew: fetchNew);
      } catch (_) {}
      return SyncResult(
        newTitles: [...ta.newTitles, ...en.newTitles],
        newCodes: [...ta.newCodes, ...en.newCodes],
        corrected: ta.corrected + en.corrected,
        pending: [...ta.pending, ...en.pending],
      );
    } finally {
      _syncing = false;
    }
  }

  /// Firestore: catalog/messages + messages/<code> (Tamil),
  ///            catalog/messages_en + messages_en/<code> (English).
  Future<SyncResult> _syncLang(String lang,
      {void Function(int done, int total)? onProgress, bool fetchNew = true}) async {
    final files = LocalFiles.instance;
    final folder = lang == 'en' ? 'messages_en' : 'messages';
    final catalogDoc = await _getData(lang == 'en' ? 'catalog/messages_en' : 'catalog/messages');
    final items = ((catalogDoc?['items'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();

    final localList = ((await files.readJson('$folder/index.json')) as List?)
            ?.cast<Map<String, dynamic>>() ??
        <Map<String, dynamic>>[];
    final local = {for (final e in localList) e['code'] as String: e};
    // A first download that was cut off part-way (weak network) and is now going on:
    // the rest are not "new messages" either.
    final unfinished = await files.readString('$folder/unfinished') != null;
    final firstDownload = local.isEmpty || unfinished;

    // New messages wait for the reader's "Download now" (unless fetchNew).
    final pending = <PendingMessage>[
      if (!fetchNew && !firstDownload)
        for (final it in items)
          if (!local.containsKey(it['code']))
            PendingMessage(it['code'] as String, '${it['title']}', lang, lang == 'ta' && it['nt'] == true),
    ];
    final waiting = {for (final p in pending) p.code};
    final toFetch = items.where((it) {
      if (waiting.contains(it['code'])) return false;
      final mine = local[it['code']];
      if (Library.instance.broken.contains('$lang/${(it['code'] as String).toUpperCase()}')) return true;
      return mine == null || mine['version'] != it['version'];
    }).toList();

    final newTitles = <String>[];
    final newCodes = <String>[];
    final newTranslated = <String>{}; // marked "newly translated" when published
    var corrected = 0;
    var done = 0;
    onProgress?.call(0, toFetch.length);

    // Fetch one message's text: the compressed copy (much smaller) when there is one.
    Future<String?> fetch(Map<String, dynamic> it) async {
      final code = it['code'] as String;
      if (it['z'] == true) {
        final z = (await _getData('${folder}_z/$code'))?['z'] as String?;
        // Unpacking runs in the background, so the screen never freezes.
        if (z != null) return compute(_unpack, z);
      }
      return (await _getData('$folder/$code'))?['json'] as String?;
    }

    // Several at a time, so hundreds of messages download quickly (fewer at a time on a
    // weak network, where the plain web way is used).
    final batch = _useWeb ? 2 : 4;
    var sinceSaved = 0;
    for (var start = 0; start < toFetch.length; start += batch) {
      final part = toFetch.sublist(start, (start + batch).clamp(0, toFetch.length));
      final texts = await Future.wait(part.map(fetch));
      for (var k = 0; k < part.length; k++) {
        final it = part[k];
        final json = texts[k];
        if (json == null) continue;
        final code = it['code'] as String;
        await files.writeString('$folder/$code.json', json);
        Library.instance.broken.remove('$lang/${code.toUpperCase()}');
        final isNew = !local.containsKey(code);
        local[code] = {
          'code': code,
          'title': it['title'],
          'file': '$code.json',
          'version': it['version'],
        };
        if (isNew && !firstDownload) {
          newTitles.add(it['title'] as String);
          newCodes.add(code);
          if (it['nt'] == true) newTranslated.add(code);
        } else if (!isNew) {
          corrected++;
        }
        done++;
      }
      onProgress?.call(done, toFetch.length);
      // Every few messages, remember what has arrived: if the connection breaks, pressing
      // Download again goes on from here instead of starting over.
      sinceSaved += part.length;
      if (sinceSaved >= 20) {
        sinceSaved = 0;
        if (firstDownload) await files.writeString('$folder/unfinished', '1');
        await files.writeJson('$folder/index.json',
            local.values.toList()..sort((a, b) => (a['code'] as String).compareTo(b['code'] as String)));
      }
      await Future<void>.delayed(const Duration(milliseconds: 30)); // let the screen breathe
    }
    await files.delete('$folder/unfinished');

    // Remove messages that were taken off the cloud.
    final cloudCodes = items.map((e) => e['code']).toSet();
    for (final code in local.keys.toList()) {
      if (!cloudCodes.contains(code)) {
        local.remove(code);
        await files.delete('$folder/$code.json');
      }
    }

    final index = local.values.toList()
      ..sort((a, b) => (a['code'] as String).compareTo(b['code'] as String));
    if (index.isNotEmpty || localList.isNotEmpty) {
      await files.writeJson('$folder/index.json', index);
    }
    // The search index (made on the PC by publish_books.bat): downloaded with the
    // messages, so search is instant as soon as the app opens; then kept up to date.
    // While new messages wait for "Download now", the index waits too (it already lists
    // them), so search never offers a message that is not on the phone.
    if (pending.isEmpty) {
      try {
        await SearchDb.instance.update(lang, _getData);
      } catch (_) {}
    }
    // For each Bible verse, the messages that quote it (the Bible's "Messages" button).
    try {
      await VerseRefs.instance.update(lang, _getData);
    } catch (_) {}
    // Remember them for ⋮ → Notifications (orange dot).
    final now = DateTime.now();
    await NewsStore.instance.add([
      for (var i = 0; i < newCodes.length; i++)
        NewsItem(
            code: newCodes[i],
            title: newTitles[i],
            lang: lang,
            at: now,
            translated: lang == 'ta' && newTranslated.contains(newCodes[i])),
    ]);
    return SyncResult(newTitles: newTitles, newCodes: newCodes, corrected: corrected, pending: pending);
  }

  // ---------------- Series ----------------

  /// catalog/series {version, json}: the message series, saved as series.json.
  Future<void> _syncSeries() async {
    final files = LocalFiles.instance;
    final data = await _getData('catalog/series');
    final json = data?['json'] as String?;
    final version = data?['version']?.toString();
    if (json == null || version == null) return;
    final mine = await files.readString('series.version');
    if (mine == version && await files.readString('series.json') != null) return;
    await files.writeString('series.json', json);
    await files.writeString('series.version', version);
    SeriesStore.instance.reload();
  }

  /// catalog/places {version, json}: code -> place (e.g. "Oakland CA"), saved as places.json.
  Future<void> _syncPlaces() async {
    final files = LocalFiles.instance;
    final data = await _getData('catalog/places');
    final json = data?['json'] as String?;
    final version = data?['version']?.toString();
    if (json == null || version == null) return;
    final mine = await files.readString('places.version');
    if (mine == version && await files.readString('places.json') != null) return;
    await files.writeString('places.json', json);
    await files.writeString('places.version', version);
    await PlaceStore.instance.load(again: true);
  }

  /// catalog/audio and catalog/audio_ta {version, json}: code -> recording (link, seconds,
  /// bytes), saved as audio_index.json / audio_index_ta.json.
  Future<void> _syncAudio() async {
    for (final store in [AudioStore.english, AudioStore.tamil, AudioStore.merged]) {
      final files = LocalFiles.instance;
      final name = store.indexFile.replaceAll('.json', '');
      final data = await _getData(
          store.lang == 'en' ? 'catalog/audio' : (store.lang == 'mx' ? 'catalog/audio_mx' : 'catalog/audio_ta'));
      final json = data?['json'] as String?;
      final version = data?['version']?.toString();
      if (json == null || version == null) continue;
      final mine = await files.readString('$name.version');
      if (mine == version && await files.readString(store.indexFile) != null) continue;
      await files.writeString(store.indexFile, json);
      await files.writeString('$name.version', version);
      await store.load(again: true);
    }
    // While online: bring the timings of the recordings already on the phone up to date
    // (new switch points for English + Tamil, corrected times), so they work offline too.
    for (final store in [AudioStore.tamil, AudioStore.english]) {
      unawaited(store.refreshTimings().catchError((_) {}));
    }
  }

  /// audio/<code> (English) or audio_ta/<code> (Tamil): when each paragraph and sentence
  /// starts in that message's recording.
  Future<Map<String, dynamic>?> audioTimes(String code, String lang) async {
    await _ready();
    return _getData(lang == 'en' ? 'audio/$code' : (lang == 'mx' ? 'audio_mx/$code' : 'audio_ta/$code'));
  }

  // ---------------- Feedback ----------------

  /// Sends one feedback (≤ 200 letters). Only the app owner can read feedback.
  Future<void> sendFeedback({
    required String text,
    String? name,
    String? contact,
    required Map<String, dynamic> about,
  }) async {
    await _ready();
    final fields = {
      'text': text,
      'name': name ?? '',
      'contact': contact ?? '',
      'seen': false,
      ...about,
    };
    if (!_useWeb) {
      try {
        await _db.collection('feedback').add({...fields, 'createdAt': FieldValue.serverTimestamp()}).timeout(_timeout);
        return;
      } catch (e) {
        if (!_blocked(e)) rethrow;
        _useWeb = true;
      }
    }
    await _restCall('POST', '$_restBase/feedback?key=${firebaseOptions!.apiKey}', body: {
      'fields': {for (final e in {...fields, 'createdAt': DateTime.now()}.entries) e.key: _toRest(e.value)},
    });
  }

  // ---------------- Bible ----------------

  /// Downloads the Tamil Bible and the English KJV (66 + 66 books).
  Future<void> downloadBible({void Function(int done, int total)? onProgress}) async {
    await _ready();
    final files = LocalFiles.instance;
    final meta = await _getData('catalog/bible');
    final booksJson = meta?['books'] as String?;
    if (booksJson == null) throw StateError('Bible is not uploaded yet');

    final langs = appProfile.englishOnly ? const ['en'] : const ['ta', 'en'];
    final total = 66 * langs.length;
    var done = 0;
    onProgress?.call(0, total);
    for (final lang in langs) {
      var docs = <(String, Map<String, dynamic>)>[];
      if (!_useWeb) {
        try {
          final snap = await _db
              .collection('bible_$lang')
              .get(const GetOptions(source: Source.server))
              .timeout(const Duration(minutes: 3));
          docs = [for (final d in snap.docs) (d.id, d.data())];
        } catch (e) {
          if (!_blocked(e)) rethrow;
          _useWeb = true;
        }
      }
      if (_useWeb) docs = await _restList('bible_$lang');
      for (final (id, data) in docs) {
        final json = data['json'] as String?;
        if (json == null) continue;
        await files.writeString('bible/$lang/$id.json', json);
        done++;
        onProgress?.call(done, total);
      }
    }
    await files.writeString('bible/books.json', booksJson);
    await files.setBibleDownloaded(true);
    // The Bible's search index (instant word / verse search), with the Bible.
    await syncBibleSearch();
  }

  /// Downloads the Bible search index(es) if missing or changed (quietly).
  Future<void> syncBibleSearch() async {
    try {
      await _ready();
      await SearchDb.instance.updateBible(appProfile.englishOnly ? const ['en'] : const ['ta', 'en'], _getData);
    } catch (_) {}
  }
}

/// The server was busy or had a passing problem (try again).
class _Busy implements Exception {
  @override
  String toString() => 'The server is busy';
}
