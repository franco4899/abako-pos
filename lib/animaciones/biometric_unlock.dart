// biometric_unlock.dart
// Desbloqueo con huella cuando ya hay una sesión abierta.
//
// BiometricUnlockScreen(
//   userName: 'marialourdes1578',
//   onUnlocked: () => navigator.pushReplacement(CircleRevealRoute(builder: (_) => const Inicio())),
//   onUsePassword: () => navigator.push(…login…),
// )
//
// Nota: en Android el sistema muestra su propio cuadro de huella encima;
// esta animación queda detrás y reacciona al resultado.

import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import 'abacus_mark.dart';
import 'abako_theme.dart';

enum _Bio { idle, scanning, success, error }

class BiometricUnlockScreen extends StatefulWidget {
  const BiometricUnlockScreen({
    super.key,
    required this.userName,
    required this.onUnlocked,
    required this.onUsePassword,
    this.autoStart = true,
  });

  final String userName;
  final VoidCallback onUnlocked;
  final VoidCallback onUsePassword;

  /// Pide la huella apenas se abre la pantalla.
  final bool autoStart;

  @override
  State<BiometricUnlockScreen> createState() => _BiometricUnlockScreenState();
}

class _BiometricUnlockScreenState extends State<BiometricUnlockScreen> with TickerProviderStateMixin {
  static const _idleMsg = 'Tocá el sensor para entrar';

