import 'package:sqlite3/common.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:uuid/uuid.dart';

import '../../db.dart';
import '../../utils/formato.dart';
import '../historial/historial_comun.dart';

/// Datos de Inventario → Control de stock: ajustes con causa y autor, y
/// conteos por categoría (migración 15). Los ajustes siguen siendo
/// movimientos_stock con motivo 'ajuste'; el detalle va en `causa`.

const _uuid = Uuid();

String? get usuarioActual =>
    sb.Supabase.instance.client.auth.currentUser?.email;

/// Una causa de ajuste: id guardado en la base y cómo se muestra.
class CausaAjuste {
  const CausaAjuste(this.id, this.etiqueta);
  final String id;
  final String etiqueta;
}

/// Las que se eligen al ajustar a mano (stock_inicial y reversion las pone
/// la app sola).
const causasManuales = [
  CausaAjuste('conteo', 'Conteo / control'),
  CausaAjuste('roto', 'Roto o dañado'),
  CausaAjuste('vencido', 'Vencido'),
  CausaAjuste('faltante', 'Faltante sin explicación'),
  CausaAjuste('uso_interno', 'Uso interno / regalo'),
  CausaAjuste('error_carga', 'Error de carga'),
  CausaAjuste('sobrante', 'Apareció mercadería'),
];

String etiquetaCausa(String? causa) => switch (causa) {
  null || '' => 'Sin motivo',
  'stock_inicial' => 'Stock inicial',
  'reversion' => 'Reversión',
  _ =>
    causasManuales.where((c) => c.id == causa).firstOrNull?.etiqueta ?? causa,
};

/// Un ajuste "real": ni el stock inicial con el que se creó el producto ni
/// el primer movimiento de los productos viejos (que era ese mismo stock
/// inicial, cargado antes de que existiera `causa`).
const _esAjusteReal = '''
  m.motivo = 'ajuste' AND COALESCE(m.causa, '') <> 'stock_inicial'
  AND EXISTS (SELECT 1 FROM movimientos_stock x
              WHERE x.producto_id = m.producto_id AND x.creado_en < m.creado_en)
''';

/// Productos activos con su stock, lo vendido en los últimos 30 días y la
/// última vez que alguien los controló (un ajuste o un conteo aplicado).
/// Parámetros: desde (30 días atrás) dos veces.
const qProductosControl =
    '''
SELECT p.id, p.nombre, p.sku, p.categoria, p.costo,
  COALESCE((SELECT SUM(CAST(m.cantidad AS REAL)) FROM movimientos_stock m
            WHERE m.producto_id = p.id), 0) AS stock,
  COALESCE((SELECT SUM(-CAST(m.cantidad AS REAL)) FROM movimientos_stock m
            WHERE m.producto_id = p.id AND m.motivo IN ('venta', 'anulacion')
              AND m.creado_en >= ?), 0) AS vendidas,
  (SELECT MAX(m.creado_en) FROM movimientos_stock m
    WHERE m.producto_id = p.id AND $_esAjusteReal) AS ultimo_ajuste,
  (SELECT MAX(i.contado_en) FROM conteo_items i
     JOIN conteos_stock c ON c.id = i.conteo_id AND c.estado = 'aplicado'
    WHERE i.producto_id = p.id) AS ultimo_conteo
FROM productos p
WHERE COALESCE(p.activo, 'true') NOT IN ('false', '0', 'f')
ORDER BY p.nombre
''';

/// Registro de ajustes, con el stock que había antes de cada uno.
/// Parámetro: cantidad máxima de filas.
const qRegistro =
    '''
SELECT m.id, m.producto_id, p.nombre, p.costo, m.cantidad, m.causa, m.nota,
       m.creado_por, m.creado_en, m.conteo_id,
  COALESCE((SELECT SUM(CAST(x.cantidad AS REAL)) FROM movimientos_stock x
            WHERE x.producto_id = m.producto_id
              AND (x.creado_en < m.creado_en
                   OR (x.creado_en = m.creado_en AND x.id < m.id))), 0) AS antes
FROM movimientos_stock m
JOIN productos p ON p.id = m.producto_id
WHERE $_esAjusteReal
ORDER BY m.creado_en DESC, m.id DESC
LIMIT ?
''';

