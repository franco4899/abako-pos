import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/common.dart' hide Row;
import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:uuid/uuid.dart';

import '../db.dart';
import '../theme/abako_colors.dart';
import '../utils/app_snackbar.dart';
import '../utils/denominaciones.dart';
import '../utils/formato.dart';
import '../utils/money_input.dart';
import '../utils/plataforma.dart';
import 'caja/caja_controller.dart';
import 'caja/caja_movil.dart';
import 'historial/historial_comun.dart';

const _uuid = Uuid();

/// Mismo valor que usa Inicio: ocultar la ganancia en una pantalla la oculta
/// en la otra.
const _prefVerGanancia = 'inicio_ver_ganancia';

String _fmtFechaHora(DateTime d) => '${fmtDiaMes(d)} ${fmtHora(d)}';

/// Diferencia de un cierre (contado - esperado), con el mismo texto y color
/// en toda la pantalla: antes "Sobra" salía en rojo en algunos lugares y se
/// confundía con un faltante.
bool _coincide(double diferencia) => diferencia.abs() < 0.5;

String _textoDiferencia(double diferencia) => _coincide(diferencia)
    ? 'Exacto'
    : '${diferencia < 0 ? 'Falta' : 'Sobra'} ${fmtPesos(diferencia.abs())}';

Color _colorDiferencia(double diferencia) => _coincide(diferencia)
    ? AbakoColors.statusOkText
    : (diferencia < 0
          ? AbakoColors.statusAgotadoText
          : AbakoColors.statusBajoText);

Color _fondoDiferencia(double diferencia) => _coincide(diferencia)
    ? AbakoColors.statusOkBg
    : (diferencia < 0 ? AbakoColors.statusAgotadoBg : AbakoColors.statusBajoBg);

/// "marialourdes1578@gmail.com" → "marialourdes1578"
String _usuarioCorto(String? email) =>
    email == null ? '—' : email.split('@').first;

const cajasQuery = '''
  SELECT id, deposito_id, monto_apertura, abierta_por, cerrada_en,
         monto_cierre_esperado, monto_cierre_real, diferencia, cerrada_por,
         estado, notas, creado_en
  FROM cajas
''';
const _movimientosCajaQuery =
    'SELECT id, caja_id, tipo, monto, motivo, creado_por, creado_en FROM movimientos_caja';

// Lo cobrado por método en cada caja (las ventas anuladas no cuentan). Las
// fechas se comparan como texto: todas empiezan con "AAAA-MM-DDTHH:MM:SS".
const _qPagosPorCaja = '''
  SELECT c.id AS caja_id, p.metodo, SUM(CAST(p.monto AS REAL)) AS total
  FROM cajas c
  JOIN pagos_venta p ON p.creado_en >= c.creado_en
       AND (c.cerrada_en IS NULL OR p.creado_en < c.cerrada_en)
  JOIN ventas v ON v.id = p.venta_id AND v.estado <> 'anulada'
  GROUP BY c.id, p.metodo
''';

// Ganancia y cantidad de ventas de cada caja. Igual criterio que el resto de
// la app: se valoriza con el precio/costo ACTUAL del producto, no hay costo
// histórico por línea.
const _qGananciaPorCaja = '''
  SELECT c.id AS caja_id,
         SUM(-CAST(m.cantidad AS REAL) *
             (COALESCE(CAST(pr.precio AS REAL), 0) - COALESCE(CAST(pr.costo AS REAL), 0))) AS ganancia,
         COUNT(DISTINCT m.venta_id) AS ventas
  FROM cajas c
  JOIN movimientos_stock m ON m.motivo = 'venta' AND m.creado_en >= c.creado_en
       AND (c.cerrada_en IS NULL OR m.creado_en < c.cerrada_en)
  JOIN ventas v ON v.id = m.venta_id AND v.estado <> 'anulada'
  JOIN productos pr ON pr.id = m.producto_id
  GROUP BY c.id
''';

// Cobros de la caja abierta, con qué se vendió: los de tarjeta/transferencia
// para controlarlos contra Mercado Pago o el banco antes de cerrar, y todos
// para la lista de movimientos del celular.
const _qCobros = '''
  SELECT p.id, p.metodo, p.monto, p.creado_en,
         (SELECT group_concat(pr.nombre ||
                   CASE WHEN -CAST(m.cantidad AS REAL) > 1
                        THEN ' ×' || CAST(-CAST(m.cantidad AS REAL) AS INTEGER)
                        ELSE '' END, ', ')
            FROM movimientos_stock m JOIN productos pr ON pr.id = m.producto_id
           WHERE m.venta_id = p.venta_id AND m.motivo = 'venta') AS detalle
  FROM pagos_venta p
  JOIN ventas v ON v.id = p.venta_id AND v.estado <> 'anulada'
  WHERE p.creado_en >= ?
  ORDER BY p.creado_en
''';

/// Marca que se antepone a la nota de una caja abierta/cerrada por error, para
/// que no cuente en la diferencia acumulada (sin cambiar la base).
const _marcaCierreError = '[Cierre por error]';

/// Una caja registradora (apertura/cierre diario). No es append-only como
/// movimientos_stock/pagos_venta: esta fila se actualiza al cerrar.
class Caja {
  Caja({
    required this.id,
    required this.depositoId,
    required this.montoApertura,
    required this.abiertaPor,
    required this.cerradaEn,
    required this.montoCierreEsperado,
    required this.montoCierreReal,
    required this.diferencia,
    required this.cerradaPor,
    required this.estado,
    required this.notas,
    required this.creadoEn,
    required this.creadoEnIso,
  });

  final String id;
  final String depositoId;
  final double montoApertura;
  final String? abiertaPor;
  final DateTime? cerradaEn;
  final double? montoCierreEsperado;
  final double? montoCierreReal;
  final double? diferencia;
  final String? cerradaPor;
  final String estado;
  // Por qué hubo diferencia al cerrar (opcional, se pide en el diálogo de
  // cierre cuando no da exacto), y la marca de cierre por error.
  final String? notas;
  final DateTime creadoEn;
  // creado_en tal cual está guardado, para filtrar en SQL.
  final String creadoEnIso;

  bool get abierta => estado == 'abierta';

  bool get esCierreError => notas?.startsWith(_marcaCierreError) ?? false;

  /// La nota sin la marca de cierre por error.
  String? get notaVisible {
    final n = esCierreError
        ? notas!.substring(_marcaCierreError.length).trim()
        : notas?.trim();
    return n == null || n.isEmpty ? null : n;
  }

  static Caja fromRow(dynamic row) => Caja(
    id: row['id'] as String,
    depositoId: row['deposito_id'] as String,
    montoApertura: double.tryParse('${row['monto_apertura']}') ?? 0,
    abiertaPor: row['abierta_por'] as String?,
    cerradaEn: row['cerrada_en'] == null
        ? null
        : fechaLocal(row['cerrada_en'] as String),
    montoCierreEsperado: aDouble(row['monto_cierre_esperado']),
    montoCierreReal: aDouble(row['monto_cierre_real']),
    diferencia: aDouble(row['diferencia']),
    cerradaPor: row['cerrada_por'] as String?,
    estado: row['estado'] as String,
    notas: row['notas'] as String?,
    creadoEn: fechaLocal(row['creado_en'] as String),
    creadoEnIso: row['creado_en'] as String,
  );
}

/// Un retiro o ingreso manual de efectivo de una caja puntual (append-only,
/// igual que movimientos_stock/pagos_venta: si se cargó mal se compensa con
/// otro movimiento, no se corrige el original). Siempre es en efectivo — no
/// tiene sentido "retirar" una venta con tarjeta/transferencia de la caja
/// física.
class MovimientoCaja {
  MovimientoCaja({
    required this.id,
    required this.cajaId,
    required this.tipo,
    required this.monto,
    required this.motivo,
    required this.creadoPor,
    required this.creadoEn,
  });

  final String id;
  final String cajaId;
  final String tipo; // 'ingreso' | 'retiro'
  final double monto;
  final String? motivo;
  final String? creadoPor;
  final DateTime creadoEn;

  bool get esIngreso => tipo == 'ingreso';

  static MovimientoCaja fromRow(dynamic row) => MovimientoCaja(
    id: row['id'] as String,
    cajaId: row['caja_id'] as String,
    tipo: row['tipo'] as String,
    monto: double.tryParse('${row['monto']}') ?? 0,
    motivo: row['motivo'] as String?,
    creadoPor: row['creado_por'] as String?,
    creadoEn: fechaLocal(row['creado_en'] as String),
  );
}

/// Lo cobrado y ganado en una caja.
class _TotalesCaja {
  double efectivo = 0;
  double transferencia = 0;
  double tarjeta = 0;
  double ganancia = 0;
  int ventas = 0;

  double get digital => transferencia + tarjeta;
  double get vendido => efectivo + digital;
}

class _CobroDigital {
  _CobroDigital({
    required this.id,
    required this.metodo,
    required this.monto,
    required this.fecha,
    required this.detalle,
  });
  final String id;
  final String metodo;
  final double monto;
  final DateTime fecha;
  final String detalle;
}

/// La caja actualmente abierta (0 o 1 en todo momento — abrir una nueva caja
/// se bloquea mientras haya una abierta, sea de hoy o de un día anterior sin
/// cerrar). Usado tanto acá como en Inicio (banner) y Punto de Venta (bloqueo).
Caja? cajaAbiertaDe(List<Caja> cajas) =>
    cajas.where((c) => c.abierta).firstOrNull;

