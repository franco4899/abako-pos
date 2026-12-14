// abako_theme.dart
// Colores, tipografías y piezas compartidas por las animaciones de Abako.

import 'dart:math' as math;

import 'package:flutter/material.dart';

abstract final class AnimColors {
  static const green = Color(0xFF1C5238); // verde marca (fondos)
  static const greenMid = Color(0xFF1B9C5A); // botones, éxito
  static const greenText = Color(0xFF147A45);
  static const greenSoft = Color(0xFFE6F5EC);
  static const mint = Color(0xFF6FD39B);
  static const mintPale = Color(0xFF9FE1CB);
  static const sage = Color(0xFFBFD8C9);
  static const sageLight = Color(0xFFDCEBE2);
  static const cream = Color(0xFFF4E9DA);
  static const ground = Color(0xFFE9E7DF); // fondo crema de la app
  static const line = Color(0xFFE3E0D8);
  static const lineStrong = Color(0xFFD6D2C7);
  static const ink = Color(0xFF1A2620);
  static const muted = Color(0xFF5F6B64);
  static const coral = Color(0xFFF0997B);
  static const coralPale = Color(0xFFF5C4B3);
  static const terracotta = Color(0xFFD85A30);
  static const rust = Color(0xFF993C1D);
  static const sky = Color(0xFF85B7EB);
  static const skyPale = Color(0xFFE6F1FB);
  static const blue = Color(0xFF378ADD);
  static const lilac = Color(0xFFAFA9EC);
  static const violet = Color(0xFF7F77DD);
  static const indigo = Color(0xFF26215C);
  static const leaf = Color(0xFF97C459);
  static const leafDark = Color(0xFF27500A);
  static const smoke = Color(0xFFB4B2A9);
  static const red = Color(0xFFE24B4A);
  static const redSoft = Color(0xFFF09595);
  static const redPale = Color(0xFFF7C1C1);
  static const redText = Color(0xFFA63D33);
}


/// Progreso de un tramo [a, b] dentro de una animación 0..1, con curva.
double seg(double t, double a, double b, [Curve curve = Curves.easeOut]) =>
    curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

double lerp(double a, double b, double t) => a + (b - a) * t;

/// Check que se dibuja de a poco (caja de 48x48).
class CheckPainter extends CustomPainter {
  CheckPainter(this.progress, {this.color = AnimColors.cream, this.strokeWidth = 5});
  final double progress;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    canvas.scale(size.width / 48);
    final path = Path()
      ..moveTo(12, 25)
      ..lineTo(21, 34)
      ..lineTo(37, 16);
    final m = path.computeMetrics().first;
    canvas.drawPath(
      m.extractPath(0, m.length * progress),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(CheckPainter old) => old.progress != progress || old.color != color;
}

/// Transición: la pantalla nueva se abre en un círculo desde el centro.
/// Se usa al salir del splash y al desbloquear con huella.
class CircleRevealRoute<T> extends PageRouteBuilder<T> {
  CircleRevealRoute({required WidgetBuilder builder, Offset? center})
      : super(
          transitionDuration: const Duration(milliseconds: 600),
          reverseTransitionDuration: const Duration(milliseconds: 300),
          pageBuilder: (context, _, _) => builder(context),
          transitionsBuilder: (context, animation, _, child) {
            final t = CurvedAnimation(parent: animation, curve: const Cubic(.7, 0, .3, 1));
            return AnimatedBuilder(
              animation: t,
              builder: (context, child) =>
                  ClipPath(clipper: _CircleClipper(t.value, center), child: child),
              child: child,
            );
          },
        );
}

class _CircleClipper extends CustomClipper<Path> {
  _CircleClipper(this.t, this.center);
  final double t;
  final Offset? center;

  @override
  Path getClip(Size size) {
    final c = center ?? size.center(Offset.zero);
    final r = math.sqrt(size.width * size.width + size.height * size.height) * t;
    return Path()..addOval(Rect.fromCircle(center: c, radius: r));
  }

  @override
  bool shouldReclip(_CircleClipper old) => old.t != t || old.center != center;
}
