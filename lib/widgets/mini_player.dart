import 'package:flutter/material.dart';

import '../data/audio.dart';
import '../screens/audio_only_screen.dart';
import '../screens/reader_screen.dart';
import 'audio_bar.dart';
import '../screens/main_menu_screen.dart' show homeCardColors, homeCardVelvet;
import '../theme/reading_theme.dart';
import 'news_popup.dart' show appNavigatorKey;

/// Tells the open readers when they come on screen and when another screen covers them
/// (so the mini player knows when to show).
final readerRoutes = RouteObserver<ModalRoute<dynamic>>();

/// A very small player at the bottom of every screen while a message's recording is
/// playing (or paused) and that message is not on screen: the picture, the title, ▶ / ⏸
/// and ✕. A tap opens the message again, where it is playing.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  void _open() {
    final engine = AudioEngine.instance;
    final m = engine.current;
    final nav = appNavigatorKey.currentState;
    if (m == null || nav == null) return;
    final route = engine.readerRoute;
    if (route != null) {
      // Its reader is still open under other screens: go back to it.
      nav.popUntil((r) => r == route);
    } else {
      // (A recording that doesn't follow the app's text opens as the recording only.)
      final mx = AudioStore.merged.info(m.code);
      final listenOnly = m.lang == 'mx' ||
          (m.lang == 'ta' && (mx != null ? !mx.timed : AudioStore.tamil.info(m.code)?.timed == false));
      nav.push(MaterialPageRoute(
          builder: (_) => listenOnly ? AudioOnlyScreen(message: m) : ReaderScreen(message: m)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = AudioEngine.instance;
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final m = engine.current;
        if (!engine.showMini || m == null) return const SizedBox.shrink();
        final theme = Theme.of(context);
        final playing = engine.playing;
        // In the colours of the home cards and the tabs (the theme's velvet).
        final t = ThemeController.of(context).value;
        final colors = homeCardColors(t);
        final fg = colors.text;
        return Positioned(
          left: 12,
          right: 12,
          bottom: MediaQuery.paddingOf(context).bottom + 10,
          child: Material(
            elevation: 6,
            color: colors.card,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: Ink(
              decoration: BoxDecoration(gradient: homeCardVelvet(t)),
              child: InkWell(
              onTap: _open,
              child: SizedBox(
                height: 52,
                child: Row(
                  children: [
                    const SizedBox(width: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.asset('assets/audio_art.jpg', width: 38, height: 38, fit: BoxFit.cover),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(m.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: fg)),
                          Text(m.code.toUpperCase(),
                              maxLines: 1,
                              style: theme.textTheme.bodySmall?.copyWith(color: fg.withValues(alpha: 0.8))),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => playing ? engine.player.pause() : engine.player.play(),
                      icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30, color: fg),
                    ),
                    IconButton(
                      onPressed: engine.close,
                      icon: Icon(Icons.close_rounded, size: 22, color: fg),
                    ),
                    const SizedBox(width: 2),
                  ],
                ),
              ),
            ),
            ),
          ),
        );
      },
    );
  }
}