/// Números de arriba. Parámetros: inicio del mes (dos veces).
const qResumen =
    '''
SELECT
  (SELECT COALESCE(SUM(-CAST(m.cantidad AS REAL) * COALESCE(CAST(p.costo AS REAL), 0)), 0)
     FROM movimientos_stock m JOIN productos p ON p.id = m.producto_id
    WHERE $_esAjusteReal AND CAST(m.cantidad AS REAL) < 0
      AND COALESCE(m.causa, '') <> 'reversion' AND m.creado_en >= ?) AS perdidas_mes,
  (SELECT COUNT(*) FROM movimientos_stock m
    WHERE $_esAjusteReal AND m.creado_en >= ?) AS ajustes_mes,
  (SELECT COUNT(*) FROM movimientos_stock m
    WHERE $_esAjusteReal AND m.causa IS NULL) AS sin_motivo
''';

const qConteos = '''
SELECT c.id, c.categoria, c.estado, c.creado_por, c.creado_en, c.cerrado_en,
  (SELECT COUNT(*) FROM conteo_items i WHERE i.conteo_id = c.id) AS contados,
  (SELECT COUNT(*) FROM movimientos_stock m WHERE m.conteo_id = c.id) AS ajustes
FROM conteos_stock c
ORDER BY c.creado_en DESC
''';

const qItemsConteo = '''
SELECT id, producto_id, cantidad, stock_sistema FROM conteo_items
WHERE conteo_id = ?
''';

class ProductoControl {
  ProductoControl({
    required this.id,
    required this.nombre,
    required this.sku,
    required this.categoria,
    required this.costo,
    required this.stock,
    required this.vendidas30,
    required this.ultimoControl,
  });
  final String id;
  final String nombre;
  final String? sku;
  final String categoria;
  final double costo;
  final double stock;
  final double vendidas30;
  final DateTime? ultimoControl;

  static ProductoControl fromRow(Row r) {
    DateTime? fecha(dynamic v) => v == null ? null : fechaLocal(v as String);
    final ajuste = fecha(r['ultimo_ajuste']);
    final conteo = fecha(r['ultimo_conteo']);
    final ultimo = ajuste == null
        ? conteo
        : (conteo == null || ajuste.isAfter(conteo) ? ajuste : conteo);
    final cat = r['categoria'] as String?;
    return ProductoControl(
      id: r['id'] as String,
      nombre: r['nombre'] as String,
      sku: r['sku'] as String?,
      categoria: cat == null || cat.isEmpty ? 'Otros' : cat,
      costo: aDouble(r['costo']) ?? 0,
      stock: aDouble(r['stock']) ?? 0,
      vendidas30: aDouble(r['vendidas']) ?? 0,
      ultimoControl: ultimo,
    );
  }

  bool coincide(String texto) {
    final palabras = normalizar(texto).split(RegExp(r'\s+'))
      ..removeWhere((p) => p.isEmpty);
    if (palabras.isEmpty) return false;
    final nombreN = normalizar(nombre);
    final skuN = sku?.toLowerCase() ?? '';
    return palabras.every((p) => nombreN.contains(p) || skuN.contains(p));
  }
}

class AjusteRegistrado {
  AjusteRegistrado({
    required this.id,
    required this.productoId,
    required this.producto,
    required this.costo,
    required this.cantidad,
    required this.antes,
    required this.causa,
    required this.nota,
    required this.creadoPor,
    required this.fecha,
    required this.conteoId,
  });
  final String id;
  final String productoId;
  final String producto;
  final double costo;
  final double cantidad;
  final double antes;
  final String? causa;
  final String? nota;
  final String? creadoPor;
  final DateTime fecha;
  final String? conteoId;

  double get despues => antes + cantidad;
  double get valor => cantidad * costo;
  bool get revertible =>
      causa != 'reversion' && causa != 'stock_inicial' && cantidad != 0;

  static AjusteRegistrado fromRow(Row r) => AjusteRegistrado(
    id: r['id'] as String,
    productoId: r['producto_id'] as String,
    producto: r['nombre'] as String,
    costo: aDouble(r['costo']) ?? 0,
    cantidad: aDouble(r['cantidad']) ?? 0,
    antes: aDouble(r['antes']) ?? 0,
    causa: r['causa'] as String?,
    nota: r['nota'] as String?,
    creadoPor: r['creado_por'] as String?,
    fecha: fechaLocal(r['creado_en'] as String),
    conteoId: r['conteo_id'] as String?,
  );
}

