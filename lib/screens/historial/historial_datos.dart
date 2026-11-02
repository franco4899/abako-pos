import 'package:sqlite3/common.dart';

import '../../utils/formato.dart';
import 'historial_comun.dart';

/// Datos del historial de ventas: las ventas de un período con sus productos
/// y pagos, la búsqueda (producto, monto u hora) y el resumen de lo filtrado.

// Las fechas guardadas empiezan siempre con "AAAA-MM-DD", así que el período
// se filtra comparando texto (mismo criterio que Inicio).
const qVentasPeriodo =
    'SELECT id, deposito_id, total, estado, creado_en FROM ventas WHERE creado_en >= ? AND creado_en < ?';
const qLineasPeriodo = '''
SELECT m.venta_id, m.producto_id, SUM(CAST(m.cantidad AS REAL)) AS cantidad, p.nombre, p.precio
FROM movimientos_stock m LEFT JOIN productos p ON p.id = m.producto_id
WHERE m.motivo = 'venta' AND m.venta_id IN (SELECT id FROM ventas WHERE creado_en >= ? AND creado_en < ?)
GROUP BY m.venta_id, m.producto_id''';
const qPagosPeriodo = '''
SELECT venta_id, metodo, monto, efectivo_recibido, vuelto FROM pagos_venta
WHERE venta_id IN (SELECT id FROM ventas WHERE creado_en >= ? AND creado_en < ?)''';

/// Productos con stock y unidades vendidas (las anuladas se descuentan solas:
/// el movimiento 'anulacion' devuelve lo que sacó la 'venta').
const qProductosBusqueda = '''
SELECT p.id, p.nombre, p.sku, p.categoria, p.activo, s.stock, s.vendidas
FROM productos p LEFT JOIN (
  SELECT producto_id,
         SUM(CAST(cantidad AS REAL)) AS stock,
         SUM(CASE WHEN motivo IN ('venta', 'anulacion') THEN -CAST(cantidad AS REAL) ELSE 0 END) AS vendidas
  FROM movimientos_stock GROUP BY producto_id
) s ON s.producto_id = p.id''';

class LineaTicket {
  const LineaTicket({
    required this.productoId,
    required this.nombre,
    required this.cantidad,
    this.precioActual,
  });
  final String productoId;
  final String nombre;
  final double cantidad;
  final double? precioActual;

  static LineaTicket fromRow(Row r) => LineaTicket(
    productoId: r['producto_id'] as String,
    nombre: (r['nombre'] as String?) ?? 'Producto borrado',
    // El movimiento de venta es negativo (sale stock).
    cantidad: -(aDouble(r['cantidad']) ?? 0),
    precioActual: aDouble(r['precio']),
  );
}

class PagoTicket {
  const PagoTicket({
    required this.metodo,
    required this.monto,
    this.recibido,
    this.vuelto,
  });
  final String metodo;
  final double monto;
  final double? recibido;
  final double? vuelto;

  static PagoTicket fromRow(Row r) => PagoTicket(
    metodo: r['metodo'] as String,
    monto: aDouble(r['monto']) ?? 0,
    recibido: aDouble(r['efectivo_recibido']),
    vuelto: aDouble(r['vuelto']),
  );
}

/// Los precios no se guardan por venta (todavía): se muestran los actuales
/// solo si coinciden con el total cobrado, si no se mostraría algo falso.
bool preciosCuadran(List<LineaTicket> lineas, double total) {
  if (lineas.isEmpty || lineas.any((l) => l.precioActual == null)) return false;
  final suma = lineas.fold(0.0, (t, l) => t + l.cantidad * l.precioActual!);
  return (suma - total).abs() < 1;
}

String metodoDe(List<PagoTicket> pagos) {
  final metodos = pagos.map((p) => p.metodo).toSet();
  if (metodos.isEmpty) return 'Sin pago';
  return metodos.length == 1 ? metodos.first : 'Mixto';
}

class VentaHist {
  VentaHist({
    required this.id,
    required this.total,
    required this.estado,
    required this.creadoEn,
    required this.lineas,
    required this.pagos,
  }) : _buscable = normalizar(lineas.map((l) => l.nombre).join(' · '));

  final String id;
  final double total;
  final String estado;
  final DateTime creadoEn;
  final List<LineaTicket> lineas;
  final List<PagoTicket> pagos;
  final String _buscable;

  bool get anulada => estado == 'anulada';
  String get metodo => metodoDe(pagos);

  /// "Huggies Jumbo XXG ×2" · "Toallitas húmedas y 1 más"
  String get resumen {
    if (lineas.isEmpty) return 'Sin productos';
    final l = lineas.first;
    final base = l.cantidad == 1
        ? l.nombre
        : '${l.nombre} ×${fmtCant(l.cantidad)}';
    return lineas.length == 1 ? base : '$base y ${lineas.length - 1} más';
  }

