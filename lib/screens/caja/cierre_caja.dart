import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/abako_colors.dart';
import '../../utils/money_input.dart';
import '../caja_page.dart' show explicacionSeparar;
import 'caja_tema.dart';
import '../compras/orden_animaciones.dart';
import 'caja_cerrada_animacion.dart';
import 'caja_controller.dart';

const _coral = Color(0xFFFF8C7A);

int get _totalDigitales => CajaController.mediosDigitales.length;

/// Abre el cierre de caja: pantalla completa que entra desde la derecha en el celular,
/// ventana centrada en escritorio.
Future<void> abrirCierreCaja(BuildContext context, CajaController ctrl, {required bool escritorio}) {
  if (escritorio) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: CajaColores.scrim,
      transitionDuration: const Duration(milliseconds: 420),
      pageBuilder: (_, _, _) => SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1040, maxHeight: 740),
              child: Material(
                color: CajaColores.superficieBaja,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(26),
                  side: BorderSide(color: CajaColores.bordeFuerte),
                ),
                child: CierreCaja(ctrl: ctrl, escritorio: true),
              ),
            ),
          ),
        ),
      ),
      transitionBuilder: (_, a, _, child) {
        final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: c,
          child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(c), child: child),
        );
      },
    );
  }
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 450),
      reverseTransitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (_, _, _) => Scaffold(
        backgroundColor: CajaColores.fondo,
        body: SafeArea(child: CierreCaja(ctrl: ctrl, escritorio: false)),
      ),
      transitionsBuilder: (_, a, _, child) => SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero)
            .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
        child: child,
      ),
    ),
  );
}

class CierreCaja extends StatefulWidget {
  const CierreCaja({super.key, required this.ctrl, required this.escritorio});

  final CajaController ctrl;
  final bool escritorio;

  @override
  State<CierreCaja> createState() => _CierreCajaState();
}

class _CierreCajaState extends State<CierreCaja> {
  int _paso = 1;
  int _direccion = 1;
  late final _monedas = TextEditingController(text: widget.ctrl.monedas == 0 ? '' : '${widget.ctrl.monedas}');
  late final _nota = TextEditingController(text: widget.ctrl.notaDiferencia);

  CajaController get ctrl => widget.ctrl;

  @override
  void dispose() {
    _monedas.dispose();
    _nota.dispose();
    super.dispose();
  }

  void _irA(int paso) => setState(() {
        _direccion = paso > _paso ? 1 : -1;
        _paso = paso;
      });

