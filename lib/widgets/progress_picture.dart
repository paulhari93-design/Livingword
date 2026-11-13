import 'package:flutter/material.dart';

/// Hofmann's picture of the Lord without colour (shown before anything is downloaded).
Widget greyPicture({BoxFit fit = BoxFit.cover, double? width, double? height}) => ColorFiltered(
      colorFilter: const ColorFilter.matrix(<double>[
        0.2126, 0.7152, 0.0722, 0, 0,
        0.2126, 0.7152, 0.0722, 0, 0,
        0.2126, 0.7152, 0.0722, 0, 0,
        0, 0, 0, 1, 0,
      ]),
      child: Image.asset('assets/home_jesus.jpg', fit: fit, width: width, height: height),
    );

/// The download progress as a picture, drawn from the bottom up: the pencil sketch goes
/// first, and the painting's colours follow a little behind it ([_lead] of the height),
/// reaching the top when the download is done ([progress] 0..1).
class ProgressPicture extends StatelessWidget {
  const ProgressPicture({super.key, required this.progress});
  final double progress;

  static const _ratio = 960 / 1184;
  static const _lead = 0.14; // how far the pencil is ahead of the colours (about two lines)

  /// How far up the colours are at download progress [p] (0..1).
  static double colourAt(double p) => (p * (1 + _lead) - _lead).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AspectRatio(
      aspectRatio: _ratio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: progress.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOut,
          builder: (_, p, __) {
            final front = p * (1 + _lead);
            final pencil = front.clamp(0.0, 1.0);
            final colour = (front - _lead).clamp(0.0, 1.0);
            return Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0xFFF7F1E4)),
                  // The pencil sketch, from the bottom up.
                  ClipRect(
                    clipper: RevealClipper(pencil, fromBottom: true),
                    child: Image.asset('assets/home_jesus_sketch.jpg', fit: BoxFit.cover),
                  ),
                  // The colours, following the pencil.
                  ClipRect(
                    clipper: RevealClipper(colour, fromBottom: true),
                    child: Image.asset('assets/home_jesus.jpg', fit: BoxFit.cover),
                  ),
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        child: Text('${(progress.clamp(0.0, 1.0) * 100).round()}%',
                            style: theme.textTheme.labelMedium?.copyWith(color: Colors.white)),
                      ),
                    ),
                  ),
                ],
              );
          },
        ),
      ),
    );
  }
}

/// Shows the part [f] (0..1) of the picture: from the bottom up, or from the top down.
class RevealClipper extends CustomClipper<Rect> {
  const RevealClipper(this.f, {required this.fromBottom});
  final double f;
  final bool fromBottom;

  @override
  Rect getClip(Size size) {
    final h = size.height * f;
    return fromBottom
        ? Rect.fromLTRB(0, size.height - h, size.width, size.height)
        : Rect.fromLTRB(0, 0, size.width, h);
  }

  @override
  bool shouldReclip(RevealClipper old) => old.f != f || old.fromBottom != fromBottom;
}
