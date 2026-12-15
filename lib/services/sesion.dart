import 'package:shared_preferences/shared_preferences.dart';

/// Usuario que inició sesión (antes venía de Supabase Auth).
class UsuarioSesion {
  final String id; // ObjectId del documento en la colección "usuarios"
  final String email;
  const UsuarioSesion({required this.id, required this.email});
}

/// Sesión solo en memoria: al reiniciar se requiere login. No persistir JWT
/// sin almacenamiento seguro; la cola financiera se conserva por usuario.
class Sesion {
  static const _kToken = 'byls_token';
  static const _kId = 'byls_usuario_id';
  static const _kEmail = 'byls_usuario_email';

  static String? token;
  static UsuarioSesion? usuario;

  static bool get activa => token != null && usuario != null;

  /// Elimina credenciales antiguas sin protección al iniciar.
  static Future<void> cargar() async {
    final prefs = await SharedPreferences.getInstance();
    // No restaurar credenciales antiguas guardadas sin protección.
    await prefs.remove(_kToken);
    await prefs.remove(_kId);
    await prefs.remove(_kEmail);
  }

  static Future<void> guardar(String nuevoToken, Map<String, dynamic> datosUsuario) async {
    token = nuevoToken;
    usuario = UsuarioSesion(id: datosUsuario['id'], email: datosUsuario['email']);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kToken);
    await prefs.remove(_kId);
    await prefs.remove(_kEmail);
  }

  static Future<void> cerrar() async {
    token = null;
    usuario = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kToken);
    await prefs.remove(_kId);
    await prefs.remove(_kEmail);
  }
}
