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
import '../historial/historial_comun.dart';
import '../historial/producto_ficha.dart';
import '../historial/ticket_panel.dart';
import 'conteo_page.dart';
import 'control_stock_datos.dart';

/// Inventario → Control de stock: ajustar un producto con causa obligatoria,
/// los que conviene controlar hoy, conteos por categoría y el registro de
/// todos los ajustes. Es el único lugar donde se corrige el stock (Editar
/// producto ya no lo permite).
class ControlStockVista extends StatefulWidget {
  const ControlStockVista({super.key, this.productoInicial, this.pedido = 0});

  /// Producto a dejar elegido al entrar (desde "Ajustar stock" del
  /// formulario). [pedido] cambia en cada pedido, así el mismo producto se
  /// puede pedir dos veces seguidas.
  final String? productoInicial;
  final int pedido;

  @override
  State<ControlStockVista> createState() => _ControlStockVistaState();
}

enum _FiltroRegistro { todos, perdidas, sobrantes, esteMes }

class _ControlStockVistaState extends State<ControlStockVista> {
  List<ProductoControl>? _productos;
  List<AjusteRegistrado> _registro = const [];
  List<Conteo> _conteos = const [];
  double _perdidasMes = 0;
  int _ajustesMes = 0;
  int _sinMotivo = 0;

  String? _seleccionId;
  _FiltroRegistro _filtro = _FiltroRegistro.todos;
  int _limite = 40;

  final _busquedaCtrl = TextEditingController();
  final _busquedaFocus = FocusNode();
  final _scroll = ScrollController();

  final _subs = <StreamSubscription<ResultSet>>[];
  StreamSubscription<ResultSet>? _subRegistro;

  @override
  void initState() {
    super.initState();
    _seleccionId = widget.productoInicial;
    final ahora = DateTime.now();
    final desde30 = isoDia(ahora.subtract(const Duration(days: 30)));
    final inicioMes = isoDia(DateTime(ahora.year, ahora.month));
    _subs.addAll([
      db.watch(qProductosControl, parameters: [desde30]).listen((rows) {
        setState(() => _productos = rows.map(ProductoControl.fromRow).toList());
      }),
      db.watch(qResumen, parameters: [inicioMes, inicioMes]).listen((rows) {
        final r = rows.first;
        setState(() {
          _perdidasMes = aDouble(r['perdidas_mes']) ?? 0;
          _ajustesMes = (r['ajustes_mes'] as num?)?.toInt() ?? 0;
          _sinMotivo = (r['sin_motivo'] as num?)?.toInt() ?? 0;
        });
      }),
      db.watch(qConteos).listen((rows) {
        setState(() => _conteos = rows.map(Conteo.fromRow).toList());
      }),
    ]);
    _seguirRegistro();
  }

  void _seguirRegistro() {
    _subRegistro?.cancel();
    _subRegistro = db.watch(qRegistro, parameters: [_limite]).listen((rows) {
      setState(() => _registro = rows.map(AjusteRegistrado.fromRow).toList());
    });
  }

