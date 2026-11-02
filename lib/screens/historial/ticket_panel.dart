import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3/common.dart' hide Row;
import 'package:uuid/uuid.dart';

import '../../db.dart';
import '../../theme/abako_colors.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/caja_anulacion.dart';
import '../../utils/formato.dart';
import '../../utils/product_avatar.dart';
import 'historial_comun.dart';
import 'historial_datos.dart';

const _uuid = Uuid();

const _qVenta =
    'SELECT id, deposito_id, total, estado, creado_en FROM ventas WHERE id = ?';
const _qLineas = '''
SELECT m.producto_id, SUM(CAST(m.cantidad AS REAL)) AS cantidad, p.nombre, p.precio
FROM movimientos_stock m LEFT JOIN productos p ON p.id = m.producto_id
WHERE m.venta_id = ? AND m.motivo = 'venta'
GROUP BY m.producto_id''';
const _qPagos =
    'SELECT metodo, monto, efectivo_recibido, vuelto FROM pagos_venta WHERE venta_id = ?';

/// El ticket de una venta: productos, pagos y acciones (copiar, marcar
/// revisada, anular). En escritorio va al costado del historial; en el
/// celular, en su propia pantalla ([TicketPage]).
///
/// Anular repone TODO el stock vendido con motivo `anulacion` y la saca de
/// las estadísticas — mismo criterio que VentaDetallePage.
class TicketPanel extends StatefulWidget {
  const TicketPanel({
    super.key,
    required this.ventaId,
    this.onVerProducto,
    this.padding = const EdgeInsets.all(22),
  });
  final String ventaId;
  final void Function(String productoId)? onVerProducto;
  final EdgeInsetsGeometry padding;

  @override
  State<TicketPanel> createState() => _TicketPanelState();
}

class _TicketPanelState extends State<TicketPanel> {
  late Stream<ResultSet> _venta;
  late Stream<ResultSet> _lineas;
  late Stream<ResultSet> _pagos;
  bool _guardando = false;

  @override
  void initState() {
    super.initState();
    _suscribir();
  }

  @override
  void didUpdateWidget(TicketPanel old) {
    super.didUpdateWidget(old);
    if (old.ventaId != widget.ventaId) _suscribir();
  }

  void _suscribir() {
    _venta = db.watch(_qVenta, parameters: [widget.ventaId]);
    _lineas = db.watch(_qLineas, parameters: [widget.ventaId]);
    _pagos = db.watch(_qPagos, parameters: [widget.ventaId]);
  }