/// Motivo del retiro que se registra al cerrar cuando se separa la ganancia
/// del día. Se reconoce por este texto para sugerir la próxima apertura.
const motivoGananciaSeparada = 'Ganancia separada';

/// Cuánto de la ganancia del día hay que sacar del cajón. Así lo maneja el
/// negocio: lo que entró por tarjeta/transferencia ya cuenta como ganancia
/// separada, y del efectivo solo se saca lo que falta para completarla.
/// Ej. ganancia $40.000 con $50.000 digitales → no se saca nada; ganancia
/// $70.000 con $50.000 digitales → se sacan $20.000.
double gananciaASeparar({
  required double ganancia,
  required double digital,
  required double contado,
}) => (ganancia - digital).clamp(0, contado < 0 ? 0 : contado).toDouble();

double _gananciaSeparadaDe(List<MovimientoCaja> movimientos) => movimientos
    .where((m) => !m.esIngreso && m.motivo == motivoGananciaSeparada)
    .fold(0.0, (t, m) => t + m.monto);

/// Parsea "HH:mm" (formato libre usado en Ajustes → Datos de la tienda) y
/// dice si la hora actual ya pasó ese horario. Devuelve false si el campo
/// está vacío o no matchea el formato — no rompe si Franco dejó texto libre.
bool horaActualPaso(String? horaHHmm, DateTime ahora) {
  if (horaHHmm == null) return false;
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(horaHHmm.trim());
  if (m == null) return false;
  final h = int.tryParse(m.group(1)!);
  final min = int.tryParse(m.group(2)!);
  if (h == null || min == null) return false;
  final limite = DateTime(ahora.year, ahora.month, ahora.day, h, min);
  return !ahora.isBefore(limite);
}

class CajaPage extends StatefulWidget {
  const CajaPage({super.key});

  @override
  State<CajaPage> createState() => _CajaPageState();
}

class _CajaPageState extends State<CajaPage> {
  String? _depositoId;
  List<Caja>? _cajas;
  Map<String, List<MovimientoCaja>> _movsPorCaja = const {};
  Map<String, _TotalesCaja> _totales = const {};
  ResultSet? _pagosRows;
  ResultSet? _gananciaRows;
  List<_CobroDigital> _digitales = const [];
  String? _digitalesDesde;
  bool _verGanancia = true;

  final _subs = <StreamSubscription<ResultSet>>[];
  StreamSubscription<ResultSet>? _subDigitales;

  @override
  void initState() {
    super.initState();
    _loadDepositoId();
    _cargarPreferencias();
    _subs.addAll([
      db.watch(cajasQuery).listen((rows) {
        final cajas = rows.map(Caja.fromRow).toList()
          ..sort((a, b) => b.creadoEn.compareTo(a.creadoEn));
        setState(() => _cajas = cajas);
        _seguirDigitales(cajaAbiertaDe(cajas));
      }),
      db.watch(_movimientosCajaQuery).listen((rows) {
        final movs = rows.map(MovimientoCaja.fromRow).toList()
          ..sort((a, b) => b.creadoEn.compareTo(a.creadoEn));
        final porCaja = <String, List<MovimientoCaja>>{};
        for (final m in movs) {
          (porCaja[m.cajaId] ??= []).add(m);
        }
        setState(() => _movsPorCaja = porCaja);
      }),
      db.watch(_qPagosPorCaja).listen((rows) {
        _pagosRows = rows;
        _armarTotales();
      }),
      db.watch(_qGananciaPorCaja).listen((rows) {
        _gananciaRows = rows;
        _armarTotales();
      }),
    ]);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _subDigitales?.cancel();
    super.dispose();
  }

  void _armarTotales() {
    final totales = <String, _TotalesCaja>{};
    for (final r in _pagosRows ?? const <Map<String, dynamic>>[]) {
      final t = totales[r['caja_id'] as String] ??= _TotalesCaja();
      final monto = aDouble(r['total']) ?? 0;
      switch (r['metodo']) {
        case 'Efectivo':
          t.efectivo += monto;
        case 'Tarjeta':
          t.tarjeta += monto;
        default:
          t.transferencia += monto;
      }
    }
    for (final r in _gananciaRows ?? const <Map<String, dynamic>>[]) {
      final t = totales[r['caja_id'] as String] ??= _TotalesCaja();
      t.ganancia = aDouble(r['ganancia']) ?? 0;
      t.ventas = (r['ventas'] as num?)?.toInt() ?? 0;
    }
    setState(() => _totales = totales);
  }

  /// La lista de cobros digitales depende de cuándo se abrió la caja: se
  /// vuelve a suscribir cuando cambia la caja abierta.
  void _seguirDigitales(Caja? abierta) {
    final desde = abierta?.creadoEnIso;
    if (desde == _digitalesDesde) return;
    _digitalesDesde = desde;
    _subDigitales?.cancel();
    _subDigitales = null;
    if (desde == null) {
      setState(() => _digitales = const []);
      return;
    }
    _subDigitales = db.watch(_qCobros, parameters: [desde]).listen((rows) {
      setState(
        () => _digitales = [
          for (final r in rows)
            _CobroDigital(
              id: r['id'] as String,
              metodo: r['metodo'] as String,
              monto: aDouble(r['monto']) ?? 0,
              fecha: fechaLocal(r['creado_en'] as String),
              detalle: (r['detalle'] as String?) ?? '',
            ),
        ],
      );
    });
  }

  Future<void> _cargarPreferencias() async {
    final prefs = await SharedPreferences.getInstance();
    final ver = prefs.getBool(_prefVerGanancia);
    if (mounted && ver != null) setState(() => _verGanancia = ver);
  }

  void _toggleGanancia() {
    setState(() => _verGanancia = !_verGanancia);
    final ver = _verGanancia;
    SharedPreferences.getInstance().then(
      (p) => p.setBool(_prefVerGanancia, ver),
    );
  }

  Future<void> _loadDepositoId() async {
    final rows = await db.getAll(
      'SELECT id FROM depositos ORDER BY creado_en LIMIT 1',
    );
    if (mounted && rows.isNotEmpty) {
      setState(() => _depositoId = rows.first['id'] as String);
    }
  }

  String? get _usuarioActual =>
      sb.Supabase.instance.client.auth.currentUser?.email;

  Future<void> _abrirCaja(double montoApertura) async {
    final depositoId = _depositoId;
    if (depositoId == null) return;
    await db.execute(
      '''INSERT INTO cajas (id, deposito_id, monto_apertura, abierta_por, estado, creado_en)
         VALUES (?, ?, ?, ?, 'abierta', ?)''',
      [
        _uuid.v4(),
        depositoId,
        montoApertura,
        _usuarioActual,
        DateTime.now().toIso8601String(),
      ],
    );
  }

  Future<void> _cerrarCaja(
    Caja caja,
    double montoEsperado,
    double montoReal,
    String? nota,
    double gananciaSeparada,
  ) async {
    final diferencia = montoReal - montoEsperado;
    final ahora = DateTime.now().toIso8601String();
    await db.writeTransaction((tx) async {
      await tx.execute(
        '''UPDATE cajas
           SET cerrada_en=?, monto_cierre_esperado=?, monto_cierre_real=?, diferencia=?, cerrada_por=?, notas=?, estado='cerrada'
           WHERE id=?''',
        [
          ahora,
          montoEsperado,
          montoReal,
          diferencia,
          _usuarioActual,
          nota,
          caja.id,
        ],
      );
      // La ganancia que se saca del cajón queda como un retiro de la caja
      // que se cierra, registrado después del conteo: no cambia el esperado
      // ni la diferencia (ya guardados) y la próxima apertura se sugiere con
      // lo que quedó.
      if (gananciaSeparada > 0) {
        await tx.execute(
          '''INSERT INTO movimientos_caja (id, caja_id, tipo, monto, motivo, creado_por, creado_en)
             VALUES (?, ?, 'retiro', ?, ?, ?, ?)''',
          [
            _uuid.v4(),
            caja.id,
            gananciaSeparada,
            motivoGananciaSeparada,
            _usuarioActual,
            ahora,
          ],
        );
      }
    });
  }

  Future<String> _registrarMovimientoCaja(
    String cajaId,
    String tipo,
    double monto,
    String? motivo,
  ) async {
    final id = _uuid.v4();
    await db.execute(
      '''INSERT INTO movimientos_caja (id, caja_id, tipo, monto, motivo, creado_por, creado_en)
         VALUES (?, ?, ?, ?, ?, ?, ?)''',
      [
        id,
        cajaId,
        tipo,
        monto,
        motivo,
        _usuarioActual,
        DateTime.now().toIso8601String(),
      ],
    );
    return id;
  }

