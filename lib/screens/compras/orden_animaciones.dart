import 'dart:async';
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../../theme/abako_colors.dart';
import '../../utils/formato.dart';
import '../historial/historial_comun.dart';

// Piezas animadas de la orden de compra. Vienen del diseño "abako_orden_compra"
// (2026-12-14), pasadas a los colores y tipografías de la app.

/// Entra deslizando desde abajo con fundido, después de [delay].
class Aparecer extends StatefulWidget {
  const Aparecer({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.desde = const Offset(0, 0.25),
  });

  final Widget child;
  final Duration delay;
  final Offset desde;

  @override
  State<Aparecer> createState() => _AparecerState();
}

class _AparecerState extends State<Aparecer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
  );
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return widget.child;
    return FadeTransition(
      opacity: CurvedAnimation(parent: _c, curve: Curves.easeOut),
      child: SlideTransition(
        position: Tween(
          begin: widget.desde,
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: _c, curve: Curves.easeOutCubic)),
        child: widget.child,
      ),
    );
  }
}

/// Da un "latido" (escala 1 → 1.22 → 1) cada vez que cambia [valor].
class Latido extends StatefulWidget {
  const Latido({super.key, required this.valor, required this.child});

  final Object valor;
  final Widget child;

  @override
  State<Latido> createState() => _LatidoState();
}

class _LatidoState extends State<Latido> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
  );
  late final Animation<double> _escala = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: 1.0,
        end: 1.22,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 40,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: 1.22,
        end: 1.0,
      ).chain(CurveTween(curve: Curves.easeIn)),
      weight: 60,
    ),
  ]).animate(_c);

  @override
  void didUpdateWidget(covariant Latido oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.valor != widget.valor) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ScaleTransition(scale: _escala, child: widget.child);
}

/// Monto que cuenta hacia el nuevo valor cada vez que cambia.
class TotalAnimado extends StatelessWidget {
  const TotalAnimado({super.key, required this.total, required this.estilo});

  final double total;
  final TextStyle estilo;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: total),
      duration: const Duration(milliseconds: 480),
      curve: Curves.easeOutCubic,
      builder: (_, v, _) => Text(fmtPesos(v), style: estilo),
    );
  }
}

/// Aviso con el tilde que se dibuja. Devuelve true si tocaron
/// "Ya llegó: recibir"; false o null, "Listo".
Future<bool?> mostrarPedidoConfirmado(
  BuildContext context, {
  required String resumen,
  required String proveedor,
  required double total,
}) {
  return showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Cerrar',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 380),
    pageBuilder: (ctx, _, _) => SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Material(
              color: AbakoColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(color: AbakoColors.cardBorder),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const _CirculoCheck(),
                    const SizedBox(height: 16),
                    Text(
                      'Pedido confirmado',
                      style: txtDisplay(21),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    Text.rich(
                      TextSpan(
                        style: txtBody(
                          14.5,
                          color: AbakoColors.textMuted,
                        ).copyWith(height: 1.5),
                        children: [
                          TextSpan(
                            text: proveedor.trim().isEmpty
                                ? '$resumen por '
                                : '$resumen a ${proveedor.trim()} por ',
                          ),
                          TextSpan(
                            text: fmtPesos(total),
                            style: TextStyle(
                              color: AbakoColors.textDark,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const TextSpan(
                            text:
                                '. Cuando llegue, tocá Recibir y se suma al stock.',
                          ),
                        ],
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AbakoColors.textDark,
                              side: BorderSide(
                                color: AbakoColors.bordeFuerte,
                                width: 1.5,
                              ),
                              minimumSize: const Size(0, 52),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: Text(
                              'Listo',
                              style: txtBody(14.5, weight: FontWeight.w700),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            style: FilledButton.styleFrom(
                              backgroundColor: AbakoColors.accentGreen,
                              minimumSize: const Size(0, 52),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: Text(
                              'Ya llegó: recibir',
                              style: txtBody(
                                14.5,
                                weight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, anim, _, child) {
      final curva = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curva,
        child: ScaleTransition(
          scale: Tween(begin: 0.94, end: 1.0).animate(curva),
          child: child,
        ),
      );
    },
  );
}

class _CirculoCheck extends StatefulWidget {
  const _CirculoCheck();

  @override
  State<_CirculoCheck> createState() => _CirculoCheckState();
}

class _CirculoCheckState extends State<_CirculoCheck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final escala = CurvedAnimation(
      parent: _c,
      curve: const Interval(0, 0.45, curve: Curves.easeOutBack),
    );
    final trazo = CurvedAnimation(
      parent: _c,
      curve: const Interval(0.35, 1, curve: Curves.easeOut),
    );
    return ScaleTransition(
      scale: escala,
      child: Container(
        width: 84,
        height: 84,
        decoration: BoxDecoration(
          color: AbakoColors.accentGreen,
          shape: BoxShape.circle,
        ),
        child: AnimatedBuilder(
          animation: trazo,
          builder: (_, _) => CustomPaint(
            painter: _TildePainter(progreso: trazo.value, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

/// Dibuja el tilde (M5 12.5 L9.5 17 L19 7.5 en una caja de 24) hasta [progreso].
class _TildePainter extends CustomPainter {
  _TildePainter({required this.progreso, required this.color});

  final double progreso;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progreso <= 0) return;
    final lado = size.shortestSide * 0.45;
    final s = lado / 24;
    final o = Offset((size.width - lado) / 2, (size.height - lado) / 2);
    final path = Path()
      ..moveTo(o.dx + 5 * s, o.dy + 12.5 * s)
      ..lineTo(o.dx + 9.5 * s, o.dy + 17 * s)
      ..lineTo(o.dx + 19 * s, o.dy + 7.5 * s);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final out = Path();
    for (final PathMetric m in path.computeMetrics()) {
      out.addPath(m.extractPath(0, m.length * progreso), Offset.zero);
    }
    canvas.drawPath(out, paint);
  }

  @override
  bool shouldRepaint(covariant _TildePainter old) => old.progreso != progreso;
}
