import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3/common.dart' hide Row;

import '../../db.dart';
import '../../theme/abako_colors.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/formato.dart';
import '../../utils/plataforma.dart';
import '../../utils/product_avatar.dart';
import '../../widgets/barcode_scan_screen.dart';
import 'historial_comun.dart';
import 'historial_datos.dart';
import 'producto_ficha.dart';
import 'ticket_panel.dart';

/// Cuerpo del historial de ventas: buscador (producto, monto u hora),
/// filtros, resumen de lo filtrado y la lista agrupada por día. En
/// escritorio el ticket elegido se ve al costado; elegir un producto muestra
/// su ficha con todos los movimientos de stock.
class HistorialVista extends StatefulWidget {
  const HistorialVista({super.key});

  @override
  State<HistorialVista> createState() => _HistorialVistaState();
}

class _HistorialVistaState extends State<HistorialVista> {
  static const _anchoPanel = 400.0;

  final _buscarCtrl = TextEditingController();
  final _buscarFocus = FocusNode();

  Periodo _periodo = const Periodo(TipoPeriodo.semana);
  String? _metodo; // null = todos
  String?
  _estado; // null = todas · 'validas' · 'pendiente_revision' · 'anulada'
  String? _productoId;
  String? _ventaSel;

  final _subs = <StreamSubscription<ResultSet>>[];
  ResultSet? _rVentas;
  ResultSet? _rLineas;
  ResultSet? _rPagos;
  List<VentaHist>? _ventas;
  List<ProductoBuscado> _productos = const [];