  /// Marca (o desmarca) una caja cerrada como "cierre por error" en su nota,
  /// para que no cuente en la diferencia acumulada.
  Future<void> _marcarCierreError(Caja caja) async {
    final nota = caja.notaVisible;
    final nuevas = caja.esCierreError
        ? nota
        : [_marcaCierreError, ?nota].join(' ');
    await db.execute('UPDATE cajas SET notas = ? WHERE id = ?', [
      nuevas,
      caja.id,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final cajas = _cajas;
    if (cajas == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final abiertas = cajas.where((c) => c.abierta).toList();
    final historial = cajas.where((c) => !c.abierta).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final ancho = constraints.maxWidth;
        final pie = _HistorialCajas(
          historial: historial,
          totales: _totales,
          movsPorCaja: _movsPorCaja,
          onMarcarError: _marcarCierreError,
        );

        if (abiertas.isEmpty) {
          // Sugerencia de monto de apertura: el cierre real de la última
          // caja cerrada (historial ya viene ordenado más reciente primero)
          // menos la ganancia que se separó al cerrarla — evita reescribir a
          // mano un número que ya se contó ayer.
          final ultima = historial.firstOrNull;
          final separadaUltima = ultima == null
              ? 0.0
              : _gananciaSeparadaDe(_movsPorCaja[ultima.id] ?? const []);
          final sugerido = ultima?.montoCierreReal == null
              ? null
              : (ultima!.montoCierreReal! - separadaUltima)
                    .clamp(0, double.infinity)
                    .toDouble();
          final gutter = ancho >= 700 ? 32.0 : 16.0;
          return SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(gutter, 24, gutter, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Caja', style: txtDisplay(26, weight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(
                    'No hay una caja abierta',
                    style: txtBody(13.5, color: AbakoColors.textMuted),
                  ),
                  const SizedBox(height: 18),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: _AbrirCajaCard(
                      onAbrir: _abrirCaja,
                      sugerido: sugerido,
                      gananciaSeparada: separadaUltima,
                    ),
                  ),
                  const SizedBox(height: 18),
                  pie,
                ],
              ),
            ),
          );
        }

        final caja = abiertas.first;
        return _CajaAbiertaVista(
          key: ValueKey(caja.id),
          caja: caja,
          cajasAbiertas: abiertas.length,
          totales: _totales[caja.id] ?? _TotalesCaja(),
          movimientos: _movsPorCaja[caja.id] ?? const [],
          digitales: _digitales,
          verGanancia: _verGanancia,
          onToggleGanancia: _toggleGanancia,
          ancho: ancho,
          onCerrar: (esperado, real, nota, separada) =>
              _cerrarCaja(caja, esperado, real, nota, separada),
          onRegistrarMovimiento: (tipo, monto, motivo) =>
              _registrarMovimientoCaja(caja.id, tipo, monto, motivo),
          pie: pie,
        );
      },
    );
  }
}

/// La caja abierta: lo vendido arriba, el cajón y lo digital a la izquierda
/// y el conteo con el cierre a la derecha (en el celular, todo en una columna
/// con una barra fija abajo para cerrar).
class _CajaAbiertaVista extends StatefulWidget {
  const _CajaAbiertaVista({
    super.key,
    required this.caja,
    required this.cajasAbiertas,
    required this.totales,
    required this.movimientos,
    required this.digitales,
    required this.verGanancia,
    required this.onToggleGanancia,
    required this.ancho,
    required this.onCerrar,
    required this.onRegistrarMovimiento,
    required this.pie,
  });
  final Caja caja;
  final int cajasAbiertas;
  final _TotalesCaja totales;
  final List<MovimientoCaja> movimientos;
  final List<_CobroDigital> digitales;
  final bool verGanancia;
  final VoidCallback onToggleGanancia;
  final double ancho;
  final Future<void> Function(
    double esperado,
    double real,
    String? nota,
    double gananciaSeparada,
  )
  onCerrar;
  final Future<String> Function(String tipo, double monto, String? motivo)
  onRegistrarMovimiento;
  final Widget pie;

  @override
  State<_CajaAbiertaVista> createState() => _CajaAbiertaVistaState();
}

class _CajaAbiertaVistaState extends State<_CajaAbiertaVista> {
  // Conteo de efectivo por denominación en vez de un solo "monto contado" a
  // mano — pedido de Franco (2026-09-04): tipear el total a ojo es donde más
  // se pierde/pifia. No se persiste el desglose, solo el total final (mismo
  // campo `monto_cierre_real` de siempre).
  final Map<double, TextEditingController> _billetes = {
    for (final d in denominacionesArs) d: TextEditingController(),
  };
  bool _conteoIniciado = false;
  bool _cerrando = false;
  // Cobros digitales ya vistos en Mercado Pago o el banco. Solo sirve para
  // controlar antes de cerrar: no se guarda.
  final Set<String> _controlados = {};

  // Celular (rediseño 2026-12-14): el conteo, los filtros y el cierre viven
  // en este controller. No se libera al cerrar la caja: la pantalla de "Caja
  // cerrada" lo sigue usando aunque esta vista ya no esté.
  late final _ctrlMovil = CajaController(
    onRegistrar: (ingreso, monto, motivo) => widget.onRegistrarMovimiento(
      ingreso ? 'ingreso' : 'retiro',
      monto,
      motivo,
    ),
    onCerrar: (esperado, contado, nota, separada) =>
        widget.onCerrar(esperado, contado, nota, separada),
  );

  Widget _vistaMovil(Widget? aviso) {
    final caja = widget.caja;
    final hoy = DateTime.now();
    final ventas = <MedioPago, double>{
      MedioPago.efectivo: widget.totales.efectivo,
      MedioPago.transferencia: widget.totales.transferencia,
      MedioPago.tarjeta: widget.totales.tarjeta,
    };
    final cobrosDigitales = <MedioPago, int>{};
    final movs = <MovCaja>[
      MovCaja(
        id: 'apertura-${caja.id}',
        tipo: TipoMovimiento.apertura,
        titulo: 'Apertura · fondo inicial',
        hora: caja.creadoEn,
        medio: MedioPago.efectivo,
        monto: caja.montoApertura,
      ),
      for (final c in widget.digitales)
        MovCaja(
          id: 'cobro-${c.id}',
          tipo: TipoMovimiento.venta,
          titulo: c.detalle.isEmpty ? 'Venta' : c.detalle,
          hora: c.fecha,
          medio: MedioPagoX.desdeMetodo(c.metodo),
          monto: c.monto,
        ),
      for (final m in widget.movimientos)
        MovCaja(
          id: m.id,
          tipo: m.esIngreso ? TipoMovimiento.ingreso : TipoMovimiento.egreso,
          titulo: m.motivo?.trim().isNotEmpty == true
              ? m.motivo!.trim()
              : (m.esIngreso ? 'Ingreso de efectivo' : 'Retiro de efectivo'),
          hora: m.creadoEn,
          medio: MedioPago.efectivo,
          monto: m.esIngreso ? m.monto : -m.monto,
        ),
    ]..sort((a, b) => b.hora.compareTo(a.hora));
    for (final c in widget.digitales) {
      final m = MedioPagoX.desdeMetodo(c.metodo);
      if (m.esDigital) cobrosDigitales[m] = (cobrosDigitales[m] ?? 0) + 1;
    }
    final dia = soloDia(caja.creadoEn);
    _ctrlMovil.actualizar(
      turno: mismoDia(dia, hoy)
          ? 'hoy'
          : mismoDia(dia, soloDia(hoy, -1))
          ? 'ayer'
          : 'el ${fmtDiaMes(caja.creadoEn)}',
      abiertaPor: _usuarioCorto(caja.abiertaPor) == '—'
          ? ''
          : _usuarioCorto(caja.abiertaPor),
      apertura: caja.creadoEn,
      fondoInicial: caja.montoApertura,
      ventas: ventas,
      cobrosDigitales: cobrosDigitales,
      movimientos: movs,
      ganancia: widget.totales.ganancia,
      verGanancia: widget.verGanancia,
    );
    return CajaMovil(ctrl: _ctrlMovil, aviso: aviso);
  }

  @override
  void dispose() {
    for (final c in _billetes.values) {
      c.dispose();
    }
    super.dispose();
  }

  int _cantidad(double d) => int.tryParse(_billetes[d]!.text) ?? 0;

  double get _contado =>
      denominacionesArs.fold(0.0, (t, d) => t + _cantidad(d) * d);

  void _cambiarCantidad(double d, int cantidad) {
    _billetes[d]!.text = cantidad <= 0 ? '' : '$cantidad';
    setState(() => _conteoIniciado = true);
  }

  double get _ingresos => widget.movimientos
      .where((m) => m.esIngreso)
      .fold(0.0, (t, m) => t + m.monto);
  double get _retiros => widget.movimientos
      .where((m) => !m.esIngreso)
      .fold(0.0, (t, m) => t + m.monto);

  // El efectivo esperado en el cajón suma la apertura y lo vendido en
  // efectivo, más los ingresos/retiros manuales (plata que entró o salió de
  // la caja física sin ser una venta, ej. pagarle a un proveedor en
  // efectivo) — sin esto, cualquier movimiento de ese tipo generaba una
  // diferencia fantasma al cerrar.
  double get _esperado =>
      widget.caja.montoApertura +
      widget.totales.efectivo +
      _ingresos -
      _retiros;

  Future<void> _abrirDialogoMovimiento() async {
    final resultado =
        await showDialog<({String tipo, double monto, String? motivo})>(
          context: context,
          builder: (_) => _MovimientoCajaDialog(
            diferenciaActual: _conteoIniciado ? _contado - _esperado : null,
          ),
        );
    if (resultado == null) return;
    await widget.onRegistrarMovimiento(
      resultado.tipo,
      resultado.monto,
      resultado.motivo,
    );
    if (mounted) {
      mostrarSnack(
        context,
        resultado.tipo == 'ingreso'
            ? 'Ingreso registrado'
            : 'Retiro registrado',
      );
    }
  }

