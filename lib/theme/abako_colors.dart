import 'package:flutter/material.dart';

/// Paleta del diseño "Abako" (claude.ai/design, compartido 2026-07-28), con
/// modo oscuro (mockup 2026-11-21, https://claude.ai/artifact/JndXtAejEnULojgHPnScNA).
///
/// Los colores ya no son `const`: cada uno devuelve el valor del modo actual.
/// El modo lo cambia `TemaApp` (lib/theme/tema_app.dart), que después repinta
/// toda la app sin perder estado.
class AbakoColors {
  AbakoColors._();

  static bool oscuro = false;
  static Color _c(int claro, int noche) => Color(oscuro ? noche : claro);

  // Marca: el verde de los paneles es el mismo en los dos modos.
  static Color get panelGreen => _c(0xFF1C5238, 0xFF1C5238);
  static Color get accentGreen => _c(0xFF1B9C5A, 0xFF1B9C5A);
  static Color get accentGreenHover => _c(0xFF17854D, 0xFF22A865);
  static Color get logoGreen => _c(0xFF27C26C, 0xFF27C26C);

  static Color get cream => _c(0xFFFBFAF7, 0xFF1E2622);
  static Color get creamOuter => _c(0xFFE9E7DF, 0xFF121715); // fondo de la app
  static Color get creamText => _c(0xFFF4F1E8, 0xFFF4F1E8); // texto sobre verde

  static Color get textDark => _c(0xFF1A2620, 0xFFECEFEA);
  static Color get textLabel => _c(0xFF3A463F, 0xFFC3CCC6);
  static Color get textMuted => _c(0xFF6B7A72, 0xFF9AA8A0);
  static Color get textFaint => _c(0xFF8A877C, 0xFF8E9A93);

  static Color get inputBorder => _c(0xFFE3E0D8, 0xFF2E3833);
  static Color get placeholder => _c(0xFFA6AFA9, 0xFF6F7B74);

  // Rediseño de Inicio (2026-11-01).
  static Color get surfaceMuted => _c(0xFFF3F1EB, 0xFF232C27); // chips, fondos de íconos
  static Color get onPanelMuted => _c(0xFFBFD8C9, 0xFFBFD8C9); // texto secundario sobre panelGreen
  static Color get chartBar => _c(0xFFA9D9BE, 0xFF2E6B4B); // barras de días ya cerrados
  static Color get chartBarStripe => _c(0xFF2FB46F, 0xFF2FB46F); // rayado del día en curso

  static Color get statusOkBg => _c(0xFFE6F5EC, 0xFF173826);
  static Color get statusOkText => _c(0xFF147A45, 0xFF6FD39B);
  static Color get statusBajoBg => _c(0xFFFBEFD6, 0xFF3A2E12);
  static Color get statusBajoText => _c(0xFFB07A12, 0xFFE8B85C);
  static Color get statusBajoDot => _c(0xFFE0A23B, 0xFFE0A23B);
  static Color get statusAgotadoBg => _c(0xFFFBECEA, 0xFF3D1E1B);
  static Color get statusAgotadoText => _c(0xFFB0453B, 0xFFF09A90);
  static Color get statusAgotadoDot => _c(0xFFC0453B, 0xFFE0675C);

  // Modo oscuro (2026-11-21): lo que antes estaba escrito a mano.
  static Color get surface => _c(0xFFFFFFFF, 0xFF1A211D); // tarjetas, barras (antes Colors.white)
  static Color get campo => _c(0xFFFFFFFF, 0xFF232C27); // relleno de campos de texto
  static Color get cardBorder => _c(0xFFECEAE3, 0xFF2A332E); // borde de tarjetas
  static Color get divisor => _c(0xFFF0EEE8, 0xFF262F2A); // líneas divisorias suaves
  static Color get bordeFuerte => _c(0xFFD6D2C7, 0xFF3A453F);
  static Color get verdeSuave => _c(0xFFDCEBE2, 0xFF1D3A2A);
  static Color get infoBg => _c(0xFFE3EFF5, 0xFF16303B); // avisos informativos (azul)
  static Color get infoText => _c(0xFF24566D, 0xFF8EC3DA);
  static Color get barraPrevia => _c(0xFFC9D3CD, 0xFF3A4540); // período anterior en gráficos

  /// Paleta para los íconos-avatar de producto (iniciales sobre color), tal
  /// cual el diseño Abako. Igual en los dos modos (texto blanco encima).
  static const productAvatarPalette = [
    Color(0xFFC0453B),
    Color(0xFF4F93B0),
    Color(0xFF4FA877),
    Color(0xFF8A5A3C),
    Color(0xFFE0A23B),
    Color(0xFFC98A4B),
    Color(0xFFD9702A),
    Color(0xFF5A8FB0),
    Color(0xFFC9A24B),
    Color(0xFFA89A66),
    Color(0xFF7A5A4B),
    Color(0xFFB58A3C),
    Color(0xFFCE7C96),
    Color(0xFF4FA0A8),
    Color(0xFF6FA877),
    Color(0xFF5577A8),
  ];
}
