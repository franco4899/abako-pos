// sync_status.dart
// Avisos de sincronización con PowerSync (Supabase).
//
// 1. InitialSyncScreen: después de iniciar sesión, mientras PowerSync baja los
//    datos por primera vez (hasSynced todavía no es true).
//
//      InitialSyncScreen(
//        db: db,
//        onDone: () => navigator.pushReplacement(CircleRevealRoute(builder: (_) => const HomeShell())),
//      )
//
// 2. SyncStatusWatcher + SyncStatusChip: la etiqueta de estado en Inicio.
//
//      SyncStatusWatcher(
//        db: db,
//        builder: (context, info) => Row(children: [
//          Expanded(child: Text(info.detail)),
//          SyncStatusChip(info: info),
//        ]),
//      )
//
// 3. SyncToastHost: avisa abajo cuando se pierde y cuando vuelve la conexión.
//
//      SyncToastHost(db: db, child: Scaffold(...))
//
// Requiere powersync 2.3.0 o más nuevo (SyncStatus.downloadProgress).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter/services.dart';
import 'package:powersync/powersync.dart' hide Column;

import 'abacus_mark.dart';
import 'abako_theme.dart';

// ---------------------------------------------------------------------------
// Estado resumido

enum AbakoSyncState { synced, syncing, pending, offline }

class AbakoSyncInfo {
  const AbakoSyncInfo({required this.state, required this.pending, this.lastSyncedAt});

  final AbakoSyncState state;

  /// Cambios locales que todavía no subieron a Supabase (cola de PowerSync).
  final int pending;
  final DateTime? lastSyncedAt;

  static bool isOffline(SyncStatus s) => !s.connected && !s.connecting;

  static AbakoSyncState stateOf(SyncStatus s, int pending) {
    if (isOffline(s)) return AbakoSyncState.offline;
    if (s.downloading || s.connecting) return AbakoSyncState.syncing;
    if (pending > 0 || s.uploading) return AbakoSyncState.pending;
    return AbakoSyncState.synced;
  }

  String get label => switch (state) {
        AbakoSyncState.synced => 'Al día',
        AbakoSyncState.syncing => 'Sincronizando',
        AbakoSyncState.pending => pending > 0 ? '$pending por subir' : 'Subiendo',
        AbakoSyncState.offline => 'Sin conexión',
      };

  String get detail => switch (state) {
        AbakoSyncState.synced => 'Última sincronización: ${_ago(lastSyncedAt)}',
        AbakoSyncState.syncing => 'Trayendo cambios de otros equipos…',
        AbakoSyncState.pending => pending == 1
            ? '1 cambio se sube cuando haya señal'
            : '$pending cambios se suben cuando haya señal',
        AbakoSyncState.offline => pending > 0
            ? 'Sin señal · $pending cambios guardados en el equipo'
            : 'Podés seguir vendiendo, se guarda en el equipo',
      };

  static String _ago(DateTime? t) {
    if (t == null) return 'todavía no';
    final d = DateTime.now().difference(t);
    if (d.inSeconds < 45) return 'recién';
    if (d.inMinutes < 60) return 'hace ${d.inMinutes < 1 ? 1 : d.inMinutes} min';
    if (d.inHours < 24) return 'hace ${d.inHours} h';
    return 'hace ${d.inDays} d';
  }
}

Future<int> _pendingCount(PowerSyncDatabase db) async {
  try {
    final row = await db.get('SELECT count(*) AS n FROM ps_crud');
    return (row['n'] as num).toInt();
  } catch (_) {
    return 0;
  }
}

/// Escucha PowerSync y reconstruye con el estado resumido.
class SyncStatusWatcher extends StatefulWidget {
  const SyncStatusWatcher({super.key, required this.db, required this.builder});
  final PowerSyncDatabase db;
  final Widget Function(BuildContext context, AbakoSyncInfo info) builder;

  @override
  State<SyncStatusWatcher> createState() => _SyncStatusWatcherState();
}

class _SyncStatusWatcherState extends State<SyncStatusWatcher> {
  late SyncStatus _status = widget.db.currentStatus;
  int _pending = 0;
  AbakoSyncState _shown = AbakoSyncState.synced;
  StreamSubscription<SyncStatus>? _sub;
  Timer? _poll;
  Timer? _syncDelay;

