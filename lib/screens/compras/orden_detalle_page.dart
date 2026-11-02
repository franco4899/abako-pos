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
import '../historial/historial_comun.dart';
import 'compras_datos.dart';
import 'orden_editor_page.dart';
import 'recibir_orden_page.dart';

(Color, Color, String) estiloEstadoOrden(String estado) => switch (estado) {
  'borrador' => (const Color(0xFFE3EFF5), const Color(0xFF24566D), 'Borrador'),
  'recibida' => (AbakoColors.statusOkBg, AbakoColors.statusOkText, 'Recibida'),
  'cancelada' => (AbakoColors.surfaceMuted, AbakoColors.textMuted, 'Cancelada'),
  _ => (AbakoColors.statusBajoBg, AbakoColors.statusBajoText, 'Esperando'),
};

/// Una orden confirmada, recibida o cancelada: qué se pidió, quién y cuándo,
/// y lo que se puede hacer con ella (recibir, editar, repetir, copiar).
class OrdenDetallePage extends StatefulWidget {
  const OrdenDetallePage({super.key, required this.ordenId});
  final String ordenId;

  @override
  State<OrdenDetallePage> createState() => _OrdenDetallePageState();
}

class _OrdenDetallePageState extends State<OrdenDetallePage> {
  OrdenCompra? _orden;
  List<LineaOrden> _lineas = const [];
  final _subs = <StreamSubscription<ResultSet>>[];

