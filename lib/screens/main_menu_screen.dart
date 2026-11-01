import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/cloud.dart';
import '../data/library.dart';
import '../data/local_files.dart';
import '../services/push.dart';
import 'bible_books_screen.dart';
import 'download_screen.dart';
import 'home_screen.dart';
import '../data/profile.dart';
import '../widgets/more_menu.dart';
import '../l10n.dart';
import '../theme/reading_theme.dart';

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

  /// Downloads new messages and silently replaces corrected ones. New ones show up
  /// under ⋮ → Notifications (orange dot), not as a pop-up.
  Future<void> _checkForNew() async {
    // A notification and opening the app can come together: check at most every 20 s.
    final now = DateTime.now();
    if (_lastCheck != null && now.difference(_lastCheck!) < const Duration(seconds: 20)) return;
    _lastCheck = now;
    if (!await LocalFiles.instance.messagesDownloaded) return;
    try {
      final result = await Cloud.instance.syncMessages();
      if (result.hasNew || result.corrected > 0) Library.instance.reload();
    } catch (_) {
      // No internet: try again next time.
    }
  }

  Future<bool> _ensureDownloaded({required bool bible}) async {
    final have = bible
        ? await LocalFiles.instance.bibleDownloaded
        : await LocalFiles.instance.messagesDownloaded;
    if (have) return true;
    if (!mounted) return false;
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => DownloadScreen(offerMessages: !bible, offerBible: bible),
    ));
    return ok == true;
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
                return Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset('assets/home_jesus.jpg', height: h, width: h * aspect, fit: BoxFit.cover),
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
/// The same on every theme; the deep red stands out on light and dark pages alike.
({Color card, Color text}) _cardColors(ReadingTheme t) => (card: const Color(0xFF7C210C), text: Colors.white);

const _velvet = LinearGradient(
  begin: Alignment(-1, -1),
  end: Alignment(1, 1.2),
  colors: [Color(0xFFA8361A), Color(0xFF8A2A14), Color(0xFF6E1F0E), Color(0xFF3E120C)],
  stops: [0, 0.3, 0.65, 1],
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
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final Color color;
  final Color textColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(20),
      elevation: 4,
      shadowColor: const Color(0xFF3E120C),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: const BoxDecoration(gradient: _velvet),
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
