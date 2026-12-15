import 'package:byls_app/services/notification_service.dart';
import 'package:flutter/material.dart';
import 'src/App.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tzlocal;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  //await Uniservices.init();

  //Configurar Zona Horaria de la aplicación (Para notificaciones locales)
  tz.initializeTimeZones();
  tzlocal.setLocalLocation(tzlocal.getLocation('America/Bogota'));

  //Inicialización notificaciones locales (Android)
  try { await NotificationService.inicializacion(); } catch (_) {
    debugPrint('Recordatorios locales no disponibles; las operaciones financieras siguen activas.');
  }


  // Inicialización de la aplicación
  runApp(const MyApp());
}
