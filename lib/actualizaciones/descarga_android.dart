import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Descarga del APK con el gestor de descargas de Android (DownloadManager,
/// ver MainActivity.kt). A diferencia de bajarlo desde Dart:
/// - sigue aunque se cierre la app o se bloquee el celu (se ve en las
///   notificaciones);
/// - si se corta la red (por ej. al pasar de Wi-Fi a datos) espera y sigue
///   desde donde quedó, sin empezar de cero.
///
/// El id de la descarga se guarda por URL: al volver a abrir la app se
/// retoma la misma en vez de arrancar otra.
class DescargaAndroid {
  static const _canal = MethodChannel('stock_ventas/descargas');
  static String _clave(Uri url) => 'descarga_apk:$url';

  /// La descarga de [url] que ya está en curso o terminada, si hay una.
  static Future<int?> enCurso(Uri url) async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getInt(_clave(url));
    if (id == null) return null;
    final e = await _estado(id);
    if (e['estado'] == 'descargando' || e['estado'] == 'esperando' || e['estado'] == 'listo') {
      return id;
    }
    await prefs.remove(_clave(url));
    return null;
  }

  /// Arranca (o retoma) la descarga y espera a que termine.
  /// [onProgress] recibe bytes recibidos y total; [onEsperando] avisa cuando
  /// Android la pausó esperando conexión y cuando vuelve a avanzar.
  /// Si [debeParar] da true deja de esperar: con [quitar] true también la
  /// cancela en Android; si no, la descarga sigue sola en segundo plano.
  static Future<File> descargar(
    Uri url, {
    required void Function(int recibidos, int total) onProgress,
    void Function(bool esperando)? onEsperando,
    required bool Function() debeParar,
    required bool Function() quitar,
    required Exception Function() alParar,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    var id = await enCurso(url);
    if (id == null) {
      final nombre = url.pathSegments.isNotEmpty ? url.pathSegments.last : 'actualizacion.apk';
      id = (await _canal.invokeMethod<int>('iniciar', {'url': '$url', 'nombre': nombre}))!;
      await prefs.setInt(_clave(url), id);
    }

    bool? esperandoAntes;
    while (true) {
      if (debeParar()) {
        if (quitar()) {
          await _canal.invokeMethod('cancelar', {'id': id});
          await prefs.remove(_clave(url));
        }
        throw alParar();
      }
      final e = await _estado(id);
      switch (e['estado']) {
        case 'listo':
          final ruta = e['ruta'] as String?;
          if (ruta == null || !File(ruta).existsSync()) {
            await prefs.remove(_clave(url));
            throw const HttpException('No se encontró el archivo descargado');
          }
          return File(ruta);
        case 'fallo':
          await prefs.remove(_clave(url));
          throw HttpException('La descarga falló (código ${e['razon']})');
        case 'no_existe': // la cancelaron desde la notificación
          await prefs.remove(_clave(url));
          throw alParar();
      }
      final esperando = e['estado'] == 'esperando';
      if (esperando != esperandoAntes) {
        esperandoAntes = esperando;
        onEsperando?.call(esperando);
      }
      final total = (e['total'] as num?)?.toInt() ?? -1;
      onProgress((e['recibidos'] as num?)?.toInt() ?? 0, total > 0 ? total : 0);
      await Future.delayed(const Duration(milliseconds: 500));
    }
  }

  static Future<Map<Object?, Object?>> _estado(int id) async =>
      (await _canal.invokeMethod<Map<Object?, Object?>>('estado', {'id': id}))!;
}
