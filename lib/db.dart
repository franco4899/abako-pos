import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:powersync/powersync.dart';

import 'connector.dart';
import 'schema.dart';

late PowerSyncDatabase db;
Future<void>? _apertura;

/// Abre la base una sola vez. Si se llama de nuevo mientras se está abriendo
/// (el splash y el AuthGate la piden casi juntos) devuelve la misma apertura
/// en vez de abrir una segunda base encima.
Future<void> openDatabase() {
  return _apertura ??= _abrir().catchError((Object e) {
    _apertura = null; // que el próximo intento pruebe de nuevo
    throw e;
  });
}

Future<void> _abrir() async {
  final dir = await getApplicationSupportDirectory();
  final path = join(dir.path, 'pos-stock-spike.db');
  db = PowerSyncDatabase(schema: schema, path: path);
  await db.initialize();
  await db.connect(connector: SupabaseConnector(db));
}
