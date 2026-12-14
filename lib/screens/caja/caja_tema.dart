import 'package:flutter/material.dart';

import '../../theme/abako_colors.dart';
import '../../utils/formato.dart';
import '../historial/historial_comun.dart';

// Caja en el celular (rediseño 2026-12-14, zip "abako_caja"). El diseño venía
// con su propia paleta oscura; acá cada color del diseño apunta al de la app,
// así respeta el modo claro/oscuro y se ve igual que el resto.

class CajaColores {
  CajaColores._();

  static Color get fondo => AbakoColors.creamOuter;
  static Color get superficie => AbakoColors.surface;
  static Color get superficieBaja => AbakoColors.cream;
  static Color get superficie2 => AbakoColors.surfaceMuted;
  static Color get borde => AbakoColors.cardBorder;
  static Color get divisor => AbakoColors.divisor;
  static Color get bordeFuerte => AbakoColors.bordeFuerte;

  static Color get texto => AbakoColors.textDark;
  static Color get textoMedio => AbakoColors.textLabel;
  static Color get textoSuave => AbakoColors.textMuted;
  static Color get textoTenue => AbakoColors.textFaint;

  static Color get acento => AbakoColors.accentGreen;
  static Color get sobreAcento => Colors.white;
  static Color get violeta =>
      AbakoColors.oscuro ? const Color(0xFFA99DFF) : const Color(0xFF6A58D6);
  static Color get coral => AbakoColors.statusAgotadoText;
  static Color get celeste => AbakoColors.infoText;
  static Color get scrim => const Color(0x8A000000);
}

class CajaTexto {
  CajaTexto._();

  static TextStyle display(double size, {FontWeight peso = FontWeight.w600, Color? color}) =>
      txtDisplay(size, weight: peso, color: color);

  static TextStyle cuerpo(double size,
          {FontWeight peso = FontWeight.w600, Color? color, double? alto}) =>
      txtBody(size, weight: peso, color: color).copyWith(height: alto);
}

/// Mismo formato de pesos que el resto de la app ("$ 176.700").
String formatoPesos(num n) => fmtPesos(n);

class BotonPrimario extends StatelessWidget {
  const BotonPrimario({super.key, required this.texto, required this.onPressed, this.alto = 52});

  final String texto;
  final VoidCallback? onPressed;
  final double alto;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: CajaColores.acento,
        foregroundColor: CajaColores.sobreAcento,
        disabledBackgroundColor: CajaColores.acento.withValues(alpha: 0.45),
        disabledForegroundColor: CajaColores.sobreAcento.withValues(alpha: 0.7),
        minimumSize: Size(0, alto),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: CajaTexto.cuerpo(16, peso: FontWeight.w800),
      ),
      child: Text(texto),
    );
  }
}

class BotonSecundario extends StatelessWidget {
  const BotonSecundario({super.key, required this.texto, required this.onPressed, this.icono, this.alto = 52});

  final String texto;
  final VoidCallback? onPressed;
  final IconData? icono;
  final double alto;

  @override
  Widget build(BuildContext context) {
    final estilo = OutlinedButton.styleFrom(
      foregroundColor: CajaColores.texto,
      side: BorderSide(color: CajaColores.bordeFuerte, width: 1.5),
      minimumSize: Size(0, alto),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: CajaTexto.cuerpo(14.5, peso: FontWeight.w700),
    );
    if (icono == null) {
      return OutlinedButton(onPressed: onPressed, style: estilo, child: Text(texto));
    }
    return OutlinedButton.icon(
      onPressed: onPressed,
      style: estilo,
      icon: Icon(icono, size: 17, color: CajaColores.acento),
      label: Text(texto),
    );
  }
}
