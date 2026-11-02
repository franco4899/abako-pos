import 'package:sqlite3/common.dart';
import 'package:uuid/uuid.dart';

import '../../db.dart';
import '../../utils/formato.dart';
import '../control_stock/control_stock_datos.dart'
    show depositoPrincipal, usuarioActual;
import '../historial/historial_comun.dart';
import '../vencimientos/vencimientos_datos.dart';

/// Órdenes de compra (migraciones 11, 14 y 17). La orden se guarda en la
/// base desde el primer cambio, como 'borrador': antes vivía solo en la
/// pantalla y se perdía al salir.
///
/// estado: 'borrador' → 'pendiente' (pedido confirmado) → 'recibida', o
/// 'cancelada'. Mientras no se recibió, los renglones se corrigen.

const _uuid = Uuid();

String nuevoId() => _uuid.v4();

const qOrdenes = '''
SELECT o.id, o.proveedor, o.estado, o.notas, o.creado_por, o.recibida_en,
       o.recibida_por, o.creado_en,
  (SELECT COUNT(*) FROM orden_compra_items i WHERE i.orden_id = o.id) AS items,
  (SELECT COALESCE(SUM(CAST(i.cantidad AS REAL) * COALESCE(CAST(i.costo_unitario AS REAL), 0)), 0)
     FROM orden_compra_items i WHERE i.orden_id = o.id) AS total
FROM ordenes_compra o
ORDER BY o.creado_en DESC
''';

const qOrden = '''
SELECT id, proveedor, estado, notas, creado_por, recibida_en, recibida_por,
       creado_en, 0 AS items, 0 AS total
FROM ordenes_compra WHERE id = ?
''';

const qLineas = '''
SELECT i.id, i.producto_id, i.cantidad, i.costo_unitario, i.creado_en,
       p.nombre, p.sku, p.costo AS costo_actual, p.controla_vencimiento
FROM orden_compra_items i
JOIN productos p ON p.id = i.producto_id
WHERE i.orden_id = ?
ORDER BY i.creado_en, i.id
''';

/// Productos activos con lo necesario para sugerir qué pedir: stock, lo
/// vendido en 30 días y a quién y a cuánto se compró la última vez.
/// Parámetro: desde (30 días atrás).
const qProductosCompra = '''
SELECT p.id, p.nombre, p.sku, p.costo, p.stock_minimo, p.controla_vencimiento,
  COALESCE((SELECT SUM(CAST(m.cantidad AS REAL)) FROM movimientos_stock m
            WHERE m.producto_id = p.id), 0) AS stock,
  COALESCE((SELECT SUM(-CAST(m.cantidad AS REAL)) FROM movimientos_stock m
            WHERE m.producto_id = p.id AND m.motivo IN ('venta', 'anulacion')
              AND m.creado_en >= ?), 0) AS vendidas,
  (SELECT LOWER(TRIM(o.proveedor)) FROM orden_compra_items i
     JOIN ordenes_compra o ON o.id = i.orden_id
    WHERE i.producto_id = p.id AND o.estado = 'recibida'
      AND TRIM(COALESCE(o.proveedor, '')) <> ''
    ORDER BY o.creado_en DESC LIMIT 1) AS ultimo_proveedor,
  (SELECT CAST(i.costo_unitario AS REAL) FROM orden_compra_items i
     JOIN ordenes_compra o ON o.id = i.orden_id
    WHERE i.producto_id = p.id AND o.estado = 'recibida'
      AND i.costo_unitario IS NOT NULL
    ORDER BY o.creado_en DESC LIMIT 1) AS ultimo_costo
FROM productos p
WHERE COALESCE(p.activo, 'true') NOT IN ('false', '0', 'f')
ORDER BY p.nombre
''';

class OrdenCompra {
  OrdenCompra({
    required this.id,
    required this.proveedor,
    required this.estado,
    required this.notas,
    required this.creadoPor,
    required this.recibidaEn,
    required this.recibidaPor,
    required this.creadoEn,
    required this.items,
    required this.total,
  });
  final String id;
  final String? proveedor;
  final String estado;
  final String? notas;
  final String? creadoPor;
  final DateTime? recibidaEn;
  final String? recibidaPor;
  final DateTime creadoEn;
  final int items;
  final double total;

