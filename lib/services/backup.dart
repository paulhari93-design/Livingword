import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';

import '../data/bible_progress.dart';
import '../data/bookmarks.dart';
import '../data/notes.dart';
import '../data/prefs.dart';
import '../data/progress.dart';
import '../data/reader_store.dart';
import '../l10n.dart';

/// Backup and restore of the reader's own things: highlights (messages and Bible), MyNotes,
/// bookmarks, reading history and progress, where each note / message / recording was left.
/// Saved as one small file the user keeps (Google Drive, WhatsApp to self, a new phone...).
/// No sign-in. The messages, the Bible and the recordings are not in it: they download again.
class Backup {
  static const _app = 'LivingWord';

  /// What belongs to the reader (everything else is settings or downloads).
  static bool _personal(String key) =>
      key.startsWith('highlights_') ||
      key.startsWith('note_pos_') ||
      key.startsWith('audio_pos_') ||
      const {
        'notes',
        'active_note',
        'bookmarks',
        'history',
        'bible_progress',
        'last_message',
        'last_bible',
        'audio_recent',
      }.contains(key);

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// ⋮ → Advanced settings → Save a backup.
  static Future<void> save(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final all = await Prefs.instance.snapshot();
      final data = {for (final e in all.entries) if (_personal(e.key)) e.key: e.value};
      final now = DateTime.now();
      final file = {
        'app': _app,
        'kind': 'backup',
        'version': 1,
        'saved': now.toIso8601String(),
        'data': data,
      };
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(file)));
      final name = 'LivingWord_backup_${now.year}-${_two(now.month)}-${_two(now.day)}.json';
      final path = await FlutterFileDialog.saveFile(
        params: SaveFileDialogParams(data: bytes, fileName: name, mimeTypesFilter: ['application/json']),
      );
      if (path == null) return; // (cancelled)
      messenger.showSnackBar(SnackBar(
          content: Tr('பிரதி சேமிக்கப்பட்டது / Backup saved: $name'), duration: const Duration(seconds: 4)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Tr('சேமிக்க முடியவில்லை / Could not save the backup ($e)')));
    }
  }

  /// ⋮ → Advanced settings → Restore from a backup.
  static Future<void> restore(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    Map<String, dynamic> data;
    String saved = '';
    try {
      final path = await FlutterFileDialog.pickFile(
        params: OpenFileDialogParams(fileExtensionsFilter: ['json']),
      );
      if (path == null) return; // (cancelled)
      final j = jsonDecode(await File(path).readAsString());
      if (j is! Map || j['app'] != _app || j['kind'] != 'backup' || j['data'] is! Map) {
        messenger.showSnackBar(const SnackBar(
            content: Tr('இது LivingWord பிரதி அல்ல / This is not a LivingWord backup file')));
        return;
      }
      data = Map<String, dynamic>.from(j['data'] as Map)..removeWhere((k, _) => !_personal(k));
      saved = (j['saved'] as String?)?.split('T').first ?? '';
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Tr('படிக்க முடியவில்லை / Could not read the file ($e)')));
      return;
    }
    if (!context.mounted) return;

    // What is in it, so the reader knows what they are restoring.
    int count(String key) {
      try {
        final v = data[key];
        if (v is String) {
          final d = jsonDecode(v);
          if (d is List) return d.length;
          if (d is Map) return d.length;
        }
      } catch (_) {}
      return 0;
    }

    final notes = count('notes'), marks = data.keys.where((k) => k.startsWith('highlights_')).length;
    final bookmarks = count('bookmarks'), read = count('history');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Tr('சேமித்த பிரதியிலிருந்து மீட்டெடுக்கவா? / Restore this backup?'),
        content: Tr('சேமித்த நாள் $saved / Saved on $saved\n\n'
            'குறிப்புகள் $notes · வண்ணமிட்ட செய்திகள்/அதிகாரங்கள் $marks · புத்தகக்குறிகள் $bookmarks · வாசித்தவை $read'
            ' / Notes $notes · marked messages/chapters $marks · bookmarks $bookmarks · read $read\n\n'
            'இந்த போனில் உள்ள குறிப்புகள், வண்ணங்கள், புத்தகக்குறிகள், வாசிப்பு வரலாறு இதனால் மாற்றப்படும்.'
            ' / The notes, highlights, bookmarks and reading history on this phone are replaced by the backup.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Tr('வேண்டாம் / Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Tr('மீட்டெடு / Restore')),
        ],
      ),
    );
    if (ok != true) return;

    try {
      final all = await Prefs.instance.snapshot();
      await Prefs.instance.setAll({
        // What this phone has now goes, then the backup comes in (one write).
        for (final k in all.keys) if (_personal(k)) k: null,
        ...data,
      });
      // The open lists read again what is now saved.
      await NotesStore.instance.reload();
      await BookmarkStore.instance.reload();
      await ReadingProgress.instance.reload();
      await BibleProgress.instance.reload();
      for (final k in data.keys.where((k) => k.startsWith('highlights_'))) {
        HighlightEvents.instance.changed(k.substring('highlights_'.length));
      }
      messenger.showSnackBar(
          const SnackBar(content: Tr('மீட்டெடுக்கப்பட்டது / Restored'), duration: Duration(seconds: 3)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Tr('மீட்டெடுக்க முடியவில்லை / Could not restore ($e)')));
    }
  }
}
