import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../theme/abako_colors.dart';
import '../../utils/formato.dart';
import '../../utils/money_input.dart';
import '../../utils/product_avatar.dart';
import '../historial/historial_comun.dart';
import 'compras_datos.dart';
import 'orden_animaciones.dart';

// Orden de compra en el celular (rediseño 2026-12-14): la lista de lo que
// hay que reponer ocupa la pantalla, cada fila se agrega y se corrige en el
// lugar ("+ 7" se vuelve [−] 7 [+]) y la orden vive en una barra fija abajo
// que abre una hoja para el repaso final.

/// Una fila de "Para reponer" (o de la búsqueda) con lo que ya está pedido.
class FilaReponer {
  FilaReponer({required this.producto, required this.semanas, this.linea});

  final ProductoCompra producto;
  final int semanas;
  final LineaOrden? linea;

  double get cantidad => linea?.cantidad ?? 0;
  bool get enOrden => linea != null;

  /// Lo que agrega el botón "+ n": lo sugerido, o 1 si no hay sugerencia.
  double get alAgregar {
    final s = producto.sugerido(semanas);
    return s > 0 ? s : 1;
  }

  double get diasRestantes => producto.porSemana <= 0
      ? 999
      : (producto.stock < 0 ? 0 : producto.stock) / (producto.porSemana / 7);

  double get _objetivo => math.max(
    math.max(producto.porSemana * semanas, producto.stock + cantidad),
    1,
  );

  /// Parte de la barra que cubre el stock actual (0..1).
  double get coberturaStock =>
      (math.max(producto.stock, 0) / _objetivo).clamp(0.0, 1.0);

  /// Parte de la barra que cubre lo que se está pidiendo (0..1).
  double get coberturaPedido =>
      (cantidad / _objetivo).clamp(0.0, 1.0 - coberturaStock);
}

class OrdenMovil extends StatelessWidget {
  const OrdenMovil({
    super.key,
    required this.proveedor,
    required this.onTocarProveedor,
    required this.semanas,
    required this.onSemanas,
    required this.buscarCtrl,
    required this.onBuscar,
    required this.onEscanear,
    required this.productos,
    required this.lineas,
    required this.onAgregar,
    required this.onCantidad,
    required this.onSumarSugeridos,
    required this.onVerOrden,
  });

  final String proveedor;
  final VoidCallback onTocarProveedor;
  final int semanas;
  final ValueChanged<int> onSemanas;
  final TextEditingController buscarCtrl;
  final VoidCallback onBuscar;
  final VoidCallback? onEscanear;
  final List<ProductoCompra> productos;
  final List<LineaOrden> lineas;
  final void Function(ProductoCompra p, double cantidad) onAgregar;
  final void Function(LineaOrden l, double cantidad) onCantidad;
  final VoidCallback onSumarSugeridos;
  final VoidCallback onVerOrden;

  @override
  Widget build(BuildContext context) {
    final porProducto = {for (final l in lineas) l.productoId: l};
    final texto = buscarCtrl.text.trim();
    final buscando = texto.isNotEmpty;
    final base = buscando
        ? ((productos.where((p) => p.coincide(texto)).toList()
                ..sort((a, b) => b.vendidas30.compareTo(a.vendidas30)))
              .take(30)
              .toList())
        : [
            for (final s in sugeridosPara(productos, proveedor, semanas))
              s.producto,
          ];
    final filas = [
      for (final p in base)
        FilaReponer(producto: p, semanas: semanas, linea: porProducto[p.id]),
    ];
    final pendientes = buscando ? 0 : filas.where((f) => !f.enOrden).length;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Row(
            children: [
              Flexible(
                child: _ChipProveedor(
                  proveedor: proveedor,
                  onTap: onTocarProveedor,
                ),
              ),
              const SizedBox(width: 10),
              Text('Cubrir', style: txtBody(13, color: AbakoColors.textMuted)),
              const SizedBox(width: 8),
              SelectorSemanas(valor: semanas, onChanged: onSemanas),
              const SizedBox(width: 6),
              Text('sem', style: txtBody(13, color: AbakoColors.textMuted)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: _Buscador(ctrl: buscarCtrl, onCambio: onBuscar),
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
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 2),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: txtBody(15, weight: FontWeight.w800),
                    children: [
                      TextSpan(text: buscando ? 'Resultados' : 'Para reponer'),
                      TextSpan(
                        text: ' · ${filas.length}',
                        style: TextStyle(color: AbakoColors.textFaint),
                      ),
                    ],
                  ),
                ),
              ),
              if (pendientes > 0)
                TextButton.icon(
                  onPressed: onSumarSugeridos,
                  style: TextButton.styleFrom(
                    foregroundColor: AbakoColors.statusOkText,
                    minimumSize: const Size(0, 44),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(
                    'Sumar los $pendientes',
                    style: txtBody(13.5, weight: FontWeight.w800),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: filas.isEmpty
              ? _ListaVacia(buscando: buscando, semanas: semanas)
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  itemCount: filas.length,
                  itemBuilder: (_, i) {
                    final f = filas[i];
                    return Aparecer(
                      key: ValueKey('fila-${f.producto.id}'),
                      delay: Duration(milliseconds: math.min(i, 10) * 35),
                      child: _FilaMovil(
                        fila: f,
                        onAgregar: () => onAgregar(f.producto, f.alAgregar),
                        onMas: () => onCantidad(f.linea!, f.cantidad + 1),
                        onMenos: () => onCantidad(f.linea!, f.cantidad - 1),
                      ),
                    );
                  },
                ),
        ),
        BarraVerOrden(lineas: lineas, onTap: onVerOrden),
      ],
    );
  }
}

