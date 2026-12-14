import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sqlite3/common.dart' hide Row;

import '../db.dart';
import '../theme/abako_colors.dart';
import '../utils/formato.dart';
import '../utils/plataforma.dart';
import 'compras/compras_datos.dart';
import 'compras/orden_detalle_page.dart';
import 'compras/orden_editor_page.dart';
import 'compras/recibir_orden_page.dart';
import 'historial/historial_comun.dart';

/// Botón de entrada a Órdenes de compra, para usar en el header de Inventario
/// (no tiene ítem propio en el nav, se llega desde acá).
class OrdenesCompraButton extends StatelessWidget {
  const OrdenesCompraButton({super.key});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const OrdenesCompraPage())),
      style: OutlinedButton.styleFrom(
        foregroundColor: AbakoColors.textLabel,
        side: BorderSide(color: AbakoColors.inputBorder, width: 1.5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: const Icon(Icons.local_shipping_outlined, size: 17),
      label: Text(
        'Órdenes de compra',
        style: GoogleFonts.plusJakartaSans(
          fontWeight: FontWeight.w600,
          fontSize: 13.5,
        ),
      ),
    );
  }
}

enum _Filtro { todas, borrador, pendiente, recibida, cancelada }

/// Lista de órdenes: borradores (se guardan solos), las que esperan
/// mercadería, recibidas y canceladas.
class OrdenesCompraPage extends StatefulWidget {
  const OrdenesCompraPage({super.key});

  @override
  State<OrdenesCompraPage> createState() => _OrdenesCompraPageState();
}

class _OrdenesCompraPageState extends State<OrdenesCompraPage> {
  List<OrdenCompra>? _ordenes;
  int _paraReponer = 0;
  _Filtro _filtro = _Filtro.todas;
  bool _verAnteriores = false;
  final _subs = <StreamSubscription<ResultSet>>[];

