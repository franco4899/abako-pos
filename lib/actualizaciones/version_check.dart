import 'dart:convert';
import 'dart:io' show Platform;

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

// URL fija (Tailscale Funnel, https): sirve desde cualquier lado y para todas las plataformas.
const servidorActualizaciones = 'https://TU-SERVIDOR';

enum EstadoVersion { alDia, hayNueva, obligatoria }

class InfoVersion {
  final EstadoVersion estado;
  final String instalada;
  final String ultima;
  final String url;
  const InfoVersion(this.estado, this.instalada, this.ultima, this.url);
}

/// Devuelve null si no se pudo consultar (sin internet, sevidor caido, etc.)
/// En ese caso NO se bloquea: Abako es offline-first.
Future<InfoVersion?> consultarVersion() async {
  try {
    final info = await PackageInfo.fromPlatform();
    final plataforma = Platform.isAndroid ? 'android' : 'windows';
    final uri = Uri.parse(
      '$servidorActualizaciones/version',
    ).replace(queryParameters: {'app': 'abako', 'plataforma': plataforma});
    final resp = await http.get(uri).timeout(const Duration(seconds: 5));
    if (resp.statusCode != 200) return null;

    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    final ultima = json['ultima'] as String;
    final minima = json['minima'] as String;
    final instalada = info.version;

    final EstadoVersion estado;
    if (compararVersiones(instalada, minima) < 0) {
      estado = EstadoVersion.obligatoria;
    } else if (compararVersiones(instalada, ultima) < 0) {
      estado = EstadoVersion.hayNueva;
    } else {
      estado = EstadoVersion.alDia;
    }
    return InfoVersion(estado, instalada, ultima, json['url'] as String? ?? '');
  } catch (_) {
    return null;
  }
}

/// Compara número por número: "1.10.0" es mayor que "1.9.0" (como texto saldría al revés).
int compararVersiones(String a, String b) {
  final pa = a.split('.').map(int.parse).toList();
  final pb = b.split('.').map(int.parse).toList();
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}