  bool incluyeTexto(List<String> palabras) =>
      palabras.every(_buscable.contains);
}

List<VentaHist> armarVentas(
  ResultSet ventas,
  ResultSet lineas,
  ResultSet pagos,
) {
  final lineasPorVenta = <String, List<LineaTicket>>{};
  for (final r in lineas) {
    final l = LineaTicket.fromRow(r);
    if (l.cantidad <= 0) continue;
    lineasPorVenta.putIfAbsent(r['venta_id'] as String, () => []).add(l);
  }
  final pagosPorVenta = <String, List<PagoTicket>>{};
  for (final r in pagos) {
    pagosPorVenta
        .putIfAbsent(r['venta_id'] as String, () => [])
        .add(PagoTicket.fromRow(r));
  }
  final lista = [
    for (final r in ventas)
      VentaHist(
        id: r['id'] as String,
        total: aDouble(r['total']) ?? 0,
        estado: (r['estado'] as String?) ?? 'completada',
        creadoEn: fechaLocal(r['creado_en'] as String),
        lineas: lineasPorVenta[r['id']] ?? const [],
        pagos: pagosPorVenta[r['id']] ?? const [],
      ),
  ]..sort((a, b) => b.creadoEn.compareTo(a.creadoEn));
  return lista;
}

// ---------------------------------------------------------------- período

enum TipoPeriodo { hoy, ayer, semana, mes, todo, rango }

class Periodo {
  const Periodo(this.tipo, {this.rangoDesde, this.rangoHasta});
  final TipoPeriodo tipo;
  final DateTime? rangoDesde;
  final DateTime? rangoHasta; // inclusive (el último día elegido)

  /// [desde, hasta) en días locales; null = sin límite.
  (DateTime?, DateTime?) limites(DateTime ahora) {
    final hoy = soloDia(ahora);
    return switch (tipo) {
      TipoPeriodo.hoy => (hoy, soloDia(hoy, 1)),
      TipoPeriodo.ayer => (soloDia(hoy, -1), hoy),
      TipoPeriodo.semana => (soloDia(hoy, -6), soloDia(hoy, 1)),
      TipoPeriodo.mes => (DateTime(hoy.year, hoy.month), soloDia(hoy, 1)),
      TipoPeriodo.todo => (null, null),
      TipoPeriodo.rango => (soloDia(rangoDesde!), soloDia(rangoHasta!, 1)),
    };
  }

  List<Object> parametros(DateTime ahora) {
    final (desde, hasta) = limites(ahora);
    return [
      desde == null ? '0000' : isoDia(desde),
      hasta == null ? '9999' : isoDia(hasta),
    ];
  }

  String titulo(DateTime ahora) {
    final (desde, hasta) = limites(ahora);
    return switch (tipo) {
      TipoPeriodo.hoy => 'Hoy, ${fmtDiaCorto(ahora).toLowerCase()}',
      TipoPeriodo.ayer => 'Ayer, ${fmtDiaCorto(desde!).toLowerCase()}',
      TipoPeriodo.semana =>
        'Últimos 7 días · ${fmtDiaMes(desde!)} al ${fmtDiaMes(ahora)}',
      TipoPeriodo.mes =>
        'Este mes · ${fmtDiaMes(desde!)} al ${fmtDiaMes(ahora)}',
      TipoPeriodo.todo => 'Todas las ventas',
      TipoPeriodo.rango =>
        mismoDia(desde!, soloDia(hasta!, -1))
            ? fmtDiaCorto(desde)
            : 'Del ${fmtDiaMes(desde)} al ${fmtDiaMes(soloDia(hasta, -1))}',
    };
  }

  @override
  bool operator ==(Object other) =>
      other is Periodo &&
      other.tipo == tipo &&
      other.rangoDesde == rangoDesde &&
      other.rangoHasta == rangoHasta;

  @override
  int get hashCode => Object.hash(tipo, rangoDesde, rangoHasta);
}

// ---------------------------------------------------------------- búsqueda

enum TipoBusqueda { vacia, hora, monto, texto }

/// Interpreta lo escrito: "13:24" (hora), "19.500" o "$19500" (monto, también
/// busca en nombres: "30" encuentra "x30"), o texto (productos).
class Busqueda {
  Busqueda(String texto) : crudo = texto.trim() {
    final t = crudo.replaceAll(r'$', '').replaceAll(' ', '');
    if (crudo.isEmpty) {
      tipo = TipoBusqueda.vacia;
    } else if (RegExp(r'^\d{1,2}:\d{0,2}$').hasMatch(t)) {
      tipo = TipoBusqueda.hora;
      final partes = t.split(':');
      valor = '${partes[0].padLeft(2, '0')}:${partes[1]}';
    } else if (RegExp(r'^\d[\d.,]*$').hasMatch(t)) {
      tipo = TipoBusqueda.monto;
      valor = t.replaceAll(RegExp(r'[.,]'), '');
    } else {
      tipo = TipoBusqueda.texto;
      valor = '';
    }
    palabras = normalizar(
      crudo,
    ).split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  }