class _FilaMovil extends StatelessWidget {
  const _FilaMovil({
    required this.fila,
    required this.onAgregar,
    required this.onMas,
    required this.onMenos,
  });

  final FilaReponer fila;
  final VoidCallback onAgregar;
  final VoidCallback onMas;
  final VoidCallback onMenos;

  @override
  Widget build(BuildContext context) {
    final p = fila.producto;
    final costo = fila.linea?.costo ?? p.costoSugerido;
    final precio = fila.enOrden ? fila.cantidad * costo : costo;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AbakoColors.cardBorder)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        p.nombre,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: txtBody(15, weight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 8),
                    EstadoChip(fila: fila),
                  ],
                ),
                const SizedBox(height: 6),
                BarraCobertura(
                  stock: fila.coberturaStock,
                  pedido: fila.coberturaPedido,
                ),
                const SizedBox(height: 6),
                Text(
                  'Tenés ${fmtCant(p.stock)} · vendés '
                  '${fmtPorSemana(p.porSemana)}/sem · ${fmtPesos(precio)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: txtBody(12.5, color: AbakoColors.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          BotonCantidad(
            fila: fila,
            onAgregar: onAgregar,
            onMas: onMas,
            onMenos: onMenos,
          ),
        ],
      ),
    );
  }
}

/// La barra fija de abajo: cuántos productos, unidades y total, en vivo.
class BarraVerOrden extends StatelessWidget {
  const BarraVerOrden({super.key, required this.lineas, required this.onTap});

  final List<LineaOrden> lineas;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final vacia = lineas.isEmpty;
    final total = lineas.fold(0.0, (t, l) => t + l.subtotal);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: AnimatedOpacity(
          opacity: vacia ? 0.6 : 1,
          duration: const Duration(milliseconds: 250),
          child: Material(
            color: AbakoColors.panelGreen,
            elevation: 8,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              onTap: vacia ? null : onTap,
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                height: 66,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 14, 0),
                  child: Row(
                    children: [
                      Latido(
                        valor: total,
                        child: _Insignia(cantidad: lineas.length),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Ver orden',
                              style: txtBody(
                                15,
                                weight: FontWeight.w800,
                                color: AbakoColors.creamText,
                              ),
                            ),
                            Text(
                              vacia
                                  ? 'Todavía no agregaste nada'
                                  : resumenOrden(lineas),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: txtBody(
                                12.5,
                                color: AbakoColors.onPanelMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      TotalAnimado(
                        total: total,
                        estilo: txtDisplay(19, color: AbakoColors.creamText),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.keyboard_arrow_up_rounded,
                        color: AbakoColors.creamText,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String resumenOrden(List<LineaOrden> lineas) {
  final n = lineas.length;
  final u = lineas.fold(0.0, (t, l) => t + l.cantidad);
  return '$n ${n == 1 ? 'producto' : 'productos'} · ${fmtCant(u)} u.';
}

class _Insignia extends StatelessWidget {
  const _Insignia({required this.cantidad});

  final int cantidad;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 40),
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AbakoColors.logoGreen,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        '$cantidad',
        style: txtBody(
          16,
          weight: FontWeight.w800,
          color: AbakoColors.panelGreen,
        ),
      ),
    );
  }
}

class _ChipProveedor extends StatelessWidget {
  const _ChipProveedor({required this.proveedor, required this.onTap});

  final String proveedor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final vacio = proveedor.trim().isEmpty;
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: AbakoColors.textDark,
        backgroundColor: AbakoColors.surface,
        side: BorderSide(color: AbakoColors.bordeFuerte, width: 1.5),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.only(left: 14, right: 10),
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              vacio ? 'Elegir proveedor' : proveedor.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: txtBody(
                14,
                weight: FontWeight.w700,
                color: vacio ? AbakoColors.textMuted : AbakoColors.textDark,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            Icons.expand_more_rounded,
            size: 18,
            color: AbakoColors.textMuted,
          ),
        ],
      ),
    );
  }
}

