import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../utils/denominaciones.dart';
import '../../utils/formato.dart';
import '../caja_page.dart' show gananciaASeparar;
import '../historial/historial_comun.dart';

// Estado de la caja abierta en el celular y de su cierre (rediseño
// 2026-12-14). Los datos vienen de la base a través de CajaPage
// (actualizar()); acá quedan el conteo, los filtros y los cálculos.

/// Los mismos medios con los que se cobra en Punto de venta.
enum MedioPago { efectivo, transferencia, tarjeta }

extension MedioPagoX on MedioPago {
  String get etiqueta => switch (this) {
        MedioPago.efectivo => 'Efectivo',
        MedioPago.transferencia => 'Transferencia',
        MedioPago.tarjeta => 'Tarjeta',
      };

  Color get color => colorMetodo(etiqueta);

  bool get esDigital => this != MedioPago.efectivo;

  /// El "metodo" de pagos_venta → medio. Lo que no es efectivo ni tarjeta
  /// cuenta como transferencia, igual que en el resto de Caja.
  static MedioPago desdeMetodo(String metodo) => switch (metodo) {
        'Efectivo' => MedioPago.efectivo,
        'Tarjeta' => MedioPago.tarjeta,
        _ => MedioPago.transferencia,
      };
}

enum TipoMovimiento { venta, ingreso, egreso, apertura }

/// Una fila de la lista de movimientos de la caja.
class MovCaja {
  const MovCaja({
    required this.id,
    required this.tipo,
    required this.titulo,
    required this.hora,
    required this.medio,
    required this.monto,
  });

  final String id;
  final TipoMovimiento tipo;
  final String titulo;
  final DateTime hora;
  final MedioPago medio;

  /// Con signo: positivo entra, negativo sale.
  final double monto;

  String get horaTexto => fmtHora(hora);
}

enum FiltroMovimientos { todos, efectivo, digital }

class CajaController extends ChangeNotifier {
  CajaController({required this.onRegistrar, required this.onCerrar}) {
    for (final d in denominaciones) {
      _billetes[d] = 0;
    }
  }

  /// Guarda un ingreso/retiro de efectivo y devuelve su id.
  final Future<String> Function(bool ingreso, double monto, String motivo) onRegistrar;

  /// Cierra la caja en la base.
  final Future<void> Function(double esperado, double contado, String? nota, double separada) onCerrar;

  static final denominaciones = [for (final d in denominacionesArs) d.round()];
  static const mediosDigitales = [MedioPago.transferencia, MedioPago.tarjeta];

  // --- Datos de la base ---
  /// "hoy", "ayer" o el día en que se abrió ("Abierta hoy 08:02").
  String turno = '';
  String abiertaPor = '';
  DateTime apertura = DateTime.now();
  double fondoInicial = 0;
  Map<MedioPago, double> _ventas = const {};
  Map<MedioPago, int> cobrosDigitales = const {};
  List<MovCaja> _movimientos = const []; // el más nuevo primero
  double ganancia = 0;
  bool verGanancia = true;

  // --- Pantalla ---
  FiltroMovimientos _filtro = FiltroMovimientos.todos;
  String? _ultimoId;

  // --- Cierre ---
  final Map<int, int> _billetes = {};
  int _monedas = 0;
  final Set<MedioPago> _verificados = {};
  double? _separarElegido; // null = lo sugerido
  String _notaDiferencia = '';
  bool _cerrada = false;

  /// Lo llama CajaPage cada vez que cambian los datos. Una vez cerrada la
  /// caja se ignora: la pantalla de "Caja cerrada" muestra lo que se cerró.
  void actualizar({
    required String turno,
    required String abiertaPor,
    required DateTime apertura,
    required double fondoInicial,
    required Map<MedioPago, double> ventas,
    required Map<MedioPago, int> cobrosDigitales,
    required List<MovCaja> movimientos,
    required double ganancia,
    required bool verGanancia,
  }) {
    if (_cerrada) return;
    this.turno = turno;
    this.abiertaPor = abiertaPor;
    this.apertura = apertura;
    this.fondoInicial = fondoInicial;
    _ventas = ventas;
    this.cobrosDigitales = cobrosDigitales;
    _movimientos = movimientos;
    this.ganancia = ganancia;
    this.verGanancia = verGanancia;
    // Se llama desde build(): avisar después del cuadro para no redibujar
    // en medio de otro dibujo (la hoja del cierre escucha este controller).
    WidgetsBinding.instance.addPostFrameCallback((_) => notifyListeners());
  }

  // ------------------------------------------------------------------ lectura

  Map<MedioPago, double> get ventas => Map.unmodifiable(_ventas);
  double get totalVentas => _ventas.values.fold(0.0, (a, b) => a + b);
  FiltroMovimientos get filtro => _filtro;
  String? get ultimoId => _ultimoId;
  bool get cerrada => _cerrada;

