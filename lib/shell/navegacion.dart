import 'package:flutter/foundation.dart';

/// Índices de las secciones del shell (mismo orden que `_navItems` en
/// app_shell.dart).
abstract final class Secciones {
  static const inicio = 0;
  static const venta = 1;
  static const caja = 2;
  static const inventario = 3;
}

/// Pedido de una pantalla para cambiar de sección dentro del shell (en vez
/// de apilar otra copia de la pantalla con Navigator.push). [filtroStock]
/// ('agotado' | 'bajo') lo aplica Inventario al abrirse.
class PedidoNavegacion {
  const PedidoNavegacion(this.seccion, {this.filtroStock});
  final int seccion;
  final String? filtroStock;
}

final pedidoNavegacion = ValueNotifier<PedidoNavegacion?>(null);

void irASeccion(int seccion, {String? filtroStock}) =>
    pedidoNavegacion.value = PedidoNavegacion(seccion, filtroStock: filtroStock);