  void _atras() {
    if (!ctrl.cerrada && _paso > 1 && !widget.escritorio) {
      _irA(_paso - 1);
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _confirmar() async {
    final contenido = _ConfirmarCierre(ctrl: ctrl, escritorio: widget.escritorio);
    final bool? ok;
    if (widget.escritorio) {
      ok = await showGeneralDialog<bool>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Volver a revisar',
        barrierColor: CajaColores.scrim,
        transitionDuration: const Duration(milliseconds: 380),
        pageBuilder: (_, _, _) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Material(
              color: CajaColores.superficie,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(color: CajaColores.bordeFuerte),
              ),
              child: contenido,
            ),
          ),
        ),
        transitionBuilder: (_, a, _, child) {
          final c = CurvedAnimation(parent: a, curve: Curves.easeOutBack);
          return FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: 0.92, end: 1.0).animate(c), child: child));
        },
      );
    } else {
      ok = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: CajaColores.scrim,
        builder: (_) => Padding(
          padding: const EdgeInsets.all(12),
          child: Material(
            color: CajaColores.superficie,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: BorderSide(color: CajaColores.bordeFuerte),
            ),
            child: contenido,
          ),
        ),
      );
    }
    if (ok == true && mounted) {
      // Pequeña pausa para que la hoja termine de bajar antes de la animación.
      await Future<void>.delayed(const Duration(milliseconds: 180));
      ctrl.marcarCerrada();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 400),
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(a), child: child),
        ),
        child: ctrl.cerrada
            ? CajaCerradaVista(
                key: const ValueKey('cerrada'),
                ctrl: ctrl,
                escritorio: widget.escritorio,
                onTerminar: () => Navigator.of(context).pop(),
              )
            : KeyedSubtree(
                key: const ValueKey('abierta'),
                child: widget.escritorio ? _escritorio() : _movil(),
              ),
      ),
    );
  }

  // ----------------------------------------------------------------- celular

  Widget _movil() {
    const subtitulos = [
      'Contá los billetes del cajón',
      'Revisá cobros con transferencia y tarjeta',
      'Revisá y cerrá la caja',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 10, 16, 4),
          child: Row(
            children: [
              IconButton(
                onPressed: _atras,
                tooltip: 'Volver',
                icon: Icon(Icons.arrow_back_rounded, color: CajaColores.texto),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Cerrar caja', style: CajaTexto.display(18)),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: Text(subtitulos[_paso - 1],
                          key: ValueKey(_paso),
                          style: CajaTexto.cuerpo(12.5, peso: FontWeight.w500, color: CajaColores.textoSuave)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: _BarraPasos(paso: _paso, onTap: (p) {
            if (p < _paso) _irA(p);
          }),
        ),
        Expanded(
          child: ClipRect(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 420),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, a) {
                final entrando = child.key == ValueKey(_paso);
                final desde = Offset(0.25 * _direccion * (entrando ? 1 : -1), 0);
                return FadeTransition(
                  opacity: a,
                  child: SlideTransition(position: Tween(begin: desde, end: Offset.zero).animate(a), child: child),
                );
              },
              child: KeyedSubtree(
                key: ValueKey(_paso),
                child: switch (_paso) {
                  1 => _paso1(),
                  2 => _paso2(),
                  _ => _paso3(),
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _pie(Widget child, {Widget? arriba}) => Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
        decoration: BoxDecoration(
          color: CajaColores.superficieBaja,
          border: Border(top: BorderSide(color: CajaColores.borde)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [if (arriba != null) ...[arriba, const SizedBox(height: 8)], child],
        ),
      );

  Widget _paso1() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 6), child: _ResumenConteo(ctrl: ctrl)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
          child: Row(
            children: [
              Expanded(child: Text('Billetes', style: CajaTexto.cuerpo(14, peso: FontWeight.w800))),
              TextButton(
                onPressed: () {
                  ctrl.vaciarConteo();
                  _monedas.clear();
                },
                child: Text('Empezar de cero', style: CajaTexto.cuerpo(13, peso: FontWeight.w700, color: CajaColores.textoSuave)),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (var i = 0; i < CajaController.denominaciones.length; i++)
                Aparecer(
                  delay: Duration(milliseconds: i * 40),
                  child: _FilaBillete(ctrl: ctrl, denominacion: CajaController.denominaciones[i]),
                ),
              _CampoMonedas(controller: _monedas, ctrl: ctrl),
            ],
          ),
        ),
        _pie(BotonPrimario(texto: 'Listo el efectivo · seguir', onPressed: () => _irA(2), alto: 54)),
      ],
    );
  }

  Widget _paso2() {
    final n = ctrl.verificados;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _Tarjeta(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Total digital de la caja',
                        style: CajaTexto.cuerpo(12.5, peso: FontWeight.w500, color: CajaColores.textoSuave)),
                    const SizedBox(height: 4),
                    TotalAnimado(total: ctrl.digital, estilo: CajaTexto.display(28)),
                    const SizedBox(height: 4),
                    Text(
                      'Compará cada uno con el resumen de Mercado Pago, el banco o el posnet y tocá para marcarlo.',
                      style: CajaTexto.cuerpo(13, peso: FontWeight.w500, color: CajaColores.textoSuave, alto: 1.45),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < CajaController.mediosDigitales.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Aparecer(
                    delay: Duration(milliseconds: i * 60),
                    child: _FilaDigital(
                      ctrl: ctrl,
                      medio: CajaController.mediosDigitales[i],
                    ),
                  ),
                ),
            ],
          ),
        ),
        _pie(
          BotonPrimario(texto: 'Seguir al cierre', onPressed: () => _irA(3), alto: 54),
          arriba: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: Text(
              n == _totalDigitales ? 'Todo lo digital coincide' : '$n de $_totalDigitales verificados · podés seguir igual',
              key: ValueKey(n),
              textAlign: TextAlign.center,
              style: CajaTexto.cuerpo(13, peso: FontWeight.w600, color: n == _totalDigitales ? CajaColores.acento : CajaColores.textoSuave),
            ),
          ),
        ),
      ],
    );
  }

  Widget _paso3() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _TablaResumen(ctrl: ctrl),
              if (!ctrl.coincide) ...[
                const SizedBox(height: 12),
                _CampoNota(controller: _nota, ctrl: ctrl),
              ],
              const SizedBox(height: 12),
              _Tarjeta(child: _SepararGanancia(ctrl: ctrl)),
            ],
          ),
        ),
        _pie(_BotonCerrar(onPressed: _confirmar)),
      ],
    );
  }

  // --------------------------------------------------------------- escritorio

  Widget _escritorio() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(24, 20, 16, 20),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CajaColores.borde))),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Cerrar caja · ${ctrl.turno}', style: CajaTexto.display(20)),
                    const SizedBox(height: 3),
                    Text('Contá los billetes, marcá lo digital y separá la ganancia.',
                        style: CajaTexto.cuerpo(13, peso: FontWeight.w500, color: CajaColores.textoSuave)),
                  ],
                ),
              ),
              IconButton.filledTonal(
                onPressed: () => Navigator.of(context).pop(),
                tooltip: 'Cancelar el cierre',
                style: IconButton.styleFrom(backgroundColor: CajaColores.superficie2),
                icon: Icon(Icons.close_rounded, color: CajaColores.textoMedio),
              ),
            ],
          ),
        ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text('1 · Billetes del cajón', style: CajaTexto.cuerpo(15, peso: FontWeight.w800))),
                        TextButton(
                          onPressed: () {
                            ctrl.vaciarConteo();
                            _monedas.clear();
                          },
                          child: Text('Empezar de cero',
                              style: CajaTexto.cuerpo(13, peso: FontWeight.w700, color: CajaColores.textoSuave)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 4.6,
                      children: [
                        for (var i = 0; i < CajaController.denominaciones.length; i++)
                          Aparecer(
                            delay: Duration(milliseconds: i * 40),
                            child: _FilaBillete(ctrl: ctrl, denominacion: CajaController.denominaciones[i], tarjeta: true),
                          ),
                        _CampoMonedas(controller: _monedas, ctrl: ctrl, tarjeta: true),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Text('2 · Cobros digitales', style: CajaTexto.cuerpo(15, peso: FontWeight.w800)),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        for (final m in CajaController.mediosDigitales) ...[
                          Expanded(child: _FilaDigital(ctrl: ctrl, medio: m, compacta: true)),
                          if (m != CajaController.mediosDigitales.last) const SizedBox(width: 10),
                        ],
                      ],
                    ),
                    if (!ctrl.coincide) ...[
                      const SizedBox(height: 22),
                      _CampoNota(controller: _nota, ctrl: ctrl),
                    ],
                  ],
                ),
              ),
              Container(
                width: 340,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: CajaColores.superficie,
                  border: Border(left: BorderSide(color: CajaColores.borde)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _ResumenConteo(ctrl: ctrl, sinTarjeta: true),
                    const SizedBox(height: 16),
                    Divider(height: 1, color: CajaColores.borde),
                    const SizedBox(height: 16),
                    _SepararGanancia(ctrl: ctrl),
                    const SizedBox(height: 12),
                    Text('Digital verificado: ${ctrl.verificados} de $_totalDigitales',
                        style: CajaTexto.cuerpo(13, peso: FontWeight.w500, color: CajaColores.textoSuave)),
                    const Spacer(),
                    _BotonCerrar(onPressed: _confirmar),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ===========================================================================
// Piezas del cierre
// ===========================================================================

class _Tarjeta extends StatelessWidget {
  const _Tarjeta({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: CajaColores.superficie,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: CajaColores.borde),
        ),
        child: child,
      );
}

class _BarraPasos extends StatelessWidget {
  const _BarraPasos({required this.paso, required this.onTap});

  final int paso;
  final void Function(int) onTap;

  @override
  Widget build(BuildContext context) {
    const etiquetas = ['1 · Efectivo', '2 · Digital', '3 · Cierre'];
    return Row(
      children: [
        for (var i = 0; i < 3; i++) ...[
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onTap(i + 1),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: Container(
                      height: 4,
                      color: CajaColores.superficie2,
                      alignment: Alignment.centerLeft,
                      child: AnimatedFractionallySizedBox(
                        duration: const Duration(milliseconds: 600),
                        curve: Curves.easeOutCubic,
                        widthFactor: paso > i ? 1 : 0,
                        heightFactor: 1,
                        child: ColoredBox(color: CajaColores.acento),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 250),
                    style: CajaTexto.cuerpo(12.5,
                        peso: FontWeight.w800,
                        color: paso == i + 1
                            ? CajaColores.texto
                            : paso > i
                                ? CajaColores.textoSuave
                                : CajaColores.textoTenue),
                    child: Text(etiquetas[i]),
                  ),
                ],
              ),
            ),
          ),
          if (i < 2) const SizedBox(width: 6),
        ],
      ],
    );
  }
}

