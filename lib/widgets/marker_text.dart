import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../models/highlight.dart';

/// The highlight colours (in the text they come as a span's background colour).
final Set<int> _markerColors = {for (final c in HighlightColor.values) c.color.toARGB32()};

/// Text whose highlights look drawn by hand with a marker pen (soft ends, slightly
/// uneven edges, a little narrower than the line) instead of flat rectangles.
///
/// [span] is the text as before, with highlights as background colours. [builder]
/// draws the text (a Text.rich or RichText, with its own key if it has one) from the
/// same span with those backgrounds taken out; the strokes are painted behind it.
/// Other backgrounds (the chosen words, search matches) stay as they were.
class MarkerText extends StatefulWidget {
  const MarkerText({super.key, required this.span, required this.builder});

  final InlineSpan span;
  final Widget Function(InlineSpan span) builder;

  @override
  State<MarkerText> createState() => _MarkerTextState();
}

class _MarkerTextState extends State<MarkerText> {
  final _box = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final marks = <(int, int, int)>[]; // (start, end, colour) in the text
    var at = 0;

    InlineSpan strip(InlineSpan s) {
      if (s is! TextSpan) {
        at += 1; // a widget in the text takes one place
        return s;
      }
      final style = s.style;
      final bg = style?.backgroundColor;
      final isMark = bg != null && _markerColors.contains(bg.toARGB32());
      final start = at;
      at += s.text?.length ?? 0;
      final children = s.children?.map(strip).toList();
      if (isMark && at > start) {
        final c = bg!.toARGB32();
        // Join with the stroke just before it when it is the same colour.
        if (marks.isNotEmpty && marks.last.$2 == start && marks.last.$3 == c) {
          final last = marks.removeLast();
          marks.add((last.$1, at, c));
        } else {
          marks.add((start, at, c));
        }
      }
      if (!isMark && children == null) return s;
      return TextSpan(
        text: s.text,
        children: children,
        style: isMark ? style!.copyWith(backgroundColor: Colors.transparent) : style,
        recognizer: s.recognizer,
        mouseCursor: s.mouseCursor,
        onEnter: s.onEnter,
        onExit: s.onExit,
        semanticsLabel: s.semanticsLabel,
        locale: s.locale,
        spellOut: s.spellOut,
      );
    }

    final span = strip(widget.span);
    return CustomPaint(
      painter: _MarkerPainter(_box, marks),
      child: KeyedSubtree(key: _box, child: widget.builder(span)),
    );
  }
}

class _MarkerPainter extends CustomPainter {
  _MarkerPainter(this.box, this.marks);

  final GlobalKey box;
  final List<(int, int, int)> marks;

  RenderParagraph? _paragraph() {
    RenderObject? r = box.currentContext?.findRenderObject();
    while (r != null && r is! RenderParagraph) {
      RenderObject? child;
      r.visitChildren((c) => child ??= c);
      r = child;
    }
    final p = r as RenderParagraph?;
    return p != null && p.attached && p.hasSize ? p : null;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (marks.isEmpty) return;
    final p = _paragraph();
    if (p == null) return;
    for (final (start, end, color) in marks) {
      final boxes = p.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
        boxHeightStyle: ui.BoxHeightStyle.tight,
      );
      // One stroke per line: join the pieces that sit on the same line.
      final lines = <Rect>[];
      for (final b in boxes) {
        final r = b.toRect();
        if (r.width <= 0 || r.height <= 1) continue; // (a justified gap: joined below)
        final i = lines.indexWhere((l) => (l.center.dy - r.center.dy).abs() < r.height * 0.5);
        if (i < 0) {
          lines.add(r);
        } else {
          lines[i] = lines[i].expandToInclude(r);
        }
      }
      final paint = Paint()
        ..color = Color(color)
        ..isAntiAlias = true
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.7);
      for (final r in lines) {
        canvas.drawPath(_stroke(r), paint);
      }
    }
  }

  /// A marker stroke over [r]: rounded, slightly slanted ends and gently uneven edges.
  /// The unevenness comes from the place on the page, so it never flickers.
  static Path _stroke(Rect r) {
    final seed = r.left * 0.37 + r.top * 0.91;
    double j(int k) {
      final x = math.sin(seed * 12.9898 + k * 78.233) * 43758.5453;
      return x - x.floorToDouble(); // 0..1
    }

    final h = r.height;
    final top = r.top + h * 0.10;
    final bottom = r.bottom - h * 0.04;
    final mid = (top + bottom) / 2;
    final left = r.left - 1.5;
    final right = r.right + 1.5;
    final w = right - left;
    final wave = math.max(0.8, h * 0.05);
    final end = h * 0.16; // how far the round ends bulge out

    final path = Path()..moveTo(left + end * 0.6, top + j(1) * wave);
    // Top edge, gently uneven.
    path.cubicTo(
      left + w * 0.33, top - wave + j(2) * wave * 2,
      left + w * 0.66, top - wave + j(3) * wave * 2,
      right - end * 0.3, top + j(4) * wave,
    );
    // Right end: round, leaning a little.
    path.quadraticBezierTo(right + end, mid + (j(5) - 0.5) * wave * 2, right - end * 0.1, bottom - j(6) * wave);
    // Bottom edge.
    path.cubicTo(
      left + w * 0.66, bottom + wave - j(7) * wave * 2,
      left + w * 0.33, bottom + wave - j(8) * wave * 2,
      left + end * 0.1, bottom - j(9) * wave,
    );
    // Left end: round, leaning the other way.
    path.quadraticBezierTo(left - end, mid + (j(10) - 0.5) * wave * 2, left + end * 0.6, top + j(1) * wave);
    path.close();
    return path;
  }

  @override
  bool shouldRepaint(_MarkerPainter old) => !listEquals(old.marks, marks);
}