  @override
  void didUpdateWidget(ControlStockVista old) {
    super.didUpdateWidget(old);
    if (widget.pedido != old.pedido && widget.productoInicial != null) {
      setState(() => _seleccionId = widget.productoInicial);
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _subRegistro?.cancel();
    _busquedaCtrl.dispose();
    _busquedaFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _elegir(String productoId) {
    setState(() {
      _seleccionId = productoId;
      _busquedaCtrl.clear();
    });
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  void _soltar() {
    setState(() => _seleccionId = null);
    _busquedaFocus.requestFocus();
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
    _elegir(p.id);
  }

  void _verMovimientos(String productoId) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          backgroundColor: AbakoColors.creamOuter,
          appBar: AppBar(
            backgroundColor: AbakoColors.panelGreen,
            foregroundColor: AbakoColors.creamText,
            title: Text(
              'Movimientos',
              style: txtDisplay(19, color: AbakoColors.creamText),
            ),
          ),
          body: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: ProductoFicha(
              productoId: productoId,
              onVerTicket: (ventaId) => Navigator.of(ctx).push(
                MaterialPageRoute(builder: (_) => TicketPage(ventaId: ventaId)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _empezarConteo(List<String> categorias) async {
    final elegida = await showDialog<({String? categoria})>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text(
          '¿Qué vas a contar?',
          style: txtDisplay(19, weight: FontWeight.w600),
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Contás a ciegas (sin ver lo que dice el sistema) y al final '
                'revisás las diferencias antes de aplicarlas. Se guarda solo: '
                'lo podés seguir otro día o desde el celular.',
                style: txtBody(13, color: AbakoColors.textMuted),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in categorias)
                    ChipFiltro(
                      label:
                          '$c (${_productos!.where((p) => p.categoria == c).length})',
                      activo: false,
                      onTap: () => Navigator.pop(ctx, (categoria: c)),
                    ),
                  ChipFiltro(
                    label: 'Todo el inventario (${_productos!.length})',
                    activo: false,
                    onTap: () => Navigator.pop(ctx, (categoria: null)),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
    if (elegida == null || !mounted) return;
    final id = await crearConteo(elegida.categoria);
    if (!mounted) return;
    _abrirConteo(id, elegida.categoria);
  }

  void _abrirConteo(String id, String? categoria) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ConteoPage(conteoId: id, categoria: categoria),
      ),
    );
  }

  Future<void> _revertir(AjusteRegistrado a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text(
          '¿Revertir este ajuste?',
          style: txtDisplay(19, weight: FontWeight.w600),
        ),
        content: Text(
          '${a.producto}: se registra un ajuste de '
          '${a.cantidad > 0 ? '−' : '+'}${fmtCant(a.cantidad.abs())} que lo '
          'deja sin efecto. El original queda en el registro.',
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
              backgroundColor: AbakoColors.accentGreen,
            ),
            child: const Text('Revertir'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await revertirAjuste(a);
    if (mounted) mostrarSnack(context, 'Ajuste revertido');
  }

  @override
  Widget build(BuildContext context) {
    final productos = _productos;
    if (productos == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final seleccion = productos.where((p) => p.id == _seleccionId).firstOrNull;
    final categorias = <String>{for (final p in productos) p.categoria}.toList()
      ..sort();
    final enCurso = _conteos.where((c) => c.enCurso).firstOrNull;
    final ultimoAplicado = _conteos
        .where((c) => c.estado == 'aplicado')
        .firstOrNull;
    final nuncaControlados = productos
        .where((p) => p.ultimoControl == null)
        .length;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f2): () {
          if (_seleccionId != null) setState(() => _seleccionId = null);
          _busquedaFocus.requestFocus();
        },
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final ancho = constraints.maxWidth;
          final dosColumnas = ancho >= 1000;
          final angosto = ancho < 700;
          final gutter = angosto ? 16.0 : 32.0;

          final kpis = _Kpis(
            perdidasMes: _perdidasMes,
            ajustesMes: _ajustesMes,
            sinMotivo: _sinMotivo,
            nuncaControlados: nuncaControlados,
            total: productos.length,
            ultimoConteo: ultimoAplicado,
            columnas: angosto ? 2 : 4,
          );
          final ajuste = _AjusteCard(
            key: ValueKey(seleccion?.id ?? 'buscar'),
            productos: productos,
            seleccion: seleccion,
            busquedaCtrl: _busquedaCtrl,
            busquedaFocus: _busquedaFocus,
            onElegir: _elegir,
            onSoltar: _soltar,
            onEscanear: esEscritorio ? null : _escanear,
            onVerMovimientos: _verMovimientos,
          );
          final sugeridos = _SugeridosCard(
            productos: sugeridosParaControlar(productos),
            onContar: _elegir,
          );
          final conteos = _ConteosCard(
            enCurso: enCurso,
            ultimoAplicado: ultimoAplicado,
            totalEnCurso: enCurso == null
                ? 0
                : productos
                      .where(
                        (p) =>
                            enCurso.categoria == null ||
                            p.categoria == enCurso.categoria,
                      )
                      .length,
            onEmpezar: () => _empezarConteo(categorias),
            onSeguir: enCurso == null
                ? null
                : () => _abrirConteo(enCurso.id, enCurso.categoria),
          );
          final registro = _RegistroCard(
            ajustes: _registro,
            filtro: _filtro,
            onFiltro: (f) => setState(() => _filtro = f),
            hayMas: _registro.length >= _limite,
            onVerMas: () {
              _limite += 40;
              _seguirRegistro();
            },
            onRevertir: _revertir,
            tabla: ancho >= 900,
          );

          const sep = SizedBox(height: 18);
          return ListView(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(
              gutter,
              18,
              gutter + (esEscritorio ? 12 : 0),
              32,
            ),
            children: [
              kpis,
              sep,
              if (dosColumnas)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: ajuste),
                    const SizedBox(width: 18),
                    SizedBox(
                      width: 400,
                      child: Column(children: [sugeridos, sep, conteos]),
                    ),
                  ],
                )
              else ...[
                ajuste,
                sep,
                conteos,
                sep,
                sugeridos,
              ],
              sep,
              registro,
            ],
          );
        },
      ),
    );
  }
}