  final String crudo;
  late final TipoBusqueda tipo;
  late final String valor;
  late final List<String> palabras;

  bool get vacia => tipo == TipoBusqueda.vacia;
  bool get buscaProductos =>
      tipo == TipoBusqueda.texto || tipo == TipoBusqueda.monto;

  bool coincide(VentaHist v) => switch (tipo) {
    TipoBusqueda.vacia => true,
    TipoBusqueda.hora => fmtHora(v.creadoEn).startsWith(valor),
    TipoBusqueda.monto =>
      v.total.round().toString().startsWith(valor) || v.incluyeTexto(palabras),
    TipoBusqueda.texto => v.incluyeTexto(palabras),
  };
}

class ProductoBuscado {
  const ProductoBuscado({
    required this.id,
    required this.nombre,
    required this.categoria,
    required this.stock,
    required this.vendidas,
    required this.activo,
    this.sku,
  });
  final String id;
  final String nombre;
  final String? categoria;
  final String? sku;
  final double stock;
  final double vendidas;
  final bool activo;

  static ProductoBuscado fromRow(Row r) => ProductoBuscado(
    id: r['id'] as String,
    nombre: (r['nombre'] as String?) ?? '',
    categoria: r['categoria'] as String?,
    sku: r['sku'] as String?,
    stock: aDouble(r['stock']) ?? 0,
    vendidas: aDouble(r['vendidas']) ?? 0,
    activo: r['activo'] == null || asBool(r['activo']),
  );
}

/// Productos que coinciden con lo escrito (o con el código, si es un sku),
/// los más vendidos primero. Los dados de baja solo si alguna vez se vendieron.
List<ProductoBuscado> productosQueCoinciden(
  List<ProductoBuscado> todos,
  Busqueda b, {
  int max = 4,
}) {
  if (!b.buscaProductos || b.crudo.length < 2) return const [];
  final porCodigo = todos
      .where((p) => p.sku != null && p.sku == b.crudo)
      .toList();
  if (porCodigo.isNotEmpty) return porCodigo;
  final lista = todos.where((p) {
    if (!p.activo && p.vendidas <= 0) return false;
    final n = normalizar(p.nombre);
    return b.palabras.every(n.contains);
  }).toList()..sort((a, c) => c.vendidas.compareTo(a.vendidas));
  return lista.take(max).toList();
}

// ---------------------------------------------------------------- resumen

class ResumenVentas {
  ResumenVentas(List<VentaHist> ventas) {
    for (final v in ventas) {
      if (v.anulada) {
        anuladas++;
        totalAnuladas += v.total;
        continue;
      }
      cantidad++;
      total += v.total;
      for (final p in v.pagos) {
        porMetodo[p.metodo] = (porMetodo[p.metodo] ?? 0) + p.monto;
      }
    }
  }

  int cantidad = 0;
  double total = 0;
  int anuladas = 0;
  double totalAnuladas = 0;
  final porMetodo = <String, double>{};

  double get promedio => cantidad == 0 ? 0 : total / cantidad;

  /// Medios de pago ordenados de mayor a menor.
  List<MapEntry<String, double>> get metodos =>
      porMetodo.entries.where((e) => e.value > 0).toList()
        ..sort((a, b) => b.value.compareTo(a.value));
}

/// Un día de la lista, con su subtotal.
class DiaVentas {
  DiaVentas(this.dia, this.ventas) : resumen = ResumenVentas(ventas);
  final DateTime dia;
  final List<VentaHist> ventas;
  final ResumenVentas resumen;

  String titulo(DateTime ahora) {
    final nombre = diasSemana[dia.weekday - 1].toUpperCase();
    final fecha = fmtDiaMes(dia);
    if (mismoDia(dia, ahora)) return 'HOY · $nombre $fecha';
    if (mismoDia(dia, soloDia(ahora, -1))) return 'AYER · $nombre $fecha';
    return '$nombre $fecha';
  }

  String get subtitulo {
    final r = resumen;
    final base =
        '${r.cantidad} ${r.cantidad == 1 ? 'venta' : 'ventas'} · ${fmtPesos(r.total)}';
    if (r.anuladas == 0) return base;
    return '$base · ${r.anuladas} ${r.anuladas == 1 ? 'anulada' : 'anuladas'}';
  }
}

List<DiaVentas> agruparPorDia(List<VentaHist> ventas) {
  final dias = <DiaVentas>[];
  var actual = <VentaHist>[];
  DateTime? dia;
  for (final v in ventas) {
    final d = soloDia(v.creadoEn);
    if (dia != null && d != dia) {
      dias.add(DiaVentas(dia, actual));
      actual = [];
    }
    dia = d;
    actual.add(v);
  }
  if (dia != null) dias.add(DiaVentas(dia, actual));
  return dias;
}
