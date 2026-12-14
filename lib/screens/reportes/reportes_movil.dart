part of '../reportes_page.dart';

// Reportes en el celular — rediseño 2026-11-21 (mockup "Abako Reportes móvil").
// Ventas totales a todo el ancho, el resto en grilla 2×2 (antes era un
// carrusel de ancho fijo donde el monto se cortaba y Ganancia quedaba fuera
// de la pantalla).

TextStyle _titulo([double size = 17]) =>
    GoogleFonts.bricolageGrotesque(fontWeight: FontWeight.w600, fontSize: size, color: AbakoColors.textDark);
TextStyle _texto({double size = 13.5, FontWeight peso = FontWeight.w500, Color? color}) =>
    GoogleFonts.plusJakartaSans(fontSize: size, fontWeight: peso, color: color ?? AbakoColors.textDark);

/// Variación contra el período anterior: texto y si es buena noticia.
({String texto, bool? bueno}) _variacion(double actual, double prev, {bool invertir = false}) {
  if (prev == 0) return (texto: actual == 0 ? '—' : 'nuevo', bueno: actual == 0 ? null : !invertir);
  final pct = ((actual - prev) / prev * 100).round();
  if (pct == 0) return (texto: '= igual', bueno: null);
  final subio = pct > 0;
  return (texto: '${subio ? '▲' : '▼'} ${pct.abs()}%', bueno: invertir ? !subio : subio);
}

Color _colorVariacion(bool? bueno) =>
    bueno == null ? AbakoColors.textMuted : (bueno ? AbakoColors.statusOkText : AbakoColors.statusAgotadoText);

enum _Kpi { ventas, ganancia, tickets, ticketPromedio, devoluciones }

class _MobileReportes extends StatelessWidget {
  const _MobileReportes({
    required this.datos,
    required this.extra,
    required this.rango,
    required this.periodo,
    required this.rangoPersonalizado,
    required this.onPeriodoChanged,
  });
  final _ReportData datos;
  final _ReportExtra extra;
  final _Rango rango;
  final _Periodo periodo;
  final DateTimeRange? rangoPersonalizado;
  final void Function(_Periodo) onPeriodoChanged;

  String get _textoRango =>
      '${_fmtRango(rango.start, rango.end)} · comparado con ${_fmtRango(rango.prevStart, rango.prevEnd)}';

