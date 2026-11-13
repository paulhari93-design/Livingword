import 'package:flutter/material.dart';

import '../data/cloud.dart';
import '../data/library.dart';
import '../data/news.dart';
import '../l10n.dart';
import '../screens/reader_screen.dart';
import '../services/app_update.dart';

/// The app's navigator, so the pop-up can show over whatever screen is open.
final appNavigatorKey = GlobalKey<NavigatorState>();

/// A pop-up for new messages and new app versions.
///  * OK (or "Update"): seen — it leaves ⋮ → Notifications.
///  * × at the top: closed for now — it stays in Notifications with the orange dot.
/// Each piece of news pops up only once.
class NewsPopup {
  NewsPopup._();
  static bool _open = false;

  static Future<void> showIfAny() async {
    if (_open) return;
    final news = NewsStore.instance.toAnnounce;
    final context = appNavigatorKey.currentContext;
    if (news.isEmpty || context == null) return;
    _open = true;
    try {
      final result = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _NewsDialog(news: news),
      );
      if (result == 'later') {
        await NewsStore.instance.markShown(news);
      } else {
        await NewsStore.instance.dismiss(news);
        if (result == 'update' && !await AppUpdate.start()) {
          // Could not open Google Play's update: keep it in Notifications.
          await NewsStore.instance.add([for (final n in news.where((n) => n.isApp)) n.asShown()]);
        }
      }
    } finally {
      _open = false;
    }
  }
}

class _NewsDialog extends StatelessWidget {
  const _NewsDialog({required this.news});
  final List<NewsItem> news;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final app = news.where((n) => n.isApp).toList();
    final msgs = news.where((n) => !n.isApp).toList();
    const shownMax = 6;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 8, 4, 0),
      title: Row(
        children: [
          const Icon(Icons.notifications_active, color: Colors.orange),
          const SizedBox(width: 10),
          Expanded(
            child: Tr(app.isNotEmpty && msgs.isEmpty ? 'புதிய பதிப்பு / New version' : 'புதியவை / What\'s new',
                style: theme.textTheme.titleLarge),
          ),
          // ×: close for now; it stays in Notifications (orange).
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: tr('மூடு / Close'),
            onPressed: () => Navigator.of(context).pop('later'),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (app.isNotEmpty) ...[
              const Tr('LivingWord-இன் புதிய பதிப்பு வந்துள்ளது. / A new version of LivingWord is available.'),
              if (msgs.isNotEmpty) const SizedBox(height: 16),
            ],
            // Newly translated Tamil messages first, then the additional ones.
            for (final (i, group) in [
              msgs.where((m) => m.translated).toList(),
              msgs.where((m) => !m.translated).toList(),
            ].indexed)
              if (group.isNotEmpty) ...[
                if (i == 1 && msgs.any((m) => m.translated)) const SizedBox(height: 14),
                Tr(
                  i == 0
                      ? (group.length == 1
                          ? 'புதிதாக மொழிபெயர்க்கப்பட்ட தமிழ் செய்தி: / Newly translated Tamil message:'
                          : '${group.length} புதிதாக மொழிபெயர்க்கப்பட்ட தமிழ் செய்திகள்: / ${group.length} newly translated Tamil messages:')
                      : (group.length == 1
                          ? 'கூடுதல் செய்தி: / Additional message:'
                          : '${group.length} கூடுதல் செய்திகள்: / ${group.length} additional messages:'),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                for (final m in group.take(shownMax))
                  InkWell(
                    // Tap a name to read it now.
                    onTap: () async {
                      Navigator.of(context).pop('ok');
                      final info = await Library.instance.find(m.code, m.lang);
                      if (info == null) return;
                      final message = await Library.instance.message(info);
                      appNavigatorKey.currentState
                          ?.push(MaterialPageRoute(builder: (_) => ReaderScreen(message: message)));
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Icon(i == 0 ? Icons.fiber_new : Icons.library_add, color: Colors.orange),
                          const SizedBox(width: 8),
                          Expanded(child: Text('${m.title}\n${m.code}', style: theme.textTheme.bodyMedium)),
                        ],
                      ),
                    ),
                  ),
                if (group.length > shownMax)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Tr('மேலும் ${group.length - shownMax} / and ${group.length - shownMax} more',
                        style: theme.textTheme.bodySmall),
                  ),
              ],
          ],
        ),
      ),
      actions: [
        if (app.isNotEmpty)
          FilledButton(
            onPressed: () => Navigator.of(context).pop('update'),
            child: const Tr('புதுப்பி / Update'),
          )
        else
          FilledButton(
            onPressed: () => Navigator.of(context).pop('ok'),
            child: const Tr('சரி / OK'),
          ),
      ],
    );
  }
}

/// New messages on the cloud: their names, with "Download now" / "Download later"
/// (and × = later). Asked once each time the app is opened while they wait.
class NewMessagesPrompt {
  NewMessagesPrompt._();
  static bool _open = false;
  static final Set<String> _askedThisTime = {};

