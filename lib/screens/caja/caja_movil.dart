import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'caja_tema.dart';
import '../compras/orden_animaciones.dart';
import 'caja_controller.dart';
import 'cierre_caja.dart';

const _coral = Color(0xFFFF8C7A);

void _avisar(BuildContext context, String texto, Color punto) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: CajaColores.texto,
        shape: const StadiumBorder(),
        duration: const Duration(milliseconds: 2200),
        content: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(color: punto, shape: BoxShape.circle),
              child: Icon(
                Icons.check_rounded,
                size: 16,
                color: CajaColores.sobreAcento,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                texto,
                style: CajaTexto.cuerpo(
                  14,
                  peso: FontWeight.w800,
                  color: CajaColores.fondo,
                ),
              ),
            ),
          ],
        ),
      ),
    );
}

// ===========================================================================
// CELULAR
// ===========================================================================

/// Caja abierta en el celular: cuentas arriba, acciones y la lista de
/// movimientos. El cierre se abre en pantalla completa (cierre_caja.dart).
class CajaMovil extends StatelessWidget {
  const CajaMovil({super.key, required this.ctrl, this.aviso});

  final CajaController ctrl;

  /// Aviso opcional arriba (ej. más de una caja abierta).
  final Widget? aviso;

  Future<void> _movimiento(BuildContext context, bool ingreso) async {
    final mov = await showModalBottomSheet<(bool, double)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CajaColores.superficie,
      barrierColor: CajaColores.scrim,
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        side: BorderSide(color: CajaColores.bordeFuerte),
      ),
      builder: (hoja) => FractionallySizedBox(
        heightFactor: 0.88,
        child: FormularioMovimiento(
          ctrl: ctrl,
          ingresoInicial: ingreso,
          conTeclado: true,
          onCancelar: () => Navigator.pop(hoja),
          onRegistrado: (ingreso, monto) =>
              Navigator.pop(hoja, (ingreso, monto)),
        ),
      ),
    );
    if (mov != null && context.mounted) {
      final (ing, monto) = mov;
      _avisar(
        context,
        '${ing ? 'Ingreso' : 'Egreso'} de ${formatoPesos(monto)} registrado',
        ing ? CajaColores.acento : _coral,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Se redibuja con cada cambio del controller (filtro, movimiento nuevo):
    // sin esto los filtros Efectivo/Digital no hacían nada.
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) => _contenido(context),
    );
  }

  Widget _contenido(BuildContext context) {
    final movs = ctrl.movimientos;
    return Column(
      children: [
        _Encabezado(ctrl: ctrl, compacto: true),
        if (aviso != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: aviso,
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          // Las dos tarjetas a la misma altura aunque un subtítulo ocupe
          // dos renglones y el otro uno.
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: TarjetaCuenta(
                    titulo: 'Efectivo',
                    subtitulo: 'debería haber en el cajón',
                    monto: ctrl.efectivoEsperado,
                    color: CajaColores.acento,
                    icono: Icons.payments_outlined,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TarjetaCuenta(
                    titulo: 'Digital',
                    subtitulo: 'transferencias y tarjetas',
                    monto: ctrl.digital,
                    color: CajaColores.violeta,
                    icono: Icons.credit_card_rounded,
                    delay: const Duration(milliseconds: 80),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: TarjetaCobrado(ctrl: ctrl),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: _BotonAccion(
                  texto: 'Ingreso',
                  icono: Icons.arrow_downward_rounded,
                  colorIcono: CajaColores.acento,
                  onTap: ctrl.cerrada ? null : () => _movimiento(context, true),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _BotonAccion(
                  texto: 'Egreso',
                  icono: Icons.arrow_upward_rounded,
                  colorIcono: _coral,
                  onTap: ctrl.cerrada
                      ? null
                      : () => _movimiento(context, false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _BotonAccion(
                  texto: 'Cerrar caja',
                  icono: Icons.lock_outline_rounded,
                  relleno: true,
                  onTap: ctrl.cerrada
                      ? null
                      : () => abrirCierreCaja(context, ctrl, escritorio: false),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Movimientos',
                  style: CajaTexto.cuerpo(15, peso: FontWeight.w800),
                ),
              ),
              _FiltroMovimientos(ctrl: ctrl, ancho: 222, alto: 36),
            ],
          ),
        ),
        Expanded(
          child: movs.isEmpty
              ? Center(
                  child: Text(
                    'No hay movimientos con este filtro.',
                    style: CajaTexto.cuerpo(
                      14,
                      peso: FontWeight.w500,
                      color: CajaColores.textoSuave,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  itemCount: movs.length,
                  itemBuilder: (_, i) => Aparecer(
                    key: ValueKey('mov-${ctrl.filtro.name}-${movs[i].id}'),
                    delay: Duration(milliseconds: math.min(i, 10) * 40),
                    desde: movs[i].id == ctrl.ultimoId
                        ? const Offset(0, -0.4)
                        : const Offset(0, 0.25),
                    child: _Destello(
                      activo: movs[i].id == ctrl.ultimoId,
                      child: FilaMovimiento(mov: movs[i]),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _BotonAccion extends StatelessWidget {
  const _BotonAccion({
    required this.texto,
    required this.icono,
    required this.onTap,
    this.colorIcono,
    this.relleno = false,
  });

  final String texto;
  final IconData icono;
  final VoidCallback? onTap;
  final Color? colorIcono;
  final bool relleno;

  @override
  Widget build(BuildContext context) {
    final estilo = TextButton.styleFrom(
      backgroundColor: relleno ? CajaColores.acento : CajaColores.superficie,
      foregroundColor: relleno ? CajaColores.sobreAcento : CajaColores.texto,
      disabledBackgroundColor: relleno
          ? CajaColores.acento.withAlpha(102)
          : CajaColores.superficie,
      minimumSize: const Size(0, 52),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: relleno
            ? BorderSide.none
            : BorderSide(color: CajaColores.bordeFuerte, width: 1.5),
      ),
      textStyle: CajaTexto.cuerpo(14, peso: FontWeight.w800),
    );
    return TextButton.icon(
      onPressed: onTap,
      style: estilo,
      icon: Icon(icono, size: 17, color: relleno ? null : colorIcono),
      label: FittedBox(fit: BoxFit.scaleDown, child: Text(texto)),
    );
  }
}

// ===========================================================================
// PIEZAS
// ===========================================================================

class _Encabezado extends StatelessWidget {
  const _Encabezado({required this.ctrl, required this.compacto});

  final CajaController ctrl;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    final a = ctrl.apertura;
    final hora =
        '${a.hour.toString().padLeft(2, '0')}:${a.minute.toString().padLeft(2, '0')}';
    final cerrada = ctrl.cerrada;
    return Padding(
      padding: compacto
          ? const EdgeInsets.fromLTRB(6, 10, 16, 6)
          : EdgeInsets.zero,
      child: Row(
        children: [
          // En la app Caja es una pestaña: la flecha solo si hay adónde volver.
          if (Navigator.canPop(context)) ...[
            IconButton(
              onPressed: () => Navigator.maybePop(context),
              tooltip: 'Volver',
              icon: Icon(Icons.arrow_back_rounded, color: CajaColores.texto),
            ),
            SizedBox(width: compacto ? 6 : 12),
          ] else
            const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Caja', style: CajaTexto.display(compacto ? 20 : 24)),
                const SizedBox(height: 2),
                Text(
                  'Abierta ${ctrl.turno} $hora${ctrl.abiertaPor.isEmpty ? '' : ' · ${ctrl.abiertaPor}'}',
                  style: CajaTexto.cuerpo(
                    compacto ? 12.5 : 13,
                    peso: FontWeight.w500,
                    color: CajaColores.textoSuave,
                  ),
                ),
              ],
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: cerrada
                  ? CajaColores.superficie2
                  : CajaColores.acento.withAlpha(31),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: cerrada
                        ? CajaColores.textoMedio
                        : CajaColores.acento,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  cerrada ? 'Cerrada' : 'Abierta',
                  style: CajaTexto.cuerpo(
                    12.5,
                    peso: FontWeight.w800,
                    color: cerrada
                        ? CajaColores.textoMedio
                        : CajaColores.acento,
                  ),
                ),
              ],
            ),
          ),
          if (!compacto) const SizedBox(width: 20),
        ],
      ),
    );
  }
}

class TarjetaCuenta extends StatelessWidget {
  const TarjetaCuenta({
    super.key,
    required this.titulo,
    required this.subtitulo,
    required this.monto,
    required this.color,
    required this.icono,
    this.delay = Duration.zero,
    this.grande = false,
  });

  final String titulo;
  final String subtitulo;
  final double monto;
  final Color color;
  final IconData icono;
  final Duration delay;
  final bool grande;

  @override
  Widget build(BuildContext context) {
    return Aparecer(
      delay: delay,
      desde: const Offset(0, 0.15),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: CajaColores.superficie,
          borderRadius: BorderRadius.circular(grande ? 20 : 18),
          border: Border.all(color: CajaColores.borde),
        ),
        child: Stack(
          children: [
            Positioned(
              right: grande ? -24 : -18,
              top: grande ? -24 : -18,
              child: Container(
                width: grande ? 96 : 70,
                height: grande ? 96 : 70,
                decoration: BoxDecoration(
                  color: color.withAlpha(30),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.all(grande ? 18 : 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(icono, size: grande ? 18 : 16, color: color),
                      const SizedBox(width: 7),
                      Text(
                        titulo,
                        style: CajaTexto.cuerpo(
                          grande ? 14 : 13,
                          peso: FontWeight.w700,
                          color: CajaColores.textoMedio,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Latido(
                    valor: monto,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: TotalAnimado(
                        total: monto,
                        estilo: CajaTexto.display(grande ? 30 : 22),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    subtitulo,
                    style: CajaTexto.cuerpo(
                      grande ? 13 : 12,
                      peso: FontWeight.w500,
                      color: CajaColores.textoSuave,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lo cobrado por medio de pago, con la barra apilada que crece al aparecer.
class TarjetaCobrado extends StatelessWidget {
  const TarjetaCobrado({
    super.key,
    required this.ctrl,
    this.delay = const Duration(milliseconds: 160),
  });

  final CajaController ctrl;
  final Duration delay;

  @override
  Widget build(BuildContext context) {
    final ventas = ctrl.ventas;
    final total = math.max(ctrl.totalVentas, 1);
    return Aparecer(
      delay: delay,
      desde: const Offset(0, 0.15),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: CajaColores.superficie,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: CajaColores.borde),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Cobrado hoy por medio',
                    style: CajaTexto.cuerpo(
                      13,
                      peso: FontWeight.w700,
                      color: CajaColores.textoMedio,
                    ),
                  ),
                ),
                Text(
                  formatoPesos(ctrl.totalVentas),
                  style: CajaTexto.cuerpo(13, peso: FontWeight.w800),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 800),
              curve: Curves.easeOutCubic,
              builder: (_, f, _) => SizedBox(
                height: 10,
                child: LayoutBuilder(
                  builder: (_, c) {
                    final disponible = c.maxWidth - 3 * 3;
                    return Row(
                      children: [
                        for (final m in MedioPago.values) ...[
                          Container(
                            width: disponible * (ventas[m] ?? 0) / total * f,
                            decoration: BoxDecoration(
                              color: m.color,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          if (m != MedioPago.values.last)
                            const SizedBox(width: 3),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              runSpacing: 6,
              children: [
                for (final m in MedioPago.values)
                  FractionallySizedBox(
                    widthFactor: 0.5,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: m.color,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              m.etiqueta,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: CajaTexto.cuerpo(
                                12.5,
                                peso: FontWeight.w500,
                                color: CajaColores.textoSuave,
                              ),
                            ),
                          ),
                          Text(
                            formatoPesos(ventas[m] ?? 0),
                            style: CajaTexto.cuerpo(
                              12.5,
                              peso: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FiltroMovimientos extends StatelessWidget {
  const _FiltroMovimientos({
    required this.ctrl,
    required this.ancho,
    required this.alto,
  });

  final CajaController ctrl;
  final double ancho;
  final double alto;

  @override
  Widget build(BuildContext context) {
    return SegmentadoDeslizante<FiltroMovimientos>(
      opciones: [
        (FiltroMovimientos.todos, 'Todos'),
        (FiltroMovimientos.efectivo, 'Efectivo'),
        (FiltroMovimientos.digital, 'Digital'),
      ],
      valor: ctrl.filtro,
      onChanged: ctrl.setFiltro,
      ancho: ancho,
      alto: alto,
      colorPastilla: CajaColores.texto,
      colorTextoActivo: CajaColores.fondo,
    );
  }
}

/// Selector con una pastilla que se desliza a la opción elegida.
class SegmentadoDeslizante<T> extends StatelessWidget {
  SegmentadoDeslizante({
    super.key,
    required this.opciones,
    required this.valor,
    required this.onChanged,
    required this.ancho,
    this.alto = 44,
    Color? colorPastilla,
    Color? colorTextoActivo,
    Color? fondo,
  }) : colorPastilla = colorPastilla ?? CajaColores.acento,
       colorTextoActivo = colorTextoActivo ?? CajaColores.sobreAcento,
       fondo = fondo ?? CajaColores.superficie;

  final List<(T, String)> opciones;
  final T valor;
  final ValueChanged<T> onChanged;
  final double ancho;
  final double alto;
  final Color colorPastilla;
  final Color colorTextoActivo;
  final Color fondo;

  @override
  Widget build(BuildContext context) {
    final n = opciones.length;
    final i = math.max(0, opciones.indexWhere((o) => o.$1 == valor));
    final x = n == 1 ? 0.0 : -1 + i * 2 / (n - 1);
    return Container(
      width: ancho,
      height: alto,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(alto * 0.3),
        border: Border.all(color: CajaColores.borde),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 340),
            curve: Curves.easeOutCubic,
            alignment: Alignment(x, 0),
            child: FractionallySizedBox(
              widthFactor: 1 / n,
              heightFactor: 1,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                decoration: BoxDecoration(
                  color: colorPastilla,
                  borderRadius: BorderRadius.circular(alto * 0.22),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final o in opciones)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: o.$1 == valor,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(o.$1),
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 250),
                          style: CajaTexto.cuerpo(
                            alto > 40 ? 14 : 12.5,
                            peso: FontWeight.w800,
                            color: o.$1 == valor
                                ? colorTextoActivo
                                : CajaColores.textoMedio,
                          ),
                          child: Text(o.$2),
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

class FilaMovimiento extends StatelessWidget {
  const FilaMovimiento({super.key, required this.mov, this.tabla = false});

  final MovCaja mov;
  final bool tabla;

  @override
  Widget build(BuildContext context) {
    final sale = mov.monto < 0;
    final esVenta = mov.tipo == TipoMovimiento.venta;
    final icono = switch (mov.tipo) {
      TipoMovimiento.venta => Icons.shopping_cart_outlined,
      TipoMovimiento.ingreso => Icons.arrow_downward_rounded,
      TipoMovimiento.egreso => Icons.arrow_upward_rounded,
      TipoMovimiento.apertura => Icons.lock_open_rounded,
    };
    final fondoIcono = sale
        ? const Color(0x24FF7A66)
        : (esVenta
              ? CajaColores.superficie2
              : CajaColores.acento.withAlpha(31));
    final colorIcono = sale
        ? _coral
        : (esVenta ? CajaColores.textoMedio : CajaColores.acento);
    final colorMonto = sale
        ? _coral
        : (esVenta ? CajaColores.texto : CajaColores.acento);
    final montoTxt =
        '${mov.monto > 0 ? '+ ' : '− '}${formatoPesos(mov.monto.abs())}';

    final iconoW = Container(
      width: tabla ? 34 : 38,
      height: tabla ? 34 : 38,
      decoration: BoxDecoration(
        color: fondoIcono,
        borderRadius: BorderRadius.circular(tabla ? 10 : 12),
      ),
      child: Icon(icono, size: 18, color: colorIcono),
    );
    final medio = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: tabla ? 8 : 6,
          height: tabla ? 8 : 6,
          decoration: BoxDecoration(
            color: mov.medio.color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          mov.medio.etiqueta,
          style: CajaTexto.cuerpo(
            tabla ? 13.5 : 12.5,
            peso: FontWeight.w500,
            color: tabla ? CajaColores.textoMedio : CajaColores.textoSuave,
          ),
        ),
      ],
    );

    if (tabla) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: CajaColores.divisor)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 80,
              child: Text(
                mov.horaTexto,
                style: CajaTexto.cuerpo(
                  14,
                  peso: FontWeight.w500,
                  color: CajaColores.textoSuave,
                ),
              ),
            ),
            Expanded(
              child: Row(
                children: [
                  iconoW,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      mov.titulo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CajaTexto.cuerpo(14.5, peso: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: 150, child: medio),
            SizedBox(
              width: 140,
              child: Text(
                montoTxt,
                textAlign: TextAlign.right,
                style: CajaTexto.cuerpo(
                  15,
                  peso: FontWeight.w800,
                  color: colorMonto,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: CajaColores.divisor)),
      ),
      child: Row(
        children: [
          iconoW,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  mov.titulo,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CajaTexto.cuerpo(14.5, peso: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      mov.horaTexto,
                      style: CajaTexto.cuerpo(
                        12.5,
                        peso: FontWeight.w500,
                        color: CajaColores.textoSuave,
                      ),
                    ),
                    const SizedBox(width: 6),
                    medio,
                  ],
                ),
              ],
            ),
          ),
          Text(
            montoTxt,
            style: CajaTexto.cuerpo(
              15,
              peso: FontWeight.w800,
              color: colorMonto,
            ),
          ),
        ],
      ),
    );
  }
}

/// Fondo menta que se apaga, para el movimiento recién cargado.
class _Destello extends StatelessWidget {
  const _Destello({required this.activo, required this.child});

  final bool activo;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!activo) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1, end: 0),
      duration: const Duration(milliseconds: 1600),
      curve: const Interval(0.25, 1, curve: Curves.easeOut),
      builder: (_, v, c) => DecoratedBox(
        decoration: BoxDecoration(
          color: CajaColores.acento.withAlpha((0.2 * 255 * v).round()),
          borderRadius: BorderRadius.circular(12),
        ),
        child: c,
      ),
      child: child,
    );
  }
}

// ===========================================================================
// INGRESO / EGRESO
// ===========================================================================

class FormularioMovimiento extends StatefulWidget {
  const FormularioMovimiento({
    super.key,
    required this.ctrl,
    required this.ingresoInicial,
    required this.conTeclado,
    required this.onRegistrado,
    this.onCancelar,
  });

  final CajaController ctrl;
  final bool ingresoInicial;

  /// true: teclado numérico grande (celular). false: campo de texto (escritorio).
  final bool conTeclado;
  final void Function(bool ingreso, double monto) onRegistrado;
  final VoidCallback? onCancelar;

  @override
  State<FormularioMovimiento> createState() => _FormularioMovimientoState();
}

class _FormularioMovimientoState extends State<FormularioMovimiento> {
  static const _motivosIngreso = [
    'Cambio para el cajón',
    'Aporte del dueño',
    'Cobro de deuda',
    'Otro ingreso',
  ];
  static const _motivosEgreso = [
    'Gastos varios',
    'Pago a proveedor',
    'Retiro del dueño',
    'Sueldos',
    'Otro egreso',
  ];

  late bool _ingreso = widget.ingresoInicial;
  String _monto = '';
  late String _motivo = _ingreso ? _motivosIngreso.first : _motivosEgreso.first;
  final _campo = TextEditingController();

  int get _montoN => int.tryParse(_monto) ?? 0;
  Color get _tono => _ingreso ? CajaColores.acento : _coral;

  @override
  void dispose() {
    _campo.dispose();
    super.dispose();
  }

  void _tipo(bool ingreso) => setState(() {
    _ingreso = ingreso;
    _motivo = ingreso ? _motivosIngreso.first : _motivosEgreso.first;
  });

  void _tecla(String t) {
    HapticFeedback.selectionClick();
    setState(() {
      if (t == 'del') {
        if (_monto.isNotEmpty) _monto = _monto.substring(0, _monto.length - 1);
      } else {
        final nuevo = (_monto + t).replaceFirst(RegExp(r'^0+'), '');
        if (nuevo.length <= 8) _monto = nuevo;
      }
    });
  }

  bool _guardando = false;

  Future<void> _registrar() async {
    if (_montoN == 0 || _guardando) return;
    setState(() => _guardando = true);
    final ingreso = _ingreso;
    final monto = _montoN.toDouble();
    final motivo = _motivo;
    try {
      await widget.ctrl.registrarMovimiento(
        ingreso: ingreso,
        monto: monto,
        motivo: motivo,
      );
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
    if (!mounted) return;
    setState(() {
      _monto = '';
      _campo.clear();
    });
    widget.onRegistrado(ingreso, monto);
  }

  @override
  Widget build(BuildContext context) {
    final cerrada = widget.ctrl.cerrada;
    final motivos = _ingreso ? _motivosIngreso : _motivosEgreso;
    final etiquetaBoton = _montoN == 0
        ? (_ingreso ? 'Registrar ingreso' : 'Registrar egreso')
        : '${_ingreso ? 'Registrar ingreso de ' : 'Registrar egreso de '}${formatoPesos(_montoN)}';

    final selectorTipo = Row(
      children: [
        SegmentadoDeslizante<bool>(
          opciones: const [(true, 'Ingreso'), (false, 'Egreso')],
          valor: _ingreso,
          onChanged: _tipo,
          ancho: widget.conTeclado ? 230 : 344,
          alto: widget.conTeclado ? 44 : 48,
          colorPastilla: _tono,
          fondo: CajaColores.fondo,
        ),
        const Spacer(),
        if (widget.onCancelar != null)
          TextButton(
            onPressed: widget.onCancelar,
            style: TextButton.styleFrom(
              foregroundColor: CajaColores.textoSuave,
              minimumSize: const Size(0, 44),
            ),
            child: Text(
              'Cancelar',
              style: CajaTexto.cuerpo(
                14.5,
                peso: FontWeight.w700,
                color: CajaColores.textoSuave,
              ),
            ),
          ),
      ],
    );

    // Los ingresos y egresos son siempre en efectivo: plata que entra o
    // sale del cajón sin ser una venta.
    final medios = Row(
      children: [
        Icon(Icons.payments_outlined, size: 18, color: _tono),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            _ingreso
                ? 'En efectivo · entra al cajón'
                : 'En efectivo · sale del cajón',
            style: CajaTexto.cuerpo(
              13.5,
              peso: FontWeight.w600,
              color: CajaColores.textoSuave,
            ),
          ),
        ),
      ],
    );

    final chipsMotivo = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final m in motivos)
          _Chip(
            texto: m,
            activo: _motivo == m,
            borde: CajaColores.texto,
            fondoActivo: CajaColores.texto,
            colorActivo: CajaColores.fondo,
            alto: 38,
            radio: 999,
            onTap: () => setState(() => _motivo = m),
          ),
      ],
    );

    final boton = AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      height: 56,
      decoration: BoxDecoration(
        color: _tono,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: _montoN == 0 || cerrada ? null : _registrar,
          borderRadius: BorderRadius.circular(14),
          child: Center(
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: _montoN == 0 ? 0.5 : 1,
              child: Text(
                etiquetaBoton,
                style: CajaTexto.cuerpo(
                  16,
                  peso: FontWeight.w800,
                  color: CajaColores.sobreAcento,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.conTeclado) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            selectorTipo,
            const SizedBox(height: 14),
            Text(
              _ingreso ? 'Entra a la caja' : 'Sale de la caja',
              textAlign: TextAlign.center,
              style: CajaTexto.cuerpo(
                13,
                peso: FontWeight.w600,
                color: CajaColores.textoSuave,
              ),
            ),
            Latido(
              valor: _monto,
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                textAlign: TextAlign.center,
                style: CajaTexto.display(
                  40,
                  color: _montoN == 0
                      ? CajaColores.textoTenue
                      : CajaColores.texto,
                ),
                child: Text(formatoPesos(_montoN)),
              ),
            ),
            const SizedBox(height: 12),
            medios,
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final m in motivos)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _Chip(
                        texto: m,
                        activo: _motivo == m,
                        borde: CajaColores.texto,
                        fondoActivo: CajaColores.texto,
                        colorActivo: CajaColores.fondo,
                        alto: 38,
                        radio: 999,
                        onTap: () => setState(() => _motivo = m),
                      ),
                    ),
                ],
              ),
            ),
            const Spacer(),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.1,
              children: [
                for (final t in [
                  '1',
                  '2',
                  '3',
                  '4',
                  '5',
                  '6',
                  '7',
                  '8',
                  '9',
                  '000',
                  '0',
                  'del',
                ])
                  _Tecla(texto: t, onTap: () => _tecla(t)),
              ],
            ),
            const SizedBox(height: 12),
            boton,
          ],
        ),
      );
    }

    final bordeCampo = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: _tono, width: 1.5),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Ingreso o egreso', style: CajaTexto.display(18)),
          const SizedBox(height: 18),
          selectorTipo,
          const SizedBox(height: 18),
          Text(
            _ingreso ? 'Monto que entra' : 'Monto que sale',
            style: CajaTexto.cuerpo(
              13.5,
              peso: FontWeight.w700,
              color: CajaColores.textoMedio,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _campo,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(8),
            ],
            onChanged: (v) => setState(() => _monto = v),
            onSubmitted: (_) => _registrar(),
            style: CajaTexto.display(28),
            decoration: InputDecoration(
              prefixText: '\$  ',
              prefixStyle: CajaTexto.display(24, color: CajaColores.textoTenue),
              hintText: '0',
              hintStyle: CajaTexto.display(28, color: CajaColores.textoTenue),
              filled: true,
              fillColor: CajaColores.fondo,
              enabledBorder: bordeCampo,
              focusedBorder: bordeCampo,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 16,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Medio',
            style: CajaTexto.cuerpo(
              13.5,
              peso: FontWeight.w700,
              color: CajaColores.textoMedio,
            ),
          ),
          const SizedBox(height: 8),
          medios,
          const SizedBox(height: 18),
          Text(
            'Motivo',
            style: CajaTexto.cuerpo(
              13.5,
              peso: FontWeight.w700,
              color: CajaColores.textoMedio,
            ),
          ),
          const SizedBox(height: 8),
          chipsMotivo,
          const SizedBox(height: 20),
          boton,
          const SizedBox(height: 12),
          Text(
            'Lo que cargues en efectivo suma o resta del cajón; en transferencia, de la cuenta digital.',
            style: CajaTexto.cuerpo(
              13,
              peso: FontWeight.w500,
              color: CajaColores.textoSuave,
              alto: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.texto,
    required this.activo,
    required this.borde,
    required this.fondoActivo,
    required this.colorActivo,
    required this.alto,
    required this.radio,
    required this.onTap,
  });

  final String texto;
  final bool activo;
  final Color borde;
  final Color fondoActivo;
  final Color colorActivo;
  final double alto;
  final double radio;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      height: alto,
      decoration: BoxDecoration(
        color: activo ? fondoActivo : Colors.transparent,
        borderRadius: BorderRadius.circular(radio),
        border: Border.all(
          color: activo ? borde : CajaColores.bordeFuerte,
          width: 1.5,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(radio),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              widthFactor: 1,
              child: Text(
                texto,
                style: CajaTexto.cuerpo(
                  13.5,
                  peso: FontWeight.w700,
                  color: activo ? colorActivo : CajaColores.textoMedio,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Tecla extends StatefulWidget {
  const _Tecla({required this.texto, required this.onTap});

  final String texto;
  final VoidCallback onTap;

  @override
  State<_Tecla> createState() => _TeclaState();
}

class _TeclaState extends State<_Tecla> {
  bool _abajo = false;

  @override
  Widget build(BuildContext context) {
    final borrar = widget.texto == 'del';
    return Semantics(
      button: true,
      label: borrar ? 'Borrar' : widget.texto,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _abajo = true),
        onTapUp: (_) => setState(() => _abajo = false),
        onTapCancel: () => setState(() => _abajo = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _abajo ? 0.92 : 1,
          duration: const Duration(milliseconds: 100),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: _abajo ? const Color(0xFF243040) : CajaColores.superficie2,
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: borrar
                ? Icon(
                    Icons.backspace_outlined,
                    color: CajaColores.texto,
                    size: 22,
                  )
                : Text(
                    widget.texto,
                    style: CajaTexto.display(20, peso: FontWeight.w500),
                  ),
          ),
        ),
      ),
    );
  }
}
