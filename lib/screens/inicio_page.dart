import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/common.dart' hide Row;
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../db.dart';
import '../shell/navegacion.dart';
import '../theme/abako_colors.dart';
import '../utils/formato.dart';
import '../utils/product_avatar.dart';
import 'caja_page.dart';
import 'historial_ventas_page.dart';
import 'revision_page.dart';
import 'venta_detalle_page.dart';
import 'vencimientos/vencimientos_page.dart';

// Rediseño de Inicio (2026-11-01, mockup en claude.ai/artifact/TnzTSqLkHAUYFNruzeSfQ5):
// un número protagonista ("Vendido hoy") comparado contra el mismo día de la
// semana pasada HASTA LA MISMA HORA — antes se comparaba el día en curso
// contra ayer completo y todo salía en rojo.

const _diasSemana = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
const _diasCortos = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
const _meses = [
  'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
  'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
];

String _fmtFecha(DateTime d) {
  final s = '${_diasSemana[d.weekday - 1]} ${d.day} de ${_meses[d.month - 1]}';
  return s[0].toUpperCase() + s.substring(1);
}

String _fmtDiaMes(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

String _fmtHora(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String _fmtQty(double n) =>
    n == n.roundToDouble() ? n.round().toString() : n.toStringAsFixed(2);

bool _asBool(dynamic v) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  final s = '$v'.toLowerCase();
  return s == 'true' || s == '1' || s == 't';
}

bool _mismoDia(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

DateTime _dia(DateTime d, [int sumarDias = 0]) => DateTime(d.year, d.month, d.day + sumarDias);

// ---------------------------------------------------------------------------
// Consultas. Las que tienen fecha traen solo los últimos 56 días (lo máximo
// que usa la comparación de "4 semanas" contra las 4 anteriores) en vez de
// toda la historia; el stock se suma en SQLite.
// ---------------------------------------------------------------------------

const _diasConsultados = 56;

const _ventasQuery = 'SELECT id, total, estado, creado_en FROM ventas WHERE creado_en >= ?';
const _movimientosQuery = "SELECT producto_id, cantidad, venta_id, creado_en FROM movimientos_stock "
    "WHERE motivo = 'venta' AND creado_en >= ?";
const _pagosQuery = 'SELECT venta_id, metodo, monto, creado_en FROM pagos_venta WHERE creado_en >= ?';
const _stockQuery =
    'SELECT producto_id, SUM(CAST(cantidad AS REAL)) AS stock FROM movimientos_stock GROUP BY producto_id';
const _productosQuery = 'SELECT id, nombre, stock_minimo, activo, precio, costo FROM productos';
const _perfilesQuery = 'SELECT id, nombre FROM perfiles';
const _tiendaQuery =
    'SELECT nombre, notif_banner_revision, horario_cierre FROM configuracion_tienda ORDER BY creado_en LIMIT 1';
const _movimientosCajaQuery = 'SELECT caja_id, tipo, monto FROM movimientos_caja';
const _pendientesQuery = "SELECT COUNT(*) AS n FROM ventas WHERE estado = 'pendiente_revision'";

// Posición de cada consulta en _InicioPageState._datos.
const _qVentas = 0, _qMovs = 1, _qPagos = 2, _qStock = 3, _qProductos = 4;
const _qPerfiles = 5, _qTienda = 6, _qCajas = 7, _qMovsCaja = 8, _qPendientes = 9;

const _prefVerGanancia = 'inicio_ver_ganancia';

class InicioPage extends StatefulWidget {
  const InicioPage({super.key});

  @override
  State<InicioPage> createState() => _InicioPageState();
}

class _InicioPageState extends State<InicioPage> {
  final List<ResultSet?> _datos = List.filled(10, null);
  final List<StreamSubscription<ResultSet>> _subs = [];
  DateTime? _diaConsultado;
  bool _semanas = false; // false = últimos 7 días, true = últimas 4 semanas
  int? _barraSeleccionada; // barra tocada en el gráfico (null = resumen del período)
  bool _verGanancia = true;

  @override
  void initState() {
    super.initState();
    _suscribir();
    _cargarPreferencias();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  // Suscripciones guardadas en el State (no db.watch() dentro del build): así
  // no se vuelven a crear en cada rebuild ni al volver a la pestaña. Se
  // rehacen solo cuando cambia el día, porque el filtro de fecha depende de él.
  void _suscribir() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    final hoy = _dia(DateTime.now());
    _diaConsultado = hoy;
    final desde = isoDia(_dia(hoy, -_diasConsultados));
    final consultas = <int, (String, List<Object?>)>{
      _qVentas: (_ventasQuery, [desde]),
      _qMovs: (_movimientosQuery, [desde]),
      _qPagos: (_pagosQuery, [desde]),
      _qStock: (_stockQuery, const []),
      _qProductos: (_productosQuery, const []),
      _qPerfiles: (_perfilesQuery, const []),
      _qTienda: (_tiendaQuery, const []),
      _qCajas: (cajasQuery, const []),
      _qMovsCaja: (_movimientosCajaQuery, const []),
      _qPendientes: (_pendientesQuery, const []),
    };
    consultas.forEach((i, consulta) {
      _subs.add(db.watch(consulta.$1, parameters: consulta.$2).listen((rs) {
        if (mounted) setState(() => _datos[i] = rs);
      }));
    });
  }

  Future<void> _cargarPreferencias() async {
    final prefs = await SharedPreferences.getInstance();
    final ver = prefs.getBool(_prefVerGanancia);
    if (mounted && ver != null) setState(() => _verGanancia = ver);
  }

  void _toggleGanancia() {
    setState(() => _verGanancia = !_verGanancia);
    final ver = _verGanancia;
    SharedPreferences.getInstance().then((p) => p.setBool(_prefVerGanancia, ver));
  }

  @override
  Widget build(BuildContext context) {
    if (_diaConsultado != _dia(DateTime.now())) _suscribir();

    final cargado = [_qVentas, _qMovs, _qPagos, _qStock, _qProductos].every((i) => _datos[i] != null);
    if (!cargado) return const Center(child: CircularProgressIndicator());

    final datos = _Dashboard.compute(_datos, _semanas);
    final acciones = _Acciones(
      verGanancia: _verGanancia,
      onToggleGanancia: _toggleGanancia,
      semanas: _semanas,
      onRangoChanged: (v) => setState(() {
        _semanas = v;
        _barraSeleccionada = null;
      }),
      barraSeleccionada: _barraSeleccionada,
      onBarra: (i) => setState(() => _barraSeleccionada = i == _barraSeleccionada ? null : i),
    );

    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 900
          ? _DesktopInicio(datos: datos, acciones: acciones)
          : _MobileInicio(datos: datos, acciones: acciones),
    );
  }
}

class _Acciones {
  const _Acciones({
    required this.verGanancia,
    required this.onToggleGanancia,
    required this.semanas,
    required this.onRangoChanged,
    required this.barraSeleccionada,
    required this.onBarra,
  });
  final bool verGanancia;
  final VoidCallback onToggleGanancia;
  final bool semanas;
  final ValueChanged<bool> onRangoChanged;
  final int? barraSeleccionada;
  final ValueChanged<int?> onBarra; // tocar la misma barra otra vez la deselecciona
}

// ---------------------------------------------------------------------------
// Cálculo de métricas (todo en Dart, PowerSync no replica vistas agregadas)
// ---------------------------------------------------------------------------

/// Un valor de hoy y el mismo valor el mismo día de la semana pasada hasta
/// la misma hora.
class _Comparacion {
  const _Comparacion(this.hoy, this.ref);
  final double hoy;
  final double ref;

  /// null si no hay contra qué comparar (la referencia es 0).
  int? get porcentaje => ref == 0 ? null : (((hoy - ref) / ref) * 100).round();
}

class _Barra {
  const _Barra(this.label, this.detalle, {this.enCurso = false});
  final String label;
  final _DetalleBarra detalle;
  final bool enCurso;

  double get valor => detalle.vendido.hoy;
}

/// Un período (hoy, un día o una semana del gráfico) contra el mismo
/// período de la semana anterior — cortado a esta hora si está en curso. Es
/// lo que muestra el bloque verde: hoy, o la barra que se tocó.
class _DetalleBarra {
  const _DetalleBarra({
    required this.etiqueta,
    required this.titulo,
    required this.referencia,
    required this.subRef,
    required this.vendido,
    required this.tickets,
    required this.unidades,
    required this.ganancia,
  });
  final String etiqueta; // "Vendido hoy" · "Vendido el jueves 29/10"
  final String titulo; // "Jueves 29/10" · "Semana del 19/10 al 25/10"
  final String referencia; // "domingo 25/10 a esta hora" · "semana del 12/10 al 18/10"
  final String subRef; // "el dom. pasado" · "el jue. 22/10" · "la semana anterior"
  final _Comparacion vendido;
  final _Comparacion tickets;
  final _Comparacion unidades;
  final _Comparacion ganancia;

  _Comparacion get promedio => _Comparacion(
        tickets.hoy == 0 ? 0 : vendido.hoy / tickets.hoy,
        tickets.ref == 0 ? 0 : vendido.ref / tickets.ref,
      );
}

class _VentaReciente {
  const _VentaReciente({
    required this.id,
    required this.fecha,
    required this.total,
    required this.estado,
    required this.metodo,
    required this.detalle,
  });
  final String id;
  final DateTime fecha;
  final double total;
  final String estado;
  final String? metodo; // 'Efectivo' | 'Tarjeta' | 'Transferencia' | 'Mixto'
  final String detalle;
}

class _VendidoTop {
  const _VendidoTop(this.nombre, this.unidades);
  final String nombre;
  final double unidades;
}

class _AlertaStock {
  const _AlertaStock(this.nombre, this.stock);
  final String nombre;
  final double stock;
  bool get agotado => stock <= 0;
}

enum _EstadoCaja { sinAbrir, abierta, sinCerrar }

class _CajaInfo {
  const _CajaInfo({
    required this.estado,
    this.desde,
    this.apertura = 0,
    this.ventasEfectivo = 0,
    this.ingresosRetiros = 0,
    this.horarioCierrePasado,
  });
  final _EstadoCaja estado;
  final DateTime? desde;
  final double apertura;
  final double ventasEfectivo;
  final double ingresosRetiros;
  final String? horarioCierrePasado; // "21:00" si ya pasó y la caja sigue abierta

  double get esperado => apertura + ventasEfectivo + ingresosRetiros;
}

class _Dashboard {
  _Dashboard({
    required this.ahora,
    required this.hoyDetalle,
    required this.barras,
    required this.periodo,
    required this.ultimas,
    required this.top,
    required this.agotados,
    required this.bajos,
    required this.alertas,
    required this.caja,
    required this.pendientesRevision,
    required this.bannerRevision,
    required this.nombreUsuario,
  });

  final DateTime ahora;
  final _DetalleBarra hoyDetalle;
  final List<_Barra> barras;
  final _Comparacion periodo; // total del gráfico vs el período anterior a esta hora
  final List<_VentaReciente> ultimas;
  final List<_VendidoTop> top;
  final int agotados;
  final int bajos;
  final List<_AlertaStock> alertas;
  final _CajaInfo? caja;
  final int pendientesRevision;
  final bool bannerRevision;
  final String nombreUsuario;

  /// Lo que muestra el bloque verde: hoy, o la barra tocada en el gráfico.
  _DetalleBarra vista(_Acciones acciones) {
    final sel = acciones.barraSeleccionada;
    if (sel == null || sel >= barras.length) return hoyDetalle;
    final b = barras[sel];
    return (!acciones.semanas && b.enCurso) ? hoyDetalle : b.detalle;
  }

  static _Dashboard compute(List<ResultSet?> d, bool semanas) {
    final ahora = DateTime.now();
    final hoy = _dia(ahora);
    final manana = _dia(ahora, 1);
    final transcurrido = ahora.difference(hoy);
    DateTime aEstaHora(DateTime dia) => dia.add(transcurrido);
    bool entre(DateTime f, DateTime desde, DateTime hasta) => !f.isBefore(desde) && f.isBefore(hasta);

    // Ventas. Una anulada no cuenta en ninguna estadística (pero sigue
    // visible en "Últimas ventas", marcada) — ver venta_detalle_page.dart.
    final ventas = d[_qVentas]!
        .map((r) => (
              id: r['id'] as String,
              total: double.tryParse('${r['total']}') ?? 0,
              estado: r['estado'] as String,
              fecha: fechaLocal(r['creado_en'] as String),
            ))
        .toList();
    final anuladas = {for (final v in ventas) if (v.estado == 'anulada') v.id};
    final validas = ventas.where((v) => !anuladas.contains(v.id)).toList();

    final movsTodos = d[_qMovs]!
        .map((r) => (
              productoId: r['producto_id'] as String,
              // En movimientos_stock una venta es una cantidad negativa.
              unidades: -(double.tryParse('${r['cantidad']}') ?? 0),
              ventaId: r['venta_id'] as String?,
              fecha: fechaLocal(r['creado_en'] as String),
            ))
        .toList();
    final movs = movsTodos.where((m) => m.ventaId == null || !anuladas.contains(m.ventaId)).toList();

    final productos = d[_qProductos]!.toList();
    final nombrePorId = {for (final p in productos) p['id'] as String: p['nombre'] as String};
    // Ganancia = precio − costo por unidad. Igual que el resto de la app, con
    // el precio/costo ACTUAL del producto: las líneas de venta no guardan
    // los del momento (pendiente, etapa 2 del rediseño).
    final margenPorId = {
      for (final p in productos)
        p['id'] as String:
            (double.tryParse('${p['precio']}') ?? 0) - (double.tryParse('${p['costo']}') ?? 0),
    };

    double vendidoEntre(DateTime a, DateTime b) =>
        validas.where((v) => entre(v.fecha, a, b)).fold(0.0, (t, v) => t + v.total);
    double ticketsEntre(DateTime a, DateTime b) =>
        validas.where((v) => entre(v.fecha, a, b)).length.toDouble();
    double unidadesEntre(DateTime a, DateTime b) =>
        movs.where((m) => entre(m.fecha, a, b)).fold(0.0, (t, m) => t + m.unidades);
    double gananciaEntre(DateTime a, DateTime b) => movs
        .where((m) => entre(m.fecha, a, b))
        .fold(0.0, (t, m) => t + m.unidades * (margenPorId[m.productoId] ?? 0));

    String corto(DateTime d) => '${_diasCortos[d.weekday - 1]}.';

    // Gráfico: el período en curso contra el anterior cortado a esta misma
    // hora, para que la comparación sea justa aunque el día no terminó.
    _DetalleBarra detalle(String etiqueta, String titulo, String referencia, String subRef, DateTime a,
        DateTime b, DateTime ra, DateTime rb) {
      _Comparacion c(double Function(DateTime, DateTime) f) => _Comparacion(f(a, b), f(ra, rb));
      return _DetalleBarra(
        etiqueta: etiqueta,
        titulo: titulo,
        referencia: referencia,
        subRef: subRef,
        vendido: c(vendidoEntre),
        tickets: c(ticketsEntre),
        unidades: c(unidadesEntre),
        ganancia: c(gananciaEntre),
      );
    }

    final refHoy = _dia(hoy, -7);
    final hoyDetalle = detalle(
      'Vendido hoy',
      'Hoy',
      '${_diasSemana[refHoy.weekday - 1]} ${_fmtDiaMes(refHoy)} a esta hora',
      'el ${corto(refHoy)} pasado',
      hoy,
      manana,
      refHoy,
      aEstaHora(refHoy),
    );

    final barras = <_Barra>[];
    late final _Comparacion periodo;
    if (semanas) {
      for (var w = 3; w >= 0; w--) {
        final fin = _dia(hoy, 1 - 7 * w);
        final inicio = _dia(fin, -7);
        final refInicio = _dia(inicio, -7);
        final enCurso = w == 0;
        barras.add(_Barra(
          enCurso ? 'Esta sem.' : 'Hace $w sem.',
          detalle(
            enCurso
                ? 'Vendido esta semana'
                : 'Vendido en la semana del ${_fmtDiaMes(inicio)} al ${_fmtDiaMes(_dia(fin, -1))}',
            '${enCurso ? 'Esta semana' : 'Semana'} del ${_fmtDiaMes(inicio)} al ${_fmtDiaMes(_dia(fin, -1))}',
            'semana del ${_fmtDiaMes(refInicio)} al ${_fmtDiaMes(_dia(inicio, -1))}${enCurso ? ' a esta hora' : ''}',
            'la semana anterior',
            inicio,
            fin,
            refInicio,
            enCurso ? aEstaHora(_dia(hoy, -7)) : inicio,
          ),
          enCurso: enCurso,
        ));
      }
      periodo = _Comparacion(
        vendidoEntre(_dia(hoy, -27), manana),
        vendidoEntre(_dia(hoy, -55), aEstaHora(_dia(hoy, -28))),
      );
    } else {
      for (var i = 6; i >= 0; i--) {
        final dia = _dia(hoy, -i);
        final ref = _dia(dia, -7);
        final enCurso = i == 0;
        final nombre = _diasSemana[dia.weekday - 1];
        barras.add(_Barra(
          enCurso ? 'Hoy' : _diasCortos[dia.weekday - 1],
          detalle(
            enCurso ? 'Vendido hoy' : 'Vendido el $nombre ${_fmtDiaMes(dia)}',
            enCurso
                ? 'Hoy, $nombre ${_fmtDiaMes(dia)}'
                : '${nombre[0].toUpperCase()}${nombre.substring(1)} ${_fmtDiaMes(dia)}',
            '${_diasSemana[ref.weekday - 1]} ${_fmtDiaMes(ref)}${enCurso ? ' a esta hora' : ''}',
            enCurso ? 'el ${corto(ref)} pasado' : 'el ${corto(ref)} ${_fmtDiaMes(ref)}',
            dia,
            _dia(dia, 1),
            ref,
            enCurso ? aEstaHora(ref) : _dia(ref, 1),
          ),
          enCurso: enCurso,
        ));
      }
      periodo = _Comparacion(
        vendidoEntre(_dia(hoy, -6), manana),
        vendidoEntre(_dia(hoy, -13), aEstaHora(_dia(hoy, -7))),
      );
    }

    // Últimas ventas, con medio de pago y qué se vendió.
    final metodosPorVenta = <String, Set<String>>{};
    for (final p in d[_qPagos]!) {
      (metodosPorVenta[p['venta_id'] as String] ??= {}).add(p['metodo'] as String);
    }
    final productosPorVenta = <String, List<String>>{};
    for (final m in movsTodos) {
      if (m.ventaId == null) continue;
      final lista = productosPorVenta[m.ventaId!] ??= [];
      if (!lista.contains(m.productoId)) lista.add(m.productoId);
    }
    final ultimas = (List.of(ventas)..sort((a, b) => b.fecha.compareTo(a.fecha))).take(6).map((v) {
      final metodos = metodosPorVenta[v.id];
      final ids = productosPorVenta[v.id] ?? const [];
      final detalle = ids.isEmpty
          ? 'Venta'
          : (nombrePorId[ids.first] ?? 'Producto') + (ids.length > 1 ? ' y ${ids.length - 1} más' : '');
      return _VentaReciente(
        id: v.id,
        fecha: v.fecha,
        total: v.total,
        estado: v.estado,
        metodo: metodos == null || metodos.isEmpty ? null : (metodos.length > 1 ? 'Mixto' : metodos.first),
        detalle: detalle,
      );
    }).toList();

    final unidadesPorProducto = <String, double>{};
    for (final m in movs.where((m) => entre(m.fecha, hoy, manana))) {
      unidadesPorProducto[m.productoId] = (unidadesPorProducto[m.productoId] ?? 0) + m.unidades;
    }
    final top = unidadesPorProducto.entries
        .map((e) => _VendidoTop(nombrePorId[e.key] ?? 'Producto', e.value))
        .toList()
      ..sort((a, b) => b.unidades.compareTo(a.unidades));

    // Stock: mismo criterio que Inventario (agotado <= 0, bajo <= mínimo).
    final stockPorId = {
      for (final r in d[_qStock]!) r['producto_id'] as String: (r['stock'] as num?)?.toDouble() ?? 0,
    };
    var agotados = 0;
    var bajos = 0;
    final alertas = <_AlertaStock>[];
    for (final p in productos) {
      if (p['activo'] != null && !_asBool(p['activo'])) continue;
      final stock = stockPorId[p['id']] ?? 0;
      final minimo = double.tryParse('${p['stock_minimo']}') ?? 0;
      if (stock <= 0) {
        agotados++;
      } else if (stock <= minimo) {
        bajos++;
      } else {
        continue;
      }
      alertas.add(_AlertaStock(p['nombre'] as String, stock));
    }
    alertas.sort((a, b) {
      if (a.agotado != b.agotado) return a.agotado ? -1 : 1;
      return a.stock.compareTo(b.stock);
    });

    final tienda = d[_qTienda]?.firstOrNull;
    final horarioCierre = tienda?['horario_cierre'] as String?;

    return _Dashboard(
      ahora: ahora,
      hoyDetalle: hoyDetalle,
      barras: barras,
      periodo: periodo,
      ultimas: ultimas,
      top: top.take(5).toList(),
      agotados: agotados,
      bajos: bajos,
      alertas: alertas.take(4).toList(),
      caja: _cajaInfo(d, anuladas, horarioCierre, ahora),
      pendientesRevision: (d[_qPendientes]?.firstOrNull?['n'] as int?) ?? 0,
      bannerRevision: tienda == null || _asBool(tienda['notif_banner_revision']),
      nombreUsuario: _nombreUsuario(d[_qPerfiles]),
    );
  }

  // Mismo cálculo que el "esperado" de CajaPage: apertura + ventas en
  // efectivo desde que se abrió + ingresos − retiros manuales.
  static _CajaInfo? _cajaInfo(List<ResultSet?> d, Set<String> anuladas, String? horarioCierre, DateTime ahora) {
    final cajas = d[_qCajas];
    if (cajas == null) return null;
    final abierta = cajaAbiertaDe(cajas.map(Caja.fromRow).toList());
    if (abierta == null) return const _CajaInfo(estado: _EstadoCaja.sinAbrir);
    final desde = aHoraLocal(abierta.creadoEn);
    if (!_mismoDia(desde, ahora)) return _CajaInfo(estado: _EstadoCaja.sinCerrar, desde: desde);

    final ventasEfectivo = d[_qPagos]!
        .where((p) =>
            p['metodo'] == 'Efectivo' &&
            !anuladas.contains(p['venta_id']) &&
            !fechaLocal(p['creado_en'] as String).isBefore(desde))
        .fold(0.0, (t, p) => t + (double.tryParse('${p['monto']}') ?? 0));
    final ingresosRetiros = (d[_qMovsCaja]?.toList() ?? const [])
        .where((m) => m['caja_id'] == abierta.id)
        .fold(0.0, (t, m) {
      final monto = double.tryParse('${m['monto']}') ?? 0;
      return m['tipo'] == 'ingreso' ? t + monto : t - monto;
    });

    return _CajaInfo(
      estado: _EstadoCaja.abierta,
      desde: desde,
      apertura: abierta.montoApertura,
      ventasEfectivo: ventasEfectivo,
      ingresosRetiros: ingresosRetiros,
      horarioCierrePasado: horaActualPaso(horarioCierre, ahora) ? horarioCierre : null,
    );
  }

  static String _nombreUsuario(ResultSet? perfiles) {
    final user = sb.Supabase.instance.client.auth.currentUser;
    final fila = perfiles?.where((r) => r['id'] == user?.id).firstOrNull;
    final nombre = fila?['nombre'] as String?;
    if (nombre != null && nombre.trim().isNotEmpty) return nombre.trim().split(' ').first;
    final email = user?.email ?? '';
    return email.contains('@') ? email.split('@').first : email;
  }
}

// ---------------------------------------------------------------------------
// Escritorio
// ---------------------------------------------------------------------------

class _DesktopInicio extends StatelessWidget {
  const _DesktopInicio({required this.datos, required this.acciones});
  final _Dashboard datos;
  final _Acciones acciones;

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(width: 20, height: 20);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 28, 32, 40),
        child: Center(
          child: ConstrainedBox(
            // Ancho máximo: en monitores anchos no se estira todo (UX #22).
            constraints: const BoxConstraints(maxWidth: 1360),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(child: _Saludo(datos: datos)),
                    FilledButton.icon(
                      onPressed: () => irASeccion(Secciones.venta),
                      style: FilledButton.styleFrom(
                        backgroundColor: AbakoColors.accentGreen,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.add, size: 19),
                      label: Text('Nueva venta', style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                if (datos.bannerRevision && datos.pendientesRevision > 0) ...[
                  gap,
                  _RevisionBanner(cantidad: datos.pendientesRevision),
                ],
                // Solo aparece si hay lotes vencidos o por vencer.
                const AvisoVencimientos(espacioArriba: 20),
                gap,
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 2, child: _HeroHoy(datos: datos, acciones: acciones)),
                      gap,
                      Expanded(child: _CajaCard(info: datos.caja)),
                    ],
                  ),
                ),
                gap,
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 2, child: _GraficoCard(datos: datos, acciones: acciones)),
                      gap,
                      Expanded(child: _UltimasVentasCard(ventas: datos.ultimas, ahora: datos.ahora)),
                    ],
                  ),
                ),
                gap,
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _MasVendidosCard(items: datos.top)),
                      gap,
                      Expanded(child: _StockCard(datos: datos)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Móvil
// ---------------------------------------------------------------------------

class _MobileInicio extends StatelessWidget {
  const _MobileInicio({required this.datos, required this.acciones});
  final _Dashboard datos;
  final _Acciones acciones;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    const gap = SizedBox(height: 14);
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // El resumen de hoy se monta sobre el encabezado verde.
          Stack(
            children: [
              Container(
                height: top + 128,
                color: AbakoColors.panelGreen,
                padding: EdgeInsets.fromLTRB(20, top + 18, 20, 0),
                alignment: Alignment.topLeft,
                child: _Saludo(datos: datos, oscuro: true),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(16, top + 84, 16, 0),
                child: _HeroMovil(datos: datos, acciones: acciones),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (datos.bannerRevision && datos.pendientesRevision > 0) ...[
                  _RevisionBanner(cantidad: datos.pendientesRevision),
                  gap,
                ],
                const AvisoVencimientos(espacioAbajo: 14),
                _CajaFranja(info: datos.caja),
                gap,
                _GraficoCard(datos: datos, acciones: acciones, compacto: true),
                gap,
                _UltimasVentasCard(ventas: datos.ultimas, ahora: datos.ahora, compacto: true),
                gap,
                _MasVendidosCard(items: datos.top, compacto: true),
                gap,
                _StockCard(datos: datos, compacto: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Piezas
// ---------------------------------------------------------------------------

TextStyle _display(double size, {FontWeight weight = FontWeight.w700, Color color = AbakoColors.textDark}) =>
    GoogleFonts.bricolageGrotesque(
      fontWeight: weight,
      fontSize: size,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

TextStyle _body(double size, {FontWeight weight = FontWeight.w500, Color color = AbakoColors.textDark}) =>
    GoogleFonts.plusJakartaSans(fontSize: size, fontWeight: weight, color: color);

TextStyle _eyebrow(Color color) =>
    GoogleFonts.plusJakartaSans(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.7, color: color);

class _Card extends StatelessWidget {
  const _Card({required this.child, this.compacto = false});
  final Widget child;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(compacto ? 18 : 24),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: AbakoColors.inputBorder),
        borderRadius: BorderRadius.circular(20),
      ),
      child: child,
    );
  }
}

class _CardHeader extends StatelessWidget {
  const _CardHeader({required this.titulo, this.accion, this.onAccion, this.compacto = false});
  final String titulo;
  final String? accion;
  final VoidCallback? onAccion;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(titulo, style: _display(compacto ? 17 : 18, weight: FontWeight.w600))),
        if (accion != null)
          TextButton(
            onPressed: onAccion,
            style: TextButton.styleFrom(
              foregroundColor: AbakoColors.accentGreenHover,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              minimumSize: Size.zero,
            ),
            child: Text(accion!, style: _body(13, weight: FontWeight.w700, color: AbakoColors.accentGreenHover)),
          ),
      ],
    );
  }
}