class _Buscador extends StatelessWidget {
  const _Buscador({required this.ctrl, required this.onCambio});

  final TextEditingController ctrl;
  final VoidCallback onCambio;

  @override
  Widget build(BuildContext context) {
    final borde = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: AbakoColors.inputBorder, width: 1.5),
    );
    return SizedBox(
      height: 48,
      child: TextField(
        controller: ctrl,
        onChanged: (_) => onCambio(),
        style: txtBody(15),
        decoration: InputDecoration(
          hintText: 'Buscar cualquier producto…',
          hintStyle: txtBody(15, color: AbakoColors.placeholder),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 20,
            color: AbakoColors.textMuted,
          ),
          suffixIcon: ctrl.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Borrar búsqueda',
                  onPressed: () {
                    ctrl.clear();
                    onCambio();
                  },
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: AbakoColors.textMuted,
                  ),
                ),
          filled: true,
          fillColor: AbakoColors.campo,
          contentPadding: EdgeInsets.zero,
          enabledBorder: borde,
          border: borde,
          focusedBorder: borde.copyWith(
            borderSide: BorderSide(color: AbakoColors.accentGreen, width: 2),
          ),
        ),
      ),
    );
  }
}

class _ListaVacia extends StatelessWidget {
  const _ListaVacia({required this.buscando, required this.semanas});

