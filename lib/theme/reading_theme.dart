import 'package:flutter/material.dart';
import '../data/prefs.dart';
import '../data/profile.dart';

/// The reading themes users can pick from.
enum ReadingTheme {
  light('Light', Color(0xFFFFFFFF), Color(0xFF111111), Brightness.light),
  dark('Dark', Color(0xFF000000), Color(0xFFF2F2F2), Brightness.dark),
  sepia('Sepia', Color(0xFFF4ECD8), Color(0xFF5B4636), Brightness.light),
  green('Calm green', Color(0xFFCCE8CF), Color(0xFF1F3B23), Brightness.light),
  navy('Night blue', Color(0xFF0F1B2D), Color(0xFFE3E8EF), Brightness.dark);

  const ReadingTheme(this.label, this.background, this.text, this.brightness);
  final String label;
  final Color background;
  final Color text;
  final Brightness brightness;

  ThemeData toThemeData() {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF3F51B5),
      brightness: brightness,
    ).copyWith(surface: background, onSurface: text);
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
      ),
      dividerColor: text.withValues(alpha: 0.15),
      // The chosen button of a switch (All / ⏲ / Year …, தமிழ் / English): in the home
      // page cards' colour for this theme.
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.selected) ? cardColor : null),
          foregroundColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.selected) ? cardTextColor : null),
          iconColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.selected) ? cardTextColor : null),
        ),
      ),
    );
  }

  /// The home page cards' velvet: light at the top left, deep at the bottom right. Red for
  /// Light, the skin tone of Christ in the picture for Dark, brown for Sepia, green for
  /// Calm green, blue for Night blue.
  List<Color> get velvet => switch (this) {
        ReadingTheme.dark => const [Color(0xFFF5CF8F), Color(0xFFE6B274), Color(0xFFC48647), Color(0xFF8E552B)],
        ReadingTheme.light => const [Color(0xFFA8361A), Color(0xFF8A2A14), Color(0xFF6E1F0E), Color(0xFF3E120C)],
        ReadingTheme.sepia => const [Color(0xFF9C6B3C), Color(0xFF80552D), Color(0xFF654020), Color(0xFF38220F)],
        ReadingTheme.green => const [Color(0xFF3E7D4A), Color(0xFF2F653A), Color(0xFF224D2B), Color(0xFF0F2A16)],
        ReadingTheme.navy => const [Color(0xFF3463A8), Color(0xFF274F8C), Color(0xFF1B3B6E), Color(0xFF0B1D3D)],
      };

  /// A card's main colour and the colour of the words on it.
  Color get cardColor => velvet[2];
  Color get cardTextColor => this == ReadingTheme.dark ? const Color(0xFF2E1607) : Colors.white;
}

/// Holds the current theme for the whole app and remembers it.
class ThemeController extends ValueNotifier<ReadingTheme> {
  /// [prefix]: '' for the normal app, 'split_top_' / 'split_bottom_' for the split-view halves.
  ThemeController([this.prefix = '']) : super(ReadingTheme.light);
  final String prefix;
  String get _key => '${prefix}reading_theme';

  /// The theme controller for this part of the screen (a split-view half has its own).
  static ThemeController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeScope>()?.notifier ?? themeController;

  Future<void> load() async {
    final name = await Prefs.instance.getString(_key);
    value = ReadingTheme.values.firstWhere(
      (t) => t.name == name,
      orElse: () => ReadingTheme.light,
    );
  }

  Future<void> set(ReadingTheme theme) async {
    value = theme;
    await Prefs.instance.set(_key, theme.name);
  }
}

final themeController = ThemeController();

/// Gives a part of the screen its own theme (used by the split view).
class ThemeScope extends InheritedNotifier<ThemeController> {
  const ThemeScope({super.key, required ThemeController controller, required super.child})
      : super(notifier: controller);
}

/// Palette button for app bars: opens the theme picker.
class ThemeButton extends StatelessWidget {
  const ThemeButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Theme',
      icon: const Icon(Icons.palette_outlined),
      onPressed: () => showModalBottomSheet(
        context: context,
        builder: (_) => const _ThemePicker(),
      ),
    );
  }
}

class _ThemePicker extends StatelessWidget {
  const _ThemePicker();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ReadingTheme>(
      valueListenable: ThemeController.of(context),
      builder: (context, current, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Theme', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 16,
                children: [
                  for (final t in ReadingTheme.values)
                    _ThemeSwatch(
                      theme: t,
                      selected: t == current,
                      onTap: () => ThemeController.of(context).set(t),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({required this.theme, required this.selected, required this.onTap});
  final ReadingTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 60,
        child: Column(
          children: [
            Container(
              width: 52,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: theme.background,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? accent : Colors.grey.shade400,
                  width: selected ? 3 : 1,
                ),
              ),
              child: Text(appProfile.englishOnly ? 'A' : 'அ',
                  style: TextStyle(color: theme.text, fontSize: 20, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(height: 6),
            Text(theme.label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

/// Opens the theme picker (from the ⋮ menu).
void showThemePicker(BuildContext context) {
  final controller = ThemeController.of(context);
  showModalBottomSheet(
    context: context,
    builder: (_) => ThemeScope(controller: controller, child: const _ThemePicker()),
  );
}
