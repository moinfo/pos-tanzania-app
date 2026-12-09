import 'dart:math';
import 'package:flutter/material.dart';

/// Small coloured confetti pieces drifting down the screen in a slow loop --
/// a festive-season background touch. Purely decorative: wrap it with
/// `IgnorePointer` wherever it sits over tappable content (see LoginScreen).
class FallingConfetti extends StatefulWidget {
  final int count;
  final List<Color> colors;

  const FallingConfetti({
    super.key,
    this.count = 28,
    this.colors = const [
      Color(0xFFFFC93C), // logo yellow
      Color(0xFF2ECC71), // logo green
      Color(0xFF3B82F6), // logo blue
      Color(0xFFF7941D), // logo orange
      Colors.white,
    ],
  });

  @override
  State<FallingConfetti> createState() => _FallingConfettiState();
}

class _FallingConfettiState extends State<FallingConfetti>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<_ConfettiPiece> _pieces;

  @override
  void initState() {
    super.initState();
    final rng = Random(7);
    _pieces = List.generate(widget.count, (_) => _ConfettiPiece.random(rng, widget.colors));
    _controller = AnimationController(vsync: this, duration: const Duration(seconds: 14))
      ..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => CustomPaint(
          size: Size.infinite,
          painter: _ConfettiPainter(_pieces, _controller.value),
        ),
      ),
    );
  }
}

class _ConfettiPiece {
  final double x; // 0..1, horizontal position
  final double startDelay; // 0..1, offset into the loop
  final double fallSpeed; // relative speed multiplier
  final double size;
  final double drift; // horizontal sway amplitude
  final double spin;
  final Color color;
  final bool isCircle;

  _ConfettiPiece({
    required this.x,
    required this.startDelay,
    required this.fallSpeed,
    required this.size,
    required this.drift,
    required this.spin,
    required this.color,
    required this.isCircle,
  });

  factory _ConfettiPiece.random(Random rng, List<Color> colors) {
    return _ConfettiPiece(
      x: rng.nextDouble(),
      startDelay: rng.nextDouble(),
      fallSpeed: 0.6 + rng.nextDouble() * 0.8,
      size: 4 + rng.nextDouble() * 5,
      drift: 8 + rng.nextDouble() * 14,
      spin: (rng.nextBool() ? 1 : -1) * (1 + rng.nextDouble() * 2),
      color: colors[rng.nextInt(colors.length)],
      isCircle: rng.nextBool(),
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  final List<_ConfettiPiece> pieces;
  final double t;

  _ConfettiPainter(this.pieces, this.t);

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in pieces) {
      // Each piece loops top-to-bottom at its own speed/offset so the fall
      // reads continuous rather than resetting all at once.
      final progress = ((t * p.fallSpeed) + p.startDelay) % 1.0;
      final y = progress * (size.height + 40) - 20;
      final x = p.x * size.width + sin((progress * 2 * pi) + p.startDelay * 10) * p.drift;
      final angle = progress * 2 * pi * p.spin;

      final paint = Paint()..color = p.color.withValues(alpha: 0.75);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(angle);
      if (p.isCircle) {
        canvas.drawCircle(Offset.zero, p.size / 2, paint);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset.zero, width: p.size, height: p.size * 0.5),
            Radius.circular(p.size * 0.15),
          ),
          paint,
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiPainter oldDelegate) => oldDelegate.t != t;
}
