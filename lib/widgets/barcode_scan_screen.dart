import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../theme/abako_colors.dart';

/// Lo que devuelve [BarcodeScanScreen.onCode] para mostrar en el cartel de
/// abajo después de cada lectura.
class ResultadoEscaneo {
  const ResultadoEscaneo({required this.ok, required this.mensaje});
  final bool ok;
  final String mensaje;
}

/// Sin [onCode]: lee un código y cierra devolviéndolo (Inventario).
/// Con [onCode]: modo continuo (Vender) — la cámara queda abierta, cada código
/// se pasa a [onCode] y se cierra con "Listo" (revisión UX #5, versión móvil).
class BarcodeScanScreen extends StatefulWidget {
  const BarcodeScanScreen({super.key, this.onCode});

  final ResultadoEscaneo Function(String code)? onCode;

  @override
  State<BarcodeScanScreen> createState() => _BarcodeScanScreenState();
}

class _BarcodeScanScreenState extends State<BarcodeScanScreen> {
  // La cámara detecta el mismo código en muchos frames seguidos: se ignora
  // el mismo código por este tiempo, para que una pasada sume una unidad.
  // Para sumar otra del mismo producto, sacarlo del cuadro y volver a pasarlo.
  static const _esperaMismoCodigo = Duration(milliseconds: 1500);

  bool _handled = false;
  String? _ultimoCodigo;
  DateTime _ultimaLectura = DateTime(2000);
  ResultadoEscaneo? _ultimo;
  int _agregados = 0;

  void _onDetect(BarcodeCapture capture) {
    if (_handled || capture.barcodes.isEmpty) return;
    final code = capture.barcodes.first.rawValue;
    if (code == null || code.isEmpty) return;

    final onCode = widget.onCode;
    if (onCode == null) {
      _handled = true;
      Navigator.of(context).pop(code);
      return;
    }

    final ahora = DateTime.now();
    if (code == _ultimoCodigo && ahora.difference(_ultimaLectura) < _esperaMismoCodigo) {
      _ultimaLectura = ahora;
      return;
    }
    _ultimoCodigo = code;
    _ultimaLectura = ahora;

    final resultado = onCode(code);
    if (resultado.ok) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.heavyImpact();
    }
    setState(() {
      _ultimo = resultado;
      if (resultado.ok) _agregados++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final continuo = widget.onCode != null;
    return Scaffold(
      appBar: AppBar(title: Text(continuo ? 'Escanear productos' : 'Escanear código')),
      body: continuo
          ? Stack(
              children: [
                MobileScanner(onDetect: _onDetect),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 16 + MediaQuery.of(context).padding.bottom,
                  child: _panelContinuo(context),
                ),
              ],
            )
          : MobileScanner(onDetect: _onDetect),
    );
  }

  Widget _panelContinuo(BuildContext context) {
    final ultimo = _ultimo;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ultimo != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: ultimo.ok ? AbakoColors.statusOkBg : AbakoColors.statusAgotadoBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  ultimo.ok ? Icons.check_circle : Icons.error,
                  color: ultimo.ok ? AbakoColors.statusOkText : AbakoColors.statusAgotadoText,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    ultimo.mensaje,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: ultimo.ok ? AbakoColors.statusOkText : AbakoColors.statusAgotadoText,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AbakoColors.accentGreen,
            padding: const EdgeInsets.symmetric(vertical: 15),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            _agregados == 0
                ? 'Listo'
                : 'Listo · $_agregados ${_agregados == 1 ? 'producto' : 'productos'} escaneados',
            style: GoogleFonts.plusJakartaSans(fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