  bool get esBorrador => estado == 'borrador';
  bool get esPendiente => estado == 'pendiente';
  bool get editable => esBorrador || esPendiente;
  String get proveedorTexto =>
      (proveedor ?? '').trim().isEmpty ? 'Sin proveedor' : proveedor!.trim();
  int get diasEsperando =>
      soloDia(DateTime.now()).difference(soloDia(creadoEn)).inDays;

  static OrdenCompra fromRow(Row r) => OrdenCompra(
    id: r['id'] as String,
    proveedor: r['proveedor'] as String?,
    estado: (r['estado'] as String?) ?? 'pendiente',
    notas: r['notas'] as String?,
    creadoPor: r['creado_por'] as String?,
    recibidaEn: r['recibida_en'] == null
        ? null
        : fechaLocal(r['recibida_en'] as String),
    recibidaPor: r['recibida_por'] as String?,
    creadoEn: fechaLocal(r['creado_en'] as String),
    items: (r['items'] as num?)?.toInt() ?? 0,
    total: aDouble(r['total']) ?? 0,
  );
}

class LineaOrden {
  LineaOrden({
    required this.id,
    required this.productoId,
    required this.nombre,
    required this.sku,
    required this.cantidad,
    required this.costo,
    required this.costoActual,
    required this.controlaVence,
  });
  final String id;
  final String productoId;
  final String nombre;
  final String? sku;
  final double cantidad;
  // Costo unitario de esta compra (puede diferir del cargado en el producto).
  final double costo;
  final double costoActual;
  final bool controlaVence;

  double get subtotal => cantidad * costo;

  static LineaOrden fromRow(Row r) => LineaOrden(
    id: r['id'] as String,
    productoId: r['producto_id'] as String,
    nombre: r['nombre'] as String,
    sku: r['sku'] as String?,
    cantidad: aDouble(r['cantidad']) ?? 0,
    costo: aDouble(r['costo_unitario']) ?? aDouble(r['costo_actual']) ?? 0,
    costoActual: aDouble(r['costo_actual']) ?? 0,
    controlaVence: asBool(r['controla_vencimiento']),
  );
}

class ProductoCompra {
  ProductoCompra({
    required this.id,
    required this.nombre,
    required this.sku,
    required this.costo,
    required this.stockMinimo,
    required this.stock,
    required this.vendidas30,
    required this.ultimoProveedor,
    required this.ultimoCosto,
  });
  final String id;
  final String nombre;
  final String? sku;
  final double costo;
  final double stockMinimo;
  final double stock;
  final double vendidas30;
  final String? ultimoProveedor;
  final double? ultimoCosto;

  double get porSemana => vendidas30 / 30 * 7;

  /// Costo para una compra nueva: el de la última compra, si no el cargado.
  double get costoSugerido => (ultimoCosto ?? 0) > 0 ? ultimoCosto! : costo;

  /// Cuánto pedir para cubrir [semanas] de ventas, sin bajar del mínimo.
  /// 0 = no hace falta.
  double sugerido(int semanas) {
    final objetivo = (porSemana * semanas).ceilToDouble();
    final meta = objetivo > stockMinimo ? objetivo : stockMinimo;
    final falta = meta - (stock < 0 ? 0 : stock);
    if (falta > 0) return falta.ceilToDouble();
    return stock <= 0 && (vendidas30 > 0 || stockMinimo > 0) ? 1 : 0;
  }

  bool coincide(String texto) {
    final palabras = normalizar(texto).split(RegExp(r'\s+'))
      ..removeWhere((p) => p.isEmpty);
    if (palabras.isEmpty) return false;
    final n = normalizar(nombre);
    final s = sku?.toLowerCase() ?? '';
    return palabras.every((p) => n.contains(p) || s.contains(p));
  }

  static ProductoCompra fromRow(Row r) => ProductoCompra(
    id: r['id'] as String,
    nombre: r['nombre'] as String,
    sku: r['sku'] as String?,
    costo: aDouble(r['costo']) ?? 0,
    stockMinimo: aDouble(r['stock_minimo']) ?? 0,
    stock: aDouble(r['stock']) ?? 0,
    vendidas30: aDouble(r['vendidas']) ?? 0,
    ultimoProveedor: r['ultimo_proveedor'] as String?,
    ultimoCosto: aDouble(r['ultimo_costo']),
  );
}

