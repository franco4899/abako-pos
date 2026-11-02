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
import 'control_stock_datos.dart';

/// Conteo de una categoría (o de todo el inventario), a ciegas: mientras se
/// cuenta no se muestra lo que dice el sistema, así el número es el que hay
/// de verdad y no el que "debería" haber. Cada producto se guarda al
/// cargarlo, así se puede seguir otro día o desde otro dispositivo. Al final
/// se revisan las diferencias y se aplican todas juntas.
class ConteoPage extends StatefulWidget {
  const ConteoPage({
    super.key,
    required this.conteoId,
    required this.categoria,
  });
  final String conteoId;
  final String? categoria;

  @override
  State<ConteoPage> createState() => _ConteoPageState();
}

enum _Filtro { todos, sinContar, contados }

class _ConteoPageState extends State<ConteoPage> {
  List<ProductoControl>? _productos;
  Map<String, ItemConteo> _items = const {};
  String _estado = 'en_curso';
  bool _revisando = false;
  _Filtro _filtro = _Filtro.todos;
  final _busquedaCtrl = TextEditingController();
  bool _aplicando = false;

  // Cada cambio se guarda un ratito después de dejar de tocar (+ + + no
  // genera tres escrituras), y antes de revisar o aplicar se fuerza todo lo
  // pendiente.
  final _pendientes = <String, Timer>{};
  final _valoresPendientes = <String, double>{};

  final _subs = <StreamSubscription<ResultSet>>[];

  @override
  void initState() {
    super.initState();
    final desde30 = isoDia(DateTime.now().subtract(const Duration(days: 30)));
    _subs.addAll([
      db.watch(qProductosControl, parameters: [desde30]).listen((rows) {
        setState(() {
          _productos = rows
              .map(ProductoControl.fromRow)
              .where(
                (p) =>
                    widget.categoria == null || p.categoria == widget.categoria,
              )
              .toList();
        });
      }),
      db.watch(qItemsConteo, parameters: [widget.conteoId]).listen((rows) {
        setState(() {
          _items = {
            for (final i in rows.map(ItemConteo.fromRow)) i.productoId: i,
          };
        });
      }),
      db
          .watch(
            'SELECT estado FROM conteos_stock WHERE id = ?',
            parameters: [widget.conteoId],
          )
          .listen((rows) {
            if (rows.isNotEmpty) {
              setState(() => _estado = rows.first['estado'] as String);
            }
          }),
    ]);
  }

  @override
  void dispose() {
    // Lo que quedó pendiente se guarda igual al salir.
    _guardarPendientes();
    for (final s in _subs) {
      s.cancel();
    }
    _busquedaCtrl.dispose();
    super.dispose();
  }

  void _programarGuardado(String productoId, double cantidad) {
    _valoresPendientes[productoId] = cantidad;
    _pendientes[productoId]?.cancel();
    _pendientes[productoId] = Timer(
      const Duration(milliseconds: 700),
      () => _guardar(productoId),
    );
    setState(() {});
  }

  Future<void> _guardar(String productoId) async {
    _pendientes.remove(productoId)?.cancel();
    final cantidad = _valoresPendientes.remove(productoId);
    if (cantidad == null) return;
    await guardarItemConteo(
      conteoId: widget.conteoId,
      productoId: productoId,
      cantidad: cantidad,
      itemId: _items[productoId]?.id,
    );
  }

  Future<void> _guardarPendientes() =>
      Future.wait([for (final id in _pendientes.keys.toList()) _guardar(id)]);

  double? _cantidadDe(String productoId) =>
      _valoresPendientes[productoId] ?? _items[productoId]?.cantidad;

  Future<void> _irARevisar() async {
    FocusScope.of(context).unfocus();
    await _guardarPendientes();
    if (mounted) setState(() => _revisando = true);
  }

  Future<void> _aplicar(List<ItemConteo> items, int conDiferencia) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text(
          conDiferencia == 0 ? '¿Cerrar el conteo?' : '¿Aplicar los ajustes?',
          style: txtDisplay(19, weight: FontWeight.w600),
        ),
        content: Text(
          conDiferencia == 0
              ? 'Todo lo contado coincide con el sistema. El conteo queda '
                    'registrado como control.'
              : 'Se registran $conDiferencia ajustes con motivo "Conteo / '
                    'control". Los productos que no contaste no se tocan.',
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
              backgroundColor: AbakoColors.accentGreen,
            ),
            child: Text(conDiferencia == 0 ? 'Cerrar conteo' : 'Aplicar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _aplicando = true);
    try {
      await _guardarPendientes();
      final n = await aplicarConteo(widget.conteoId, _items.values.toList());
      if (!mounted) return;
      mostrarSnack(
        context,
        n == 0
            ? 'Conteo cerrado: todo coincide'
            : 'Conteo aplicado: $n ajustes',
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) mostrarSnack(context, 'No se pudo aplicar: $e');
    } finally {
      if (mounted) setState(() => _aplicando = false);
    }
  }

