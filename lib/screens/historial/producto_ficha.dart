import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:sqlite3/common.dart' hide Row;

import '../../db.dart';
import '../../shell/navegacion.dart';
import '../../theme/abako_colors.dart';
import '../../utils/formato.dart';
import '../../utils/plataforma.dart';
import '../../utils/product_avatar.dart';
import '../control_stock/control_stock_datos.dart' show etiquetaCausa;
import 'historial_comun.dart';

const _qProducto =
    'SELECT id, nombre, categoria, precio, costo, stock_minimo, activo FROM productos WHERE id = ?';
const _qMovimientos = '''
SELECT m.id, m.cantidad, m.motivo, m.venta_id, m.creado_en, v.total, v.estado, o.proveedor,
       m.causa, m.nota, m.creado_por,
       (SELECT group_concat(metodo, '|') FROM pagos_venta WHERE venta_id = m.venta_id) AS metodos
FROM movimientos_stock m
LEFT JOIN ventas v ON v.id = m.venta_id
LEFT JOIN ordenes_compra o ON o.id = m.orden_id
WHERE m.producto_id = ?
ORDER BY m.creado_en DESC, m.id DESC''';

const _colorAjuste = Color(0xFF6E4A08);

/// Un movimiento de stock con el stock que quedó después de aplicarlo.
class _Mov {
  _Mov({
    required this.cantidad,
    required this.motivo,
    required this.fecha,
    this.ventaId,
    this.ticketTotal,
    this.ventaEstado,
    this.proveedor,
    this.metodo,
    this.causa,
    this.nota,
    this.creadoPor,
  });
  final double cantidad;
  final String motivo;
  final DateTime fecha;
  final String? ventaId;
  final double? ticketTotal;
  final String? ventaEstado;
  final String? proveedor;
  final String? metodo;
  final String? causa;
  final String? nota;
  final String? creadoPor;
  double stockDespues = 0;
  bool esPrimero = false;

  static _Mov fromRow(Map<String, dynamic> r) {
    final metodos = (r['metodos'] as String?)?.split('|').toSet();
    return _Mov(
      cantidad: aDouble(r['cantidad']) ?? 0,
      motivo: (r['motivo'] as String?) ?? '',
      fecha: fechaLocal(r['creado_en'] as String),
      ventaId: r['venta_id'] as String?,
      ticketTotal: aDouble(r['total']),
      ventaEstado: r['estado'] as String?,
      proveedor: r['proveedor'] as String?,
      metodo: metodos == null || metodos.isEmpty
          ? null
          : (metodos.length == 1 ? metodos.first : 'Mixto'),
      causa: r['causa'] as String?,
      nota: r['nota'] as String?,
      creadoPor: r['creado_por'] as String?,
    );
  }

  (String, Color, Color) get estilo => switch (motivo) {
    'venta' => ('Venta', AbakoColors.surfaceMuted, AbakoColors.textLabel),
    'compra' => ('Compra', AbakoColors.statusOkBg, AbakoColors.statusOkText),
    'ajuste' => ('Ajuste', AbakoColors.statusBajoBg, _colorAjuste),
    'anulacion' => (
      'Anulación',
      AbakoColors.statusAgotadoBg,
      AbakoColors.statusAgotadoText,
    ),
    'devolucion' => (
      'Devolución',
      const Color(0xFFE3EFF5),
      const Color(0xFF2D6A85),
    ),
    _ => (motivo, AbakoColors.surfaceMuted, AbakoColors.textLabel),
  };

