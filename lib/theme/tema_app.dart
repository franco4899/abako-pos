import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'abako_colors.dart';

enum ModoTema { automatico, claro, oscuro }

/// Modo claro / oscuro de la app (Franco 2026-11-21: sigue al sistema, con
/// opción en Ajustes para fijarlo).
///
/// Los colores de AbakoColors se leen al construir cada widget, así que al
/// cambiar de modo se repinta TODA la app con `reassembleApplication()`: lo
/// mismo que hace un hot reload, que reconstruye todo sin perder estado (el
/// carrito a medio cargar, la pantalla abierta). Funciona también en release.
class TemaApp extends ChangeNotifier with WidgetsBindingObserver {
  TemaApp._();
  static final instancia = TemaApp._();

  static const _clave = 'modo_tema';
  ModoTema _modo = ModoTema.automatico;
  ModoTema get modo => _modo;

  /// Se llama una vez en main(), antes de runApp.
  Future<void> cargar() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final guardado = prefs.getString(_clave);
      _modo = ModoTema.values.firstWhere((m) => m.name == guardado, orElse: () => ModoTema.automatico);
    } catch (_) {
      _modo = ModoTema.automatico;
    }
    AbakoColors.oscuro = _calcularOscuro();
    WidgetsBinding.instance.addObserver(this);
  }

  Future<void> cambiar(ModoTema nuevo) async {
    if (nuevo == _modo) return;
    _modo = nuevo;
    _aplicar();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_clave, nuevo.name);
    } catch (_) {
      // Si no se puede guardar, igual queda aplicado hasta cerrar la app.
    }
  }

  @override
  void didChangePlatformBrightness() {
    if (_modo == ModoTema.automatico) _aplicar();
  }

  bool _calcularOscuro() => switch (_modo) {
        ModoTema.claro => false,
        ModoTema.oscuro => true,
        ModoTema.automatico => PlatformDispatcher.instance.platformBrightness == Brightness.dark,
      };

  void _aplicar() {
    final oscuro = _calcularOscuro();
    if (oscuro == AbakoColors.oscuro) {
      notifyListeners(); // cambió la opción elegida aunque no el color
      return;
    }
    AbakoColors.oscuro = oscuro;
    notifyListeners();
    WidgetsBinding.instance.reassembleApplication();
  }

  /// Tema de Material (diálogos, calendarios, menús, campos) para el modo actual.
  ThemeData get tema {
    final b = AbakoColors.oscuro ? Brightness.dark : Brightness.light;
    final esquema = ColorScheme.fromSeed(seedColor: Colors.teal, brightness: b).copyWith(
      surface: AbakoColors.surface,
      onSurface: AbakoColors.textDark,
    );
    return ThemeData(
      colorScheme: esquema,
      brightness: b,
      scaffoldBackgroundColor: AbakoColors.creamOuter,
      canvasColor: AbakoColors.surface,
      dividerColor: AbakoColors.inputBorder,
      dialogTheme: DialogThemeData(backgroundColor: AbakoColors.surface),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: AbakoColors.surface),
      popupMenuTheme: PopupMenuThemeData(color: AbakoColors.surface),
    );
  }
}