// Mismos colores que el resto de Caja: falta en rojo, sobra en ámbar,
// exacto en verde (antes "Sobra" en rojo se confundía con un faltante).
({String texto, Color fondo, Color color}) _estiloDiferencia(double diff) {
  if (diff.abs() < 0.5) {
    return (texto: 'Cuadra justo', fondo: AbakoColors.statusOkBg, color: AbakoColors.statusOkText);
  }
  if (diff < 0) {
    return (texto: 'Faltan ${formatoPesos(diff.abs())}', fondo: AbakoColors.statusAgotadoBg, color: AbakoColors.statusAgotadoText);
  }
  return (texto: 'Sobran ${formatoPesos(diff)}', fondo: AbakoColors.statusBajoBg, color: AbakoColors.statusBajoText);
}

String _diferenciaFirmada(double d) =>
    d.abs() < 0.5 ? 'Cuadra' : '${d > 0 ? '+ ' : '− '}${formatoPesos(d.abs())}';

class _ResumenConteo extends StatelessWidget {
  const _ResumenConteo({required this.ctrl, this.sinTarjeta = false});

  final CajaController ctrl;
  final bool sinTarjeta;

  @override
  Widget build(BuildContext context) {
    final d = ctrl.diferencia;
    final e = _estiloDiferencia(d);
    final barra = d < 0 ? _coral : (d > 0 ? CajaColores.celeste : CajaColores.acento);
    final avance = (ctrl.contado / math.max(ctrl.efectivoEsperado, 1)).clamp(0.0, 1.0);

    final chip = Sacudir(
      valor: ctrl.contado,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: e.fondo, borderRadius: BorderRadius.circular(999)),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: Text(e.texto, key: ValueKey(e.texto), style: CajaTexto.cuerpo(13, peso: FontWeight.w800, color: e.color)),
        ),
      ),
    );

    final contenido = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Contaste', style: CajaTexto.cuerpo(12.5, peso: FontWeight.w500, color: CajaColores.textoSuave)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: TotalAnimado(total: ctrl.contado, estilo: CajaTexto.display(sinTarjeta ? 32 : 28)),
                  ),
                ],
              ),
            ),
            if (!sinTarjeta) chip,
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Container(
            height: 6,
            color: CajaColores.superficie2,
            alignment: Alignment.centerLeft,
            child: AnimatedFractionallySizedBox(
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeOutCubic,
              widthFactor: avance,
              heightFactor: 1,
              child: AnimatedContainer(duration: const Duration(milliseconds: 300), color: barra),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text('Debería haber ${formatoPesos(ctrl.efectivoEsperado)} en efectivo',
            style: CajaTexto.cuerpo(12.5, peso: FontWeight.w500, color: CajaColores.textoSuave)),
        if (sinTarjeta) ...[const SizedBox(height: 12), chip],
      ],
    );
    return sinTarjeta ? contenido : _Tarjeta(child: contenido);
  }
}

