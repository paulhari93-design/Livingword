/// One entry in assets/messages/index.json (the catalog used for search).
class MessageInfo {
  final String code; // e.g. 47-0508 = year 47, month 05, day 08
  final String title;
  final String file;
  final String lang; // 'ta' = Tamil, 'en' = English

  const MessageInfo({required this.code, required this.title, required this.file, this.lang = 'ta'});

  factory MessageInfo.fromJson(Map<String, dynamic> j, {String lang = 'ta'}) => MessageInfo(
        code: j['code'] as String,
        title: j['title'] as String,
        file: j['file'] as String,
        lang: lang,
      );

  /// Matches "47-0508", "470508", "47 05 08", part of a code, or part of the title.
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final qDigits = q.replaceAll(RegExp(r'\D'), '');
    final codeDigits = code.replaceAll(RegExp(r'\D'), '');
    if (qDigits.isNotEmpty && codeDigits.contains(qDigits)) return true;
    return title.toLowerCase().contains(q);
  }
}

/// One line of the heading at the top of a message.
class HeadingLine {
  final bool isTitle; // title = bold; otherwise date / code / place
  final String text;
  const HeadingLine(this.isTitle, this.text);
}

/// A full message: its heading lines and its paragraphs of text.
class Message {
  final String code;
  final String title;
  final List<HeadingLine> heading;
  final List<String> paragraphs;
  final String lang; // 'ta' = Tamil, 'en' = English
  /// Tamil only: for each Tamil paragraph, the matching English paragraph index.
  final List<int>? align;

  /// Books (e.g. the Church Ages book): the paragraphs that are headings, with their
  /// level (1 = chapter, 2 = side heading, 3 = the Bible reference under a chapter
  /// title). Drawn bold and centred; listed in the Contents side menu.
  final Map<int, int> heads;

  const Message({
    required this.code,
    required this.title,
    required this.paragraphs,
    this.heading = const [],
    this.lang = 'ta',
    this.align,
    this.heads = const {},
  });

  /// Key for saving highlights (Tamil keeps the old key so existing highlights stay).
  String get storageId => lang == 'en' ? 'en_$code' : code;

  factory Message.fromJson(Map<String, dynamic> j, {String lang = 'ta'}) => Message(
        lang: lang,
        align: (j['align'] as List?)?.map((e) => (e as num).toInt()).toList(),
        code: j['code'] as String,
        title: j['title'] as String,
        heading: ((j['heading'] as List?) ?? const [])
            .map((h) => HeadingLine((h as Map)['k'] == 'title', h['t'] as String))
            .toList(),
        paragraphs: (j['paragraphs'] as List).cast<String>(),
        heads: {
          for (final h in (j['heads'] as List?) ?? const [])
            ((h as List)[0] as num).toInt(): (h[1] as num).toInt(),
        },
      );
}
