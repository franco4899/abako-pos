import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/abako_colors.dart';

const _grupos = <(String, List<(String, String)>)>[
  ('En toda la app', [
    ('Ctrl + 1 … 7', 'Ir a Inicio, Punto de venta, Caja, Inventario, Reportes, Clientes, Ajustes'),
    ('F1', 'Ver esta lista'),
  ]),
  ('Punto de venta', [
    ('F2  ·  Ctrl + F', 'Ir al buscador'),
    ('Esc', 'Borrar la búsqueda y volver al buscador'),
    ('+  /  −  (teclado numérico)', 'Sumar o restar una unidad al último producto del ticket'),
    ('Supr', 'Quitar el último producto del ticket'),
    ('Alt + E  /  T  /  R', 'Pagar con Efectivo, Tarjeta o Transferencia'),
    ('F12  ·  Ctrl + Enter', 'Cobrar (sin método elegido, arranca con Efectivo)'),
    ('Enter en Recibido o Monto', 'Cobrar'),
  ]),
  ('Inventario', [
    ('Ctrl + N', 'Agregar producto'),
  ]),
];

/// Lista de atajos de teclado de escritorio (revisión UX #8).
Future<void> mostrarAtajos(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      backgroundColor: AbakoColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(26, 24, 26, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Atajos de teclado',
                style: GoogleFonts.bricolageGrotesque(
                  fontWeight: FontWeight.w600,
                  fontSize: 22,
                  color: AbakoColors.textDark,
                ),
              ),
              for (final (titulo, atajos) in _grupos) ...[
                const SizedBox(height: 18),
                Text(
                  titulo,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AbakoColors.textLabel,
                  ),
                ),
                const SizedBox(height: 6),
                for (final (tecla, accion) in atajos)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 190,
                          child: Text(
                            tecla,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AbakoColors.accentGreenHover,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            accion,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              color: AbakoColors.textDark,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cerrar'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
