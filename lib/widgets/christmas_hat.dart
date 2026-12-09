import 'package:flutter/material.dart';

/// A small decorative Santa hat, drawn procedurally (no image asset needed)
/// for perching on top of the app logo during the festive season. Place it
/// in a `Stack` with `clipBehavior: Clip.none` and a negative `Positioned`
/// offset so it hangs over the logo's edge rather than squeezing inside it.
class ChristmasHat extends StatelessWidget {
  final double size;

  const ChristmasHat({super.key, this.size = 40});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _ChristmasHatPainter()),
    );
  }
}

class _ChristmasHatPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final red = Paint()..color = const Color(0xFFD7263D);
    final shade = Paint()..color = const Color(0xFFA81B2C);
    final white = Paint()..color = Colors.white;

    // Compact silhouette: a narrow cone rising from the fur band, drooping
    // over to a pom-pom near the top -- kept inside [0,1] on every axis so
    // it never needs more canvas than its own small SizedBox.
    final body = Path()
      ..moveTo(size.width * 0.18, size.height * 0.92)
      ..quadraticBezierTo(
          size.width * 0.08, size.height * 0.55, size.width * 0.38, size.height * 0.22)
      ..quadraticBezierTo(
          size.width * 0.60, size.height * 0.02, size.width * 0.88, size.height * 0.14)
      ..quadraticBezierTo(
          size.width * 0.70, size.height * 0.20, size.width * 0.62, size.height * 0.34)
      ..quadraticBezierTo(
          size.width * 0.55, size.height * 0.46, size.width * 0.58, size.height * 0.82)
      ..close();
    canvas.drawPath(body, red);

    // Soft shade along the underside of the cone for a little depth.
    final shadePath = Path()
      ..moveTo(size.width * 0.18, size.height * 0.92)
      ..quadraticBezierTo(
          size.width * 0.22, size.height * 0.68, size.width * 0.40, size.height * 0.58)
      ..lineTo(size.width * 0.58, size.height * 0.82)
      ..close();
    canvas.drawPath(shadePath, shade);

    // Pom-pom at the drooping tip.
    canvas.drawCircle(
        Offset(size.width * 0.86, size.height * 0.13), size.width * 0.12, white);

    // Fur trim band across the base.
    final band = RRect.fromRectAndRadius(
      Rect.fromLTWH(size.width * 0.06, size.height * 0.84, size.width * 0.58, size.height * 0.16),
      Radius.circular(size.height * 0.08),
    );
    canvas.drawRRect(band, white);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
