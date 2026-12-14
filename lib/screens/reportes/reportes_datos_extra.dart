part of '../reportes_page.dart';

// Datos extra del rediseño móvil de Reportes (mockup 2026-11-21). Se calculan
// en memoria con las mismas listas que _ReportData, sin tocar la base.

/// "$4,1 M" · "$860 mil" · "$86.400": para tarjetas angostas.
String _fmtCompacto(num n) {
  final a = n.abs();
  final signo = n < 0 ? '-' : '';
  if (a >= 1000000) {
    return '$signo\$${(a / 1000000).toStringAsFixed(1).replaceAll('.', ',')} M';
  }
  if (a >= 100000) return '$signo\$${(a / 1000).round()} mil';
  return fmtPesos(n);
}

/// 0.334 → "33%" · 0.0071 → "0,7%"
String _fmtPct(double f) {
  final p = f * 100;
  if (p.abs() < 10 && p != p.roundToDouble()) {
    return '${p.toStringAsFixed(1).replaceAll('.', ',')}%';
  }
  return '${p.round()}%';
}

String _fmtVeces(double x) => '${x.toStringAsFixed(1).replaceAll('.', ',')}×';

const _diasSemanaPlural = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábados', 'domingos'];
const _diasSemana = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];

/// "1 – 21 nov" · "28 oct – 3 nov" · "21 nov". [end] es exclusivo.
String _fmtRango(DateTime start, DateTime end) {
  final ultimo = end.subtract(const Duration(days: 1));
  String dm(DateTime d) => '${d.day} ${_mesesCortos[d.month - 1]}';
  if (ultimo.year == start.year && ultimo.month == start.month && ultimo.day == start.day) {
    return dm(start);
  }
  final anio = ultimo.year != start.year ? ' ${start.year}' : '';
  if (ultimo.year == start.year && ultimo.month == start.month) {
    return '${start.day} – ${dm(ultimo)}';
  }
  return '${dm(start)}$anio – ${dm(ultimo)}';
}

/// Franjas del mapa de horas: arrancan a las 6, 9, 12, 15, 18 y 21 h. Lo de
/// la madrugada (0–6 h) se suma a la última franja.
const _franjasInicio = [6, 9, 12, 15, 18, 21];

int _franjaDe(int hora) {
  if (hora < 6) return _franjasInicio.length - 1;
  for (var i = _franjasInicio.length - 1; i >= 0; i--) {
    if (hora >= _franjasInicio[i]) return i;
  }
  return 0;
}

class _CategoriaGanancia {
  const _CategoriaGanancia(this.categoria, this.ganancia, this.ventas);
  final String categoria;
  final double ganancia;
  final double ventas;
  double get margen => ventas == 0 ? 0 : ganancia / ventas;
}

class _ProductoRanking {
  const _ProductoRanking(this.nombre, this.unidades, this.pesos, this.ganancia);
  final String nombre;
  final double unidades;
  final double pesos;
  final double ganancia;
}

enum _TipoInsight { bueno, aviso }

/// Una frase de "Lo que cambió": [antes] **[resaltado]** [despues].
class _Insight {
  const _Insight(this.tipo, this.icono, this.antes, this.resaltado, this.despues);
  final _TipoInsight tipo;
  final IconData icono;
  final String antes;
  final String resaltado;
  final String despues;
}

class _ReportExtra {
  _ReportExtra({
    required this.dias,
    required this.unidadesPorTicket,
    required this.ventasPrecioLista,
    required this.costoVendido,
    required this.productosSinCosto,
    required this.gananciaPorCategoria,
    required this.ranking,
    required this.seriePrev,
    required this.spark,
    required this.calor,
    required this.insights,
  });

  final int dias;
  final double unidadesPorTicket;
  final double ventasPrecioLista;
  final double costoVendido;
  final int productosSinCosto;
  final List<_CategoriaGanancia> gananciaPorCategoria;
  final List<_ProductoRanking> ranking;

  /// Misma cantidad de barras que `_ReportData.serie`, del período anterior.
  final List<double> seriePrev;

  /// Mini gráfico del héroe: por día si el rango es corto, si no la serie.
  final List<double> spark;

  /// [franja][díaSemana 0=lunes] → monto vendido.
  final List<List<double>> calor;
  final List<_Insight> insights;