class Conteo {
  Conteo({
    required this.id,
    required this.categoria,
    required this.estado,
    required this.creadoPor,
    required this.creadoEn,
    required this.cerradoEn,
    required this.contados,
    required this.ajustes,
  });
  final String id;
  final String? categoria;
  final String estado;
  final String? creadoPor;
  final DateTime creadoEn;
  final DateTime? cerradoEn;
  final int contados;
  final int ajustes;

  bool get enCurso => estado == 'en_curso';
  String get titulo => categoria == null ? 'Todo el inventario' : categoria!;

  static Conteo fromRow(Row r) => Conteo(
    id: r['id'] as String,
    categoria: r['categoria'] as String?,
    estado: r['estado'] as String,
    creadoPor: r['creado_por'] as String?,
    creadoEn: fechaLocal(r['creado_en'] as String),
    cerradoEn: r['cerrado_en'] == null
        ? null
        : fechaLocal(r['cerrado_en'] as String),
    contados: (r['contados'] as num?)?.toInt() ?? 0,
    ajustes: (r['ajustes'] as num?)?.toInt() ?? 0,
  );
}

class ItemConteo {
  ItemConteo({
    required this.id,
    required this.productoId,
    required this.cantidad,
    required this.stockSistema,
  });
  final String id;
  final String productoId;
  final double cantidad;
  final double stockSistema;

  double get diferencia => cantidad - stockSistema;

  static ItemConteo fromRow(Row r) => ItemConteo(
    id: r['id'] as String,
    productoId: r['producto_id'] as String,
    cantidad: aDouble(r['cantidad']) ?? 0,
    stockSistema: aDouble(r['stock_sistema']) ?? 0,
  );
}

Future<String?> depositoPrincipal() async {
  final rows = await db.getAll(
    'SELECT id FROM depositos ORDER BY creado_en LIMIT 1',
  );
  return rows.isEmpty ? null : rows.first['id'] as String;
}

Future<double> stockDe(String productoId) async {
  final r = await db.get(
    'SELECT COALESCE(SUM(CAST(cantidad AS REAL)), 0) AS s FROM movimientos_stock WHERE producto_id = ?',
    [productoId],
  );
  return (r['s'] as num).toDouble();
}

const _sqlInsertAjuste = '''
INSERT INTO movimientos_stock
  (id, producto_id, deposito_id, cantidad, motivo, causa, nota, creado_por, conteo_id, creado_en)
VALUES (?, ?, ?, ?, 'ajuste', ?, ?, ?, ?, ?)''';

/// Registra un ajuste a mano: [contado] es lo que hay de verdad; el
/// movimiento es la diferencia contra el stock de este momento (así una
/// venta hecha mientras se completaba el formulario no se pisa). Con
/// diferencia 0 igual se guarda, como constancia de que se controló.
Future<double> registrarAjuste({
  required String productoId,
  required double contado,
  required String causa,
  String? nota,
}) async {
  final deposito = await depositoPrincipal();
  if (deposito == null) {
    throw Exception('No hay ningún depósito configurado todavía.');
  }
  final delta = contado - await stockDe(productoId);
  await registrarAjusteDelta(
    productoId: productoId,
    delta: delta,
    causa: causa,
    nota: nota,
    depositoId: deposito,
  );
  return delta;
}

/// Registra un ajuste de [delta] unidades (ej. sacar del stock un lote
/// vencido).
Future<void> registrarAjusteDelta({
  required String productoId,
  required double delta,
  required String causa,
  String? nota,
  String? depositoId,
}) async {
  final deposito = depositoId ?? await depositoPrincipal();
  if (deposito == null) {
    throw Exception('No hay ningún depósito configurado todavía.');
  }
  await db.execute(_sqlInsertAjuste, [
    _uuid.v4(),
    productoId,
    deposito,
    delta,
    causa,
    nota,
    usuarioActual,
    null,
    DateTime.now().toIso8601String(),
  ]);
}