  @override
  void initState() {
    super.initState();
    _shown = AbakoSyncInfo.stateOf(_status, 0);
    _sub = widget.db.statusStream.listen((s) {
      _status = s;
      _refresh();
    });
    // la cola local y el "hace X min" se actualizan cada 5 s
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
    _refresh();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _poll?.cancel();
    _syncDelay?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    _pending = await _pendingCount(widget.db);
    if (!mounted) return;
    final next = AbakoSyncInfo.stateOf(_status, _pending);
    // PowerSync baja cambios chicos muy seguido: "Sincronizando" solo se
    // muestra si dura más de medio segundo, así la etiqueta no parpadea.
    if (next == AbakoSyncState.syncing && _shown != AbakoSyncState.syncing) {
      _syncDelay ??= Timer(const Duration(milliseconds: 500), () {
        _syncDelay = null;
        if (mounted && AbakoSyncInfo.stateOf(_status, _pending) == AbakoSyncState.syncing) {
          setState(() => _shown = AbakoSyncState.syncing);
        }
      });
      setState(() {}); // refresca pendientes y hora
      return;
    }
    _syncDelay?.cancel();
    _syncDelay = null;
    setState(() => _shown = next);
  }

  @override
  Widget build(BuildContext context) => widget.builder(
        context,
        AbakoSyncInfo(state: _shown, pending: _pending, lastSyncedAt: _status.lastSyncedAt),
      );
}

// ---------------------------------------------------------------------------
// Etiqueta de estado

class SyncStatusChip extends StatefulWidget {
  const SyncStatusChip({super.key, required this.info});
  final AbakoSyncInfo info;

  @override
  State<SyncStatusChip> createState() => _SyncStatusChipState();
}