  Future<void> _cancelar() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text(
          '¿Cancelar el conteo?',
          style: txtDisplay(19, weight: FontWeight.w600),
        ),
        content: Text(
          'Se descarta lo contado y no se ajusta nada.',
          style: txtBody(14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Seguir contando'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: AbakoColors.statusAgotadoText,
            ),
            child: const Text('Cancelar conteo'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    for (final t in _pendientes.values) {
      t.cancel();
    }
    _pendientes.clear();
    _valoresPendientes.clear();
    await cancelarConteo(widget.conteoId);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final productos = _productos;
    final titulo = widget.categoria ?? 'Todo el inventario';
    return Scaffold(
      backgroundColor: AbakoColors.creamOuter,
      appBar: AppBar(
        backgroundColor: AbakoColors.panelGreen,
        foregroundColor: AbakoColors.creamText,
        title: Text(
          'Conteo de $titulo',
          style: txtDisplay(19, color: AbakoColors.creamText),
        ),
        actions: [
          if (_estado == 'en_curso')
            TextButton(
              onPressed: _cancelar,
              child: Text(
                'Cancelar conteo',
                style: txtBody(13.5, color: AbakoColors.onPanelMuted),
              ),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: productos == null
          ? const Center(child: CircularProgressIndicator())
          : _estado != 'en_curso'
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _estado == 'aplicado'
                      ? 'Este conteo ya se aplicó.'
                      : 'Este conteo se canceló.',
                  style: txtBody(15, color: AbakoColors.textMuted),
                ),
              ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final angosto = constraints.maxWidth < 700;
                final gutter = angosto ? 16.0 : 32.0;
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _cabecera(productos, angosto),
                          const SizedBox(height: 14),
                          Expanded(
                            child: _revisando
                                ? _revision(productos, angosto)
                                : _lista(productos, angosto),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _cabecera(List<ProductoControl> productos, bool angosto) {
    final contados = productos.where((p) => _cantidadDe(p.id) != null).length;
    Widget pestana(String label, bool activa, VoidCallback onTap) => Expanded(
      child: Material(
        color: activa ? Colors.white : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: SizedBox(
            height: 40,
            child: Center(
              child: Text(label, style: txtBody(13.5, weight: FontWeight.w700)),
            ),
          ),
        ),
      ),
    );
    return TarjetaHist(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$contados de ${productos.length} contados',
                  style: txtBody(14, weight: FontWeight.w700),
                ),
              ),
              const Icon(
                Icons.visibility_off_outlined,
                size: 16,
                color: AbakoColors.textMuted,
              ),
              const SizedBox(width: 6),
              Text(
                'A ciegas',
                style: txtBody(12.5, color: AbakoColors.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: productos.isEmpty ? 0 : contados / productos.length,
              minHeight: 8,
              backgroundColor: const Color(0xFFECEAE3),
              color: AbakoColors.accentGreen,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AbakoColors.creamOuter,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                pestana('1 · Contar', !_revisando, () {
                  setState(() => _revisando = false);
                }),
                pestana('2 · Revisar diferencias', _revisando, _irARevisar),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _lista(List<ProductoControl> productos, bool angosto) {
    final texto = _busquedaCtrl.text;
    final visibles = productos.where((p) {
      final contado = _cantidadDe(p.id) != null;
      final pasaFiltro = switch (_filtro) {
        _Filtro.todos => true,
        _Filtro.sinContar => !contado,
        _Filtro.contados => contado,
      };
      return pasaFiltro && (texto.trim().isEmpty || p.coincide(texto));
    }).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: angosto ? double.infinity : 320,
              child: TextField(
                controller: _busquedaCtrl,
                onChanged: (_) => setState(() {}),
                style: txtBody(14.5),
                decoration: InputDecoration(
                  hintText: 'Buscar en la lista…',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(
                      color: AbakoColors.inputBorder,
                      width: 1.5,
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(
                      color: AbakoColors.inputBorder,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
            ),
            for (final (f, label) in [
              (_Filtro.todos, 'Todos'),
              (_Filtro.sinContar, 'Sin contar'),
              (_Filtro.contados, 'Contados'),
            ])
              ChipFiltro(
                label: label,
                activo: _filtro == f,
                onTap: () => setState(() => _filtro = f),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            clipBehavior: Clip.antiAlias,
            child: visibles.isEmpty
                ? Center(
                    child: Text(
                      'No hay productos con este filtro.',
                      style: txtBody(14, color: AbakoColors.textMuted),
                    ),
                  )
                : ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      6,
                      16 + (esEscritorio ? 12 : 0),
                      24,
                    ),
                    itemCount: visibles.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: Color(0xFFF0EEE8)),
                    itemBuilder: (context, i) {
                      final p = visibles[i];
                      return _FilaConteo(
                        key: ValueKey(p.id),
                        producto: p,
                        cantidad: _cantidadDe(p.id),
                        grande: angosto,
                        onCambio: (c) => _programarGuardado(p.id, c),
                      );
                    },
                  ),
          ),
        ),
        const SizedBox(height: 12),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SizedBox(
              height: 50,
              child: FilledButton(
                onPressed: _irARevisar,
                style: FilledButton.styleFrom(
                  backgroundColor: AbakoColors.accentGreen,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  'Terminé, revisar diferencias',
                  style: txtBody(
                    15,
                    weight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _revision(List<ProductoControl> productos, bool angosto) {
    final porId = {for (final p in productos) p.id: p};
    final items = _items.values
        .where((i) => porId.containsKey(i.productoId))
        .toList();
    final diferencias = items.where((i) => i.diferencia.abs() >= 0.005).toList()
      ..sort(
        (a, b) => (a.diferencia * porId[a.productoId]!.costo).compareTo(
          b.diferencia * porId[b.productoId]!.costo,
        ),
      );
    final total = diferencias.fold(
      0.0,
      (t, i) => t + i.diferencia * porId[i.productoId]!.costo,
    );
    final sinContar = productos.length - items.length;

    Widget fila(ItemConteo i) {
      final p = porId[i.productoId]!;
      final d = i.diferencia;
      final color = d < 0
          ? AbakoColors.statusAgotadoText
          : AbakoColors.statusOkText;
      final cambio = '${d > 0 ? '+' : '−'}${fmtCant(d.abs())}';
      final valor = '${d < 0 ? '−' : '+'}${fmtPesos((d * p.costo).abs())}';
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            ProductAvatar(nombre: p.nombre, size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.nombre, style: txtBody(14, weight: FontWeight.w600)),
                  Text(
                    'Sistema ${fmtCant(i.stockSistema)} · contaste ${fmtCant(i.cantidad)}',
                    style: txtBody(12.5, color: AbakoColors.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  cambio,
                  style: txtBody(15, weight: FontWeight.w700, color: color),
                ),
                Text(valor, style: txtBody(12.5, color: color)),
              ],
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                18,
                16,
                18 + (esEscritorio ? 12 : 0),
                24,
              ),
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AbakoColors.cream,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Wrap(
                    spacing: 26,
                    runSpacing: 6,
                    children: [
                      Text(
                        '${items.length - diferencias.length} coinciden',
                        style: txtBody(14),
                      ),
                      Text(
                        '${diferencias.length} con diferencia',
                        style: txtBody(14, weight: FontWeight.w700),
                      ),
                      Text.rich(
                        TextSpan(
                          style: txtBody(14),
                          children: [
                            const TextSpan(text: 'Total a costo '),
                            TextSpan(
                              text: total == 0
                                  ? fmtPesos(0)
                                  : '${total < 0 ? '−' : '+'}${fmtPesos(total.abs())}',
                              style: txtBody(
                                14,
                                weight: FontWeight.w700,
                                color: total < 0
                                    ? AbakoColors.statusAgotadoText
                                    : AbakoColors.statusOkText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (sinContar > 0)
                        Text(
                          '$sinContar sin contar (no se tocan)',
                          style: txtBody(14, color: AbakoColors.textMuted),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Text(
                      'Todavía no contaste ningún producto.',
                      style: txtBody(14, color: AbakoColors.textMuted),
                    ),
                  )
                else if (diferencias.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Text(
                      'Todo lo contado coincide con el sistema.',
                      style: txtBody(14, color: AbakoColors.statusOkText),
                    ),
                  )
                else
                  for (final i in diferencias) ...[
                    fila(i),
                    const Divider(height: 1, color: Color(0xFFF0EEE8)),
                  ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                if (!angosto) ...[
                  Expanded(
                    child: Text(
                      'Se registra como un conteo, con un ajuste por cada '
                      'producto con diferencia.',
                      style: txtBody(13, color: AbakoColors.textMuted),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                OutlinedButton(
                  onPressed: () => setState(() => _revisando = false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AbakoColors.textLabel,
                    side: const BorderSide(
                      color: AbakoColors.inputBorder,
                      width: 1.5,
                    ),
                    minimumSize: const Size(0, 50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    'Seguir contando',
                    style: txtBody(14, weight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: angosto ? 1 : 0,
                  child: SizedBox(
                    height: 50,
                    child: FilledButton(
                      onPressed: items.isEmpty || _aplicando
                          ? null
                          : () => _aplicar(items, diferencias.length),
                      style: FilledButton.styleFrom(
                        backgroundColor: AbakoColors.accentGreen,
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _aplicando
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              diferencias.isEmpty
                                  ? 'Cerrar conteo'
                                  : 'Aplicar ${diferencias.length} ajustes',
                              style: txtBody(
                                15,
                                weight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Una fila del conteo: el producto y cuántos contaste (vacío = sin contar).
/// No muestra el stock del sistema a propósito.
class _FilaConteo extends StatefulWidget {
  const _FilaConteo({
    super.key,
    required this.producto,
    required this.cantidad,
    required this.grande,
    required this.onCambio,
  });
  final ProductoControl producto;
  final double? cantidad;
  final bool grande;
  final ValueChanged<double> onCambio;

  @override
  State<_FilaConteo> createState() => _FilaConteoState();
}

class _FilaConteoState extends State<_FilaConteo> {
  late final _ctrl = TextEditingController(
    text: widget.cantidad == null ? '' : fmtCant(widget.cantidad!),
  );
  final _focus = FocusNode();

  @override
  void didUpdateWidget(_FilaConteo old) {
    super.didUpdateWidget(old);
    // Lo que llega de la base (otro dispositivo, o lo recién guardado) se
    // muestra si no se está escribiendo en este campo.
    if (!_focus.hasFocus && widget.cantidad != old.cantidad) {
      _ctrl.text = widget.cantidad == null ? '' : fmtCant(widget.cantidad!);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _sumar(double d) {
    final actual = double.tryParse(_ctrl.text.replaceAll(',', '.'));
    // Sin contar todavía: "+" arranca en 1 y "−" marca 0 (no hay ninguno).
    final nuevo = actual == null
        ? (d > 0 ? 1.0 : 0.0)
        : (actual + d < 0 ? 0.0 : actual + d);
    _ctrl.text = fmtCant(nuevo);
    widget.onCambio(nuevo);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.producto;
    final contado = widget.cantidad != null;
    final lado = widget.grande ? 44.0 : 38.0;
    Widget boton(IconData icono, String ayuda, double d) => SizedBox(
      width: lado,
      height: lado,
      child: Tooltip(
        message: ayuda,
        child: OutlinedButton(
          onPressed: () => _sumar(d),
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: AbakoColors.cream,
            foregroundColor: AbakoColors.textLabel,
            side: const BorderSide(color: AbakoColors.inputBorder, width: 1.5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Icon(icono, size: 18),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          ProductAvatar(nombre: p.nombre, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.nombre, style: txtBody(14.5, weight: FontWeight.w600)),
                Text(
                  p.sku ?? 'Sin código',
                  style: txtBody(12.5, color: AbakoColors.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          boton(Icons.remove, 'Uno menos', -1),
          SizedBox(
            width: 64,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: TextField(
                controller: _ctrl,
                focusNode: _focus,
                textAlign: TextAlign.center,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                ],
                onChanged: (t) {
                  final v = double.tryParse(t.replaceAll(',', '.'));
                  if (v != null) widget.onCambio(v);
                },
                style: txtBody(16, weight: FontWeight.w700),
                decoration: InputDecoration(
                  hintText: '—',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(
                      color: contado
                          ? AbakoColors.accentGreen
                          : AbakoColors.inputBorder,
                      width: 1.5,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(
                      color: AbakoColors.accentGreen,
                      width: 2,
                    ),
                  ),
                ),
              ),
            ),
          ),
          boton(Icons.add, 'Uno más', 1),
        ],
      ),
    );
  }
}