class _Saludo extends StatelessWidget {
  const _Saludo({required this.datos, this.oscuro = false});
  final _Dashboard datos;
  final bool oscuro;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Hola, ${datos.nombreUsuario}',
            style: _display(oscuro ? 22 : 28, weight: FontWeight.w600,
                color: oscuro ? AbakoColors.creamText : AbakoColors.textDark)),
        const SizedBox(height: 2),
        Text(_fmtFecha(datos.ahora),
            style: _body(oscuro ? 13 : 14, color: oscuro ? AbakoColors.onPanelMuted : AbakoColors.textMuted)),
      ],
    );
  }
}

/// "+12 %" con flecha (no solo color: también la forma dice si subió o bajó).
class _DeltaPill extends StatelessWidget {
  const _DeltaPill({required this.comparacion});
  final _Comparacion comparacion;

  @override
  Widget build(BuildContext context) {
    final pct = comparacion.porcentaje;
    if (pct == null) return const SizedBox.shrink();
    final sube = comparacion.hoy >= comparacion.ref;
    final fg = sube ? AbakoColors.statusOkText : AbakoColors.statusAgotadoText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(
        color: sube ? AbakoColors.statusOkBg : AbakoColors.statusAgotadoBg,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(sube ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 15, color: fg),
          const SizedBox(width: 4),
          Text('${pct > 0 ? '+' : ''}$pct %', style: _body(13.5, weight: FontWeight.w700, color: fg)),
        ],
      ),
    );
  }
}

