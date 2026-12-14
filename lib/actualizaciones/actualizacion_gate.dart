import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../animaciones/update_banner.dart';
import '../animaciones/update_service.dart';
import 'version_check.dart';

/// Envuelve la app: la abre al toque y consulta el servidor por detrás.
class ActualizacionGate extends StatefulWidget {
  final Widget child;
  const ActualizacionGate({super.key, required this.child});

  @override
  State<ActualizacionGate> createState() => _ActualizacionGateState();
}

class _ActualizacionGateState extends State<ActualizacionGate> {
  static final _updater = AppUpdater(servidorActualizaciones);
  InfoVersion? _info;
  bool _consultando = false;
  bool _descargando = false;
  double? _progreso;

  /// Por ahora solo Android sabe instalar (Windows todavía no tiene instalador).
  bool _puedeActualizar(InfoVersion info) =>
      Platform.isAndroid && info.url.isNotEmpty && !_descargando;

  Future<void> _actualizar(InfoVersion info) async {
    setState(() {
      _descargando = true;
      _progreso = null;
    });
    try {
      // Misma descarga que el banner: en Android la hace el gestor del
      // sistema, así que sigue aunque se corte la red o se cierre la app.
      final apk = await _updater.download(
        UpdateInfo(version: info.ultima, url: Uri.parse(info.url), sizeBytes: 0),
        onProgress: (r, total) {
          if (mounted) setState(() => _progreso = total > 0 ? r / total : null);
        },
      );
      await _updater.install(apk);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('No se pudo actualizar: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _descargando = false);
    }
  }

  Widget _botonActualizar(InfoVersion info, {bool chico = false}) {
    final texto = _descargando
        ? Text(_progreso == null
            ? 'Descargando...'
            : 'Descargando ${(_progreso! * 100).round()}%')
        : const Text('Actualizar');
    final onPressed = _puedeActualizar(info) ? () => _actualizar(info) : null;
    return chico
        ? TextButton(onPressed: onPressed, child: texto)
        : FilledButton(onPressed: onPressed, child: texto);
  }

  @override
  void initState() {
    super.initState();
    _consultar();
  }

  Future<void> _consultar() async {
    setState(() => _consultando = true);
    // Espera mínima para que el circulito se llegue a ver aunque el servidor
    // responda al instante.
    final resultados = await Future.wait([
      consultarVersion(),
      Future.delayed(const Duration(milliseconds: 600)),
    ]);
    if (!mounted) return;
    final nueva = resultados[0] as InfoVersion?;
    setState(() {
      // Si falla (null) y ya estaba bloqueada, se queda bloqueada: así no se
      // saltea la actualización con modo avión. Al abrir sin internet igual
      // entra normal, porque ahí _info todavía es null.
      if (nueva != null || _info?.estado != EstadoVersion.obligatoria) {
        _info = nueva;
      }
      _consultando = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;

    if (info != null && info.estado == EstadoVersion.obligatoria) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.system_update, size: 72),
                const SizedBox(height: 16),
                Text(
                  'Hay que actualizar Stock y Ventas',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  'Tenés la versión ${info.instalada}. '
                  'Para seguir usándola necesitás la ${info.ultima}.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                _botonActualizar(info),
                if (_descargando && _progreso != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(value: _progreso),
                  ),
                TextButton(
                  onPressed: _consultando ? null : _consultar,
                  child: _consultando
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Reintentar'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Versión nueva opcional: banner animado que baja desde arriba
    // (lib/animaciones/update_banner.dart). Consulta solo al abrir y al
    // volver a primer plano; "Más tarde" lo esconde hasta otra versión.
    return UpdateBannerHost(updater: _updater, child: widget.child);
  }
}
