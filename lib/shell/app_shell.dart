import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sqlite3/common.dart' hide Row;
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../db.dart';
import '../screens/ajustes_page.dart';
import '../screens/caja_page.dart';
import '../screens/clientes_page.dart';
import '../screens/inicio_page.dart';
import '../screens/inventario_page.dart';
import '../screens/reportes_page.dart';
import '../screens/venta_page.dart';
import '../theme/abako_colors.dart';
import '../utils/plataforma.dart';
import '../widgets/abako_logo.dart';
import '../widgets/atajos_dialog.dart';
import 'navegacion.dart';

class _NavItem {
  const _NavItem(this.label, this.icon, this.iconFilled, this.builder);
  final String label;
  final IconData icon;
  final IconData iconFilled;
  final WidgetBuilder builder;
}

// Sin `const` a propósito: así cada cambio de sección vuelve a correr el
// build de las páginas vivas en el IndexedStack (con su estado intacto) y se
// recalculan los rangos que dependen de DateTime.now() — "hoy" en Inicio, el
// período de Reportes — si la app quedó abierta pasada la medianoche.
// ignore_for_file: prefer_const_constructors
final _navItems = <_NavItem>[
  _NavItem('Inicio', Icons.home_outlined, Icons.home,
      (_) => InicioPage()),
  _NavItem('Punto de venta', Icons.shopping_bag_outlined, Icons.shopping_bag,
      (_) => VentaPage()),
  _NavItem('Caja', Icons.account_balance_wallet_outlined, Icons.account_balance_wallet,
      (_) => CajaPage()),
  _NavItem('Inventario', Icons.inventory_2_outlined, Icons.inventory_2,
      (_) => InventarioPage()),
  _NavItem('Reportes', Icons.bar_chart_outlined, Icons.bar_chart,
      (_) => ReportesPage()),
  _NavItem('Clientes', Icons.people_alt_outlined, Icons.people_alt,
      (_) => ClientesPage()),
  _NavItem('Ajustes', Icons.settings_outlined, Icons.settings,
      (_) => AjustesPage()),
];

// Ctrl + 1…7, en el orden de _navItems (fila de números y teclado numérico).
const _teclasSeccion = [
  [LogicalKeyboardKey.digit1, LogicalKeyboardKey.numpad1],
  [LogicalKeyboardKey.digit2, LogicalKeyboardKey.numpad2],
  [LogicalKeyboardKey.digit3, LogicalKeyboardKey.numpad3],
  [LogicalKeyboardKey.digit4, LogicalKeyboardKey.numpad4],
  [LogicalKeyboardKey.digit5, LogicalKeyboardKey.numpad5],
  [LogicalKeyboardKey.digit6, LogicalKeyboardKey.numpad6],
  [LogicalKeyboardKey.digit7, LogicalKeyboardKey.numpad7],
];