String _clave(String s) => s.trim().toLowerCase();

/// Proveedores ya usados, sin repetir por mayúsculas ("El portal" y
/// "el Portal" son el mismo); de cada uno queda la forma más usada.
List<({String nombre, int ordenes})> proveedoresDe(
  Iterable<OrdenCompra> ordenes,
) {
  final porClave = <String, Map<String, int>>{};
  for (final o in ordenes) {
    final p = (o.proveedor ?? '').trim();
    if (p.isEmpty) continue;
    (porClave[_clave(p)] ??= {}).update(p, (n) => n + 1, ifAbsent: () => 1);
  }
  final lista = [
    for (final formas in porClave.values)
      (
        nombre:
            (formas.entries.toList()
                  ..sort((a, b) => b.value.compareTo(a.value)))
                .first
                .key,
        ordenes: formas.values.fold(0, (t, n) => t + n),
      ),
  ]..sort((a, b) => b.ordenes.compareTo(a.ordenes));
  return lista;
}

/// Lo que conviene pedir: si hay proveedor y tiene historial, solo lo que se
/// le compró a él; si no, todo lo que se está acabando.
List<({ProductoCompra producto, double cantidad})> sugeridosPara(
  List<ProductoCompra> productos,
  String? proveedor,
  int semanas,
) {
  final clave = proveedor == null ? '' : _clave(proveedor);
  final delProveedor = clave.isEmpty
      ? const <ProductoCompra>[]
      : productos.where((p) => p.ultimoProveedor == clave).toList();
  final base = delProveedor.isNotEmpty ? delProveedor : productos;
  final lista = [
    for (final p in base)
      if (p.sugerido(semanas) > 0) (producto: p, cantidad: p.sugerido(semanas)),
  ]..sort((a, b) => b.producto.vendidas30.compareTo(a.producto.vendidas30));
  return lista;
}

/// Crea la orden si todavía no existe (la pantalla genera el id al abrir,
/// pero la fila recién se guarda con el primer cambio).
Future<void> asegurarOrden(String id, {String? proveedor}) async {
  final existe = await db.getOptional(
    'SELECT id FROM ordenes_compra WHERE id = ?',
    [id],
  );
  if (existe != null) return;
  await db.execute(
    '''INSERT INTO ordenes_compra (id, proveedor, estado, creado_por, creado_en)
       VALUES (?, ?, 'borrador', ?, ?)''',
    [
      id,
      (proveedor ?? '').trim().isEmpty ? null : proveedor!.trim(),
      usuarioActual,
      DateTime.now().toIso8601String(),
    ],
  );
}

Future<void> cambiarProveedor(String ordenId, String proveedor) async {
  await asegurarOrden(ordenId, proveedor: proveedor);
  await db.execute('UPDATE ordenes_compra SET proveedor = ? WHERE id = ?', [
    proveedor.trim().isEmpty ? null : proveedor.trim(),
    ordenId,
  ]);
}

/// Suma [cantidad] del producto a la orden (si ya estaba, se acumula).
Future<void> agregarLinea(
  String ordenId,
  ProductoCompra p,
  double cantidad,
) async {
  await asegurarOrden(ordenId);
  final existente = await db.getOptional(
    'SELECT id, cantidad FROM orden_compra_items WHERE orden_id = ? AND producto_id = ?',
    [ordenId, p.id],
  );
  if (existente != null) {
    await db.execute(
      'UPDATE orden_compra_items SET cantidad = ? WHERE id = ?',
      [(aDouble(existente['cantidad']) ?? 0) + cantidad, existente['id']],
    );
    return;
  }
  await db.execute(
    '''INSERT INTO orden_compra_items (id, orden_id, producto_id, cantidad, costo_unitario, creado_en)
       VALUES (?, ?, ?, ?, ?, ?)''',
    [
      _uuid.v4(),
      ordenId,
      p.id,
      cantidad,
      p.costoSugerido,
      DateTime.now().toIso8601String(),
    ],
  );
}

Future<void> cambiarCantidad(String lineaId, double cantidad) => db.execute(
  'UPDATE orden_compra_items SET cantidad = ? WHERE id = ?',
  [cantidad, lineaId],
);

