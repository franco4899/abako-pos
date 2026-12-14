import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'actualizaciones/actualizacion_gate.dart';
import 'animaciones/abako_theme.dart';
import 'animaciones/splash_screen.dart';
import 'auth_gate.dart';
import 'db.dart';
import 'powersync_config.dart';
import 'theme/abako_colors.dart';
import 'theme/tema_app.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await sb.Supabase.initialize(
    url: supabaseUrl,
    publishableKey: supabaseAnonKey,
    // Implicit flow (no PKCE): la app no usa OAuth, y el link de recuperación
    // de contraseña lo tiene que poder completar un navegador cualquiera, no
    // solo este mismo dispositivo (PKCE ata el code a un verifier local).
    authOptions: const sb.FlutterAuthClientOptions(
      authFlowType: sb.AuthFlowType.implicit,
    ),
  );
  await TemaApp.instancia.cargar(); // claro / oscuro antes del primer frame
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final tema = TemaApp.instancia;
    return ListenableBuilder(
      listenable: tema,
      builder: (context, _) => MaterialApp(
        title: 'Stock y Ventas',
        theme: tema.tema,
        locale: const Locale('es', 'AR'),
        supportedLocales: const [Locale('es', 'AR'), Locale('es')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // Íconos de la barra de estado claros u oscuros según el fondo.
        builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: AbakoColors.oscuro ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
          child: child!,
        ),
        home: const _Arranque(),
      ),
    );
  }
}

/// Splash animado (lib/animaciones/splash_screen.dart) mientras se abre la
/// base; después la app aparece en un círculo desde el centro.
class _Arranque extends StatefulWidget {
  const _Arranque();

  @override
  State<_Arranque> createState() => _ArranqueState();
}

class _ArranqueState extends State<_Arranque> {
  // Con sesión guardada se aprovecha el splash para abrir la base. Sin sesión
  // no hay nada que cargar: el splash dura solo su animación.
  late final Future<void> _carga =
      sb.Supabase.instance.client.auth.currentSession != null ? openDatabase() : Future.value();

  @override
  Widget build(BuildContext context) {
    return AbakoSplash(
      ready: _carga,
      onFinished: () => Navigator.of(context).pushReplacement(
        CircleRevealRoute(builder: (_) => const ActualizacionGate(child: AuthGate())),
      ),
    );
  }
}