  final bool buscando;
  final int semanas;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              buscando ? 'Sin resultados' : 'Todo cubierto',
              style: txtDisplay(16),
            ),
            const SizedBox(height: 6),
            Text(
              buscando
                  ? 'Probá con otro nombre o escaneá el código.'
                  : 'Nada se acaba en las próximas $semanas ${semanas == 1 ? 'semana' : 'semanas'}.',
              textAlign: TextAlign.center,
              style: txtBody(14, color: AbakoColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// Selector 1–4 semanas con la pastilla que se desliza.
class SelectorSemanas extends StatelessWidget {
  const SelectorSemanas({
    super.key,
    required this.valor,
    required this.onChanged,
    this.ancho = 148,
    this.alto = 40,
  });

  final int valor;
  final ValueChanged<int> onChanged;
  final double ancho;
  final double alto;

  @override
  Widget build(BuildContext context) {
    final v = valor.clamp(1, 4);
    return Container(
      width: ancho,
      height: alto,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AbakoColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AbakoColors.cardBorder),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 340),
            curve: Curves.easeOutCubic,
            alignment: Alignment(-1 + (v - 1) * 2 / 3, 0),
            child: FractionallySizedBox(
              widthFactor: 0.25,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AbakoColors.accentGreen,
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (var n = 1; n <= 4; n++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: n == v,
                    label: 'Cubrir $n ${n == 1 ? 'semana' : 'semanas'}',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(n),
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 250),
                          style: txtBody(
                            14,
                            weight: FontWeight.w800,
                            color: n == v
                                ? Colors.white
                                : AbakoColors.textLabel,
                          ),
                          child: Text('$n'),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class EstadoChip extends StatelessWidget {
  const EstadoChip({super.key, required this.fila});

  final FilaReponer fila;

  @override
  Widget build(BuildContext context) {
    final dias = fila.diasRestantes.floor();
    final (fondo, texto, etiqueta) = fila.producto.stock <= 0
        ? (
            AbakoColors.statusAgotadoBg,
            AbakoColors.statusAgotadoText,
            'Sin stock',
          )
        : dias <= 7
        ? (
            AbakoColors.statusBajoBg,
            AbakoColors.statusBajoText,
            '~$dias ${dias == 1 ? 'día' : 'días'}',
          )
        : (
            AbakoColors.surfaceMuted,
            AbakoColors.textMuted,
            dias >= 999 ? 'Sin ventas' : '~$dias días',
          );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        etiqueta,
        style: txtBody(11.5, weight: FontWeight.w700, color: texto),
      ),
    );
  }
}

/// Barra gris = stock actual; barra verde = lo que se está pidiendo.
class BarraCobertura extends StatelessWidget {
  const BarraCobertura({
    super.key,
    required this.stock,
    required this.pedido,
    this.alto = 5,
  });

  final double stock;
  final double pedido;
  final double alto;

  @override
  Widget build(BuildContext context) {
    const dur = Duration(milliseconds: 550);
    const curva = Curves.easeOutCubic;
    return ClipRRect(
      borderRadius: BorderRadius.circular(alto),
      child: Container(
        height: alto,
        color: AbakoColors.surfaceMuted,
        child: LayoutBuilder(
          builder: (_, c) => Row(
            children: [
              AnimatedContainer(
                duration: dur,
                curve: curva,
                width: c.maxWidth * stock,
                color: AbakoColors.barraPrevia,
              ),
              AnimatedContainer(
                duration: dur,
                curve: curva,
                width: c.maxWidth * pedido,
                color: AbakoColors.accentGreen,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "+ 7" que se transforma en [−] 7 [+] con rebote.
class BotonCantidad extends StatelessWidget {
  const BotonCantidad({
    super.key,
    required this.fila,
    required this.onAgregar,
    required this.onMas,
    required this.onMenos,
    this.ancho = 104,
  });

  final FilaReponer fila;
  final VoidCallback onAgregar;
  final VoidCallback onMas;
  final VoidCallback onMenos;
  final double ancho;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: ancho,
      height: 44,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 320),
        switchInCurve: Curves.easeOutBack,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: ScaleTransition(
            scale: Tween(begin: 0.72, end: 1.0).animate(a),
            child: child,
          ),
        ),
        child: fila.enOrden
            ? OrdenStepper(
                key: const ValueKey('stepper'),
                cantidad: fila.cantidad,
                onMas: onMas,
                onMenos: onMenos,
                relleno: true,
                ancho: ancho,
              )
            : OutlinedButton(
                key: const ValueKey('agregar'),
                onPressed: onAgregar,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AbakoColors.statusOkText,
                  side: BorderSide(color: AbakoColors.accentGreen, width: 1.5),
                  minimumSize: Size(ancho, 44),
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  '+ ${fmtCant(fila.alAgregar)}',
                  semanticsLabel:
                      'Sumar ${fmtCant(fila.alAgregar)} de ${fila.producto.nombre}',
                  style: txtBody(16, weight: FontWeight.w800),
                ),
              ),
      ),
    );
  }
}

/// [−] n [+]. Relleno verde en la lista; con borde en la hoja de la orden.
class OrdenStepper extends StatelessWidget {
  const OrdenStepper({
    super.key,
    required this.cantidad,
    required this.onMas,
    required this.onMenos,
    required this.relleno,
    this.ancho = 104,
    this.alto = 44,
  });

  final double cantidad;
  final VoidCallback onMas;
  final VoidCallback onMenos;
  final bool relleno;
  final double ancho;
  final double alto;

  @override
  Widget build(BuildContext context) {
    final tinta = relleno ? Colors.white : AbakoColors.textDark;
    Widget boton(
      IconData icono,
      String etiqueta,
      VoidCallback onTap,
      Color c,
    ) => SizedBox(
      width: math.min(42, ancho / 3),
      height: alto,
      child: IconButton(
        onPressed: onTap,
        tooltip: etiqueta,
        padding: EdgeInsets.zero,
        icon: Icon(icono, size: 20, color: c),
      ),
    );
    return Container(
      width: ancho,
      height: alto,
      decoration: BoxDecoration(
        color: relleno ? AbakoColors.accentGreen : AbakoColors.campo,
        borderRadius: BorderRadius.circular(12),
        border: relleno
            ? null
            : Border.all(color: AbakoColors.bordeFuerte, width: 1.5),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          boton(Icons.remove_rounded, 'Uno menos', onMenos, tinta),
          Flexible(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              transitionBuilder: (c, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0, 0.4),
                    end: Offset.zero,
                  ).animate(a),
                  child: c,
                ),
              ),
              child: Text(
                fmtCant(cantidad),
                key: ValueKey(cantidad),
                maxLines: 1,
                style: txtBody(16, weight: FontWeight.w800, color: tinta),
              ),
            ),
          ),
          boton(
            Icons.add_rounded,
            'Uno más',
            onMas,
            relleno ? Colors.white : AbakoColors.statusOkText,
          ),
        ],
      ),
    );
  }
}

