import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:uuid/uuid.dart';

import '../db.dart';
import 'formato.dart';

/// Anular una venta cobrada en efectivo en una caja que YA SE CERRÓ: la plata
/// que se le devuelve al cliente sale del cajón de la caja abierta, pero esa
/// caja no la conocía (la venta no era suya) y al cerrar daba un faltante
/// fantasma. Se registra como un retiro automático en la caja abierta.
///
/// Si la venta es de la caja abierta no hace falta: al quedar anulada deja de
/// sumarse en el efectivo vendido. Sin caja abierta no hay dónde anotarlo.
class DevolucionEnCaja {
  DevolucionEnCaja({
    required this.cajaId,
    required this.monto,
    required this.motivo,
  });
  final String cajaId;
  final double monto;
  final String motivo;

  /// Se ejecuta dentro de la misma transacción que la anulación
  /// (`tx.execute`), así no queda una sin la otra.
  Future<void> registrar(
    Future<Object?> Function(String sql, [List<Object?> parameters]) execute,
    String ahora,
  ) => execute(
    '''INSERT INTO movimientos_caja (id, caja_id, tipo, monto, motivo, creado_por, creado_en)
       VALUES (?, ?, 'retiro', ?, ?, ?, ?)''',
    [
      const Uuid().v4(),
      cajaId,
      monto,
      motivo,
      sb.Supabase.instance.client.auth.currentUser?.email,
      ahora,
    ],
  );
}

/// Devuelve qué retiro registrar al anular [ventaId], o null si no
/// corresponde ninguno.
Future<DevolucionEnCaja?> devolucionPorAnulacion(String ventaId) async {
  final venta = await db.getOptional(
    'SELECT creado_en FROM ventas WHERE id = ?',
    [ventaId],
  );
  final caja = await db.getOptional(
    "SELECT id, creado_en FROM cajas WHERE estado = 'abierta' ORDER BY creado_en LIMIT 1",
  );
  if (venta == null || caja == null) return null;
  final fechaVenta = fechaLocal(venta['creado_en'] as String);
  if (!fechaVenta.isBefore(fechaLocal(caja['creado_en'] as String))) {
    return null;
  }
  final efectivo = await db.get(
    "SELECT COALESCE(SUM(CAST(monto AS REAL)), 0) AS total FROM pagos_venta WHERE venta_id = ? AND metodo = 'Efectivo'",
    [ventaId],
  );
  final monto = (efectivo['total'] as num).toDouble();
  if (monto <= 0) return null;
  final dd = fechaVenta.day.toString().padLeft(2, '0');
  final mm = fechaVenta.month.toString().padLeft(2, '0');
  final hh = fechaVenta.hour.toString().padLeft(2, '0');
  final min = fechaVenta.minute.toString().padLeft(2, '0');
  return DevolucionEnCaja(
    cajaId: caja['id'] as String,
    monto: monto,
    motivo: 'Anulación del ticket del $dd/$mm $hh:$min',
  );
}
