// abacus_mark.dart
// El ábaco de la marca. Se usa animado en el splash y quieto en la huella.

import 'package:flutter/material.dart';

import 'abako_theme.dart';

class AbacusPainter extends CustomPainter {
  AbacusPainter({
    this.frame = 1,
    this.beads,
    this.lineColor = AnimColors.cream,
    this.lineWidth = 6,
    this.ghostBeads = false,
  });

  /// Si es true, las cuentas que todavía no se movieron se ven tenues a la derecha.
  final bool ghostBeads;

  /// 0..1: cuánto del marco está dibujado.
  final double frame;

  /// Progreso de cada cuenta (9 valores, 0..1). null = todas en su lugar.
  final List<double>? beads;
  final Color lineColor;
  final double lineWidth;

  static const beadSpecs = [
    (x: 32.0, y: 42.0, color: AnimColors.coral),
    (x: 52.0, y: 42.0, color: AnimColors.coral),
    (x: 72.0, y: 42.0, color: AnimColors.coral),
    (x: 32.0, y: 66.0, color: AnimColors.mint),
    (x: 52.0, y: 66.0, color: AnimColors.mint),
    (x: 32.0, y: 90.0, color: AnimColors.sky),
    (x: 52.0, y: 90.0, color: AnimColors.sky),
    (x: 72.0, y: 90.0, color: AnimColors.sky),
    (x: 92.0, y: 90.0, color: AnimColors.lilac),
  ];
  static const _startX = 87.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 132);

    final framePaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = lineWidth
      ..strokeCap = StrokeCap.round;
    final rr = RRect.fromLTRBR(6, 6, 126, 126, const Radius.circular(30));
    if (frame >= 1) {
      canvas.drawRRect(rr, framePaint);
    } else if (frame > 0) {
      final m = (Path()..addRRect(rr)).computeMetrics().first;
      canvas.drawPath(m.extractPath(0, m.length * frame), framePaint);
    }

    final rod = Paint()
      ..color = lineColor.withValues(alpha: .28)
      ..strokeWidth = lineWidth / 2
      ..strokeCap = StrokeCap.round;
    for (final y in const [42.0, 66.0, 90.0]) {
      canvas.drawLine(Offset(22, y), Offset(110, y), rod);
    }

    for (var i = 0; i < beadSpecs.length; i++) {
      final p = beads?[i] ?? 1.0;
      if (p <= 0 && !ghostBeads) continue;
      final s = beadSpecs[i];
      final ramp = (p / .15).clamp(0.0, 1.0);
      final opacity = ghostBeads ? .25 + .75 * ramp : ramp;
      final x = _startX + (s.x - _startX) * Curves.easeOutBack.transform(p);
      canvas.drawCircle(Offset(x, s.y), 9, Paint()..color = s.color.withValues(alpha: opacity));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(AbacusPainter old) => true;
}

/// Ábaco quieto, para encabezados.
class AbacusMark extends StatelessWidget {
  const AbacusMark({super.key, this.size = 44});
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: AbacusPainter(lineWidth: 8),
      );
}