final _tintasBillete = <int, (Color, Color, Color)>{
  20000: (Color(0xFF2A2433), Color(0xFF4A3A5C), Color(0xFFE0C8FF)),
  10000: (Color(0xFF1F2E3D), Color(0xFF355270), Color(0xFFA8D5FF)),
  2000: (Color(0xFF1E3330), Color(0xFF2F5A50), Color(0xFF9FF0D6)),
  1000: (Color(0xFF3A2A1C), Color(0xFF664527), Color(0xFFFFC98A)),
  500: (Color(0xFF2F3320), Color(0xFF56603A), Color(0xFFDDEB9A)),
  200: (Color(0xFF33232A), Color(0xFF5E3A49), Color(0xFFFFB3CB)),
  100: (Color(0xFF262B33), Color(0xFF454E5C), CajaColores.textoMedio),
};

class _FilaBillete extends StatelessWidget {
  const _FilaBillete({required this.ctrl, required this.denominacion, this.tarjeta = false});

  final CajaController ctrl;
  final int denominacion;
  final bool tarjeta;

  @override
  Widget build(BuildContext context) {
    final n = ctrl.billetes(denominacion);
    final (fondo, borde, tinta) = _tintasBillete[denominacion]!;
    final etiqueta = denominacion >= 1000 ? '${denominacion ~/ 1000} mil' : '\$ $denominacion';
    final activo = n > 0;

    final fila = Row(
      children: [
        Container(
          width: 62,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fondo,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: borde),
          ),
          child: Text(etiqueta, style: CajaTexto.cuerpo(12, peso: FontWeight.w800, color: tinta)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: Text(
              activo ? '= ${formatoPesos(n * denominacion)}' : 'sin billetes',
              key: ValueKey(n),
              style: CajaTexto.cuerpo(13, peso: FontWeight.w500, color: CajaColores.textoSuave),
            ),
          ),
        ),
        _StepperConteo(
          cantidad: n,
          etiqueta: formatoPesos(denominacion),
          onTipeado: (v) => ctrl.setBilletes(denominacion, v),
          onMas: () {
            HapticFeedback.selectionClick();
            ctrl.setBilletes(denominacion, n + 1);
          },
          onMenos: n == 0
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  ctrl.setBilletes(denominacion, n - 1);
                },
        ),
      ],
    );

    if (tarjeta) {
      return AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: CajaColores.superficie,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: activo ? CajaColores.bordeFuerte : CajaColores.borde),
        ),
        child: fila,
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CajaColores.divisor))),
      child: fila,
    );
  }
}

/// [−] cantidad [+]. La cantidad también se puede tipear (solo números),
/// para cuando hay muchos billetes del mismo valor.
class _StepperConteo extends StatefulWidget {
  const _StepperConteo({
    required this.cantidad,
    required this.etiqueta,
    required this.onMas,
    required this.onMenos,
    required this.onTipeado,
  });

  final int cantidad;
  final String etiqueta;
  final VoidCallback onMas;
  final VoidCallback? onMenos;
  final ValueChanged<int> onTipeado;

  @override
  State<_StepperConteo> createState() => _StepperConteoState();
}

class _StepperConteoState extends State<_StepperConteo> {
  late final _campo = TextEditingController(text: _texto(widget.cantidad));
  final _foco = FocusNode();

  static String _texto(int n) => n == 0 ? '' : '$n';

  @override
  void initState() {
    super.initState();
    // Al tocar el número se selecciona todo, así se reemplaza de una.
    _foco.addListener(() {
      if (_foco.hasFocus) {
        _campo.selection = TextSelection(baseOffset: 0, extentOffset: _campo.text.length);
      }
    });
  }