  @override
  void initState() {
    super.initState();
    _subs.add(
      db.watch(qProductosBusqueda).listen((r) {
        if (mounted) {
          setState(() => _productos = r.map(ProductoBuscado.fromRow).toList());
        }
      }),
    );
    _suscribirPeriodo();
    _buscarFocus.addListener(() => setState(() {}));
    if (esEscritorio) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _buscarFocus.requestFocus(),
      );
    }
  }

  @override
  void dispose() {
    for (final s in [..._subs, ..._subsPeriodo]) {
      s.cancel();
    }
    _buscarCtrl.dispose();
    _buscarFocus.dispose();
    super.dispose();
  }

  // Las tres consultas del período (ventas, productos vendidos y pagos) se
  // escuchan por separado y se arman juntas cuando llegaron las tres.
  final _subsPeriodo = <StreamSubscription<ResultSet>>[];

  void _suscribirPeriodo() {
    for (final s in _subsPeriodo) {
      s.cancel();
    }
    _subsPeriodo.clear();
    _rVentas = _rLineas = _rPagos = null;
    _ventas = null;
    final p = _periodo.parametros(DateTime.now());
    void escuchar(String sql, void Function(ResultSet) guardar) {
      _subsPeriodo.add(
        db.watch(sql, parameters: p).listen((r) {
          if (!mounted) return;
          setState(() {
            guardar(r);
            if (_rVentas != null && _rLineas != null && _rPagos != null) {
              _ventas = armarVentas(_rVentas!, _rLineas!, _rPagos!);
            }
          });
        }),
      );
    }

    escuchar(qVentasPeriodo, (r) => _rVentas = r);
    escuchar(qLineasPeriodo, (r) => _rLineas = r);
    escuchar(qPagosPeriodo, (r) => _rPagos = r);
  }

  void _cambiarPeriodo(Periodo p) {
    if (p == _periodo) return;
    setState(() {
      _periodo = p;
      _ventaSel = null;
      _suscribirPeriodo();
    });
  }

  Future<void> _elegirFechas() async {
    final ahora = DateTime.now();
    final elegido = await showDateRangePicker(
      context: context,
      firstDate: DateTime(ahora.year - 5),
      lastDate: ahora,
      initialDateRange: _periodo.tipo == TipoPeriodo.rango
          ? DateTimeRange(
              start: _periodo.rangoDesde!,
              end: _periodo.rangoHasta!,
            )
          : DateTimeRange(start: soloDia(ahora, -6), end: ahora),
    );
    if (elegido != null) {
      _cambiarPeriodo(
        Periodo(
          TipoPeriodo.rango,
          rangoDesde: elegido.start,
          rangoHasta: elegido.end,
        ),
      );
    }
  }

  void _verProducto(String id) {
    setState(() {
      _productoId = id;
      _buscarCtrl.clear();
    });
  }

  void _quitarProducto() {
    setState(() {
      _productoId = null;
      _ventaSel = null;
    });
    _buscarFocus.requestFocus();
  }

  void _abrirVenta(String ventaId, bool ancho) {
    if (ancho) {
      setState(() => _ventaSel = ventaId);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            TicketPage(ventaId: ventaId, onVerProducto: _verProducto),
      ),
    );
  }

  Future<void> _escanear() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScanScreen()),
    );
    if (code == null || !mounted) return;
    final p = _productos.where((p) => p.sku == code).firstOrNull;
    if (p == null) {
      mostrarSnack(
        context,
        'No hay ningún producto con el código $code',
        kind: SnackKind.info,
      );
      return;
    }
    _verProducto(p.id);
  }

  void _escape() {
    if (_buscarCtrl.text.isNotEmpty) {
      setState(() => _buscarCtrl.clear());
    } else if (_productoId != null) {
      _quitarProducto();
    }
  }

  bool _pasaFiltros(VentaHist v) {
    if (_metodo != null && !v.pagos.any((p) => p.metodo == _metodo)) {
      return false;
    }
    return switch (_estado) {
      'validas' => !v.anulada,
      null => true,
      final e => v.estado == e,
    };
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f2): () =>
            _buscarFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _buscarFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.escape): _escape,
      },
      child: Focus(
        autofocus: !esEscritorio,
        child: LayoutBuilder(
          builder: (context, c) {
            final ancho = c.maxWidth >= 980;
            final pad = ancho ? 28.0 : 16.0;
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1400),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        pad,
                        ancho ? 20 : 14,
                        pad,
                        10,
                      ),
                      child: _buscador(ancho),
                    ),
                    // Los filtros de período y pago son de la lista de
                    // ventas; la ficha del producto muestra todo su historial.
                    if (_productoId == null) _filtros(ancho, pad),
                    const SizedBox(height: 12),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: pad),
                        child: ancho
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: _izquierda(ancho)),
                                  const SizedBox(width: 16),
                                  SizedBox(
                                    width: _anchoPanel,
                                    child: _panelTicket(),
                                  ),
                                ],
                              )
                            : _izquierda(ancho),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // ------------------------------------------------------------ buscador

  Widget _buscador(bool ancho) {
    final producto = _productoId == null
        ? null
        : _productos.where((p) => p.id == _productoId).firstOrNull;
    final enfocado = _buscarFocus.hasFocus;
    return Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: enfocado || producto != null
              ? AbakoColors.accentGreen
              : AbakoColors.inputBorder,
          width: 2,
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.search_rounded,
            size: 21,
            color: AbakoColors.textMuted,
          ),
          const SizedBox(width: 10),
          if (producto != null) ...[
            Flexible(
              flex: 0,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: ancho ? 380 : 190),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(11, 4, 4, 4),
                  decoration: BoxDecoration(
                    color: AbakoColors.statusOkBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          ancho
                              ? 'Producto: ${producto.nombre}'
                              : producto.nombre,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: txtBody(
                            14,
                            weight: FontWeight.w700,
                            color: AbakoColors.statusOkText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        onPressed: _quitarProducto,
                        tooltip: 'Quitar producto (Esc)',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 17,
                          color: AbakoColors.statusOkText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: TextField(
              controller: _buscarCtrl,
              focusNode: _buscarFocus,
              onChanged: (t) => setState(() {
                if (t.isNotEmpty && _productoId != null) _productoId = null;
              }),
              onSubmitted: (_) {
                final sug = productosQueCoinciden(
                  _productos,
                  Busqueda(_buscarCtrl.text),
                );
                if (sug.length == 1) _verProducto(sug.first.id);
                _buscarFocus.requestFocus();
              },
              textInputAction: TextInputAction.search,
              style: txtBody(15.5),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: producto != null
                    ? 'Buscar otro producto…'
                    : (ancho
                          ? 'Buscá un producto, un monto (19.500) o una hora (13:24)…'
                          : 'Producto, monto u hora…'),
                hintStyle: txtBody(15, color: AbakoColors.placeholder),
              ),
            ),
          ),
          if (_buscarCtrl.text.isNotEmpty)
            IconButton(
              onPressed: () => setState(() => _buscarCtrl.clear()),
              tooltip: 'Borrar (Esc)',
              icon: const Icon(
                Icons.close_rounded,
                size: 19,
                color: AbakoColors.textMuted,
              ),
            )
          else if (esEscritorio)
            Container(
              margin: const EdgeInsets.only(right: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: AbakoColors.surfaceMuted,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                'F2',
                style: txtBody(
                  12,
                  weight: FontWeight.w700,
                  color: AbakoColors.textMuted,
                ),
              ),
            )
          else
            IconButton(
              onPressed: _escanear,
              tooltip: 'Escanear código',
              icon: const Icon(
                Icons.qr_code_scanner_rounded,
                size: 21,
                color: AbakoColors.textDark,
              ),
              style: IconButton.styleFrom(
                backgroundColor: AbakoColors.surfaceMuted,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ filtros

  Widget _filtros(bool ancho, double pad) {
    Widget etiqueta(String t) => Padding(
      padding: const EdgeInsets.only(right: 2),
      child: Center(
        widthFactor: 1,
        child: Text(
          t,
          style: txtBody(
            12.5,
            weight: FontWeight.w700,
            color: AbakoColors.textLabel,
          ),
        ),
      ),
    );
    Widget separador() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Center(
        widthFactor: 1,
        child: Container(width: 1, height: 24, color: const Color(0xFFD6D2C8)),
      ),
    );
    final esRango = _periodo.tipo == TipoPeriodo.rango;
    final estadoLabel = switch (_estado) {
      'validas' => 'Sin anuladas',
      'pendiente_revision' => 'Pendientes',
      'anulada' => 'Anuladas',
      _ => 'Todas',
    };

    final chips = <Widget>[
      if (ancho) etiqueta('Período'),
      for (final (tipo, label) in const [
        (TipoPeriodo.hoy, 'Hoy'),
        (TipoPeriodo.ayer, 'Ayer'),
        (TipoPeriodo.semana, '7 días'),
        (TipoPeriodo.mes, 'Este mes'),
        (TipoPeriodo.todo, 'Todo'),
      ])
        ChipFiltro(
          label: label,
          activo: _periodo.tipo == tipo,
          onTap: () => _cambiarPeriodo(Periodo(tipo)),
        ),
      ChipFiltro(
        label: esRango ? _periodo.titulo(DateTime.now()) : 'Elegir fechas',
        icono: Icons.calendar_month_outlined,
        activo: esRango,
        onTap: _elegirFechas,
      ),
      separador(),
      if (ancho) etiqueta('Pago'),
      for (final (metodo, label) in [
        (null, ancho ? 'Todos' : 'Todo pago'),
        ('Efectivo', 'Efectivo'),
        ('Transferencia', 'Transferencia'),
        ('Tarjeta', 'Tarjeta'),
      ])
        ChipFiltro(
          label: label,
          activo: _metodo == metodo,
          onTap: () => setState(() => _metodo = metodo),
        ),
      separador(),
      PopupMenuButton<String?>(
        tooltip: 'Estado de la venta',
        onSelected: (e) => setState(() => _estado = e == 'todas' ? null : e),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'todas', child: Text('Todas')),
          PopupMenuItem(value: 'validas', child: Text('Sin anuladas')),
          PopupMenuItem(
            value: 'pendiente_revision',
            child: Text('Pendientes de revisión'),
          ),
          PopupMenuItem(value: 'anulada', child: Text('Anuladas')),
        ],
        child: IgnorePointer(
          child: ChipFiltro(
            label: 'Estado: ${estadoLabel.toLowerCase()}',
            activo: _estado != null,
            onTap: () {},
          ),
        ),
      ),
    ];

    if (ancho) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: pad),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: chips,
        ),
      );
    }
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: pad),
        itemCount: chips.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) => chips[i],
      ),
    );
  }

  // ------------------------------------------------------------ columna principal

  Widget _izquierda(bool ancho) {
    final productoId = _productoId;
    if (productoId != null) {
      return ProductoFicha(
        productoId: productoId,
        ventaSeleccionada: ancho ? _ventaSel : null,
        onVerTicket: (id) => _abrirVenta(id, ancho),
      );
    }
    final ventas = _ventas;
    if (ventas == null) return const Center(child: CircularProgressIndicator());

    final busqueda = Busqueda(_buscarCtrl.text);
    final filtradas = ventas
        .where((v) => busqueda.coincide(v) && _pasaFiltros(v))
        .toList();
    final dias = agruparPorDia(filtradas);
    final sugerencias = productosQueCoinciden(
      _productos,
      busqueda,
      max: ancho ? 4 : 3,
    );
    final ahora = DateTime.now();

    return CustomScrollView(
      slivers: [
        SliverPadding(
          // Lugar para la barra de scroll de escritorio, que se dibuja encima.
          padding: EdgeInsets.only(right: esEscritorio ? 12 : 0),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: _Resumen(
                  resumen: ResumenVentas(filtradas),
                  titulo: _tituloResumen(busqueda, ahora),
                ),
              ),
              if (sugerencias.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _Sugerencias(
                      productos: sugerencias,
                      ancho: ancho,
                      onElegir: _verProducto,
                    ),
                  ),
                ),
              if (dias.isEmpty)
                SliverToBoxAdapter(child: _sinResultados(busqueda))
              else
                SliverList.builder(
                  itemCount: dias.length,
                  itemBuilder: (context, i) => Padding(
                    padding: EdgeInsets.only(
                      top: 12,
                      bottom: i == dias.length - 1 ? 28 : 0,
                    ),
                    child: _DiaCard(
                      dia: dias[i],
                      titulo: dias[i].titulo(ahora),
                      ancho: ancho,
                      seleccionada: ancho
                          ? (_ventaSel ?? filtradas.firstOrNull?.id)
                          : null,
                      onTap: (v) => _abrirVenta(v.id, ancho),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _tituloResumen(Busqueda b, DateTime ahora) {
    final base = _periodo.titulo(ahora);
    return b.vacia ? base : '$base · coinciden con “${b.crudo}”';
  }

  Widget _sinResultados(Busqueda b) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TarjetaHist(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          children: [
            const Icon(
              Icons.receipt_long_outlined,
              size: 30,
              color: AbakoColors.textMuted,
            ),
            const SizedBox(height: 8),
            Text(
              b.vacia
                  ? 'No hay ventas en este período.'
                  : 'Ninguna venta de este período coincide con “${b.crudo}”.',
              textAlign: TextAlign.center,
              style: txtBody(14, color: AbakoColors.textLabel),
            ),
            if (_periodo.tipo != TipoPeriodo.todo) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () =>
                    _cambiarPeriodo(const Periodo(TipoPeriodo.todo)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AbakoColors.statusOkText,
                  side: const BorderSide(
                    color: AbakoColors.accentGreen,
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Text(
                  'Buscar en todas las fechas',
                  style: txtBody(
                    13.5,
                    weight: FontWeight.w700,
                    color: AbakoColors.statusOkText,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------ ticket al costado

  Widget _panelTicket() {
    String? id = _ventaSel;
    if (id == null && _productoId == null) {
      final b = Busqueda(_buscarCtrl.text);
      id = _ventas
          ?.where((v) => b.coincide(v) && _pasaFiltros(v))
          .firstOrNull
          ?.id;
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: id == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.receipt_long_outlined,
                      size: 32,
                      color: AbakoColors.textMuted,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _productoId != null
                          ? 'Tocá una venta de la lista para ver su ticket.'
                          : 'Elegí una venta para ver el ticket.',
                      textAlign: TextAlign.center,
                      style: txtBody(13.5, color: AbakoColors.textLabel),
                    ),
                  ],
                ),
              ),
            )
          : TicketPanel(ventaId: id, onVerProducto: _verProducto),
    );
  }
}

class _Resumen extends StatelessWidget {
  const _Resumen({required this.resumen, required this.titulo});
  final ResumenVentas resumen;
  final String titulo;

  @override
  Widget build(BuildContext context) {
    final r = resumen;
    final metodos = r.metodos;
    final totalMetodos = metodos.fold(0.0, (t, e) => t + e.value);
    final totales = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(titulo, style: txtBody(12.5, color: AbakoColors.textMuted)),
        const SizedBox(height: 2),
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            Text(fmtPesos(r.total), style: txtDisplay(30)),
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '${r.cantidad}',
                      style: txtBody(14, weight: FontWeight.w700),
                    ),
                    TextSpan(text: r.cantidad == 1 ? ' venta' : ' ventas'),
                    if (r.cantidad > 0) ...[
                      const TextSpan(text: ' · promedio '),
                      TextSpan(
                        text: fmtPesos(r.promedio),
                        style: txtBody(14, weight: FontWeight.w700),
                      ),
                    ],
                  ],
                ),
                style: txtBody(14, color: AbakoColors.textLabel),
              ),
            ),
          ],
        ),
      ],
    );
    final barras = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (metodos.isNotEmpty) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: SizedBox(
              height: 9,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, e) in metodos.indexed) ...[
                    if (i > 0) const SizedBox(width: 2),
                    Expanded(
                      flex: (e.value / totalMetodos * 1000).round().clamp(
                        15,
                        1000,
                      ),
                      child: ColoredBox(color: colorMetodo(e.key)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 9),
        ],
        Wrap(
          spacing: 20,
          runSpacing: 6,
          children: [
            for (final e in metodos)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: colorMetodo(e.key),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    '${e.key} ',
                    style: txtBody(13, color: AbakoColors.textLabel),
                  ),
                  Text(
                    fmtPesos(e.value),
                    style: txtBody(13, weight: FontWeight.w700),
                  ),
                ],
              ),
            if (r.anuladas > 0)
              Text(
                '${r.anuladas} ${r.anuladas == 1 ? 'anulada' : 'anuladas'} (${fmtPesos(r.totalAnuladas)}) no suman',
                style: txtBody(13, color: AbakoColors.textMuted),
              ),
          ],
        ),
      ],
    );
    final conBarras = metodos.isNotEmpty || r.anuladas > 0;
    return TarjetaHist(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: LayoutBuilder(
        builder: (context, c) => c.maxWidth >= 640
            ? Row(
                children: [
                  totales,
                  if (conBarras) ...[
                    const SizedBox(width: 36),
                    Expanded(child: barras),
                  ],
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  totales,
                  if (conBarras) ...[const SizedBox(height: 14), barras],
                ],
              ),
      ),
    );
  }
}

