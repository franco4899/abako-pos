import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import 'caja_tema.dart';

/// La animación de "Caja cerrada correctamente":
/// 1. el cajón con billetes entra en la caja registradora,
/// 2. cae un candado y rebota,
/// 3. el arco se traba con un "clic",
/// 4. el candado se pone verde, el ojo de la cerradura se vuelve un tilde,
/// 5. dos ondas y confeti.
/// Dura ~2,9 s. Con "reducir movimiento" aparece directo en el estado final.
class AnimacionCierreCaja extends StatefulWidget {
  const AnimacionCierreCaja({super.key, this.ancho = 200, this.onClic});

  final double ancho;

  /// Se llama en el momento en que el candado se traba (para un HapticFeedback, por ejemplo).
  final VoidCallback? onClic;

  /// Momento (0..1 del total) en que termina la parte principal; sirve para sincronizar textos.
  static const duracion = Duration(milliseconds: 2900);

  @override
  State<AnimacionCierreCaja> createState() => _AnimacionCierreCajaState();
}

class _AnimacionCierreCajaState extends State<AnimacionCierreCaja> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: AnimacionCierreCaja.duracion);
  bool _clicHecho = false;

  @override
  void initState() {
    super.initState();
    _c.addListener(() {
      if (!_clicHecho && _c.value >= 1.1 / 2.9) {
        _clicHecho = true;
        widget.onClic?.call();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _c.value = 1;
    } else if (!_c.isAnimating && _c.value == 0) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.ancho,
      height: widget.ancho * 168 / 200,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => CustomPaint(painter: _CierrePainter(_c.value * 2.9)),
      ),
    );
  }
}

/// Progreso 0..1 de un tramo [desde, desde+dur] (en segundos) con curva.
double _tramo(double s, double desde, double dur, [Curve curva = Curves.linear]) {
  final v = ((s - desde) / dur).clamp(0.0, 1.0);
  return curva.transform(v);
}

class _CierrePainter extends CustomPainter {
  _CierrePainter(this.s);

  /// Segundos transcurridos (0..2,9).
  final double s;

  static const _gris = Color(0xFFC9D2DD);
  static final _confeti = <(double, double, Color, double, double, bool)>[
    (-86, -40, CajaColores.acento, 8, 8, false),
    (80, -50, CajaColores.violeta, 8, 8, true),
    (-46, -84, CajaColores.coral, 6, 10, false),
    (40, -88, CajaColores.celeste, 8, 8, false),
    (-96, 10, CajaColores.acento, 7, 7, true),
    (92, 6, CajaColores.violeta, 6, 10, false),
    (2, -100, CajaColores.texto, 7, 7, true),
    (-66, -72, CajaColores.celeste, 8, 8, false),
    (66, -80, CajaColores.acento, 6, 10, false),
    (20, -60, CajaColores.coral, 7, 7, true),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 200);

    // Ondas (detrás de todo)
    for (final inicio in [1.35, 1.6]) {
      final r = _tramo(s, inicio, 1.3, Curves.easeOut);
      if (r > 0 && r < 1) {
        canvas.drawCircle(
          const Offset(100, 84),
          50 * (0.8 + r),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = inicio == 1.35 ? 3 : 2
            ..color = CajaColores.acento.withAlpha((255 * 0.7 * (1 - r)).round()),
        );
      }
    }

