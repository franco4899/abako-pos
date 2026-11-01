import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;

/// Windows/Linux/macOS: teclado físico y lector de códigos USB. Ahí se usan
/// el foco permanente en el buscador de Vender y los atajos de teclado
/// (revisión UX #5 y #8); en móvil no se activan.
final bool esEscritorio =
    !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