  @override
  void didUpdateWidget(_StepperConteo old) {
    super.didUpdateWidget(old);
    // Cambió con + / − o con "Empezar de cero": actualizar el campo.
    if ((int.tryParse(_campo.text) ?? 0) != widget.cantidad) {
      _campo.text = _texto(widget.cantidad);
    }
  }

  @override
  void dispose() {
    _campo.dispose();
    _foco.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activo = widget.cantidad > 0;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      width: 136,
      height: 44,
      decoration: BoxDecoration(
        color: activo ? CajaColores.superficie : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: activo ? CajaColores.bordeFuerte : CajaColores.borde),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: widget.onMenos,
            tooltip: 'Un billete de ${widget.etiqueta} menos',
            icon: Icon(Icons.remove_rounded, size: 20, color: activo ? CajaColores.texto : CajaColores.textoTenue),
          ),
          Expanded(
            child: Latido(
              valor: widget.cantidad,
              child: TextField(
                controller: _campo,
                focusNode: _foco,
                textAlign: TextAlign.center,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(4),
                ],
                onChanged: (t) => widget.onTipeado(int.tryParse(t) ?? 0),
                style: CajaTexto.cuerpo(16, peso: FontWeight.w800, color: activo ? CajaColores.texto : CajaColores.textoTenue),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: '0',
                  hintStyle: CajaTexto.cuerpo(16, peso: FontWeight.w800, color: CajaColores.textoTenue),
                ),
              ),
            ),
          ),
          IconButton(
            onPressed: widget.onMas,
            tooltip: 'Un billete de ${widget.etiqueta} más',
            icon: Icon(Icons.add_rounded, size: 20, color: CajaColores.acento),
          ),
        ],
      ),
    );
  }
}

class _CampoMonedas extends StatelessWidget {
  const _CampoMonedas({required this.controller, required this.ctrl, this.tarjeta = false});

  final TextEditingController controller;
  final CajaController ctrl;
  final bool tarjeta;

  @override
  Widget build(BuildContext context) {
    final fila = Row(
      children: [
        Expanded(
          child: Text('Monedas (total en \$)',
              style: CajaTexto.cuerpo(13, peso: FontWeight.w500, color: CajaColores.textoSuave)),
        ),
        SizedBox(
          width: 120,
          height: 44,
          child: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.right,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (v) => ctrl.setMonedas(int.tryParse(v) ?? 0),
            style: CajaTexto.cuerpo(15, peso: FontWeight.w700),
            decoration: InputDecoration(
              hintText: '0',
              filled: true,
              fillColor: CajaColores.superficie,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: CajaColores.bordeFuerte, width: 1.5),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: CajaColores.acento, width: 1.5),
              ),
            ),
          ),
        ),
      ],
    );
    if (tarjeta) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: CajaColores.superficie,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: CajaColores.borde),
        ),
        child: fila,
      );
    }
    return Padding(padding: const EdgeInsets.fromLTRB(0, 10, 0, 14), child: fila);
  }
}

class _FilaDigital extends StatelessWidget {
  const _FilaDigital({required this.ctrl, required this.medio, this.compacta = false});

  final CajaController ctrl;
  final MedioPago medio;
  final bool compacta;

  @override
  Widget build(BuildContext context) {
    final ok = ctrl.esVerificado(medio);
    final fuente = medio == MedioPago.transferencia ? 'Mercado Pago / banco' : 'Posnet';
    final cobros = ctrl.cobrosDigitales[medio] ?? 0;
    final circulo = AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutBack,
      width: compacta ? 24 : 30,
      height: compacta ? 24 : 30,
      decoration: BoxDecoration(
        color: ok ? CajaColores.acento : Colors.transparent,
        shape: BoxShape.circle,
        border: Border.all(color: ok ? CajaColores.acento : const Color(0xFF3A4A5E), width: 2),
      ),
      child: ok ? Center(child: TildeAnimado(tamano: compacta ? 14 : 17)) : null,
    );
    final monto = Text(formatoPesos(ctrl.ventas[medio] ?? 0), style: CajaTexto.cuerpo(compacta ? 17 : 16, peso: FontWeight.w800));

