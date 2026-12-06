import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Small pictures for the message list switch (drawn on a 24 × 24 grid, in the colour
/// of the button's text / icons).

/// A cassette tape (the messages that can be listened to).
class TapeIcon extends StatelessWidget {
  const TapeIcon({super.key, this.size = 22});
  final double size;

  @override
  Widget build(BuildContext context) => _Picture(size: size, painter: _TapePainter.new);
}

/// Books standing in a row, the last one leaning (the series).
class BooksRowIcon extends StatelessWidget {
  const BooksRowIcon({super.key, this.size = 22});
  final double size;

  @override
  Widget build(BuildContext context) => _Picture(size: size, painter: _BooksPainter.new);
}

/// "அஆ" in Tamil, "A-Z" in English (the quick list, by first letter).
class AzIcon extends StatelessWidget {
  const AzIcon({super.key, this.size = 22, this.english = false});
  final double size;
  final bool english;

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? DefaultTextStyle.of(context).style.color;
    return SizedBox(
      width: size * 1.3,
      height: size,
      child: FittedBox(
        child: Text(english ? 'A-Z' : 'அஆ',
            style: TextStyle(fontWeight: FontWeight.w700, color: color, height: 1, letterSpacing: -0.3)),
      ),
    );
  }
}

class _Picture extends StatelessWidget {
  const _Picture({required this.size, required this.painter});
  final double size;
  final CustomPainter Function(Color) painter;

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? DefaultTextStyle.of(context).style.color ?? Colors.black;
    return SizedBox(width: size, height: size, child: CustomPaint(painter: painter(color)));
  }
}

class _TapePainter extends CustomPainter {
  _TapePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    Paint line(double w) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    // The case, the two reels and the tape between them, the head window at the bottom.
    canvas.drawRRect(RRect.fromLTRBR(2, 5, 22, 19, const Radius.circular(2.5)), line(1.8));
    canvas.drawCircle(const Offset(8.5, 10.5), 2, line(1.6));
    canvas.drawCircle(const Offset(15.5, 10.5), 2, line(1.6));
    canvas.drawLine(const Offset(8.5, 8.5), const Offset(15.5, 8.5), line(1.4));
    canvas.drawPath(
        Path()
          ..moveTo(6.5, 19)
          ..lineTo(8.1, 15.6)
          ..lineTo(15.9, 15.6)
          ..lineTo(17.5, 19),
        line(1.6));
  }

  @override
  bool shouldRepaint(_TapePainter old) => old.color != color;
}

class _BooksPainter extends CustomPainter {
  _BooksPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final fill = Paint()..color = color;
    const r = Radius.circular(0.6);
    // Three books standing (different heights), with a small band near the top of each.
    final cut = Paint()
      ..blendMode = BlendMode.clear
      ..strokeWidth = 0.9;
    canvas.saveLayer(Offset.zero & const Size(24, 24), Paint());
    canvas.drawRRect(RRect.fromLTRBR(2.5, 6, 6.1, 20, r), fill);
    canvas.drawRRect(RRect.fromLTRBR(7, 3.5, 10.8, 20, r), fill);
    canvas.drawRRect(RRect.fromLTRBR(11.7, 7, 14.9, 20, r), fill);
    canvas.drawLine(const Offset(3.2, 9), const Offset(5.4, 9), cut);
    canvas.drawLine(const Offset(7.8, 7), const Offset(10, 7), cut);
    canvas.drawLine(const Offset(12.3, 10), const Offset(14.3, 10), cut);
    canvas.restore();
    // The fourth leans on them.
    canvas.save();
    canvas.translate(17.9, 20);
    canvas.rotate(14 * math.pi / 180);
    canvas.drawRRect(RRect.fromLTRBR(-1.7, -15, 1.7, 0.2, r), fill);
    canvas.restore();
    // The shelf.
    canvas.drawLine(
        const Offset(1.5, 21),
        const Offset(22.5, 21),
        Paint()
          ..color = color
          ..strokeWidth = 1.4);
  }

  @override
  bool shouldRepaint(_BooksPainter old) => old.color != color;
}
