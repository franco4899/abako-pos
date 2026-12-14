// sale_checkout.dart
// Animación de "venta registrada" con los colores de Abako (fondo crema).
//
// SaleCheckout(
//   total: 12450,
//   units: 5,
//   cart: MiResumenDeVenta(),
//   onCharge: () => ventasRepo.registrarVenta(venta), // si lanza error, se muestra el estado de error
//   onNewSale: () => carrito.vaciar(),
// )

import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter/services.dart';
import '../utils/formato.dart';

import 'abako_theme.dart';

const _particleColors = [AnimColors.mint, AnimColors.coral, AnimColors.sky, AnimColors.lilac];

enum _Phase { idle, loading, success, error }

class SaleCheckout extends StatefulWidget {
  const SaleCheckout({
    super.key,
    required this.total,
    required this.units,
    required this.cart,
    required this.onCharge,
    required this.onNewSale,
    this.soundAsset = 'sounds/venta_marimba.wav',
  });

  final double total;
  final int units;
  final Widget cart;
  final Future<void> Function() onCharge;
  final VoidCallback onNewSale;

  /// Ruta dentro de assets/ (sin el prefijo "assets/").
  final String soundAsset;

  @override
  State<SaleCheckout> createState() => _SaleCheckoutState();
}

class _SaleCheckoutState extends State<SaleCheckout> with SingleTickerProviderStateMixin {
  late final _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1700));
  final _player = AudioPlayer();

  _Phase _phase = _Phase.idle;

  @override
  void initState() {
    super.initState();
    _player.setPlayerMode(PlayerMode.lowLatency);
    _player.setReleaseMode(ReleaseMode.stop);
    _player.setSource(AssetSource(widget.soundAsset)); // precarga
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _charge() async {
    if (_phase != _Phase.idle) return;
    HapticFeedback.selectionClick();
    setState(() => _phase = _Phase.loading);
    try {
      await widget.onCharge(); // la animación espera la confirmación real
      if (!mounted) return;
      setState(() => _phase = _Phase.success);
      _ctrl.forward(from: 0);
      // sonido y vibración junto con el check
      Future.delayed(const Duration(milliseconds: 280), () async {
        if (!mounted) return;
        HapticFeedback.mediumImpact();
        await _player.stop();
        await _player.resume();
      });
    } catch (_) {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() => _phase = _Phase.error);
      _ctrl.forward(from: 0);
      await Future.delayed(const Duration(milliseconds: 1800));
      if (mounted) setState(() => _phase = _Phase.idle);
    }
  }

  void _newSale() {
    _ctrl.reset();
    setState(() => _phase = _Phase.idle);
    widget.onNewSale();
  }

  @override
  Widget build(BuildContext context) {
    final result = _phase == _Phase.success || _phase == _Phase.error;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(a), child: child),
      ),
      child: result ? (_phase == _Phase.success ? _success(context) : _failure()) : _checkout(),
    );
  }

  Widget _checkout() {
    final loading = _phase == _Phase.loading;
    return Column(
      key: const ValueKey('checkout'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.cart,
        const SizedBox(height: 24),
        LayoutBuilder(
          builder: (context, box) => Center(
            child: Semantics(
              button: true,
              label: 'Cobrar',
              child: GestureDetector(
                onTap: _charge,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 350),
                  curve: const Cubic(.6, 0, .3, 1),
                  height: 52,
                  width: loading ? 52 : box.maxWidth,
                  decoration: BoxDecoration(
                    color: AnimColors.greenMid,
                    borderRadius: BorderRadius.circular(loading ? 26 : 14),
                  ),
                  alignment: Alignment.center,
                  child: loading
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white),
                        )
                      : Text('Cobrar',
                          maxLines: 1,
                          style: GoogleFonts.plusJakartaSans(color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _success(BuildContext context) {
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    return AnimatedBuilder(
      key: const ValueKey('success'),
      animation: _ctrl,
      builder: (context, _) {
        final t = _ctrl.value;
        final pop = seg(t, 0, .3, Curves.elasticOut);
        final ring = seg(t, .15, .6);
        final check = seg(t, .17, .4);
        final burst = seg(t, .17, .7, Curves.easeOutCubic);
        final amount = seg(t, .33, .85, Curves.easeOutCubic);

        Widget rise(Widget child, double a, double b) {
          final p = seg(t, a, b);
          return Opacity(opacity: p, child: Transform.translate(offset: Offset(0, 12 * (1 - p)), child: child));
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 260,
              height: 200,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (!reduceMotion) CustomPaint(size: const Size(260, 200), painter: _BurstPainter(burst)),
                  Opacity(
                    opacity: (1 - ring) * .9,
                    child: Transform.scale(
                      scale: 1 + ring * 1.1,
                      child: Container(
                        width: 96,
                        height: 96,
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
                      width: 96,
                      height: 96,
                      decoration: const BoxDecoration(color: AnimColors.greenMid, shape: BoxShape.circle),
                      child: CustomPaint(painter: CheckPainter(check)),
                    ),
                  ),
                ],
              ),
            ),
            rise(
              Text('Venta registrada',
                  style: GoogleFonts.plusJakartaSans(color: AnimColors.muted, fontSize: 14)),
              .3,
              .5,
            ),
            const SizedBox(height: 2),
            rise(
              Text(fmtPesos(widget.total * amount),
                  style: GoogleFonts.bricolageGrotesque(color: AnimColors.ink,
                    fontSize: 34,
                    fontWeight: FontWeight.w700,
                  )),
              .32,
              .52,
            ),
            const SizedBox(height: 18),
            rise(
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(color: AnimColors.greenSoft, borderRadius: BorderRadius.circular(10)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.inventory_2_outlined, size: 16, color: AnimColors.greenText),
                  const SizedBox(width: 6),
                  Text('Stock actualizado · ${widget.units} unidades',
                      style: GoogleFonts.plusJakartaSans(color: AnimColors.greenText,
                          fontSize: 13,
                          fontWeight: FontWeight.w700)),
                ]),
              ),
              .55,
              .75,
            ),
            const SizedBox(height: 22),
            rise(
              OutlinedButton(
                onPressed: _newSale,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AnimColors.ink,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: AnimColors.lineStrong, width: 1.5),
                  minimumSize: const Size(160, 46),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Text('Nueva venta',
                    style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700)),
              ),
              .75,
              1,
            ),
          ],
        );
      },
    );
  }

  Widget _failure() {
    return AnimatedBuilder(
      key: const ValueKey('error'),
      animation: _ctrl,
      builder: (context, _) {
        final t = _ctrl.value;
        final pop = Curves.elasticOut.transform((t / .3).clamp(0.0, 1.0));
        final shake = math.sin(t * math.pi * 10) * 6 * (1 - t);
        return Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 52),
          Transform.translate(
            offset: Offset(shake, 0),
            child: Transform.scale(
              scale: pop,
              child: Container(
                width: 96,
                height: 96,
                decoration: const BoxDecoration(color: AnimColors.red, shape: BoxShape.circle),
                child: const Icon(Icons.close_rounded, size: 48, color: Colors.white),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text('No se pudo registrar la venta. Probá de nuevo.',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(color: AnimColors.redText, fontSize: 14)),
        ]);
      },
    );
  }
}

class _BurstPainter extends CustomPainter {
  _BurstPainter(this.t);
  final double t;

  static final _parts = List.generate(18, (i) {
    final r = math.Random(i * 7 + 3);
    return (
      angle: r.nextDouble() * math.pi * 2,
      dist: 70 + r.nextDouble() * 50,
      spin: r.nextDouble() * math.pi * 2,
      color: _particleColors[i % _particleColors.length],
    );
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0 || t >= 1) return;
    final c = size.center(Offset.zero);
    for (final p in _parts) {
      final pos = c + Offset(math.cos(p.angle), math.sin(p.angle)) * p.dist * t;
      final side = 7 * (1 - t * .6);
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(p.spin * t);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: side, height: side),
            const Radius.circular(2)),
        Paint()..color = p.color.withValues(alpha: 1 - t),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.t != t;
}