    return Semantics(
      button: true,
      checked: ok,
      label: '${medio.etiqueta} coincide',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        decoration: BoxDecoration(
          color: ok ? CajaColores.acento.withAlpha(18) : CajaColores.superficie,
          borderRadius: BorderRadius.circular(compacta ? 14 : 16),
          border: Border.all(color: ok ? CajaColores.acento : CajaColores.bordeFuerte, width: 1.5),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(compacta ? 14 : 16),
            onTap: () {
              HapticFeedback.lightImpact();
              ctrl.alternarVerificado(medio);
            },
            child: Padding(
              padding: EdgeInsets.all(compacta ? 12 : 14),
              child: compacta
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(width: 8, height: 8, decoration: BoxDecoration(color: medio.color, borderRadius: BorderRadius.circular(2))),
                            const SizedBox(width: 7),
                            Expanded(child: Text(medio.etiqueta, style: CajaTexto.cuerpo(14, peso: FontWeight.w800))),
                            circulo,
                          ],
                        ),
                        const SizedBox(height: 6),
                        monto,
                        const SizedBox(height: 2),
                        Text('$fuente · $cobros cobros',
                            style: CajaTexto.cuerpo(12, peso: FontWeight.w500, color: CajaColores.textoSuave)),
                      ],
                    )
                  : Row(
                      children: [
                        Container(width: 10, height: 38, decoration: BoxDecoration(color: medio.color, borderRadius: BorderRadius.circular(4))),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(medio.etiqueta, style: CajaTexto.cuerpo(15, peso: FontWeight.w800)),
                              const SizedBox(height: 2),
                              Text('$fuente · $cobros cobros',
                                  style: CajaTexto.cuerpo(12.5, peso: FontWeight.w500, color: CajaColores.textoSuave)),
                            ],
                          ),
                        ),
                        monto,
                        const SizedBox(width: 12),
                        circulo,
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TablaResumen extends StatelessWidget {
  const _TablaResumen({required this.ctrl});

  final CajaController ctrl;

  @override
  Widget build(BuildContext context) {
    final e = _estiloDiferencia(ctrl.diferencia);
    Widget fila(String a, String b, {Color? color, bool ultima = false, bool fuerte = false}) => Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(border: ultima ? null : Border(bottom: BorderSide(color: CajaColores.borde))),
          child: Row(
            children: [
              Expanded(child: Text(a, style: CajaTexto.cuerpo(14, peso: FontWeight.w500, color: CajaColores.textoSuave))),
              Text(b, style: CajaTexto.cuerpo(14, peso: fuerte ? FontWeight.w800 : FontWeight.w700, color: color ?? CajaColores.texto)),
            ],
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        color: CajaColores.superficie,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: CajaColores.borde),
      ),
      child: Column(
        children: [
          fila('Efectivo esperado', formatoPesos(ctrl.efectivoEsperado)),
          fila('Efectivo contado', formatoPesos(ctrl.contado)),
          fila('Diferencia', _diferenciaFirmada(ctrl.diferencia), color: e.color, fuerte: true),
          fila('Digital verificado', '${formatoPesos(ctrl.digital)} · ${ctrl.verificados}/$_totalDigitales', ultima: true),
        ],
      ),
    );
  }
}

class _CampoNota extends StatelessWidget {
  const _CampoNota({required this.controller, required this.ctrl});

  final TextEditingController controller;
  final CajaController ctrl;

  @override
  Widget build(BuildContext context) {
    final borde = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: CajaColores.bordeFuerte, width: 1.5),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(TextSpan(children: [
          TextSpan(text: '¿Por qué la diferencia? ', style: CajaTexto.cuerpo(13.5, peso: FontWeight.w700)),
          TextSpan(text: '(opcional)', style: CajaTexto.cuerpo(13.5, peso: FontWeight.w500, color: CajaColores.textoSuave)),
        ])),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          minLines: 2,
          maxLines: 3,
          onChanged: ctrl.setNotaDiferencia,
          style: CajaTexto.cuerpo(14.5, peso: FontWeight.w500),
          decoration: InputDecoration(
            hintText: 'Ej.: di mal un vuelto',
            hintStyle: CajaTexto.cuerpo(14.5, peso: FontWeight.w500, color: CajaColores.textoTenue),
            filled: true,
            fillColor: CajaColores.superficie,
            enabledBorder: borde,
            focusedBorder: borde.copyWith(borderSide: BorderSide(color: CajaColores.acento, width: 1.5)),
          ),
        ),
      ],
    );
  }
}

/// Cuánto de la ganancia se saca del cajón al cerrar (en lugar del "fondo
/// para mañana" del diseño): misma regla de siempre, lo digital ya cuenta
/// como ganancia separada y del efectivo sale lo que falta. Se puede cambiar.
class _SepararGanancia extends StatefulWidget {
  const _SepararGanancia({required this.ctrl});

  final CajaController ctrl;

  @override
  State<_SepararGanancia> createState() => _SepararGananciaState();
}

class _SepararGananciaState extends State<_SepararGanancia> {
  late final _campo = TextEditingController(text: _texto(widget.ctrl.separar));

  static String _texto(double v) => v > 0 ? fmtMoneyInput(v) : '';

  @override
  void dispose() {
    _campo.dispose();
    super.dispose();
  }

