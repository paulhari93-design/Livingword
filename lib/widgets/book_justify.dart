import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Justified text laid out like the printed books (e.g. the Jehovah-Jireh print copy):
///
///  * The whole paragraph is looked at first and the line breaks are chosen so every
///    line is about equally full (book typesetting, Knuth–Plass), instead of filling each
///    line greedily and pulling the leftover words apart.
///  * Like the printed Tamil books, a long Tamil word may go on to the next line between
///    two letters (கேள்வி|களுக்கு, இருக்|கிறது) — with no hyphen, no letter changed.
///    This is used only when it makes the lines clearly better.
///  * The spaces of each line share the extra width (each drawn as a gap of exact width); the last
///    line of the paragraph stays as it is. The paragraph number keeps its own gap.
///
/// What is drawn: a space where a line breaks becomes '\n'; where a word is split, a
/// line separator [bookBreak] is put in (it is not drawn). Offsets in the drawn text
/// differ from the message text only by those inserted separators: use [shownToText] /
/// [textToShown] for positions taken from / given to the drawn paragraph.
///
/// [continues]: the paragraph goes on after this part (page mode), so its last line is
/// justified too. Returns null when it can't be done: draw as before.
InlineSpan? bookJustify(InlineSpan span, double width, TextScaler scaler,
    {TextStyle? outer, bool continues = false}) {
  if (!width.isFinite || width <= 40) return null;
  final key = _Key(span, width, scaler, outer, continues);
  final hit = _cache[key];
  if (hit != null) return hit.span;
  InlineSpan? result;
  try {
    // Checked before it is shown: laid out exactly as the screen will, it must have the
    // lines that were chosen. If any line came out different (a word or gap pushed to an
    // extra line, which left a blank space inside the paragraph), it is done again
    // without splitting words; failing that, the paragraph is drawn as before.
    result = _justify(span, width, scaler, outer, continues, splitWords: true);
    if (result == null || !_comesOutRight(result, width, scaler, outer)) {
      result = _justify(span, width, scaler, outer, continues, splitWords: false);
      if (result != null && !_comesOutRight(result, width, scaler, outer)) result = null;
    }
  } catch (_) {
    result = null;
  }
  if (_cache.length > 600) _cache.clear();
  _cache[key] = _Result(result);
  return result;
}

/// The justified paragraph, laid out at [width] the way the screen does it, has exactly
/// the lines that were chosen (one more than the line breaks put in).
bool _comesOutRight(InlineSpan result, double width, TextScaler scaler, TextStyle? outer) {
  final text = outer == null ? result : TextSpan(style: outer, children: [result]);
  final shown = text.toPlainText(includeSemanticsLabels: false);
  var expected = 1;
  for (var i = 0; i < shown.length; i++) {
    final c = shown.codeUnitAt(i);
    if (c == 0x0A || c == 0x2028) expected++;
  }
  final tp = TextPainter(text: text, textDirection: TextDirection.ltr, textScaler: scaler);
  try {
    final gaps = bookGapSizes(text);
    if (gaps != null) tp.setPlaceholderDimensions(gaps);
    tp.layout(maxWidth: width);
    return tp.computeLineMetrics().length == expected;
  } finally {
    tp.dispose();
  }
}

/// Put in the drawn text where a word goes on to the next line (never in the messages).
const String bookBreak = ' ';

/// Put at the start of a paragraph for its first-line indent, as in printed books
/// (drawn as a space; never in the messages).
const String paragraphIndent = '\u3000';

/// A paragraph number drawn but not in the message (VGR's number shown in place of
/// MessageHub's): in look-alike digits (full-width), which are skipped like the above.
String drawnNumber(String label) => String.fromCharCodes(
    label.codeUnits.map((c) => c >= 0x30 && c <= 0x39 ? 0xFF10 + c - 0x30 : (c == 0x2D ? 0xFF0D : c)));

bool _inserted(int cu) => cu == 0x2028 || cu == 0x3000 || cu == 0xFF0D || (cu >= 0xFF10 && cu <= 0xFF19);
bool _hasInserted(String s) {
  for (final cu in s.codeUnits) {
    if (_inserted(cu)) return true;
  }
  return false;
}

