import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/cloud.dart';
import '../data/library.dart';
import '../data/local_files.dart';
import '../services/app_update.dart';
import '../widgets/news_popup.dart';
import '../services/push.dart';
import 'bible_books_screen.dart';
import 'home_screen.dart';
import '../data/profile.dart';
import '../widgets/more_menu.dart';
import '../l10n.dart';
import '../theme/reading_theme.dart';
import '../widgets/progress_picture.dart';

/// The two main choices: the Bible and the Messages.
/// Also checks for new / corrected messages each time the app opens.
class MainMenuScreen extends StatefulWidget {
  const MainMenuScreen({super.key});

  @override
  State<MainMenuScreen> createState() => _MainMenuScreenState();
}

class _MainMenuScreenState extends State<MainMenuScreen> {
  @override
  void initState() {
    super.initState();
    Push.pings.addListener(_checkForNew);
    appProfile.addListener(_profileChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkForNew());
    _loadHave();
  }

  // What is on the phone. Before a download its card (and the picture) has no colour.
  bool? _haveBible, _haveMessages; // null until known (then nothing is shown yet)
  String? _busy; // 'bible' / 'messages' while downloading
  double? _progress;

  Future<void> _loadHave() async {
    final b = await LocalFiles.instance.bibleDownloaded;
    final m = await LocalFiles.instance.messagesDownloaded;
    if (mounted) {
      setState(() {
        _haveBible = b;
        _haveMessages = m;
      });
    }
  }

  @override
  void dispose() {
    Push.pings.removeListener(_checkForNew);
    appProfile.removeListener(_profileChanged);
    super.dispose();
  }

  void _profileChanged() {
    if (mounted) setState(() {});
  }

  DateTime? _lastCheck;

  /// Silently replaces corrected messages; new ones are offered by name with
  /// "Download now" / "Download later".
  Future<void> _checkForNew() async {
    // A notification and opening the app can come together: check at most every 20 s.
    final now = DateTime.now();
    if (_lastCheck != null && now.difference(_lastCheck!) < const Duration(seconds: 20)) return;
    _lastCheck = now;
    // A new version of the app on Google Play?
    await AppUpdate.check();
    if (await LocalFiles.instance.messagesDownloaded) {
      try {
        // Corrections come quietly; new messages wait for "Download now".
        final result = await Cloud.instance.syncMessages(fetchNew: false);
        if (result.hasNew || result.corrected > 0) Library.instance.reload();
        if (result.pending.isNotEmpty) await NewMessagesPrompt.offer(result.pending);
      } catch (_) {
        // No internet: try again next time.
      }
    }
    // The Bible's search index (for phones that downloaded the Bible before it existed).
    if (await LocalFiles.instance.hasBibleFiles) await Cloud.instance.syncBibleSearch();
    // New messages / new version: a pop-up (OK = seen; × = keep in Notifications).
    await NewsPopup.showIfAny();
  }