class _Kpis extends StatelessWidget {
  const _Kpis({
    required this.perdidasMes,
    required this.ajustesMes,
    required this.sinMotivo,
    required this.nuncaControlados,
    required this.total,
    required this.ultimoConteo,
    required this.columnas,
  });
  final double perdidasMes;
  final int ajustesMes;
  final int sinMotivo;
  final int nuncaControlados;
  final int total;
  final Conteo? ultimoConteo;
  final int columnas;

  @override
  Widget build(BuildContext context) {
    Widget tarjeta(
      String eyebrow,
      String valor,
      String bajada, {
      bool verde = false,
      Color? colorValor,
    }) {
      final fg = verde ? AbakoColors.creamText : AbakoColors.textDark;
      return Container(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        decoration: BoxDecoration(
          color: verde ? AbakoColors.panelGreen : Colors.white,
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
            Text(valor, style: txtDisplay(28, color: colorValor ?? fg)),
            const SizedBox(height: 2),
            Text(
              bajada,
              maxLines: 2,
              style: txtBody(
                12.5,
                color: verde ? const Color(0xFFDCEBE2) : AbakoColors.textMuted,
              ),
            ),
          ],
        ),
      );
    }

    final mes = diasMeses[DateTime.now().month - 1];
    final hijos = [
      tarjeta(
        'PÉRDIDAS DE ${mes.toUpperCase()}',
        fmtPesos(perdidasMes),
        'ajustes en menos, a costo',
        verde: true,
      ),
      tarjeta(
        'AJUSTES DEL MES',
        '$ajustesMes',
        sinMotivo > 0
            ? '$sinMotivo viejos sin motivo (de Editar producto)'
            : 'todos con motivo',
        colorValor: AbakoColors.textDark,
      ),
      tarjeta(
        'NUNCA CONTROLADOS',
        '$nuncaControlados',
        'de $total productos',
        colorValor: nuncaControlados > 0 ? AbakoColors.statusBajoText : null,
      ),
      tarjeta(
        'ÚLTIMO CONTEO',
        ultimoConteo == null
            ? 'Nunca'
            : fmtDiaMes(ultimoConteo!.cerradoEn ?? ultimoConteo!.creadoEn),
        ultimoConteo == null
            ? 'empezá por la categoría que más vendés'
            : '${ultimoConteo!.titulo} · ${ultimoConteo!.ajustes} ajustes',
      ),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        const gap = 14.0;
        final w = (c.maxWidth - gap * (columnas - 1)) / columnas;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final h in hijos) SizedBox(width: w, child: h)],
        );
      },
    );
  }
}