Future<void> cambiarCosto(String lineaId, double costo) => db.execute(
  'UPDATE orden_compra_items SET costo_unitario = ? WHERE id = ?',
  [costo, lineaId],
);

Future<void> quitarLinea(String lineaId) =>
    db.execute('DELETE FROM orden_compra_items WHERE id = ?', [lineaId]);

Future<void> confirmarPedido(String ordenId) => db.execute(
  "UPDATE ordenes_compra SET estado = 'pendiente' WHERE id = ? AND estado = 'borrador'",
  [ordenId],
);

Future<void> cancelarOrden(String ordenId) => db.execute(
  "UPDATE ordenes_compra SET estado = 'cancelada' WHERE id = ?",
  [ordenId],
);

/// Borra un borrador con sus renglones.
Future<void> descartarBorrador(String ordenId) async {
  await db.writeTransaction((tx) async {
    await tx.execute('DELETE FROM orden_compra_items WHERE orden_id = ?', [
      ordenId,
    ]);
    await tx.execute(
      "DELETE FROM ordenes_compra WHERE id = ? AND estado = 'borrador'",
      [ordenId],
    );
  });
}

/// Se pueden eliminar las órdenes que nunca movieron stock. Las recibidas no:
/// el stock que sumaron las referencia (y son el historial de compras).
bool sePuedeEliminar(OrdenCompra o) => o.estado != 'recibida';

/// Borra una orden (borrador, pendiente o cancelada) con sus renglones.
Future<void> eliminarOrden(String ordenId) async {
  await db.writeTransaction((tx) async {
    await tx.execute('DELETE FROM orden_compra_items WHERE orden_id = ?', [
      ordenId,
    ]);
    await tx.execute(
      "DELETE FROM ordenes_compra WHERE id = ? AND estado <> 'recibida'",
      [ordenId],
    );
  });
}

/// Pasados estos días, las canceladas y los borradores se borran solos y las
/// recibidas dejan de mostrarse en la lista (siguen guardadas).
const diasOrdenesViejas = 60;

/// Borra canceladas y borradores de más de [diasOrdenesViejas] días. Se
/// llama al abrir la lista de órdenes.
Future<int> limpiarOrdenesViejas() async {
  final limite = DateTime.now().subtract(
    const Duration(days: diasOrdenesViejas),
  );
  final viejas = await db.getAll(
    '''SELECT id FROM ordenes_compra
       WHERE estado IN ('cancelada', 'borrador') AND creado_en < ?''',
    [isoDia(limite)],
  );
  for (final r in viejas) {
    await eliminarOrden(r['id'] as String);
  }
  return viejas.length;
}

/// Al salir del editor: un borrador sin productos ni proveedor no sirve.
Future<void> limpiarBorradorVacio(String ordenId) async {
  final o = await db.getOptional(
    '''SELECT o.estado, o.proveedor,
         (SELECT COUNT(*) FROM orden_compra_items i WHERE i.orden_id = o.id) AS n
       FROM ordenes_compra o WHERE o.id = ?''',
    [ordenId],
  );
  if (o == null || o['estado'] != 'borrador') return;
  if ((o['n'] as num) == 0 && ((o['proveedor'] as String?) ?? '').isEmpty) {
    await descartarBorrador(ordenId);
  }
}

/// Una orden nueva (borrador) con los mismos productos y cantidades.
Future<String> repetirPedido(OrdenCompra orden, List<LineaOrden> lineas) async {
  final id = _uuid.v4();
  final ahora = DateTime.now().toIso8601String();
  await db.writeTransaction((tx) async {
    await tx.execute(
      '''INSERT INTO ordenes_compra (id, proveedor, estado, creado_por, creado_en)
         VALUES (?, ?, 'borrador', ?, ?)''',
      [id, orden.proveedor, usuarioActual, ahora],
    );
    for (final l in lineas) {
      await tx.execute(
        '''INSERT INTO orden_compra_items (id, orden_id, producto_id, cantidad, costo_unitario, creado_en)
           VALUES (?, ?, ?, ?, ?, ?)''',
        [_uuid.v4(), id, l.productoId, l.cantidad, l.costo, ahora],
      );
    }
  });
  return id;
}