String _textoReferencia(_DetalleBarra d) {
  final ref = d.vendido.ref;
  if (ref == 0) return 'vs ${d.referencia}: sin ventas';
  return 'vs ${d.referencia} (${fmtPesos(ref)})';
}

/// "Volver a hoy" en el bloque verde cuando muestra una barra del gráfico.
class _VolverAHoy extends StatelessWidget {
  const _VolverAHoy({required this.acciones, required this.color, required this.fondo});
  final _Acciones acciones;
  final Color color;
  final Color fondo;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: () => acciones.onBarra(null),
      style: TextButton.styleFrom(
        foregroundColor: color,
        backgroundColor: fondo,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: const Icon(Icons.undo_rounded, size: 16),
      label: Text('Volver a hoy', style: _body(13, weight: FontWeight.w700, color: color)),
    );
  }
}

class _BotonOjo extends StatelessWidget {
  const _BotonOjo({required this.acciones, required this.color, this.fondo});
  final _Acciones acciones;
  final Color color;
  final Color? fondo;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: acciones.onToggleGanancia,
      tooltip: acciones.verGanancia ? 'Ocultar ganancia' : 'Mostrar ganancia',
      icon: Icon(acciones.verGanancia ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 17),
      color: color,
      style: IconButton.styleFrom(
        backgroundColor: fondo,
        minimumSize: const Size(32, 32),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}

String _ganancia(_DetalleBarra d, _Acciones acciones) =>
    acciones.verGanancia ? fmtPesos(d.ganancia.hoy) : '••••••';

class _HeroHoy extends StatelessWidget {
  const _HeroHoy({required this.datos, required this.acciones});
  final _Dashboard datos;
  final _Acciones acciones;

