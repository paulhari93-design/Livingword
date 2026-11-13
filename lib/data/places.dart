import 'local_files.dart';

/// Where each message was preached, short (e.g. "Oakland CA"), by code.
/// places.json is downloaded with the messages (catalog/places).
class PlaceStore {
  PlaceStore._();
  static final PlaceStore instance = PlaceStore._();

  Map<String, String> _places = const {};
  bool _loaded = false;

  /// The place of a message, or '' when not known. Call [load] first.
  String of(String code) => _places[code.toUpperCase()] ?? '';

  Future<void> load({bool again = false}) async {
    if (_loaded && !again) return;
    try {
      final data = await LocalFiles.instance.readJson('places.json');
      if (data is Map) {
        _places = {for (final e in data.entries) e.key.toString().toUpperCase(): e.value.toString()};
      }
    } catch (_) {}
    _loaded = true;
  }
}