class _Sugerencias extends StatelessWidget {
  const _Sugerencias({
    required this.productos,
    required this.ancho,
    required this.onElegir,
  });
  final List<ProductoBuscado> productos;
  final bool ancho;
  final void Function(String id) onElegir;

  @override
  Widget build(BuildContext context) {
    return TarjetaHist(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
            child: Text(
              'PRODUCTOS',
              style: txtEyebrow(color: AbakoColors.textMuted),
            ),
          ),
          for (final p in productos)
            InkWell(
              onTap: () => onElegir(p.id),
              borderRadius: BorderRadius.circular(11),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colorOf(p.nombre),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        monoOf(p.nombre),
                        style: txtDisplay(12.5, color: Colors.white),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.nombre,
                            style: txtBody(14.5, weight: FontWeight.w600),
                          ),
                          Text(
                            [
                              ?p.categoria,
                              'stock ${fmtCant(p.stock)}',
                              '${fmtCant(p.vendidas)} vendidas',
                              if (!p.activo) 'dado de baja',
                            ].join(' · '),
                            style: txtBody(12.5, color: AbakoColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                    if (ancho)
                      Text(
                        'Ver movimientos →',
                        style: txtBody(
                          13,
                          weight: FontWeight.w700,
                          color: AbakoColors.statusOkText,
                        ),
                      )
                    else
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: AbakoColors.textMuted,
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DiaCard extends StatelessWidget {
  const _DiaCard({
    required this.dia,
    required this.titulo,
    required this.ancho,
    required this.seleccionada,
    required this.onTap,
  });
  final DiaVentas dia;
  final String titulo;
  final bool ancho;
  final String? seleccionada;
  final void Function(VentaHist v) onTap;

  @override
  Widget build(BuildContext context) {
    return TarjetaHist(
      padding: const EdgeInsets.fromLTRB(6, 12, 6, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: Text(titulo, style: txtEyebrow())),
                const SizedBox(width: 10),
                Text(
                  dia.subtitulo,
                  style: txtBody(13, color: AbakoColors.textLabel),
                ),
              ],
            ),
          ),
          for (final v in dia.ventas)
            _VentaRow(
              venta: v,
              ancho: ancho,
              seleccionada: v.id == seleccionada,
              onTap: () => onTap(v),
            ),
        ],
      ),
    );
  }
}

