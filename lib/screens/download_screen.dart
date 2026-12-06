import 'package:flutter/material.dart';

import '../data/cloud.dart';
import '../data/library.dart';
import '../data/profile.dart';
import '../data/local_files.dart';
import '../widgets/progress_picture.dart';
import 'main_menu_screen.dart';
import '../l10n.dart';

/// Asks the user to download the Messages and/or the Bible to the phone.
///
/// [firstRun]: shown once after the welcome screen; continues to the main menu.
/// Otherwise it is opened from the main menu and returns true when done.
class DownloadScreen extends StatefulWidget {
  final bool offerMessages;
  final bool offerBible;
  final bool firstRun;
  /// Ticked from the start (when offered); otherwise offered unticked, for the user to add.
  final bool checkMessages;
  final bool checkBible;

  const DownloadScreen({
    super.key,
    this.offerMessages = true,
    this.offerBible = true,
    this.firstRun = false,
    this.checkMessages = true,
    this.checkBible = true,
  });

  @override
  State<DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<DownloadScreen> {
  late bool _messages = widget.offerMessages && widget.checkMessages;
  late bool _bible = widget.offerBible && widget.checkBible;
  bool _busy = false;
  String _status = '';
  double? _progress;
  String _phase = ''; // 'm' messages, 'b' Bible: the picture starts again for each
  String? _error;

  Future<void> _download() async {
    setState(() {
      _busy = true;
      _error = null;
      _phase = '${_bible ? 'b' : ''}${_messages ? 'm' : ''}';
      _progress = null;
      _status = _bible && _messages
          ? tr('வேதாகமமும் செய்திகளும் பதிவிறக்கம்… / Downloading the Bible and the messages…')
          : _bible
              ? tr('வேதாகமம் பதிவிறக்கம்… / Downloading Bible…')
              : tr('செய்திகள் பதிவிறக்கம்… / Downloading messages…');
    });
    // Both at the same time; the picture shows how far the two are together.
    final parts = <String, double>{};
    void moved(String k, double v) {
      if (!mounted) return;
      parts[k] = v.clamp(0.0, 1.0);
      final n = (_bible ? 1 : 0) + (_messages ? 1 : 0);
      setState(() => _progress = parts.values.fold<double>(0, (a, b) => a + b) / n);
    }

    Future<void> bible() async {
      await Cloud.instance.downloadBible(onProgress: (d, t) => moved('b', t == 0 ? 0 : d / t));
      if (!await LocalFiles.instance.hasBibleFiles) {
        throw StateError('The Bible was not received');
      }
      moved('b', 1);
    }

    Future<void> messages() async {
      await Cloud.instance.syncMessages(onProgress: (d, t) => moved('m', t == 0 ? 0 : d / t));
      Library.instance.reload();
      if (!await LocalFiles.instance.hasMessageFiles) {
        throw StateError('No messages were received');
      }
      await LocalFiles.instance.setMessagesDownloaded(true);
      moved('m', 1);
    }

    try {
      await Future.wait([if (_bible) bible(), if (_messages) messages()]);
      await LocalFiles.instance.markSetupDone();
      if (!mounted) return;
      _finish(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = tr('பதிவிறக்கம் தோல்வி. இணைய இணைப்பைச் சரிபார்த்து மீண்டும் முயலவும்.\n'
            'வந்தவை சேமிக்கப்பட்டுள்ளன: மீண்டும் பதிவிறக்கினால் அங்கிருந்து தொடரும்.\n'
            'Download failed. Check your internet connection and try again.\n'
            'What has arrived is kept: pressing Download again goes on from there.\n(${_short(e)})');
      });
    }
  }

  /// The error in a few words (without long web addresses).
  static String _short(Object e) {
    final t = e.toString().replaceAll(RegExp(r',?\s*uri\s*=\s*\S+'), '').replaceAll(RegExp(r'https?://\S+'), '');
    return t.length > 120 ? '${t.substring(0, 120)}…' : t;
  }

  Future<void> _later() async {
    await LocalFiles.instance.markSetupDone();
    if (mounted) _finish(false);
  }

  void _finish(bool downloaded) {
    if (widget.firstRun) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MainMenuScreen()),
      );
    } else {
      Navigator.of(context).pop(downloaded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.firstRun,
        title: const Tr('பதிவிறக்கம் / Download'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            appProfile.englishOnly
                ? Text('Bible and Messages download', style: theme.textTheme.bodyLarge)
                : Tr('வேதாகமம் மற்றும் செய்திகள் பதிவிறக்கம் / Bible and Messages download',
                    style: theme.textTheme.bodyLarge?.copyWith(height: 1.5)),
            const SizedBox(height: 20),
            if (widget.offerBible)
              CheckboxListTile(
                value: _bible,
                onChanged: _busy ? null : (v) => setState(() => _bible = v ?? false),
                title: const Tr('பரிசுத்த வேதாகமம் / Holy Bible'),
                subtitle: Text(appProfile.englishOnly ? 'English (KJV) · ~5 MB' : 'தமிழ் + English (KJV) · ~17 MB'),
              ),
            if (widget.offerMessages)
              CheckboxListTile(
                value: _messages,
                onChanged: _busy ? null : (v) => setState(() => _messages = v ?? false),
                title: const Tr('செய்திகள் / Messages'),
              ),
            const SizedBox(height: 24),
            if (_busy) ...[
              Text(_status, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              // The progress: Hofmann's picture of the Lord, first drawn in pencil, then
              // coming in its colours from the bottom to the top as the download goes on.
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.45),
                  child: ProgressPicture(key: ValueKey(_phase), progress: _progress ?? 0),
                ),
              ),
              const SizedBox(height: 24),
            ],
            if (_error != null) ...[
              Text(_error!, style: TextStyle(color: theme.colorScheme.error, height: 1.5)),
              const SizedBox(height: 16),
            ],
            FilledButton.icon(
              onPressed: _busy || (!_messages && !_bible) ? null : _download,
              icon: const Icon(Icons.download),
              label: const Tr('பதிவிறக்கு / Download'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _busy ? null : _later,
              child: const Tr('பின்னர் / Later'),
            ),
          ],
        ),
      ),
    );
  }
}