/// La orden en la hoja que sube desde abajo: repaso final antes de mandar.
class HojaOrden extends StatelessWidget {
  const HojaOrden({
    super.key,
    required this.lineas,
    required this.onCantidad,
    required this.onCosto,
    required this.onQuitar,
    required this.onCopiar,
    required this.textoPrincipal,
    required this.onPrincipal,
    required this.onCerrar,
  });

  final ValueListenable<List<LineaOrden>> lineas;
  final void Function(LineaOrden l, double cantidad) onCantidad;
  final void Function(LineaOrden l, double costo) onCosto;
  final ValueChanged<LineaOrden> onQuitar;
  final VoidCallback onCopiar;
  final String textoPrincipal;
  final VoidCallback onPrincipal;
  final VoidCallback onCerrar;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: lineas,
      builder: (context, lista, _) {
        final total = lista.fold(0.0, (t, l) => t + l.subtotal);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'La orden · ${lista.length}',
                      style: txtDisplay(19, weight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    onPressed: onCerrar,
                    style: TextButton.styleFrom(
                      foregroundColor: AbakoColors.statusOkText,
                      minimumSize: const Size(0, 44),
                    ),
                    child: Text(
                      'Seguir agregando',
                      style: txtBody(15, weight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: lista.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'La orden está vacía. Tocá + en lo que falta.',
                          textAlign: TextAlign.center,
                          style: txtBody(14, color: AbakoColors.textMuted),
                        ),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      children: [
                        for (final l in lista)
                          LineaOrdenTile(
                            key: ValueKey('linea-${l.id}'),
                            linea: l,
                            onCantidad: (n) => onCantidad(l, n),
                            onCosto: (c) => onCosto(l, c),
                            onQuitar: () => onQuitar(l),
                          ),
                      ],
                    ),
            ),
            Container(
              padding: EdgeInsets.fromLTRB(
                20,
                14,
                20,
                16 + MediaQuery.of(context).padding.bottom,
              ),
              decoration: BoxDecoration(
                color: AbakoColors.surface,
                border: Border(top: BorderSide(color: AbakoColors.cardBorder)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(
                        child: Text(
                          resumenOrden(lista),
                          style: txtBody(13.5, color: AbakoColors.textMuted),
                        ),
                      ),
                      TotalAnimado(total: total, estilo: txtDisplay(24)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: lista.isEmpty ? null : onCopiar,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AbakoColors.statusOkText,
                          side: BorderSide(
                            color: AbakoColors.accentGreen,
                            width: 1.5,
                          ),
                          minimumSize: const Size(0, 52),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.copy_rounded, size: 17),
                        label: Text(
                          'WhatsApp',
                          style: txtBody(14.5, weight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          onPressed: lista.isEmpty ? null : onPrincipal,
                          style: FilledButton.styleFrom(
                            backgroundColor: AbakoColors.accentGreen,
                            minimumSize: const Size(0, 52),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: Text(
                            textoPrincipal,
                            style: txtBody(
                              15.5,
                              weight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Una línea de la orden: costo que se cambia en el lugar, cantidad y quitar
/// con barrido.
class LineaOrdenTile extends StatefulWidget {
  const LineaOrdenTile({
    super.key,
    required this.linea,
    required this.onCantidad,
    required this.onCosto,
    required this.onQuitar,
  });

  final LineaOrden linea;
  final ValueChanged<double> onCantidad;
  final ValueChanged<double> onCosto;
  final VoidCallback onQuitar;

  @override
  State<LineaOrdenTile> createState() => _LineaOrdenTileState();
}

class _LineaOrdenTileState extends State<LineaOrdenTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _salida = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );
  final _costo = TextEditingController();
  bool _editando = false;

  @override
  void dispose() {
    _salida.dispose();
    _costo.dispose();
    super.dispose();
  }

  Future<void> _quitar() async {
    await _salida.forward();
    if (mounted) widget.onQuitar();
  }

  void _guardarCosto() {
    final v = parseMoney(_costo.text);
    if (v >= 0 && v != widget.linea.costo) widget.onCosto(v);
    setState(() => _editando = false);
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.linea;
    final anim = CurvedAnimation(parent: _salida, curve: Curves.easeInCubic);
    final queda = ReverseAnimation(anim);

    return SizeTransition(
      sizeFactor: queda,
      alignment: Alignment.topCenter,
      child: FadeTransition(
        opacity: queda,
        child: SlideTransition(
          position: Tween(
            begin: Offset.zero,
            end: const Offset(0.2, 0),
          ).animate(anim),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: AbakoColors.cardBorder)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    ProductAvatar(nombre: l.nombre, size: 38),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.nombre,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: txtBody(15, weight: FontWeight.w700),
                          ),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            transitionBuilder: (c, a) => FadeTransition(
                              opacity: a,
                              child: ScaleTransition(
                                scale: a,
                                alignment: Alignment.centerLeft,
                                child: c,
                              ),
                            ),
                            child: _editando ? _editorCosto() : _textoCosto(l),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: _quitar,
                      tooltip: 'Quitar ${l.nombre}',
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: AbakoColors.textFaint,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.only(left: 50),
                  child: Row(
                    children: [
                      OrdenStepper(
                        cantidad: l.cantidad,
                        onMas: () => widget.onCantidad(l.cantidad + 1),
                        onMenos: () => l.cantidad - 1 <= 0
                            ? _quitar()
                            : widget.onCantidad(l.cantidad - 1),
                        relleno: false,
                        ancho: 124,
                        alto: 42,
                      ),
                      const Spacer(),
                      TotalAnimado(
                        total: l.subtotal,
                        estilo: txtBody(16, weight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _textoCosto(LineaOrden l) {
    final dif = l.costo - l.costoActual;
    final nota = l.costoActual <= 0 || dif.abs() < 0.5
        ? null
        : ' · ${dif < 0 ? 'bajó' : 'subió'} ${fmtPesos(dif.abs())}';
    return TextButton(
      key: const ValueKey('ver'),
      onPressed: () {
        _costo.text = fmtMoneyInput(l.costo);
        setState(() => _editando = true);
      },
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        alignment: Alignment.centerLeft,
      ),
      child: Text.rich(
        TextSpan(
          style: txtBody(13, color: AbakoColors.textMuted),
          children: [
            TextSpan(text: '${fmtPesos(l.costo)} c/u'),
            if (nota != null)
              TextSpan(
                text: nota,
                style: TextStyle(
                  color: dif < 0
                      ? AbakoColors.statusOkText
                      : AbakoColors.statusBajoText,
                ),
              ),
            TextSpan(
              text: ' · cambiar',
              style: TextStyle(
                color: AbakoColors.statusOkText,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _editorCosto() {
    return Padding(
      key: const ValueKey('editar'),
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Text('\$ ', style: txtBody(13, color: AbakoColors.textMuted)),
          SizedBox(
            width: 104,
            height: 36,
            child: TextField(
              controller: _costo,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: const [MoneyInputFormatter()],
              style: txtBody(14, weight: FontWeight.w700),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 8,
                ),
                filled: true,
                fillColor: AbakoColors.campo,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: AbakoColors.accentGreen,
                    width: 1.5,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: AbakoColors.accentGreen,
                    width: 2,
                  ),
                ),
              ),
              onSubmitted: (_) => _guardarCosto(),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            height: 36,
            child: FilledButton(
              onPressed: _guardarCosto,
              style: FilledButton.styleFrom(
                backgroundColor: AbakoColors.accentGreen,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Text(
                'OK',
                style: txtBody(
                  13,
                  weight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 4,7 · 3 · 0,5 (un decimal, con coma).
String fmtPorSemana(double n) {
  final r = (n * 10).round() / 10;
  return r == r.roundToDouble()
      ? r.round().toString()
      : r.toStringAsFixed(1).replaceAll('.', ',');
}
