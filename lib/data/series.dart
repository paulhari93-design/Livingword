import 'local_files.dart';

/// A group of messages preached as a series (e.g. The Seven Seals), in order.
class SeriesInfo {
  final String en;
  final String ta;
  /// In order. A message preached in parts is listed once per part: "62-0318#2".
  final List<String> codes;

  /// Where each part begins: code -> language -> [paragraph of part 1, of part 2, ...].
  final Map<String, Map<String, List<int>>> at;
  const SeriesInfo({required this.en, required this.ta, required this.codes, this.at = const {}});

  factory SeriesInfo.fromJson(Map<String, dynamic> j) => SeriesInfo(
        en: j['en'] as String? ?? '',
        ta: (j['ta'] as String?)?.trim().isNotEmpty == true ? j['ta'] as String : (j['en'] as String? ?? ''),
        codes: ((j['codes'] as List?) ?? const []).map((e) => (e as String).toUpperCase()).toList(),
        at: _at(j['at']),
      );

  static Map<String, Map<String, List<int>>> _at(Object? v) {
    final out = <String, Map<String, List<int>>>{};
    if (v is! Map) return out;
    v.forEach((code, langs) {
      if (langs is! Map) return;
      final m = <String, List<int>>{};
      langs.forEach((lang, list) {
        if (list is List && list.every((x) => x is num)) {
          m['$lang'] = [for (final x in list) (x as num).toInt()];
        }
      });
      out['$code'.toUpperCase()] = m;
    });
    return out;
  }

  /// "62-0318#2" -> ("62-0318", 2); "62-0318" -> ("62-0318", null).
  static (String, int?) split(String entry) {
    final i = entry.indexOf('#');
    if (i < 0) return (entry, null);
    return (entry.substring(0, i), int.tryParse(entry.substring(i + 1)));
  }

  String name(String lang) => lang == 'en' ? en : ta;
}

/// The series list (series.json, downloaded with the messages).
class SeriesStore {
  SeriesStore._();
  static final SeriesStore instance = SeriesStore._();

  List<SeriesInfo>? _cache;

  void reload() => _cache = null;

  Future<List<SeriesInfo>> all() async {
    final cached = _cache;
    if (cached != null) return cached;
    List? list;
    try {
      list = (await LocalFiles.instance.readJson('series.json')) as List?;
    } catch (_) {}
    final result = (list ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SeriesInfo.fromJson)
        .where((s) => s.codes.isNotEmpty)
        .toList();
    _cache = result;
    return result;
  }
}