  @override
  Widget build(BuildContext context) {
    final d = datos.vista(acciones);
    final esHoy = identical(d, datos.hoyDetalle);
    final vendido = d.vendido.hoy;
    final margen = vendido == 0 ? null : (d.ganancia.hoy / vendido * 100).round();
    return Container(
      padding: const EdgeInsets.fromLTRB(28, 26, 28, 26),
      decoration: BoxDecoration(color: AbakoColors.panelGreen, borderRadius: BorderRadius.circular(20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 34,
            child: Row(
              children: [
                Expanded(child: Text(d.etiqueta.toUpperCase(), style: _eyebrow(AbakoColors.onPanelMuted))),
                if (!esHoy)
                  _VolverAHoy(
                    acciones: acciones,
                    color: AbakoColors.creamText,
                    fondo: AbakoColors.creamText.withValues(alpha: 0.12),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(fmtPesos(vendido), style: _display(60, color: AbakoColors.creamText)),
                ),
              ),
              const SizedBox(width: 16),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _DeltaPill(comparacion: d.vendido),
                    const SizedBox(height: 8),
                    Text(_textoReferencia(d),
                        textAlign: TextAlign.right, style: _body(12.5, color: AbakoColors.onPanelMuted)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Container(height: 1, color: AbakoColors.creamText.withValues(alpha: 0.16)),
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _HeroStat(
                  label: 'Tickets',
                  valor: _fmtQty(d.tickets.hoy),
                  sub: '${_fmtQty(d.tickets.ref)} ${d.subRef}',
                ),
              ),
              Expanded(
                child: _HeroStat(
                  label: 'Ticket promedio',
                  valor: fmtPesos(d.promedio.hoy),
                  sub: '${fmtPesos(d.promedio.ref)} ${d.subRef}',
                ),
              ),
              Expanded(
                child: _HeroStat(
                  label: 'Unidades',
                  valor: _fmtQty(d.unidades.hoy),
                  sub: '${_fmtQty(d.unidades.ref)} ${d.subRef}',
                ),
              ),
              Expanded(
                child: _HeroStat(
                  label: 'Ganancia',
                  valor: _ganancia(d, acciones),
                  sub: !acciones.verGanancia
                      ? 'oculta'
                      : (margen == null ? 'sin ventas' : '$margen % de lo vendido'),
                  trailing: _BotonOjo(
                    acciones: acciones,
                    color: AbakoColors.creamText,
                    fondo: AbakoColors.creamText.withValues(alpha: 0.12),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroStat extends StatelessWidget {
  const _HeroStat({required this.label, required this.valor, required this.sub, this.trailing});
  final String label;
  final String valor;
  final String sub;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 32,
            child: Row(
              children: [
                Flexible(child: Text(label, style: _body(12.5, color: AbakoColors.onPanelMuted))),
                if (trailing != null) ...[const SizedBox(width: 6), trailing!],
              ],
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(valor, style: _display(26, weight: FontWeight.w600, color: AbakoColors.creamText)),
          ),
          const SizedBox(height: 4),
          Text(sub, style: _body(12, color: AbakoColors.onPanelMuted)),
        ],
      ),
    );
  }
}

class _HeroMovil extends StatelessWidget {
  const _HeroMovil({required this.datos, required this.acciones});
  final _Dashboard datos;
  final _Acciones acciones;

  @override
  Widget build(BuildContext context) {
    final d = datos.vista(acciones);
    final esHoy = identical(d, datos.hoyDetalle);

    Widget celda(String label, String valor, {Widget? trailing}) => Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          decoration: BoxDecoration(color: AbakoColors.surfaceMuted, borderRadius: BorderRadius.circular(12)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 28,
                child: Row(
                  children: [
                    Expanded(child: Text(label, style: _body(12, color: AbakoColors.textMuted))),
                    ?trailing,
                  ],
                ),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(valor, style: _display(21)),
              ),
            ],
          ),
        );

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(color: AbakoColors.panelGreen.withValues(alpha: 0.10), blurRadius: 20, offset: const Offset(0, 6)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 34,
            child: Row(
              children: [
                Expanded(child: Text(d.etiqueta.toUpperCase(), style: _eyebrow(AbakoColors.textMuted))),
                if (!esHoy)
                  _VolverAHoy(acciones: acciones, color: AbakoColors.statusOkText, fondo: AbakoColors.statusOkBg),
              ],
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(fmtPesos(d.vendido.hoy), style: _display(46)),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _DeltaPill(comparacion: d.vendido),
              Text(_textoReferencia(d), style: _body(12.5, color: AbakoColors.textMuted)),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: celda('Tickets', _fmtQty(d.tickets.hoy))),
              const SizedBox(width: 10),
              Expanded(child: celda('Ticket promedio', fmtPesos(d.promedio.hoy))),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: celda('Unidades', _fmtQty(d.unidades.hoy))),
              const SizedBox(width: 10),
              Expanded(
                child: celda('Ganancia', _ganancia(d, acciones),
                    trailing: _BotonOjo(acciones: acciones, color: AbakoColors.textLabel)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.texto, required this.bg, required this.fg, this.punto = false});
  final String texto;
  final Color bg;
  final Color fg;
  final bool punto;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (punto) ...[
            Container(width: 7, height: 7, decoration: BoxDecoration(color: fg, shape: BoxShape.circle)),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(texto,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: _body(12.5, weight: FontWeight.w700, color: fg)),
          ),
        ],
      ),
    );
  }
}

