import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3/common.dart' hide Row;

import '../../db.dart';
import '../../theme/abako_colors.dart';
import '../../utils/app_snackbar.dart';
import '../../utils/formato.dart';
import '../../utils/money_input.dart';
import '../../utils/plataforma.dart';
import '../../utils/product_avatar.dart';
import '../../widgets/barcode_scan_screen.dart';
import '../historial/historial_comun.dart';
import 'compras_datos.dart';
import 'orden_animaciones.dart';
import 'orden_movil.dart';
import 'recibir_orden_page.dart';

/// Armar (o seguir armando) una orden. Cada cambio se guarda en el momento:
/// la orden queda como borrador en la lista aunque se salga de la pantalla,
/// se cierre la app o se siga desde otro dispositivo.
class OrdenEditorPage extends StatefulWidget {
  const OrdenEditorPage({
    super.key,
    this.ordenId,
    this.conSugeridos = false,
    this.paraRecibir = false,
  });

  /// null = orden nueva (la fila se crea con el primer cambio).
  final String? ordenId;

  /// Arranca con todo lo que se está acabando ya agregado.
  final bool conSugeridos;

  /// Entrada "Cargar mercadería que llegó": el botón principal es recibir.
  final bool paraRecibir;

  @override
  State<OrdenEditorPage> createState() => _OrdenEditorPageState();
}

class _OrdenEditorPageState extends State<OrdenEditorPage> {
  late final String _id = widget.ordenId ?? nuevoId();
  OrdenCompra? _orden;
  List<LineaOrden> _lineas = const [];
  // La hoja de la orden (celular) es otra ruta: escucha las líneas acá.
  final _lineasVN = ValueNotifier<List<LineaOrden>>(const []);
  List<ProductoCompra>? _productos;
  List<({String nombre, int ordenes})> _proveedores = const [];
  int _semanas = 3;
  bool _sugeridosAplicados = false;

  final _proveedorCtrl = TextEditingController();
  final _buscarCtrl = TextEditingController();
  final _buscarFocus = FocusNode();
  Timer? _guardarProveedor;
  final _subs = <StreamSubscription<ResultSet>>[];

  @override
  void initState() {
    super.initState();
    final desde30 = isoDia(DateTime.now().subtract(const Duration(days: 30)));
    _subs.addAll([
      db.watch(qOrden, parameters: [_id]).listen((r) {
        final o = r.isEmpty ? null : OrdenCompra.fromRow(r.first);
        if (o != null && _orden == null && _proveedorCtrl.text.isEmpty) {
          _proveedorCtrl.text = o.proveedor ?? '';
        }
        setState(() => _orden = o);
      }),
      db.watch(qLineas, parameters: [_id]).listen((r) {
        setState(() => _lineas = r.map(LineaOrden.fromRow).toList());
        _lineasVN.value = _lineas;
      }),
      db.watch(qProductosCompra, parameters: [desde30]).listen((r) {
        setState(() => _productos = r.map(ProductoCompra.fromRow).toList());
        _aplicarSugeridosIniciales();
      }),
      db.watch(qOrdenes).listen((r) {
        setState(
          () => _proveedores = proveedoresDe(r.map(OrdenCompra.fromRow)),
        );
      }),
    ]);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    // Un proveedor recién tipeado que todavía no se guardó, se guarda igual.
    final pendiente = _guardarProveedor?.isActive ?? false;
    _guardarProveedor?.cancel();
    if (pendiente) {
      cambiarProveedor(
        _id,
        _proveedorCtrl.text,
      ).then((_) => limpiarBorradorVacio(_id));
    } else {
      limpiarBorradorVacio(_id);
    }
    _lineasVN.dispose();
    _proveedorCtrl.dispose();
    _buscarCtrl.dispose();
    _buscarFocus.dispose();
    super.dispose();
  }

  Future<void> _aplicarSugeridosIniciales() async {
    if (!widget.conSugeridos || _sugeridosAplicados) return;
    _sugeridosAplicados = true;
    await _agregarTodos();
  }