  void _compartir(BuildContext context) {
    final v = _variacion(datos.ventasTotal, datos.ventasTotalPrev);
    final lineas = [
      'Resumen Stock y Ventas · ${_fmtRango(rango.start, rango.end)}',
      'Ventas: ${fmtPesos(datos.ventasTotal)} (${v.texto} vs ${_fmtRango(rango.prevStart, rango.prevEnd)})',
      'Ganancia: ${fmtPesos(datos.ganancia)}'
          '${datos.ventasTotal > 0 ? ' · margen ${_fmtPct(datos.ganancia / datos.ventasTotal)}' : ''}',
      'Tickets: ${datos.tickets} · promedio ${fmtPesos(datos.ticketPromedio)}',
      if (datos.devolucionesMonto > 0) 'Devoluciones: ${fmtPesos(datos.devolucionesMonto)}',
      if (datos.porMetodo.isNotEmpty)
        'Pagos: ${datos.porMetodo.map((m) => '${m.metodo} ${fmtPesos(m.monto)}').join(' · ')}',
      if (datos.masVendidos.isNotEmpty)
        'Más vendidos: ${datos.masVendidos.take(3).map((p) => '${p.nombre} (${_fmtQty(p.unidades)})').join(', ')}',
    ];
    final box = context.findRenderObject() as RenderBox?;
    SharePlus.instance.share(ShareParams(
      text: lineas.join('\n'),
      subject: 'Resumen de ventas',
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text('Reportes', style: _titulo(24))),
                Builder(
                  builder: (ctx) => _BotonIcono(
                    icono: Icons.ios_share,
                    tooltip: 'Compartir resumen',
                    onTap: () => _compartir(ctx),
                  ),
                ),
                const SizedBox(width: 8),
                _BotonIcono(
                  icono: Icons.receipt_long_outlined,
                  tooltip: 'Ver todas las ventas',
                  onTap: () => Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => const HistorialVentasPage())),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _PeriodoChips(periodo: periodo, rangoPersonalizado: rangoPersonalizado, onChanged: onPeriodoChanged),
            const SizedBox(height: 8),
            Text(_textoRango, style: _texto(size: 12.5, color: AbakoColors.textMuted)),
            const SizedBox(height: 14),
            _HeroVentas(datos: datos, extra: extra, onTap: () => _abrirDetalle(context, _Kpi.ventas)),
            const SizedBox(height: 10),
            _GrillaKpis(datos: datos, extra: extra, onTap: (k) => _abrirDetalle(context, k)),
            if (extra.insights.isNotEmpty) ...[
              const SizedBox(height: 14),
              _Tarjeta(child: _LoQueCambio(items: extra.insights)),
            ],
            if (datos.serie.length > 1) ...[
              const SizedBox(height: 14),
              _Tarjeta(child: _SerieComparada(serie: datos.serie, prev: extra.seriePrev, dias: extra.dias)),
            ],
            if (datos.ventasTotal > 0) ...[
              const SizedBox(height: 14),
              _Tarjeta(child: _MapaHoras(calor: extra.calor)),
            ],
            const SizedBox(height: 14),
            _Tarjeta(child: _MasVendidosMovil(ranking: extra.ranking)),
            const SizedBox(height: 14),
            _Tarjeta(child: _MetodosApilados(items: datos.porMetodo)),
            const SizedBox(height: 14),
            _Tarjeta(child: _CategoriaList(items: datos.porCategoria)),
            const SizedBox(height: 14),
            _Tarjeta(
              child: _CajaSection(
                cajas: datos.cajasCerradas,
                conDiferencia: datos.cajasConDiferencia,
                diferenciaTotal: datos.diferenciaCajaTotal,
              ),
            ),
            if (datos.devoluciones.isNotEmpty) ...[
              const SizedBox(height: 14),
              _Tarjeta(child: _DevolucionesList(items: datos.devoluciones)),
            ],
          ],
        ),
      ),
    );
  }

  void _abrirDetalle(BuildContext context, _Kpi kpi) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AbakoColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _DetalleKpi(kpi: kpi, datos: datos, extra: extra, rango: rango),
    );
  }
}

// ---------------------------------------------------------------------------

class _BotonIcono extends StatelessWidget {
  const _BotonIcono({required this.icono, required this.tooltip, required this.onTap});
  final IconData icono;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: AbakoColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: AbakoColors.inputBorder, width: 1.5),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(width: 44, height: 44, child: Icon(icono, size: 19, color: AbakoColors.textLabel)),
        ),
      ),
    );
  }
}

class _Tarjeta extends StatelessWidget {
  const _Tarjeta({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AbakoColors.surface,
        border: Border.all(color: AbakoColors.cardBorder),
        borderRadius: BorderRadius.circular(16),
      ),
      child: child,
    );
  }
}

/// Períodos en una sola fila que se desliza (antes hacían wrap en 2 líneas).
class _PeriodoChips extends StatelessWidget {
  const _PeriodoChips({required this.periodo, required this.rangoPersonalizado, required this.onChanged});
  final _Periodo periodo;
  final DateTimeRange? rangoPersonalizado;
  final void Function(_Periodo) onChanged;