class _CajaCard extends StatelessWidget {
  const _CajaCard({required this.info});
  final _CajaInfo? info;

  @override
  Widget build(BuildContext context) {
    final info = this.info;
    Widget fila(String label, String valor) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            children: [
              Expanded(child: Text(label, style: _body(13.5, color: AbakoColors.textMuted))),
              Text(valor, style: _body(13.5, weight: FontWeight.w600)),
            ],
          ),
        );
    String signo(double v) => v >= 0 ? '+${fmtPesos(v)}' : fmtPesos(v);

    final List<Widget> cuerpo;
    final Widget badge;
    final String boton;
    var botonPrincipal = false;
    switch (info?.estado) {
      case null:
        return const _Card(child: Center(child: CircularProgressIndicator()));
      case _EstadoCaja.sinAbrir:
        badge = const _Badge(texto: 'Sin abrir', bg: AbakoColors.statusBajoBg, fg: AbakoColors.statusBajoText);
        cuerpo = [
          Text('Todavía no abriste la caja hoy.', style: _body(15, weight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text('Hasta abrirla no se puede vender.', style: _body(13.5, color: AbakoColors.textMuted)),
        ];
        boton = 'Abrir caja';
        botonPrincipal = true;
      case _EstadoCaja.sinCerrar:
        badge = const _Badge(texto: 'Sin cerrar', bg: AbakoColors.statusAgotadoBg, fg: AbakoColors.statusAgotadoText);
        cuerpo = [
          Text('Quedó abierta la caja del ${_fmtDiaMes(info!.desde!)}.', style: _body(15, weight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text('Cerrala antes de seguir vendiendo.', style: _body(13.5, color: AbakoColors.textMuted)),
        ];
        boton = 'Ir a cerrar';
        botonPrincipal = true;
      case _EstadoCaja.abierta:
        badge = _Badge(
          texto: 'Abierta desde ${_fmtHora(info!.desde!)}',
          bg: AbakoColors.statusOkBg,
          fg: AbakoColors.statusOkText,
          punto: true,
        );
        cuerpo = [
          Text('Efectivo que debería haber', style: _body(13, color: AbakoColors.textMuted)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(fmtPesos(info.esperado), style: _display(36)),
          ),
          const SizedBox(height: 4),
          fila('Apertura', fmtPesos(info.apertura)),
          fila('Ventas en efectivo', signo(info.ventasEfectivo)),
          fila('Ingresos y retiros', signo(info.ingresosRetiros)),
          if (info.horarioCierrePasado != null) ...[
            const SizedBox(height: 12),
            Text('Pasó la hora de cierre (${info.horarioCierrePasado}).',
                style: _body(13, weight: FontWeight.w600, color: AbakoColors.statusBajoText)),
          ],
        ];
        boton = 'Ir a Caja';
    }

    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('Caja', style: _display(18, weight: FontWeight.w600)),
              const SizedBox(width: 12),
              Expanded(child: Align(alignment: Alignment.centerRight, child: badge)),
            ],
          ),
          const SizedBox(height: 14),
          ...cuerpo,
          const Spacer(),
          const SizedBox(height: 16),
          if (botonPrincipal)
            FilledButton(
              onPressed: () => irASeccion(Secciones.caja),
              style: FilledButton.styleFrom(
                backgroundColor: AbakoColors.accentGreen,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(boton, style: _body(14, weight: FontWeight.w700, color: Colors.white)),
            )
          else
            OutlinedButton(
              onPressed: () => irASeccion(Secciones.caja),
              style: OutlinedButton.styleFrom(
                foregroundColor: AbakoColors.textDark,
                side: const BorderSide(color: AbakoColors.inputBorder, width: 1.5),
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(boton, style: _body(14, weight: FontWeight.w700)),
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Versión móvil de la caja: una franja que se toca para ir a Caja.
class _CajaFranja extends StatelessWidget {
  const _CajaFranja({required this.info});
  final _CajaInfo? info;

  @override
  Widget build(BuildContext context) {
    final info = this.info;
    if (info == null) return const SizedBox.shrink();
    final (String titulo, String valor, Color bg, Color fg) = switch (info.estado) {
      _EstadoCaja.abierta => (
          'Caja abierta desde ${_fmtHora(info.desde!)} · efectivo',
          fmtPesos(info.esperado),
          AbakoColors.statusOkBg,
          AbakoColors.statusOkText,
        ),
      _EstadoCaja.sinAbrir => (
          'Caja sin abrir',
          'Abrila para vender',
          AbakoColors.statusBajoBg,
          AbakoColors.statusBajoText,
        ),
      _EstadoCaja.sinCerrar => (
          'Quedó abierta la caja del ${_fmtDiaMes(info.desde!)}',
          'Cerrala para seguir',
          AbakoColors.statusAgotadoBg,
          AbakoColors.statusAgotadoText,
        ),
    };
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AbakoColors.inputBorder),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => irASeccion(Secciones.caja),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.point_of_sale_outlined, color: fg, size: 21),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(titulo, style: _body(12.5, color: AbakoColors.textMuted)),
                    Text(valor, style: _display(19)),
                    if (info.horarioCierrePasado != null)
                      Text('Pasó la hora de cierre (${info.horarioCierrePasado})',
                          style: _body(12, weight: FontWeight.w600, color: AbakoColors.statusBajoText)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AbakoColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _RangoToggle extends StatelessWidget {
  const _RangoToggle({required this.acciones, this.compacto = false});
  final _Acciones acciones;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    Widget opt(String label, bool value) {
      final selected = acciones.semanas == value;
      return Material(
        color: selected ? AbakoColors.accentGreen : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => acciones.onRangoChanged(value),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compacto ? 10 : 14, vertical: 9),
            child: Text(label,
                style: _body(13, weight: FontWeight.w600, color: selected ? Colors.white : AbakoColors.textLabel)),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: AbakoColors.surfaceMuted, borderRadius: BorderRadius.circular(10)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          opt(compacto ? '7 d' : '7 días', false),
          opt(compacto ? '4 sem' : '4 semanas', true),
        ],
      ),
    );
  }
}

class _GraficoCard extends StatelessWidget {
  const _GraficoCard({required this.datos, required this.acciones, this.compacto = false});
  final _Dashboard datos;
  final _Acciones acciones;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    final sel = acciones.barraSeleccionada;
    final seleccionada = sel != null && sel < datos.barras.length ? datos.barras[sel] : null;
    final maxValor = datos.barras.fold(0.0, (m, b) => b.valor > m ? b.valor : m);
    final altoMax = compacto ? 120.0 : 200.0;

    return _Card(
      compacto: compacto,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: seleccionada == null ? _resumenPeriodo() : _seleccion(seleccionada.detalle),
              ),
              const SizedBox(width: 8),
              if (seleccionada == null)
                _RangoToggle(acciones: acciones, compacto: compacto)
              else
                IconButton(
                  onPressed: () => acciones.onBarra(null),
                  tooltip: acciones.semanas ? 'Volver a 4 semanas' : 'Volver a 7 días',
                  icon: const Icon(Icons.close, size: 19),
                  style: IconButton.styleFrom(backgroundColor: AbakoColors.surfaceMuted),
                ),
            ],
          ),
          SizedBox(height: compacto ? 18 : 22),
          SizedBox(
            height: altoMax + 30,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, b) in datos.barras.indexed)
                  Expanded(
                    child: _BarraTocable(
                      barra: b,
                      alto: maxValor == 0 ? 4 : (b.valor / maxValor) * altoMax + 4,
                      seleccionada: i == sel,
                      atenuada: sel != null && i != sel,
                      compacto: compacto,
                      onTap: () => acciones.onBarra(i),
                    ),
                  ),
              ],
            ),
          ),
          Container(height: 1, color: AbakoColors.inputBorder),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final (i, b) in datos.barras.indexed)
                Expanded(
                  child: Text(
                    b.label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(compacto ? 11.5 : 12.5,
                        weight: b.enCurso || i == sel ? FontWeight.w700 : FontWeight.w500,
                        color: i == sel
                            ? AbakoColors.textDark
                            : (b.enCurso ? AbakoColors.statusOkText : AbakoColors.textMuted)),
                  ),
                ),
            ],
          ),
          if (seleccionada == null) ...[
            const SizedBox(height: 12),
            Text(
              acciones.semanas ? 'Tocá una semana para ver el detalle' : 'Tocá un día para ver el detalle',
              textAlign: TextAlign.center,
              style: _body(12, color: AbakoColors.textMuted),
            ),
          ],
        ],
      ),
    );
  }

  // El detalle completo de la barra elegida se muestra en el bloque verde.
  Widget _seleccion(_DetalleBarra d) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(d.titulo, style: _display(compacto ? 17 : 18, weight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(children: [
            TextSpan(text: fmtPesos(d.vendido.hoy), style: _body(compacto ? 14 : 15, weight: FontWeight.w700)),
            const TextSpan(text: ' · detalle en el resumen de arriba'),
          ]),
          style: _body(13, color: AbakoColors.textMuted),
        ),
      ],
    );
  }

  Widget _resumenPeriodo() {
    final pct = datos.periodo.porcentaje;
    final anterior = acciones.semanas ? 'las 4 semanas anteriores' : 'los 7 días anteriores';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(acciones.semanas ? 'Últimas 4 semanas' : 'Últimos 7 días',
            style: _display(compacto ? 17 : 18, weight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(children: [
            TextSpan(text: fmtPesos(datos.periodo.hoy), style: _body(compacto ? 14 : 15, weight: FontWeight.w700)),
            if (pct != null)
              TextSpan(
                text: compacto ? ' · ${pct > 0 ? '+' : ''}$pct %' : ' · ${pct > 0 ? '+' : ''}$pct % vs $anterior',
              ),
          ]),
          style: _body(13, color: AbakoColors.textMuted),
        ),
      ],
    );
  }
}