  @override
  void initState() {
    super.initState();
    _subs.addAll([
      db.watch(qOrden, parameters: [widget.ordenId]).listen((r) {
        setState(
          () => _orden = r.isEmpty ? null : OrdenCompra.fromRow(r.first),
        );
      }),
      db.watch(qLineas, parameters: [widget.ordenId]).listen((r) {
        setState(() => _lineas = r.map(LineaOrden.fromRow).toList());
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

  Future<void> _copiar() async {
    await Clipboard.setData(
      ClipboardData(text: textoPedido(_orden?.proveedor, _lineas)),
    );
    if (mounted) mostrarSnack(context, 'Pedido copiado: pegalo en WhatsApp');
  }

  Future<void> _repetir(OrdenCompra o) async {
    final id = await repetirPedido(o, _lineas);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => OrdenEditorPage(ordenId: id)),
    );
  }

  Future<void> _eliminar(OrdenCompra o) async {
    if (!await confirmarEliminarOrden(context, o)) return;
    await eliminarOrden(o.id);
    if (!mounted) return;
    mostrarSnack(context, 'Orden eliminada', kind: SnackKind.info);
    Navigator.of(context).pop();
  }

  Future<void> _cancelar(OrdenCompra o) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text(
          '¿Cancelar la orden?',
          style: txtDisplay(19, weight: FontWeight.w600),
        ),
        content: Text(
          'Queda como cancelada en la lista. No cambia el stock.',
          style: txtBody(14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: AbakoColors.statusAgotadoText,
            ),
            child: const Text('Cancelar orden'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await cancelarOrden(o.id);
    if (mounted) mostrarSnack(context, 'Orden cancelada', kind: SnackKind.info);
  }

  @override
  Widget build(BuildContext context) {
    final o = _orden;
    return Scaffold(
      backgroundColor: AbakoColors.creamOuter,
      appBar: AppBar(
        backgroundColor: AbakoColors.panelGreen,
        foregroundColor: AbakoColors.creamText,
        title: Text(
          o == null ? 'Orden' : o.proveedorTexto,
          style: txtDisplay(19, color: AbakoColors.creamText),
        ),
      ),
      body: o == null
          ? const Center(child: CircularProgressIndicator())
          : _contenido(o),
    );
  }

  Widget _contenido(OrdenCompra o) {
    final (bg, fg, estado) = estiloEstadoOrden(o.estado);
    final total = _lineas.fold(0.0, (t, l) => t + l.subtotal);
    String quien(String? email) => email?.split('@').first ?? '—';
    final datos = [
      'Creada ${fmtDiaMes(o.creadoEn)} ${fmtHora(o.creadoEn)} por ${quien(o.creadoPor)}',
      if (o.recibidaEn != null)
        'Recibida ${fmtDiaMes(o.recibidaEn!)} ${fmtHora(o.recibidaEn!)} por ${quien(o.recibidaPor)}',
      if (o.esPendiente) 'Esperando hace ${o.diasEsperando} días',
      if ((o.notas ?? '').trim().isNotEmpty) o.notas!.trim(),
    ];

    final acciones = <Widget>[
      if (sePuedeEliminar(o))
        TextButton.icon(
          onPressed: () => _eliminar(o),
          icon: const Icon(Icons.delete_outline, size: 18),
          label: Text('Eliminar', style: txtBody(14, weight: FontWeight.w600)),
          style: TextButton.styleFrom(
            foregroundColor: AbakoColors.statusAgotadoText,
          ),
        ),
      OutlinedButton.icon(
        onPressed: _lineas.isEmpty ? null : _copiar,
        icon: const Icon(Icons.copy, size: 17),
        label: Text('WhatsApp', style: txtBody(14, weight: FontWeight.w700)),
        style: OutlinedButton.styleFrom(
          foregroundColor: AbakoColors.statusOkText,
          side: const BorderSide(color: AbakoColors.accentGreen, width: 1.5),
          minimumSize: const Size(0, 46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      if (o.esPendiente) ...[
        TextButton(
          onPressed: () => _cancelar(o),
          child: Text(
            'Cancelar orden',
            style: txtBody(
              14,
              weight: FontWeight.w600,
              color: AbakoColors.statusAgotadoText,
            ),
          ),
        ),
        OutlinedButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => OrdenEditorPage(ordenId: o.id)),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: AbakoColors.textLabel,
            side: const BorderSide(color: AbakoColors.inputBorder, width: 1.5),
            minimumSize: const Size(0, 46),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text('Editar', style: txtBody(14, weight: FontWeight.w600)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => RecibirOrdenPage(ordenId: o.id)),
          ),
          style: FilledButton.styleFrom(
            backgroundColor: AbakoColors.accentGreen,
            minimumSize: const Size(0, 46),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(
            'Recibir',
            style: txtBody(14, weight: FontWeight.w700, color: Colors.white),
          ),
        ),
      ] else
        FilledButton(
          onPressed: _lineas.isEmpty ? null : () => _repetir(o),
          style: FilledButton.styleFrom(
            backgroundColor: AbakoColors.accentGreen,
            minimumSize: const Size(0, 46),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(
            'Repetir pedido',
            style: txtBody(14, weight: FontWeight.w700, color: Colors.white),
          ),
        ),
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16 + (esEscritorio ? 12 : 0), 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: TarjetaHist(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          o.proveedorTexto,
                          style: txtDisplay(22, weight: FontWeight.w600),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          estado,
                          style: txtBody(
                            13,
                            weight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  for (final d in datos)
                    Text(d, style: txtBody(13, color: AbakoColors.textMuted)),
                  const SizedBox(height: 14),
                  for (final l in _lineas)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: const BoxDecoration(
                        border: Border(
                          top: BorderSide(color: Color(0xFFF0EEE8)),
                        ),
                      ),
                      child: Row(
                        children: [
                          ProductAvatar(nombre: l.nombre, size: 34),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  l.nombre,
                                  style: txtBody(14, weight: FontWeight.w600),
                                ),
                                Text(
                                  '${fmtCant(l.cantidad)} × ${fmtPesos(l.costo)}',
                                  style: txtBody(
                                    12.5,
                                    color: AbakoColors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            fmtPesos(l.subtotal),
                            style: txtBody(14, weight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  const Divider(height: 20, color: Color(0xFFECEAE3)),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${_lineas.length} productos · ${fmtCant(_lineas.fold(0.0, (t, l) => t + l.cantidad))} u.',
                          style: txtBody(13, color: AbakoColors.textMuted),
                        ),
                      ),
                      Text(fmtPesos(total), style: txtDisplay(24)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.end,
                    children: acciones,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Confirmación para eliminar una orden (no se puede deshacer).
Future<bool> confirmarEliminarOrden(BuildContext context, OrdenCompra o) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: Colors.white,
      title: Text(
        '¿Eliminar la orden?',
        style: txtDisplay(19, weight: FontWeight.w600),
      ),
      content: Text(
        '${o.proveedorTexto} · ${o.items} producto${o.items == 1 ? '' : 's'}. '
        'Se borra de la lista y no se puede deshacer. No cambia el stock.',
        style: txtBody(14),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Volver'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(
            backgroundColor: AbakoColors.statusAgotadoText,
          ),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  return ok == true;
}