  // Cerrar la caja no se puede deshacer, así que antes se muestra el resumen
  // esperado/contado/diferencia — sin esto un clic sin querer (por ejemplo
  // con el conteo todavía en $0) registraba un faltante enorme.
  Future<void> _confirmarCierre() async {
    final esperado = _esperado;
    final contado = _contado;
    final diferencia = contado - esperado;
    final sinConteo = contado == 0;
    final coincide = _coincide(diferencia);
    final notaCtrl = TextEditingController();
    final sugeridoSeparar = gananciaASeparar(
      ganancia: widget.totales.ganancia,
      digital: widget.totales.digital,
      contado: contado,
    );
    final separarCtrl = TextEditingController(
      text: sugeridoSeparar > 0 ? fmtMoneyInput(sugeridoSeparar) : '',
    );

    Widget fila(String label, String valor, {Color? color}) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: txtBody(14, color: AbakoColors.textLabel),
            ),
          ),
          Text(
            valor,
            style: txtBody(
              14,
              weight: FontWeight.w700,
              color: color ?? AbakoColors.textDark,
            ),
          ),
        ],
      ),
    );

    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AbakoColors.surface,
        title: Text(
          '¿Cerrar la caja?',
          style: txtDisplay(19, weight: FontWeight.w600),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: StatefulBuilder(
            builder: (ctx, setDialog) => SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  fila('Esperado en el cajón', fmtPesos(esperado)),
                  fila('Contado', fmtPesos(contado)),
                  fila(
                    'Diferencia',
                    coincide
                        ? 'Coincide con lo esperado'
                        : _textoDiferencia(diferencia),
                    color: _colorDiferencia(diferencia),
                  ),
                  // Una diferencia se cierra tal cual y queda anotada: no
                  // hace falta "emparejarla" con un retiro o ingreso (eso la
                  // duplicaba cuando se elegía el tipo al revés).
                  if (!coincide && !sinConteo) ...[
                    const SizedBox(height: 4),
                    TextField(
                      controller: notaCtrl,
                      decoration: _decoracionCampo(
                        '¿Por qué? (opcional) — ej. vuelto mal dado',
                      ),
                    ),
                  ],
                  if (sinConteo) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AbakoColors.statusAgotadoBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'No contaste ningún billete. Si cerrás así, se registra un faltante de ${fmtPesos(esperado)}.',
                        style: txtBody(
                          13,
                          weight: FontWeight.w600,
                          color: AbakoColors.statusAgotadoText,
                        ),
                      ),
                    ),
                  ],
                  if (!sinConteo)
                    _SepararGanancia(
                      ganancia: widget.totales.ganancia,
                      digital: widget.totales.digital,
                      contado: contado,
                      controller: separarCtrl,
                      onChanged: () => setDialog(() {}),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Volver a contar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: sinConteo
                  ? AbakoColors.statusAgotadoText
                  : AbakoColors.accentGreen,
            ),
            child: Text(sinConteo ? 'Cerrar igual' : 'Cerrar caja'),
          ),
        ],
      ),
    );
    // notaCtrl/separarCtrl no se hace dispose acá: el diálogo todavía los
    // usa durante la animación de salida, y sin listeners los libera el GC.
    final nota = notaCtrl.text.trim();
    final separada = sinConteo
        ? 0.0
        : parseMoney(separarCtrl.text).clamp(0, contado).toDouble();
    if (confirmar != true || !mounted) return;

    setState(() => _cerrando = true);
    try {
      await widget.onCerrar(
        esperado,
        contado,
        nota.isEmpty ? null : nota,
        separada,
      );
      if (mounted) mostrarSnack(context, 'Caja cerrada');
    } finally {
      if (mounted) setState(() => _cerrando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final escritorio = widget.ancho >= 980;
    final angosto = widget.ancho < 700;
    if (angosto) {
      return SafeArea(
        child: _vistaMovil(
          widget.cajasAbiertas > 1
              ? _CajasDuplicadasAviso(cantidad: widget.cajasAbiertas)
              : null,
        ),
      );
    }
    final gutter = angosto ? 16.0 : 32.0;
    final contado = _contado;

    final encabezado = _Encabezado(
      caja: widget.caja,
      ventas: widget.totales.ventas,
      angosto: angosto,
      onMovimiento: _abrirDialogoMovimiento,
    );
    final hero = _HeroVendido(
      totales: widget.totales,
      esperado: _esperado,
      verGanancia: widget.verGanancia,
      onToggleGanancia: widget.onToggleGanancia,
      angosto: angosto,
    );
    final cajon = _CajonCard(
      caja: widget.caja,
      totales: widget.totales,
      movimientos: widget.movimientos,
      ingresos: _ingresos,
      retiros: _retiros,
      esperado: _esperado,
    );
    final digital = _DigitalCard(
      cobros: [
        for (final c in widget.digitales)
          if (c.metodo != 'Efectivo') c,
      ],
      total: widget.totales.digital,
      controlados: _controlados,
      onToggle: (id) => setState(
        () => _controlados.contains(id)
            ? _controlados.remove(id)
            : _controlados.add(id),
      ),
    );
    final conteo = _ConteoCard(
      billetes: _billetes,
      contado: contado,
      esperado: _esperado,
      conteoIniciado: _conteoIniciado,
      ganancia: widget.totales.ganancia,
      digital: widget.totales.digital,
      botonesGrandes: !esEscritorio,
      onCambiarCantidad: _cambiarCantidad,
      onTipeado: () => setState(() => _conteoIniciado = true),
      // En el celular el botón va en la barra fija de abajo.
      onCerrar: angosto ? null : _confirmarCierre,
      cerrando: _cerrando,
    );
    final aviso = widget.cajasAbiertas > 1
        ? _CajasDuplicadasAviso(cantidad: widget.cajasAbiertas)
        : null;

    const sep = SizedBox(height: 18);
    final contenido = escritorio
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              encabezado,
              sep,
              if (aviso != null) ...[aviso, sep],
              hero,
              sep,
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Column(children: [cajon, sep, digital])),
                  const SizedBox(width: 18),
                  SizedBox(width: 420, child: conteo),
                ],
              ),
              sep,
              widget.pie,
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              encabezado,
              const SizedBox(height: 14),
              if (aviso != null) ...[aviso, const SizedBox(height: 14)],
              hero,
              const SizedBox(height: 14),
              cajon,
              const SizedBox(height: 14),
              digital,
              const SizedBox(height: 14),
              conteo,
              const SizedBox(height: 14),
              widget.pie,
            ],
          );

    final scroll = SingleChildScrollView(
      // Las barras de scroll de escritorio se dibujan encima del contenido.
      padding: EdgeInsets.fromLTRB(
        gutter,
        angosto ? 16 : 24,
        gutter + (esEscritorio ? 12 : 0),
        32,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1360),
          child: contenido,
        ),
      ),
    );

    if (!angosto) return SafeArea(child: scroll);
    return SafeArea(
      child: Column(
        children: [
          Expanded(child: scroll),
          _BarraCierre(
            contado: contado,
            diferencia: contado - _esperado,
            conteoIniciado: _conteoIniciado,
            cerrando: _cerrando,
            onCerrar: _confirmarCierre,
          ),
        ],
      ),
    );
  }
}

InputDecoration _decoracionCampo(
  String hint, {
  String? prefijo,
}) => InputDecoration(
  hintText: hint,
  prefixText: prefijo,
  isDense: true,
  filled: true,
  fillColor: AbakoColors.cream,
  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: AbakoColors.inputBorder, width: 1.5),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: AbakoColors.inputBorder, width: 1.5),
  ),
);

class _Encabezado extends StatelessWidget {
  const _Encabezado({
    required this.caja,
    required this.ventas,
    required this.angosto,
    required this.onMovimiento,
  });
  final Caja caja;
  final int ventas;
  final bool angosto;
  final VoidCallback onMovimiento;

  @override
  Widget build(BuildContext context) {
    final ahora = DateTime.now();
    final esDeHoy = mismoDia(caja.creadoEn, ahora);
    final cuando = esDeHoy
        ? 'hoy ${fmtHora(caja.creadoEn)}'
        : 'el ${_fmtFechaHora(caja.creadoEn)}';
    final subtitulo = [
      'Abierta $cuando',
      if (!angosto && caja.abiertaPor != null)
        'por ${_usuarioCorto(caja.abiertaPor)}',
      '· $ventas venta${ventas == 1 ? '' : 's'}',
    ].join(' ');
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Caja',
                style: txtDisplay(angosto ? 22 : 26, weight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(subtitulo, style: txtBody(13, color: AbakoColors.textMuted)),
            ],
          ),
        ),
        if (!angosto) ...[
          Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: esDeHoy
                  ? AbakoColors.statusOkBg
                  : AbakoColors.statusAgotadoBg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: esDeHoy
                        ? AbakoColors.accentGreen
                        : AbakoColors.statusAgotadoDot,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  esDeHoy ? 'Caja abierta' : 'Sin cerrar desde otro día',
                  style: txtBody(
                    13,
                    weight: FontWeight.w700,
                    color: esDeHoy
                        ? AbakoColors.statusOkText
                        : AbakoColors.statusAgotadoText,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: onMovimiento,
            style: OutlinedButton.styleFrom(
              foregroundColor: AbakoColors.textLabel,
              backgroundColor: AbakoColors.surface,
              side: BorderSide(color: AbakoColors.bordeFuerte, width: 1.5),
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.swap_horiz_rounded, size: 19),
            label: Text(
              'Ingreso / Retiro',
              style: txtBody(14, weight: FontWeight.w600),
            ),
          ),
        ] else
          IconButton.outlined(
            onPressed: onMovimiento,
            tooltip: 'Ingreso / Retiro',
            style: IconButton.styleFrom(
              backgroundColor: AbakoColors.surface,
              foregroundColor: AbakoColors.textLabel,
              minimumSize: const Size(46, 46),
              side: BorderSide(color: AbakoColors.bordeFuerte, width: 1.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.swap_horiz_rounded, size: 21),
          ),
      ],
    );
  }
}