class _BarraTocable extends StatelessWidget {
  const _BarraTocable({
    required this.barra,
    required this.alto,
    required this.seleccionada,
    required this.atenuada,
    required this.compacto,
    required this.onTap,
  });
  final _Barra barra;
  final double alto;
  final bool seleccionada;
  final bool atenuada;
  final bool compacto;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final b = barra;
    final colorMonto = seleccionada
        ? AbakoColors.textDark
        : (b.enCurso ? AbakoColors.statusOkText : AbakoColors.textLabel);
    return Semantics(
      button: true,
      selected: seleccionada,
      label: '${b.detalle.titulo}: ${fmtPesos(b.valor)}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: compacto ? 4 : 7),
          child: Opacity(
            opacity: atenuada ? 0.45 : 1,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    b.valor == 0 ? '' : (compacto ? fmtPesosCorto(b.valor) : fmtPesos(b.valor)),
                    style: _body(compacto ? 11 : 12.5,
                        weight: b.enCurso || seleccionada ? FontWeight.w700 : FontWeight.w600, color: colorMonto),
                  ),
                ),
                const SizedBox(height: 6),
                _BarraVertical(alto: alto, enCurso: b.enCurso, seleccionada: seleccionada),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Barra del gráfico. La del período en curso va rayada: todavía no terminó.
class _BarraVertical extends StatelessWidget {
  const _BarraVertical({required this.alto, required this.enCurso, this.seleccionada = false});
  final double alto;
  final bool enCurso;
  final bool seleccionada;