  Future<void> _marcarRevisada() async {
    setState(() => _guardando = true);
    try {
      await db.execute("UPDATE ventas SET estado = 'revisada' WHERE id = ?", [
        widget.ventaId,
      ]);
      if (mounted) mostrarSnack(context, 'Venta marcada como revisada');
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _anular(String depositoId, List<LineaTicket> lineas) async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Anular esta venta?'),
        content: const Text(
          'Se repone todo el stock vendido y deja de contar en las estadísticas (Inicio, Reportes, Caja). '
          'Si el cliente se queda con parte de los productos, cargalos como una venta nueva en Vender.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: AbakoColors.statusAgotadoText,
            ),
            child: const Text('Anular venta'),
          ),
        ],
      ),
    );
    if (confirmar != true || !mounted) return;

    setState(() => _guardando = true);
    try {
      final ahora = DateTime.now().toIso8601String();
      final devolucion = await devolucionPorAnulacion(widget.ventaId);
      await db.writeTransaction((tx) async {
        await devolucion?.registrar(tx.execute, ahora);
        for (final l in lineas) {
          await tx.execute(
            '''INSERT INTO movimientos_stock
               (id, producto_id, deposito_id, cantidad, motivo, venta_id, creado_en)
               VALUES (?, ?, ?, ?, 'anulacion', ?, ?)''',
            [
              _uuid.v4(),
              l.productoId,
              depositoId,
              l.cantidad,
              widget.ventaId,
              ahora,
            ],
          );
        }
        await tx.execute("UPDATE ventas SET estado = 'anulada' WHERE id = ?", [
          widget.ventaId,
        ]);
      });
      if (mounted) {
        mostrarSnack(
          context,
          devolucion == null
              ? 'Venta anulada'
              : 'Venta anulada · se descontaron ${fmtPesos(devolucion.monto)} del efectivo de la caja',
        );
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  void _copiar(
    DateTime fecha,
    double total,
    List<LineaTicket> lineas,
    List<PagoTicket> pagos,
    bool conPrecios,
  ) {
    final buf = StringBuffer(
      'Ticket · ${fmtDiaCorto(fecha)} ${fmtHora(fecha)}\n\n',
    );
    for (final l in lineas) {
      buf.write('${fmtCant(l.cantidad)} × ${l.nombre}');
      if (conPrecios) buf.write('  ${fmtPesos(l.cantidad * l.precioActual!)}');
      buf.write('\n');
    }
    buf.write('\nTotal ${fmtPesos(total)}\n');
    for (final p in pagos) {
      buf.write('${p.metodo} ${fmtPesos(p.monto)}\n');
    }
    Clipboard.setData(ClipboardData(text: buf.toString().trim()));
    mostrarSnack(context, 'Ticket copiado: pegalo en WhatsApp o donde quieras');
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<ResultSet>(
      stream: _venta,
      builder: (context, ventaSnap) {
        final ventaRow = ventaSnap.data?.firstOrNull;
        if (!ventaSnap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (ventaRow == null) {
          return Center(
            child: Text(
              'Esta venta ya no existe.',
              style: txtBody(13.5, color: AbakoColors.textMuted),
            ),
          );
        }
        return StreamBuilder<ResultSet>(
          stream: _lineas,
          builder: (context, lineasSnap) => StreamBuilder<ResultSet>(
            stream: _pagos,
            builder: (context, pagosSnap) {
              if (!lineasSnap.hasData || !pagosSnap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final lineas = lineasSnap.data!
                  .map(LineaTicket.fromRow)
                  .where((l) => l.cantidad > 0)
                  .toList();
              final pagos = pagosSnap.data!.map(PagoTicket.fromRow).toList();
              return _contenido(ventaRow, lineas, pagos);
            },
          ),
        );
      },
    );
  }

  Widget _contenido(
    Map<String, dynamic> venta,
    List<LineaTicket> lineas,
    List<PagoTicket> pagos,
  ) {
    final fecha = fechaLocal(venta['creado_en'] as String);
    final total = aDouble(venta['total']) ?? 0;
    final estado = (venta['estado'] as String?) ?? 'completada';
    final depositoId = venta['deposito_id'] as String;
    final conPrecios = preciosCuadran(lineas, total);
    final ahora = DateTime.now();
    final cuando = mismoDia(fecha, ahora)
        ? 'HOY'
        : (mismoDia(fecha, soloDia(ahora, -1))
              ? 'AYER'
              : fmtDiaCorto(fecha).toUpperCase());

    return SingleChildScrollView(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TICKET · $cuando · ${fmtHora(fecha)}',
                      style: txtEyebrow(color: AbakoColors.textMuted),
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        fmtPesos(total),
                        style: txtDisplay(34).copyWith(
                          decoration: estado == 'anulada'
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              EstadoVentaBadge(estado: estado),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: Color(0xFFECEAE3)),
          const SizedBox(height: 6),
          if (lineas.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Sin productos registrados.',
                style: txtBody(13.5, color: AbakoColors.textMuted),
              ),
            ),
          for (final l in lineas)
            _LineaTicketRow(
              linea: l,
              conPrecio: conPrecios,
              onVerProducto: widget.onVerProducto,
            ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: AbakoColors.surfaceMuted,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (pagos.isEmpty)
                  Text(
                    'Sin datos de pago registrados.',
                    style: txtBody(13.5, color: AbakoColors.textMuted),
                  ),
                for (final (i, p) in pagos.indexed) ...[
                  if (i > 0) const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        iconoMetodo(p.metodo),
                        size: 18,
                        color: colorMetodo(p.metodo),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          p.metodo,
                          style: txtBody(14, color: AbakoColors.textLabel),
                        ),
                      ),
                      Text(
                        fmtPesos(p.monto),
                        style: txtBody(14, weight: FontWeight.w700),
                      ),
                    ],
                  ),
                  if (p.recibido != null && p.recibido! > 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 27, top: 3),
                      child: Text(
                        'Recibido ${fmtPesos(p.recibido!)} · vuelto ${fmtPesos(p.vuelto ?? 0)}',
                        style: txtBody(12.5, color: AbakoColors.textMuted),
                      ),
                    ),
                ],
              ],
            ),
          ),
          if (!conPrecios && lineas.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Los precios de esta venta no coinciden con los actuales, por eso se muestran solo las cantidades.',
              style: txtBody(12, color: AbakoColors.textMuted),
            ),
          ],
          const SizedBox(height: 16),
          if (estado == 'pendiente_revision') ...[
            FilledButton.icon(
              onPressed: _guardando ? null : _marcarRevisada,
              style: FilledButton.styleFrom(
                backgroundColor: AbakoColors.accentGreen,
                minimumSize: const Size.fromHeight(46),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(
                'Marcar como revisada',
                style: txtBody(
                  14,
                  weight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton.icon(
            onPressed: () => _copiar(fecha, total, lineas, pagos, conPrecios),
            style: OutlinedButton.styleFrom(
              foregroundColor: AbakoColors.textDark,
              minimumSize: const Size.fromHeight(46),
              side: const BorderSide(
                color: AbakoColors.inputBorder,
                width: 1.5,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
            ),
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: Text(
              'Copiar ticket',
              style: txtBody(14, weight: FontWeight.w700),
            ),
          ),
          if (estado != 'anulada') ...[
            const SizedBox(height: 4),
            TextButton(
              onPressed: _guardando ? null : () => _anular(depositoId, lineas),
              style: TextButton.styleFrom(
                foregroundColor: AbakoColors.statusAgotadoText,
                minimumSize: const Size.fromHeight(44),
              ),
              child: Text(
                'Anular venta…',
                style: txtBody(
                  13.5,
                  weight: FontWeight.w700,
                  color: AbakoColors.statusAgotadoText,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LineaTicketRow extends StatelessWidget {
  const _LineaTicketRow({
    required this.linea,
    required this.conPrecio,
    required this.onVerProducto,
  });
  final LineaTicket linea;
  final bool conPrecio;
  final void Function(String productoId)? onVerProducto;

  @override
  Widget build(BuildContext context) {
    final l = linea;
    final verProducto = onVerProducto;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colorOf(l.nombre),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(
              monoOf(l.nombre),
              style: txtDisplay(11.5, color: Colors.white),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.nombre, style: txtBody(14, weight: FontWeight.w600)),
                Text(
                  conPrecio
                      ? '${fmtCant(l.cantidad)} × ${fmtPesos(l.precioActual!)}'
                      : '${fmtCant(l.cantidad)} u.',
                  style: txtBody(12.5, color: AbakoColors.textMuted),
                ),
              ],
            ),
          ),
          if (conPrecio) ...[
            const SizedBox(width: 8),
            Text(
              fmtPesos(l.cantidad * l.precioActual!),
              style: txtBody(14, weight: FontWeight.w700),
            ),
          ],
          if (verProducto != null) ...[
            const SizedBox(width: 6),
            IconButton(
              onPressed: () => verProducto(l.productoId),
              tooltip: 'Ver movimientos del producto',
              icon: const Icon(Icons.manage_search_rounded, size: 19),
              style: IconButton.styleFrom(
                foregroundColor: AbakoColors.textLabel,
                side: const BorderSide(
                  color: AbakoColors.inputBorder,
                  width: 1.5,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// El ticket en pantalla completa (celular).
class TicketPage extends StatelessWidget {
  const TicketPage({super.key, required this.ventaId, this.onVerProducto});
  final String ventaId;
  final void Function(String productoId)? onVerProducto;

  @override
  Widget build(BuildContext context) {
    final verProducto = onVerProducto;
    return Scaffold(
      backgroundColor: AbakoColors.creamOuter,
      appBar: AppBar(
        backgroundColor: AbakoColors.panelGreen,
        foregroundColor: AbakoColors.creamText,
        elevation: 0,
        title: Text(
          'Ticket',
          style: txtDisplay(
            18,
            weight: FontWeight.w600,
            color: AbakoColors.creamText,
          ),
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: TicketPanel(
            ventaId: ventaId,
            padding: const EdgeInsets.all(18),
            onVerProducto: verProducto == null
                ? null
                : (id) {
                    Navigator.of(context).pop();
                    verProducto(id);
                  },
          ),
        ),
      ),
    );
  }
}
