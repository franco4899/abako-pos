import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

/// Descarga el APK a la carpeta temporal de la app, avisando el progreso
/// (0.0 a 1.0, o null si el servidor no dice el tamaño).
Future<File> descargarApk(String url, void Function(double? progreso) alAvanzar) async {
  final cliente = http.Client();
  try {
    final resp = await cliente.send(http.Request('GET', Uri.parse(url)));
    if (resp.statusCode != 200) {
      throw Exception('El servidor respondió ${resp.statusCode}');
    }

    final carpeta = await getTemporaryDirectory();
    final archivo = File('${carpeta.path}/abako_actualizacion.apk');
    final salida = archivo.openWrite();
    final total = resp.contentLength;
    var recibidos = 0;
    var ultimoPorcentaje = -1;

    await for (final pedazo in resp.stream) {
      salida.add(pedazo);
      recibidos += pedazo.length;
      if (total == null || total <= 0) continue;
      // Avisar solo cuando cambia el porcentaje (si no, son miles de redibujos).
      final porcentaje = recibidos * 100 ~/ total;
      if (porcentaje != ultimoPorcentaje) {
        ultimoPorcentaje = porcentaje;
        alAvanzar(recibidos / total);
      }
    }
    await salida.close();
    return archivo;
  } finally {
    cliente.close();
  }
}

/// Abre el instalador de Android con el APK. No puede ser silencioso:
/// Android siempre le pregunta al usuario (y la primera vez pide permitir
/// "instalar apps desconocidas" para Abako).
Future<void> abrirInstalador(File apk) async {
  final r = await OpenFilex.open(
    apk.path,
    type: 'application/vnd.android.package-archive',
  );
  if (r.type != ResultType.done) {
    throw Exception('No se pudo abrir el instalador: ${r.message}');
  }
}