  void _onProveedor(String texto) {
    _guardarProveedor?.cancel();
    _guardarProveedor = Timer(
      const Duration(milliseconds: 600),
      () => cambiarProveedor(_id, texto),
    );
    setState(() {});
  }

  void _elegirProveedor(String nombre) {
    _proveedorCtrl.text = nombre;
    _guardarProveedor?.cancel();
    cambiarProveedor(_id, nombre);
    setState(() {});
  }

  Future<void> _agregar(ProductoCompra p, double cantidad) async {
    await agregarLinea(_id, p, cantidad <= 0 ? 1 : cantidad);
    _buscarCtrl.clear();
    if (esEscritorio) _buscarFocus.requestFocus();
    setState(() {});
  }

  Future<void> _agregarTodos() async {
    final productos = _productos;
    if (productos == null) return;
    final ya = _lineas.map((l) => l.productoId).toSet();
    for (final s in sugeridosPara(productos, _proveedorCtrl.text, _semanas)) {
      if (!ya.contains(s.producto.id)) {
        await agregarLinea(_id, s.producto, s.cantidad);
      }
    }
  }

  Future<void> _escanear() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScanScreen()),
    );
    if (code == null || !mounted) return;
    final p = _productos?.where((p) => p.sku == code).firstOrNull;
    if (p == null) {
      mostrarSnack(context, 'No hay ningún producto con el código $code');
      return;
    }
    await _agregar(p, 1);
  }

  Future<void> _editarCosto(LineaOrden l) async {
    final ctrl = TextEditingController(text: fmtMoneyInput(l.costo));
    final nuevo = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AbakoColors.surface,
        title: Text(
          'Costo de ${l.nombre}',
          style: txtDisplay(18, weight: FontWeight.w600),
        ),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: const [MoneyInputFormatter()],
                onSubmitted: (_) => Navigator.pop(ctx, parseMoney(ctrl.text)),
                decoration: const InputDecoration(
                  prefixText: '\$ ',
                  labelText: 'Costo por unidad',
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Cargado en el producto: ${fmtPesos(l.costoActual)}',
                style: txtBody(12.5, color: AbakoColors.textMuted),
              ),
            ],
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
    if (nuevo != null && nuevo >= 0) await cambiarCosto(l.id, nuevo);
  }

  Future<void> _copiar() async {
    await Clipboard.setData(
      ClipboardData(text: textoPedido(_proveedorCtrl.text, _lineas)),
    );
    if (mounted) {
      mostrarSnack(context, 'Pedido copiado: pegalo en WhatsApp');
    }
  }

  Future<void> _confirmar() async {
    await cambiarProveedor(_id, _proveedorCtrl.text);
    await confirmarPedido(_id);
    if (!mounted) return;
    final recibir = await mostrarPedidoConfirmado(
      context,
      resumen: resumenOrden(_lineas),
      proveedor: _proveedorCtrl.text,
      total: _lineas.fold(0.0, (t, l) => t + l.subtotal),
    );
    if (!mounted) return;
    if (recibir == true) {
      await _recibir();
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _cantidad(LineaOrden l, double n) =>
      n <= 0 ? quitarLinea(l.id) : cambiarCantidad(l.id, n);

  /// Celular: la orden sube en una hoja para el repaso final.
  Future<void> _abrirHoja() async {
    final pendiente = _orden?.esPendiente ?? false;
    final recibir = pendiente || widget.paraRecibir;
    final accion = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AbakoColors.creamOuter,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (hoja) => FractionallySizedBox(
        heightFactor: 0.9,
        child: HojaOrden(
          lineas: _lineasVN,
          onCantidad: _cantidad,
          onCosto: (l, c) => cambiarCosto(l.id, c),
          onQuitar: (l) => quitarLinea(l.id),
          onCopiar: _copiar,
          textoPrincipal: recibir ? 'Recibir' : 'Confirmar pedido',
          onPrincipal: () => Navigator.pop(hoja, true),
          onCerrar: () => Navigator.pop(hoja, false),
        ),
      ),
    );
    if (accion != true || !mounted) return;
    recibir ? await _recibir() : await _confirmar();
  }

  /// Celular: elegir un proveedor usado o escribir uno nuevo.
  Future<void> _hojaProveedor() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AbakoColors.surface,
      showDragHandle: true,
      builder: (hoja) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          20 + MediaQuery.of(hoja).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Proveedor', style: txtDisplay(19, weight: FontWeight.w600)),
            const SizedBox(height: 12),
            TextField(
              controller: _proveedorCtrl,
              autofocus: _proveedores.isEmpty,
              textCapitalization: TextCapitalization.words,
              onChanged: _onProveedor,
              onSubmitted: (_) => Navigator.pop(hoja),
              style: txtBody(15),
              decoration: const InputDecoration(hintText: 'Ej. El Portal'),
            ),
            if (_proveedores.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in _proveedores.take(8))
                    ChipFiltro(
                      label: '${p.nombre} · ${p.ordenes}',
                      activo:
                          p.nombre.toLowerCase() ==
                          _proveedorCtrl.text.trim().toLowerCase(),
                      onTap: () {
                        _elegirProveedor(p.nombre);
                        Navigator.pop(hoja);
                      },
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _recibir() async {
    _guardarProveedor?.cancel();
    await cambiarProveedor(_id, _proveedorCtrl.text);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => RecibirOrdenPage(ordenId: _id)),
    );
  }

  Future<void> _descartar() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AbakoColors.surface,
        title: Text(
          '¿Descartar el borrador?',
          style: txtDisplay(19, weight: FontWeight.w600),
        ),
        content: Text(
          'Se borra la orden con los ${_lineas.length} productos cargados.',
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
            child: const Text('Descartar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    _guardarProveedor?.cancel();
    await descartarBorrador(_id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final productos = _productos;
    final orden = _orden;
    final pendiente = orden?.esPendiente ?? false;
    final proveedor = _proveedorCtrl.text.trim();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f2): () =>
            _buscarFocus.requestFocus(),
      },
      child: Scaffold(
        backgroundColor: AbakoColors.creamOuter,
        appBar: AppBar(
          backgroundColor: AbakoColors.panelGreen,
          foregroundColor: AbakoColors.creamText,
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                proveedor.isEmpty ? 'Nueva orden' : 'Orden para $proveedor',
                style: txtDisplay(18, color: AbakoColors.creamText),
              ),
              Text(
                pendiente
                    ? 'Pedido confirmado · esperando la mercadería'
                    : 'Borrador · se guarda solo, podés salir y seguir después',
                style: txtBody(12, color: AbakoColors.onPanelMuted),
              ),
            ],
          ),
          actions: [
            if (orden?.esBorrador ?? false)
              TextButton(
                onPressed: _descartar,
                child: Text(
                  'Descartar',
                  style: txtBody(13.5, color: AbakoColors.onPanelMuted),
                ),
              ),
            const SizedBox(width: 8),
          ],
        ),
        body: productos == null
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, c) {
                  final ancho = c.maxWidth >= 1000;
                  final agregar = _PanelAgregar(
                    proveedorCtrl: _proveedorCtrl,
                    onProveedor: _onProveedor,
                    proveedores: _proveedores,
                    onElegirProveedor: _elegirProveedor,
                    buscarCtrl: _buscarCtrl,
                    buscarFocus: _buscarFocus,
                    onBuscar: () => setState(() {}),
                    onEscanear: esEscritorio ? null : _escanear,
                    productos: productos,
                    lineas: _lineas,
                    semanas: _semanas,
                    onSemanas: (s) => setState(() => _semanas = s),
                    onAgregar: _agregar,
                    onAgregarTodos: _agregarTodos,
                  );
                  final lista = _ListaOrden(
                    lineas: _lineas,
                    onCantidad: (l, n) =>
                        n <= 0 ? quitarLinea(l.id) : cambiarCantidad(l.id, n),
                    onCosto: _editarCosto,
                    onQuitar: (l) => quitarLinea(l.id),
                  );
                  final pie = _PieOrden(
                    total: _lineas.fold(0.0, (t, l) => t + l.subtotal),
                    productos: _lineas.length,
                    unidades: _lineas.fold(0.0, (t, l) => t + l.cantidad),
                    pendiente: pendiente,
                    paraRecibir: widget.paraRecibir,
                    habilitado: _lineas.isNotEmpty,
                    onCopiar: _copiar,
                    onConfirmar: _confirmar,
                    onRecibir: _recibir,
                  );
                  if (ancho) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(28, 20, 28, 20),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Con muchos sugeridos el panel no entra en el
                          // alto de la ventana: scrollea solo.
                          SizedBox(
                            width: 480,
                            child: SingleChildScrollView(
                              padding: EdgeInsets.only(
                                right: esEscritorio ? 12 : 0,
                              ),
                              child: agregar,
                            ),
                          ),
                          const SizedBox(width: 18),
                          Expanded(
                            child: TarjetaHist(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(child: lista),
                                  pie,
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  return OrdenMovil(
                    proveedor: proveedor,
                    onTocarProveedor: _hojaProveedor,
                    semanas: _semanas,
                    onSemanas: (n) => setState(() => _semanas = n),
                    buscarCtrl: _buscarCtrl,
                    onBuscar: () => setState(() {}),
                    onEscanear: esEscritorio ? null : _escanear,
                    productos: productos,
                    lineas: _lineas,
                    onAgregar: (p, n) => agregarLinea(_id, p, n),
                    onCantidad: _cantidad,
                    onSumarSugeridos: _agregarTodos,
                    onVerOrden: _abrirHoja,
                  );
                },
              ),
      ),
    );
  }
}

