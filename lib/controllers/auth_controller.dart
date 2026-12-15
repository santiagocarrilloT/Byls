import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/offline/sync_service.dart';
import 'package:byls_app/services/sesion.dart';

// Controladores para la sesión del usuario.
// Antes usaba Supabase Auth; ahora los usuarios viven en MongoDB (colección
// "usuarios") y el backend entrega un token JWT.
class AuthController {
  static const String recuperacionNoDisponible =
      'La recuperación de contraseña solo está disponible en una demostración local aislada habilitada.';

  Future<void> signInCt(String email, String password) async {
    final r = await ApiService.post(
        '/auth/login', {'email': email.trim(), 'password': password});
    await Sesion.guardar(r['token'], r['usuario']);
    await SyncService.iniciar();
  }

  // Crea el usuario y deja la sesión iniciada (ya no hay correo de confirmación).
  Future<void> signUpCt(String email, String password) async {
    final r = await ApiService.post(
        '/auth/registro', {'email': email.trim(), 'password': password});
    await Sesion.guardar(r['token'], r['usuario']);
    await SyncService.iniciar();
  }

  Future<void> signOutCt() async {
    final uid = Sesion.usuario?.id;
    if (uid != null) await SyncService.cerrarSesionLocal(uid);
    await Sesion.cerrar();
  }

  Future<void> resetPasswordCt(String email) async {
    await ApiService.post('/auth/recuperar', {'email': email.trim()});
  }

  // El permiso es opaco y solo sirve para restablecer, nunca se guarda como sesión.
  Future<String> verifyOTPandChangePassword(String otp, String email) async {
    final r = await ApiService.post('/auth/verificar-codigo',
        {'email': email.trim(), 'codigo': otp});
    final permiso = r is Map ? r['permiso'] : null;
    if (permiso is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(permiso)) {
      throw ApiException(400, 'Respuesta de recuperación inválida');
    }
    return permiso;
  }

  Future<void> restablecerPasswordCt(String permiso, String nueva, String confirmacion) async {
    await ApiService.post('/auth/restablecer-password',
        {'permiso': permiso, 'nueva': nueva, 'confirmacion': confirmacion});
    await signOutCt();
  }

  Future<void> updatePasswordCt(String newPassword) async {
    if (!Sesion.activa) throw Exception('No hay una sesión activa');
    await ApiService.post('/auth/cambiar-password', {'nueva': newPassword});
    await signOutCt();
  }

  UsuarioSesion? get currentUser => Sesion.usuario;

  // Revisa si hay una sesión guardada y si el backend la sigue aceptando.
  Future<bool> verifySesion() async {
    await Sesion.cargar();
    if (!Sesion.activa) return false;
    try {
      await ApiService.get('/auth/yo');
      return true;
    } on ApiException catch (e) {
      if (e.status == 401) {
        final uid = Sesion.usuario?.id;
        if (uid != null) await SyncService.cerrarSesionLocal(uid);
        await Sesion.cerrar();
        return false;
      }
      return true;
    } catch (_) {
      // Backend apagado o sin red: se conserva la sesión guardada.
      return true;
    }
  }
}
