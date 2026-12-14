import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/abako_colors.dart';

/// Estilos y formatos que comparten las piezas del historial de ventas
/// (lista, ticket al costado y ficha de movimientos de un producto).

const diasSemana = [
  'lunes',
  'martes',
  'miércoles',
  'jueves',
  'viernes',
  'sábado',
  'domingo',
];
const diasCortos = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];

String _dos(int n) => n.toString().padLeft(2, '0');

String fmtCant(double n) =>
    n == n.roundToDouble() ? n.round().toString() : n.toStringAsFixed(2);

/// 13:24
String fmtHora(DateTime d) => '${_dos(d.hour)}:${_dos(d.minute)}';

/// 31/10 (con el año si no es el actual: 31/10/25)
String fmtDiaMes(DateTime d) {
  final base = '${_dos(d.day)}/${_dos(d.month)}';
  return d.year == DateTime.now().year ? base : '$base/${_dos(d.year % 100)}';
}

/// Sáb. 31/10
String fmtDiaCorto(DateTime d) {
  final dia = diasCortos[d.weekday - 1];
  return '${dia[0].toUpperCase()}${dia.substring(1)}. ${fmtDiaMes(d)}';
}

DateTime soloDia(DateTime d, [int sumarDias = 0]) =>
    DateTime(d.year, d.month, d.day + sumarDias);

bool mismoDia(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

bool asBool(dynamic v) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  final s = '$v'.toLowerCase();
  return s == 'true' || s == '1' || s == 't';
}

double? aDouble(dynamic v) =>
    v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));

const _conAcento = 'áàäâéèëêíìïîóòöôúùüûñ';
const _sinAcento = 'aaaaeeeeiiiioooouuuun';

/// Minúsculas y sin acentos, para buscar "panal" y encontrar "Pañales".
String normalizar(String s) {
  final buf = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = _conAcento.indexOf(ch);
    buf.write(i >= 0 ? _sinAcento[i] : ch);
  }
  return buf.toString();
}

Color colorMetodo(String metodo) => switch (metodo) {
  'Efectivo' => AbakoColors.accentGreen,
  'Transferencia' => const Color(0xFF4F93B0),
  'Tarjeta' => AbakoColors.statusBajoText,
  _ => AbakoColors.textMuted,
};

IconData iconoMetodo(String metodo) => switch (metodo) {
  'Efectivo' => Icons.payments_outlined,
  'Tarjeta' => Icons.credit_card,
  'Transferencia' => Icons.account_balance_outlined,
  _ => Icons.call_split_rounded,
};

TextStyle txtDisplay(
  double size, {
  FontWeight weight = FontWeight.w700,
  Color? color,
}) => GoogleFonts.bricolageGrotesque(
  fontWeight: weight,
  fontSize: size,
  color: color ?? AbakoColors.textDark,
  fontFeatures: const [FontFeature.tabularFigures()],
);

TextStyle txtBody(
  double size, {
  FontWeight weight = FontWeight.w500,
  Color? color,
}) => GoogleFonts.plusJakartaSans(
  fontSize: size,
  fontWeight: weight,
  color: color ?? AbakoColors.textDark,
);

TextStyle txtEyebrow({Color? color}) =>
    GoogleFonts.plusJakartaSans(
      fontSize: 11.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.7,
      color: color ?? AbakoColors.textLabel,
    );

/// Tarjeta blanca de las pantallas rediseñadas.
class TarjetaHist extends StatelessWidget {
  const TarjetaHist({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: AbakoColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: child,
    );
  }
}

/// Chip de filtro (período, medio de pago, tipo de movimiento).
class ChipFiltro extends StatelessWidget {
  const ChipFiltro({
    super.key,
    required this.label,
    required this.activo,
    required this.onTap,
    this.icono,
  });
  final String label;
  final bool activo;
  final VoidCallback onTap;
  final IconData? icono;

  @override
  Widget build(BuildContext context) {
    final color = activo ? AbakoColors.statusOkText : AbakoColors.textLabel;
    return Semantics(
      selected: activo,
      button: true,
      child: Material(
        color: activo ? AbakoColors.statusOkBg : AbakoColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: activo ? AbakoColors.accentGreen : AbakoColors.inputBorder,
            width: 1.5,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icono != null) ...[
                  Icon(icono, size: 16, color: color),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: txtBody(13.5, weight: FontWeight.w600, color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Estado de una venta como etiqueta chica (Completada / Revisada / ...).
class EstadoVentaBadge extends StatelessWidget {
  const EstadoVentaBadge({super.key, required this.estado});
  final String estado;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, label) = switch (estado) {
      'revisada' => (
        AbakoColors.statusOkBg,
        AbakoColors.statusOkText,
        'Revisada',
      ),
      'pendiente_revision' => (
        AbakoColors.statusAgotadoBg,
        AbakoColors.statusAgotadoText,
        'Pendiente de revisión',
      ),
      'anulada' => (AbakoColors.surfaceMuted, AbakoColors.textLabel, 'Anulada'),
      _ => (AbakoColors.statusOkBg, AbakoColors.statusOkText, 'Completada'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: txtBody(12.5, weight: FontWeight.w700, color: fg),
      ),
    );
  }
}
