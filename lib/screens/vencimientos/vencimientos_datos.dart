import 'package:sqlite3/common.dart';
import 'package:uuid/uuid.dart';

import '../../utils/formato.dart';
import '../control_stock/control_stock_datos.dart' show usuarioActual;
import '../historial/historial_comun.dart';

/// Vencimientos por lote (migración 16). Un lote es "cuántas unidades
/// entraron y cuándo vencen"; no mueve stock. Las ventas no dicen de qué
/// lote salen, así que se supone que sale primero lo que vence antes (como
/// se acomoda en el estante): el stock actual se reparte desde el lote que
/// vence más tarde, y lo que no alcanza a cubrir ya se vendió.

const _uuid = Uuid();

/// Días de aviso si el producto no tiene otro configurado.
const avisoVencimientoDefault = 30;

const qLotes = '''
SELECT id, producto_id, cantidad, vence_en FROM lotes_vencimiento
''';

/// Productos activos que controlan vencimiento, con su stock y lo vendido en
/// los últimos 30 días. Parámetro: desde (30 días atrás).
const qProductosVence = '''
SELECT p.id, p.nombre, p.costo, p.precio, p.aviso_vencimiento_dias,
  COALESCE((SELECT SUM(CAST(m.cantidad AS REAL)) FROM movimientos_stock m
            WHERE m.producto_id = p.id), 0) AS stock,
  COALESCE((SELECT SUM(-CAST(m.cantidad AS REAL)) FROM movimientos_stock m
            WHERE m.producto_id = p.id AND m.motivo IN ('venta', 'anulacion')
              AND m.creado_en >= ?), 0) AS vendidas
FROM productos p
WHERE COALESCE(p.activo, 'true') NOT IN ('false', '0', 'f')
  AND COALESCE(p.controla_vencimiento, 'false') IN ('true', '1', 't')
''';

class Lote {
  Lote({
    required this.id,
    required this.productoId,
    required this.cantidad,
    required this.venceEn,
  });
  final String id;
  final String productoId;
  final double cantidad;
  final DateTime venceEn;

  static Lote fromRow(Row r) => Lote(
    id: r['id'] as String,
    productoId: r['producto_id'] as String,
    cantidad: aDouble(r['cantidad']) ?? 0,
    venceEn: soloDia(
      DateTime.parse((r['vence_en'] as String).substring(0, 10)),
    ),
  );
}

enum EstadoVence { vencido, semana, pronto, ok }

/// Lo que queda de un lote según el stock actual.
class LoteVigente {
  LoteVigente(this.lote, this.restante, this.avisoDias);
  final Lote lote;
  final double restante;
  final int avisoDias;

  DateTime get venceEn => lote.venceEn;
  int get dias => venceEn.difference(soloDia(DateTime.now())).inDays;

  EstadoVence get estado => dias < 0
      ? EstadoVence.vencido
      : dias <= 7
      ? EstadoVence.semana
      : dias <= avisoDias
      ? EstadoVence.pronto
      : EstadoVence.ok;

  bool get requiereAtencion => estado != EstadoVence.ok;

  /// "Vencido hace 3 días" · "Vence hoy" · "Vence mañana" · "en 6 días"
  String get cuando {
    final d = dias;
    if (d < -1) return 'Vencido hace ${-d} días';
    if (d == -1) return 'Venció ayer';
    if (d == 0) return 'Vence hoy';
    if (d == 1) return 'Vence mañana';
    return 'en $d días';
  }
}

int avisoDiasDe(dynamic v) {
  final n = int.tryParse('${v ?? ''}');
  return n == null || n <= 0 ? avisoVencimientoDefault : n;
}

/// Reparte el stock de cada producto entre sus lotes, desde el que vence más
/// tarde. Devuelve, por producto, los lotes con unidades, del que vence antes
/// al que vence después.
Map<String, List<LoteVigente>> asignarLotes(
  Iterable<Lote> lotes,
  Map<String, double> stockPorProducto,
  Map<String, int> avisoPorProducto,
) {
  final porProducto = <String, List<Lote>>{};
  for (final l in lotes) {
    if (!stockPorProducto.containsKey(l.productoId)) continue;
    (porProducto[l.productoId] ??= []).add(l);
  }
  final resultado = <String, List<LoteVigente>>{};
  porProducto.forEach((productoId, ls) {
    ls.sort((a, b) => b.venceEn.compareTo(a.venceEn));
    var resto = stockPorProducto[productoId] ?? 0;
    final aviso = avisoPorProducto[productoId] ?? avisoVencimientoDefault;
    final vigentes = <LoteVigente>[];
    for (final l in ls) {
      if (resto <= 0.0001) break;
      final q = l.cantidad < resto ? l.cantidad : resto;
      resto -= q;
      vigentes.add(LoteVigente(l, q, aviso));
    }
    if (vigentes.isNotEmpty) {
      resultado[productoId] = vigentes.reversed.toList();
    }
  });
  return resultado;
}

/// Un producto que controla vencimiento, con sus lotes vigentes.
class ProductoVence {
  ProductoVence({
    required this.id,
    required this.nombre,
    required this.costo,
    required this.precio,
    required this.stock,
    required this.vendidas30,
    required this.avisoDias,
  });
  final String id;
  final String nombre;
  final double costo;
  final double precio;
  final double stock;
  final double vendidas30;
  final int avisoDias;
  List<LoteVigente> lotes = const [];

  double get porSemana => vendidas30 / 30 * 7;

  static ProductoVence fromRow(Row r) => ProductoVence(
    id: r['id'] as String,
    nombre: r['nombre'] as String,
    costo: aDouble(r['costo']) ?? 0,
    precio: aDouble(r['precio']) ?? 0,
    stock: aDouble(r['stock']) ?? 0,
    vendidas30: aDouble(r['vendidas']) ?? 0,
    avisoDias: avisoDiasDe(r['aviso_vencimiento_dias']),
  );
}

/// Junta productos y lotes: cada producto queda con sus lotes vigentes.
List<ProductoVence> armarVencimientos(ResultSet productos, ResultSet lotes) {
  final ps = productos.map(ProductoVence.fromRow).toList();
  final asignados = asignarLotes(
    lotes.map(Lote.fromRow),
    {for (final p in ps) p.id: p.stock},
    {for (final p in ps) p.id: p.avisoDias},
  );
  for (final p in ps) {
    p.lotes = asignados[p.id] ?? const [];
  }
  return ps;
}

/// "2026-11-08", como se guarda la columna date.
String isoFecha(DateTime d) => isoDia(d);

const sqlInsertLote = '''
INSERT INTO lotes_vencimiento
  (id, producto_id, deposito_id, cantidad, vence_en, origen, orden_id, creado_por, creado_en)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)''';

List<Object?> paramsLote({
  required String productoId,
  required String depositoId,
  required double cantidad,
  required DateTime venceEn,
  required String origen,
  String? ordenId,
  String? ahora,
}) => [
  _uuid.v4(),
  productoId,
  depositoId,
  cantidad,
  isoFecha(venceEn),
  origen,
  ordenId,
  usuarioActual,
  ahora ?? DateTime.now().toIso8601String(),
];

/// Un lote a cargar desde un formulario.
typedef LoteNuevo = ({double cantidad, DateTime venceEn});