/// Deshace un ajuste con otro igual y contrario (append-only: el original
/// no se toca).
Future<void> revertirAjuste(AjusteRegistrado a) async {
  final deposito = await depositoPrincipal();
  if (deposito == null) {
    throw Exception('No hay ningún depósito configurado todavía.');
  }
  await db.execute(_sqlInsertAjuste, [
    _uuid.v4(),
    a.productoId,
    deposito,
    -a.cantidad,
    'reversion',
    'Revierte el ajuste del ${fmtDiaMes(a.fecha)} ${fmtHora(a.fecha)}',
    usuarioActual,
    null,
    DateTime.now().toIso8601String(),
  ]);
}

Future<String> crearConteo(String? categoria) async {
  final deposito = await depositoPrincipal();
  if (deposito == null) {
    throw Exception('No hay ningún depósito configurado todavía.');
  }
  final id = _uuid.v4();
  await db.execute(
    '''INSERT INTO conteos_stock (id, deposito_id, categoria, estado, creado_por, creado_en)
       VALUES (?, ?, ?, 'en_curso', ?, ?)''',
    [id, deposito, categoria, usuarioActual, DateTime.now().toIso8601String()],
  );
  return id;
}

/// Guarda (o corrige) lo contado de un producto. El stock del sistema se
/// toma en este momento, que es cuando se contó.
Future<void> guardarItemConteo({
  required String conteoId,
  required String productoId,
  required double cantidad,
  String? itemId,
}) async {
  final sistema = await stockDe(productoId);
  final ahora = DateTime.now().toIso8601String();
  if (itemId == null) {
    await db.execute(
      '''INSERT INTO conteo_items (id, conteo_id, producto_id, cantidad, stock_sistema, contado_por, contado_en)
         VALUES (?, ?, ?, ?, ?, ?, ?)''',
      [
        _uuid.v4(),
        conteoId,
        productoId,
        cantidad,
        sistema,
        usuarioActual,
        ahora,
      ],
    );
  } else {
    await db.execute(
      '''UPDATE conteo_items SET cantidad = ?, stock_sistema = ?, contado_por = ?, contado_en = ?
         WHERE id = ?''',
      [cantidad, sistema, usuarioActual, ahora, itemId],
    );
  }
}

/// Aplica un conteo: un ajuste (causa 'conteo') por cada producto con
/// diferencia, todos juntos, y el conteo queda cerrado.
Future<int> aplicarConteo(String conteoId, List<ItemConteo> items) async {
  final deposito = await depositoPrincipal();
  if (deposito == null) {
    throw Exception('No hay ningún depósito configurado todavía.');
  }
  final ahora = DateTime.now().toIso8601String();
  final usuario = usuarioActual;
  final conDiferencia = items.where((i) => i.diferencia.abs() >= 0.005);
  await db.writeTransaction((tx) async {
    for (final i in conDiferencia) {
      await tx.execute(_sqlInsertAjuste, [
        _uuid.v4(),
        i.productoId,
        deposito,
        i.diferencia,
        'conteo',
        null,
        usuario,
        conteoId,
        ahora,
      ]);
    }
    await tx.execute(
      "UPDATE conteos_stock SET estado = 'aplicado', cerrado_por = ?, cerrado_en = ? WHERE id = ?",
      [usuario, ahora, conteoId],
    );
  });
  return conDiferencia.length;
}

Future<void> cancelarConteo(String conteoId) => db.execute(
  "UPDATE conteos_stock SET estado = 'cancelado', cerrado_por = ?, cerrado_en = ? WHERE id = ?",
  [usuarioActual, DateTime.now().toIso8601String(), conteoId],
);

/// Los que conviene controlar hoy: se vendieron en los últimos 30 días y
/// nadie los controló en la última semana, los que más se venden primero.
List<ProductoControl> sugeridosParaControlar(
  List<ProductoControl> productos, {
  int cantidad = 5,
}) {
  final hace7 = DateTime.now().subtract(const Duration(days: 7));
  final candidatos =
      productos
          .where(
            (p) =>
                p.vendidas30 > 0 &&
                (p.ultimoControl == null || p.ultimoControl!.isBefore(hace7)),
          )
          .toList()
        ..sort((a, b) {
          final porVentas = b.vendidas30.compareTo(a.vendidas30);
          if (porVentas != 0) return porVentas;
          return (a.ultimoControl ?? DateTime(2000)).compareTo(
            b.ultimoControl ?? DateTime(2000),
          );
        });
  return candidatos.take(cantidad).toList();
}