class _VentaRow extends StatelessWidget {
  const _VentaRow({
    required this.venta,
    required this.ancho,
    required this.seleccionada,
    required this.onTap,
  });
  final VentaHist venta;
  final bool ancho;
  final bool seleccionada;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final v = venta;
    final metodo = v.metodo;
    final estado = switch (v.estado) {
      'anulada' => ('Anulada', AbakoColors.textMuted),
      'pendiente_revision' => (
        'Pendiente de revisión',
        AbakoColors.statusAgotadoText,
      ),
      'revisada' => ('Revisada', AbakoColors.statusOkText),
      _ => null,
    };
    final total = Text(
      fmtPesos(v.total),
      style: txtDisplay(
        15,
        color: v.anulada ? AbakoColors.textMuted : AbakoColors.textDark,
      ).copyWith(decoration: v.anulada ? TextDecoration.lineThrough : null),
    );

    final Widget fila;
    if (ancho) {
      fila = Row(
        children: [
          SizedBox(
            width: 54,
            child: Text(fmtHora(v.creadoEn), style: txtDisplay(14.5)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  v.resumen,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: txtBody(14),
                ),
                if (estado != null)
                  Text(
                    estado.$1,
                    style: txtBody(
                      12,
                      weight: FontWeight.w600,
                      color: estado.$2,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 128,
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: colorMetodo(metodo),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    metodo,
                    style: txtBody(13, color: AbakoColors.textLabel),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 92,
            child: Align(alignment: Alignment.centerRight, child: total),
          ),
        ],
      );
    } else {
      final ini = switch (metodo) {
        'Efectivo' => 'EF',
        'Transferencia' => 'TR',
        'Tarjeta' => 'TA',
        'Mixto' => 'MX',
        _ => '—',
      };
      fila = Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colorMetodo(metodo).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              ini,
              style: txtBody(
                11.5,
                weight: FontWeight.w800,
                color: AbakoColors.textDark,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  v.resumen,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: txtBody(14, weight: FontWeight.w600),
                ),
                Text(
                  [fmtHora(v.creadoEn), metodo, ?estado?.$1].join(' · '),
                  style: txtBody(
                    12.5,
                    color: estado != null && v.estado == 'pendiente_revision'
                        ? AbakoColors.statusAgotadoText
                        : AbakoColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          total,
        ],
      );
    }

    return Material(
      color: seleccionada ? AbakoColors.statusOkBg : Colors.transparent,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: ancho ? 11 : 9,
          ),
          child: fila,
        ),
      ),
    );
  }
}