  /// Shows the names; on "Download now" downloads them (and their search entries).
  /// Returns true when they were downloaded.
  static Future<bool> offer(List<PendingMessage> pending) async {
    final fresh = pending.where((p) => !_askedThisTime.contains('${p.lang}/${p.code}')).toList();
    final context = appNavigatorKey.currentContext;
    if (_open || fresh.isEmpty || context == null) return false;
    _open = true;
    try {
      final now = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _OfferDialog(pending: pending),
      );
      _askedThisTime.addAll(pending.map((p) => '${p.lang}/${p.code}'));
      if (now != true) return false;
      final ctx = appNavigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return false;
      // Downloading, with a window that shows how far it is. "Continue in background"
      // closes the window; the download goes on and says when it is done.
      final progress = ValueNotifier<double?>(null);
      var ok = false;
      while (true) {
        progress.value = null;
        final job = Cloud.instance
            .syncMessages(onProgress: (d, t) => progress.value = t == 0 ? null : d / t)
            .then((_) => true, onError: (_) => false);
        final c = appNavigatorKey.currentContext;
        if (c == null || !c.mounted) {
          ok = await job;
          break;
        }
        final choice = await showDialog<String>(
          context: c,
          barrierDismissible: false,
          builder: (_) => _DownloadingDialog(job: job, progress: progress),
        );
        if (choice == 'retry') continue;
        if (choice == 'background') _open = false; // the app is free to use meanwhile
        ok = choice == 'later' ? false : await job;
        break;
      }
      if (ok) {
        Library.instance.reload();
        // They are on the phone now: listed in ⋮ → Notifications (orange dot) until read,
        // without a second pop-up.
        await NewsStore.instance.markShown(NewsStore.instance.toAnnounce.where((n) => !n.isApp));
        final c2 = appNavigatorKey.currentContext;
        if (c2 != null && c2.mounted) {
          ScaffoldMessenger.maybeOf(c2)?.showSnackBar(SnackBar(
            content: Tr(pending.length == 1
                ? 'புதிய செய்தி பதிவிறக்கப்பட்டது / The new message is downloaded'
                : '${pending.length} புதிய செய்திகள் பதிவிறக்கப்பட்டன / ${pending.length} new messages are downloaded'),
          ));
        }
      }
      return ok;
    } finally {
      _open = false;
    }
  }
}

class _OfferDialog extends StatelessWidget {
  const _OfferDialog({required this.pending});
  final List<PendingMessage> pending;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groups = [
      pending.where((m) => m.translated).toList(),
      pending.where((m) => !m.translated).toList(),
    ];
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 8, 4, 0),
      title: Row(
        children: [
          const Icon(Icons.notifications_active, color: Colors.orange),
          const SizedBox(width: 10),
          Expanded(
            child: Tr(pending.length == 1 ? 'புதிய செய்தி / New message' : 'புதிய செய்திகள் / New messages',
                style: theme.textTheme.titleLarge),
          ),
          // ×: not now (asked again the next time the app is opened).
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: tr('மூடு / Close'),
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, group) in groups.indexed)
                if (group.isNotEmpty) ...[
                  if (i == 1 && groups[0].isNotEmpty) const SizedBox(height: 14),
                  Tr(
                    i == 0
                        ? (group.length == 1
                            ? 'புதிதாக மொழிபெயர்க்கப்பட்ட தமிழ் செய்தி: / Newly translated Tamil message:'
                            : '${group.length} புதிதாக மொழிபெயர்க்கப்பட்ட தமிழ் செய்திகள்: / ${group.length} newly translated Tamil messages:')
                        : (group.length == 1
                            ? 'கூடுதல் செய்தி: / Additional message:'
                            : '${group.length} கூடுதல் செய்திகள்: / ${group.length} additional messages:'),
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  for (final m in group)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(i == 0 ? Icons.fiber_new : Icons.library_add, color: Colors.orange, size: 20),
                          const SizedBox(width: 8),
                          Expanded(child: Text('${m.title}\n${m.code}', style: theme.textTheme.bodyMedium)),
                        ],
                      ),
                    ),
                ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Tr('பிறகு / Download later'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(true),
          icon: const Icon(Icons.download),
          label: const Tr('இப்போது பதிவிறக்கு / Download now'),
        ),
      ],
    );
  }
}

/// Shows how far the download is. Closes by itself when it is done; "Continue in
/// background" closes it at once (the download goes on).
/// Answers: 'done', 'background', 'retry' or 'later'.
class _DownloadingDialog extends StatefulWidget {
  const _DownloadingDialog({required this.job, required this.progress});
  final Future<bool> job;
  final ValueNotifier<double?> progress;

  @override
  State<_DownloadingDialog> createState() => _DownloadingDialogState();
}

class _DownloadingDialogState extends State<_DownloadingDialog> {
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    widget.job.then((ok) {
      if (!mounted) return;
      if (ok) {
        Navigator.of(context).pop('done');
      } else {
        setState(() => _failed = true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Tr('பதிவிறக்கம் / Downloading'),
      content: _failed
          ? const Tr('பதிவிறக்கம் தோல்வி. இணைய இணைப்பைச் சரிபார்க்கவும். / '
              'Download failed. Check your internet connection.')
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ValueListenableBuilder<double?>(
                  valueListenable: widget.progress,
                  builder: (_, v, __) => LinearProgressIndicator(value: v),
                ),
                const SizedBox(height: 12),
                const Tr('செய்திகளும் அவற்றின் தேடல் குறியீடும் / The messages and their search index'),
              ],
            ),
      actions: _failed
          ? [
              TextButton(onPressed: () => Navigator.of(context).pop('later'), child: const Tr('பிறகு / Later')),
              FilledButton(onPressed: () => Navigator.of(context).pop('retry'), child: const Tr('மீண்டும் / Try again')),
            ]
          : [
              TextButton(
                onPressed: () => Navigator.of(context).pop('background'),
                child: const Tr('பின்னணியில் தொடரவும் / Continue in background'),
              ),
            ],
    );
  }
}