  final _auth = LocalAuthentication();
  late final _halo = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat();
  late final _scan = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  late final _fill = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300));
  late final _ok = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000));
  late final _err = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300));

  _Bio _state = _Bio.idle;
  String _msg = _idleMsg;

  @override
  void initState() {
    super.initState();
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _authenticate());
    }
  }

  @override
  void dispose() {
    for (final c in [_halo, _scan, _fill, _ok, _err]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _authenticate() async {
    if (_state == _Bio.scanning || _state == _Bio.success) return;

    final supported = await _auth.isDeviceSupported() && await _auth.canCheckBiometrics;
    if (!mounted) return;
    if (!supported) {
      setState(() => _msg = 'Este equipo no tiene huella configurada.');
      return;
    }

    HapticFeedback.selectionClick();
    setState(() {
      _state = _Bio.scanning;
      _msg = 'Leyendo huella…';
    });
    _err.value = 0;
    _scan.repeat();
    _fill.forward(from: 0);

    var ok = false;
    try {
      ok = await _auth.authenticate(
        localizedReason: 'Usá tu huella para entrar a Stock y Ventas',
        // Windows Hello no acepta biometricOnly (tira error): ahí se deja también PIN.
        options: AuthenticationOptions(biometricOnly: !Platform.isWindows, stickyAuth: true),
      );
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;

    if (_fill.isAnimating) await _fill.forward(); // que termine la pasada
    _scan
      ..stop()
      ..value = 0;
    ok ? _success() : _error();
  }

  Future<void> _success() async {
    HapticFeedback.mediumImpact();
    setState(() {
      _state = _Bio.success;
      _msg = 'Listo, entrando…';
    });
    await _ok.forward(from: 0);
    if (mounted) widget.onUnlocked();
  }

  Future<void> _error() async {
    HapticFeedback.heavyImpact();
    setState(() {
      _state = _Bio.error;
      _msg = 'No reconocimos la huella. Probá de nuevo.';
    });
    await _err.forward(from: 0);
    if (!mounted) return;
    await _fill.animateBack(0, duration: const Duration(milliseconds: 400));
    if (!mounted) return;
    setState(() {
      _state = _Bio.idle;
      _msg = _idleMsg;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AnimColors.green,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
          child: Column(
            children: [
              const AbacusMark(size: 44),
              const SizedBox(height: 18),
              Text('Hola de nuevo',
                  style: GoogleFonts.plusJakartaSans(fontSize: 14, color: AnimColors.sage)),
              const SizedBox(height: 2),
              Text(widget.userName,
                  style: GoogleFonts.bricolageGrotesque(fontWeight: FontWeight.w700,
                    fontSize: 24,
                    color: AnimColors.cream,
                  )),
              Expanded(child: Center(child: _sensor())),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Text(
                  _msg,
                  key: ValueKey(_msg),
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(fontSize: 14,
                    color: _state == _Bio.error ? AnimColors.redPale : AnimColors.sageLight,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              TextButton(
                onPressed: widget.onUsePassword,
                style: TextButton.styleFrom(foregroundColor: AnimColors.mintPale),
                child: Text('Usar contraseña',
                    style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700, fontSize: 14)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sensor() {
    return Semantics(
      button: true,
      label: 'Desbloquear con huella',
      child: GestureDetector(
        onTap: _authenticate,
        child: SizedBox(
          width: 150,
          height: 150,
          child: AnimatedBuilder(
            animation: Listenable.merge([_halo, _scan, _fill, _ok, _err]),
            builder: (context, _) {
              final okT = _ok.value;
              final fade = seg(okT, 0, .25);
              final pop = seg(okT, 0, .5, Curves.easeOutBack);
              final check = seg(okT, .2, .55);

              final e = _err.value;
              final shakeT = seg(e, 0, .32, Curves.linear);
              final shake = math.sin(shakeT * math.pi * 6) * 9 * (1 - shakeT);
              final redMix = e < .2 ? e / .2 : (e < .7 ? 1.0 : 1 - (e - .7) / .3);

              return Stack(
                alignment: Alignment.center,
                children: [
                  if (_state == _Bio.idle)
                    Transform.scale(
                      scale: lerp(.85, 1.35, Curves.easeOut.transform(_halo.value)),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AnimColors.mint.withValues(alpha: .6 * (1 - _halo.value)),
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  Opacity(
                    opacity: 1 - fade,
                    child: Transform.translate(
                      offset: Offset(shake, 0),
                      child: Transform.scale(
                        scale: 1 - .3 * fade,
                        child: CustomPaint(
                          size: const Size.square(104),
                          painter: _FingerprintPainter(
                            fill: _fill.value,
                            scan: _scan.value,
                            scanning: _state == _Bio.scanning,
                            errorMix: e > 0 ? redMix : 0,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (okT > 0)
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
              );
            },
          ),
        ),
      ),
    );
  }
}

class _FingerprintPainter extends CustomPainter {
  _FingerprintPainter({required this.fill, required this.scan, required this.scanning, required this.errorMix});

  final double fill;
  final double scan;
  final bool scanning;
  final double errorMix;

  static final List<Path> _ridges = [
    Path()
      ..moveTo(20, 9)
      ..cubicTo(27, 5, 37, 5, 44, 9),
    Path()
      ..moveTo(14, 44)
      ..cubicTo(10, 30, 18, 12, 32, 12)
      ..cubicTo(46, 12, 54, 26, 50, 40),
    Path()
      ..moveTo(19, 48)
      ..cubicTo(15, 36, 20, 18, 32, 18)
      ..cubicTo(43, 18, 49, 30, 46, 44),
    Path()
      ..moveTo(24, 52)
      ..cubicTo(20, 40, 22, 24, 32, 24)
      ..cubicTo(41, 24, 43, 34, 41, 46),
    Path()
      ..moveTo(29, 55)
      ..cubicTo(27, 46, 27, 30, 32, 30)
      ..cubicTo(37, 30, 37, 40, 35, 52),
    Path()
      ..moveTo(32, 36)
      ..cubicTo(33, 42, 33, 48, 31, 56),
  ];
  static final _metrics = [for (final p in _ridges) p.computeMetrics().first];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    final base = Paint()
      ..color = AnimColors.cream.withValues(alpha: .3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final lit = Paint()
      ..color = Color.lerp(AnimColors.mint, AnimColors.redSoft, errorMix)!
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    final n = _ridges.length;
    for (var i = 0; i < n; i++) {
      canvas.drawPath(_ridges[i], base);
      // se pintan de abajo hacia arriba (la última cresta primero)
      final start = 120.0 + (n - 1 - i) * 110;
      final p = seg(fill, start / 1300, (start + 600) / 1300);
      if (p > 0) {
        final m = _metrics[i];
        canvas.drawPath(m.extractPath(0, m.length * p), lit);
      }
    }

    if (scanning) {
      // línea de luz: sube y baja
      final double y;
      if (scan < .5) {
        y = lerp(60, 0, Curves.easeInOut.transform(scan / .5));
      } else {
        y = lerp(0, 58, Curves.easeInOut.transform((scan - .5) / .5));
      }
      final op = scan < .1 ? scan / .1 : (scan > .9 ? (1 - scan) / .1 : 1.0);
      canvas.save();
      canvas.clipRRect(RRect.fromLTRBR(6, 2, 58, 60, const Radius.circular(26)));
      canvas.drawRRect(
        RRect.fromLTRBR(4, y, 60, y + 3, const Radius.circular(1.5)),
        Paint()..color = AnimColors.mintPale.withValues(alpha: .9 * op),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_FingerprintPainter old) =>
      old.fill != fill || old.scan != scan || old.scanning != scanning || old.errorMix != errorMix;
}