  static _ReportExtra compute(
    _Rango rango,
    List<_Venta> ventas,
    List<_Movimiento> movimientos,
    List<_Producto> productos,
  ) {
    final precioPorId = {for (final p in productos) p.id: p.precio};
    final costoPorId = {for (final p in productos) p.id: p.costo};
    final nombrePorId = {for (final p in productos) p.id: p.nombre};
    final categoriaPorId = {for (final p in productos) p.id: p.categoria};

    final anuladas = ventas.where((v) => v.estado == 'anulada').map((v) => v.id).toSet();
    final validas = ventas.where((v) => !anuladas.contains(v.id)).toList();
    final actual = validas.where((v) => rango.contiene(v.creadoEn)).toList();
    final previas = validas.where((v) => rango.contienePrev(v.creadoEn)).toList();
    final totalActual = actual.fold(0.0, (t, v) => t + v.total);
    final totalPrev = previas.fold(0.0, (t, v) => t + v.total);

    final movVenta = movimientos
        .where((m) => m.motivo == 'venta' && (m.ventaId == null || !anuladas.contains(m.ventaId)))
        .toList();
    final movActual = movVenta.where((m) => rango.contiene(m.creadoEn)).toList();
    final movPrev = movVenta.where((m) => rango.contienePrev(m.creadoEn)).toList();

    final dias = rango.end.difference(rango.start).inDays.clamp(1, 100000);
    final unidades = movActual.fold(0.0, (t, m) => t - m.cantidad);

    // --- Ganancia desglosada (mismo criterio de precio/costo actual) ---
    var ventasLista = 0.0;
    var costo = 0.0;
    final sinCosto = <String>{};
    final catGan = <String, double>{};
    final catVen = <String, double>{};
    final porProd = <String, List<double>>{}; // [unidades, pesos, ganancia]
    for (final m in movActual) {
      final u = -m.cantidad;
      final precio = precioPorId[m.productoId] ?? 0;
      final c = costoPorId[m.productoId] ?? 0;
      if (c <= 0) sinCosto.add(m.productoId);
      ventasLista += u * precio;
      costo += u * c;
      final cat = categoriaPorId[m.productoId] ?? 'Otros';
      catGan[cat] = (catGan[cat] ?? 0) + u * (precio - c);
      catVen[cat] = (catVen[cat] ?? 0) + u * precio;
      final acc = porProd.putIfAbsent(m.productoId, () => [0, 0, 0]);
      acc[0] += u;
      acc[1] += u * precio;
      acc[2] += u * (precio - c);
    }
    final gananciaPorCategoria = [
      for (final e in catGan.entries) _CategoriaGanancia(e.key, e.value, catVen[e.key] ?? 0),
    ]..sort((a, b) => b.ganancia.compareTo(a.ganancia));
    final ranking = [
      for (final e in porProd.entries)
        _ProductoRanking(nombrePorId[e.key] ?? 'Producto', e.value[0], e.value[1], e.value[2]),
    ];

    // --- Serie del período anterior, alineada barra por barra ---
    final dur = rango.end.difference(rango.start);
    final serieActual = _construirBuckets(rango, actual);
    final prevBuckets = _construirBuckets(
      _Rango(rango.prevStart, rango.prevEnd, rango.prevStart.subtract(dur), rango.prevStart),
      previas,
    );
    final seriePrev = [
      for (var i = 0; i < serieActual.length; i++) i < prevBuckets.length ? prevBuckets[i].valor : 0.0,
    ];

    // --- Mini gráfico del héroe ---
    final porDia = List<double>.filled(dias, 0);
    for (final v in actual) {
      final i = DateTime(v.creadoEn.year, v.creadoEn.month, v.creadoEn.day).difference(rango.start).inDays;
      if (i >= 0 && i < dias) porDia[i] += v.total;
    }
    final spark = dias <= 62 ? porDia : serieActual.map((b) => b.valor).toList();

    // --- Mapa de horas ---
    final calor = List.generate(_franjasInicio.length, (_) => List<double>.filled(7, 0));
    for (final v in actual) {
      calor[_franjaDe(v.creadoEn.hour)][v.creadoEn.weekday - 1] += v.total;
    }

    // --- "Lo que cambió" (máximo 3, en orden de importancia) ---
    final insights = <_Insight>[];

    // 1) Más vendidos que se quedan sin stock (ritmo de los últimos 30 días).
    final stock = <String, double>{};
    for (final m in movimientos) {
      stock[m.productoId] = (stock[m.productoId] ?? 0) + m.cantidad;
    }
    final hace30 = DateTime.now().subtract(const Duration(days: 30));
    final vendido30 = <String, double>{};
    for (final m in movVenta.where((m) => m.creadoEn.isAfter(hace30))) {
      vendido30[m.productoId] = (vendido30[m.productoId] ?? 0) - m.cantidad;
    }
    final top10 = (vendido30.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .take(10)
        .map((e) => e.key);
    final seAcaban = <String>[];
    for (final id in top10) {
      final porDiaProd = (vendido30[id] ?? 0) / 30;
      final s = stock[id] ?? 0;
      if (porDiaProd > 0 && s > 0 && s / porDiaProd < 5) seAcaban.add(nombrePorId[id] ?? 'Producto');
    }
    if (seAcaban.isNotEmpty) {
      final quien = seAcaban.length == 1
          ? seAcaban.first
          : '${seAcaban.length} de tus más vendidos';
      insights.add(_Insight(_TipoInsight.aviso, Icons.warning_amber_rounded, '', quien,
          seAcaban.length == 1
              ? ' se queda sin stock en menos de 5 días al ritmo actual.'
              : ' se quedan sin stock en menos de 5 días: ${seAcaban.take(3).join(', ')}.'));
    }

    // 2) Caída fuerte de ventas.
    if (totalPrev > 0 && totalActual < totalPrev * 0.85) {
      insights.add(_Insight(_TipoInsight.aviso, Icons.trending_down, 'Vendiste ',
          '${_fmtPct(1 - totalActual / totalPrev)} menos', ' que en el período anterior.'));
    }

    // 3) Mejor día.
    if (totalActual > 0 && dias >= 14) {
      final suma = List<double>.filled(7, 0);
      final cuenta = List<int>.filled(7, 0);
      for (var d = 0; d < dias; d++) {
        final dia = rango.start.add(Duration(days: d));
        if (!dia.isBefore(DateTime.now())) break; // no contar días futuros
        suma[dia.weekday - 1] += porDia[d];
        cuenta[dia.weekday - 1]++;
      }
      final diasTranscurridos = cuenta.fold(0, (t, c) => t + c);
      final promedio = diasTranscurridos == 0 ? 0 : totalActual / diasTranscurridos;
      var mejor = 0;
      var mejorProm = 0.0;
      for (var i = 0; i < 7; i++) {
        final p = cuenta[i] == 0 ? 0.0 : suma[i] / cuenta[i];
        if (p > mejorProm) {
          mejorProm = p;
          mejor = i;
        }
      }
      if (promedio > 0 && mejorProm / promedio >= 1.3) {
        insights.add(_Insight(_TipoInsight.bueno, Icons.trending_up, 'Los ', _diasSemanaPlural[mejor],
            ' son tu mejor día: venden ${_fmtVeces(mejorProm / promedio)} un día promedio.'));
      }
    } else if (totalActual > 0 && dias >= 2) {
      var mejor = 0;
      for (var d = 1; d < dias; d++) {
        if (porDia[d] > porDia[mejor]) mejor = d;
      }
      final dia = rango.start.add(Duration(days: mejor));
      insights.add(_Insight(_TipoInsight.bueno, Icons.trending_up, 'El ',
          '${_diasSemana[dia.weekday - 1]} ${dia.day}', ' fue tu mejor día: ${fmtPesos(porDia[mejor])}.'));
    }

    // 4) Categoría que más creció.
    final catPrev = <String, double>{};
    for (final m in movPrev) {
      final cat = categoriaPorId[m.productoId] ?? 'Otros';
      catPrev[cat] = (catPrev[cat] ?? 0) - m.cantidad * (precioPorId[m.productoId] ?? 0);
    }
    String? mejorCat;
    var mejorCrec = 0.10;
    for (final e in catVen.entries) {
      final antes = catPrev[e.key] ?? 0;
      if (antes <= 0 || ventasLista <= 0 || e.value / ventasLista < 0.10) continue;
      final crec = (e.value - antes) / antes;
      if (crec > mejorCrec) {
        mejorCrec = crec;
        mejorCat = e.key;
      }
    }
    if (mejorCat != null) {
      insights.add(_Insight(_TipoInsight.bueno, Icons.grid_view_rounded, '', mejorCat,
          ' creció ${_fmtPct(mejorCrec)} y ya es ${_fmtPct(catVen[mejorCat]! / ventasLista)} de lo que vendés.'));
    }

    return _ReportExtra(
      dias: dias,
      unidadesPorTicket: actual.isEmpty ? 0 : unidades / actual.length,
      ventasPrecioLista: ventasLista,
      costoVendido: costo,
      productosSinCosto: sinCosto.length,
      gananciaPorCategoria: gananciaPorCategoria,
      ranking: ranking,
      seriePrev: seriePrev,
      spark: spark,
      calor: calor,
      insights: insights.take(3).toList(),
    );
  }
}