class _SyncStatusChipState extends State<SyncStatusChip> with TickerProviderStateMixin {
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000));
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  late final _pop = AnimationController(vsync: this, duration: const Duration(milliseconds: 380), value: 1);

  @override
  void initState() {
    super.initState();
    _loops();
  }

  @override
  void didUpdateWidget(SyncStatusChip old) {
    super.didUpdateWidget(old);
    if (old.info.state != widget.info.state) {
      _pop.forward(from: 0);
      _loops();
    }
  }

  void _loops() {
    final s = widget.info.state;
    if (s == AbakoSyncState.syncing) {
      _spin.repeat();
    } else {
      _spin
        ..stop()
        ..value = 0;
    }
    if (s == AbakoSyncState.pending) {
      _pulse.repeat(reverse: true);
    } else {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    _pulse.dispose();
    _pop.dispose();
    super.dispose();
  }

  static const _styles = {
    AbakoSyncState.synced: (bg: AnimColors.greenSoft, fg: AnimColors.greenText, icon: Icons.cloud_done_outlined),
    AbakoSyncState.syncing: (bg: Color(0xFFE3EFF5), fg: Color(0xFF2F6F8C), icon: Icons.sync_rounded),
    AbakoSyncState.pending: (bg: Color(0xFFEEEDFE), fg: Color(0xFF3C3489), icon: Icons.cloud_upload_outlined),
    AbakoSyncState.offline: (bg: Color(0xFFFBECEA), fg: AnimColors.redText, icon: Icons.cloud_off_outlined),
  };

  @override
  Widget build(BuildContext context) {
    final st = _styles[widget.info.state]!;
    return Semantics(
      liveRegion: true,
      label: 'Sincronización: ${widget.info.label}',
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _pop,
        builder: (context, child) {
          final t = _pop.value;
          final s = t < .6 ? lerp(.85, 1.08, Curves.easeOut.transform(t / .6)) : lerp(1.08, 1, (t - .6) / .4);
          return Transform.scale(scale: t >= 1 ? 1 : s, child: child);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: st.bg, borderRadius: BorderRadius.circular(999)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            FadeTransition(
              opacity: Tween(begin: 1.0, end: .35).animate(_pulse),
              child: RotationTransition(turns: _spin, child: Icon(st.icon, size: 16, color: st.fg)),
            ),
            const SizedBox(width: 7),
            Text(widget.info.label,
                style: GoogleFonts.plusJakartaSans(fontSize: 12.5, fontWeight: FontWeight.w700, color: st.fg)),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Aviso abajo al perder / recuperar la conexión

class SyncToastHost extends StatefulWidget {
  const SyncToastHost({super.key, required this.db, required this.child});
  final PowerSyncDatabase db;
  final Widget child;

  @override
  State<SyncToastHost> createState() => _SyncToastHostState();
}

class _SyncToastHostState extends State<SyncToastHost> with SingleTickerProviderStateMixin {
  late final _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 3200));
  StreamSubscription<SyncStatus>? _sub;
  Timer? _offlineTimer;
  bool _everConnected = false;
  bool _announcedOffline = false;
  bool _offlineToast = true;

  @override
  void initState() {
    super.initState();
    _sub = widget.db.statusStream.listen(_onStatus);
  }

  void _onStatus(SyncStatus s) {
    if (s.connected) {
      _offlineTimer?.cancel();
      _offlineTimer = null;
      if (_announcedOffline) {
        _announcedOffline = false;
        _show(offline: false);
      }
      _everConnected = true;
    } else if (AbakoSyncInfo.isOffline(s) && _everConnected && !_announcedOffline) {
      // esperamos 2 s para no avisar por un corte de un instante
      _offlineTimer ??= Timer(const Duration(seconds: 2), () {
        _offlineTimer = null;
        if (!mounted || !AbakoSyncInfo.isOffline(widget.db.currentStatus)) return;
        _announcedOffline = true;
        _show(offline: true);
      });
    }
  }

  void _show({required bool offline}) {
    HapticFeedback.lightImpact();
    setState(() => _offlineToast = offline);
    _anim.forward(from: 0);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _offlineTimer?.cancel();
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _offlineToast
        ? 'Sin internet. Las ventas se guardan y se suben solas después.'
        : 'Volvió la conexión. Todo sincronizado.';
    return Stack(
      children: [
        widget.child,
        Positioned(
          left: 14,
          right: 14,
          bottom: 0,
          child: SafeArea(
            top: false,
            child: AnimatedBuilder(
              animation: _anim,
              builder: (context, child) {
                final t = _anim.value;
                if (t == 0 || t == 1) return const SizedBox.shrink();
                // entra con rebote, queda, y sale
                final double y;
                if (t < .15) {
                  y = lerp(1.4, -.06, Curves.easeOut.transform(t / .15));
                } else if (t < .2) {
                  y = lerp(-.06, 0, (t - .15) / .05);
                } else if (t < .85) {
                  y = 0;
                } else {
                  y = lerp(0, 1.4, Curves.easeIn.transform((t - .85) / .15));
                }
                return FractionalTranslation(translation: Offset(0, y), child: child);
              },
              child: Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Material(
                  color: AnimColors.ink,
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Row(children: [
                      Icon(_offlineToast ? Icons.cloud_off_outlined : Icons.cloud_done_outlined,
                          size: 18, color: _offlineToast ? AnimColors.redSoft : AnimColors.mint),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(text,
                            style: GoogleFonts.plusJakartaSans(fontSize: 13, color: AnimColors.cream)),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Primera sincronización

class InitialSyncScreen extends StatefulWidget {
  const InitialSyncScreen({
    super.key,
    required this.db,
    required this.onDone,
    this.steps = const [
      (0.0, 'Conectando con el servidor…'),
      (0.08, 'Bajando productos…'),
      (0.42, 'Bajando ventas…'),
      (0.75, 'Bajando clientes y caja…'),
      (0.96, 'Guardando en el equipo…'),
    ],
  });

  final PowerSyncDatabase db;
  final VoidCallback onDone;

  /// Texto que se muestra desde cada fracción de avance. PowerSync informa el
  /// progreso total, no por tabla: ordenalos según el peso de tus tablas.
  final List<(double, String)> steps;

  @override
  State<InitialSyncScreen> createState() => _InitialSyncScreenState();
}

class _InitialSyncScreenState extends State<InitialSyncScreen> with TickerProviderStateMixin {
  late final _beads = List.generate(
    9,
    (_) => AnimationController(vsync: this, duration: const Duration(milliseconds: 420)),
  );
  late final _out = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));
  StreamSubscription<SyncStatus>? _sub;

  double _progress = 0;
  int _done = 0, _total = 0;
  int _moved = 0;
  bool _finishing = false;
  bool _offline = false;

  @override
  void initState() {
    super.initState();
    final now = widget.db.currentStatus;
    if (now.hasSynced == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onDone());
      return;
    }
    _sub = widget.db.statusStream.listen(_onStatus);
    _onStatus(now);
  }

  @override
  void dispose() {
    _sub?.cancel();
    for (final c in _beads) {
      c.dispose();
    }
    _out.dispose();
    super.dispose();
  }

  void _onStatus(SyncStatus s) {
    if (_finishing) return;
    if (s.hasSynced == true) {
      _finish();
      return;
    }
    final p = s.downloadProgress;
    setState(() {
      _offline = AbakoSyncInfo.isOffline(s) && s.downloadError != null;
      if (p != null) {
        _progress = p.downloadedFraction.clamp(0.0, 1.0);
        _done = p.downloadedOperations;
        _total = p.totalOperations;
      }
    });
    _advanceBeads((_progress * 9 + .001).floor());
  }

  void _advanceBeads(int target) {
    var delay = 0;
    while (_moved < target && _moved < _beads.length) {
      final c = _beads[_moved++];
      Future.delayed(Duration(milliseconds: delay), () {
        if (mounted) c.forward();
      });
      delay += 90;
    }
  }

  Future<void> _finish() async {
    _finishing = true;
    setState(() => _progress = 1);
    _advanceBeads(9);
    HapticFeedback.lightImpact();
    await Future.delayed(const Duration(milliseconds: 800));
    if (!mounted) return;
    await _out.forward();
    if (mounted) widget.onDone();
  }

  String get _step {
    if (_finishing) return 'Todo listo';
    if (_offline) return 'Sin conexión. La primera vez la app necesita internet.';
    var label = widget.steps.first.$2;
    for (final (from, text) in widget.steps) {
      if (_progress >= from) label = text;
    }
    return label;
  }

  @override
  Widget build(BuildContext context) {
    final fmt = (int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
    return Scaffold(
      backgroundColor: AnimColors.green,
      body: AnimatedBuilder(
        animation: Listenable.merge([..._beads, _out]),
        builder: (context, _) {
          final o = Curves.easeIn.transform(_out.value);
          return Opacity(
            opacity: 1 - o,
            child: Transform.scale(
              scale: 1 - .06 * o,
              child: SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CustomPaint(
                          size: const Size.square(150),
                          painter: AbacusPainter(
                            ghostBeads: true,
                            beads: [for (final c in _beads) Curves.easeInOutCubic.transform(c.value)],
                          ),
                        ),
                        const SizedBox(height: 22),
                        Text('Preparando tu negocio',
                            style: GoogleFonts.bricolageGrotesque(fontWeight: FontWeight.w700,
                                fontSize: 22,
                                color: AnimColors.cream)),
                        const SizedBox(height: 4),
                        SizedBox(
                          height: 40,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            child: Text(_step,
                                key: ValueKey(_step),
                                textAlign: TextAlign.center,
                                style: GoogleFonts.plusJakartaSans(fontSize: 13.5,
                                    color: _offline ? AnimColors.redPale : AnimColors.sage)),
                          ),
                        ),
                        SizedBox(
                          width: 200,
                          child: Column(children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(5),
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(end: _progress),
                                duration: const Duration(milliseconds: 250),
                                builder: (context, v, _) => LinearProgressIndicator(
                                  value: v,
                                  minHeight: 8,
                                  backgroundColor: AnimColors.cream.withValues(alpha: .15),
                                  color: _offline ? AnimColors.redSoft : AnimColors.mint,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(children: [
                              Expanded(
                                child: Text(_total > 0 ? '${fmt(_done)} de ${fmt(_total)} registros' : '',
                                    style: GoogleFonts.plusJakartaSans(fontSize: 12, color: AnimColors.sage)),
                              ),
                              Text('${(_progress * 100).round()}%',
                                  style: GoogleFonts.plusJakartaSans(fontSize: 12, color: AnimColors.sage)),
                            ]),
                          ]),
                        ),
                        SizedBox(height: 26),
                        SizedBox(
                          width: 220,
                          child: Text('Solo pasa la primera vez. Después la app funciona aunque no haya internet.',
                              textAlign: TextAlign.center,
                              style: GoogleFonts.plusJakartaSans(fontSize: 12, color: AnimColors.sage)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