/// Shell de navegación persistente del diseño Abako: sidebar en escritorio,
/// barra inferior en móvil.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  // Las páginas ya visitadas quedan vivas en el IndexedStack para no perder
  // su estado al cambiar de sección (el carrito de VentaPage, sobre todo —
  // revisión UX #1). Se construyen recién la primera vez que se abren.
  final Set<int> _visitadas = {0};

  // Mantiene el estado si la ventana cruza el corte escritorio/móvil (el
  // stack cambia de lugar en el árbol entre el Row y el body directo).
  final _stackKey = GlobalKey();

  // Raíz de los atajos globales (#8): las teclas suben desde el foco, así que
  // el foco tiene que quedar siempre adentro de este nodo.
  final _shellFocus = FocusNode(debugLabel: 'shell');

  @override
  void initState() {
    super.initState();
    pedidoNavegacion.addListener(_onPedidoNavegacion);
  }

  @override
  void dispose() {
    pedidoNavegacion.removeListener(_onPedidoNavegacion);
    _shellFocus.dispose();
    super.dispose();
  }

  // Botones de otras pantallas que llevan a una sección (ej. "Ir a Caja" en
  // Inicio): se cambia de pestaña en vez de apilar otra copia con push.
  void _onPedidoNavegacion() {
    final pedido = pedidoNavegacion.value;
    if (pedido != null && pedido.seccion != _index) _select(pedido.seccion);
  }

  void _select(int i) {
    setState(() {
      _index = i;
      _visitadas.add(i);
    });
    if (!esEscritorio) return;
    // ExcludeFocus le saca el foco a la sección que se oculta y queda fuera
    // del shell. Las secciones que manejan su propio foco (Vender,
    // Inventario) lo piden después, en el mismo frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_shellFocus.hasFocus) _shellFocus.requestFocus();
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!esEscritorio || event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.f1) {
      mostrarAtajos(context);
      return KeyEventResult.handled;
    }
    if (HardwareKeyboard.instance.isControlPressed) {
      final i = _teclasSeccion.indexWhere((teclas) => teclas.contains(key));
      if (i >= 0 && i < _navItems.length) {
        _select(i);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Widget _pages(BuildContext context) {
    return IndexedStack(
      key: _stackKey,
      index: _index,
      children: [
        for (var i = 0; i < _navItems.length; i++)
          // Las páginas ocultas no toman foco (el lector USB tipea donde esté
          // el foco) ni corren animaciones.
          ExcludeFocus(
            excluding: i != _index,
            child: TickerMode(
              enabled: i == _index,
              child: _visitadas.contains(i)
                  ? _navItems[i].builder(context)
                  : const SizedBox.shrink(),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 900;
        return Focus(
          focusNode: _shellFocus,
          autofocus: esEscritorio,
          onKeyEvent: _onKey,
          child: Scaffold(
            backgroundColor: AbakoColors.creamOuter,
            body: isDesktop
                ? Row(
                    children: [
                      _Sidebar(index: _index, onSelect: _select),
                      Expanded(child: _pages(context)),
                    ],
                  )
                : _pages(context),
            bottomNavigationBar: isDesktop
                ? null
                : _BottomNav(index: _index, onSelect: _select),
          ),
        );
      },
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.index, required this.onSelect});
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final user = sb.Supabase.instance.client.auth.currentUser;
    final email = user?.email ?? '';

    return Container(
      width: 236,
      color: Colors.white,
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 0, 0, 0),
            child: AbakoLogo(dark: false, size: 34),
          ),
          const SizedBox(height: 30),
          for (var i = 0; i < _navItems.length; i++) _navTile(i),
          const Spacer(),
          InkWell(
            borderRadius: BorderRadius.circular(13),
            onTap: () => _showAccountMenu(context),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AbakoColors.creamOuter.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(13),
              ),
              // Nombre del perfil en vez del email (revisión UX #17); el
              // email queda de respaldo si el perfil no tiene nombre.
              child: StreamBuilder<ResultSet>(
                stream: db.watch('SELECT nombre FROM perfiles WHERE id = ?',
                    parameters: [user?.id]),
                builder: (context, perfilSnap) {
                  final perfil = perfilSnap.data?.firstOrNull?['nombre'] as String?;
                  final nombre = (perfil != null && perfil.trim().isNotEmpty) ? perfil.trim() : email;
                  final partes = nombre.split(RegExp(r'[\s@.]+')).where((p) => p.isNotEmpty).toList();
                  final initials = partes.isEmpty
                      ? '?'
                      : partes.take(perfil != null ? 2 : 1).map((p) => p[0].toUpperCase()).join();
                  return Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: AbakoColors.panelGreen,
                    child: Text(
                      initials,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          nombre,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AbakoColors.textDark,
                          ),
                        ),
                        StreamBuilder<ResultSet>(
                          stream: db.watch(
                              'SELECT nombre FROM configuracion_tienda ORDER BY creado_en LIMIT 1'),
                          builder: (context, snap) {
                            final nombre = (snap.hasData && snap.data!.isNotEmpty)
                                ? snap.data!.first['nombre'] as String? ?? 'Mi tienda'
                                : 'Mi tienda';
                            return Text(
                              nombre,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                color: AbakoColors.textFaint,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  // Pista de que la tarjeta abre un menú (UX #19).
                  const Icon(Icons.unfold_more, size: 18, color: AbakoColors.textMuted),
                ],
              );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showAccountMenu(BuildContext context) {
    final box = context.findRenderObject() as RenderBox;
    final offset = box.localToGlobal(Offset.zero);
    showMenu(
      context: context,
      position: RelativeRect.fromLTRB(
        offset.dx + 20,
        offset.dy + box.size.height - 70,
        offset.dx + box.size.width,
        offset.dy,
      ),
      items: [
        PopupMenuItem(
          onTap: () => sb.Supabase.instance.client.auth.signOut(),
          child: const Text('Cerrar sesión'),
        ),
      ],
    );
  }

  Widget _navTile(int i) {
    final item = _navItems[i];
    final selected = i == index;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Tooltip(
        message: 'Ctrl + ${i + 1}',
        waitDuration: const Duration(milliseconds: 600),
        child: Material(
        color: selected ? AbakoColors.statusOkBg : Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: () => onSelect(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Icon(
                  selected ? item.iconFilled : item.icon,
                  size: 21,
                  color: selected ? AbakoColors.statusOkText : AbakoColors.textMuted,
                ),
                const SizedBox(width: 13),
                Text(
                  item.label,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? AbakoColors.statusOkText : AbakoColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
        ),
      ),
    );
  }
}

// En mobile solo entran 4 ítems directos + "Más" (7 no entraban cómodos en
// pantallas angostas — ver sesión 2026-09-02, "Inventario" se cortaba en 2
// líneas). El sidebar de escritorio no se tocó: ahí sí entran los 7 sueltos.
const _navDirectos = [0, 1, 2, 3]; // Inicio, Punto de venta, Caja, Inventario
const _navAgrupados = [4, 5, 6]; // Reportes, Clientes, Ajustes → sheet "Más"

class _BottomNav extends StatelessWidget {
  const _BottomNav({required this.index, required this.onSelect});
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final masSeleccionado = _navAgrupados.contains(index);
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: AbakoColors.inputBorder)),
        ),
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
        child: Row(
          children: [
            for (final i in _navDirectos)
              Expanded(
                child: _BottomNavTile(
                  icon: i == index ? _navItems[i].iconFilled : _navItems[i].icon,
                  label: _navItems[i].label == 'Punto de venta' ? 'Vender' : _navItems[i].label,
                  selected: i == index,
                  onTap: () => onSelect(i),
                ),
              ),
            Expanded(
              child: _BottomNavTile(
                icon: Icons.more_horiz,
                label: 'Más',
                selected: masSeleccionado,
                onTap: () => _abrirMas(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _abrirMas(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(color: AbakoColors.inputBorder, borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(height: 8),
              for (final i in _navAgrupados)
                ListTile(
                  leading: Icon(i == index ? _navItems[i].iconFilled : _navItems[i].icon, color: AbakoColors.textDark),
                  title: Text(_navItems[i].label,
                      style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600, fontSize: 15, color: AbakoColors.textDark)),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    onSelect(i);
                  },
                ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.logout, color: AbakoColors.statusAgotadoText),
                title: Text('Cerrar sesión',
                    style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w600, fontSize: 15, color: AbakoColors.statusAgotadoText)),
                onTap: () {
                  Navigator.pop(sheetContext);
                  sb.Supabase.instance.client.auth.signOut();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}

class _BottomNavTile extends StatelessWidget {
  const _BottomNavTile({required this.icon, required this.label, required this.selected, required this.onTap});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AbakoColors.accentGreen : AbakoColors.textFaint;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(height: 3),
            Text(label,
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 10.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w600, color: color)),
          ],
        ),
      ),
    );
  }
}