/// A position in the drawn text [shown] -> the same position in the message text
/// (the drawn text may have a line separator [bookBreak] or an indent put in).
int shownToText(String shown, int offset) {
  if (!_hasInserted(shown)) return offset;
  var n = 0;
  final end = math.min(offset, shown.length);
  for (var i = 0; i < end; i++) {
    if (_inserted(shown.codeUnitAt(i))) n++;
  }
  return offset - n;
}

/// A position in the message text -> the same position in the drawn text [shown].
int textToShown(String shown, int offset) {
  if (!_hasInserted(shown)) return offset;
  var t = 0;
  for (var i = 0; i < shown.length; i++) {
    if (_inserted(shown.codeUnitAt(i))) continue;
    if (t == offset) return i;
    t++;
  }
  return shown.length;
}

/// The drawn text of a paragraph on the screen.
String shownText(RenderParagraph r) => r.text.toPlainText(includeSemanticsLabels: false);

class _Result {
  final InlineSpan? span;
  const _Result(this.span);
}

class _Key {
  final InlineSpan span;
  final double width;
  final TextScaler scaler;
  final TextStyle? outer;
  final bool continues;
  const _Key(this.span, this.width, this.scaler, this.outer, this.continues);
  @override
  bool operator ==(Object o) =>
      o is _Key &&
      o.width == width &&
      o.continues == continues &&
      o.scaler == scaler &&
      o.outer == outer &&
      o.span == span;
  @override
  int get hashCode => Object.hash(span, width, scaler, outer, continues);
}

final Map<_Key, _Result> _cache = {};

const double _shrink = 0.2; // a space may get up to 20 % narrower
const double _splitCost = 3000; // a word split over two lines
const double _twoSplitsCost = 6000; // ... on two lines one after another

class _Cand {
  final int end; // where the line ends (text before the break)
  final int next; // where the next line starts
  final int split; // -1 or the position where a word is split
  final double xEnd, xNext;
  final double glueEnd, glueNext; // stretchable space width before end / next
  final int spacesEnd, spacesNext; // stretchable spaces before end / next
  final bool punct; // the break is right after "…" or "—" (no cost, as in printed books)
  const _Cand(this.end, this.next, this.split, this.xEnd, this.xNext, this.glueEnd, this.glueNext,
      this.spacesEnd, this.spacesNext, {this.punct = false});
}