    // Confeti
    final p = _tramo(s, 1.35, 0.9, Curves.easeOut);
    if (p > 0 && p < 1) {
      final op = (p < 0.25 ? p / 0.25 : 1 - (p - 0.25) / 0.75).clamp(0.0, 1.0);
      for (final (dx, dy, color, w, h, redondo) in _confeti) {
        canvas.save();
        canvas.translate(100 + dx * p, 96 + dy * p);
        canvas.rotate(p * 160 * math.pi / 180);
        canvas.scale(0.3 + 0.7 * p);
        final paint = Paint()..color = color.withAlpha((255 * op).round());
        final rect = Rect.fromCenter(center: Offset.zero, width: w, height: h);
        redondo
            ? canvas.drawOval(rect, paint)
            : canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(2)), paint);
        canvas.restore();
      }
    }

    final borde = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = CajaColores.bordeFuerte;

    // Sombra en el piso
    canvas.drawOval(const Rect.fromLTWH(26, 154, 148, 12), Paint()..color = const Color(0x66000000));

    // Visor de la caja registradora
    final visor = RRect.fromRectAndRadius(const Rect.fromLTWH(56, 22, 88, 34), const Radius.circular(7));
    canvas.drawRRect(visor, Paint()..color = CajaColores.superficie);
    canvas.drawRRect(visor, borde);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(66, 31, 40, 6), const Radius.circular(3)),
        Paint()..color = CajaColores.bordeFuerte);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(66, 42, 24, 5), const Radius.circular(2.5)),
        Paint()..color = const Color(0xB33CE6B4));
    canvas.drawRect(const Rect.fromLTWH(88, 56, 24, 10), Paint()..color = CajaColores.superficie2);
    canvas.drawRect(const Rect.fromLTWH(88, 56, 24, 10), borde);

    // Billetes que bajan al cajón
    final b = _tramo(s, 0.15, 0.4, Curves.easeIn);
    if (b < 1) {
      canvas.save();
      canvas.translate(0, 14 * b);
      final a = (255 * (1 - b)).round();
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(58, 118, 34, 18), const Radius.circular(2)),
          Paint()..color = const Color(0xFF2F5A50).withAlpha(a));
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(96, 116, 34, 18), const Radius.circular(2)),
          Paint()..color = const Color(0xFF355270).withAlpha(a));
      canvas.restore();
    }

    // Cajón que entra
    final d = _tramo(s, 0.15, 0.55, Curves.easeOutBack);
    canvas.save();
    canvas.translate(0, 28 * (1 - d));
    final cajon = RRect.fromRectAndRadius(const Rect.fromLTWH(42, 124, 116, 26), const Radius.circular(6));
    canvas.drawRRect(cajon, Paint()..color = const Color(0xFF243040));
    canvas.drawRRect(cajon, borde..color = const Color(0xFF3A4A5E));
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(86, 134, 28, 5), const Radius.circular(2.5)),
        Paint()..color = CajaColores.bordeFuerte);
    canvas.restore();

    // Cuerpo
    final cuerpo = RRect.fromRectAndRadius(const Rect.fromLTWH(30, 64, 140, 66), const Radius.circular(12));
    canvas.drawRRect(cuerpo, Paint()..color = CajaColores.superficie2);
    canvas.drawRRect(cuerpo, borde..color = CajaColores.bordeFuerte);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(30, 64, 140, 10), const Radius.circular(5)),
        Paint()..color = const Color(0xFF243040));

    // Candado
    final caida = _tramo(s, 0.6, 0.6, Curves.easeOutBack);
    if (caida > 0) {
      canvas.save();
      canvas.translate(72, 66 + -80 * (1 - caida));
      // "clic": se aplasta un poco desde la base
      final clic = math.sin(math.pi * _tramo(s, 1.1, 0.3));
      canvas.translate(28, 64);
      canvas.scale(1 + 0.05 * clic, 1 - 0.06 * clic);
      canvas.translate(-28, -64);

      final opacidad = (caida * 3).clamp(0.0, 1.0);
      final cierre = _tramo(s, 1.1, 0.22, Curves.easeIn);
      final verde = _tramo(s, 1.3, 0.35, Curves.easeOut);
      final colorCuerpo = Color.lerp(_gris, CajaColores.acento, verde)!;

      // Arco
      canvas.save();
      canvas.translate(0, -9 * (1 - cierre));
      final arco = Path()
        ..moveTo(15, 30)
        ..lineTo(15, 20)
        ..arcToPoint(const Offset(41, 20), radius: const Radius.circular(13))
        ..lineTo(41, 30);
      canvas.drawPath(
        arco,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round
          ..color = _gris.withAlpha((255 * opacidad).round()),
      );
      canvas.restore();

      // Cuerpo del candado
      canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(6, 28, 44, 34), const Radius.circular(9)),
        Paint()..color = colorCuerpo.withAlpha((255 * opacidad).round()),
      );

      // Ojo de la cerradura que se desvanece
      final ojo = 1 - _tramo(s, 1.3, 0.2);
      if (ojo > 0) {
        final pOjo = Paint()..color = CajaColores.fondo.withAlpha((255 * ojo * opacidad).round());
        canvas.drawCircle(Offset(28, 41), 4.5, pOjo);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(26.2, 43, 3.6, 9), Radius.circular(1.5)), pOjo);
      }

      // Tilde que se dibuja
      final tilde = _tramo(s, 1.42, 0.35, Curves.easeOut);
      if (tilde > 0) {
        final path = Path()
          ..moveTo(18, 45.5)
          ..lineTo(24.5, 52)
          ..lineTo(38, 38.5);
        final out = Path();
        for (final PathMetric m in path.computeMetrics()) {
          out.addPath(m.extractPath(0, m.length * tilde), Offset.zero);
        }
        canvas.drawPath(
          out,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = CajaColores.sobreAcento,
        );
      }
      canvas.restore();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CierrePainter old) => old.s != s;
}

/// Tilde que se dibuja, para casillas y avisos.
class TildePainter extends CustomPainter {
  TildePainter({required this.progreso, Color? color, this.grosor = 3}) : color = color ?? CajaColores.sobreAcento;

  final double progreso;
  final Color color;
  final double grosor;

  @override
  void paint(Canvas canvas, Size size) {
    if (progreso <= 0) return;
    final s = size.shortestSide / 24;
    final path = Path()
      ..moveTo(5 * s, 12.5 * s)
      ..lineTo(9.5 * s, 17 * s)
      ..lineTo(19 * s, 7.5 * s);
    final out = Path();
    for (final PathMetric m in path.computeMetrics()) {
      out.addPath(m.extractPath(0, m.length * progreso), Offset.zero);
    }
    canvas.drawPath(
      out,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = grosor * s
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant TildePainter old) => old.progreso != progreso || old.color != color;
}

/// Tilde que se dibuja solo al aparecer.
class TildeAnimado extends StatelessWidget {
  TildeAnimado({super.key, this.tamano = 16, Color? color}) : color = color ?? CajaColores.sobreAcento;

  final double tamano;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
      builder: (_, v, _) =>
          CustomPaint(size: Size.square(tamano), painter: TildePainter(progreso: v, color: color, grosor: 3.4)),
    );
  }
}

/// Sacude el hijo de costado cada vez que cambia [valor] (para la diferencia del conteo).
class Sacudir extends StatefulWidget {
  const Sacudir({super.key, required this.valor, required this.child});

  final Object valor;
  final Widget child;

  @override
  State<Sacudir> createState() => _SacudirState();
}

class _SacudirState extends State<Sacudir> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));

  @override
  void didUpdateWidget(covariant Sacudir oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.valor != widget.valor) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final t = _c.value;
        final dx = math.sin(t * math.pi * 4) * 4 * (1 - t);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: widget.child,
    );
  }
}