  String get detalle {
    final ticket = ticketTotal == null
        ? 'ticket'
        : 'ticket de ${fmtPesos(ticketTotal!)}';
    return switch (motivo) {
      'venta' => [
        'Ticket${ticketTotal == null ? '' : ' de ${fmtPesos(ticketTotal!)}'}',
        ?metodo,
        if (ventaEstado == 'anulada') 'anulada',
      ].join(' · '),
      'anulacion' => 'Se anuló el $ticket',
      'compra' =>
        (proveedor ?? '').trim().isEmpty
            ? 'Orden de compra recibida'
            : 'Orden de compra · ${proveedor!.trim()}',
      // Los ajustes viejos (antes de Control de stock) no tienen causa.
      'ajuste' when causa == null =>
        esPrimero ? 'Stock inicial' : 'Ajuste manual',
      'ajuste' => [
        etiquetaCausa(causa),
        if (nota?.isNotEmpty ?? false) nota!,
        if (creadoPor != null) creadoPor!.split('@').first,
      ].join(' · '),
      'devolucion' => 'Devolución',
      _ => '',
    };
  }

  bool get abreTicket =>
      ventaId != null && (motivo == 'venta' || motivo == 'anulacion');
}

/// Lo que se calcula una vez por cada cambio de datos.
class _Ficha {
  _Ficha(Map<String, dynamic> producto, List<_Mov> movs)
    : nombre = (producto['nombre'] as String?) ?? '',
      categoria = producto['categoria'] as String?,
      precio = aDouble(producto['precio']) ?? 0,
      costo = aDouble(producto['costo']),
      minimo = aDouble(producto['stock_minimo']) ?? 0,
      activo = producto['activo'] == null || asBool(producto['activo']),
      movimientos = movs {
    // Stock después de cada movimiento: desde el actual hacia atrás.
    stock = movs.fold(0.0, (t, m) => t + m.cantidad);
    var despues = stock;
    for (final m in movs) {
      m.stockDespues = despues;
      despues -= m.cantidad;
    }
    if (movs.isNotEmpty) movs.last.esPrimero = true;

    final desde30 = soloDia(DateTime.now(), -29);
    final tickets = <String>{};
    for (final m in movs) {
      if (m.motivo == 'venta' && m.ventaEstado != 'anulada') {
        ultimaVenta ??= m.fecha;
        if (!m.fecha.isBefore(desde30)) {
          unidades30 += -m.cantidad;
          if (m.ventaId != null) tickets.add(m.ventaId!);
        }
      }
      if (m.motivo == 'compra') ultimaCompra ??= m;
    }
    tickets30 = tickets.length;
    _calcularFaltantes();
  }

  final String nombre;
  final String? categoria;
  final double precio;
  final double? costo;
  final double minimo;
  final bool activo;
  final List<_Mov> movimientos;
  late final double stock;
  double unidades30 = 0;
  late final int tickets30;
  DateTime? ultimaVenta;
  _Mov? ultimaCompra;

  // Última vez que el stock quedó en el mínimo o menos.
  DateTime? bajoDesde; // sigue bajo hoy
  DateTime? bajoInicio;
  DateTime? bajoFin;
  double bajoPiso = 0;

  bool _esBajo(double s) => s <= 0 || s <= minimo;

  void _calcularFaltantes() {
    DateTime? inicio;
    var piso = 0.0;
    for (final m in movimientos.reversed) {
      if (_esBajo(m.stockDespues)) {
        if (inicio == null) {
          inicio = m.fecha;
          piso = m.stockDespues;
        } else {
          piso = math.min(piso, m.stockDespues);
        }
      } else if (inicio != null) {
        bajoInicio = inicio;
        bajoFin = m.fecha;
        bajoPiso = piso;
        inicio = null;
      }
    }
    bajoDesde = inicio;
  }

  double get porDia => unidades30 / 30;
  double get ritmoSemanal => porDia * 7;
  int? get diasQueAlcanza =>
      porDia <= 0 || stock <= 0 ? null : (stock / porDia).floor();
  int? get margen => costo == null || precio <= 0
      ? null
      : ((precio - costo!) / precio * 100).round();
}

/// Ficha de un producto en el historial: stock, ritmo de venta y todos sus
/// movimientos (ventas, compras, ajustes, anulaciones) con el stock que quedó
/// después de cada uno.
class ProductoFicha extends StatefulWidget {
  const ProductoFicha({
    super.key,
    required this.productoId,
    required this.onVerTicket,
    this.ventaSeleccionada,
  });
  final String productoId;
  final void Function(String ventaId) onVerTicket;
  final String? ventaSeleccionada;