const diasMeses = [
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// "Ajustar un producto": buscar o escanear, decir cuántos hay de verdad,
/// elegir el motivo (obligatorio) y registrar.
class _AjusteCard extends StatefulWidget {
  const _AjusteCard({
    super.key,
    required this.productos,
    required this.seleccion,
    required this.busquedaCtrl,
    required this.busquedaFocus,
    required this.onElegir,
    required this.onSoltar,
    required this.onEscanear,
    required this.onVerMovimientos,
  });
  final List<ProductoControl> productos;
  final ProductoControl? seleccion;
  final TextEditingController busquedaCtrl;
  final FocusNode busquedaFocus;
  final ValueChanged<String> onElegir;
  final VoidCallback onSoltar;
  final VoidCallback? onEscanear;
  final ValueChanged<String> onVerMovimientos;

  @override
  State<_AjusteCard> createState() => _AjusteCardState();
}

class _AjusteCardState extends State<_AjusteCard> {
  // Se carga lo que hay de verdad, no cuánto sumar o restar: contar es más
  // natural que calcular la diferencia (y evita errores de signo).
  late final _contadoCtrl = TextEditingController(
    text: widget.seleccion == null ? '' : fmtCant(widget.seleccion!.stock),
  );
  final _notaCtrl = TextEditingController();
  String? _causa;
  bool _guardando = false;

  @override
  void dispose() {
    _contadoCtrl.dispose();
    _notaCtrl.dispose();
    super.dispose();
  }

  double? get _contado =>
      double.tryParse(_contadoCtrl.text.trim().replaceAll(',', '.'));

  void _sumar(double d) {
    final actual = _contado ?? widget.seleccion?.stock ?? 0;
    final nuevo = (actual + d) < 0 ? 0.0 : actual + d;
    setState(() => _contadoCtrl.text = fmtCant(nuevo));
  }

  Future<void> _registrar() async {
    final p = widget.seleccion;
    final contado = _contado;
    if (p == null || contado == null || _causa == null) return;
    setState(() => _guardando = true);
    try {
      final nota = _notaCtrl.text.trim();
      final delta = await registrarAjuste(
        productoId: p.id,
        contado: contado,
        causa: _causa!,
        nota: nota.isEmpty ? null : nota,
      );
      if (!mounted) return;
      mostrarSnack(
        context,
        delta.abs() < 0.005
            ? '${p.nombre}: control registrado, coincide'
            : '${p.nombre}: ${fmtCant(contado - delta)} → ${fmtCant(contado)}',
      );
      widget.onSoltar();
    } catch (e) {
      if (mounted) mostrarSnack(context, 'No se pudo registrar: $e');
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.seleccion;
    return TarjetaHist(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ajustar un producto',
            style: txtDisplay(19, weight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            'Escaneá o buscá, decí cuántos hay de verdad y por qué. Queda '
            'registrado con tu nombre.',
            style: txtBody(13, color: AbakoColors.textMuted),
          ),
          const SizedBox(height: 14),
          if (p == null) _buscador() else ..._formulario(p),
        ],
      ),
    );
  }

  Widget _buscador() {
    final texto = widget.busquedaCtrl.text;
    final coinciden = texto.trim().isEmpty
        ? const <ProductoControl>[]
        : (widget.productos.where((p) => p.coincide(texto)).toList()
                ..sort((a, b) => b.vendidas30.compareTo(a.vendidas30)))
              .take(6)
              .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: widget.busquedaCtrl,
                focusNode: widget.busquedaFocus,
                autofocus: esEscritorio,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) {
                  if (coinciden.isNotEmpty) widget.onElegir(coinciden.first.id);
                },
                style: txtBody(15),
                decoration: InputDecoration(
                  hintText: 'Buscá por nombre o código…',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: esEscritorio
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: AbakoColors.inputBorder,
                                width: 1.5,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'F2',
                              style: txtBody(
                                12,
                                weight: FontWeight.w700,
                                color: AbakoColors.textMuted,
                              ),
                            ),
                          ),
                        )
                      : null,
                  filled: true,
                  fillColor: AbakoColors.cream,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                    borderSide: const BorderSide(
                      color: AbakoColors.inputBorder,
                      width: 1.5,
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                    borderSide: const BorderSide(
                      color: AbakoColors.inputBorder,
                      width: 1.5,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                    borderSide: const BorderSide(
                      color: AbakoColors.accentGreen,
                      width: 2,
                    ),
                  ),
                ),
              ),
            ),
            if (widget.onEscanear != null) ...[
              const SizedBox(width: 10),
              IconButton.filled(
                onPressed: widget.onEscanear,
                tooltip: 'Escanear código',
                style: IconButton.styleFrom(
                  backgroundColor: AbakoColors.accentGreen,
                  minimumSize: const Size(50, 50),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                icon: const Icon(Icons.qr_code_scanner, size: 22),
              ),
            ],
          ],
        ),
        if (coinciden.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final c in coinciden)
            InkWell(
              onTap: () => widget.onElegir(c.id),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                child: Row(
                  children: [
                    ProductAvatar(nombre: c.nombre, size: 34),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c.nombre,
                            style: txtBody(14, weight: FontWeight.w600),
                          ),
                          Text(
                            '${c.categoria} · ${c.sku ?? 'sin código'}',
                            style: txtBody(12, color: AbakoColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      'Sistema ${fmtCant(c.stock)}',
                      style: txtBody(13, color: AbakoColors.textLabel),
                    ),
                  ],
                ),
              ),
            ),
        ] else if (widget.busquedaCtrl.text.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'No hay productos con ese nombre o código.',
            style: txtBody(13, color: AbakoColors.textMuted),
          ),
        ],
      ],
    );
  }

  List<Widget> _formulario(ProductoControl p) {
    final contado = _contado;
    final delta = contado == null ? null : contado - p.stock;
    final coincide = delta != null && delta.abs() < 0.005;
    final sobranteCompra = _causa == 'sobrante' && (delta ?? 0) > 0;
    final listo = contado != null && _causa != null && !_guardando;
    final ultimo = p.ultimoControl == null
        ? 'nunca controlado'
        : 'último control ${fmtDiaMes(p.ultimoControl!)}';

    final (fondo, color, titulo, texto) = delta == null
        ? (
            AbakoColors.surfaceMuted,
            AbakoColors.textLabel,
            'Cargá cuántos hay',
            'Podés tipear el número o usar − y +.',
          )
        : coincide
        ? (
            AbakoColors.statusOkBg,
            AbakoColors.statusOkText,
            'Coincide con el sistema',
            'Igual podés registrarlo: queda como control.',
          )
        : delta < 0
        ? (
            AbakoColors.statusAgotadoBg,
            AbakoColors.statusAgotadoText,
            'Faltan ${fmtCant(-delta)} u. → queda en ${fmtCant(contado!)}',
            'Pérdida de ${fmtPesos(-delta * p.costo)} a costo',
          )
        : (
            AbakoColors.statusBajoBg,
            AbakoColors.statusBajoText,
            'Sobran ${fmtCant(delta)} u. → queda en ${fmtCant(contado!)}',
            '${fmtPesos(delta * p.costo)} a costo',
          );

    Widget paso(IconData icono, String ayuda, double d) => SizedBox(
      width: 48,
      height: 48,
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
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Icon(icono, size: 20),
        ),
      ),
    );

    return [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AbakoColors.cream,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            ProductAvatar(nombre: p.nombre, size: 46),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.nombre, style: txtBody(15.5, weight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    '${p.categoria} · costo ${fmtPesos(p.costo)} · $ultimo'
                    '${p.vendidas30 > 0 ? ' · vendiste ${fmtCant(p.vendidas30)} en 30 días' : ''}',
                    style: txtBody(12.5, color: AbakoColors.textMuted),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 4,
                    children: [
                      TextButton(
                        onPressed: widget.onSoltar,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: const Size(0, 32),
                        ),
                        child: Text(
                          'Cambiar producto',
                          style: txtBody(
                            13,
                            weight: FontWeight.w600,
                            color: AbakoColors.statusOkText,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => widget.onVerMovimientos(p.id),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: const Size(0, 32),
                        ),
                        child: Text(
                          'Ver movimientos',
                          style: txtBody(
                            13,
                            weight: FontWeight.w600,
                            color: AbakoColors.statusOkText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  'El sistema dice',
                  style: txtBody(12, color: AbakoColors.textMuted),
                ),
                Text(fmtCant(p.stock), style: txtDisplay(28)),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 16,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '¿Cuántos hay de verdad?',
                style: txtBody(13, weight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  paso(Icons.remove, 'Uno menos', -1),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 84,
                    child: TextField(
                      controller: _contadoCtrl,
                      autofocus: true,
                      textAlign: TextAlign.center,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                      ],
                      onChanged: (_) => setState(() {}),
                      style: txtDisplay(24),
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: AbakoColors.textDark,
                            width: 2,
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: AbakoColors.textDark,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  paso(Icons.add, 'Uno más', 1),
                ],
              ),
            ],
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 240, maxWidth: 420),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: fondo,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titulo,
                    style: txtBody(15.5, weight: FontWeight.w700, color: color),
                  ),
                  const SizedBox(height: 2),
                  Text(texto, style: txtBody(12.5, color: color)),
                ],
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Text.rich(
        TextSpan(
          style: txtBody(13, weight: FontWeight.w700),
          children: const [
            TextSpan(text: 'Motivo '),
            TextSpan(
              text: '*',
              style: TextStyle(color: AbakoColors.statusAgotadoText),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final c in causasManuales)
            ChipFiltro(
              label: c.etiqueta,
              activo: _causa == c.id,
              onTap: () => setState(() => _causa = c.id),
            ),
        ],
      ),
      if (sobranteCompra) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFE3EFF5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.info_outline,
                size: 18,
                color: Color(0xFF24566D),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '¿Es mercadería que llegó? Cargala con una orden de compra: '
                  'así queda el proveedor y el costo. El ajuste es para '
                  'corregir, no para ingresar compras.',
                  style: txtBody(13, color: const Color(0xFF24566D)),
                ),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 14),
      Text('Nota (opcional)', style: txtBody(13, weight: FontWeight.w700)),
      const SizedBox(height: 6),
      TextField(
        controller: _notaCtrl,
        style: txtBody(14),
        decoration: InputDecoration(
          hintText: 'Ej. paquete roto en el depósito',
          isDense: true,
          filled: true,
          fillColor: AbakoColors.cream,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 13,
          ),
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
      const SizedBox(height: 16),
      Row(
        children: [
          Expanded(
            child: Text(
              _causa == null
                  ? 'Elegí un motivo para poder registrar.'
                  : '${p.nombre}: ${fmtCant(p.stock)} → ${contado == null ? '?' : fmtCant(contado)}'
                        ' · ${etiquetaCausa(_causa)}',
              style: txtBody(13, color: AbakoColors.textMuted),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: listo ? _registrar : null,
              style: FilledButton.styleFrom(
                backgroundColor: AbakoColors.accentGreen,
                padding: const EdgeInsets.symmetric(horizontal: 24),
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
                      coincide ? 'Registrar control' : 'Registrar ajuste',
                      style: txtBody(
                        15,
                        weight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
            ),
          ),
        ],
      ),
    ];
  }
}

