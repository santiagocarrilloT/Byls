import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/offline/sync_service.dart';
import 'package:byls_app/services/sesion.dart';

// Controladores para la sesión del usuario.
// Antes usaba Supabase Auth; ahora los usuarios viven en MongoDB (colección
// "usuarios") y el backend entrega un token JWT.
class AuthController {
  static const String recuperacionNoDisponible =
      'La recuperación de contraseña no está disponible: falta un canal de entrega verificado.';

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

  // BYLS-H02: deshabilitado hasta contar con un canal verificado. No enviar
  // credenciales ni aceptar respuestas de recuperación como sesiones normales.
  Future<void> resetPasswordCt(String email) async {
    throw ApiException(503, recuperacionNoDisponible);
  }

  Future<bool> verifyOTPandChangePassword(String otp, String email) async {
    throw ApiException(503, recuperacionNoDisponible);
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
