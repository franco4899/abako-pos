import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../animaciones/abako_theme.dart';
import '../theme/abako_colors.dart';
import '../utils/formato.dart';

// Sonido elegido por Franco (2026-11-21) de las animaciones nuevas.
final _sonidoVenta = AudioPlayer()..setPlayerMode(PlayerMode.lowLatency);

const _duracionVisible = Duration(milliseconds: 2400);

/// Popup de "venta registrada": check que rebota, confeti, el monto que
/// sube contando y el aviso de stock actualizado (animación de
/// `lib/animaciones/sale_checkout.dart`, adaptada a popup). Se cierra solo
/// después de [_duracionVisible] o al tocar afuera.
Future<void> mostrarVentaConfirmada(BuildContext context, {required double total, int unidades = 0}) async {
  await showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Venta confirmada',
    barrierColor: Colors.black.withValues(alpha: 0.35),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (context, animation, secondaryAnimation) =>
        _VentaConfirmadaCard(total: total, unidades: unidades),
    transitionBuilder: (context, animation, secondaryAnimation, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}

class _VentaConfirmadaCard extends StatefulWidget {
  const _VentaConfirmadaCard({required this.total, required this.unidades});

  final double total;
  final int unidades;

  @override
  State<_VentaConfirmadaCard> createState() => _VentaConfirmadaCardState();
}

class _VentaConfirmadaCardState extends State<_VentaConfirmadaCard> with SingleTickerProviderStateMixin {
  late final _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1700));
  Timer? _autoClose;
  Timer? _sonido;

  @override
  void initState() {
    super.initState();
    _ctrl.forward();
    // Sonido y vibración junto con el check, no al abrir.
    _sonido = Timer(const Duration(milliseconds: 280), () {
      HapticFeedback.mediumImpact();
      _sonidoVenta.stop().then((_) => _sonidoVenta.play(AssetSource('sounds/venta_marimba.wav'))).catchError((_) {
        // Sin audio (silenciado, sin salida) no debe romper la venta.
      });
    });
    _autoClose = Timer(_duracionVisible, () {
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  @override
  void dispose() {
    _autoClose?.cancel();
    _sonido?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reducir = MediaQuery.of(context).disableAnimations;
    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 300,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 26),
          decoration: BoxDecoration(
            color: AbakoColors.cream,
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 28, offset: const Offset(0, 12)),
            ],
          ),
          child: AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) {
              final t = reducir ? 1.0 : _ctrl.value;
              final pop = seg(t, 0, .3, Curves.elasticOut);
              final ring = seg(t, .15, .6);
              final check = seg(t, .17, .4);
              final burst = seg(t, .17, .7, Curves.easeOutCubic);
              final monto = seg(t, .33, .85, Curves.easeOutCubic);

              Widget subir(Widget child, double a, double b) {
                final p = seg(t, a, b);
                return Opacity(opacity: p, child: Transform.translate(offset: Offset(0, 12 * (1 - p)), child: child));
              }

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 260,
                    height: 180,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (!reducir) CustomPaint(size: const Size(260, 180), painter: _ConfetiPainter(burst)),
                        Opacity(
                          opacity: (1 - ring) * .9,
                          child: Transform.scale(
                            scale: 1 + ring * 1.1,
                            child: Container(
                              width: 88,
                              height: 88,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: AnimColors.mint, width: 2),
                              ),
                            ),
                          ),
                        ),
                        Transform.scale(
                          scale: pop,
                          child: Container(
                            width: 88,
                            height: 88,
                            decoration: const BoxDecoration(color: AnimColors.greenMid, shape: BoxShape.circle),
                            child: CustomPaint(painter: CheckPainter(check)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  subir(
                    Text('Venta registrada', style: GoogleFonts.plusJakartaSans(color: AbakoColors.textMuted, fontSize: 14)),
                    .3,
                    .5,
                  ),
                  const SizedBox(height: 2),
                  subir(
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(fmtPesos(widget.total * monto),
                          style: GoogleFonts.bricolageGrotesque(
                              color: AbakoColors.textDark, fontSize: 34, fontWeight: FontWeight.w700)),
                    ),
                    .32,
                    .52,
                  ),
                  if (widget.unidades > 0) ...[
                    const SizedBox(height: 16),
                    subir(
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration:
                            BoxDecoration(color: AbakoColors.statusOkBg, borderRadius: BorderRadius.circular(10)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.inventory_2_outlined, size: 16, color: AbakoColors.statusOkText),
                          const SizedBox(width: 6),
                          Text(
                            'Stock actualizado · ${widget.unidades} ${widget.unidades == 1 ? 'unidad' : 'unidades'}',
                            style: GoogleFonts.plusJakartaSans(
                                color: AbakoColors.statusOkText, fontSize: 13, fontWeight: FontWeight.w700),
                          ),
                        ]),
                      ),
                      .55,
                      .75,
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

const _coloresConfeti = [AnimColors.mint, AnimColors.coral, AnimColors.sky, AnimColors.lilac];

class _ConfetiPainter extends CustomPainter {
  _ConfetiPainter(this.t);
  final double t;

  static final _piezas = List.generate(18, (i) {
    final r = math.Random(i * 7 + 3);
    return (
      angulo: r.nextDouble() * math.pi * 2,
      dist: 64 + r.nextDouble() * 46,
      giro: r.nextDouble() * math.pi * 2,
      color: _coloresConfeti[i % _coloresConfeti.length],
    );
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0 || t >= 1) return;
    final c = size.center(Offset.zero);
    for (final p in _piezas) {
      final pos = c + Offset(math.cos(p.angulo), math.sin(p.angulo)) * p.dist * t;
      final lado = 7 * (1 - t * .6);
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(p.giro * t);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: lado, height: lado),
            const Radius.circular(2)),
        Paint()..color = p.color.withValues(alpha: 1 - t),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfetiPainter old) => old.t != t;
}
