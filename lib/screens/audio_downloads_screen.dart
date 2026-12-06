import 'package:flutter/material.dart';

import '../data/audio.dart';
import '../widgets/audio_bar.dart';

/// The recordings on this phone: download all the English + Tamil recordings at once, see
/// what is downloaded and how much space it takes, and delete some to free space.
class AudioDownloadsScreen extends StatefulWidget {
  const AudioDownloadsScreen({super.key, this.titles = const {}, this.english = false});

  /// Opened from the English tab: in English, and only the English recordings (the
  /// English + Tamil ones belong to the Tamil tab).
  final bool english;

  /// Message titles by code (for the list).
  final Map<String, String> titles;

  @override
  State<AudioDownloadsScreen> createState() => _AudioDownloadsScreenState();
}

class _Item {
  _Item(this.store, this.code, this.bytes);
  final AudioStore store;
  final String code;
  final int bytes;
}

class _AudioDownloadsScreenState extends State<AudioDownloadsScreen> {
  List<_Item>? _items;
  final _all = DownloadAllAudio.instance;
  int _lastDone = -1;

  static const _stores = [('mx', 'EN + தமிழ்'), ('ta', 'தமிழ்'), ('en', 'English')];
  String _t(String ta, String en) => widget.english ? en : ta;

  @override
  void initState() {
    super.initState();
    _all.addListener(_onAll);
    _refresh();
  }

  @override
  void dispose() {
    _all.removeListener(_onAll);
    super.dispose();
  }

  void _onAll() {
    if (!mounted) return;
    // Each finished recording: the list of downloaded ones grows.
    if (_all.done != _lastDone) {
      _lastDone = _all.done;
      _refresh();
    }
    setState(() {});
  }

  Future<void> _refresh() async {
    final items = <_Item>[];
    for (final (lang, _) in _stores) {
      if (widget.english && lang != 'en') continue;
      final store = AudioStore.of(lang);
      final sizes = await store.downloadedSizes();
      for (final e in sizes.entries) {
        items.add(_Item(store, e.key, e.value));
      }
    }
    items.sort((a, b) => a.code.compareTo(b.code));
    if (mounted) setState(() => _items = items);
  }

  static String _size(int bytes) {
    if (bytes >= 1000 * 1000 * 1000) return '${(bytes / 1e9).toStringAsFixed(1)} GB';
    return '${(bytes / 1e6).round()} MB';
  }

  String _label(String lang) => _stores.firstWhere((s) => s.$1 == lang).$2;