/// Bloque verde: lo vendido en la caja por método, la ganancia (ocultable) y
/// lo que tiene que haber en el cajón.
class _HeroVendido extends StatelessWidget {
  const _HeroVendido({
    required this.totales,
    required this.esperado,
    required this.verGanancia,
    required this.onToggleGanancia,
    required this.angosto,
  });
  final _TotalesCaja totales;
  final double esperado;
  final bool verGanancia;
  final VoidCallback onToggleGanancia;
  final bool angosto;

  static const _cEfectivo = Color(0xFF6FD39B);
  static const _cTransf = Color(0xFF8EC3DA);
  static const _cTarjeta = Color(0xFFE8C27A);
  static Color get _muted => AbakoColors.onPanelMuted;

  @override
  Widget build(BuildContext context) {
    final partes = [
      ('Efectivo', totales.efectivo, _cEfectivo),
      (angosto ? 'Transf.' : 'Transferencia', totales.transferencia, _cTransf),
      ('Tarjeta', totales.tarjeta, _cTarjeta),
    ];
    final barra = ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        height: angosto ? 8 : 10,
        child: totales.vendido <= 0
            ? const ColoredBox(color: Color(0x33F4F1E8))
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (_, monto, color) in partes)
                    if (monto > 0)
                      Expanded(
                        flex: (monto * 100 / totales.vendido).round().clamp(
                          1,
                          100,
                        ),
                        child: ColoredBox(color: color),
                      ),
                ],
              ),
      ),
    );

    Widget leyenda((String, double, Color) p) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: p.$3,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '${p.$1} ${fmtPesos(p.$2)}',
          style: txtBody(13, color: AbakoColors.verdeSuave),
        ),
      ],
    );

    final ganancia = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('GANANCIA', style: txtEyebrow(color: _muted)),
        const SizedBox(height: 4),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              verGanancia ? fmtPesos(totales.ganancia) : '••••••',
              style: txtDisplay(
                angosto ? 22 : 28,
                color: AbakoColors.creamText,
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              onPressed: onToggleGanancia,
              tooltip: verGanancia ? 'Ocultar ganancia' : 'Mostrar ganancia',
              style: IconButton.styleFrom(
                backgroundColor: const Color(0x1FF4F1E8),
                foregroundColor: AbakoColors.creamText,
                minimumSize: const Size(36, 36),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: Icon(
                verGanancia
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 18,
              ),
            ),
          ],
        ),
      ],
    );
    final enCajon = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('EN EL CAJÓN', style: txtEyebrow(color: _muted)),
        const SizedBox(height: 4),
        Text(
          fmtPesos(esperado),
          style: txtDisplay(angosto ? 22 : 28, color: AbakoColors.creamText),
        ),
      ],
    );

    final vendido = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('VENDIDO EN ESTA CAJA', style: txtEyebrow(color: _muted)),
        const SizedBox(height: 4),
        Text(
          fmtPesos(totales.vendido),
          style: txtDisplay(angosto ? 38 : 48, color: AbakoColors.creamText),
        ),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: barra,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 18,
          runSpacing: 6,
          children: [for (final p in partes) leyenda(p)],
        ),
      ],
    );

    return Container(
      padding: EdgeInsets.all(angosto ? 18 : 26),
      decoration: BoxDecoration(
        color: AbakoColors.panelGreen,
        borderRadius: BorderRadius.circular(20),
      ),
      child: angosto
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                vendido,
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(child: ganancia),
                    Expanded(child: enCajon),
                  ],
                ),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: vendido),
                const SizedBox(width: 24),
                ganancia,
                const SizedBox(width: 36),
                enCajon,
              ],
            ),
    );
  }
}

/// Encabezado de las tarjetas de la caja abierta: ícono, título y bajada.
class _TituloTarjeta extends StatelessWidget {
  const _TituloTarjeta({
    required this.icono,
    required this.colorIcono,
    required this.fondoIcono,
    required this.titulo,
    required this.bajada,
    this.extra,
  });
  final IconData icono;
  final Color colorIcono;
  final Color fondoIcono;
  final String titulo;
  final String bajada;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: fondoIcono,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icono, size: 20, color: colorIcono),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(titulo, style: txtDisplay(18, weight: FontWeight.w600)),
              Text(bajada, style: txtBody(12.5, color: AbakoColors.textMuted)),
            ],
          ),
        ),
        ?extra,
      ],
    );
  }
}

class _CajonCard extends StatelessWidget {
  const _CajonCard({
    required this.caja,
    required this.totales,
    required this.movimientos,
    required this.ingresos,
    required this.retiros,
    required this.esperado,
  });
  final Caja caja;
  final _TotalesCaja totales;
  final List<MovimientoCaja> movimientos;
  final double ingresos;
  final double retiros;
  final double esperado;

  @override
  Widget build(BuildContext context) {
    Widget fila(String label, String valor, {Color? color}) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: txtBody(14.5, color: AbakoColors.textLabel),
            ),
          ),
          Text(
            valor,
            style: txtBody(
              14.5,
              weight: FontWeight.w600,
              color: color ?? AbakoColors.textDark,
            ),
          ),
        ],
      ),
    );

    return TarjetaHist(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _TituloTarjeta(
            icono: Icons.payments_outlined,
            colorIcono: AbakoColors.statusOkText,
            fondoIcono: AbakoColors.statusOkBg,
            titulo: 'Cajón · efectivo',
            bajada: 'Lo que tiene que haber en billetes',
          ),
          const SizedBox(height: 16),
          fila('Apertura', fmtPesos(caja.montoApertura)),
          fila('+ Ventas en efectivo', fmtPesos(totales.efectivo)),
          fila(
            '+ Ingresos',
            fmtPesos(ingresos),
            color: ingresos > 0 ? AbakoColors.statusOkText : null,
          ),
          fila(
            '− Retiros',
            fmtPesos(retiros),
            color: retiros > 0 ? AbakoColors.statusAgotadoText : null,
          ),
          Divider(height: 8, color: AbakoColors.cardBorder),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  'Esperado en el cajón',
                  style: txtBody(14.5, weight: FontWeight.w700),
                ),
              ),
              Text(
                fmtPesos(esperado),
                style: txtDisplay(24, color: AbakoColors.statusOkText),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text('MOVIMIENTOS', style: txtEyebrow()),
          const SizedBox(height: 8),
          if (movimientos.isEmpty)
            Text(
              'Sin ingresos ni retiros. Usá "Ingreso / Retiro" para la plata '
              'que entra o sale sin ser una venta (ej. pagarle a un proveedor).',
              style: txtBody(13, color: AbakoColors.textMuted),
            )
          else
            for (final m in movimientos) _MovimientoCajaTile(movimiento: m),
        ],
      ),
    );
  }
}

/// Una fila de "Movimientos" (ingreso/retiro manual). El monto va en
/// verde/rojo con el signo correspondiente.
class _MovimientoCajaTile extends StatelessWidget {
  const _MovimientoCajaTile({required this.movimiento});
  final MovimientoCaja movimiento;

