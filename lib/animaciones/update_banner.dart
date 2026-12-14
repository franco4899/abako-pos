// update_banner.dart
// Banner animado de "versión nueva" que baja desde arriba.
//
// Envolvé la pantalla principal (dentro del Navigator, no en MaterialApp.builder):
//
//   UpdateBannerHost(
//     updater: AppUpdater(Uri.parse('https://tu-servidor/abako/version.json')),
//     child: const HomeShell(),
//   )
//
// Consulta al abrir y cada vez que la app vuelve a primer plano.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter/services.dart';

import 'abako_theme.dart';
import 'update_service.dart';

class UpdateBannerHost extends StatefulWidget {
  const UpdateBannerHost({super.key, required this.updater, required this.child});
  final AppUpdater updater;
  final Widget child;

  @override
  State<UpdateBannerHost> createState() => _UpdateBannerHostState();
}

class _UpdateBannerHostState extends State<UpdateBannerHost> with WidgetsBindingObserver {
  UpdateInfo? _info;
  String? _dismissedVersion; // "Más tarde": no se vuelve a mostrar hasta otra versión

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    if (_info != null) return;
    final info = await widget.updater.check();
    if (!mounted || info == null || info.version == _dismissedVersion) return;
    setState(() => _info = info);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_info != null)
          Positioned(
            left: 10,
            right: 10,
            top: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: AbakoUpdateBanner(
                  key: ValueKey(_info!.version),
                  info: _info!,
                  updater: widget.updater,
                  onDismissed: () => setState(() {
                    _dismissedVersion = _info?.version;
                    _info = null;
                  }),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

enum _Up { idle, downloading, ready, error }

class AbakoUpdateBanner extends StatefulWidget {
  const AbakoUpdateBanner({super.key, required this.info, required this.updater, required this.onDismissed});

  final UpdateInfo info;
  final AppUpdater updater;
  final VoidCallback onDismissed;

  @override
  State<AbakoUpdateBanner> createState() => _AbakoUpdateBannerState();
}

class _AbakoUpdateBannerState extends State<AbakoUpdateBanner> with TickerProviderStateMixin {
  late final _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
  late final _wiggle = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  late final _bob = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();
  late final _shine = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  late final _notesAnim = AnimationController(vsync: this, duration: const Duration(milliseconds: 450));
  late final _done = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));

  _Up _state = _Up.idle;
  bool _notesOpen = false;
  double _progress = 0;
  int _received = 0;
  bool _waiting = false; // Android pausó la descarga esperando conexión
  File? _file;
  CancelToken? _cancel;
  String _errorText = '';

  @override
  void initState() {
    super.initState();
    _enter.forward().then((_) {
      if (mounted) _wiggle.forward();
    });
    // Si quedó una descarga andando en segundo plano (o ya terminó), se
    // retoma sola en vez de mostrar "Actualizar" de nuevo.
    widget.updater.hasDownloadInProgress(widget.info).then((enCurso) {
      if (enCurso && mounted && _state == _Up.idle) _download(silent: true);
    });
  }

  @override
  void dispose() {
    // Solo deja de mirar: en Android la descarga sigue en segundo plano.
    _cancel?.cancel(keepDownload: true);
    for (final c in [_enter, _wiggle, _bob, _shine, _notesAnim, _done, _shake]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _dismiss() async {
    // Esconder el banner no corta la descarga (sigue en las notificaciones);
    // para eso está "Cancelar".
    _cancel?.cancel(keepDownload: true);
    await _enter.animateBack(0, duration: const Duration(milliseconds: 300), curve: Curves.easeIn);
    widget.onDismissed();
  }

  void _toggleNotes() {
    setState(() => _notesOpen = !_notesOpen);
    _notesOpen ? _notesAnim.forward(from: 0) : _notesAnim.reverse();
  }

  Future<void> _download({bool silent = false}) async {
    if (!silent) HapticFeedback.selectionClick();
    final cancel = _cancel = CancelToken();
    setState(() {
      _state = _Up.downloading;
      _progress = 0;
      _received = 0;
      _waiting = false;
      _notesOpen = false;
    });
    _notesAnim.value = 0;
    _bob.duration = const Duration(milliseconds: 500);
    _bob.repeat();
    _shine.repeat();
    try {
      final file = await widget.updater.download(
        widget.info,
        cancel: cancel,
        onWaiting: (w) {
          if (mounted) setState(() => _waiting = w);
        },
        onProgress: (r, total) {
          if (!mounted) return;
          setState(() {
            _received = r;
            _progress = total > 0 ? (r / total).clamp(0.0, 1.0) : 0;
          });
        },
      );
      if (!mounted) return;
      _file = file;
      _shine.stop();
      HapticFeedback.mediumImpact();
      setState(() => _state = _Up.ready);
      _done.forward(from: 0);
    } on UpdateCancelled {
      if (!mounted) return;
      _resetIdle();
    } catch (_) {
      if (!mounted) return;
      _shine.stop();
      HapticFeedback.heavyImpact();
      setState(() {
        _state = _Up.error;
        _errorText = 'Sin conexión con el servidor';
      });
      _shake.forward(from: 0);
    }
  }

  void _resetIdle() {
    _shine.stop();
    _bob.duration = const Duration(milliseconds: 1200);
    _bob.repeat();
    setState(() => _state = _Up.idle);
  }

  Future<void> _install() async {
    final f = _file;
    if (f == null) return;
    try {
      await widget.updater.install(f);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _state = _Up.error;
        _errorText = 'No se pudo abrir el instalador';
      });
      _shake.forward(from: 0);
    }
  }

  void _primary() {
    switch (_state) {
      case _Up.idle:
      case _Up.error:
        _download();
      case _Up.downloading:
        _cancel?.cancel();
      case _Up.ready:
        _install();
    }
  }

  String get _title => switch (_state) {
        _Up.idle => 'Hay una versión nueva',
        _Up.downloading => 'Descargando actualización…',
        _Up.ready => 'Lista para instalar',
        _Up.error => 'No se pudo descargar',
      };

  String get _subtitle => switch (_state) {
        _Up.idle => 'Versión ${widget.info.version}${widget.info.sizeLabel.isEmpty ? '' : ' · ${widget.info.sizeLabel}'}',
        _Up.downloading => _waiting
            ? 'Esperando conexión · sigue sola cuando vuelva'
            : Platform.isAndroid
                ? 'Sigue aunque cierres la app'
                : 'Desde tu servidor',
        _Up.ready => Platform.isAndroid ? 'Tocá instalar para terminar' : 'La app se cierra para instalar',
        _Up.error => _errorText,
      };

  String get _primaryLabel => switch (_state) {
        _Up.idle => 'Actualizar',
        _Up.downloading => 'Cancelar',
        _Up.ready => 'Instalar ahora',
        _Up.error => 'Reintentar',
      };

  @override
  Widget build(BuildContext context) {
    final slide = Tween(begin: const Offset(0, -1.5), end: Offset.zero)
        .animate(CurvedAnimation(parent: _enter, curve: Curves.easeOutBack, reverseCurve: Curves.easeIn));
    return SlideTransition(
      position: slide,
      child: AnimatedBuilder(
        animation: _shake,
        builder: (context, child) {
          final t = _shake.value;
          return Transform.translate(offset: Offset(math.sin(t * math.pi * 6) * 8 * (1 - t), 0), child: child);
        },
        child: Material(
          color: AnimColors.green,
          borderRadius: BorderRadius.circular(20),
          elevation: 6,
          shadowColor: Colors.black26,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(),
                  if (_notesOpen && widget.info.notes.isNotEmpty) _notes(),
                  if (_state == _Up.downloading || (_state == _Up.error && _progress > 0)) _progressBar(),
                  const SizedBox(height: 12),
                  _actions(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Row(
      children: [
        AnimatedBuilder(
          animation: Listenable.merge([_wiggle, _bob, _done]),
          builder: (context, _) {
            final w = _wiggle.value;
            // -12° → 10° → -6° → 0
            final deg = w == 0 || w == 1 ? 0.0 : math.sin(w * math.pi * 3) * 12 * (1 - w);
            return Transform.rotate(
              angle: deg * math.pi / 180,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: AnimColors.cream, borderRadius: BorderRadius.circular(14)),
                child: CustomPaint(painter: _UpdateIconPainter(bob: _bob.value, done: _done.value)),
              ),
            );
          },
        ),
        const SizedBox(width: 12),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(begin: const Offset(0, .2), end: Offset.zero).animate(a),
                child: child,
              ),
            ),
            child: Column(
              key: ValueKey(_state),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_title,
                    style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                        color: AnimColors.cream)),
                const SizedBox(height: 1),
                Text(_subtitle,
                    style: GoogleFonts.plusJakartaSans(fontSize: 12.5, color: AnimColors.sage)),
              ],
            ),
          ),
        ),
        if (!widget.info.mandatory)
          IconButton(
            onPressed: _dismiss,
            style: IconButton.styleFrom(
              backgroundColor: AnimColors.cream.withValues(alpha: .12),
              foregroundColor: AnimColors.cream,
              minimumSize: const Size(36, 36),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.close_rounded, size: 18, semanticLabel: 'Más tarde'),
          ),
      ],
    );
  }

  Widget _notes() {
    const dots = [AnimColors.mint, AnimColors.sky, AnimColors.lilac, AnimColors.coral];
    final notes = widget.info.notes;
    return Padding(
      padding: const EdgeInsets.only(top: 12, left: 2),
      child: AnimatedBuilder(
        animation: _notesAnim,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < notes.length; i++)
              Builder(builder: (_) {
                final a = math.min(.1 * i, .5);
                final p = seg(_notesAnim.value, a, a + .5);
                return Opacity(
                  opacity: p,
                  child: Transform.translate(
                    offset: Offset(0, 6 * (1 - p)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 5, right: 8),
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(color: dots[i % dots.length], shape: BoxShape.circle),
                          ),
                        ),
                        Expanded(
                          child: Text(notes[i],
                              style: GoogleFonts.plusJakartaSans(fontSize: 13, color: AnimColors.sageLight)),
                        ),
                      ]),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _progressBar() {
    final total = widget.info.sizeBytes;
    final mb = (_received / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',');
    final barColor = _state == _Up.error ? AnimColors.redSoft : AnimColors.mint;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: SizedBox(
              height: 8,
              width: double.infinity,
              child: Stack(
                children: [
                  Positioned.fill(child: ColoredBox(color: AnimColors.cream.withValues(alpha: .15))),
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: _progress),
                    duration: const Duration(milliseconds: 200),
                    builder: (context, v, _) => FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: v,
                      heightFactor: 1,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: AnimatedBuilder(
                          animation: _shine,
                          builder: (context, _) => CustomPaint(
                            painter: _ShinePainter(_shine.value, barColor, _shine.isAnimating),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: Text(total > 0 ? '$mb de ${widget.info.sizeLabel}' : '$mb MB',
                  style: GoogleFonts.plusJakartaSans(fontSize: 12, color: AnimColors.sage)),
            ),
            Text('${(_progress * 100).round()}%',
                style: GoogleFonts.plusJakartaSans(fontSize: 12, color: AnimColors.sage)),
          ]),
        ],
      ),
    );
  }

  Widget _actions() {
    final ghost = _state == _Up.downloading;
    return Row(
      children: [
        Expanded(
          child: FilledButton(
            onPressed: _primary,
            style: FilledButton.styleFrom(
              backgroundColor: ghost ? AnimColors.cream.withValues(alpha: .12) : AnimColors.mint,
              foregroundColor: ghost ? AnimColors.cream : const Color(0xFF04342C),
              minimumSize: const Size.fromHeight(44),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              textStyle: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700, fontSize: 14),
            ),
            child: Text(_primaryLabel),
          ),
        ),
        if (_state == _Up.idle && widget.info.notes.isNotEmpty) ...[
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _toggleNotes,
            style: FilledButton.styleFrom(
              backgroundColor: AnimColors.cream.withValues(alpha: .12),
              foregroundColor: AnimColors.cream,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              textStyle: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700, fontSize: 14),
            ),
            child: Text(_notesOpen ? 'Ocultar' : 'Novedades'),
          ),
        ],
      ],
    );
  }
}

