import 'package:byls_app/services/sesion.dart';
import 'package:byls_app/models/cuenta_model.dart';
import 'package:byls_app/models/presupuesto_model.dart';
import 'package:byls_app/models/transacciones_model.dart';
import 'package:byls_app/src/pages/notificaciones.dart';
import 'package:byls_app/src/pages/preferencias.dart';
import 'package:byls_app/src/pages/presupuesto_detalle.dart';
import 'package:byls_app/src/pages/presupuesto_form.dart';
import 'package:byls_app/src/pages/presupuestos.dart';
import 'package:byls_app/src/pages/reportes_financieros.dart';
import 'package:byls_app/src/pages/crearCategoria.dart';
import 'package:byls_app/src/pages/currencyConvert.dart';
import 'package:byls_app/src/pages/home.dart';
import 'package:byls_app/src/pages/accountsForm.dart';
import 'package:byls_app/src/pages/reportsUser.dart';
import 'package:byls_app/src/pages/tranfersHistory.dart';
import 'package:byls_app/src/pages/transactionsAutomatics.dart';
import 'package:byls_app/src/pages/optionsSettings.dart';
import 'package:byls_app/src/pages/sigIn.dart';
import 'package:byls_app/src/pages/signUp.dart';
import 'package:byls_app/src/pages/resetPassword.dart';
import 'package:byls_app/src/pages/transaccion.dart';
import 'package:byls_app/src/pages/newPassword.dart';
import 'package:byls_app/src/pages/app_entry.dart';
import 'package:byls_app/src/pages/graphics.dart';
import 'package:byls_app/src/pages/transaccion_edit.dart';
import 'package:byls_app/src/pages/transfer_accounts.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class CustomRoutes {
  late final String matchedLocation;
  static String? _proteger(BuildContext context, GoRouterState state) {
    if (state.uri.path == '/restablecerPassword') {
      return state.extra is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(state.extra as String) ? null : '/signIn';
    }
    const publicas = {'/signIn', '/signUp', '/resetPass'};
    return !Sesion.activa && !publicas.contains(state.uri.path) ? '/signIn' : null;
  }
  static final GoRouter router = GoRouter(
    routes: _routes, // Lista de rutas
    redirect: _proteger,
    //errorBuilder: (context, state) => ErrorScreen(),
    initialLocation: '/signIn', // Ruta inicial
    initialExtra: null, // Extra inicial
  );
  static final GoRouter routerInit = GoRouter(
    routes: _routes, // Lista de rutas
    redirect: _proteger,
    //errorBuilder: (context, state) => ErrorScreen(),
    initialLocation: '/app_entry', // Ruta inicial
    initialExtra: null, // Extra inicial
  );

  static final List<GoRoute> _routes = [
    GoRoute(
      path: '/signIn',
      pageBuilder: (context, state) => MaterialPage(
        key: state.pageKey,
        child: const SignIn(),
      ),
    ),
    GoRoute(
        path: '/app_entry',
        pageBuilder: (context, state) {
          final int? seleccionarVentana = state.extra as int?;
          return MaterialPage(
            key: state.pageKey,
            child: NavigationClass(seleccionarVentana: seleccionarVentana),
          );
        }),
    GoRoute(
      path: '/home',
      pageBuilder: (context, state) => MaterialPage(
        key: state.pageKey,
        child: const Home(),
      ),
    ),
    GoRoute(
      path: '/graficos',
      pageBuilder: (context, state) => MaterialPage(
        key: state.pageKey,
        child: const GraphicsView(),
      ),
    ),
    GoRoute(
      path: '/signUp',
      pageBuilder: (context, state) => MaterialPage(
        key: state.pageKey,
        child: const SignUp(),
      ),
    ),
    GoRoute(
      path: '/resetPass',
      pageBuilder: (context, state) => MaterialPage(
        key: state.pageKey,
        child: const ResetPass(),
      ),
    ),
    GoRoute(
      path: '/restablecerPassword',
      builder: (context, state) => NewPassword(permisoRecuperacion: state.extra as String),
    ),
    GoRoute(
      path: '/newPass',
      pageBuilder: (context, state) {
        return MaterialPage(
          key: state.pageKey,
          child: const NewPassword(),
        );
      },
    ),
    GoRoute(
      path: '/transaccion',
      pageBuilder: (context, state) {
        return MaterialPage(
          key: state.pageKey,
          child: const Transaccion(),
        );
      },
    ),
    GoRoute(
      path: '/transaccionEdit',
      pageBuilder: (context, state) {
        if (state.extra is! IncomeModel) return const MaterialPage(child: Scaffold(body: Center(child: Text('Selecciona un movimiento desde el historial'))));
        final IncomeModel transaccion = state.extra as IncomeModel;
        return MaterialPage(
          key: state.pageKey,
          child: TransaccionEdit(transaccion: transaccion),
        );
      },
    ),
    GoRoute(
      path: '/NuevaCuenta',
      pageBuilder: (context, state) {
        final CuentaModel? cuenta = state.extra as CuentaModel?;
        return MaterialPage(
          key: state.pageKey,
          child: NewAccountMoney(cuenta: cuenta),
        );
      },
    ),
    GoRoute(
      path: '/crearCategoria',
      pageBuilder: (context, state) {
        return MaterialPage(
          key: state.pageKey,
          child: CrearCategoriaScreen(),
        );
      },
    ),
    GoRoute(
      path: '/settings',
      pageBuilder: (context, state) {
        return MaterialPage(
          key: state.pageKey,
          child: const Opciones(),
        );
      },
    ),
    GoRoute(
      path: '/cambiarDivisas',
      pageBuilder: (context, state) {
        return MaterialPage(
          key: state.pageKey,
          child: const ConversorDivisas(),
        );
      },
    ),
    GoRoute(
      path: '/transferenciaCuentas',
      pageBuilder: (context, state) {
        return MaterialPage(
          key: state.pageKey,
          child: const TransferAccounts(),
        );
      },
    ),
    GoRoute(
      path: '/configurarNotificaciones',
      pageBuilder: (context, state) {
        if (state.extra is! Map<String, dynamic>) return const MaterialPage(child: Scaffold(body: Center(child: Text('Selecciona un movimiento para programar el pago'))));
        final Map<String, dynamic> parametrosTransaccion =
            state.extra as Map<String, dynamic>;
        return MaterialPage(
          key: state.pageKey,
          child: NotificationsTransactions(
            idCuenta: parametrosTransaccion['idCuenta'],
            descripcionTransaccion: parametrosTransaccion['descripcion'],
            categoriaSeleccionada: parametrosTransaccion['categoria'],
            montoTransaccion: parametrosTransaccion['cantidad'],
            tipoTransaccion: parametrosTransaccion['tipoTransaccion'],
            fechaTransaccion: parametrosTransaccion['fecha'],
          ),
        );
      },
    ),
    GoRoute(
        path: '/reporte',
        pageBuilder: (context, state) {
          return MaterialPage(key: state.pageKey, child: const ReportsUser());
        }),
    GoRoute(
        path: '/historialTransferencias',
        pageBuilder: (context, state) {
          return MaterialPage(
              key: state.pageKey, child: const TranfersHistory());
        }),
    // Fase 5: presupuestos, notificaciones, preferencias y reportes financieros.
    // Se abren con push (vuelta atrás natural); el detalle acepta el modelo
    // (desde la lista) o solo el id (desde una notificación).
    GoRoute(
      path: '/presupuestos',
      pageBuilder: (context, state) => MaterialPage(
        key: state.pageKey,
        child: const PresupuestosPage(),
      ),
    ),
    GoRoute(
      path: '/presupuestoForm',
      pageBuilder: (context, state) {
        final presupuesto = state.extra as PresupuestoModel?;
        return MaterialPage(
          key: state.pageKey,
          child: PresupuestoForm(presupuesto: presupuesto),
        );
      },
    ),
    GoRoute(
      path: '/presupuestoDetalle',
      pageBuilder: (context, state) {
        final extra = state.extra;
        return MaterialPage(
          key: state.pageKey,
          child: extra is PresupuestoModel
              ? PresupuestoDetalle(presupuesto: extra)
              : PresupuestoDetalle(presupuestoId: extra?.toString() ?? ''),
        );
      },
    ),
    GoRoute(
      path: '/notificaciones',
      pageBuilder: (context, state) => MaterialPage(
        key: state.pageKey,
        child: const NotificacionesPage(),
      ),
    ),
    GoRoute(
      path: '/preferencias',
      pageBuilder: (context, state) => MaterialPage(
        key: state.pageKey,
        child: const PreferenciasPage(),
      ),
    ),
    GoRoute(
      path: '/reportesFinancieros',
      pageBuilder: (context, state) => MaterialPage(
        key: state.pageKey,
        child: const ReportesFinancierosPage(),
      ),
    ),
  ];
}