  @override
  Widget build(BuildContext context) {
    final m = movimiento;
    final color = m.esIngreso
        ? AbakoColors.statusOkText
        : AbakoColors.statusAgotadoText;
    final tipo = m.esIngreso ? 'Ingreso' : 'Retiro';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: AbakoColors.cream,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: m.esIngreso
                  ? AbakoColors.statusOkBg
                  : AbakoColors.statusAgotadoBg,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              m.esIngreso ? Icons.south_rounded : Icons.north_rounded,
              size: 16,
              color: color,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  m.motivo?.isNotEmpty == true ? '$tipo · ${m.motivo}' : tipo,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: txtBody(14, weight: FontWeight.w600),
                ),
                Text(
                  '${fmtHora(m.creadoEn)} · ${_usuarioCorto(m.creadoPor)}',
                  style: txtBody(12.5, color: AbakoColors.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${m.esIngreso ? '+' : '−'}${fmtPesos(m.monto)}',
            style: txtBody(14, weight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}

class _DigitalCard extends StatelessWidget {
  const _DigitalCard({
    required this.cobros,
    required this.total,
    required this.controlados,
    required this.onToggle,
  });
  final List<_CobroDigital> cobros;
  final double total;
  final Set<String> controlados;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final n = cobros.where((c) => controlados.contains(c.id)).length;
    final todos = cobros.isNotEmpty && n == cobros.length;
    final badge = cobros.isEmpty
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: todos ? AbakoColors.statusOkBg : AbakoColors.statusBajoBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              todos ? 'Todo controlado' : '$n de ${cobros.length}',
              style: txtBody(
                12.5,
                weight: FontWeight.w700,
                color: todos
                    ? AbakoColors.statusOkText
                    : AbakoColors.statusBajoText,
              ),
            ),
          );
    return TarjetaHist(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _TituloTarjeta(
            icono: Icons.credit_card,
            colorIcono: const Color(0xFF2F6F8C),
            fondoIcono: AbakoColors.infoBg,
            titulo: 'Digital · ${fmtPesos(total)}',
            bajada:
                'No pasa por el cajón. Tildá cada cobro cuando lo veas en '
                'Mercado Pago o el banco.',
            extra: badge,
          ),
          const SizedBox(height: 10),
          if (cobros.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Todavía no hubo cobros con tarjeta o transferencia.',
                style: txtBody(13, color: AbakoColors.textMuted),
              ),
            )
          else
            for (final c in cobros)
              InkWell(
                onTap: () => onToggle(c.id),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 52),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: AbakoColors.divisor)),
                  ),
                  child: Row(
                    children: [
                      Checkbox(
                        value: controlados.contains(c.id),
                        onChanged: (_) => onToggle(c.id),
                        activeColor: AbakoColors.accentGreen,
                      ),
                      SizedBox(
                        width: 46,
                        child: Text(
                          fmtHora(c.fecha),
                          style: txtBody(13, color: AbakoColors.textMuted),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              c.metodo,
                              style: txtBody(
                                14,
                                weight: FontWeight.w600,
                                color: colorMetodo(c.metodo),
                              ),
                            ),
                            if (c.detalle.isNotEmpty)
                              Text(
                                c.detalle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: txtBody(
                                  12.5,
                                  color: AbakoColors.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        fmtPesos(c.monto),
                        style: txtBody(14.5, weight: FontWeight.w700),
                      ),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _ConteoCard extends StatelessWidget {
  const _ConteoCard({
    required this.billetes,
    required this.contado,
    required this.esperado,
    required this.conteoIniciado,
    required this.ganancia,
    required this.digital,
    required this.botonesGrandes,
    required this.onCambiarCantidad,
    required this.onTipeado,
    required this.onCerrar,
    required this.cerrando,
  });
  final Map<double, TextEditingController> billetes;
  final double contado;
  final double esperado;
  final bool conteoIniciado;
  final double ganancia;
  final double digital;
  final bool botonesGrandes;
  final void Function(double denominacion, int cantidad) onCambiarCantidad;
  final VoidCallback onTipeado;
  // null en el celular: ahí se cierra desde la barra fija de abajo.
  final VoidCallback? onCerrar;
  final bool cerrando;

  @override
  Widget build(BuildContext context) {
    final diferencia = contado - esperado;
    final separar = gananciaASeparar(
      ganancia: ganancia,
      digital: digital,
      contado: contado,
    );
    return TarjetaHist(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Contar el cajón',
            style: txtDisplay(18, weight: FontWeight.w600),
          ),
          Text(
            'Cantidad de billetes de cada uno',
            style: txtBody(12.5, color: AbakoColors.textMuted),
          ),
          const SizedBox(height: 14),
          for (final d in denominacionesArs)
            _FilaDenominacion(
              denominacion: d,
              controller: billetes[d]!,
              grande: botonesGrandes,
              onCambiarCantidad: (cant) => onCambiarCantidad(d, cant),
              onTipeado: onTipeado,
            ),
          Divider(height: 22, color: AbakoColors.cardBorder),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  'Contado',
                  style: txtBody(14.5, weight: FontWeight.w600),
                ),
              ),
              Text(fmtPesos(contado), style: txtDisplay(24)),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Esperado',
                  style: txtBody(13.5, color: AbakoColors.textMuted),
                ),
              ),
              Text(
                fmtPesos(esperado),
                style: txtBody(13.5, color: AbakoColors.textMuted),
              ),
            ],
          ),
          if (conteoIniciado) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _fondoDiferencia(diferencia),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _textoDiferencia(diferencia),
                    style: txtBody(
                      15,
                      weight: FontWeight.w700,
                      color: _colorDiferencia(diferencia),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _coincide(diferencia)
                        ? 'El cajón coincide con lo esperado.'
                        : '${diferencia < 0 ? 'Hay menos plata de la que debería.' : 'Hay más plata de la que debería.'}'
                              ' Podés cerrar así: la diferencia queda '
                              'registrada. No cargues un retiro o ingreso '
                              'solo para que dé exacto.',
                    style: txtBody(12.5, color: _colorDiferencia(diferencia)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AbakoColors.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Separar ganancia',
                    style: txtBody(14, weight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    explicacionSeparar(ganancia, digital),
                    style: txtBody(12.5, color: AbakoColors.textLabel),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Mañana se abre con ${fmtPesos(contado - separar)}',
                    style: txtBody(13.5, weight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ],
          if (onCerrar != null) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: _BotonCerrar(onCerrar: onCerrar!, cerrando: cerrando),
            ),
          ],
        ],
      ),
    );
  }
}

String explicacionSeparar(double ganancia, double digital) {
  if (ganancia <= 0) return 'No hubo ganancia para separar.';
  if (digital >= ganancia) {
    return 'Ganancia ${fmtPesos(ganancia)}: ya entró ${fmtPesos(digital)} '
        'por digital, no hace falta sacar efectivo.';
  }
  return 'Ganancia ${fmtPesos(ganancia)} − digital ${fmtPesos(digital)} '
      '= sacar ${fmtPesos(ganancia - digital)} del cajón.';
}

class _BotonCerrar extends StatelessWidget {
  const _BotonCerrar({required this.onCerrar, required this.cerrando});
  final VoidCallback onCerrar;
  final bool cerrando;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: cerrando ? null : onCerrar,
      style: FilledButton.styleFrom(
        backgroundColor: AbakoColors.accentGreen,
        padding: const EdgeInsets.symmetric(horizontal: 22),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: cerrando
          ? const SizedBox(
              height: 18,
              width: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : Text(
              'Cerrar caja',
              style: txtBody(
                15.5,
                weight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
    );
  }
}

/// Barra fija del celular: lo contado, la diferencia y el botón de cerrar,
/// para no tener que bajar hasta el final del conteo.
class _BarraCierre extends StatelessWidget {
  const _BarraCierre({
    required this.contado,
    required this.diferencia,
    required this.conteoIniciado,
    required this.cerrando,
    required this.onCerrar,
  });
  final double contado;
  final double diferencia;
  final bool conteoIniciado;
  final bool cerrando;
  final VoidCallback onCerrar;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: AbakoColors.surface,
        border: Border(top: BorderSide(color: AbakoColors.inputBorder)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Contado ${fmtPesos(contado)}',
                  style: txtBody(12.5, color: AbakoColors.textMuted),
                ),
                Text(
                  conteoIniciado
                      ? _textoDiferencia(diferencia)
                      : 'Contá el cajón para cerrar',
                  style: txtBody(
                    15,
                    weight: FontWeight.w700,
                    color: conteoIniciado
                        ? _colorDiferencia(diferencia)
                        : AbakoColors.textLabel,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 48,
            child: _BotonCerrar(onCerrar: onCerrar, cerrando: cerrando),
          ),
        ],
      ),
    );
  }
}

class _FilaDenominacion extends StatelessWidget {
  const _FilaDenominacion({
    required this.denominacion,
    required this.controller,
    required this.grande,
    required this.onCambiarCantidad,
    required this.onTipeado,
  });
  final double denominacion;
  final TextEditingController controller;
  // En el celular los botones llegan a 44 px para tocarlos con el dedo.
  final bool grande;
  final ValueChanged<int> onCambiarCantidad;
  final VoidCallback onTipeado;

  int get _cantidad => int.tryParse(controller.text) ?? 0;

