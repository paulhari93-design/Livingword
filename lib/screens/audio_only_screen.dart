import 'package:flutter/material.dart';

import '../models/message.dart';
import '../widgets/audio_bar.dart';
import '../widgets/mini_player.dart';

/// Just the recording of a Tamil message whose text in the app is another translation
/// than the one VGR's interpreter read (no read-along possible): the picture, the title
/// and the player, without the text (which would not follow the voice).
class AudioOnlyScreen extends StatefulWidget {
  const AudioOnlyScreen({super.key, required this.message});
  final Message message;

  @override
  State<AudioOnlyScreen> createState() => _AudioOnlyScreenState();
}

class _AudioOnlyScreenState extends State<AudioOnlyScreen> with RouteAware {
  late final AudioController _audio = AudioController(widget.message);
  ModalRoute<dynamic>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // On screen / covered: the mini player shows only when this is not on screen.
    final r = ModalRoute.of(context);
    if (r != null && r != _route) {
      if (_route != null) readerRoutes.unsubscribe(this);
      _route = r;
      readerRoutes.subscribe(this, r);
    }
  }

  void _shown() {
    final r = _route;
    if (r != null) AudioEngine.instance.readerShown(widget.message, r);
  }

  @override
  void didPush() => _shown();
  @override
  void didPopNext() => _shown();
  @override
  void didPushNext() => AudioEngine.instance.readerHidden(widget.message);

  @override
  void dispose() {
    readerRoutes.unsubscribe(this);
    AudioEngine.instance.readerClosed(widget.message, _route);
    _audio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = widget.message;
    return Scaffold(
      appBar: AppBar(title: Text(m.code.toUpperCase())),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
                child: Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    // The pillar of cloud (the app's own picture).
                    child: Image.asset('assets/logo.png', fit: BoxFit.contain),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
              child: Text(
                m.title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 12),
            AudioBar(audio: _audio, onPlay: () => _audio.start(null)),
          ],
        ),
      ),
    );
  }
}