class _PanelAgregar extends StatelessWidget {
  const _PanelAgregar({
    required this.proveedorCtrl,
    required this.onProveedor,
    required this.proveedores,
    required this.onElegirProveedor,
    required this.buscarCtrl,
    required this.buscarFocus,
    required this.onBuscar,
    required this.onEscanear,
    required this.productos,
    required this.lineas,
    required this.semanas,
    required this.onSemanas,
    required this.onAgregar,
    required this.onAgregarTodos,
  });
  final TextEditingController proveedorCtrl;
  final ValueChanged<String> onProveedor;
  final List<({String nombre, int ordenes})> proveedores;
  final ValueChanged<String> onElegirProveedor;
  final TextEditingController buscarCtrl;
  final FocusNode buscarFocus;
  final VoidCallback onBuscar;
  final VoidCallback? onEscanear;
  final List<ProductoCompra> productos;
  final List<LineaOrden> lineas;
  final int semanas;
  final ValueChanged<int> onSemanas;
  final void Function(ProductoCompra p, double cantidad) onAgregar;
  final VoidCallback onAgregarTodos;

  InputDecoration _dec(String hint, {Widget? prefijo}) => InputDecoration(
    hintText: hint,
    prefixIcon: prefijo,
    isDense: true,
    filled: true,
    fillColor: AbakoColors.cream,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: AbakoColors.inputBorder, width: 1.5),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: AbakoColors.inputBorder, width: 1.5),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: AbakoColors.accentGreen, width: 2),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final proveedor = proveedorCtrl.text.trim();
    final enOrden = {for (final l in lineas) l.productoId};
    final texto = buscarCtrl.text;
    final encontrados = texto.trim().isEmpty
        ? const <ProductoCompra>[]
        : (productos.where((p) => p.coincide(texto)).toList()
                ..sort((a, b) => b.vendidas30.compareTo(a.vendidas30)))
              .take(6)
              .toList();
    final sugeridos = sugeridosPara(productos, proveedor, semanas);
    final delProveedor =
        proveedor.isNotEmpty &&
        sugeridos.any(
          (s) => s.producto.ultimoProveedor == proveedor.toLowerCase(),
        );
    final pendientes = sugeridos
        .where((s) => !enOrden.contains(s.producto.id))
        .toList();
    final otrosProveedores = proveedores
        .where((p) => p.nombre.toLowerCase() != proveedor.toLowerCase())
        .take(4)
        .toList();

    return TarjetaHist(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Proveedor', style: txtBody(13, weight: FontWeight.w700)),
          const SizedBox(height: 6),
          TextField(
            controller: proveedorCtrl,
            onChanged: onProveedor,
            style: txtBody(14.5),
            decoration: _dec('Ej. El Portal'),
          ),
          if (otrosProveedores.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in otrosProveedores)
                  ChipFiltro(
                    label: '${p.nombre} · ${p.ordenes}',
                    activo: false,
                    onTap: () => onElegirProveedor(p.nombre),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: buscarCtrl,
                  focusNode: buscarFocus,
                  autofocus: esEscritorio,
                  onChanged: (_) => onBuscar(),
                  onSubmitted: (_) {
                    if (encontrados.isNotEmpty) {
                      final p = encontrados.first;
                      onAgregar(p, p.sugerido(semanas));
                    }
                  },
                  style: txtBody(14.5),
                  decoration: _dec(
                    esEscritorio
                        ? 'Buscar o escanear producto…  (F2)'
                        : 'Buscar producto…',
                    prefijo: const Icon(Icons.search, size: 20),
                  ),
                ),
              ),
              if (onEscanear != null) ...[
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: onEscanear,
                  tooltip: 'Escanear código',
                  style: IconButton.styleFrom(
                    backgroundColor: AbakoColors.accentGreen,
                    minimumSize: const Size(48, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.qr_code_scanner),
                ),
              ],
            ],
          ),
          for (final p in encontrados)
            InkWell(
              onTap: () => onAgregar(p, p.sugerido(semanas)),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                child: Row(
                  children: [
                    ProductAvatar(nombre: p.nombre, size: 32),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.nombre,
                            style: txtBody(14, weight: FontWeight.w600),
                          ),
                          Text(
                            'Tenés ${fmtCant(p.stock)} · ${fmtPesos(p.costoSugerido)}',
                            style: txtBody(12, color: AbakoColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      enOrden.contains(p.id) ? '+1 más' : 'Agregar',
                      style: txtBody(
                        13,
                        weight: FontWeight.w700,
                        color: AbakoColors.statusOkText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      delProveedor
                          ? 'Para reponer de $proveedor'
                          : 'Para reponer',
                      style: txtBody(14.5, weight: FontWeight.w700),
                    ),
                    Text(
                      delProveedor
                          ? 'Lo que le comprás y se está acabando. Cantidad para cubrir:'
                          : 'Lo que se está acabando. Cantidad para cubrir:',
                      style: txtBody(12.5, color: AbakoColors.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: [
              for (final s in const [1, 2, 3, 4])
                ButtonSegment(value: s, label: Text('$s sem')),
            ],
            selected: {semanas},
            showSelectedIcon: false,
            onSelectionChanged: (v) => onSemanas(v.first),
          ),
          const SizedBox(height: 6),
          if (sugeridos.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No hay nada para reponer con esta cobertura.',
                style: txtBody(13, color: AbakoColors.textMuted),
              ),
            )
          else ...[
            for (final s in sugeridos.take(12))
              Container(
                constraints: const BoxConstraints(minHeight: 56),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: AbakoColors.divisor)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            s.producto.nombre,
                            style: txtBody(14, weight: FontWeight.w600),
                          ),
                          Text(
                            'Tenés ${fmtCant(s.producto.stock)} · vendés '
                            '${_fmtPorSemana(s.producto.porSemana)}/sem · '
                            '${fmtPesos(s.producto.costoSugerido)}',
                            style: txtBody(12, color: AbakoColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    enOrden.contains(s.producto.id)
                        ? Text(
                            'En la orden',
                            style: txtBody(12.5, color: AbakoColors.textMuted),
                          )
                        : OutlinedButton(
                            onPressed: () => onAgregar(s.producto, s.cantidad),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AbakoColors.statusOkText,
                              side: BorderSide(
                                color: AbakoColors.accentGreen,
                                width: 1.5,
                              ),
                              minimumSize: const Size(0, 38),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Text(
                              '+ ${fmtCant(s.cantidad)}',
                              style: txtBody(13, weight: FontWeight.w700),
                            ),
                          ),
                  ],
                ),
              ),
            if (sugeridos.length > 12)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Y ${sugeridos.length - 12} más.',
                  style: txtBody(12.5, color: AbakoColors.textMuted),
                ),
              ),
            if (pendientes.isNotEmpty) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: onAgregarTodos,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AbakoColors.statusOkText,
                  side: BorderSide(color: AbakoColors.accentGreen, width: 1.5),
                  minimumSize: const Size(0, 44),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.playlist_add, size: 20),
                label: Text(
                  'Agregar los ${pendientes.length} sugeridos',
                  style: txtBody(13.5, weight: FontWeight.w700),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _ListaOrden extends StatelessWidget {
  const _ListaOrden({
    required this.lineas,
    required this.onCantidad,
    required this.onCosto,
    required this.onQuitar,
  });
  final List<LineaOrden> lineas;
  final void Function(LineaOrden l, double cantidad) onCantidad;
  final ValueChanged<LineaOrden> onCosto;
  final ValueChanged<LineaOrden> onQuitar;

  @override
  Widget build(BuildContext context) {
    final filas = [
      for (final l in lineas)
        _FilaLinea(
          key: ValueKey(l.id),
          linea: l,
          onCantidad: (n) => onCantidad(l, n),
          onCosto: () => onCosto(l),
          onQuitar: () => onQuitar(l),
        ),
    ];
    final titulo = Text(
      'La orden · ${lineas.length} producto${lineas.length == 1 ? '' : 's'}',
      style: txtDisplay(19, weight: FontWeight.w600),
    );
    final vacio = Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Text(
        'Agregá productos buscándolos o desde "Para reponer".',
        style: txtBody(14, color: AbakoColors.textMuted),
      ),
    );
    return LayoutBuilder(
      builder: (context, c) {
        // En escritorio la lista ocupa el alto disponible y scrollea sola.
        if (c.maxHeight.isFinite) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              titulo,
              const SizedBox(height: 8),
              Expanded(
                child: lineas.isEmpty
                    ? Align(alignment: Alignment.topLeft, child: vacio)
                    : ListView(
                        padding: EdgeInsets.only(right: esEscritorio ? 12 : 0),
                        children: filas,
                      ),
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            titulo,
            const SizedBox(height: 8),
            if (lineas.isEmpty) vacio else ...filas,
          ],
        );
      },
    );
  }
}

