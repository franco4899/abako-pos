// splash_screen.dart
// Pantalla de apertura: el ábaco cuenta, aparece "Stock y Ventas" y se va.
//
// AbakoSplash(
//   ready: initApp(),                // Future con la carga inicial (DB, sesión…)
//   onFinished: () => navigator.pushReplacement(CircleRevealRoute(builder: …)),
// )
//
// Si `ready` tarda más que la intro, los puntitos siguen saltando hasta que termine.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'abacus_mark.dart';
import 'abako_theme.dart';

class AbakoSplash extends StatefulWidget {
  const AbakoSplash({
    super.key,
    required this.ready,
    required this.onFinished,
    this.tagline = 'Tu stock y tus ventas, en orden',
  });

  final Future<void> ready;
  final VoidCallback onFinished;
  final String tagline;

  @override
  State<AbakoSplash> createState() => _AbakoSplashState();
}

class _AbakoSplashState extends State<AbakoSplash> with TickerProviderStateMixin {
  static const _total = 2000.0; // ms de la intro

  late final _intro = AnimationController(vsync: this, duration: const Duration(milliseconds: 2000));
  late final _dots = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();
  late final _outro = AnimationController(vsync: this, duration: const Duration(milliseconds: 350));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.of(context).disableAnimations) _intro.value = 1;
    _run();
  }

  Future<void> _run() async {
    try {
      await Future.wait<void>([_intro.forward(), widget.ready]);
    } catch (_) {
      // si la carga falla, igual salimos: la pantalla siguiente muestra el error
    }
    if (!mounted) return;
    await _outro.forward();
    if (mounted) widget.onFinished();
  }

  @override
  void dispose() {
    _intro.dispose();
    _dots.dispose();
    _outro.dispose();
    super.dispose();
  }

  double _ms(double t, double from, double dur, [Curve c = Curves.easeOut]) =>
      seg(t, from / _total, (from + dur) / _total, c);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AnimColors.green,
      body: AnimatedBuilder(
        animation: Listenable.merge([_intro, _dots, _outro]),
        builder: (context, _) {
          final t = _intro.value;
          final out = Curves.easeIn.transform(_outro.value);

          final pop = _ms(t, 0, 500, Curves.easeOutBack);
          final bump = math.sin(_ms(t, 1150, 350) * math.pi) * -6;
          final beads = List.generate(9, (i) {
            final row = AbacusPainter.beadSpecs[i].y == 42 ? 0 : (AbacusPainter.beadSpecs[i].y == 66 ? 1 : 2);
            return _ms(t, 350.0 + row * 110 + (i % 4) * 70, 520, Curves.easeInOutCubic);
          });

          return Opacity(
            opacity: 1 - out,
            child: Transform.scale(
              scale: 1 - .08 * out,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Transform.translate(
                      offset: Offset(0, bump),
                      child: Transform.rotate(
                        angle: (1 - pop) * -0.14,
                        child: Transform.scale(
                          scale: lerp(.6, 1, pop),
                          child: Opacity(
                            opacity: pop.clamp(0.0, 1.0),
                            child: CustomPaint(
                              size: const Size.square(132),
                              painter: AbacusPainter(frame: _ms(t, 0, 650), beads: beads),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    SizedBox(
                      height: 58,
                      // "Stock y Ventas" es largo: en celus angostos se achica en vez de cortarse.
                      child: FittedBox(fit: BoxFit.scaleDown, child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final (i, ch) in 'Stock y Ventas'.split('').indexed)
                            Builder(builder: (_) {
                              final p = _ms(t, 1100.0 + i * 30, 420, Curves.easeOutBack); // 14 letras: más rápido que con "Abako"
                              return Opacity(
                                opacity: p.clamp(0.0, 1.0),
                                child: Transform.translate(
                                  offset: Offset(0, 18 * (1 - p)),
                                  child: Text(ch,
                                      style: GoogleFonts.bricolageGrotesque(fontWeight: FontWeight.w700,
                                        fontSize: 48,
                                        letterSpacing: -1,
                                        color: AnimColors.cream,
                                      )),
                                ),
                              );
                            }),
                        ],
                      )),
                    ),
                    const SizedBox(height: 4),
                    Builder(builder: (_) {
                      final p = _ms(t, 1500, 400);
                      return Opacity(
                        opacity: p,
                        child: Transform.translate(
                          offset: Offset(0, 6 * (1 - p)),
                          child: Text(widget.tagline,
                              style: GoogleFonts.plusJakartaSans(fontSize: 14, color: AnimColors.sage)),
                        ),
                      );
                    }),
                    const SizedBox(height: 40),
                    Opacity(
                      opacity: _ms(t, 1700, 300),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: List.generate(3, (i) {
                          final ph = ((_dots.value - i * .13) % 1.0);
                          final dy = ph < .5 ? -5 * math.sin(ph * 2 * math.pi) : 0.0;
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: Transform.translate(
                              offset: Offset(0, dy),
                              child: Container(
                                width: 7,
                                height: 7,
                                decoration: const BoxDecoration(color: AnimColors.mint, shape: BoxShape.circle),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
