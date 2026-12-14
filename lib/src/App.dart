import 'package:byls_app/controllers/Transaccion_provider.dart';
import 'package:byls_app/controllers/cuenta_controller.dart';
import 'package:byls_app/router/routes.dart';
import 'package:byls_app/services/offline/sync_service.dart';
import 'package:byls_app/services/sesion.dart';
import 'package:provider/provider.dart';
import 'package:byls_app/controllers/auth_controller.dart';
import 'package:byls_app/controllers/notificacion_controller.dart';
import 'package:flutter/material.dart';

class MyApp extends StatefulWidget {
  const MyApp({super.key});
  @override
  // ignore: library_private_types_in_public_api
  _MyAppState createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  late final Future<bool> _sesion;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sesion = _arrancar();
  }

  /// Restaura la sesión y, si hay usuario, arranca el modo offline (RF-29/30).
  Future<bool> _arrancar() async {
    await Sesion.cargar();
    // Antes de validar contra el backend: sin red, la validación falla rápido
    // y se conserva la sesión guardada en vez de esperar el timeout.
    await SyncService.preparar();
    final autenticado = await AuthController().verifySesion();
    if (autenticado && Sesion.activa) {
      await SyncService.iniciar();
    }
    return autenticado;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Al volver del segundo plano puede haber red nueva o la app quedó cerrada
    // a medias: se reenvía la cola y se refresca la caché.
    if (state == AppLifecycleState.resumed) {
      SyncService.sincronizar();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<CuentaController>(create: (_) => CuentaController()),
        ChangeNotifierProvider(create: (_) => TransaccionProvider()),
        Provider<AuthController>(
          create: (_) => AuthController(),
        ),
        // Compartido por el badge de Home y la página de notificaciones (RF-21).
        ChangeNotifierProvider(create: (_) => NotificacionController()),
      ],
      child: Builder(
        builder: (context) {
          return FutureBuilder<bool>(
            future: _sesion,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const MaterialApp(
                  debugShowCheckedModeBanner: false,
                  home: Scaffold(
                    backgroundColor: Color(0xFF006064),
                    body: Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    ),
                  ),
                );
              } else if (snapshot.hasError) {
                return const MaterialApp(
                  debugShowCheckedModeBanner: false,
                  home: Scaffold(
                    backgroundColor: Color(0xFF006064),
                    body: Center(
                      child: Text(
                        'Error al verificar autenticación',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                );
              } else if (snapshot.data == true) {
                return MaterialApp.router(
                  color: const Color(0xFF006064),
                  routerConfig: CustomRoutes.routerInit,
                  debugShowCheckedModeBanner: false,
                  title: "Byls",
                  theme: ThemeData(
                    scaffoldBackgroundColor: const Color(0xFF006064),
                    colorScheme: ColorScheme.fromSeed(
                      seedColor: const Color(0xFF047533),
                    ),
                  ),
                );
              } else {
                return MaterialApp.router(
                  color: const Color(0xFF006064),
                  routerConfig: CustomRoutes.router,
                  debugShowCheckedModeBanner: false,
                  title: "Byls",
                  theme: ThemeData(
                    scaffoldBackgroundColor: const Color(0xFF006064),
                    colorScheme: ColorScheme.fromSeed(
                      seedColor: const Color(0xFF047533),
                    ),
                  ),
                );
              }
            },
          );
        },
      ),
    );
  }
}