class _FilaLinea extends StatefulWidget {
  const _FilaLinea({
    super.key,
    required this.linea,
    required this.onCantidad,
    required this.onCosto,
    required this.onQuitar,
  });
  final LineaOrden linea;
  final ValueChanged<double> onCantidad;
  final VoidCallback onCosto;
  final VoidCallback onQuitar;

  @override
  State<_FilaLinea> createState() => _FilaLineaState();
}

class _FilaLineaState extends State<_FilaLinea> {
  late final _ctrl = TextEditingController(
    text: fmtCant(widget.linea.cantidad),
  );
  final _focus = FocusNode();

  @override
  void didUpdateWidget(_FilaLinea old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && widget.linea.cantidad != old.linea.cantidad) {
      _ctrl.text = fmtCant(widget.linea.cantidad);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.linea;
    final dif = l.costo - l.costoActual;
    final nota = l.costoActual <= 0 || dif.abs() < 0.5
        ? null
        : '${dif < 0 ? 'Bajó' : 'Subió'} ${fmtPesos(dif.abs())} vs. el costo cargado';
    Widget paso(IconData i, String ayuda, double d) => SizedBox(
      width: 38,
      height: 38,
      child: Tooltip(
        message: ayuda,
        child: OutlinedButton(
          onPressed: () => widget.onCantidad(l.cantidad + d),
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: AbakoColors.cream,
            foregroundColor: AbakoColors.textLabel,
            side: BorderSide(color: AbakoColors.inputBorder, width: 1.5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
          ),
          child: Icon(i, size: 17),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: AbakoColors.divisor)),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          SizedBox(
            width: 250,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.nombre, style: txtBody(14, weight: FontWeight.w600)),
                Text(
                  nota ?? (l.sku ?? 'Sin código'),
                  style: txtBody(
                    12,
                    color: nota == null
                        ? AbakoColors.textMuted
                        : (dif < 0
                              ? AbakoColors.statusOkText
                              : AbakoColors.statusBajoText),
                  ),
                ),
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              paso(Icons.remove, 'Uno menos', -1),
              SizedBox(
                width: 56,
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
                  onSubmitted: (t) {
                    final v = double.tryParse(t.replaceAll(',', '.'));
                    if (v != null) widget.onCantidad(v);
                  },
                  onTapOutside: (_) {
                    final v = double.tryParse(_ctrl.text.replaceAll(',', '.'));
                    if (v != null && v != l.cantidad) widget.onCantidad(v);
                    _focus.unfocus();
                  },
                  style: txtBody(15, weight: FontWeight.w700),
                  decoration: const InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                  ),
                ),
              ),
              paso(Icons.add, 'Uno más', 1),
            ],
          ),
          OutlinedButton(
            onPressed: widget.onCosto,
            style: OutlinedButton.styleFrom(
              foregroundColor: AbakoColors.textDark,
              side: BorderSide(color: AbakoColors.inputBorder, width: 1.5),
              minimumSize: const Size(110, 38),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
            child: Text(
              '${fmtPesos(l.costo)} c/u',
              style: txtBody(13.5, weight: FontWeight.w600),
            ),
          ),
          SizedBox(
            width: 100,
            child: Text(
              fmtPesos(l.subtotal),
              textAlign: TextAlign.right,
              style: txtBody(14, weight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: 'Quitar',
            onPressed: widget.onQuitar,
            icon: const Icon(Icons.close, size: 18),
            color: AbakoColors.textMuted,
          ),
        ],
      ),
    );
  }
}

