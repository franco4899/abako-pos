import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'animaciones/biometric_unlock.dart';
import 'animaciones/sync_status.dart';
import 'db.dart';
import 'screens/login_page.dart';
import 'shell/app_shell.dart';
import 'theme/abako_colors.dart';

// Umbral acordado con Franco (2026-09-01): si la app estuvo en segundo plano
// menos que esto, no se pide huella al volver; si estuvo más, sí.
const _umbralInactividad = Duration(minutes: 5);

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  final _localAuth = LocalAuthentication();
  DateTime? _pausadaEn;
  bool _bloqueada = false;
  String _nombre = '';

  /// Al abrir con sesión guardada se pide huella (Franco 2026-11-21). Mientras
  /// se averigua si el equipo tiene huella no se muestra la app, para que no
  /// aparezca un instante antes del bloqueo.
  late bool _verificando = _haySesion;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_verificando) _bloquearSiHayHuella();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _haySesion => sb.Supabase.instance.client.auth.currentSession != null;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `hidden` (minimizar en desktop) y `paused` (fondo en Android) se
    // tratan igual como "se fue a segundo plano".
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (_haySesion) _pausadaEn ??= DateTime.now();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      final pausadaEn = _pausadaEn;
      _pausadaEn = null;
      if (!_haySesion || pausadaEn == null || _bloqueada) return;
      if (DateTime.now().difference(pausadaEn) >= _umbralInactividad) {
        _bloquearSiHayHuella();
      }
    }
  }

  Future<void> _bloquearSiHayHuella() async {
    var bloquear = false;
    try {
      // Sin biometría configurada en el dispositivo se deja entrar igual
      // (decisión de Franco 2026-09-01).
      bloquear = await _localAuth.isDeviceSupported() && await _localAuth.canCheckBiometrics;
    } catch (_) {
      bloquear = false; // sensor no disponible / error de plataforma
    }
    final nombre = bloquear ? await _nombreUsuario() : _nombre;
    if (!mounted) return;
    setState(() {
      _verificando = false;
      _bloqueada = bloquear;
      _nombre = nombre;
    });
  }

  /// Nombre del perfil (o la parte del email antes de la @) para el saludo.
  Future<String> _nombreUsuario() async {
    final user = sb.Supabase.instance.client.auth.currentUser;
    final email = user?.email ?? '';
    try {
      await openDatabase();
      final fila = await db.getOptional('SELECT nombre FROM perfiles WHERE id = ?', [user?.id]);
      final nombre = (fila?['nombre'] as String?)?.trim() ?? '';
      if (nombre.isNotEmpty) return nombre;
    } catch (_) {
      // Sin base todavía: alcanza con el email.
    }
    return email.split('@').first;
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<sb.AuthState>(
      stream: sb.Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session = sb.Supabase.instance.client.auth.currentSession;
        if (session == null) {
          _bloqueada = false;
          _verificando = false;
          return const LoginPage();
        }
        if (_verificando) {
          // Mismo verde que el final del splash: no se nota el paso.
          return Scaffold(backgroundColor: AbakoColors.panelGreen);
        }
        if (_bloqueada) {
          return BiometricUnlockScreen(
            userName: _nombre,
            onUnlocked: () => setState(() => _bloqueada = false),
            // Volver al login: cerrar sesión (los datos locales quedan).
            onUsePassword: () => sb.Supabase.instance.client.auth.signOut(),
          );
        }
        return FutureBuilder<void>(
          future: openDatabase(),
          builder: (context, dbSnapshot) {
            if (dbSnapshot.connectionState != ConnectionState.done) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }
            return _PrimeraSincronizacion(child: SyncToastHost(db: db, child: const AppShell()));
          },
        );
      },
    );
  }
}

/// Después del login en un equipo sin datos (instalación nueva) muestra la
/// pantalla "Preparando tu negocio" mientras PowerSync baja todo por primera
/// vez. Si el equipo ya tiene datos, entra directo: no se bloquea a nadie que
/// abra la app sin internet.
class _PrimeraSincronizacion extends StatefulWidget {
  const _PrimeraSincronizacion({required this.child});
  final Widget child;

  @override
  State<_PrimeraSincronizacion> createState() => _PrimeraSincronizacionState();
}

class _PrimeraSincronizacionState extends State<_PrimeraSincronizacion> {
  late final Future<bool> _hayDatos = _tieneDatos();
  bool _lista = false;

  static Future<bool> _tieneDatos() async {
    if (db.currentStatus.hasSynced == true) return true;
    try {
      return (await db.getOptional('SELECT 1 FROM productos LIMIT 1')) != null;
    } catch (_) {
      return true; // ante la duda, no bloquear
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_lista) return widget.child;
    return FutureBuilder<bool>(
      future: _hayDatos,
      builder: (context, snap) {
        if (!snap.hasData) return Scaffold(backgroundColor: AbakoColors.panelGreen);
        if (snap.data!) return widget.child;
        return InitialSyncScreen(db: db, onDone: () => setState(() => _lista = true));
      },
    );
  }
}