/// Lo que llegó de un renglón al recibir.
class Recepcion {
  Recepcion(this.linea) : llego = linea.cantidad, costo = linea.costo;
  final LineaOrden linea;
  double llego;
  double costo;
  DateTime? vence;

  double get falta => linea.cantidad - llego;
}

/// Recibe la orden: suma al stock lo que llegó, anota lotes con
/// vencimiento, corrige cantidades y costos de la orden a lo recibido,
/// actualiza el costo de los productos (si se pidió) y lo que faltó queda
/// en una orden pendiente nueva. Devuelve el id de esa orden, si hubo.
Future<String?> recibirOrden({
  required OrdenCompra orden,
  required List<Recepcion> recepcion,
  required bool actualizarCostos,
}) async {
  final deposito = await depositoPrincipal();
  if (deposito == null) {
    throw Exception('No hay ningún depósito configurado todavía.');
  }
  final ahora = DateTime.now().toIso8601String();
  final usuario = usuarioActual;
  final faltantes = recepcion.where((r) => r.falta > 0.0001).toList();
  final idFaltante = faltantes.isEmpty ? null : _uuid.v4();

  await db.writeTransaction((tx) async {
    for (final r in recepcion) {
      final l = r.linea;
      // Los renglones se corrigen ANTES de marcar la orden recibida: después
      // quedan fijos (policy de la migración 17).
      if (r.llego <= 0.0001) {
        await tx.execute('DELETE FROM orden_compra_items WHERE id = ?', [l.id]);
        continue;
      }
      if (r.llego != l.cantidad || r.costo != l.costo) {
        await tx.execute(
          'UPDATE orden_compra_items SET cantidad = ?, costo_unitario = ? WHERE id = ?',
          [r.llego, r.costo, l.id],
        );
      }
      await tx.execute(
        '''INSERT INTO movimientos_stock (id, producto_id, deposito_id, cantidad, motivo, orden_id, creado_por, creado_en)
           VALUES (?, ?, ?, ?, 'compra', ?, ?, ?)''',
        [_uuid.v4(), l.productoId, deposito, r.llego, orden.id, usuario, ahora],
      );
      if (r.vence != null) {
        await tx.execute(
          sqlInsertLote,
          paramsLote(
            productoId: l.productoId,
            depositoId: deposito,
            cantidad: r.llego,
            venceEn: r.vence!,
            origen: 'compra',
            ordenId: orden.id,
            ahora: ahora,
          ),
        );
      }
      if (actualizarCostos && r.costo > 0 && r.costo != l.costoActual) {
        await tx.execute('UPDATE productos SET costo = ? WHERE id = ?', [
          r.costo,
          l.productoId,
        ]);
      }
    }
    await tx.execute(
      "UPDATE ordenes_compra SET estado = 'recibida', recibida_en = ?, recibida_por = ? WHERE id = ?",
      [ahora, usuario, orden.id],
    );
    if (idFaltante != null) {
      await tx.execute(
        '''INSERT INTO ordenes_compra (id, proveedor, estado, notas, creado_por, creado_en)
           VALUES (?, ?, 'pendiente', ?, ?, ?)''',
        [
          idFaltante,
          orden.proveedor,
          'Lo que faltó de la orden del ${fmtDiaMes(orden.creadoEn)}',
          usuario,
          ahora,
        ],
      );
      for (final r in faltantes) {
        await tx.execute(
          '''INSERT INTO orden_compra_items (id, orden_id, producto_id, cantidad, costo_unitario, creado_en)
             VALUES (?, ?, ?, ?, ?, ?)''',
          [_uuid.v4(), idFaltante, r.linea.productoId, r.falta, r.costo, ahora],
        );
      }
    }
  });
  return idFaltante;
}

/// El pedido como texto, para pegar en WhatsApp.
String textoPedido(String? proveedor, List<LineaOrden> lineas) {
  final buf = StringBuffer('Pedido');
  if ((proveedor ?? '').trim().isNotEmpty) {
    buf.write(' para ${proveedor!.trim()}');
  }
  buf.writeln();
  buf.writeln();
  for (final l in lineas) {
    buf.writeln('• ${fmtCant(l.cantidad)} × ${l.nombre}');
  }
  buf.writeln();
  buf.write('Gracias!');
  return buf.toString();
}