class _PieOrden extends StatelessWidget {
  const _PieOrden({
    required this.total,
    required this.productos,
    required this.unidades,
    required this.pendiente,
    required this.paraRecibir,
    required this.habilitado,
    required this.onCopiar,
    required this.onConfirmar,
    required this.onRecibir,
  });
  final double total;
  final int productos;
  final double unidades;
  final bool pendiente;
  final bool paraRecibir;
  final bool habilitado;
  final VoidCallback onCopiar;
  final VoidCallback onConfirmar;
  final VoidCallback onRecibir;

  @override
  Widget build(BuildContext context) {
    ButtonStyle contorno() => OutlinedButton.styleFrom(
      foregroundColor: AbakoColors.statusOkText,
      side: BorderSide(color: AbakoColors.accentGreen, width: 1.5),
      minimumSize: const Size(0, 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    ButtonStyle lleno() => FilledButton.styleFrom(
      backgroundColor: AbakoColors.accentGreen,
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 18),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    final copiar = OutlinedButton.icon(
      onPressed: habilitado ? onCopiar : null,
      style: contorno(),
      icon: const Icon(Icons.copy, size: 17),
      label: Text('WhatsApp', style: txtBody(14, weight: FontWeight.w700)),
    );
    final confirmar = pendiente || paraRecibir
        ? null
        : OutlinedButton(
            onPressed: habilitado ? onConfirmar : null,
            style: contorno(),
            child: Text(
              'Confirmar pedido',
              style: txtBody(14, weight: FontWeight.w700),
            ),
          );
    final recibir = FilledButton(
      onPressed: habilitado ? onRecibir : null,
      style: lleno(),
      child: Text(
        pendiente || paraRecibir ? 'Recibir' : 'Ya llegó: recibir',
        style: txtBody(14, weight: FontWeight.w700, color: Colors.white),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 180),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$productos producto${productos == 1 ? '' : 's'} · ${fmtCant(unidades)} u.',
                  style: txtBody(12.5, color: AbakoColors.textMuted),
                ),
                Text(fmtPesos(total), style: txtDisplay(24)),
              ],
            ),
          ),
          copiar,
          ?confirmar,
          recibir,
        ],
      ),
    );
  }
}

/// 4,7 · 3 · 0,5 (un decimal, con coma).
String _fmtPorSemana(double n) {
  final r = (n * 10).round() / 10;
  return r == r.roundToDouble()
      ? r.round().toString()
      : r.toStringAsFixed(1).replaceAll('.', ',');
}
