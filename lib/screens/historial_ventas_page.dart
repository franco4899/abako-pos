import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/abako_colors.dart';
import 'historial/historial_vista.dart';

/// Buscador/lista de TODO el historial de ventas — a diferencia de "Últimas
/// ventas" en Inicio o el historial dentro del detalle de un Cliente (solo
/// sus compras), acá se puede encontrar cualquier ticket viejo y ver los
/// movimientos de stock de un producto. El contenido está en
/// historial/historial_vista.dart.
class HistorialVentasPage extends StatelessWidget {
  const HistorialVentasPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AbakoColors.creamOuter,
      appBar: AppBar(
        backgroundColor: AbakoColors.panelGreen,
        foregroundColor: AbakoColors.creamText,
        elevation: 0,
        title: Text('Historial de ventas',
            style: GoogleFonts.bricolageGrotesque(fontWeight: FontWeight.w600, fontSize: 17, color: AbakoColors.creamText)),
      ),
      body: const HistorialVista(),
    );
  }
}