  /// Asks "Download the Bible / the Messages?"; then downloads it here, the progress on
  /// its card and in the picture (drawn in pencil, then coloured from the bottom up).
  Future<bool> _ensureDownloaded({required bool bible}) async {
    if ((bible ? _haveBible : _haveMessages) == true) return true;
    if (_busy != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('பதிவிறக்கம் நடக்கிறது, சற்று பொறுக்கவும். / Downloading, please wait.')),
      ));
      return false;
    }
    final mb = _sizeMb(bible);
    final size = bible
        ? (appProfile.englishOnly ? 'English (KJV) · ~$mb MB' : 'தமிழ் + English (KJV) · ~$mb MB')
        : (appProfile.englishOnly ? 'English · ~$mb MB' : 'தமிழ் + English · ~$mb MB');
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Tr(bible ? 'வேதாகமம் பதிவிறக்கம் / Download the Bible' : 'செய்திகள் பதிவிறக்கம் / Download the Messages'),
        content: Text(size),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Tr('ரத்து / Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Tr('பதிவிறக்கு / Download')),
        ],
      ),
    );
    if (yes != true || !mounted) return false;
    setState(() {
      _busy = bible ? 'bible' : 'messages';
      _progress = null;
    });
    try {
      if (bible) {
        await Cloud.instance.downloadBible(
          onProgress: (d, t) {
            if (mounted) setState(() => _progress = t == 0 ? null : d / t);
          },
        );
        if (!await LocalFiles.instance.hasBibleFiles) throw StateError('The Bible was not received');
      } else {
        // Tamil first, then English: each counts from 0 again, so the two make one
        // progress from 0 to 1.
        final parts = appProfile.englishOnly ? 1 : 2;
        var part = 0, lastDone = 0, lastTotal = -1;
        await Cloud.instance.syncMessages(
          onProgress: (d, t) {
            if (lastTotal >= 0 && (t != lastTotal || d < lastDone)) part = (part + 1).clamp(0, parts - 1);
            lastDone = d;
            lastTotal = t;
            final f = t == 0 ? 0.0 : d / t;
            if (mounted) setState(() => _progress = ((part + f) / parts).clamp(0.0, 1.0));
          },
        );
        Library.instance.reload();
        if (!await LocalFiles.instance.hasMessageFiles) throw StateError('No messages were received');
        await LocalFiles.instance.setMessagesDownloaded(true);
      }
      await LocalFiles.instance.markSetupDone();
      if (!mounted) return false;
      setState(() {
        if (bible) {
          _haveBible = true;
        } else {
          _haveMessages = true;
        }
        _busy = null;
      });
    } catch (e) {
      if (!mounted) return false;
      setState(() => _busy = null);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text(tr('பதிவிறக்கம் தோல்வி. இணைய இணைப்பைச் சரிபார்த்து மீண்டும் முயலவும்.\n'
            'Download failed. Check your internet connection and try again.')),
      ));
    }
    return false; // (tap the card again to open it)
  }

  /// About how big the download is (MB), shown in the question and while downloading.
  static int _sizeMb(bool bible) => bible
      ? (appProfile.englishOnly ? 5 : 17)
      : (appProfile.englishOnly ? 45 : 75);

  /// "6.2 / 17 MB" while downloading.
  String _mbText(bool bible) {
    final total = _sizeMb(bible);
    return '${((_progress ?? 0) * total).toStringAsFixed(1)} / $total MB';
  }

  Future<void> _openBible() async {
    if (!await _ensureDownloaded(bible: true) || !mounted) return;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BibleBooksScreen()));
  }

  Future<void> _openMessages() async {
    if (!await _ensureDownloaded(bible: false) || !mounted) return;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HomeScreen()));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // rebuild when the theme changes
    final readingTheme = ThemeController.of(context).value;
    final colors = _cardColors(readingTheme);
    // Warm cream background with the plain Light theme only; other themes keep theirs.
    final light = readingTheme == ReadingTheme.light;
    const cream = Color(0xFFFAF6EF);
    return Scaffold(
      backgroundColor: light ? cream : null,
      appBar: AppBar(
        backgroundColor: light ? cream : null,
        titleSpacing: 12,
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset('assets/logo.png', width: 34, height: 34),
            ),
            const SizedBox(width: 10),
            const Text('LivingWord'),
          ],
        ),
        actions: const [MoreMenu()],
      ),
      body: SafeArea(
        // The picture fills the space left above the two cards, so the picture, the Bible
        // and the Messages all show without scrolling. (Scrolls only on very small screens.)
        child: LayoutBuilder(builder: (context, screen) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: SizedBox(
          height: math.max(screen.maxHeight - 28, 560),
          child: Column(
          children: [
            // The whole picture (nothing cut off), with rounded corners.
            Expanded(
              child: LayoutBuilder(builder: (context, box) {
                const aspect = 960 / 1184; // width / height of the picture
                final h = math.min(box.maxHeight, box.maxWidth / aspect);
                // While downloading: the picture drawn in pencil and coloured from the
                // bottom up (again for each download). Before anything is downloaded: none.
                return Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: _busy != null
                        ? SizedBox(
                            height: h,
                            width: h * aspect,
                            child: ProgressPicture(key: ValueKey(_busy), progress: _progress ?? 0),
                          )
                        : (_haveBible == true || _haveMessages == true)
                            ? Image.asset('assets/home_jesus.jpg', height: h, width: h * aspect, fit: BoxFit.cover)
                            : SizedBox(height: h, width: h * aspect), // no picture until a download
                  ),
                );
              }),
            ),
            const SizedBox(height: 14),
            _MenuCard(
              leading: Icon(Icons.menu_book_rounded, size: 48, color: colors.text),
              title: appProfile.englishOnly ? 'THE HOLY BIBLE' : 'பரிசுத்த வேதாகமம்',
              subtitle: appProfile.englishOnly ? 'King James Version' : 'THE HOLY BIBLE (KJV)',
              color: colors.card,
              textColor: colors.text,
              theme: readingTheme,
              colourless: _haveBible == false,
              progress: _busy == 'bible' ? (_progress ?? 0) : null,
              progressText: _busy == 'bible' ? _mbText(true) : null,
              onTap: _openBible,
            ),
            const SizedBox(height: 14),
            _MenuCard(
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.asset('assets/messages_logo.jpg', width: 64, height: 76, fit: BoxFit.cover),
              ),
              title: appProfile.englishOnly
                  ? 'Messages of the Prophet William Marrion Branham'
                  : 'தீர்க்கதரிசி. வில்லியம் மரியன் பிரன்ஹாமின் செய்திகள்',
              subtitle: appProfile.englishOnly ? 'Spoken Word' : 'Messages',
              color: colors.card,
              textColor: colors.text,
              theme: readingTheme,
              colourless: _haveMessages == false,
              progress: _busy == 'messages' ? (_progress ?? 0) : null,
              progressText: _busy == 'messages' ? _mbText(false) : null,
              onTap: _openMessages,
            ),
          ],
          ),
          ),
        )),
      ),
    );
  }
}

