// update_service.dart
// Consulta el servidor de actualizaciones de Franco, descarga el instalador y lo abre.
//
// Adaptado (2026-11-21) al formato del servidor propio (FastAPI en la VM):
//   GET {servidor}/version?app=abako&plataforma=android
//   → {"ultima": "1.0.5", "minima": "1.0.0", "url": "https://…/abako-1.0.5.apk",
//      "novedades": ["…", "…"],   // opcional
//      "tamano": 30940158}         // opcional, en bytes
//
// Se compara la versión ("1.0.4" vs "1.0.5"), no el número de build: con
// --split-per-abi Android le suma 2000 al build y no sirve para comparar.

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../actualizaciones/descarga_android.dart';
import '../actualizaciones/version_check.dart' show compararVersiones;

class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.url,
    required this.sizeBytes,
    this.notes = const [],
    this.mandatory = false,
  });

  final String version;
  final Uri url;
  final int sizeBytes;
  final List<String> notes;

  /// La instalada está por debajo de la mínima. (De eso se encarga la
  /// pantalla bloqueante de ActualizacionGate; acá solo oculta la X.)
  final bool mandatory;

  /// "29,5 MB", o vacío si el servidor no informa el tamaño.
  String get sizeLabel {
    if (sizeBytes <= 0) return '';
    final mb = sizeBytes / (1024 * 1024);
    return '${mb.toStringAsFixed(mb < 10 ? 1 : 0).replaceAll('.', ',')} MB';
  }
}

String get plataformaActual => Platform.isAndroid ? 'android' : (Platform.isWindows ? 'windows' : 'otra');

/// Para cortar una descarga en curso.
class CancelToken {
  bool _cancelled = false;
  bool _keepDownload = false;
  bool get isCancelled => _cancelled;

  /// Si es true, en Android solo se deja de mirar: la descarga sigue en
  /// segundo plano (por ej. al cerrarse el banner con la app).
  bool get keepDownload => _keepDownload;

  void cancel({bool keepDownload = false}) {
    _cancelled = true;
    _keepDownload = keepDownload;
  }
}

class UpdateCancelled implements Exception {}

class AppUpdater {
  AppUpdater(this.servidor, {this.app = 'abako', http.Client? client}) : _client = client ?? http.Client();

  /// Base del servidor, ej. https://TU-SERVIDOR
  final String servidor;
  final String app;
  final http.Client _client;

  /// Devuelve la actualización disponible, o null si ya está al día, si no
  /// hay instalador para esta plataforma o si el servidor no responde (sin
  /// internet no se molesta: Abako funciona offline).
  Future<UpdateInfo?> check() async {
    try {
      final uri = Uri.parse('$servidor/version')
          .replace(queryParameters: {'app': app, 'plataforma': plataformaActual});
      final res = await _client.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final ultima = '${json['ultima']}';
      final minima = '${json['minima']}';
      final url = Uri.tryParse('${json['url'] ?? ''}');
      if (url == null || !url.hasScheme) return null; // todavía sin instalador
      final instalada = (await PackageInfo.fromPlatform()).version;
      if (compararVersiones(instalada, ultima) >= 0) return null;
      return UpdateInfo(
        version: ultima,
        url: url,
        sizeBytes: (json['tamano'] as num?)?.toInt() ?? 0,
        notes: [for (final n in (json['novedades'] as List? ?? const [])) '$n'],
        mandatory: compararVersiones(instalada, minima) < 0,
      );
    } catch (_) {
      return null;
    }
  }

  /// Si ya hay una descarga de esta versión en curso o terminada en
  /// segundo plano (Android), para que el banner la retome sola.
  Future<bool> hasDownloadInProgress(UpdateInfo info) async =>
      Platform.isAndroid && await DescargaAndroid.enCurso(info.url) != null;

  /// Descarga el instalador. [onProgress] recibe bytes recibidos y total.
  /// En Android la hace el gestor de descargas del sistema (sigue en segundo
  /// plano y retoma si se corta la red); [onWaiting] avisa cuando está
  /// esperando conexión.
  Future<File> download(
    UpdateInfo info, {
    required void Function(int received, int total) onProgress,
    void Function(bool waiting)? onWaiting,
    CancelToken? cancel,
  }) async {
    if (Platform.isAndroid) {
      return DescargaAndroid.descargar(
        info.url,
        onProgress: (r, t) => onProgress(r, t > 0 ? t : info.sizeBytes),
        onEsperando: onWaiting,
        debeParar: () => cancel?.isCancelled ?? false,
        quitar: () => !(cancel?.keepDownload ?? false),
        alParar: UpdateCancelled.new,
      );
    }
    final dir = await getTemporaryDirectory();
    final name = info.url.pathSegments.isNotEmpty ? info.url.pathSegments.last : 'abako-${info.version}';
    final file = File('${dir.path}/$name');
    if (await file.exists()) await file.delete();

    final res = await _client.send(http.Request('GET', info.url));
    if (res.statusCode != 200) throw HttpException('El servidor respondió ${res.statusCode}');
    final total = res.contentLength ?? info.sizeBytes;

    final sink = file.openWrite();
    var received = 0;
    try {
      await for (final chunk in res.stream) {
        if (cancel?.isCancelled ?? false) throw UpdateCancelled();
        sink.add(chunk);
        received += chunk.length;
        onProgress(received, total);
      }
      await sink.flush();
    } catch (_) {
      await sink.close();
      if (await file.exists()) await file.delete();
      rethrow;
    }
    await sink.close();
    if (total > 0 && received < total) {
      await file.delete();
      throw const HttpException('La descarga quedó incompleta');
    }
    return file;
  }

  /// Abre el instalador. En Android muestra la pantalla de instalación del sistema.
  Future<void> install(File file) async {
    // En Windows solo se abre un instalador de verdad: si por error la URL
    // apunta a un APK, no se cierra la app para nada.
    final nombre = file.path.toLowerCase();
    if (Platform.isWindows && !nombre.endsWith('.exe') && !nombre.endsWith('.msi')) {
      throw Exception('El archivo descargado no es un instalador de Windows');
    }
    final r = await OpenFilex.open(file.path);
    if (r.type != ResultType.done) throw Exception(r.message);
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      exit(0); // en escritorio, cerramos para que el instalador pueda reemplazar la app
    }
  }
}
