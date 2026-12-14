import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:powersync/powersync.dart';

import '../db.dart';
import '../theme/abako_colors.dart';

enum _Estado { sincronizado, sincronizando, pendientes, sinConexion, error }

/// Muestra si lo cargado en este equipo ya llegó a la nube.
///
/// [soloProblemas]: en móvil no hay lugar fijo, así que solo aparece cuando
/// algo no está al día (sin conexión, pendientes o error).
class IndicadorSync extends StatefulWidget {
  const IndicadorSync({super.key, this.soloProblemas = false});
  final bool soloProblemas;

  @override
  State<IndicadorSync> createState() => _IndicadorSyncState();
}

class _IndicadorSyncState extends State<IndicadorSync> {
  SyncStatus _status = db.currentStatus;
  int _pendientes = 0;
  StreamSubscription<SyncStatus>? _sub;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _sub = db.statusStream.listen((s) {
      if (!mounted) return;
      setState(() => _status = s);
      _contarPendientes();
    });
    // La cola local (ps_crud) no avisa cuando cambia: se cuenta cada tanto.
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _contarPendientes());
    _contarPendientes();
  }

  Future<void> _contarPendientes() async {
    try {
      final stats = await db.getUploadQueueStats();
      if (mounted && stats.count != _pendientes) {
        setState(() => _pendientes = stats.count);
      }
    } catch (_) {
      // Si la base todavía no está lista, se reintenta en el próximo tick.
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _timer?.cancel();
    super.dispose();
  }

  _Estado get _estado {
    if (_status.anyError != null) return _Estado.error;
    if (!_status.connected) {
      return _status.connecting ? _Estado.sincronizando : _Estado.sinConexion;
    }
    if (_pendientes > 0 || _status.uploading) return _Estado.pendientes;
    if (_status.hasSynced != true || _status.downloading) return _Estado.sincronizando;
    return _Estado.sincronizado;
  }

  String _hace(DateTime? t) {
    if (t == null) return 'todavía no se sincronizó';
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'hace un momento';
    if (d.inHours < 1) return 'hace ${d.inMinutes} min';
    if (d.inDays < 1) return 'hace ${d.inHours} h';
    return 'hace ${d.inDays} días';
  }

  @override
  Widget build(BuildContext context) {
    final estado = _estado;
    if (widget.soloProblemas &&
        (estado == _Estado.sincronizado || estado == _Estado.sincronizando)) {
      return const SizedBox.shrink();
    }

    final cambios = _pendientes == 1 ? '1 cambio' : '$_pendientes cambios';
    final (IconData icono, Color fondo, Color color, String texto) = switch (estado) {
      _Estado.sincronizado => (Icons.cloud_done_outlined, AbakoColors.statusOkBg,
          AbakoColors.statusOkText, 'Sincronizado'),
      _Estado.sincronizando => (Icons.cloud_sync_outlined, AbakoColors.surfaceMuted,
          AbakoColors.textMuted, 'Sincronizando…'),
      _Estado.pendientes => (Icons.cloud_upload_outlined, AbakoColors.statusBajoBg,
          AbakoColors.statusBajoText, 'Subiendo $cambios'),
      _Estado.sinConexion => (Icons.cloud_off_outlined, AbakoColors.surfaceMuted,
          AbakoColors.textMuted,
          _pendientes > 0 ? 'Sin conexión · $cambios sin subir' : 'Sin conexión'),
      _Estado.error => (Icons.error_outline, AbakoColors.statusAgotadoBg,
          AbakoColors.statusAgotadoText,
          _pendientes > 0 ? 'Error al subir · $cambios' : 'Error al sincronizar'),
    };

    final detalle = [
      'Última sincronización: ${_hace(_status.lastSyncedAt)}',
      if (_pendientes > 0) 'Pendientes de subir: $_pendientes',
      if (_status.anyError != null) 'Error: ${_status.anyError}',
    ].join('\n');

    return Tooltip(
      message: detalle,
      triggerMode: TooltipTriggerMode.tap, // en el celu se ve tocando
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: fondo, borderRadius: BorderRadius.circular(10)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icono, size: 17, color: color),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                texto,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
