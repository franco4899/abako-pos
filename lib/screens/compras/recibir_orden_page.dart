import 'package:flutter/material.dart';

import '../../db.dart';
import '../../theme/abako_colors.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/formato.dart';
import '../../utils/money_input.dart';
import '../../utils/plataforma.dart';
import '../historial/historial_comun.dart';
import 'compras_datos.dart';

/// Recibir mercadería: se revisa cada renglón contra lo que llegó (cantidad,
/// costo real y, si vence, la fecha). Lo que faltó queda en una orden
/// pendiente nueva y el costo de los productos se actualiza (tildado por
/// defecto).
class RecibirOrdenPage extends StatefulWidget {
  const RecibirOrdenPage({super.key, required this.ordenId});
  final String ordenId;

  @override
  State<RecibirOrdenPage> createState() => _RecibirOrdenPageState();
}

class _RecibirOrdenPageState extends State<RecibirOrdenPage> {
  OrdenCompra? _orden;
  List<Recepcion>? _recepcion;
  final Set<String> _revisados = {};
  bool _actualizarCostos = true;
  bool _guardando = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  // Se toma una foto de la orden al entrar: lo que se corrige acá no se
  // guarda hasta tocar "Recibir".
  Future<void> _cargar() async {
    final o = await db.getAll(qOrden, [widget.ordenId]);
    final l = await db.getAll(qLineas, [widget.ordenId]);
    if (!mounted) return;
    setState(() {
      _orden = o.isEmpty ? null : OrdenCompra.fromRow(o.first);
      _recepcion = l.map((r) => Recepcion(LineaOrden.fromRow(r))).toList();
    });
  }

  Future<void> _editarCosto(Recepcion r) async {
    final ctrl = TextEditingController(text: fmtMoneyInput(r.costo));
    final nuevo = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text(
          'Costo de ${r.linea.nombre}',
          style: txtDisplay(18, weight: FontWeight.w600),
        ),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: const [MoneyInputFormatter()],
            onSubmitted: (_) => Navigator.pop(ctx, parseMoney(ctrl.text)),
            decoration: const InputDecoration(
              prefixText: '\$ ',
              labelText: 'Lo que pagaste por unidad',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, parseMoney(ctrl.text)),
            style: FilledButton.styleFrom(
              backgroundColor: AbakoColors.accentGreen,
            ),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (nuevo != null && nuevo >= 0) setState(() => r.costo = nuevo);
  }

  Future<void> _elegirVence(Recepcion r) async {
    final hoy = DateTime.now();
    final f = await showDatePicker(
      context: context,
      initialDate: r.vence ?? DateTime(hoy.year, hoy.month + 3, hoy.day),
      firstDate: DateTime(hoy.year - 1),
      lastDate: DateTime(hoy.year + 6),
      helpText: 'Vence el',
    );
    if (f != null) setState(() => r.vence = f);
  }