InlineSpan? _justify(InlineSpan span, double width, TextScaler scaler, TextStyle? outer, bool continues,
    {bool splitWords = true}) {
  final buf = StringBuffer();
  var hasWidget = false;
  span.visitChildren((s) {
    if (s is TextSpan) {
      buf.write(s.text ?? '');
    } else {
      hasWidget = true;
    }
    return true;
  });
  if (hasWidget) return null;
  final text = buf.toString();
  final n = text.length;
  if (n == 0) return null;

  // The paragraph on one long line: x of any position.
  final tp = TextPainter(
    text: outer == null ? span : TextSpan(style: outer, children: [span]),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
  double x(int offset) => tp.getOffsetForCaret(TextPosition(offset: offset), Rect.zero).dx;
  // Left and right edge of text[s, e) in one call (much quicker than two caret look-ups,
  // which made long books slow to open).
  (double, double) box(int s, int e) {
    final boxes = tp.getBoxesForSelection(TextSelection(baseOffset: s, extentOffset: e));
    if (boxes.isEmpty) return (x(s), x(e));
    var l = boxes.first.left, r = boxes.first.right;
    for (final b in boxes) {
      if (b.left < l) l = b.left;
      if (b.right > r) r = b.right;
    }
    return (l, r);
  }

  final w = width - 1.5; // a little to spare: the screen rounds to whole pixels
  final kind = List<int>.filled(n, -1); // -1 as is; -2 line break; >= 0 a space of line k
  final splits = <int>{};
  final spacing = <double>[];
  final planned = <double>[]; // the width of each chosen line, as measured (unstretched)

  var segStart = 0;
  while (segStart <= n) {
    var segEnd = text.indexOf('\n', segStart);
    if (segEnd < 0) segEnd = n;
    _segment(text, segStart, segEnd, segEnd == n && !continues, x, box, w, kind, splits, spacing, splitWords,
        planned);
    segStart = segEnd + 1;
  }
  if (splits.isEmpty && !kind.any((k) => k != -1)) {
    tp.dispose();
    return null;
  }

  // A stretched space is drawn as a gap of exactly the width it needs (a placeholder):
  // stretching the space itself (wordSpacing / letterSpacing) was not measured the same
  // way it was drawn on the phone, so some lines ran past the right edge and were cut.
  final natural = <int, double>{}; // width of the space at a position, as measured
  double spaceWidth(int at) => natural[at] ??= () {
        final (l, r) = box(at, at + 1);
        return math.max(0.0, r - l);
      }();

  var pos = 0;
  var stretch = true;
  InlineSpan rebuild(InlineSpan s, double fontSize) {
    if (s is! TextSpan) return s;
    final size = s.style?.fontSize ?? fontSize;
    final t = s.text;
    final pieces = <InlineSpan>[];
    if (t != null && t.isNotEmpty) {
      int keyAt(int i) => kind[pos + i] < 0 ? -1 : kind[pos + i];
      var runStart = 0;
      for (var i = 1; i <= t.length; i++) {
        if (i == t.length || keyAt(i) != keyAt(runStart)) {
          final k = keyAt(runStart);
          final ws = k >= 0 ? spacing[k] : 0.0;
          if (ws != 0 && stretch) {
            // Spaces only: each one a gap (keeps one place in the text, like the space).
            for (var c = runStart; c < i; c++) {
              final drawn = math.max(0.0, spaceWidth(pos + c) + ws);
              pieces.add(WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                style: TextStyle(fontSize: size),
                child: BookGap(drawn, drawn * size / math.max(0.01, scaler.scale(size))),
              ));
            }
          } else {
            final sb = StringBuffer();
            for (var c = runStart; c < i; c++) {
              if (splits.contains(pos + c)) sb.write(bookBreak);
              sb.write(kind[pos + c] == -2 ? '\n' : t[c]);
            }
            pieces.add(TextSpan(
              text: sb.toString(),
              recognizer: s.recognizer,
              mouseCursor: s.mouseCursor,
              onEnter: s.onEnter,
              onExit: s.onExit,
            ));
          }
          runStart = i;
        }
      }
      pos += t.length;
    }
    final children = s.children?.map((c) => rebuild(c, size)).toList() ?? const <InlineSpan>[];
    final single = pieces.length == 1 && pieces.first is TextSpan;
    return TextSpan(
      text: single ? (pieces.first as TextSpan).text : null,
      children: single ? (children.isEmpty ? null : children) : [...pieces, ...children],
      style: s.style,
      recognizer: s.recognizer,
      mouseCursor: s.mouseCursor,
      onEnter: s.onEnter,
      onExit: s.onExit,
      semanticsLabel: s.semanticsLabel,
      locale: s.locale,
      spellOut: s.spellOut,
    );
  }

  // Check the measuring: the chosen lines, drawn by the same text engine without
  // stretching, must be as wide as they were measured. If they are not (it happened with
  // some Tamil lines: a line with one or two words stretched across the page), the
  // plan is not used.
  stretch = false;
  pos = 0;
  final plain = rebuild(span, outer?.fontSize ?? kDefaultFontSize);
  final check = TextPainter(
    text: outer == null ? plain : TextSpan(style: outer, children: [plain]),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
  final lines = check.computeLineMetrics();
  check.dispose();
  if (lines.length != planned.length) {
    tp.dispose();
    return null;
  }
  for (var i = 0; i < lines.length; i++) {
    if ((lines[i].width - planned[i]).abs() > 3) {
      tp.dispose();
      return null;
    }
  }

  stretch = true;
  pos = 0;
  final result = rebuild(span, outer?.fontSize ?? kDefaultFontSize);
  tp.dispose();
  return result;
}

/// A stretched space in justified text: [drawn] wide on the page ([width] before the
/// text scale that RichText puts on widgets in the text).
class BookGap extends StatelessWidget {
  const BookGap(this.drawn, this.width, {super.key});
  final double drawn;
  final double width;
  @override
  Widget build(BuildContext context) => SizedBox(width: width, height: 0);
}

/// The sizes of the gaps in [span] (from [bookJustify]), for a TextPainter that lays it
/// out (set with setPlaceholderDimensions before layout). Null when there are none.
List<PlaceholderDimensions>? bookGapSizes(InlineSpan span) {
  final out = <PlaceholderDimensions>[];
  span.visitChildren((s) {
    if (s is WidgetSpan) {
      final g = s.child;
      out.add(PlaceholderDimensions(
        size: Size(g is BookGap ? g.drawn : 0, 0),
        alignment: s.alignment,
      ));
    }
    return true;
  });
  return out.isEmpty ? null : out;
}

bool _isTamil(int c) => c >= 0x0B80 && c <= 0x0BFF;
bool _isTamilBase(int c) => (c >= 0x0B85 && c <= 0x0B94) || (c >= 0x0B95 && c <= 0x0BB9);

/// Where a Tamil word may go on to the next line, as in the printed books: between two
/// letters (a letter = consonant / vowel with its sign), at least two letters on each
/// side, never inside க்ஷ or ஸ்ரீ.
List<int> _splitPoints(String text, int s, int e) {
  final bases = <int>[];
  for (var i = s; i < e; i++) {
    final c = text.codeUnitAt(i);
    if (!_isTamil(c) && c != 0x200C && c != 0x200D) {
      // Punctuation at the very end is fine; anything else in the middle: don't split.
      if (bases.isNotEmpty && RegExp(r'''[,.;:!?'"’”)\]…-]''').hasMatch(text[i])) continue;
      if (bases.isEmpty && RegExp(r'''['"‘“(\[]''').hasMatch(text[i])) continue;
      return const [];
    }
    if (_isTamilBase(c)) bases.add(i);
  }
  if (bases.length < 4) return const [];
  final out = <int>[];
  for (var k = 2; k <= bases.length - 2; k++) {
    final p = bases[k];
    final prev = text.codeUnitAt(p - 1);
    if (!_isTamil(prev)) continue;
    // The next line never starts with a dead consonant (ள், ர்): split after it instead,
    // as the books do (இருக்|கிறது, காண்|பித்து).
    if (p + 1 < e && text.codeUnitAt(p + 1) == 0x0BCD) continue;
    if (prev == 0x0BCD && p >= 2) {
      final before = text.codeUnitAt(p - 2);
      final c = text.codeUnitAt(p);
      if (before == 0x0B95 && c == 0x0BB7) continue; // க்ஷ
      if (before == 0x0BB8 && c == 0x0BB0) continue; // ஸ்ரீ
    }
    out.add(p);
  }
  return out;
}

/// Places right after "…" or a dash inside a run of text with no space ("daughter…Moses",
/// "that—of"), where printed books may end a line.
List<int> _punctBreaks(String text, int s, int e) {
  final out = <int>[];
  for (var i = s + 1; i < e - 1; i++) {
    final c = text.codeUnitAt(i);
    if (c != 0x2026 && c != 0x2014 && c != 0x2013) continue; // … — –
    // Not before closing punctuation, and not right before another such mark.
    if (RegExp(r'''[\s,.;:!?'"’”)\]…—–]''').hasMatch(text[i + 1])) continue;
    out.add(i + 1);
  }
  return out;
}

/// Chooses the line breaks for text[from, to) (no '\n' inside) and marks them.
void _segment(String text, int from, int to, bool lastIsEnd, double Function(int) x,
    (double, double) Function(int, int) box, double w,
    List<int> kind, Set<int> splits, List<double> spacing, bool splitWords, List<double> planned) {
  final ws = <int>[], we = <int>[];
  var i = from;
  while (i < to) {
    while (i < to && text[i] == ' ') {
      i++;
    }
    if (i >= to) break;
    final s = i;
    while (i < to && text[i] != ' ') {
      i++;
    }
    ws.add(s);
    we.add(i);
  }
  final count = ws.length;
  if (count == 0) {
    planned.add(0); // an empty line
    return;
  }

  // A paragraph number ("12" / "12.") stays on the line with the first word.
  final numbered = from == 0 && count > 1 && RegExp(r'^\d{1,4}(?:-\d{1,4})?[.)]?$').hasMatch(text.substring(ws[0], we[0]));

  final xs = List<double>.filled(count, 0), xe = List<double>.filled(count, 0);
  for (var k = 0; k < count; k++) {
    final (l, r) = box(ws[k], we[k]);
    xs[k] = l;
    xe[k] = r;
  }
  // Stretchable space before word k: total width and how many spaces.
  final glueTo = List<double>.filled(count, 0), spacesTo = List<int>.filled(count, 0);
  for (var k = 1; k < count; k++) {
    // (The space after the paragraph number stays a normal space.)
    if (numbered && k == 1) continue;
    glueTo[k] = glueTo[k - 1] + xs[k] - xe[k - 1];
    spacesTo[k] = spacesTo[k - 1] + ws[k] - we[k - 1];
  }

  // Every place a line may end, in order.
  final x0 = from == ws[0] ? xs[0] : x(from);
  final cands = <_Cand>[_Cand(from, from, -1, x0, x0, 0, 0, 0, 0)];
  for (var k = 0; k < count; k++) {
    // Inside a "word": after "…" / "—" (daughter…Moses, that—of), and Tamil split points.
    final inside = <(int, bool)>[
      for (final p in _punctBreaks(text, ws[k], we[k])) (p, true),
      if (splitWords)
        for (final p in _splitPoints(text, ws[k], we[k])) (p, false),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final (p, punct) in inside) {
      final xp = box(ws[k], p).$2;
      cands.add(_Cand(p, p, p, xp, xp, glueTo[k], glueTo[k], spacesTo[k], spacesTo[k], punct: punct));
    }
    if (k + 1 < count) {
      if (numbered && k == 0) continue;
      cands.add(_Cand(we[k], ws[k + 1], -1, xe[k], xs[k + 1], glueTo[k], glueTo[k + 1], spacesTo[k],
          spacesTo[k + 1]));
    } else {
      cands.add(_Cand(we[k], to, -1, xe[k], xe[k], glueTo[k], glueTo[k], spacesTo[k], spacesTo[k]));
    }
  }
  final last = cands.length - 1;

  final best = List<double>.filled(cands.length, double.infinity);
  final prev = List<int>.filled(cands.length, -1);
  best[0] = 0;
  for (var a = 0; a < last; a++) {
    if (best[a] == double.infinity) continue;
    final ca = cands[a];
    for (var b = a + 1; b <= last; b++) {
      final cb = cands[b];
      final l = cb.xEnd - ca.xNext;
      final g = cb.glueEnd - ca.glueNext;
      final isLast = b == last;
      double cost;
      if (l - g * _shrink > w) {
        if (b > a + 1) break; // too long even with narrower spaces
        cost = 1e9; // a piece longer than the line: it must go alone
      } else if (isLast && lastIsEnd && l <= w) {
        cost = 0; // the paragraph's last line stays as it is
      } else {
        double bad;
        // (Not capped: with a cap, a line with one huge gap — or a line with no space
        // at all, like "4 இப்" — cost the same as a merely loose one, so such lines were
        // chosen and showed as holes in the paragraph.)
        if (g <= 0) {
          bad = l >= w - 0.5 ? 0 : 1e6 + (w - l) * 1e3; // nothing to stretch: a hole
        } else {
          final r = (w - l) / g;
          final ratio = r >= 0 ? r : -r / _shrink;
          bad = 100 * ratio * ratio * ratio;
        }
        cost = (10 + bad) * (10 + bad);
      }
      if (cb.split >= 0 && !cb.punct) {
        cost += _splitCost;
        if (ca.split >= 0 && !ca.punct) cost += _twoSplitsCost;
      }
      final total = best[a] + cost;
      if (total < best[b]) {
        best[b] = total;
        prev[b] = a;
      }
    }
  }
  if (best[last] == double.infinity) return;

  final lines = <(int, int)>[];
  for (var b = last; b > 0; b = prev[b]) {
    lines.add((prev[b], b));
  }
  for (final (a, b) in lines.reversed) {
    final ca = cands[a], cb = cands[b];
    final isLast = b == last;
    if (!isLast) {
      if (cb.split >= 0) {
        splits.add(cb.split);
      } else {
        kind[cb.next - 1] = -2; // the space before the next line's first word
      }
    }
    planned.add(cb.xEnd - ca.xNext);
    final spaces = cb.spacesEnd - ca.spacesNext;
    if (spaces <= 0) continue;
    final l = cb.xEnd - ca.xNext;
    final g = cb.glueEnd - ca.glueNext;
    double extra;
    if (isLast && lastIsEnd) {
      extra = l > w ? (w - l) / spaces : 0;
    } else {
      // Every line but the last fills the width, however loose (as printed books do; a
      // short line in the middle of a paragraph looks like a gap).
      extra = (w - l) / spaces;
    }
    if (extra == 0) continue;
    final k = spacing.length;
    spacing.add(extra);
    for (var c = numbered ? math.max(ca.next, ws[1]) : ca.next; c < cb.end; c++) {
      if (text[c] == ' ') kind[c] = k;
    }
  }
}