/// The Bible / Messages cards are the colour of Christ's robe in the picture, like
/// velvet: a soft sheen at the top left, deepening into shadow at the bottom right.
/// (Taken from the robe itself: highlight #AC3411, middle #7C210C, shadow #300E0C.)
/// Each theme has its own velvet in the same style (light at the top left, deep at the
/// bottom right): red for Light, the skin tone of Christ in the picture for Dark, brown for Sepia, green for Calm green, blue
/// for Night blue.
/// Dark: the skin tone (light), so its text is a deep brown instead of white.
({Color card, Color text}) _cardColors(ReadingTheme t) => (
      card: _velvetColors(t)[2],
      text: t == ReadingTheme.dark ? const Color(0xFF2E1607) : Colors.white,
    );

List<Color> _velvetColors(ReadingTheme t) => switch (t) {
      // The skin of Christ in the picture: lit forehead #F8D695, cheek #EAB773,
      // temple #B3783F, into the shade of the face.
      ReadingTheme.dark => const [
          Color(0xFFF5CF8F), Color(0xFFE6B274), Color(0xFFC48647), Color(0xFF8E552B)],
      ReadingTheme.light => const [
          Color(0xFFA8361A), Color(0xFF8A2A14), Color(0xFF6E1F0E), Color(0xFF3E120C)],
      ReadingTheme.sepia => const [
          Color(0xFF9C6B3C), Color(0xFF80552D), Color(0xFF654020), Color(0xFF38220F)],
      ReadingTheme.green => const [
          Color(0xFF3E7D4A), Color(0xFF2F653A), Color(0xFF224D2B), Color(0xFF0F2A16)],
      ReadingTheme.navy => const [
          Color(0xFF3463A8), Color(0xFF274F8C), Color(0xFF1B3B6E), Color(0xFF0B1D3D)],
    };

LinearGradient _velvet(ReadingTheme t) => LinearGradient(
      begin: const Alignment(-1, -1),
      end: const Alignment(1, 1.2),
      colors: _velvetColors(t),
      stops: const [0, 0.3, 0.65, 1],
    );

/// The soft shine of velvet across the top of the card.
const _sheen = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0x26FFFFFF), Color(0x00FFFFFF), Color(0x00000000), Color(0x22000000)],
  stops: [0, 0.35, 0.7, 1],
);

class _MenuCard extends StatelessWidget {
  const _MenuCard({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.textColor,
    required this.onTap,
    required this.theme,
    this.colourless = false,
    this.progress,
    this.progressText,
  });

  /// "6.2 / 17 MB" while downloading.
  final String? progressText;

  /// Not downloaded yet: the card in grey.
  final bool colourless;

  /// Downloading: how far (0..1), shown on the card.
  final double? progress;

  final ReadingTheme theme;
  final Widget leading;
  final String title;
  final String subtitle;
  final Color color;
  final Color textColor;
  final VoidCallback onTap;

  static const _grey = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    final card = _card(context);
    final p = progress;
    if (p != null) {
      // Downloading: the colour rises from the bottom of the grey card, with the picture.
      return TweenAnimationBuilder<double>(
        tween: Tween(end: ProgressPicture.colourAt(p)),
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeOut,
        builder: (_, f, __) => Stack(
          children: [
            ColorFiltered(colorFilter: _grey, child: card),
            Positioned.fill(
              child: IgnorePointer(
                child: ClipRect(clipper: RevealClipper(f, fromBottom: true), child: card),
              ),
            ),
          ],
        ),
      );
    }
    if (!colourless) return card;
    return ColorFiltered(colorFilter: _grey, child: card);
  }

  Widget _card(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(20),
      elevation: 4,
      shadowColor: _velvetColors(theme).last,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(gradient: _velvet(theme)),
        child: Ink(
        decoration: const BoxDecoration(gradient: _sheen),
        child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        // Same height for both cards, however long the title is.
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 124),
          child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            color: textColor, fontSize: 19, fontWeight: FontWeight.w700, height: 1.35)),
                    const SizedBox(height: 4),
                    Text(subtitle, style: TextStyle(color: textColor.withValues(alpha: 0.75), fontSize: 14)),
                    if (progress != null) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 6,
                              borderRadius: BorderRadius.circular(3),
                              color: textColor,
                              backgroundColor: textColor.withValues(alpha: 0.25),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text('${(progress! * 100).round()}%',
                              style: TextStyle(color: textColor, fontSize: 13, fontWeight: FontWeight.w600)),
                        ],
                      ),
                      if (progressText != null) ...[
                        const SizedBox(height: 4),
                        Text(progressText!, style: TextStyle(color: textColor.withValues(alpha: 0.85), fontSize: 13)),
                      ],
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: textColor.withValues(alpha: 0.75), size: 30),
            ],
          ),
          ),
        ),
        ),
        ),
      ),
    );
  }
}
