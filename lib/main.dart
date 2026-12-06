import 'widgets/news_popup.dart';
import 'data/search_db.dart';
import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'data/audio.dart' show audioBackgroundError;

import 'data/news.dart';
import 'data/profile.dart';
import 'firebase_options.dart';
import 'screens/splash_screen.dart';
import 'services/push.dart';
import 'services/volume_keys.dart';
import 'theme/reading_theme.dart';
import 'theme/text_settings.dart';
import 'widgets/mini_player.dart';
import 'theme/night_mode.dart';
import 'data/tamil_choices.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // The audio player keeps playing in the background and on the lock screen, with
  // play / pause in the notification.
  try {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.livingword.tamil.audio',
      androidNotificationChannelName: 'Audio',
      androidNotificationOngoing: true,
    );
  } catch (e) {
    audioBackgroundError = '$e'; // shown in Advanced settings
    debugPrint('Audio background init failed: $e');
  }

  // If something goes wrong, show the error on screen instead of a blank page.
  ErrorWidget.builder = (details) => Material(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Text('Error:\n${details.exceptionAsString()}',
              style: const TextStyle(color: Colors.red, fontSize: 14)),
        ),
      );

  // Connect to Firebase (works offline too; it only needs the internet to download).
  final options = firebaseOptions;
  if (options != null) {
    try {
      await Firebase.initializeApp(options: options).timeout(const Duration(seconds: 5));
      _crashReports();
    } catch (e) {
      debugPrint('Firebase init failed: $e');
    }
  }

  try {
    await appProfile.load().timeout(const Duration(seconds: 3));
  } catch (_) {}

  // Show the app; load the saved theme and set up notifications in the background.
  runApp(const LivingWordApp());
  unawaited(Push.init());
  unawaited(NewsStore.instance.load());
  unawaited(SearchDb.instance.init()); // where the search index is kept
  unawaited(VolumeKeys.loadSetting());
  unawaited(themeController.load().timeout(const Duration(seconds: 3)).catchError((_) {}));
  unawaited(textSettings.load().timeout(const Duration(seconds: 3)).catchError((_) {}));
  unawaited(nightMode.load().timeout(const Duration(seconds: 3)).catchError((_) {}));
  unawaited(paragraphNumbers.load().timeout(const Duration(seconds: 3)).catchError((_) {}));
  unawaited(sealsCopy.load().timeout(const Duration(seconds: 3)).catchError((_) {}));
}

/// Crash reports (Firebase Crashlytics): when something goes wrong on a phone, the error and
/// the exact place in the code reach the Firebase console. Off while testing from the PC
/// (run_on_phone / run_fast_on_phone), so only real users' problems are counted.
void _crashReports() {
  try {
    final c = FirebaseCrashlytics.instance;
    unawaited(c.setCrashlyticsCollectionEnabled(!kDebugMode).catchError((_) {}));
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      previous?.call(details);
      unawaited(c.recordFlutterError(details).catchError((_) {}));
    };
    WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
      unawaited(c.recordError(error, stack).catchError((_) {}));
      return true; // (handled: the app carries on)
    };
  } catch (e) {
    debugPrint('Crash reports not set up: $e');
  }
}

class LivingWordApp extends StatelessWidget {
  const LivingWordApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: themeController,
      builder: (context, _) => MaterialApp(
        title: 'LivingWord',
        navigatorKey: appNavigatorKey, // lets the "what's new" pop-up show on any screen
        debugShowCheckedModeBanner: false,
        theme: themeController.value.toThemeData(),
        navigatorObservers: [readerRoutes], // tells the readers when they are covered
        // On every screen: the mini player while a message's recording plays elsewhere.
        builder: (context, child) =>
            Stack(fit: StackFit.expand, children: [
              child ?? const SizedBox.shrink(),
              const MiniPlayer(),
              const NightFilter(), // night mode: a warm, dimmer light over everything
            ]),
        home: const SplashScreen(),
      ),
    );
  }
}