class _ShinePainter extends CustomPainter {
  _ShinePainter(this.t, this.color, this.active);
  final double t;
  final Color color;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = color);
    if (!active) return;
    final w = size.width * .3;
    final x = lerp(-1.2 * w, size.width + w, t);
    canvas.drawRect(Rect.fromLTWH(x, 0, w, size.height), Paint()..color = Colors.white.withValues(alpha: .35));
  }

  @override
  bool shouldRepaint(_ShinePainter old) => old.t != t || old.color != color || old.active != active;
}

/// Caja con flecha que baja; al terminar se convierte en un check verde.
class _UpdateIconPainter extends CustomPainter {
  _UpdateIconPainter({required this.bob, required this.done});
  final double bob;
  final double done;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 44;
    canvas.save();
    canvas.scale(s);
    final boxFade = 1 - seg(done, 0, .3);
    if (boxFade > 0) {
      canvas.save();
      canvas.translate(22, 22);
      canvas.scale(lerp(.6, 1, boxFade));
      canvas.translate(-15, -15); // el dibujo ocupa 30x30
      final ink = Paint()
        ..color = AnimColors.ink.withValues(alpha: boxFade)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      final box = RRect.fromLTRBR(4.7, 13.1, 25.3, 25.3, const Radius.circular(2.2));
      canvas.drawRRect(box, Paint()..color = AnimColors.coral.withValues(alpha: boxFade));
      canvas.drawRect(const Rect.fromLTWH(13.1, 13.7, 3.8, 5.6), Paint()..color = AnimColors.coralPale.withValues(alpha: boxFade));
      canvas.drawRRect(box, ink);
      final dy = math.sin(bob * 2 * math.pi) * 1.5 + 1.5;
      final arrow = Paint()
        ..color = AnimColors.greenMid.withValues(alpha: boxFade)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawLine(Offset(15, 2.8 + dy), Offset(15, 12.2 + dy), arrow);
      canvas.drawPath(
        Path()
          ..moveTo(10.8, 8.4 + dy)
          ..lineTo(15, 12.6 + dy)
          ..lineTo(19.2, 8.4 + dy),
        arrow,
      );
      canvas.restore();
    }
    if (done > 0) {
      final pop = seg(done, .2, .65, Curves.easeOutBack);
      canvas.save();
      canvas.translate(22, 22);
      canvas.scale(pop);
      canvas.drawCircle(Offset.zero, 13, Paint()..color = AnimColors.greenMid);
      canvas.translate(-13, -13);
      CheckPainter(seg(done, .45, .95), strokeWidth: 5).paint(canvas, const Size(26, 26));
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_UpdateIconPainter old) => old.bob != bob || old.done != done;
}
