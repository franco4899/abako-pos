import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sqlite3/common.dart' hide Row;

import '../../db.dart';
import '../../theme/abako_colors.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/formato.dart';
import '../../utils/plataforma.dart';
import '../../utils/product_avatar.dart';
import '../control_stock/control_stock_datos.dart' show registrarAjusteDelta;
import '../historial/historial_comun.dart';
import 'vencimientos_datos.dart';

/// Escucha productos con vencimiento y sus lotes; [onCambio] recibe cada
/// versión armada. Lo comparten la pantalla "Por vencer" y el aviso de Inicio.
class _Vigilante {
  _Vigilante(void Function(List<ProductoVence>) onCambio) {
    final desde30 = isoDia(DateTime.now().subtract(const Duration(days: 30)));
    void armar() {
      final p = _productos, l = _lotes;
      if (p != null && l != null) onCambio(armarVencimientos(p, l));
    }

    _subs.addAll([
      db.watch(qProductosVence, parameters: [desde30]).listen((r) {
        _productos = r;
        armar();
      }),
      db.watch(qLotes).listen((r) {
        _lotes = r;
        armar();
      }),
    ]);
  }
  ResultSet? _productos;
  ResultSet? _lotes;
  final _subs = <StreamSubscription<ResultSet>>[];

  void cancelar() {
    for (final s in _subs) {
      s.cancel();
    }
  }
}

/// Una fila de la pantalla: un lote vigente de un producto.
typedef _Fila = ({ProductoVence producto, LoteVigente lote});

List<_Fila> _filasConAviso(List<ProductoVence> productos) => [
  for (final p in productos)
    for (final l in p.lotes)
      if (l.requiereAtencion) (producto: p, lote: l),
]..sort((a, b) => a.lote.venceEn.compareTo(b.lote.venceEn));

/// Inventario → Por vencer: los lotes vencidos, los que vencen esta semana y
/// los que entran en el aviso de cada producto (30 días por defecto).
class VencimientosPage extends StatefulWidget {
  const VencimientosPage({super.key});

  @override
  State<VencimientosPage> createState() => _VencimientosPageState();
}

class _VencimientosPageState extends State<VencimientosPage> {
  List<ProductoVence>? _productos;
  late final _Vigilante _vigilante;

  @override
  void initState() {
    super.initState();
    _vigilante = _Vigilante((p) => setState(() => _productos = p));
  }

  @override
  void dispose() {
    _vigilante.cancelar();
    super.dispose();
  }

  Future<void> _sacarDelStock(_Fila f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text(
          '¿Sacar del stock?',
          style: txtDisplay(19, weight: FontWeight.w600),
        ),
        content: Text(
          '${f.producto.nombre}: se registra un ajuste de '
          '−${fmtCant(f.lote.restante)} con motivo "Vencido" '
          '(${fmtPesos(f.lote.restante * f.producto.costo)} a costo).',
          style: txtBody(14),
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
            child: const Text('Sacar del stock'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await registrarAjusteDelta(
      productoId: f.producto.id,
      delta: -f.lote.restante,
      causa: 'vencido',
      nota: 'Lote vencido el ${fmtDiaMes(f.lote.venceEn)}',
    );
    if (mounted) {
      mostrarSnack(context, '${f.producto.nombre}: sacado del stock');
    }
  }

  @override
  Widget build(BuildContext context) {
    final productos = _productos;
    return Scaffold(
      backgroundColor: AbakoColors.creamOuter,
      appBar: AppBar(
        backgroundColor: AbakoColors.panelGreen,
        foregroundColor: AbakoColors.creamText,
        title: Text(
          'Por vencer',
          style: txtDisplay(19, color: AbakoColors.creamText),
        ),
      ),
      body: productos == null
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, c) {
                final angosto = c.maxWidth < 700;
                return _contenido(productos, angosto);
              },
            ),
    );
  }