  Future<void> _downloadAll(int missingBytes, int missingCount) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(_t('எல்லா ஒலி நாடாக்களையும் பதிவிறக்கவா?', 'Download all recordings?')),
        content: Text('$missingCount செய்திகள் · ${_size(missingBytes)}\n\n'
            'Wi-Fi-ல் இருக்கும்போது பதிவிறக்குவது நல்லது. போனில் அவ்வளவு இடம் இருக்கிறதா என்று பார்க்கவும்.\n\n'
            'பதிவிறக்கம் நடக்கும்போது செயலியை மூடாதீர்கள்; நிறுத்தினால், மீண்டும் தொடங்கும்போது மீதமுள்ளவை மட்டுமே பதிவிறக்கப்படும்.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(_t('வேண்டாம்', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(_t('பதிவிறக்கு', 'Download'))),
        ],
      ),
    );
    if (ok == true) _all.start(AudioStore.merged.codes.toList()..sort());
  }

  Future<void> _delete(List<_Item> items, {bool all = false}) async {
    final bytes = items.fold<int>(0, (s, i) => s + i.bytes);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(all ? _t('எல்லாவற்றையும் நீக்கவா?', 'Delete all?') : _t('இதை நீக்கவா?', 'Delete this?')),
        content: Text(_t('${_size(bytes)} இடம் கிடைக்கும். தேவைப்படும்போது மீண்டும் பதிவிறக்கலாம்.',
            'This frees ${_size(bytes)}. You can download it again any time.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(_t('வேண்டாம்', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(_t('நீக்கு', 'Delete'))),
        ],
      ),
    );
    if (ok != true) return;
    final engine = AudioEngine.instance;
    for (final i in items) {
      // Playing it now: stop first.
      final cur = engine.current;
      if (cur != null && cur.lang == i.store.lang && cur.code.toUpperCase() == i.code) await engine.close();
      await i.store.remove(i.code);
    }
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = _items;
    final merged = AudioStore.merged;
    final codes = merged.codes.toList();
    final totalBytes = codes.fold<int>(0, (s, c) => s + (merged.info(c)?.bytes ?? 0));
    final have = {for (final i in items ?? const <_Item>[]) if (i.store.lang == 'mx') i.code};
    final missing = [for (final c in codes) if (!have.contains(c)) c];
    final missingBytes = missing.fold<int>(0, (s, c) => s + (merged.info(c)?.bytes ?? 0));
    final used = (items ?? const <_Item>[]).fold<int>(0, (s, i) => s + i.bytes);

    return Scaffold(
      appBar: AppBar(title: Text(_t('ஒலிப்பதிவு பதிவிறக்கங்கள்', 'Audio downloads'))),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                // Download all (the English + Tamil recordings).
                if (codes.isNotEmpty && !widget.english)
                  Card(
                    margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('எல்லா ஒலி நாடாக்களும் (EN + தமிழ்)',
                              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          Text('${codes.length} செய்திகள் · மொத்தம் ${_size(totalBytes)}'),
                          Text('பதிவிறக்கப்பட்டவை: ${have.length} / ${codes.length}',
                              style: theme.textTheme.bodySmall),
                          const SizedBox(height: 12),
                          if (_all.running) ...[
                            LinearProgressIndicator(
                                value: _all.total == 0 ? null : _all.done / _all.total,
                                minHeight: 6,
                                borderRadius: BorderRadius.circular(3)),
                            const SizedBox(height: 6),
                            Text('${_all.done} / ${_all.total}', textAlign: TextAlign.right),
                            const SizedBox(height: 6),
                            OutlinedButton.icon(
                              onPressed: _all.stop,
                              icon: const Icon(Icons.stop_rounded),
                              label: const Text('நிறுத்து'),
                            ),
                          ] else if (missing.isEmpty)
                            const Row(children: [
                              Icon(Icons.check_circle),
                              SizedBox(width: 8),
                              Text('எல்லாம் பதிவிறக்கப்பட்டது'),
                            ])
                          else
                            FilledButton.icon(
                              onPressed: () => _downloadAll(missingBytes, missing.length),
                              icon: const Icon(Icons.download_rounded),
                              label: Text(have.isEmpty
                                  ? 'எல்லாவற்றையும் பதிவிறக்கு (${_size(missingBytes)})'
                                  : 'மீதமுள்ளவற்றை பதிவிறக்கு (${_size(missingBytes)})'),
                            ),
                          if (_all.error != null && !_all.running)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text('இணைய இணைப்பு இல்லாததால் நின்றது. மீண்டும் முயலவும்.',
                                  style: TextStyle(color: theme.colorScheme.error)),
                            ),
                        ],
                      ),
                    ),
                  ),
                // What is on the phone, to free space.
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(_t('இந்த போனில்: ${_size(used)}', 'On this phone: ${_size(used)}'),
                            style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800, color: theme.colorScheme.primary)),
                      ),
                      if (items.isNotEmpty && !_all.running)
                        TextButton.icon(
                          onPressed: () => _delete(items, all: true),
                          icon: const Icon(Icons.delete_sweep_outlined),
                          label: Text(_t('எல்லாவற்றையும் நீக்கு', 'Delete all')),
                        ),
                    ],
                  ),
                ),
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(_t('இன்னும் எந்த ஒலிப்பதிவும் பதிவிறக்கப்படவில்லை.', 'No recordings downloaded yet.')),
                  ),
                for (final i in items) ...[
                  ListTile(
                    leading: const Icon(Icons.volume_up_rounded),
                    title: Text(widget.titles[i.code] ?? i.code),
                    subtitle: Text('${i.code} · ${_label(i.store.lang)} · ${_size(i.bytes)}'),
                    trailing: IconButton(
                      tooltip: _t('நீக்கு', 'Delete'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _delete([i]),
                    ),
                  ),
                  const Divider(height: 1),
                ],
              ],
            ),
    );
  }
}