  void _volverASugerido() {
    widget.ctrl.setSeparar(null);
    _campo.text = _texto(widget.ctrl.separarSugerido);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final borde = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: CajaColores.bordeFuerte, width: 1.5),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('Separar ganancia', style: CajaTexto.cuerpo(14, peso: FontWeight.w800))),
            if (ctrl.separarEditado)
              TextButton(
                onPressed: _volverASugerido,
                child: Text('Usar lo sugerido',
                    style: CajaTexto.cuerpo(12.5, peso: FontWeight.w700, color: CajaColores.acento)),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          explicacionSeparar(ctrl.ganancia, ctrl.digital),
          style: CajaTexto.cuerpo(12.5, peso: FontWeight.w500, color: CajaColores.textoSuave, alto: 1.4),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _campo,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: const [MoneyInputFormatter()],
          onChanged: (t) => ctrl.setSeparar(t.trim().isEmpty ? 0 : parseMoney(t)),
          style: CajaTexto.display(20),
          decoration: InputDecoration(
            prefixText: '\$ ',
            prefixStyle: CajaTexto.display(20, color: CajaColores.textoSuave),
            hintText: '0',
            isDense: true,
            filled: true,
            fillColor: CajaColores.superficie,
            enabledBorder: borde,
            focusedBorder: borde.copyWith(borderSide: BorderSide(color: CajaColores.acento, width: 1.5)),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.only(top: 10),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: CajaColores.bordeFuerte))),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text('Mañana se abre con',
                    style: CajaTexto.cuerpo(13.5, peso: FontWeight.w500, color: CajaColores.textoSuave)),
              ),
              TotalAnimado(total: ctrl.fondoManana, estilo: CajaTexto.display(22, color: CajaColores.acento)),
            ],
          ),
        ),
      ],
    );
  }
}

class _BotonCerrar extends StatelessWidget {
  const _BotonCerrar({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: CajaColores.acento,
        foregroundColor: CajaColores.sobreAcento,
        minimumSize: const Size(0, 56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: CajaTexto.cuerpo(16, peso: FontWeight.w800),
      ),
      icon: const Icon(Icons.lock_outline_rounded, size: 19),
      label: const Text('Cerrar caja'),
    );
  }
}

// ===========================================================================
// Confirmación
// ===========================================================================

class _ConfirmarCierre extends StatefulWidget {
  const _ConfirmarCierre({required this.ctrl, required this.escritorio});

  final CajaController ctrl;
  final bool escritorio;

  @override
  State<_ConfirmarCierre> createState() => _ConfirmarCierreState();
}

class _ConfirmarCierreState extends State<_ConfirmarCierre> {
  bool _cerrando = false;

  Future<void> _si() async {
    setState(() => _cerrando = true);
    try {
      await widget.ctrl.guardarCierre();
    } catch (e) {
      if (!mounted) return;
      setState(() => _cerrando = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo cerrar la caja: $e')));
      return;
    }
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    final e = _estiloDiferencia(c.diferencia);
    Widget fila(String a, Widget b, {bool ultima = false}) => Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(border: ultima ? null : Border(bottom: BorderSide(color: CajaColores.divisor))),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(child: Text(a, style: CajaTexto.cuerpo(14, peso: FontWeight.w500, color: CajaColores.textoSuave))),
              b,
            ],
          ),
        );
    final valor = CajaTexto.cuerpo(14, peso: FontWeight.w700);

    return PopScope(
      canPop: !_cerrando,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(color: CajaColores.superficie2, borderRadius: BorderRadius.circular(14)),
                  child: Icon(Icons.lock_outline_rounded, color: CajaColores.texto),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('¿Cerrar la caja?', style: CajaTexto.display(18)),
                      const SizedBox(height: 3),
                      Text('Después no se pueden cargar más movimientos en esta caja.',
                          style: CajaTexto.cuerpo(13, peso: FontWeight.w500, color: CajaColores.textoSuave, alto: 1.4)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: BoxDecoration(
                color: CajaColores.fondo,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: CajaColores.borde),
              ),
              child: Column(
                children: [
                  fila('Efectivo contado', Text(formatoPesos(c.contado), style: valor)),
                  fila('Diferencia',
                      Text(_diferenciaFirmada(c.diferencia), style: CajaTexto.cuerpo(14, peso: FontWeight.w800, color: e.color))),
                  fila('Digital verificado', Text('${c.verificados} de $_totalDigitales', style: valor)),
                  fila('Mañana se abre con', Text(formatoPesos(c.fondoManana), style: valor)),
                  fila('Separás de ganancia', Text(formatoPesos(c.retiro), style: CajaTexto.display(18, color: CajaColores.acento)),
                      ultima: true),
                ],
              ),
            ),
            if (!c.coincide) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: e.fondo, borderRadius: BorderRadius.circular(12)),
                child: Row(
                  children: [
                    Icon(Icons.info_outline_rounded, size: 17, color: e.color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                          c.sinConteo
                              ? 'No contaste ningún billete: si cerrás así queda un faltante de ${formatoPesos(c.efectivoEsperado)}.'
                              : 'La diferencia queda registrada en el cierre.',
                          style: CajaTexto.cuerpo(13, peso: FontWeight.w700, color: e.color)),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: BotonSecundario(
                    texto: 'Revisar de nuevo',
                    onPressed: _cerrando ? null : () => Navigator.of(context).pop(false),
                    alto: 54,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: _cerrando ? null : _si,
                    style: FilledButton.styleFrom(
                      backgroundColor: CajaColores.acento,
                      foregroundColor: CajaColores.sobreAcento,
                      disabledBackgroundColor: CajaColores.acento,
                      disabledForegroundColor: CajaColores.sobreAcento,
                      minimumSize: const Size(0, 54),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      textStyle: CajaTexto.cuerpo(15, peso: FontWeight.w800),
                    ),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: _cerrando
                          ? Row(
                              key: const ValueKey('cerrando'),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2.5, color: CajaColores.sobreAcento),
                                ),
                                SizedBox(width: 8),
                                Text('Cerrando…'),
                              ],
                            )
                          : const Text('Sí, cerrar caja', key: ValueKey('si')),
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