  Widget _contenido(List<ProductoVence> productos, bool angosto) {
    final filas = _filasConAviso(productos);
    final vencidos = filas
        .where((f) => f.lote.estado == EstadoVence.vencido)
        .toList();
    final semana = filas
        .where((f) => f.lote.estado == EstadoVence.semana)
        .toList();
    final pronto = filas
        .where((f) => f.lote.estado == EstadoVence.pronto)
        .toList();
    double unidades(List<_Fila> fs) =>
        fs.fold(0, (t, f) => t + f.lote.restante);
    final gutter = angosto ? 16.0 : 32.0;

    Widget resumen(
      String eyebrow,
      String valor,
      String bajada,
      Color bg,
      Color fg,
    ) => Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(eyebrow, style: txtEyebrow(color: fg)),
          const SizedBox(height: 2),
          Text(valor, style: txtDisplay(24, color: fg)),
          Text(bajada, style: txtBody(12.5, color: fg)),
        ],
      ),
    );

    final tarjetas = [
      resumen(
        'VENCIDOS',
        '${fmtCant(unidades(vencidos))} u.',
        '${fmtPesos(vencidos.fold(0.0, (t, f) => t + f.lote.restante * f.producto.costo))} a costo',
        AbakoColors.statusAgotadoBg,
        AbakoColors.statusAgotadoText,
      ),
      resumen(
        'ESTA SEMANA',
        '${fmtCant(unidades(semana))} u.',
        '${fmtPesos(semana.fold(0.0, (t, f) => t + f.lote.restante * f.producto.precio))} a precio de venta',
        AbakoColors.statusBajoBg,
        AbakoColors.statusBajoText,
      ),
      resumen(
        'MÁS ADELANTE',
        '${fmtCant(unidades(pronto))} u.',
        'dentro del aviso de cada producto',
        const Color(0xFFE3EFF5),
        const Color(0xFF24566D),
      ),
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
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (angosto)
                  for (final t in tarjetas) ...[t, const SizedBox(height: 10)]
                else
                  Row(
                    children: [
                      for (var i = 0; i < tarjetas.length; i++) ...[
                        if (i > 0) const SizedBox(width: 12),
                        Expanded(child: tarjetas[i]),
                      ],
                    ],
                  ),
                const SizedBox(height: 16),
                TarjetaHist(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
                  child: filas.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Text(
                            productos.isEmpty
                                ? 'Ningún producto controla vencimiento todavía. '
                                      'Activalo en Editar producto → "Este producto vence".'
                                : 'Nada por vencer. Bien ahí.',
                            style: txtBody(14, color: AbakoColors.textMuted),
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ..._grupo(
                              'VENCIDOS',
                              AbakoColors.statusAgotadoText,
                              vencidos,
                            ),
                            ..._grupo(
                              'ESTA SEMANA',
                              AbakoColors.statusBajoText,
                              semana,
                            ),
                            ..._grupo(
                              'MÁS ADELANTE',
                              const Color(0xFF24566D),
                              pronto,
                            ),
                          ],
                        ),
                ),
                const SizedBox(height: 12),
                Text(
                  '"Sacar del stock" registra un ajuste con motivo Vencido en '
                  'Control de stock. Las unidades de cada lote se calculan '
                  'suponiendo que se vende primero lo que vence antes.',
                  style: txtBody(12.5, color: AbakoColors.textMuted),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _grupo(String titulo, Color color, List<_Fila> filas) {
    if (filas.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Text(titulo, style: txtEyebrow(color: color)),
      ),
      for (final f in filas) _fila(f, color),
    ];
  }

  Widget _fila(_Fila f, Color color) {
    final p = f.producto;
    final l = f.lote;
    final parcial = l.restante < p.stock - 0.0001;
    final cantidad = parcial
        ? '${fmtCant(l.restante)} de ${fmtCant(p.stock)} u.'
        : '${fmtCant(l.restante)} u.';
    final verbo = l.estado == EstadoVence.vencido ? 'vencieron' : 'vencen';
    // Si al ritmo de venta no se llega a vender lo que vence.
    final noAlcanza =
        l.estado != EstadoVence.vencido &&
        p.porSemana * (l.dias + 1) / 7 < l.restante;
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFFF0EEE8))),
      ),
      child: Row(
        children: [
          ProductAvatar(nombre: p.nombre, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.nombre, style: txtBody(14.5, weight: FontWeight.w600)),
                Text(
                  '$cantidad $verbo el ${fmtDiaMes(l.venceEn)} · ${l.cuando.toLowerCase()}',
                  style: txtBody(12.5, weight: FontWeight.w600, color: color),
                ),
                if (noAlcanza)
                  Text(
                    p.vendidas30 == 0
                        ? 'No se vendió en los últimos 30 días'
                        : 'Vendés ~${fmtCant(p.porSemana.roundToDouble())} por semana: '
                              'probablemente no llegás a venderlas',
                    style: txtBody(12, color: AbakoColors.textMuted),
                  ),
              ],
            ),
          ),
          if (l.estado == EstadoVence.vencido) ...[
            const SizedBox(width: 10),
            FilledButton(
              onPressed: () => _sacarDelStock(f),
              style: FilledButton.styleFrom(
                backgroundColor: AbakoColors.statusAgotadoText,
                minimumSize: const Size(0, 40),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                'Sacar del stock',
                style: txtBody(
                  13,
                  weight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Aviso de Inicio: solo aparece cuando hay lotes vencidos o por vencer.
/// [espacioArriba]/[espacioAbajo] es la separación con lo de al lado, para
/// que no quede un hueco doble cuando no hay nada que avisar.
class AvisoVencimientos extends StatefulWidget {
  const AvisoVencimientos({
    super.key,
    this.espacioArriba = 0,
    this.espacioAbajo = 0,
  });
  final double espacioArriba;
  final double espacioAbajo;

  @override
  State<AvisoVencimientos> createState() => _AvisoVencimientosState();
}

class _AvisoVencimientosState extends State<AvisoVencimientos> {
  List<ProductoVence> _productos = const [];
  late final _Vigilante _vigilante;

  @override
  void initState() {
    super.initState();
    _vigilante = _Vigilante((p) => setState(() => _productos = p));
  }

  @override
  void dispose() {
    _vigilante.cancelar();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filas = _filasConAviso(_productos);
    if (filas.isEmpty) return const SizedBox.shrink();
    int productosCon(EstadoVence e) => filas
        .where((f) => f.lote.estado == e)
        .map((f) => f.producto.id)
        .toSet()
        .length;
    final vencidos = productosCon(EstadoVence.vencido);
    final semana = productosCon(EstadoVence.semana);
    final pronto = productosCon(EstadoVence.pronto);
    final partes = [
      if (vencidos > 0)
        '$vencidos ${vencidos == 1 ? 'producto vencido' : 'productos vencidos'}',
      if (semana > 0) '$semana ${semana == 1 ? 'vence' : 'vencen'} esta semana',
      if (vencidos == 0 && semana == 0)
        '$pronto ${pronto == 1 ? 'producto vence' : 'productos vencen'} pronto',
    ];
    final urgente = vencidos > 0;
    final fg = urgente
        ? AbakoColors.statusAgotadoText
        : AbakoColors.statusBajoText;
    return Padding(
      padding: EdgeInsets.only(
        top: widget.espacioArriba,
        bottom: widget.espacioAbajo,
      ),
      child: Material(
        color: urgente ? AbakoColors.statusAgotadoBg : AbakoColors.statusBajoBg,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const VencimientosPage())),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(Icons.event_busy_outlined, color: fg, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: 'Vencimientos: ',
                          style: txtBody(
                            14,
                            weight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                        TextSpan(
                          text: partes.join(' · '),
                          style: txtBody(14, color: fg),
                        ),
                      ],
                    ),
                  ),
                ),
                Text(
                  'Ver',
                  style: txtBody(14, weight: FontWeight.w700, color: fg),
                ),
                Icon(Icons.chevron_right, color: fg),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
