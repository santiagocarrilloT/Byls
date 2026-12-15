import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

class NotificationService {
  static final FlutterLocalNotificationsPlugin plugin =
      FlutterLocalNotificationsPlugin();

  static const AndroidNotificationDetails _detallesAndroid =
      AndroidNotificationDetails(
    'pagos_automaticos',
    'Pagos automáticos',
    channelDescription: 'Recordatorios de pagos y gastos programados',
  );

  static Future inicializacion() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    //Inicialización notificaciones locales (Android)
    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const InitializationSettings initializationSettings =
        InitializationSettings(android: initializationSettingsAndroid);

    await plugin.initialize(initializationSettings);
  }

  /// Programa un recordatorio local para [fecha].
  ///
  /// La transacción NO se crea en el teléfono: el backend la ejecuta en la
  /// fecha (transacciones_automaticas). Esto solo avisa al usuario.
  static Future programar(
    DateTime fecha, {
    required String titulo,
    required String cuerpo,
    int id = 0,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!fecha.isAfter(DateTime.now())) return;
    await plugin.zonedSchedule(
      id,
      titulo,
      cuerpo,
      tz.TZDateTime.from(fecha, tz.local),
      const NotificationDetails(android: _detallesAndroid),
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }
}