  /// Ingresos menos retiros manuales (siempre en efectivo).
  double get _ajustes => _movimientos
      .where((m) => m.tipo == TipoMovimiento.ingreso || m.tipo == TipoMovimiento.egreso)
      .fold(0.0, (a, m) => a + m.monto);

  /// Lo que debería haber en el cajón.
  double get efectivoEsperado => fondoInicial + (_ventas[MedioPago.efectivo] ?? 0) + _ajustes;

  /// Transferencias + tarjetas.
  double get digital => (_ventas[MedioPago.transferencia] ?? 0) + (_ventas[MedioPago.tarjeta] ?? 0);

  List<MovCaja> get movimientos => switch (_filtro) {
        FiltroMovimientos.todos => List.unmodifiable(_movimientos),
        FiltroMovimientos.efectivo => _movimientos.where((m) => !m.medio.esDigital).toList(),
        FiltroMovimientos.digital => _movimientos.where((m) => m.medio.esDigital).toList(),
      };

  int billetes(int denominacion) => _billetes[denominacion] ?? 0;
  int get monedas => _monedas;
  double get contado => _billetes.entries.fold<double>(_monedas.toDouble(), (a, e) => a + e.key * e.value);
  double get diferencia => contado - efectivoEsperado;

  /// Menos de 50 centavos de diferencia cuenta como exacto.
  bool get coincide => diferencia.abs() < 0.5;
  bool get sinConteo => contado == 0;

  bool esVerificado(MedioPago m) => _verificados.contains(m);
  int get verificados => _verificados.length;

  /// Ganancia a sacar del cajón, con la regla del negocio: lo digital ya
  /// cuenta como ganancia separada y del efectivo sale lo que falta.
  double get separarSugerido => gananciaASeparar(ganancia: ganancia, digital: digital, contado: contado);
  double get separar => (_separarElegido ?? separarSugerido).clamp(0, math.max(contado, 0)).toDouble();
  bool get separarEditado => _separarElegido != null;

  /// Lo que se saca del cajón al cerrar y lo que queda para abrir mañana.
  double get retiro => separar;
  double get fondoManana => contado - separar;
  String get notaDiferencia => _notaDiferencia;

  // ---------------------------------------------------------------- escritura

  void setFiltro(FiltroMovimientos f) {
    _filtro = f;
    _ultimoId = null;
    notifyListeners();
  }

  Future<void> registrarMovimiento({required bool ingreso, required double monto, required String motivo}) async {
    final id = await onRegistrar(ingreso, monto, motivo);
    _ultimoId = id;
    _filtro = FiltroMovimientos.todos;
    notifyListeners();
  }

  void setBilletes(int denominacion, int cantidad) {
    _billetes[denominacion] = math.max(0, cantidad);
    notifyListeners();
  }

  void setMonedas(int v) {
    _monedas = math.max(0, v);
    notifyListeners();
  }

  void vaciarConteo() {
    for (final d in denominaciones) {
      _billetes[d] = 0;
    }
    _monedas = 0;
    notifyListeners();
  }

  void alternarVerificado(MedioPago m) {
    if (!_verificados.remove(m)) _verificados.add(m);
    notifyListeners();
  }

  /// null vuelve a lo sugerido.
  void setSeparar(double? v) {
    _separarElegido = v;
    notifyListeners();
  }

  void setNotaDiferencia(String v) => _notaDiferencia = v;

  Future<void> guardarCierre() {
    final nota = _notaDiferencia.trim();
    return onCerrar(
      efectivoEsperado,
      contado,
      coincide || nota.isEmpty ? null : nota,
      sinConteo ? 0 : separar,
    );
  }

  /// Pasa la pantalla a "Caja cerrada correctamente" (dispara la animación).
  void marcarCerrada() {
    _cerrada = true;
    notifyListeners();
  }

  String get textoResumen {
    final d = diferencia;
    return [
      'Cierre de caja · ${fmtDiaMes(DateTime.now())}',
      'Efectivo contado: ${fmtPesos(contado)} '
          '(${coincide ? 'exacto' : d > 0 ? 'sobran ${fmtPesos(d.abs())}' : 'faltan ${fmtPesos(d.abs())}'})',
      for (final m in mediosDigitales) '${m.etiqueta}: ${fmtPesos(_ventas[m] ?? 0)}',
      'Ganancia separada: ${fmtPesos(retiro)} · Queda en caja: ${fmtPesos(fondoManana)}',
      if (_notaDiferencia.trim().isNotEmpty) 'Nota: ${_notaDiferencia.trim()}',
    ].join('\n');
  }
}