  Future<void> _recibir() async {
    final orden = _orden;
    final recepcion = _recepcion;
    if (orden == null || recepcion == null) return;
    if (recepcion.every((r) => r.llego <= 0)) {
      mostrarSnack(
        context,
        'No llegó nada: si no va a llegar, cancelá la orden.',
      );
      return;
    }
    setState(() => _guardando = true);
    try {
      final faltante = await recibirOrden(
        orden: orden,
        recepcion: recepcion,
        actualizarCostos: _actualizarCostos,
      );
      if (!mounted) return;
      mostrarSnack(
        context,
        faltante == null
            ? 'Mercadería recibida: stock actualizado'
            : 'Recibida. Lo que faltó quedó en una orden pendiente',
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) mostrarSnack(context, 'No se pudo recibir: $e');
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final orden = _orden;
    final recepcion = _recepcion;
    return Scaffold(
      backgroundColor: AbakoColors.creamOuter,
      appBar: AppBar(
        backgroundColor: AbakoColors.panelGreen,
        foregroundColor: AbakoColors.creamText,
        title: Text(
          orden == null
              ? 'Recibir mercadería'
              : 'Recibir · ${orden.proveedorTexto}',
          style: txtDisplay(19, color: AbakoColors.creamText),
        ),
      ),
      body: recepcion == null || orden == null
          ? const Center(child: CircularProgressIndicator())
          : !orden.editable
          ? Center(
              child: Text(
                'Esta orden ya está ${orden.estado == 'recibida' ? 'recibida' : 'cancelada'}.',
                style: txtBody(15, color: AbakoColors.textMuted),
              ),
            )
          : _contenido(recepcion),
    );
  }

  Widget _contenido(List<Recepcion> recepcion) {
    final faltan = recepcion.where((r) => r.falta > 0.0001).toList();
    final cambianCosto = recepcion
        .where(
          (r) =>
              r.llego > 0 &&
              r.linea.costoActual > 0 &&
              (r.costo - r.linea.costoActual).abs() >= 0.5,
        )
        .length;
    final total = recepcion.fold(0.0, (t, r) => t + r.llego * r.costo);

    return LayoutBuilder(
      builder: (context, c) {
        final gutter = c.maxWidth < 700 ? 16.0 : 28.0;
        return Column(
          children: [
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  16,
                  gutter + (esEscritorio ? 12 : 0),
                  16,
                ),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 900),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Revisá lo que llegó contra la orden. Lo que no coincide, '
                            'corregilo acá: tocá el costo para cambiarlo.',
                            style: txtBody(13.5, color: AbakoColors.textMuted),
                          ),
                          const SizedBox(height: 12),
                          TarjetaHist(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                            child: Column(
                              children: [for (final r in recepcion) _fila(r)],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              color: Colors.white,
              padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 14),
              child: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CheckboxListTile(
                          value: _actualizarCostos,
                          onChanged: (v) =>
                              setState(() => _actualizarCostos = v ?? true),
                          activeColor: AbakoColors.accentGreen,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          dense: true,
                          title: Text(
                            'Actualizar el costo de los productos con lo que pagaste',
                            style: txtBody(13.5),
                          ),
                          subtitle: Text(
                            cambianCosto == 0
                                ? 'Ninguno cambia de costo'
                                : '$cambianCosto cambian · el margen se recalcula',
                            style: txtBody(12.5, color: AbakoColors.textMuted),
                          ),
                        ),
                        if (faltan.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Faltó: ${faltan.map((r) => '${fmtCant(r.falta)} de ${r.linea.nombre}').join(', ')}. '
                              'Queda en una orden pendiente nueva.',
                              style: txtBody(
                                13,
                                color: AbakoColors.statusAgotadoText,
                              ),
                            ),
                          ),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Total recibido',
                                    style: txtBody(
                                      12.5,
                                      color: AbakoColors.textMuted,
                                    ),
                                  ),
                                  Text(fmtPesos(total), style: txtDisplay(24)),
                                ],
                              ),
                            ),
                            FilledButton(
                              onPressed: _guardando ? null : _recibir,
                              style: FilledButton.styleFrom(
                                backgroundColor: AbakoColors.accentGreen,
                                minimumSize: const Size(0, 50),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 22,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: _guardando
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(
                                      'Recibir y sumar al stock',
                                      style: txtBody(
                                        14.5,
                                        weight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _fila(Recepcion r) {
    final l = r.linea;
    final revisado = _revisados.contains(l.id);
    final difCosto = r.costo - l.costoActual;
    Widget etiqueta(String t, Color bg, Color fg) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        t,
        style: txtBody(12, weight: FontWeight.w700, color: fg),
      ),
    );
    Widget paso(IconData i, String ayuda, double d) => SizedBox(
      width: 38,
      height: 38,
      child: Tooltip(
        message: ayuda,
        child: OutlinedButton(
          onPressed: () => setState(() {
            r.llego = (r.llego + d) < 0 ? 0 : r.llego + d;
            _revisados.add(l.id);
          }),
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: AbakoColors.cream,
            foregroundColor: AbakoColors.textLabel,
            side: const BorderSide(color: AbakoColors.inputBorder, width: 1.5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
          ),
          child: Icon(i, size: 17),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFFF0EEE8))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              SizedBox(
                width: 300,
                child: Row(
                  children: [
                    Checkbox(
                      value: revisado,
                      onChanged: (v) => setState(
                        () => v == true
                            ? _revisados.add(l.id)
                            : _revisados.remove(l.id),
                      ),
                      activeColor: AbakoColors.accentGreen,
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.nombre,
                            style: txtBody(14.5, weight: FontWeight.w600),
                          ),
                          Text(
                            'Pediste ${fmtCant(l.cantidad)}',
                            style: txtBody(12.5, color: AbakoColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Llegaron ',
                    style: txtBody(12.5, color: AbakoColors.textMuted),
                  ),
                  paso(Icons.remove, 'Uno menos', -1),
                  SizedBox(
                    width: 44,
                    child: Text(
                      fmtCant(r.llego),
                      textAlign: TextAlign.center,
                      style: txtBody(
                        15.5,
                        weight: FontWeight.w700,
                        color: r.falta > 0.0001
                            ? AbakoColors.statusAgotadoText
                            : AbakoColors.textDark,
                      ),
                    ),
                  ),
                  paso(Icons.add, 'Uno más', 1),
                ],
              ),
              OutlinedButton(
                onPressed: () => _editarCosto(r),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AbakoColors.textDark,
                  side: const BorderSide(
                    color: AbakoColors.inputBorder,
                    width: 1.5,
                  ),
                  minimumSize: const Size(110, 38),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                child: Text(
                  '${fmtPesos(r.costo)} c/u',
                  style: txtBody(13.5, weight: FontWeight.w600),
                ),
              ),
              if (l.controlaVence)
                OutlinedButton.icon(
                  onPressed: () => _elegirVence(r),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: r.vence == null
                        ? AbakoColors.statusBajoText
                        : const Color(0xFF24566D),
                    side: BorderSide(
                      color: r.vence == null
                          ? AbakoColors.statusBajoDot
                          : const Color(0xFF8EC3DA),
                      width: 1.5,
                    ),
                    minimumSize: const Size(0, 38),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  icon: const Icon(Icons.event_outlined, size: 17),
                  label: Text(
                    r.vence == null
                        ? 'Vence el…'
                        : 'Vence ${fmtDiaMes(r.vence!)}',
                    style: txtBody(13, weight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          if (r.falta > 0.0001 || (l.costoActual > 0 && difCosto.abs() >= 0.5))
            Padding(
              padding: const EdgeInsets.only(left: 48, top: 6),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (r.falta > 0.0001)
                    etiqueta(
                      'Faltan ${fmtCant(r.falta)}',
                      AbakoColors.statusAgotadoBg,
                      AbakoColors.statusAgotadoText,
                    ),
                  if (l.costoActual > 0 && difCosto.abs() >= 0.5)
                    etiqueta(
                      'Costo ${difCosto > 0 ? 'subió' : 'bajó'} ${fmtPesos(difCosto.abs())} (cargado ${fmtPesos(l.costoActual)})',
                      AbakoColors.statusBajoBg,
                      AbakoColors.statusBajoText,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
