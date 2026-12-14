import 'package:byls_app/models/notificacion_model.dart';
import 'package:byls_app/services/api_service.dart';
import 'package:flutter/foundation.dart';

/// Notificaciones del backend (RF-21).
///
/// Es `ChangeNotifier` y se registra una sola vez en `App.dart`: el badge del
/// AppBar de Home y la página de notificaciones comparten este estado, así
/// marcar una como leída en la página baja el badge sin recargar Home.
class NotificacionController extends ChangeNotifier {
  List<NotificacionModel> notificaciones = [];
  int noLeidas = 0;
  bool cargando = false;
  String? error;

  Future<void> cargar() async {
    cargando = true;
    error = null;
    notifyListeners();
    try {
      final datos = await ApiService.get('/notificaciones');
      notificaciones = (datos as List<dynamic>)
          .map((n) => NotificacionModel.fromMap(n as Map<String, dynamic>))
          .toList();
      noLeidas = notificaciones.where((n) => !n.leida).length;
    } catch (e) {
      error = e.toString();
    } finally {
      cargando = false;
      notifyListeners();
    }
  }

  /// Refresca solo el conteo del badge (Home al iniciar / al volver).
  /// No toca la lista ya cargada por la página.
  Future<void> actualizarConteo() async {
    try {
      final datos =
          await ApiService.get('/notificaciones', query: {'leida': 'false'});
      noLeidas = (datos as List<dynamic>).length;
      notifyListeners();
    } catch (_) {
      // Sin red el GET devuelve la caché si existe; si no, se conserva el conteo.
    }
  }

  Future<void> marcarLeida(String id) async {
    await ApiService.patch('/notificaciones/$id/leida', {'leida': true});
    final i = notificaciones.indexWhere((n) => n.id == id);
    if (i >= 0 && !notificaciones[i].leida) {
      notificaciones[i] = notificaciones[i].conLeida(true);
      noLeidas = (noLeidas - 1).clamp(0, 1 << 30);
    }
    notifyListeners();
  }

  Future<void> marcarTodas() async {
    await ApiService.post('/notificaciones/leer-todas', {});
    notificaciones = [for (final n in notificaciones) n.conLeida(true)];
    noLeidas = 0;
    notifyListeners();
  }

  Future<void> eliminar(String id) async {
    await ApiService.delete('/notificaciones/$id');
    final i = notificaciones.indexWhere((n) => n.id == id);
    if (i >= 0) {
      if (!notificaciones[i].leida) noLeidas = (noLeidas - 1).clamp(0, 1 << 30);
      notificaciones.removeAt(i);
    }
    notifyListeners();
  }
}