  @override
  State<ProductoFicha> createState() => _ProductoFichaState();
}

class _ProductoFichaState extends State<ProductoFicha> {
  static const _porPagina = 40;

  late Stream<ResultSet> _producto;
  late Stream<ResultSet> _movs;
  String? _tipo; // null = todos
  int _limite = _porPagina;

  @override
  void initState() {
    super.initState();
    _suscribir();
  }

  @override
  void didUpdateWidget(ProductoFicha old) {
    super.didUpdateWidget(old);
    if (old.productoId != widget.productoId) {
      _suscribir();
      _tipo = null;
      _limite = _porPagina;
    }
  }

  void _suscribir() {
    _producto = db.watch(_qProducto, parameters: [widget.productoId]);
    _movs = db.watch(_qMovimientos, parameters: [widget.productoId]);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<ResultSet>(
      stream: _producto,
      builder: (context, prodSnap) => StreamBuilder<ResultSet>(
        stream: _movs,
        builder: (context, movSnap) {
          if (!prodSnap.hasData || !movSnap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final producto = prodSnap.data!.firstOrNull;
          if (producto == null) {
            return Center(
              child: Text(
                'Este producto ya no existe.',
                style: txtBody(13.5, color: AbakoColors.textMuted),
              ),
            );
          }
          final ficha = _Ficha(
            producto,
            movSnap.data!.map(_Mov.fromRow).toList(),
          );
          return LayoutBuilder(
            builder: (context, c) => _contenido(ficha, c.maxWidth),
          );
        },
      ),
    );
  }

  Widget _contenido(_Ficha f, double ancho) {
    final ancha = ancho >= 640;
    final filtrados = _tipo == null
        ? f.movimientos
        : f.movimientos.where((m) => m.motivo == _tipo).toList();
    final visibles = filtrados.take(_limite).toList();
    final aviso = _aviso(f);
    final conteo = <String, int>{};
    for (final m in f.movimientos) {
      conteo[m.motivo] = (conteo[m.motivo] ?? 0) + 1;
    }

    return ListView(
      // A la derecha, lugar para la barra de scroll de escritorio.
      padding: EdgeInsets.only(bottom: 28, right: esEscritorio ? 12 : 0),
      children: [
        _Encabezado(ficha: f, ancha: ancha),
        const SizedBox(height: 12),
        _Kpis(ficha: f, ancho: ancho),
        if (aviso != null) ...[const SizedBox(height: 12), aviso],
        const SizedBox(height: 12),
        TarjetaHist(
          padding: EdgeInsets.fromLTRB(ancha ? 10 : 6, 14, ancha ? 10 : 6, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text(
                        'Movimientos de stock',
                        style: txtDisplay(17, weight: FontWeight.w600),
                      ),
                    ),
                    ChipFiltro(
                      label: 'Todos · ${f.movimientos.length}',
                      activo: _tipo == null,
                      onTap: () => setState(() => _tipo = null),
                    ),
                    for (final (motivo, label) in const [
                      ('venta', 'Ventas'),
                      ('compra', 'Compras'),
                      ('ajuste', 'Ajustes'),
                      ('anulacion', 'Anulaciones'),
                      ('devolucion', 'Devoluciones'),
                    ])
                      if ((conteo[motivo] ?? 0) > 0)
                        ChipFiltro(
                          label: '$label · ${conteo[motivo]}',
                          activo: _tipo == motivo,
                          onTap: () => setState(() {
                            _tipo = _tipo == motivo ? null : motivo;
                            _limite = _porPagina;
                          }),
                        ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (visibles.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'Todavía no tiene movimientos.',
                    textAlign: TextAlign.center,
                    style: txtBody(13.5, color: AbakoColors.textMuted),
                  ),
                ),
              if (ancha && visibles.isNotEmpty) const _CabeceraTabla(),
              for (final m in visibles)
                _MovRow(
                  mov: m,
                  minimo: f.minimo,
                  ancha: ancha,
                  seleccionado:
                      m.ventaId != null &&
                      m.ventaId == widget.ventaSeleccionada,
                  onTap: m.abreTicket
                      ? () => widget.onVerTicket(m.ventaId!)
                      : null,
                ),
              if (filtrados.length > visibles.length)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Center(
                    child: OutlinedButton(
                      onPressed: () => setState(() => _limite += _porPagina),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AbakoColors.textLabel,
                        side: const BorderSide(
                          color: AbakoColors.inputBorder,
                          width: 1.5,
                        ),
                        minimumSize: const Size(0, 42),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        'Ver anteriores (${filtrados.length - visibles.length} más)',
                        style: txtBody(
                          13.5,
                          weight: FontWeight.w600,
                          color: AbakoColors.textLabel,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget? _aviso(_Ficha f) {
    final min = fmtCant(f.minimo);
    String? texto;
    var urgente = false;
    if (f.bajoDesde != null) {
      urgente = true;
      texto = f.stock <= 0
          ? 'Sin stock desde el ${fmtDiaCorto(f.bajoDesde!).toLowerCase()}. Conviene reponer.'
          : 'Está en ${fmtCant(f.stock)} u. (mínimo $min) desde el ${fmtDiaCorto(f.bajoDesde!).toLowerCase()}. Conviene reponer.';
    } else if (f.bajoFin != null &&
        DateTime.now().difference(f.bajoFin!).inDays <= 60) {
      final dias = soloDia(
        f.bajoFin!,
      ).difference(soloDia(f.bajoInicio!)).inDays;
      final despues = dias <= 0
          ? 'el mismo día'
          : (dias == 1 ? 'un día después' : '$dias días después');
      texto =
          '${f.bajoPiso <= 0 ? 'Se quedó sin stock' : 'Quedó en ${fmtCant(f.bajoPiso)} u. (mínimo $min)'} '
          'el ${fmtDiaCorto(f.bajoInicio!).toLowerCase()} y se repuso el ${fmtDiaCorto(f.bajoFin!).toLowerCase()}, $despues.';
      final alcanza = f.diasQueAlcanza;
      if (alcanza != null) {
        texto +=
            ' Al ritmo actual, las ${fmtCant(f.stock)} u. alcanzan para ~$alcanza ${alcanza == 1 ? 'día' : 'días'}.';
      }
    }
    if (texto == null) return null;
    final fg = urgente && f.stock <= 0
        ? AbakoColors.statusAgotadoText
        : _colorAjuste;
    final bg = urgente && f.stock <= 0
        ? AbakoColors.statusAgotadoBg
        : AbakoColors.statusBajoBg;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, size: 19, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              texto,
              style: txtBody(13.5, weight: FontWeight.w600, color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

class _Encabezado extends StatelessWidget {
  const _Encabezado({required this.ficha, required this.ancha});
  final _Ficha ficha;
  final bool ancha;

  @override
  Widget build(BuildContext context) {
    final f = ficha;
    final (bg, fg, estado) = f.stock <= 0
        ? (
            AbakoColors.statusAgotadoBg,
            AbakoColors.statusAgotadoText,
            'agotado',
          )
        : (f.stock <= f.minimo
              ? (AbakoColors.statusBajoBg, _colorAjuste, 'stock bajo')
              : (AbakoColors.statusOkBg, AbakoColors.statusOkText, 'en stock'));
    final alcanza = f.diasQueAlcanza;
    final datos = [
      ?f.categoria,
      'precio ${fmtPesos(f.precio)}',
      if (f.costo != null) 'costo ${fmtPesos(f.costo!)}',
      if (f.margen != null) 'margen ${f.margen} %',
    ].join(' · ');

    final stockPill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${fmtCant(f.stock)} u.', style: txtDisplay(26, color: fg)),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                estado,
                style: txtBody(12.5, weight: FontWeight.w700, color: fg),
              ),
              Text(
                alcanza != null
                    ? 'alcanza ~$alcanza ${alcanza == 1 ? 'día' : 'días'}'
                    : 'mínimo ${fmtCant(f.minimo)}',
                style: txtBody(12.5, color: fg),
              ),
            ],
          ),
        ],
      ),
    );

    final boton = OutlinedButton.icon(
      onPressed: () {
        Navigator.of(context).popUntil((r) => r.isFirst);
        irASeccion(Secciones.inventario);
      },
      style: OutlinedButton.styleFrom(
        foregroundColor: AbakoColors.textDark,
        side: const BorderSide(color: AbakoColors.inputBorder, width: 1.5),
        minimumSize: const Size(0, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
      ),
      icon: const Icon(Icons.inventory_2_outlined, size: 18),
      label: Text(
        'Ver en Inventario',
        style: txtBody(13.5, weight: FontWeight.w700),
      ),
    );

    return TarjetaHist(
      child: Wrap(
        spacing: 22,
        runSpacing: 14,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: ancha ? 520 : double.infinity,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colorOf(f.nombre),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    monoOf(f.nombre),
                    style: txtDisplay(18, color: Colors.white),
                  ),
                ),
                const SizedBox(width: 14),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        f.nombre,
                        style: txtDisplay(
                          ancha ? 23 : 20,
                          weight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        datos,
                        style: txtBody(13, color: AbakoColors.textMuted),
                      ),
                      if (!f.activo)
                        Text(
                          'Dado de baja',
                          style: txtBody(
                            12.5,
                            weight: FontWeight.w700,
                            color: AbakoColors.statusAgotadoText,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [stockPill, boton],
          ),
        ],
      ),
    );
  }
}

class _Kpis extends StatelessWidget {
  const _Kpis({required this.ficha, required this.ancho});
  final _Ficha ficha;
  final double ancho;

  @override
  Widget build(BuildContext context) {
    final f = ficha;
    final compra = f.ultimaCompra;
    final ritmo = f.ritmoSemanal;
    final items = [
      (
        'Vendidas · últimos 30 días',
        '${fmtCant(f.unidades30)} u.',
        f.tickets30 == 0
            ? 'sin ventas'
            : 'en ${f.tickets30} ${f.tickets30 == 1 ? 'venta' : 'ventas'}',
      ),
      (
        'Facturado · últimos 30 días',
        fmtPesos(f.unidades30 * f.precio),
        'a precio actual',
      ),
      (
        'Ritmo de venta',
        ritmo == 0
            ? '—'
            : '${ritmo.toStringAsFixed(1).replaceAll('.', ',')} u./sem.',
        f.ultimaVenta == null
            ? 'nunca se vendió'
            : 'última venta: ${fmtDiaCorto(f.ultimaVenta!).toLowerCase()}',
      ),
      (
        'Última compra',
        compra == null ? '—' : '+${fmtCant(compra.cantidad)} u.',
        compra == null
            ? 'sin órdenes recibidas'
            : fmtDiaCorto(compra.fecha).toLowerCase(),
      ),
    ];
    final columnas = ancho >= 860 ? 4 : 2;
    const gap = 12.0;
    final w = (ancho - gap * (columnas - 1)) / columnas;
    return Wrap(
      spacing: gap,
      runSpacing: gap,
      children: [
        for (final (label, valor, sub) in items)
          SizedBox(
            width: w,
            child: TarjetaHist(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: txtBody(12.5, color: AbakoColors.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      valor,
                      style: txtDisplay(columnas == 4 ? 25 : 21),
                    ),
                  ),
                  Text(
                    sub,
                    style: txtBody(12.5, color: AbakoColors.textLabel),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

const _colFecha = 112.0;
const _colTipo = 108.0;
const _colCant = 84.0;
const _colStock = 104.0;

class _CabeceraTabla extends StatelessWidget {
  const _CabeceraTabla();

  @override
  Widget build(BuildContext context) {
    final s = txtEyebrow(color: AbakoColors.textMuted);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFECEAE3))),
      ),
      child: Row(
        children: [
          SizedBox(
            width: _colFecha,
            child: Text('FECHA', style: s),
          ),
          SizedBox(
            width: _colTipo,
            child: Text('TIPO', style: s),
          ),
          Expanded(child: Text('DETALLE', style: s)),
          SizedBox(
            width: _colCant,
            child: Text('CANTIDAD', style: s, textAlign: TextAlign.right),
          ),
          SizedBox(
            width: _colStock,
            child: Text('QUEDARON', style: s, textAlign: TextAlign.right),
          ),
        ],
      ),
    );
  }
}

class _MovRow extends StatelessWidget {
  const _MovRow({
    required this.mov,
    required this.minimo,
    required this.ancha,
    required this.seleccionado,
    required this.onTap,
  });
  final _Mov mov;
  final double minimo;
  final bool ancha;
  final bool seleccionado;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final m = mov;
    final (tipo, tipoBg, tipoFg) = m.estilo;
    final bajo = m.stockDespues <= 0 || m.stockDespues <= minimo;
    final cant = '${m.cantidad > 0 ? '+' : '−'}${fmtCant(m.cantidad.abs())}';
    final cantColor = m.cantidad > 0
        ? AbakoColors.statusOkText
        : AbakoColors.textDark;
    final stockBg = m.stockDespues <= 0
        ? AbakoColors.statusAgotadoBg
        : (bajo ? AbakoColors.statusBajoBg : AbakoColors.surfaceMuted);
    final stockFg = m.stockDespues <= 0
        ? AbakoColors.statusAgotadoText
        : (bajo ? _colorAjuste : AbakoColors.textDark);
    final stock = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: stockBg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        '${fmtCant(m.stockDespues)} u.',
        style: txtBody(13, weight: FontWeight.w700, color: stockFg),
      ),
    );
    final tipoBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: tipoBg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        tipo,
        style: txtBody(12.5, weight: FontWeight.w700, color: tipoFg),
      ),
    );

    final Widget fila;
    if (ancha) {
      fila = Row(
        children: [
          SizedBox(
            width: _colFecha,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fmtDiaCorto(m.fecha),
                  style: txtBody(13.5, weight: FontWeight.w600),
                ),
                Text(
                  fmtHora(m.fecha),
                  style: txtBody(12, color: AbakoColors.textMuted),
                ),
              ],
            ),
          ),
          SizedBox(
            width: _colTipo,
            child: Align(alignment: Alignment.centerLeft, child: tipoBadge),
          ),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    m.detalle,
                    style: txtBody(13.5, color: AbakoColors.textLabel),
                  ),
                ),
                if (onTap != null) ...[
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: AbakoColors.textMuted,
                  ),
                ],
              ],
            ),
          ),
          SizedBox(
            width: _colCant,
            child: Text(
              cant,
              textAlign: TextAlign.right,
              style: txtDisplay(15, color: cantColor),
            ),
          ),
          SizedBox(
            width: _colStock,
            child: Align(alignment: Alignment.centerRight, child: stock),
          ),
        ],
      );
    } else {
      fila = Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: tipoBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              m.cantidad > 0 ? '+' : '−',
              style: txtDisplay(16, color: tipoFg),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tipo, style: txtBody(14, weight: FontWeight.w600)),
                Text(
                  '${fmtDiaCorto(m.fecha)} · ${fmtHora(m.fecha)}',
                  style: txtBody(12.5, color: AbakoColors.textMuted),
                ),
                if (m.detalle.isNotEmpty)
                  Text(
                    m.detalle,
                    style: txtBody(12.5, color: AbakoColors.textLabel),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('$cant u.', style: txtDisplay(15, color: cantColor)),
              const SizedBox(height: 3),
              stock,
            ],
          ),
        ],
      );
    }

    return Material(
      color: seleccionado ? AbakoColors.statusOkBg : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: ancha ? 14 : 8,
            vertical: 10,
          ),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AbakoColors.surfaceMuted)),
          ),
          child: fila,
        ),
      ),
    );
  }
}