  @override
  Widget build(BuildContext context) {
    final lado = grande ? 44.0 : 36.0;
    Widget boton(String texto, String ayuda, int delta) => SizedBox(
      width: lado,
      height: lado,
      child: Tooltip(
        message: ayuda,
        child: OutlinedButton(
          onPressed: () => onCambiarCantidad(_cantidad + delta),
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: AbakoColors.cream,
            foregroundColor: AbakoColors.textLabel,
            side: BorderSide(color: AbakoColors.inputBorder, width: 1.5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
          ),
          child: Text(texto, style: txtBody(18, weight: FontWeight.w600)),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 76,
            child: Text(
              fmtPesos(denominacion),
              style: txtBody(14, weight: FontWeight.w600),
            ),
          ),
          boton('−', 'Uno menos', -1),
          SizedBox(
            width: 52,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: TextField(
                controller: controller,
                textAlign: TextAlign.center,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => onTipeado(),
                style: txtBody(15, weight: FontWeight.w700),
                decoration: const InputDecoration(
                  hintText: '0',
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 8),
                ),
              ),
            ),
          ),
          boton('+', 'Uno más', 1),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              fmtPesos(denominacion * _cantidad),
              textAlign: TextAlign.right,
              style: txtBody(13.5, color: AbakoColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

/// Se muestra cuando hay más de una caja abierta a la vez — puede pasar si
/// dos dispositivos abrieron caja casi al mismo instante, antes de que
/// alcanzaran a sincronizarse entre sí (mismo tipo de carrera que el
/// sobregiro de stock: no se previene, se resuelve a mano cuando aparece).
class _CajasDuplicadasAviso extends StatelessWidget {
  const _CajasDuplicadasAviso({required this.cantidad});
  final int cantidad;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AbakoColors.statusAgotadoBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            Icons.error_outline,
            color: AbakoColors.statusAgotadoText,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Se abrieron $cantidad cajas casi al mismo tiempo desde distintos dispositivos. Cerralas todas antes de seguir.',
              style: txtBody(
                12.5,
                weight: FontWeight.w600,
                color: AbakoColors.statusAgotadoText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AbrirCajaCard extends StatefulWidget {
  const _AbrirCajaCard({
    required this.onAbrir,
    this.sugerido,
    this.gananciaSeparada = 0,
  });
  final Future<void> Function(double montoApertura) onAbrir;
  // Cierre real de la última caja cerrada, para prellenar (editable) y evitar
  // que Franco tenga que volver a tipear un número que ya contó ayer.
  final double? sugerido;
  // Lo que se sacó del cajón como ganancia al cerrar la última caja (ya
  // descontado de [sugerido]); se muestra para que se entienda el número.
  final double gananciaSeparada;

  @override
  State<_AbrirCajaCard> createState() => _AbrirCajaCardState();
}

class _AbrirCajaCardState extends State<_AbrirCajaCard> {
  late final _montoCtrl = TextEditingController(
    text: widget.sugerido != null ? fmtMoneyInput(widget.sugerido!) : '',
  );
  bool _guardando = false;
  bool _editado = false;

  // Los movimientos de caja llegan en otro stream que las cajas, así que la
  // sugerencia puede cambiar después del primer build: se actualiza mientras
  // no se haya tocado el campo.
  @override
  void didUpdateWidget(_AbrirCajaCard old) {
    super.didUpdateWidget(old);
    if (!_editado && widget.sugerido != old.sugerido) {
      _montoCtrl.text = widget.sugerido != null
          ? fmtMoneyInput(widget.sugerido!)
          : '';
    }
  }

  @override
  void dispose() {
    _montoCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirmar() async {
    final monto = parseMoney(_montoCtrl.text);
    setState(() => _guardando = true);
    try {
      await widget.onAbrir(monto);
      if (mounted) mostrarSnack(context, 'Caja abierta');
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return TarjetaHist(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _TituloTarjeta(
            icono: Icons.lock_open_outlined,
            colorIcono: AbakoColors.statusOkText,
            fondoIcono: AbakoColors.statusOkBg,
            titulo: 'Abrir caja',
            bajada: 'Ingresá el efectivo con el que arranca el cajón.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _montoCtrl,
            onChanged: (_) => _editado = true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: const [MoneyInputFormatter()],
            style: txtBody(16, weight: FontWeight.w600),
            decoration: _decoracionCampo('Monto de apertura', prefijo: '\$ '),
          ),
          if (widget.sugerido != null) ...[
            const SizedBox(height: 6),
            Text(
              widget.gananciaSeparada > 0
                  ? 'Sugerido: cierre real de la última caja menos '
                        '${fmtPesos(widget.gananciaSeparada)} de ganancia '
                        'separada — podés cambiarlo.'
                  : 'Sugerido a partir del cierre real de la última caja — podés cambiarlo.',
              style: txtBody(12, color: AbakoColors.textMuted),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton(
              onPressed: _guardando ? null : _confirmar,
              style: FilledButton.styleFrom(
                backgroundColor: AbakoColors.accentGreen,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _guardando
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      'Abrir caja',
                      style: txtBody(
                        15.5,
                        weight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bloque "Separar ganancia" del diálogo de cierre: cuánto sale del cajón
/// (sugerido con [gananciaASeparar], editable) y con cuánto abre mañana.
class _SepararGanancia extends StatelessWidget {
  const _SepararGanancia({
    required this.ganancia,
    required this.digital,
    required this.contado,
    required this.controller,
    required this.onChanged,
  });
  final double ganancia;
  final double digital;
  final double contado;
  final TextEditingController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final separar = parseMoney(controller.text).clamp(0, contado).toDouble();
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AbakoColors.statusOkBg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Separar ganancia',
            style: txtBody(
              13.5,
              weight: FontWeight.w700,
              color: AbakoColors.statusOkText,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            explicacionSeparar(ganancia, digital),
            style: txtBody(12, color: AbakoColors.statusOkText),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: controller,
            onChanged: (_) => onChanged(),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: const [MoneyInputFormatter()],
            decoration: _decoracionCampo(
              '0',
              prefijo: 'Sacar del cajón  \$ ',
            ).copyWith(fillColor: AbakoColors.campo),
          ),
          const SizedBox(height: 8),
          Text(
            'Mañana se abre con ${fmtPesos(contado - separar)}',
            style: txtBody(13, weight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

/// Diálogo chico para registrar un ingreso o retiro manual de efectivo.
class _MovimientoCajaDialog extends StatefulWidget {
  const _MovimientoCajaDialog({this.diferenciaActual});
  // Contado - esperado si ya se empezó a contar billetes. Sirve para mostrar
  // cómo queda la diferencia con este movimiento: cargar un retiro cuando
  // sobraba plata la duplicaba (sobra $5.000 → sobra $10.000) y nadie se
  // daba cuenta hasta cerrar.
  final double? diferenciaActual;

  @override
  State<_MovimientoCajaDialog> createState() => _MovimientoCajaDialogState();
}

class _MovimientoCajaDialogState extends State<_MovimientoCajaDialog> {
  String _tipo = 'retiro';
  final _montoCtrl = TextEditingController();
  final _motivoCtrl = TextEditingController();

  // Motivos de un toque: así los retiros dejan de quedar sin explicación.
  static const _motivosRetiro = [
    'Pago a proveedor',
    'Uber / envío',
    'Sueldo',
    'Gastos del local',
  ];
  static const _motivosIngreso = ['Cambio', 'Aporte del dueño'];

  @override
  void dispose() {
    _montoCtrl.dispose();
    _motivoCtrl.dispose();
    super.dispose();
  }

  Widget _vistaPreviaDiferencia(double antes, double monto) {
    // El conteo no cambia solo: un retiro baja lo esperado, así que la
    // diferencia sube; un ingreso la baja.
    final despues = _tipo == 'retiro' ? antes + monto : antes - monto;
    final empeora = despues.abs() > antes.abs() + 0.5;
    final color = empeora
        ? AbakoColors.statusAgotadoText
        : _colorDiferencia(despues);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: empeora
            ? AbakoColors.statusAgotadoBg
            : _fondoDiferencia(despues),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        'Con el conteo actual la diferencia pasa de '
        '${_textoDiferencia(antes)} a ${_textoDiferencia(despues)}.'
        '${_tipo == 'retiro' ? ' Si ya contaste esos billetes, sacalos del conteo.' : ''}'
        '${empeora ? ' Revisá si no es al revés.' : ''}',
        style: txtBody(12.5, weight: FontWeight.w600, color: color),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final monto = parseMoney(_montoCtrl.text);
    final motivos = _tipo == 'retiro' ? _motivosRetiro : _motivosIngreso;
    return AlertDialog(
      backgroundColor: AbakoColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        'Ingreso / Retiro',
        style: txtDisplay(18, weight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _TipoChip(
                      label: 'Retiro',
                      icon: Icons.north_rounded,
                      selected: _tipo == 'retiro',
                      onTap: () => setState(() => _tipo = 'retiro'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _TipoChip(
                      label: 'Ingreso',
                      icon: Icons.south_rounded,
                      selected: _tipo == 'ingreso',
                      onTap: () => setState(() => _tipo = 'ingreso'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _tipo == 'retiro'
                    ? 'Sacás plata del cajón (ej. pagarle a un proveedor). '
                          'Baja lo esperado en caja.'
                    : 'Ponés plata en el cajón (ej. cambio). '
                          'Sube lo esperado en caja.',
                style: txtBody(12, color: AbakoColors.textMuted),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _montoCtrl,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: const [MoneyInputFormatter()],
                onChanged: (_) => setState(() {}),
                decoration: _decoracionCampo('Monto', prefijo: '\$ '),
              ),
              if (widget.diferenciaActual != null && monto > 0)
                _vistaPreviaDiferencia(widget.diferenciaActual!, monto),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in motivos)
                    ChipFiltro(
                      label: m,
                      activo: _motivoCtrl.text == m,
                      onTap: () => setState(() => _motivoCtrl.text = m),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _motivoCtrl,
                onChanged: (_) => setState(() {}),
                decoration: _decoracionCampo('Motivo (u otro, escribilo)'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Cancelar',
            style: txtBody(
              14,
              weight: FontWeight.w600,
              color: AbakoColors.textLabel,
            ),
          ),
        ),
        FilledButton(
          onPressed: monto <= 0
              ? null
              : () => Navigator.of(context).pop((
                  tipo: _tipo,
                  monto: monto,
                  motivo: _motivoCtrl.text.trim().isEmpty
                      ? null
                      : _motivoCtrl.text.trim(),
                )),
          style: FilledButton.styleFrom(
            backgroundColor: AbakoColors.accentGreen,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Text(
            'Registrar',
            style: txtBody(14, weight: FontWeight.w700, color: Colors.white),
          ),
        ),
      ],
    );
  }
}

class _TipoChip extends StatelessWidget {
  const _TipoChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Colors.white : AbakoColors.textLabel;
    return Material(
      color: selected ? AbakoColors.accentGreen : AbakoColors.cream,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected ? AbakoColors.accentGreen : AbakoColors.inputBorder,
          width: 1.5,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Text(
                label,
                style: txtBody(13.5, weight: FontWeight.w700, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _FiltroHistorial { todas, conDiferencia, esteMes }

/// Historial de cajas cerradas: resumen de diferencias, filtros y una fila
/// por caja que se abre con el detalle (cajón, digital, quién) y la opción
/// de marcarla como cierre por error.
class _HistorialCajas extends StatefulWidget {
  const _HistorialCajas({
    required this.historial,
    required this.totales,
    required this.movsPorCaja,
    required this.onMarcarError,
  });
  final List<Caja> historial;
  final Map<String, _TotalesCaja> totales;
  final Map<String, List<MovimientoCaja>> movsPorCaja;
  final Future<void> Function(Caja caja) onMarcarError;

  @override
  State<_HistorialCajas> createState() => _HistorialCajasState();
}

class _HistorialCajasState extends State<_HistorialCajas> {
  _FiltroHistorial _filtro = _FiltroHistorial.todas;
  String? _abierta;
  int _limite = 15;

  @override
  Widget build(BuildContext context) {
    final historial = widget.historial;
    final validas = historial.where((c) => !c.esCierreError).toList();
    final errores = historial.length - validas.length;
    final acumulado = validas.fold(0.0, (t, c) => t + (c.diferencia ?? 0));
    final conDiferencia = validas
        .where((c) => !_coincide(c.diferencia ?? 0))
        .length;
    final ahora = DateTime.now();
    final filtradas = historial.where((c) {
      return switch (_filtro) {
        _FiltroHistorial.todas => true,
        _FiltroHistorial.conDiferencia =>
          !c.esCierreError && !_coincide(c.diferencia ?? 0),
        _FiltroHistorial.esteMes =>
          c.creadoEn.year == ahora.year && c.creadoEn.month == ahora.month,
      };
    }).toList();
    final visibles = filtradas.take(_limite).toList();

    return TarjetaHist(
      padding: const EdgeInsets.all(20),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tabla = constraints.maxWidth >= 760;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 16,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Historial de cajas',
                    style: txtDisplay(18, weight: FontWeight.w600),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (f, label) in [
                        (_FiltroHistorial.todas, 'Todas'),
                        (_FiltroHistorial.conDiferencia, 'Con diferencia'),
                        (_FiltroHistorial.esteMes, 'Este mes'),
                      ])
                        ChipFiltro(
                          label: label,
                          activo: _filtro == f,
                          onTap: () => setState(() {
                            _filtro = f;
                            _limite = 15;
                          }),
                        ),
                    ],
                  ),
                ],
              ),
              if (historial.isNotEmpty) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: AbakoColors.cream,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Wrap(
                    spacing: 28,
                    runSpacing: 6,
                    children: [
                      Text(
                        '${validas.length} cajas cerradas',
                        style: txtBody(13.5),
                      ),
                      Text(
                        '$conDiferencia con diferencia',
                        style: txtBody(13.5),
                      ),
                      Text.rich(
                        TextSpan(
                          style: txtBody(13.5),
                          children: [
                            const TextSpan(text: 'Acumulado '),
                            TextSpan(
                              text: _coincide(acumulado)
                                  ? fmtPesos(0)
                                  : _textoDiferencia(acumulado),
                              style: txtBody(
                                13.5,
                                weight: FontWeight.w700,
                                color: _coincide(acumulado)
                                    ? AbakoColors.textDark
                                    : _colorDiferencia(acumulado),
                              ),
                            ),
                            if (errores > 0)
                              TextSpan(
                                text:
                                    ' (sin contar $errores cierre${errores == 1 ? '' : 's'} por error)',
                                style: txtBody(
                                  13.5,
                                  color: AbakoColors.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              if (filtradas.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    historial.isEmpty
                        ? 'Todavía no hay cajas cerradas.'
                        : 'No hay cajas con este filtro.',
                    style: txtBody(13.5, color: AbakoColors.textMuted),
                  ),
                )
              else ...[
                if (tabla) const _EncabezadoTabla(),
                for (final c in visibles)
                  _FilaCaja(
                    caja: c,
                    totales: widget.totales[c.id] ?? _TotalesCaja(),
                    movimientos: widget.movsPorCaja[c.id] ?? const [],
                    tabla: tabla,
                    abierta: _abierta == c.id,
                    onToggle: () => setState(
                      () => _abierta = _abierta == c.id ? null : c.id,
                    ),
                    onMarcarError: () => widget.onMarcarError(c),
                  ),
                if (filtradas.length > visibles.length)
                  Center(
                    child: TextButton(
                      onPressed: () => setState(() => _limite += 15),
                      child: Text(
                        'Ver anteriores (${filtradas.length - visibles.length})',
                        style: txtBody(
                          14,
                          weight: FontWeight.w600,
                          color: AbakoColors.statusOkText,
                        ),
                      ),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

const _columnasTabla = [150.0, 120.0, 120.0, 120.0, 160.0];

class _EncabezadoTabla extends StatelessWidget {
  const _EncabezadoTabla();

  @override
  Widget build(BuildContext context) {
    const titulos = ['DÍA', 'VENDIDO', 'ESPERADO', 'CONTADO', 'DIFERENCIA'];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      child: Row(
        children: [
          for (var i = 0; i < titulos.length; i++)
            SizedBox(
              width: _columnasTabla[i],
              child: Text(titulos[i], style: txtEyebrow()),
            ),
          Expanded(child: Text('NOTA', style: txtEyebrow())),
          const SizedBox(width: 32),
        ],
      ),
    );
  }
}

class _FilaCaja extends StatelessWidget {
  const _FilaCaja({
    required this.caja,
    required this.totales,
    required this.movimientos,
    required this.tabla,
    required this.abierta,
    required this.onToggle,
    required this.onMarcarError,
  });
  final Caja caja;
  final _TotalesCaja totales;
  final List<MovimientoCaja> movimientos;
  final bool tabla;
  final bool abierta;
  final VoidCallback onToggle;
  final VoidCallback onMarcarError;

  String get _horario {
    final cierre = caja.cerradaEn;
    if (cierre == null) return fmtHora(caja.creadoEn);
    final fin = mismoDia(caja.creadoEn, cierre)
        ? fmtHora(cierre)
        : '${fmtDiaMes(cierre)} ${fmtHora(cierre)}';
    return '${fmtHora(caja.creadoEn)} → $fin';
  }

  @override
  Widget build(BuildContext context) {
    final diferencia = caja.diferencia ?? 0;
    final error = caja.esCierreError;
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: error ? AbakoColors.surfaceMuted : _fondoDiferencia(diferencia),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        error ? 'Cierre por error' : _textoDiferencia(diferencia),
        style: txtBody(
          12.5,
          weight: FontWeight.w700,
          color: error ? AbakoColors.textMuted : _colorDiferencia(diferencia),
        ),
      ),
    );
    final flecha = Icon(
      abierta ? Icons.expand_less_rounded : Icons.expand_more_rounded,
      color: AbakoColors.textMuted,
    );
    final dia = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          fmtDiaCorto(caja.creadoEn),
          style: txtBody(14, weight: FontWeight.w600),
        ),
        Text(_horario, style: txtBody(12.5, color: AbakoColors.textMuted)),
      ],
    );

    final Widget fila;
    if (tabla) {
      final celdas = [
        fmtPesos(totales.vendido),
        fmtPesos(caja.montoCierreEsperado ?? 0),
        fmtPesos(caja.montoCierreReal ?? 0),
      ];
      fila = Row(
        children: [
          SizedBox(width: _columnasTabla[0], child: dia),
          for (var i = 0; i < celdas.length; i++)
            SizedBox(
              width: _columnasTabla[i + 1],
              child: Text(celdas[i], style: txtBody(14)),
            ),
          SizedBox(
            width: _columnasTabla[4],
            child: Align(alignment: Alignment.centerLeft, child: badge),
          ),
          Expanded(
            child: Text(
              caja.notaVisible ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: txtBody(
                13,
                color: AbakoColors.textLabel,
              ).copyWith(fontStyle: FontStyle.italic),
            ),
          ),
          SizedBox(width: 32, child: flecha),
        ],
      );
    } else {
      fila = Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                dia,
                Text(
                  'Vendido ${fmtPesos(totales.vendido)}',
                  style: txtBody(12.5, color: AbakoColors.textMuted),
                ),
              ],
            ),
          ),
          badge,
          const SizedBox(width: 4),
          flecha,
        ],
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: AbakoColors.divisor)),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(10),
            child: Opacity(
              opacity: error ? 0.6 : 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 12,
                ),
                child: fila,
              ),
            ),
          ),
          if (abierta) _detalle(),
        ],
      ),
    );
  }

  Widget _detalle() {
    final separada = _gananciaSeparadaDe(movimientos);
    final manuales = movimientos
        .where((m) => m.motivo != motivoGananciaSeparada)
        .fold(0.0, (t, m) => t + (m.esIngreso ? m.monto : -m.monto));
    Widget columna(String titulo, List<String> lineas, [Widget? extra]) =>
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 200),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(titulo, style: txtEyebrow()),
              const SizedBox(height: 6),
              for (final l in lineas)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(l, style: txtBody(13.5)),
                ),
              ?extra,
            ],
          ),
        );
    final signo = manuales < 0 ? '−' : (manuales > 0 ? '+' : '');
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AbakoColors.cream,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Wrap(
        spacing: 40,
        runSpacing: 16,
        children: [
          columna('CAJÓN', [
            'Apertura ${fmtPesos(caja.montoApertura)}',
            'Efectivo vendido ${fmtPesos(totales.efectivo)}',
            'Ingresos y retiros $signo${fmtPesos(manuales.abs())}',
            if (separada > 0)
              'Ganancia separada ${fmtPesos(separada)} · quedó '
                  '${fmtPesos((caja.montoCierreReal ?? 0) - separada)}',
          ]),
          columna('DIGITAL', [
            'Transferencia ${fmtPesos(totales.transferencia)}',
            'Tarjeta ${fmtPesos(totales.tarjeta)}',
            '${totales.ventas} venta${totales.ventas == 1 ? '' : 's'}',
          ]),
          columna(
            'QUIÉN',
            [
              'Abrió ${_usuarioCorto(caja.abiertaPor)}',
              'Cerró ${_usuarioCorto(caja.cerradaPor)}',
              if (caja.notaVisible != null) 'Nota: ${caja.notaVisible}',
            ],
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: OutlinedButton(
                onPressed: onMarcarError,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AbakoColors.textLabel,
                  backgroundColor: AbakoColors.surface,
                  side: BorderSide(
                    color: AbakoColors.inputBorder,
                    width: 1.5,
                  ),
                  minimumSize: const Size(0, 40),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                child: Text(
                  caja.esCierreError
                      ? 'Volver a contarla'
                      : 'Marcar como cierre por error',
                  style: txtBody(13, weight: FontWeight.w600),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
