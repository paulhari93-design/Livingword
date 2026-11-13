import 'package:flutter/material.dart';

import '../data/bible.dart';
import '../data/library.dart';
import '../data/profile.dart';
import '../services/push.dart';

/// Applies a profile: English-only readers always see English text.
Future<void> applyProfile(AppProfile p) async {
  await appProfile.set(p);
  if (p == AppProfile.englishOnly) {
    await messageLang.set('en');
    await bibleMode.set(BibleMode.english);
  } else if (p == AppProfile.tamilOnly) {
    await messageLang.set('ta');
    await bibleMode.set(BibleMode.tamil);
  }
  Push.updateTopics();
}

/// First install: choose what to read. Shown once, before the download screen.
/// [onChosen] continues (e.g. to the download screen).
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, required this.onChosen, this.firstRun = true});

  final void Function(BuildContext context, AppProfile profile) onChosen;
  final bool firstRun;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget option(AppProfile p, Widget icon, String title, String subtitle) => Card(
          margin: const EdgeInsets.only(bottom: 16),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () async {
              await applyProfile(p);
              if (context.mounted) onChosen(context, p);
            },
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  SizedBox(width: 40, child: Center(child: icon)),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text(subtitle, style: theme.textTheme.bodyMedium),
                      ],
                    ),
                  ),
                  if (appProfile.value == p) Icon(Icons.check_circle, color: theme.colorScheme.primary),
                ],
              ),
            ),
          ),
        );

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !firstRun,
        // (made a little smaller if it does not fit on a narrow phone)
        title: const FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('Choose Language / மொழியை தேர்ந்தெடுக்கவும்'),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            option(
                AppProfile.tamilOnly,
                Text('த', style: theme.textTheme.headlineMedium?.copyWith(
                    color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
                '1.  தமிழ்',
                'தமிழ் வேதாகமம் மற்றும் செய்திகள்.'),
            option(AppProfile.englishOnly, Icon(Icons.language, size: 40, color: theme.colorScheme.primary),
                '2.  English', 'English Bible (KJV) and English messages.'),
            option(AppProfile.tamilEnglish, Icon(Icons.translate, size: 40, color: theme.colorScheme.primary),
                '3.  தமிழ் + English',
                'தமிழ் மற்றும் ஆங்கில வேதாகமம், செய்திகள்.\nTamil and English Bible and messages.'),
            const SizedBox(height: 8),
            Text('இதைப் பின்னர் ⋮ → Advanced settings-இல் மாற்றலாம்.\n'
                'You can change this later in ⋮ → Advanced settings.',
                style: theme.textTheme.bodySmall?.copyWith(height: 1.5)),
          ],
        ),
      ),
    );
  }
}