  @override
  Widget build(BuildContext context) {
    const radio = BorderRadius.vertical(top: Radius.circular(8), bottom: Radius.circular(3));
    return ClipRRect(
      borderRadius: radio,
      child: SizedBox(
        height: alto,
        width: double.infinity,
        child: enCurso
            ? const CustomPaint(painter: _RayadoPainter())
            : ColoredBox(color: seleccionada ? AbakoColors.accentGreen : AbakoColors.chartBar),
      ),
    );
  }
}

class _RayadoPainter extends CustomPainter {
  const _RayadoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = AbakoColors.accentGreen);
    final raya = Paint()
      ..color = AbakoColors.chartBarStripe
      ..strokeWidth = 6;
    for (var x = -size.height; x < size.width; x += 12) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), raya);
    }
  }

  @override
  bool shouldRepaint(_RayadoPainter oldDelegate) => false;
}

class _UltimasVentasCard extends StatelessWidget {
  const _UltimasVentasCard({required this.ventas, required this.ahora, this.compacto = false});
  final List<_VentaReciente> ventas;
  final DateTime ahora;
  final bool compacto;

  String _grupo(DateTime f) {
    if (_mismoDia(f, ahora)) return 'HOY';
    if (_mismoDia(f, _dia(ahora, -1))) return 'AYER';
    return '${_diasSemana[f.weekday - 1]} ${_fmtDiaMes(f)}'.toUpperCase();
  }