class _SugeridosCard extends StatelessWidget {
  const _SugeridosCard({required this.productos, required this.onContar});
  final List<ProductoControl> productos;
  final ValueChanged<String> onContar;

  @override
  Widget build(BuildContext context) {
    return TarjetaHist(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Para controlar hoy',
            style: txtDisplay(19, weight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            'Los que más se venden y hace más de una semana nadie cuenta.',
            style: txtBody(13, color: AbakoColors.textMuted),
          ),
          const SizedBox(height: 8),
          if (productos.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                'Todo lo que se vende está controlado esta semana.',
                style: txtBody(13, color: AbakoColors.statusOkText),
              ),
            )
          else
            for (final p in productos)
              Container(
                constraints: const BoxConstraints(minHeight: 60),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0xFFF0EEE8))),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            p.nombre,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: txtBody(14, weight: FontWeight.w600),
                          ),
                          Text(
                            'Vendiste ${fmtCant(p.vendidas30)} en 30 días · '
                            '${p.ultimoControl == null ? 'nunca controlado' : 'último control ${fmtDiaMes(p.ultimoControl!)}'}',
                            style: txtBody(12.5, color: AbakoColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () => onContar(p.id),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AbakoColors.statusOkText,
                        side: const BorderSide(
                          color: AbakoColors.accentGreen,
                          width: 1.5,
                        ),
                        minimumSize: const Size(0, 38),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        'Contar',
                        style: txtBody(13, weight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _ConteosCard extends StatelessWidget {
  const _ConteosCard({
    required this.enCurso,
    required this.ultimoAplicado,
    required this.totalEnCurso,
    required this.onEmpezar,
    required this.onSeguir,
  });
  final Conteo? enCurso;
  final Conteo? ultimoAplicado;
  final int totalEnCurso;
  final VoidCallback onEmpezar;
  final VoidCallback? onSeguir;

  @override
  Widget build(BuildContext context) {
    final c = enCurso;
    return TarjetaHist(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Conteo por categoría',
            style: txtDisplay(19, weight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            'Contás a ciegas una categoría entera y al final revisás las '
            'diferencias antes de aplicarlas.',
            style: txtBody(13, color: AbakoColors.textMuted),
          ),
          const SizedBox(height: 14),
          if (c != null) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AbakoColors.statusBajoBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Conteo de ${c.titulo} en curso',
                    style: txtBody(
                      14.5,
                      weight: FontWeight.w700,
                      color: AbakoColors.statusBajoText,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${c.contados} de $totalEnCurso contados · empezado '
                    '${fmtDiaMes(c.creadoEn)} ${fmtHora(c.creadoEn)}'
                    '${c.creadoPor == null ? '' : ' por ${c.creadoPor!.split('@').first}'}',
                    style: txtBody(12.5, color: AbakoColors.statusBajoText),
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: totalEnCurso == 0
                          ? 0
                          : (c.contados / totalEnCurso).clamp(0, 1),
                      minHeight: 7,
                      backgroundColor: Colors.white,
                      color: AbakoColors.accentGreen,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: onSeguir,
                style: FilledButton.styleFrom(
                  backgroundColor: AbakoColors.accentGreen,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  'Seguir contando',
                  style: txtBody(
                    14.5,
                    weight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ] else
            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                onPressed: onEmpezar,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AbakoColors.statusOkText,
                  side: const BorderSide(
                    color: AbakoColors.accentGreen,
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.playlist_add_check, size: 20),
                label: Text(
                  'Empezar un conteo',
                  style: txtBody(14.5, weight: FontWeight.w700),
                ),
              ),
            ),
          if (ultimoAplicado != null) ...[
            const SizedBox(height: 10),
            Text(
              'Último: ${ultimoAplicado!.titulo}, '
              '${fmtDiaMes(ultimoAplicado!.cerradoEn ?? ultimoAplicado!.creadoEn)}'
              ' · ${ultimoAplicado!.contados} contados, '
              '${ultimoAplicado!.ajustes} con diferencia',
              style: txtBody(12.5, color: AbakoColors.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

class _RegistroCard extends StatelessWidget {
  const _RegistroCard({
    required this.ajustes,
    required this.filtro,
    required this.onFiltro,
    required this.hayMas,
    required this.onVerMas,
    required this.onRevertir,
    required this.tabla,
  });
  final List<AjusteRegistrado> ajustes;
  final _FiltroRegistro filtro;
  final ValueChanged<_FiltroRegistro> onFiltro;
  final bool hayMas;
  final VoidCallback onVerMas;
  final ValueChanged<AjusteRegistrado> onRevertir;
  final bool tabla;

  static const _anchos = [118.0, 0.0, 110.0, 80.0, 0.0, 130.0, 110.0, 96.0];

  @override
  Widget build(BuildContext context) {
    final ahora = DateTime.now();
    final filtrados = ajustes.where((a) {
      return switch (filtro) {
        _FiltroRegistro.todos => true,
        _FiltroRegistro.perdidas => a.cantidad < 0,
        _FiltroRegistro.sobrantes => a.cantidad > 0,
        _FiltroRegistro.esteMes =>
          a.fecha.year == ahora.year && a.fecha.month == ahora.month,
      };
    }).toList();

    return TarjetaHist(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Registro de ajustes',
                style: txtDisplay(19, weight: FontWeight.w600),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (f, label) in [
                    (_FiltroRegistro.todos, 'Todos'),
                    (_FiltroRegistro.perdidas, 'Pérdidas'),
                    (_FiltroRegistro.sobrantes, 'Sobrantes'),
                    (_FiltroRegistro.esteMes, 'Este mes'),
                  ])
                    ChipFiltro(
                      label: label,
                      activo: filtro == f,
                      onTap: () => onFiltro(f),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (filtrados.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                'No hay ajustes con este filtro.',
                style: txtBody(13.5, color: AbakoColors.textMuted),
              ),
            )
          else ...[
            if (tabla) _encabezado(),
            for (final a in filtrados) tabla ? _filaTabla(a) : _filaCompacta(a),
          ],
          if (hayMas)
            Center(
              child: TextButton(
                onPressed: onVerMas,
                child: Text(
                  'Ver anteriores',
                  style: txtBody(
                    14,
                    weight: FontWeight.w600,
                    color: AbakoColors.statusOkText,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _celda(int i, Widget hijo) => _anchos[i] == 0
      ? Expanded(child: hijo)
      : SizedBox(width: _anchos[i], child: hijo);

  Widget _encabezado() {
    const titulos = [
      'FECHA',
      'PRODUCTO',
      'ANTES → AHORA',
      'CAMBIO',
      'MOTIVO',
      'QUIÉN',
      'A COSTO',
      '',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      child: Row(
        children: [
          for (var i = 0; i < titulos.length; i++)
            _celda(i, Text(titulos[i], style: txtEyebrow())),
        ],
      ),
    );
  }

  Color _color(AjusteRegistrado a) => a.cantidad < 0
      ? AbakoColors.statusAgotadoText
      : (a.cantidad > 0 ? AbakoColors.statusOkText : AbakoColors.textMuted);

  String _cambio(AjusteRegistrado a) => a.cantidad == 0
      ? '0'
      : '${a.cantidad > 0 ? '+' : '−'}${fmtCant(a.cantidad.abs())}';

  Widget _badgeCausa(AjusteRegistrado a) {
    final sinMotivo = a.causa == null;
    final (bg, fg) = sinMotivo || a.causa == 'reversion'
        ? (AbakoColors.surfaceMuted, AbakoColors.textMuted)
        : a.cantidad < 0
        ? (AbakoColors.statusAgotadoBg, AbakoColors.statusAgotadoText)
        : (AbakoColors.statusOkBg, AbakoColors.statusOkText);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        etiquetaCausa(a.causa),
        style: txtBody(12.5, weight: FontWeight.w700, color: fg),
      ),
    );
  }

  String? _detalle(AjusteRegistrado a) {
    if (a.causa == null) return 'desde Editar producto';
    if (a.conteoId != null && (a.nota == null || a.nota!.isEmpty)) {
      return 'conteo por categoría';
    }
    return a.nota;
  }

  Widget _botonRevertir(AjusteRegistrado a) => a.revertible
      ? OutlinedButton(
          onPressed: () => onRevertir(a),
          style: OutlinedButton.styleFrom(
            foregroundColor: AbakoColors.textLabel,
            side: const BorderSide(color: AbakoColors.inputBorder, width: 1.5),
            minimumSize: const Size(0, 34),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          child: Text(
            'Revertir',
            style: txtBody(12.5, weight: FontWeight.w600),
          ),
        )
      : const SizedBox.shrink();

  Widget _filaTabla(AjusteRegistrado a) {
    final detalle = _detalle(a);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFFF0EEE8))),
      ),
      child: Row(
        children: [
          _celda(
            0,
            Text(
              '${fmtDiaMes(a.fecha)} ${fmtHora(a.fecha)}',
              style: txtBody(13.5, color: AbakoColors.textLabel),
            ),
          ),
          _celda(
            1,
            Text(
              a.producto,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: txtBody(14, weight: FontWeight.w600),
            ),
          ),
          _celda(
            2,
            Text(
              '${fmtCant(a.antes)} → ${fmtCant(a.despues)}',
              style: txtBody(14),
            ),
          ),
          _celda(
            3,
            Text(
              _cambio(a),
              style: txtBody(14, weight: FontWeight.w700, color: _color(a)),
            ),
          ),
          _celda(
            4,
            Row(
              children: [
                _badgeCausa(a),
                if (detalle != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      detalle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: txtBody(
                        12.5,
                        color: AbakoColors.textMuted,
                      ).copyWith(fontStyle: FontStyle.italic),
                    ),
                  ),
                ],
              ],
            ),
          ),
          _celda(
            5,
            Text(
              a.creadoPor?.split('@').first ?? '—',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: txtBody(13.5, color: AbakoColors.textLabel),
            ),
          ),
          _celda(
            6,
            Text(
              a.valor == 0
                  ? '—'
                  : '${a.valor < 0 ? '−' : '+'}${fmtPesos(a.valor.abs())}',
              style: txtBody(13.5, color: _color(a)),
            ),
          ),
          _celda(
            7,
            Align(alignment: Alignment.centerRight, child: _botonRevertir(a)),
          ),
        ],
      ),
    );
  }

  Widget _filaCompacta(AjusteRegistrado a) {
    final detalle = _detalle(a);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFFF0EEE8))),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  a.producto,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: txtBody(14, weight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  '${fmtDiaMes(a.fecha)} ${fmtHora(a.fecha)} · '
                  '${fmtCant(a.antes)} → ${fmtCant(a.despues)}'
                  '${a.creadoPor == null ? '' : ' · ${a.creadoPor!.split('@').first}'}',
                  style: txtBody(12.5, color: AbakoColors.textMuted),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _badgeCausa(a),
                    if (detalle != null)
                      Text(
                        detalle,
                        style: txtBody(
                          12.5,
                          color: AbakoColors.textMuted,
                        ).copyWith(fontStyle: FontStyle.italic),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _cambio(a),
                style: txtBody(16, weight: FontWeight.w700, color: _color(a)),
              ),
              const SizedBox(height: 4),
              _botonRevertir(a),
            ],
          ),
        ],
      ),
    );
  }
}