// ===========================================================================
// Caja cerrada correctamente
// ===========================================================================

class CajaCerradaVista extends StatefulWidget {
  const CajaCerradaVista({super.key, required this.ctrl, required this.escritorio, required this.onTerminar});

  final CajaController ctrl;
  final bool escritorio;
  final VoidCallback onTerminar;

  @override
  State<CajaCerradaVista> createState() => _CajaCerradaVistaState();
}

class _CajaCerradaVistaState extends State<CajaCerradaVista> {
  bool _copiado = false;

  // Los textos aparecen cuando el candado ya se trabó.
  static const _textos = Duration(milliseconds: 1350);
  static const _filas = 1600;

  Future<void> _compartir() async {
    // Para compartir por WhatsApp u otra app: share_plus con widget.ctrl.textoResumen.
    await Clipboard.setData(ClipboardData(text: widget.ctrl.textoResumen));
    if (!mounted) return;
    setState(() => _copiado = true);
    Future<void>.delayed(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _copiado = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    final e = _estiloDiferencia(c.diferencia);
    final retiro = c.retiro;

    final titulo = Aparecer(
      delay: _textos,
      child: Text('Caja cerrada correctamente',
          textAlign: TextAlign.center, style: CajaTexto.display(widget.escritorio ? 26 : 21)),
    );
    final detalle = Aparecer(
      delay: _textos + const Duration(milliseconds: 100),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: retiro),
        duration: const Duration(milliseconds: 2350),
        curve: const Interval(1450 / 2350, 1, curve: Curves.easeOutCubic),
        builder: (_, v, _) => Text.rich(
          TextSpan(
            style: CajaTexto.cuerpo(widget.escritorio ? 15 : 14.5, peso: FontWeight.w500, color: CajaColores.textoSuave, alto: 1.5),
            children: [
              const TextSpan(text: 'Separás '),
              TextSpan(text: formatoPesos(v), style: TextStyle(color: CajaColores.acento, fontWeight: FontWeight.w800)),
              const TextSpan(text: ' de ganancia y mañana se abre con '),
              TextSpan(text: formatoPesos(c.fondoManana), style: TextStyle(color: CajaColores.texto, fontWeight: FontWeight.w800)),
              const TextSpan(text: '.'),
            ],
          ),
          textAlign: TextAlign.center,
        ),
      ),
    );

    final filas = <(String, Color, String, Color)>[
      ('Efectivo contado', MedioPago.efectivo.color, formatoPesos(c.contado), CajaColores.texto),
      ('Diferencia', e.color, _diferenciaFirmada(c.diferencia), e.color),
      for (final m in CajaController.mediosDigitales)
        (m.etiqueta, m.color, formatoPesos(c.ventas[m] ?? 0), CajaColores.texto),
    ];
    final resumen = Container(
      decoration: BoxDecoration(
        color: CajaColores.superficie,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CajaColores.borde),
      ),
      child: Column(
        children: [
          for (var i = 0; i < filas.length; i++)
            Aparecer(
              delay: Duration(milliseconds: _filas + i * 80),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  border: i == filas.length - 1 ? null : Border(bottom: BorderSide(color: CajaColores.divisor)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: filas[i].$2, borderRadius: BorderRadius.circular(2)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(filas[i].$1, style: CajaTexto.cuerpo(14, peso: FontWeight.w500, color: CajaColores.textoSuave)),
                    ),
                    Text(filas[i].$3, style: CajaTexto.cuerpo(14, peso: FontWeight.w800, color: filas[i].$4)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    final botones = Aparecer(
      delay: Duration(milliseconds: _filas + filas.length * 80),
      child: Row(
        children: [
          Expanded(
            child: BotonSecundario(
              texto: _copiado ? 'Copiado' : 'Compartir resumen',
              icono: _copiado ? Icons.check_rounded : Icons.ios_share_rounded,
              onPressed: _compartir,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: BotonPrimario(texto: 'Listo', onPressed: widget.onTerminar)),
        ],
      ),
    );
    final animacion = AnimacionCierreCaja(
      ancho: widget.escritorio ? 260 : 200,
      onClic: HapticFeedback.heavyImpact,
    );

    if (widget.escritorio) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [animacion, const SizedBox(height: 12), titulo, const SizedBox(height: 8), detalle],
              ),
            ),
            const SizedBox(width: 48),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [resumen, const SizedBox(height: 14), botones],
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: animacion),
          const SizedBox(height: 10),
          titulo,
          const SizedBox(height: 8),
          detalle,
          const SizedBox(height: 14),
          Flexible(child: SingleChildScrollView(child: resumen)),
          const SizedBox(height: 14),
          botones,
        ],
      ),
    );
  }
}