  static IconData _icono(String? metodo) => switch (metodo) {
        'Efectivo' => Icons.payments_outlined,
        'Tarjeta' => Icons.credit_card,
        'Transferencia' => Icons.swap_horiz,
        'Mixto' => Icons.call_split,
        _ => Icons.receipt_long_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final filas = <Widget>[];
    String? grupoActual;
    for (final v in ventas) {
      final grupo = _grupo(v.fecha);
      if (grupo != grupoActual) {
        grupoActual = grupo;
        filas.add(Padding(
          padding: EdgeInsets.only(top: filas.isEmpty ? 4 : 12, bottom: 2),
          child: Text(grupo, style: _eyebrow(AbakoColors.textMuted)),
        ));
      }
      final anulada = v.estado == 'anulada';
      final pendiente = v.estado == 'pendiente_revision';
      final sub = [
        _fmtHora(v.fecha),
        if (v.metodo != null) v.metodo!,
        if (anulada) 'Anulada',
        if (pendiente) 'Revisar',
      ].join(' · ');
      filas.add(InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => VentaDetallePage(ventaId: v.id)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: AbakoColors.surfaceMuted, borderRadius: BorderRadius.circular(10)),
                child: Icon(_icono(v.metodo), size: 19, color: AbakoColors.textLabel),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(v.detalle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _body(13.5,
                            weight: FontWeight.w600, color: anulada ? AbakoColors.textMuted : AbakoColors.textDark)),
                    Text(sub,
                        style: _body(12,
                            color: pendiente ? AbakoColors.statusAgotadoText : AbakoColors.textMuted,
                            weight: pendiente ? FontWeight.w600 : FontWeight.w500)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                fmtPesos(v.total),
                style: _display(15, color: anulada ? AbakoColors.textMuted : AbakoColors.textDark).copyWith(
                  decoration: anulada ? TextDecoration.lineThrough : null,
                ),
              ),
            ],
          ),
        ),
      ));
    }

    return _Card(
      compacto: compacto,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            titulo: 'Últimas ventas',
            accion: 'Ver todas',
            compacto: compacto,
            onAccion: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const HistorialVentasPage()),
            ),
          ),
          if (ventas.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Todavía no hay ventas registradas.', style: _body(13.5, color: AbakoColors.textMuted)),
            )
          else
            ...filas,
        ],
      ),
    );
  }
}

class _MasVendidosCard extends StatelessWidget {
  const _MasVendidosCard({required this.items, this.compacto = false});
  final List<_VendidoTop> items;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    final max = items.isEmpty ? 1.0 : items.first.unidades;
    return _Card(
      compacto: compacto,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Más vendidos hoy', style: _display(compacto ? 17 : 18, weight: FontWeight.w600))),
              Text('por unidades', style: _body(13, color: AbakoColors.textMuted)),
            ],
          ),
          const SizedBox(height: 14),
          if (items.isEmpty)
            Text('Todavía no hay ventas hoy.', style: _body(13.5, color: AbakoColors.textMuted))
          else
            for (final (i, it) in items.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      child: Text('${i + 1}',
                          textAlign: TextAlign.right, style: _body(13, weight: FontWeight.w700, color: AbakoColors.textMuted)),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(color: colorOf(it.nombre), borderRadius: BorderRadius.circular(9)),
                      alignment: Alignment.center,
                      child: Text(monoOf(it.nombre), style: _display(12, color: Colors.white)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(it.nombre,
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: _body(13.5, weight: FontWeight.w600)),
                          if (!compacto) ...[
                            const SizedBox(height: 6),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                value: max == 0 ? 0 : it.unidades / max,
                                minHeight: 6,
                                color: AbakoColors.accentGreen,
                                backgroundColor: AbakoColors.surfaceMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text('${_fmtQty(it.unidades)} un.', style: _body(13.5, weight: FontWeight.w700)),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _StockCard extends StatelessWidget {
  const _StockCard({required this.datos, this.compacto = false});
  final _Dashboard datos;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    Widget total(int n, String label, String filtro, Color bg, Color fg) => Expanded(
          child: Material(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => irASeccion(Secciones.inventario, filtroStock: filtro),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$n', style: _display(compacto ? 24 : 28, color: fg)),
                    Text(label, style: _body(13, weight: FontWeight.w600, color: fg)),
                  ],
                ),
              ),
            ),
          ),
        );

    final sinAlertas = datos.agotados == 0 && datos.bajos == 0;
    return _Card(
      compacto: compacto,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            titulo: 'Stock para reponer',
            accion: compacto ? 'Ver todo' : 'Ver en Inventario',
            compacto: compacto,
            onAccion: () => irASeccion(Secciones.inventario),
          ),
          const SizedBox(height: 10),
          if (sinAlertas)
            Text('Todo el stock está en orden.', style: _body(13.5, color: AbakoColors.textMuted))
          else ...[
            Row(
              children: [
                total(datos.agotados, datos.agotados == 1 ? 'agotado' : 'agotados', 'agotado',
                    AbakoColors.statusAgotadoBg, AbakoColors.statusAgotadoText),
                const SizedBox(width: 12),
                total(datos.bajos, 'con stock bajo', 'bajo', AbakoColors.statusBajoBg, AbakoColors.statusBajoText),
              ],
            ),
            if (!compacto) ...[
              const SizedBox(height: 14),
              for (final a in datos.alertas)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: a.agotado ? AbakoColors.statusAgotadoDot : AbakoColors.statusBajoDot,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(a.nombre,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: _body(13.5, weight: FontWeight.w600)),
                      ),
                      _Badge(
                        texto: a.agotado ? 'Agotado' : '${_fmtQty(a.stock)} un.',
                        bg: a.agotado ? AbakoColors.statusAgotadoBg : AbakoColors.statusBajoBg,
                        fg: a.agotado ? AbakoColors.statusAgotadoText : AbakoColors.statusBajoText,
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

class _RevisionBanner extends StatelessWidget {
  const _RevisionBanner({required this.cantidad});
  final int cantidad;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AbakoColors.statusAgotadoBg,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const RevisionPage()),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Row(
            children: [
              const Icon(Icons.error_outline, color: AbakoColors.statusAgotadoText, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  cantidad == 1
                      ? '1 venta necesita revisión por sobregiro de stock'
                      : '$cantidad ventas necesitan revisión por sobregiro de stock',
                  style: _body(13.5, weight: FontWeight.w600, color: AbakoColors.statusAgotadoText),
                ),
              ),
              Text('Ver', style: _body(13, weight: FontWeight.w700, color: AbakoColors.statusAgotadoText)),
              const SizedBox(width: 2),
              const Icon(Icons.chevron_right, color: AbakoColors.statusAgotadoText, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}
