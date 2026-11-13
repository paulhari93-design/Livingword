import 'dart:async';

import 'package:flutter/material.dart';

import '../data/cloud.dart';
import '../data/library.dart';
import '../l10n.dart';
import '../models/message.dart';

/// Reads a message to open it. If its file on the phone is missing or damaged, says so
/// (instead of the tap doing nothing) and downloads it again in the background.
Future<Message?> loadMessage(BuildContext context, MessageInfo info) async {
  try {
    return await Library.instance.message(info);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        duration: Duration(seconds: 6),
        content: Tr('இந்தச் செய்தியைத் திறக்க முடியவில்லை. அது மீண்டும் பதிவிறக்கப்படுகிறது; '
            'சிறிது நேரத்தில் மீண்டும் முயலவும். / '
            'This message could not be opened. It is being downloaded again; try again in a moment.'),
      ));
    }
    unawaited(Cloud.instance
        .syncMessages(fetchNew: false)
        .then((_) => Library.instance.reload())
        .catchError((_) {}));
    return null;
  }
}
