import 'dart:convert';
import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:byls_app/services/sesion.dart';

/// Caché JSON de las respuestas `GET` en SharedPreferences (RF-29).
///
/// Cada entrada se guarda bajo una clave derivada de la ruta y el query
/// (con las claves del query ordenadas, para que el mismo filtro siempre
/// produzca la misma clave) y lleva la marca de tiempo en la que se guardó.
///
/// Todo queda separado por usuario (`uid`): dos personas que usen el mismo
/// teléfono nunca comparten caché. Al cerrar sesión se borra con
/// [limpiarTodo].
class AlmacenLocal {
  static final Object _duenoZona = Object();
  static Future<T> paraUsuario<T>(String uid, Future<T> Function() accion) =>
      runZoned(accion, zoneValues: {_duenoZona: uid});
  static const String _prefijo = 'byls_cache_decimal_v1';

  /// Usuario dueño de la caché actual. Sin sesión no se cachea nada.
  static String get _uid => Zone.current[_duenoZona] as String? ?? Sesion.usuario?.id ?? 'anon';

  static String _claveDe(String uid, String ruta, Map<String, dynamic>? query) {
    final limpio = <String, String>{};
    query?.forEach((k, v) {
      if (v != null) limpio[k] = v.toString();
    });
    final entradas = limpio.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    // Se codifican clave y valor: un '&' o '=' dentro de un valor no debe
    // romper al separar la clave de vuelta en ruta y query.
    final cola = entradas.isEmpty
        ? ''
        : '?${entradas.map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}').join('&')}';
    return '${_prefijo}_${uid}_$ruta$cola';
  }

  static String get _prefijoActual => '${_prefijo}_${_uid}_';

  /// Guarda (o reemplaza) la respuesta de `ruta?query` con la hora actual.
  static Future<void> guardar(
      String ruta, Map<String, dynamic>? query, dynamic datos) async {
    if (!Sesion.activa) return;
    final uid = _uid;
    final prefs = await SharedPreferences.getInstance();
    final entrada = jsonEncode({
      'ts': DateTime.now().millisecondsSinceEpoch,
      'datos': datos,
    });
    await prefs.setString(_claveDe(uid, ruta, query), entrada);
  }

  /// Devuelve la entrada guardada o `null` si no existe / está corrupta.
  static Future<({int ts, dynamic datos})?> leer(
      String ruta, Map<String, dynamic>? query) async {
    if (!Sesion.activa) return null;
    final uid = _uid;
    final prefs = await SharedPreferences.getInstance();
    return _leerClave(prefs, _claveDe(uid, ruta, query));
  }

  static ({int ts, dynamic datos})? _leerClave(
      SharedPreferences prefs, String clave) {
    final crudo = prefs.getString(clave);
    if (crudo == null) return null;
    try {
      final entrada = jsonDecode(crudo) as Map<String, dynamic>;
      return (ts: (entrada['ts'] as num).toInt(), datos: entrada['datos']);
    } catch (_) {
      return null;
    }
  }

  /// Claves cacheadas del usuario actual.
  static Future<List<String>> claves() async {
    final prefs = await SharedPreferences.getInstance();
    final prefijo = _prefijoActual;
    return prefs.getKeys().where((k) => k.startsWith(prefijo)).toList()..sort();
  }

  /// Separa una clave de caché en su ruta y su query.
  ///
  /// No depende del usuario en sesión: la ruta es lo que va después del
  /// primer `/` de la clave (`byls_cache_<uid><ruta>...`).
  static ({String ruta, Map<String, dynamic> query}) descomponer(String clave) {
    final inicioRuta = clave.indexOf('/');
    if (inicioRuta < 0) return (ruta: clave, query: <String, dynamic>{});
    final resto = clave.substring(inicioRuta);
    final indice = resto.indexOf('?');
    if (indice < 0) return (ruta: resto, query: <String, dynamic>{});
    final query = <String, dynamic>{};
    for (final par in resto.substring(indice + 1).split('&')) {
      if (par.isEmpty) continue;
      final corte = par.indexOf('=');
      if (corte < 0) continue;
      query[Uri.decodeQueryComponent(par.substring(0, corte))] =
          Uri.decodeQueryComponent(par.substring(corte + 1));
    }
    return (ruta: resto.substring(0, indice), query: query);
  }

  /// Aplica [mutar] a todas las entradas cacheadas cuya ruta empiece por
  /// [rutaPrefijo] y vuelve a guardarlas. Usado por la actualización optimista.
  ///
  /// Un error al reescribir una entrada concreta no detiene las demás: la cola
  /// sigue siendo la fuente de verdad y el refresco tras sincronizar corrige.
  static Future<void> mutar(
    String rutaPrefijo,
    void Function(String clave, dynamic datos) mutar,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final prefijo = '$_prefijoActual$rutaPrefijo';
    for (final clave
        in prefs.getKeys().where((k) => _coincide(k, prefijo)).toList()) {
      try {
        final crudo = prefs.getString(clave);
        if (crudo == null) continue;
        final entrada = jsonDecode(crudo) as Map<String, dynamic>;
        mutar(clave, entrada['datos']);
        await prefs.setString(clave, jsonEncode(entrada));
      } catch (_) {
        // Entrada con forma inesperada: se ignora.
      }
    }
  }

  /// Borra una entrada exacta (misma ruta y query).
  static Future<void> eliminar(String ruta,
      [Map<String, dynamic>? query]) async {
    if (!Sesion.activa) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_claveDe(_uid, ruta, query));
  }

  /// Borra todas las entradas del usuario cuya ruta empiece por [rutaPrefijo].
  static Future<void> invalidarPorPrefijo(String rutaPrefijo) async {
    final prefs = await SharedPreferences.getInstance();
    final prefijo = '$_prefijoActual$rutaPrefijo';
    for (final clave
        in prefs.getKeys().where((k) => _coincide(k, prefijo)).toList()) {
      await prefs.remove(clave);
    }
  }

  /// Borra todas las entradas del usuario actual (cierre de sesión).
  static Future<void> limpiarTodo() async {
    final prefs = await SharedPreferences.getInstance();
    final prefijo = _prefijoActual;
    for (final clave
        in prefs.getKeys().where((k) => k.startsWith(prefijo) || k.startsWith('byls_cache_${_uid}_')).toList()) {
      await prefs.remove(clave);
    }
  }

  /// `true` si [clave] es exactamente [prefijo] o continúa en `?` o `/`
  /// (así `/cuentas` no se come a `/cuentas-viejas`).
  static bool _coincide(String clave, String prefijo) {
    if (!clave.startsWith(prefijo)) return false;
    if (clave.length == prefijo.length) return true;
    final siguiente = clave[prefijo.length];
    return siguiente == '?' || siguiente == '/';
  }
}