  @override
  void initState() {
    super.initState();
    final desde30 = isoDia(DateTime.now().subtract(const Duration(days: 30)));
    // Canceladas y borradores de más de 60 días se borran solos.
    limpiarOrdenesViejas();
    _subs.addAll([
      db.watch(qOrdenes).listen((r) {
        setState(() => _ordenes = r.map(OrdenCompra.fromRow).toList());
      }),
      db.watch(qProductosCompra, parameters: [desde30]).listen((r) {
        final ps = r.map(ProductoCompra.fromRow);
        setState(
          () => _paraReponer = ps
              .where((p) => p.stock <= 0 || p.stock <= p.stockMinimo)
              .length,
        );
      }),
    ]);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  void _abrir(Widget pagina) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => pagina));

  Future<void> _eliminar(OrdenCompra o) async {
    final ok = await confirmarEliminarOrden(context, o);
    if (ok) await eliminarOrden(o.id);
  }

  void _abrirOrden(OrdenCompra o) => _abrir(
    o.esBorrador
        ? OrdenEditorPage(ordenId: o.id)
        : OrdenDetallePage(ordenId: o.id),
  );

  @override
  Widget build(BuildContext context) {
    final ordenes = _ordenes;
    return Scaffold(
      backgroundColor: AbakoColors.creamOuter,
      appBar: AppBar(
        backgroundColor: AbakoColors.panelGreen,
        foregroundColor: AbakoColors.creamText,
        title: Text(
          'Órdenes de compra',
          style: txtDisplay(19, color: AbakoColors.creamText),
        ),
      ),
      body: ordenes == null
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, c) => _contenido(ordenes, c.maxWidth),
            ),
    );
  }

  Widget _contenido(List<OrdenCompra> ordenes, double ancho) {
    final angosto = ancho < 700;
    final gutter = angosto ? 16.0 : 32.0;
    final ahora = DateTime.now();
    final recibidasMes = ordenes.where(
      (o) =>
          o.estado == 'recibida' &&
          o.recibidaEn != null &&
          o.recibidaEn!.year == ahora.year &&
          o.recibidaEn!.month == ahora.month,
    );
    final compradoMes = recibidasMes.fold(0.0, (t, o) => t + o.total);
    final borradores = ordenes.where((o) => o.esBorrador).length;
    final pendientes = ordenes.where((o) => o.esPendiente).toList();
    final masVieja = pendientes.isEmpty
        ? 0
        : pendientes
              .map((o) => o.diasEsperando)
              .reduce((a, b) => a > b ? a : b);
    // Las recibidas de hace más de 60 días no se borran (el stock que
    // sumaron las referencia), solo se ocultan hasta tocar "Ver anteriores".
    final limiteViejas = ahora.subtract(
      const Duration(days: diasOrdenesViejas),
    );
    bool vieja(OrdenCompra o) =>
        o.estado == 'recibida' && o.creadoEn.isBefore(limiteViejas);
    final ocultas = _verAnteriores ? 0 : ordenes.where(vieja).length;
    final filtradas =
        ordenes
            .where((o) => _verAnteriores || !vieja(o))
            .where(
              (o) => switch (_filtro) {
                _Filtro.todas => true,
                _Filtro.borrador => o.esBorrador,
                _Filtro.pendiente => o.esPendiente,
                _Filtro.recibida => o.estado == 'recibida',
                _Filtro.cancelada => o.estado == 'cancelada',
              },
            )
            .toList()
          // Borradores y pendientes primero: es lo que hay que resolver.
          ..sort((a, b) {
            int peso(OrdenCompra o) =>
                o.esBorrador ? 0 : (o.esPendiente ? 1 : 2);
            final p = peso(a).compareTo(peso(b));
            return p != 0 ? p : b.creadoEn.compareTo(a.creadoEn);
          });

    final botones = Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        OutlinedButton(
          onPressed: () => _abrir(const OrdenEditorPage(conSugeridos: true)),
          style: _contorno(AbakoColors.textLabel, AbakoColors.inputBorder),
          child: Text(
            'Pedido sugerido',
            style: txtBody(14, weight: FontWeight.w600),
          ),
        ),
        OutlinedButton.icon(
          onPressed: () => _abrir(const OrdenEditorPage()),
          style: _contorno(AbakoColors.statusOkText, AbakoColors.accentGreen),
          icon: const Icon(Icons.add, size: 18),
          label: Text(
            'Nueva orden',
            style: txtBody(14, weight: FontWeight.w700),
          ),
        ),
        FilledButton.icon(
          onPressed: () => _abrir(const OrdenEditorPage(paraRecibir: true)),
          style: FilledButton.styleFrom(
            backgroundColor: AbakoColors.accentGreen,
            minimumSize: const Size(0, 46),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          icon: const Icon(Icons.inventory_2_outlined, size: 18),
          label: Text(
            'Cargar mercadería que llegó',
            style: txtBody(14, weight: FontWeight.w700, color: Colors.white),
          ),
        ),
      ],
    );

    Widget kpi(
      String eyebrow,
      String valor,
      String bajada, {
      bool verde = false,
      Color? color,
    }) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: verde ? AbakoColors.panelGreen : AbakoColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            eyebrow,
            style: txtEyebrow(
              color: verde ? AbakoColors.onPanelMuted : AbakoColors.textLabel,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            valor,
            style: txtDisplay(
              26,
              color: verde
                  ? AbakoColors.creamText
                  : (color ?? AbakoColors.textDark),
            ),
          ),
          Text(
            bajada,
            style: txtBody(
              12.5,
              color: verde
                  ? AbakoColors.verdeSuave
                  : (color ?? AbakoColors.textMuted),
            ),
          ),
        ],
      ),
    );
    final kpis = [
      kpi(
        'COMPRADO ESTE MES',
        fmtPesos(compradoMes),
        '${recibidasMes.length} recepciones',
        verde: true,
      ),
      kpi('BORRADORES', '$borradores', 'se guardan solos'),
      kpi(
        'ESPERANDO MERCADERÍA',
        '${pendientes.length}',
        pendientes.isEmpty
            ? 'nada pendiente'
            : 'la más vieja, hace $masVieja días',
        color: pendientes.isEmpty ? null : AbakoColors.statusBajoText,
      ),
      kpi('PARA REPONER', '$_paraReponer', 'bajo stock o agotados'),
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(
        gutter,
        18,
        gutter + (esEscritorio ? 12 : 0),
        32,
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1300),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                botones,
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, c) {
                    final cols = angosto ? 2 : 4;
                    final w = (c.maxWidth - 12.0 * (cols - 1)) / cols;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final k in kpis) SizedBox(width: w, child: k),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 16),
                TarjetaHist(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final (f, label) in [
                            (_Filtro.todas, 'Todas'),
                            (_Filtro.borrador, 'Borradores'),
                            (_Filtro.pendiente, 'Esperando mercadería'),
                            (_Filtro.recibida, 'Recibidas'),
                            (_Filtro.cancelada, 'Canceladas'),
                          ])
                            ChipFiltro(
                              label: label,
                              activo: _filtro == f,
                              onTap: () => setState(() => _filtro = f),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (filtradas.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Text(
                            'No hay órdenes con este filtro.',
                            style: txtBody(14, color: AbakoColors.textMuted),
                          ),
                        )
                      else
                        for (final o in filtradas)
                          _FilaOrden(
                            orden: o,
                            compacta: angosto,
                            onAbrir: () => _abrirOrden(o),
                            onAccion: () => o.esPendiente
                                ? _abrir(RecibirOrdenPage(ordenId: o.id))
                                : _abrirOrden(o),
                            onEliminar: sePuedeEliminar(o)
                                ? () => _eliminar(o)
                                : null,
                          ),
                      if (ocultas > 0)
                        Center(
                          child: TextButton(
                            onPressed: () =>
                                setState(() => _verAnteriores = true),
                            child: Text(
                              'Ver anteriores ($ocultas recibidas de hace más de $diasOrdenesViejas días)',
                              style: txtBody(
                                13.5,
                                weight: FontWeight.w600,
                                color: AbakoColors.statusOkText,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  ButtonStyle _contorno(Color fg, Color borde) => OutlinedButton.styleFrom(
    foregroundColor: fg,
    backgroundColor: AbakoColors.surface,
    side: BorderSide(color: borde, width: 1.5),
    minimumSize: const Size(0, 46),
    padding: const EdgeInsets.symmetric(horizontal: 16),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  );
}

class _FilaOrden extends StatelessWidget {
  const _FilaOrden({
    required this.orden,
    required this.compacta,
    required this.onAbrir,
    required this.onAccion,
    required this.onEliminar,
  });
  final OrdenCompra orden;
  final bool compacta;
  final VoidCallback onAbrir;
  final VoidCallback onAccion;
  // null en las recibidas: no se pueden eliminar.
  final VoidCallback? onEliminar;

  @override
  Widget build(BuildContext context) {
    final o = orden;
    final (bg, fg, estado) = estiloEstadoOrden(o.estado);
    final detalle = switch (o.estado) {
      'borrador' => 'se guarda solo',
      'pendiente' =>
        o.diasEsperando == 0
            ? 'confirmada hoy'
            : 'hace ${o.diasEsperando} día${o.diasEsperando == 1 ? '' : 's'}',
      'recibida' =>
        o.recibidaEn == null ? '' : 'el ${fmtDiaMes(o.recibidaEn!)}',
      _ => '',
    };
    final accion = switch (o.estado) {
      'borrador' => 'Seguir cargando',
      'pendiente' => 'Recibir',
      _ => null,
    };
    final sinProveedor = (o.proveedor ?? '').trim().isEmpty;
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        estado,
        style: txtBody(12.5, weight: FontWeight.w700, color: fg),
      ),
    );
    final botonAccion = accion == null
        ? null
        : FilledButton(
            onPressed: onAccion,
            style: FilledButton.styleFrom(
              backgroundColor: AbakoColors.accentGreen,
              minimumSize: const Size(0, 38),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(
              accion,
              style: txtBody(13, weight: FontWeight.w700, color: Colors.white),
            ),
          );
    final eliminar = SizedBox(
      width: 44,
      child: onEliminar == null
          ? null
          : IconButton(
              tooltip: 'Eliminar orden',
              onPressed: onEliminar,
              icon: const Icon(Icons.delete_outline, size: 20),
              color: AbakoColors.textMuted,
            ),
    );
    final proveedor = Text(
      o.proveedorTexto,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: txtBody(
        14.5,
        weight: FontWeight.w600,
        color: sinProveedor ? AbakoColors.textFaint : AbakoColors.textDark,
      ),
    );
    final resumen =
        '${fmtDiaMes(o.creadoEn)} ${fmtHora(o.creadoEn)} · ${o.items} producto${o.items == 1 ? '' : 's'}';

    return Material(
      color: o.esBorrador ? const Color(0xFFF5FAFC) : Colors.transparent,
      child: InkWell(
        onTap: onAbrir,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: AbakoColors.divisor)),
          ),
          child: compacta
              ? Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          proveedor,
                          Text(
                            resumen,
                            style: txtBody(12.5, color: AbakoColors.textMuted),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              badge,
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  detalle,
                                  style: txtBody(12, color: fg),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          fmtPesos(o.total),
                          style: txtBody(14.5, weight: FontWeight.w700),
                        ),
                        if (botonAccion != null) ...[
                          const SizedBox(height: 6),
                          botonAccion,
                        ],
                      ],
                    ),
                    eliminar,
                  ],
                )
              : Row(
                  children: [
                    SizedBox(
                      width: 130,
                      child: Text(
                        '${fmtDiaMes(o.creadoEn)} ${fmtHora(o.creadoEn)}',
                        style: txtBody(13.5, color: AbakoColors.textLabel),
                      ),
                    ),
                    Expanded(flex: 3, child: proveedor),
                    SizedBox(
                      width: 110,
                      child: Text('${o.items} prod.', style: txtBody(14)),
                    ),
                    SizedBox(
                      width: 130,
                      child: Text(
                        fmtPesos(o.total),
                        style: txtBody(14, weight: FontWeight.w700),
                      ),
                    ),
                    SizedBox(
                      width: 190,
                      child: Row(
                        children: [
                          badge,
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(detalle, style: txtBody(12, color: fg)),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: botonAccion ?? const SizedBox.shrink(),
                      ),
                    ),
                    eliminar,
                  ],
                ),
        ),
      ),
    );
  }
}