  @override
  Widget build(BuildContext context) {
    final opciones = [
      (_Periodo.hoy, 'Hoy'),
      (_Periodo.siete, '7 días'),
      (_Periodo.treinta, '30 días'),
      (_Periodo.mes, 'Este mes'),
      (_Periodo.anio, 'Este año'),
      (
        _Periodo.personalizado,
        rangoPersonalizado == null
            ? 'Elegir fechas'
            : '${_fmtDiaCorto(rangoPersonalizado!.start)}–${_fmtDiaCorto(rangoPersonalizado!.end)}',
      ),
    ];
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: opciones.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          final (p, label) = opciones[i];
          final sel = p == periodo;
          return Material(
            color: sel ? AbakoColors.accentGreen : AbakoColors.surface,
            shape: StadiumBorder(
              side: BorderSide(color: sel ? AbakoColors.accentGreen : AbakoColors.inputBorder, width: 1.5),
            ),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: () => onChanged(p),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (p == _Periodo.personalizado) ...[
                      Icon(Icons.calendar_month_outlined, size: 15, color: sel ? Colors.white : AbakoColors.textLabel),
                      const SizedBox(width: 6),
                    ],
                    Text(label,
                        style: _texto(size: 13, peso: FontWeight.w600, color: sel ? Colors.white : AbakoColors.textLabel)),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _HeroVentas extends StatelessWidget {
  const _HeroVentas({required this.datos, required this.extra, required this.onTap});
  final _ReportData datos;
  final _ReportExtra extra;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final v = _variacion(datos.ventasTotal, datos.ventasTotalPrev);
    final maxSpark = extra.spark.fold(0.0, (m, x) => x > m ? x : m);
    return Material(
      color: AbakoColors.panelGreen,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Ventas totales',
                        style: _texto(size: 13, peso: FontWeight.w600, color: AbakoColors.onPanelMuted)),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: AbakoColors.logoGreen.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(v.texto, style: _texto(size: 12, peso: FontWeight.w700, color: AbakoColors.creamText)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // FittedBox: con montos enormes achica la letra en vez de cortar.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(fmtPesos(datos.ventasTotal),
                    style: GoogleFonts.bricolageGrotesque(
                        fontWeight: FontWeight.w700, fontSize: 40, height: 1.05, color: AbakoColors.creamText)),
              ),
              const SizedBox(height: 4),
              Text(
                '${datos.tickets} ${datos.tickets == 1 ? 'ticket' : 'tickets'} · ${fmtPesos(datos.ticketPromedio)} promedio',
                style: _texto(size: 12.5, color: AbakoColors.onPanelMuted),
              ),
              if (extra.spark.length > 1 && maxSpark > 0) ...[
                const SizedBox(height: 10),
                SizedBox(
                  height: 44,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < extra.spark.length; i++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 1.5),
                            child: Container(
                              height: 3 + extra.spark[i] / maxSpark * 41,
                              decoration: BoxDecoration(
                                color: i == extra.spark.length - 1
                                    ? AbakoColors.logoGreen
                                    : AbakoColors.onPanelMuted.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _GrillaKpis extends StatelessWidget {
  const _GrillaKpis({required this.datos, required this.extra, required this.onTap});
  final _ReportData datos;
  final _ReportExtra extra;
  final void Function(_Kpi) onTap;

  @override
  Widget build(BuildContext context) {
    final margen = datos.ventasTotal == 0 ? null : datos.ganancia / datos.ventasTotal;
    final porDia = datos.tickets / extra.dias;
    final tiles = [
      _KpiCelda(
        label: 'Ganancia',
        valor: _fmtCompacto(datos.ganancia),
        contexto: margen == null ? 'Sin ventas' : 'Margen ${_fmtPct(margen)}',
        variacion: _variacion(datos.ganancia, datos.gananciaPrev),
        onTap: () => onTap(_Kpi.ganancia),
      ),
      _KpiCelda(
        label: 'Tickets',
        valor: '${datos.tickets}',
        contexto: extra.dias == 1 ? 'en el día' : '${_fmtQty(double.parse(porDia.toStringAsFixed(porDia < 10 ? 1 : 0)))} por día',
        variacion: _variacion(datos.tickets.toDouble(), datos.ticketsPrev.toDouble()),
        onTap: () => onTap(_Kpi.tickets),
      ),
      _KpiCelda(
        label: 'Ticket promedio',
        valor: _fmtCompacto(datos.ticketPromedio),
        contexto: '${extra.unidadesPorTicket.toStringAsFixed(1).replaceAll('.', ',')} productos',
        variacion: _variacion(datos.ticketPromedio, datos.ticketPromedioPrev),
        onTap: () => onTap(_Kpi.ticketPromedio),
      ),
      _KpiCelda(
        label: 'Devoluciones',
        valor: _fmtCompacto(datos.devolucionesMonto),
        contexto: datos.ventasTotal == 0
            ? '—'
            : '${_fmtPct(datos.devolucionesMonto / datos.ventasTotal)} de ventas',
        variacion: _variacion(datos.devolucionesMonto, datos.devolucionesMontoPrev, invertir: true),
        onTap: () => onTap(_Kpi.devoluciones),
      ),
    ];
    return Column(
      children: [
        Row(children: [Expanded(child: tiles[0]), const SizedBox(width: 10), Expanded(child: tiles[1])]),
        const SizedBox(height: 10),
        Row(children: [Expanded(child: tiles[2]), const SizedBox(width: 10), Expanded(child: tiles[3])]),
      ],
    );
  }
}

class _KpiCelda extends StatelessWidget {
  const _KpiCelda({
    required this.label,
    required this.valor,
    required this.contexto,
    required this.variacion,
    required this.onTap,
  });
  final String label;
  final String valor;
  final String contexto;
  final ({String texto, bool? bueno}) variacion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AbakoColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: AbakoColors.cardBorder),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _texto(size: 12.5, peso: FontWeight.w600, color: AbakoColors.textMuted)),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(valor,
                    style: GoogleFonts.bricolageGrotesque(
                        fontWeight: FontWeight.w700, fontSize: 24, color: AbakoColors.textDark)),
              ),
              const SizedBox(height: 2),
              Text(contexto,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _texto(size: 12, color: AbakoColors.textLabel)),
              const SizedBox(height: 2),
              Text(variacion.texto,
                  style: _texto(size: 12, peso: FontWeight.w700, color: _colorVariacion(variacion.bueno))),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoQueCambio extends StatelessWidget {
  const _LoQueCambio({required this.items});
  final List<_Insight> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Lo que cambió', style: _titulo()),
        for (final it in items) ...[
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: it.tipo == _TipoInsight.bueno ? AbakoColors.statusOkBg : AbakoColors.statusBajoBg,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(it.icono,
                    size: 17,
                    color: it.tipo == _TipoInsight.bueno ? AbakoColors.statusOkText : AbakoColors.statusBajoText),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text.rich(
                    TextSpan(
                      style: _texto(),
                      children: [
                        TextSpan(text: it.antes),
                        TextSpan(text: it.resaltado, style: const TextStyle(fontWeight: FontWeight.w700)),
                        TextSpan(text: it.despues),
                      ],
                    ),
                    style: const TextStyle(height: 1.4),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Barras de este período al lado de las del anterior; tocar una muestra el monto.
class _SerieComparada extends StatefulWidget {
  const _SerieComparada({required this.serie, required this.prev, required this.dias});
  final List<_Bucket> serie;
  final List<double> prev;
  final int dias;

  @override
  State<_SerieComparada> createState() => _SerieComparadaState();
}

class _SerieComparadaState extends State<_SerieComparada> {
  int? _sel;

  @override
  Widget build(BuildContext context) {
    final serie = widget.serie;
    final maxV = [
      ...serie.map((b) => b.valor),
      ...widget.prev,
    ].fold(0.0, (m, x) => x > m ? x : m);
    final titulo = widget.dias <= 10
        ? 'Ventas por día'
        : (widget.dias <= 70 ? 'Ventas por semana' : 'Ventas por mes');
    // Por defecto se resalta la última barra con ventas.
    final sel = _sel ?? serie.lastIndexWhere((b) => b.valor > 0).clamp(0, serie.length - 1);
    final prevSel = sel < widget.prev.length ? widget.prev[sel] : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(titulo, style: _titulo())),
            Text('tocá una barra', style: _texto(size: 12, color: AbakoColors.textMuted)),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            _leyenda(AbakoColors.accentGreen, 'Este período'),
            const SizedBox(width: 14),
            _leyenda(AbakoColors.barraPrevia, 'Anterior'),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(color: AbakoColors.textDark, borderRadius: BorderRadius.circular(8)),
          child: Text(
            '${serie[sel].label} · ${fmtPesos(serie[sel].valor)}   antes ${fmtPesos(prevSel)}',
            style: _texto(size: 12, peso: FontWeight.w600, color: AbakoColors.surface),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 130,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < serie.length; i++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _sel = i),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            _barra(i < widget.prev.length ? widget.prev[i] : 0, maxV, AbakoColors.barraPrevia, serie.length),
                            const SizedBox(width: 2),
                            _barra(serie[i].valor, maxV,
                                i == sel ? AbakoColors.panelGreen : AbakoColors.accentGreen, serie.length),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(serie[i].label,
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                            style: _texto(
                                size: 10.5,
                                peso: i == sel ? FontWeight.w700 : FontWeight.w500,
                                color: i == sel ? AbakoColors.textDark : AbakoColors.textMuted)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _barra(double v, double maxV, Color color, int n) {
    final ancho = n <= 5 ? 20.0 : (n <= 8 ? 13.0 : 8.0);
    return Container(
      width: ancho,
      height: maxV == 0 ? 3 : 3 + v / maxV * 96,
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(5), bottom: Radius.circular(2)),
      ),
    );
  }

  Widget _leyenda(Color c, String t) => Row(
        children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 6),
          Text(t, style: _texto(size: 12, color: AbakoColors.textLabel)),
        ],
      );
}

/// Días de la semana × franjas horarias; más oscuro = más vendido.
class _MapaHoras extends StatelessWidget {
  const _MapaHoras({required this.calor});
  final List<List<double>> calor;

  @override
  Widget build(BuildContext context) {
    var max = 0.0;
    var picoF = 0;
    var picoD = 0;
    for (var f = 0; f < calor.length; f++) {
      for (var d = 0; d < 7; d++) {
        if (calor[f][d] > max) {
          max = calor[f][d];
          picoF = f;
          picoD = d;
        }
      }
    }
    final desde = _franjasInicio[picoF];
    final hasta = picoF == _franjasInicio.length - 1 ? 24 : _franjasInicio[picoF + 1];
    const dias = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Cuándo vendés más', style: _titulo()),
        const SizedBox(height: 3),
        Text('Pico: ${_diasSemanaPlural[picoD]} de $desde a $hasta h',
            style: _texto(size: 12.5, color: AbakoColors.textMuted)),
        const SizedBox(height: 12),
        Row(
          children: [
            const SizedBox(width: 38),
            for (final d in dias)
              Expanded(
                child: Center(child: Text(d, style: _texto(size: 11, color: AbakoColors.textMuted))),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (var f = 0; f < calor.length; f++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 38,
                  child: Text('${_franjasInicio[f]} h', style: _texto(size: 11, color: AbakoColors.textMuted)),
                ),
                for (var d = 0; d < 7; d++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Tooltip(
                        message: '${_diasSemana[d]} ${_franjasInicio[f]} h · ${fmtPesos(calor[f][d])}',
                        triggerMode: TooltipTriggerMode.tap,
                        child: Container(
                          height: 26,
                          decoration: BoxDecoration(
                            color: calor[f][d] == 0
                                ? AbakoColors.surfaceMuted
                                : Color.lerp(AbakoColors.statusOkBg, AbakoColors.panelGreen, calor[f][d] / max),
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

enum _Criterio { unidades, pesos, ganancia }

class _MasVendidosMovil extends StatefulWidget {
  const _MasVendidosMovil({required this.ranking});
  final List<_ProductoRanking> ranking;

  @override
  State<_MasVendidosMovil> createState() => _MasVendidosMovilState();
}

class _MasVendidosMovilState extends State<_MasVendidosMovil> {
  _Criterio _criterio = _Criterio.unidades;

  double _valor(_ProductoRanking p) => switch (_criterio) {
        _Criterio.unidades => p.unidades,
        _Criterio.pesos => p.pesos,
        _Criterio.ganancia => p.ganancia,
      };

  String _texto(_ProductoRanking p) => switch (_criterio) {
        _Criterio.unidades => '${_fmtQty(p.unidades)} un.',
        _Criterio.pesos => _fmtCompacto(p.pesos),
        _Criterio.ganancia => _fmtCompacto(p.ganancia),
      };

  @override
  Widget build(BuildContext context) {
    final top = [...widget.ranking]..sort((a, b) => _valor(b).compareTo(_valor(a)));
    final lista = top.take(5).toList();
    final max = lista.isEmpty ? 0.0 : _valor(lista.first);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Más vendidos', style: _titulo()),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: AbakoColors.surfaceMuted, borderRadius: BorderRadius.circular(10)),
          child: Row(
            children: [
              for (final (c, label) in [
                (_Criterio.unidades, 'Unidades'),
                (_Criterio.pesos, 'Pesos'),
                (_Criterio.ganancia, 'Ganancia'),
              ])
                Expanded(
                  child: Material(
                    color: _criterio == c ? AbakoColors.surface : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => setState(() => _criterio = c),
                      child: SizedBox(
                        height: 36,
                        child: Center(
                          child: Text(label,
                              style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: _criterio == c ? AbakoColors.textDark : AbakoColors.textLabel)),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (lista.isEmpty)
          Text('Todavía no hay ventas en este período.', style: GoogleFonts.plusJakartaSans(fontSize: 13, color: AbakoColors.textMuted))
        else
          for (final p in lista)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(color: colorOf(p.nombre), borderRadius: BorderRadius.circular(9)),
                    alignment: Alignment.center,
                    child: Text(monoOf(p.nombre),
                        style: GoogleFonts.bricolageGrotesque(fontWeight: FontWeight.w700, fontSize: 12, color: Colors.white)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(p.nombre,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.plusJakartaSans(
                                      fontSize: 13.5, fontWeight: FontWeight.w600, color: AbakoColors.textDark)),
                            ),
                            const SizedBox(width: 8),
                            Text(_texto(p),
                                style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13, fontWeight: FontWeight.w700, color: AbakoColors.textLabel)),
                          ],
                        ),
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: max <= 0 ? 0 : (_valor(p) / max).clamp(0, 1),
                            minHeight: 5,
                            backgroundColor: AbakoColors.creamOuter,
                            color: AbakoColors.accentGreen,
                          ),
                        ),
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

List<Color> get _coloresMetodo => [
  AbakoColors.panelGreen,
  AbakoColors.chartBarStripe,
  AbakoColors.chartBar,
  Color(0xFFE0A23B),
  Color(0xFF5577A8),
];

/// Métodos de pago en una sola barra dividida (antes: una barra por método).
class _MetodosApilados extends StatelessWidget {
  const _MetodosApilados({required this.items});
  final List<_MetodoTotal> items;

  @override
  Widget build(BuildContext context) {
    final total = items.fold(0.0, (t, i) => t + i.monto);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Cómo te pagan', style: _titulo()),
        const SizedBox(height: 12),
        if (items.isEmpty || total <= 0)
          Text('Todavía no hay pagos en este período.', style: _texto(size: 13, color: AbakoColors.textMuted))
        else ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 12,
              child: Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      flex: (items[i].monto / total * 1000).round().clamp(1, 1000),
                      child: Container(
                        margin: EdgeInsets.only(right: i == items.length - 1 ? 0 : 2),
                        color: _coloresMetodo[i % _coloresMetodo.length],
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                        color: _coloresMetodo[i % _coloresMetodo.length], borderRadius: BorderRadius.circular(3)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(items[i].metodo, style: _texto())),
                  Text(_fmtPct(items[i].monto / total), style: _texto(color: AbakoColors.textMuted)),
                  const SizedBox(width: 10),
                  Text(fmtPesos(items[i].monto), style: _texto(peso: FontWeight.w700)),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Detalle al tocar una tarjeta
// ---------------------------------------------------------------------------

class _DetalleKpi extends StatelessWidget {
  const _DetalleKpi({required this.kpi, required this.datos, required this.extra, required this.rango});
  final _Kpi kpi;
  final _ReportData datos;
  final _ReportExtra extra;
  final _Rango rango;

  @override
  Widget build(BuildContext context) {
    final (String titulo, double actual, double prev, bool invertir, bool esDinero) = switch (kpi) {
      _Kpi.ventas => ('Ventas totales', datos.ventasTotal, datos.ventasTotalPrev, false, true),
      _Kpi.ganancia => ('Ganancia', datos.ganancia, datos.gananciaPrev, false, true),
      _Kpi.tickets => ('Tickets', datos.tickets.toDouble(), datos.ticketsPrev.toDouble(), false, false),
      _Kpi.ticketPromedio => ('Ticket promedio', datos.ticketPromedio, datos.ticketPromedioPrev, false, true),
      _Kpi.devoluciones => ('Devoluciones', datos.devolucionesMonto, datos.devolucionesMontoPrev, true, true),
    };
    String fmt(double x) => esDinero ? fmtPesos(x) : _fmtQty(x);
    final v = _variacion(actual, prev, invertir: invertir);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: AbakoColors.inputBorder, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('$titulo · ${_fmtRango(rango.start, rango.end)}',
                            style: _texto(size: 13, peso: FontWeight.w600, color: AbakoColors.textMuted)),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(fmt(actual),
                              style: GoogleFonts.bricolageGrotesque(
                                  fontWeight: FontWeight.w700, fontSize: 34, height: 1.05, color: AbakoColors.textDark)),
                        ),
                        const SizedBox(height: 6),
                        Text.rich(
                          TextSpan(
                            style: _texto(size: 13, color: AbakoColors.textLabel),
                            children: [
                              TextSpan(
                                  text: v.texto,
                                  style: TextStyle(fontWeight: FontWeight.w700, color: _colorVariacion(v.bueno))),
                              TextSpan(text: '  vs ${_fmtRango(rango.prevStart, rango.prevEnd)} (${fmt(prev)})'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cerrar',
                    onPressed: () => Navigator.pop(context),
                    style: IconButton.styleFrom(
                      backgroundColor: AbakoColors.surfaceMuted,
                      fixedSize: const Size(44, 44),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: Icon(Icons.close, size: 18, color: AbakoColors.textLabel),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              ..._cuerpo(context),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _cuerpo(BuildContext context) {
    switch (kpi) {
      case _Kpi.ganancia:
        final maxCat = extra.gananciaPorCategoria.isEmpty ? 0.0 : extra.gananciaPorCategoria.first.ganancia;
        return [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AbakoColors.cream,
              border: Border.all(color: AbakoColors.cardBorder),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _filaMonto('Vendido (precio de lista)', extra.ventasPrecioLista, negrita: true),
                const SizedBox(height: 8),
                _filaMonto('− Costo de lo vendido', extra.costoVendido, color: AbakoColors.textLabel),
                const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Divider(height: 1)),
                _filaMonto('Ganancia', datos.ganancia, negrita: true, color: AbakoColors.statusOkText),
                const SizedBox(height: 8),
                Text(
                  'Estimada con el precio y el costo actuales de cada producto.'
                  '${extra.productosSinCosto > 0 ? ' ${extra.productosSinCosto} ${extra.productosSinCosto == 1 ? 'producto vendido no tiene' : 'productos vendidos no tienen'} costo cargado: su ganancia sale más alta de lo real.' : ''}',
                  style: _texto(size: 12, color: AbakoColors.textMuted),
                ),
              ],
            ),
          ),
          if (extra.gananciaPorCategoria.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text('Dónde ganás más', style: _titulo(16)),
            const SizedBox(height: 10),
            for (final c in extra.gananciaPorCategoria.take(6))
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(c.categoria, style: _texto(peso: FontWeight.w600))),
                        Text('margen ${_fmtPct(c.margen)} · ', style: _texto(size: 12.5, color: AbakoColors.textMuted)),
                        Text(fmtPesos(c.ganancia), style: _texto(peso: FontWeight.w700)),
                      ],
                    ),
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: maxCat <= 0 ? 0 : (c.ganancia / maxCat).clamp(0, 1),
                        minHeight: 6,
                        backgroundColor: AbakoColors.creamOuter,
                        color: AbakoColors.accentGreen,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ];
      case _Kpi.ventas:
        return [_Tarjeta(child: _MetodosApilados(items: datos.porMetodo))];
      case _Kpi.tickets:
      case _Kpi.ticketPromedio:
        return [
          _filaMonto('Tickets', datos.tickets.toDouble(), esDinero: false),
          const SizedBox(height: 8),
          _filaMonto('Por día', datos.tickets / extra.dias, esDinero: false),
          const SizedBox(height: 8),
          _filaMonto('Productos por ticket', extra.unidadesPorTicket, esDinero: false),
          const SizedBox(height: 8),
          _filaMonto('Ticket promedio', datos.ticketPromedio, negrita: true),
        ];
      case _Kpi.devoluciones:
        return [_Tarjeta(child: _DevolucionesList(items: datos.devoluciones))];
    }
  }

  Widget _filaMonto(String label, double valor,
      {bool negrita = false, Color? color, bool esDinero = true}) {
    final peso = negrita ? FontWeight.w700 : FontWeight.w500;
    final txt = esDinero ? fmtPesos(valor) : valor.toStringAsFixed(valor == valor.roundToDouble() ? 0 : 1).replaceAll('.', ',');
    return Row(
      children: [
        Expanded(child: Text(label, style: _texto(peso: peso, color: color))),
        Text(txt, style: _texto(peso: peso, color: color)),
      ],
    );
  }
}
