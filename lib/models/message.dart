import '../data/tamil_roman.dart';

/// One entry in assets/messages/index.json (the catalog used for search).
class MessageInfo {
  final String code; // e.g. 47-0508 = year 47, month 05, day 08
  final String title;
  final String file;
  final String lang; // 'ta' = Tamil, 'en' = English
  /// One part of a message preached in parts (a series lists each part): it opens at
  /// [startParagraph]; the part goes on until [endParagraph] (exclusive; null = the end).
  final int? part;
  final int? startParagraph;
  final int? endParagraph;

  const MessageInfo(
      {required this.code,
      required this.title,
      required this.file,
      this.lang = 'ta',
      this.part,
      this.startParagraph,
      this.endParagraph});

  /// This message as one of its parts, e.g. "… — பாகம் 2".
  MessageInfo asPart(int part, String label, int start, int? end) => MessageInfo(
      code: code,
      title: '$title — $label $part',
      file: file,
      lang: lang,
      part: part,
      startParagraph: start,
      endParagraph: end);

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
    // A Tamil title typed in English letters ("yesu" → இயேசு).
    return title.toLowerCase().contains(q) || romanMatch(title, q);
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

  /// Tamil from MessageHub (its printed books number paragraphs their own way): for each
  /// paragraph, VGR's English number for it ("405", "15-17"), shown instead of the
  /// paragraph's own number when the reader chooses "¶ VGR"; null where there is none.
  final List<String?>? vgrNumbers;

  /// Books (e.g. the Church Ages book): the paragraphs that are headings, with their
  /// level (1 = chapter, 2 = side heading, 3 = the Bible reference under a chapter
  /// title). Drawn bold and centred; listed in the Contents side menu.
  final Map<int, int> heads;

  Message({
    required this.code,
    required this.title,
    required this.paragraphs,
    this.heading = const [],
    this.lang = 'ta',
    this.align,
    this.vgrNumbers,
    this.heads = const {},
    this.vgrText = false,
    this.copy,
  });

  /// The Seven Seals are in the app twice: VGR's Tamil and MessageHub's. [copy] is 'mh'
  /// for MessageHub's copy (its highlights and reading place are kept apart), and
  /// [otherCopy] is the other one of the two (null for every other message).
  final String? copy;
  Message? otherCopy;

  /// Tamil: VGR's own text, opened for read-along with its recording (🔊), when the books
  /// show MessageHub's translation. Its highlights and reading place are kept apart.
  final bool vgrText;

  /// Key for saving highlights (Tamil keeps the old key so existing highlights stay).
  String get storageId =>
      lang == 'en' ? 'en_$code' : (vgrText ? 'tv_$code' : (copy != null ? '${copy}_$code' : code));

  factory Message.fromJson(Map<String, dynamic> j, {String lang = 'ta', bool vgrText = false}) {
    final m = Message(
      lang: lang,
      vgrText: vgrText,
      align: (j['align'] as List?)?.map((e) => (e as num).toInt()).toList(),
      vgrNumbers: (j['vn'] as List?)?.map((e) => e?.toString()).toList(),
      code: j['code'] as String,
      title: j['title'] as String,
      heading: _heading(j['heading']),
      paragraphs: (j['paragraphs'] as List).cast<String>(),
      heads: {
        for (final h in (j['heads'] as List?) ?? const [])
          ((h as List)[0] as num).toInt(): (h[1] as num).toInt(),
      },
    );
    // The other copy (Seven Seals: MessageHub's, beside VGR's).
    final alt = j['alt'];
    if (alt is Map && alt['paragraphs'] is List) {
      final o = Message(
        lang: lang,
        copy: 'mh',
        align: (alt['align'] as List?)?.map((e) => (e as num).toInt()).toList(),
        code: j['code'] as String,
        title: (alt['title'] as String?) ?? j['title'] as String,
        heading: _heading(alt['heading'] ?? j['heading']),
        paragraphs: (alt['paragraphs'] as List).cast<String>(),
      );
      m.otherCopy = o;
      o.otherCopy = m;
    }
    return m;
  }

  static List<HeadingLine> _heading(Object? h) => ((h as List?) ?? const [])
      .map((h) => HeadingLine((h as Map)['k'] == 'title', h['t'] as String))
      .toList();
}
