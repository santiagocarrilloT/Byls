import 'package:byls_app/utils/dinero.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'package:byls_app/services/offline/actualizacion_optimista.dart';
import 'package:byls_app/services/offline/almacen_local.dart';
import 'package:byls_app/services/offline/cola_sincronizacion.dart';
import 'package:byls_app/services/sesion.dart';

/// Cliente HTTP para la API de Byls (backend Node + MongoDB).
///
/// La app ya NO habla directo con la base de datos: todas las consultas
/// (get, post, put, delete) pasan por el backend en `backend/`.
///
/// URL del backend:
///   - Por defecto: http://10.0.2.2:3000/api en el emulador de Android
///     (10.0.2.2 es el "localhost" del PC visto desde el emulador) y
///     http://localhost:3000/api en web, Windows, macOS, Linux e iOS simulador.
///   - Para un celular físico o el servidor desplegado:
///       flutter run --dart-define=API_URL=http://192.168.1.50:3000/api
///
/// Modo offline (RF-29/30):
///   - Los `GET` que fallan por red devuelven la última copia guardada en
///     [AlmacenLocal]. `/auth/*` queda fuera para no ocultar un 401.
///   - Las escrituras a transacciones, transferencias, cuentas y categorías se
///     encolan en [ColaSincronizacion] y se aplican de inmediato sobre la caché
///     ([ActualizacionOptimista]) cuando no hay red. El resto de rutas
///     (auth, pagos automáticos, conversión de divisas, presupuestos,
///     notificaciones) conserva el comportamiento de siempre.
class ApiService {
  static const String _urlDefinida = String.fromEnvironment('API_URL');

  /// Base alternativa para las pruebas (servidor HTTP local); en la app es
  /// `null` y se usa [baseUrl] normal.
  @visibleForTesting
  static String? baseUrlOverride;

  static String get baseUrl {
    if (baseUrlOverride != null) return baseUrlOverride!;
    if (_urlDefinida.isNotEmpty) {
      final destino = Uri.parse(_urlDefinida);
      final partes = destino.host.split('.').map(int.tryParse).toList();
      final ipv4 = partes.length == 4 && partes.every((n) => n != null && n >= 0 && n <= 255);
      final local = ['localhost', '127.0.0.1', '::1'].contains(destino.host) ||
          (ipv4 && (partes[0] == 10 || (partes[0] == 192 && partes[1] == 168) ||
              (partes[0] == 172 && partes[1]! >= 16 && partes[1]! <= 31)));
      if (destino.scheme != 'https' && (kReleaseMode || destino.scheme != 'http' || !local)) {
        throw StateError('La configuración de entrega requiere API_URL con HTTPS');
      }
      return _urlDefinida;
    }
    if (kReleaseMode) throw StateError('Configura API_URL con HTTPS para la entrega');
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:3000/api';
    }
    return 'http://localhost:3000/api';
  }

  static const Duration _timeout = Duration(seconds: 20);

  /// Bases cuyas escrituras se pueden encolar sin conexión.
  static const List<String> _basesEncolables = [
    '/transacciones',
    '/transferencias',
    '/cuentas',
    '/categorias',
  ];

  // ---------------------------------------------------------------------------
  // Puntos de inyección (los registra SyncService; las pruebas los sustituyen).
  // ---------------------------------------------------------------------------

  /// Estado de conectividad que publica SyncService. Si responde `false`, las
  /// llamadas van directo a caché/cola sin esperar el timeout de la red.
  static bool Function()? proveedorOnline;

  /// Guarda una escritura pendiente. Lo registra SyncService.
  static Future<bool> Function(OperacionPendiente operacion)? encolador;

  /// Transporte HTTP alternativo (pruebas). Si es `null` se usa `http`.
  static Future<dynamic> Function(
    String metodo,
    String ruta, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? cuerpo,
  })? transporte;

  static Map<String, String> _headers() {
    // Token JWT que entrega el backend al iniciar sesión (usuarios en MongoDB).
    final token = Sesion.token;
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  static Uri _uri(String ruta, [Map<String, dynamic>? query]) {
    final limpio = <String, String>{};
    query?.forEach((k, v) {
      if (v != null) limpio[k] = v.toString();
    });
    return Uri.parse('$baseUrl$ruta')
        .replace(queryParameters: limpio.isEmpty ? null : limpio);
  }

  static dynamic _procesar(http.Response r) {
    final texto = r.bodyBytes.isEmpty ? '' : utf8.decode(r.bodyBytes);
    final exito = r.statusCode >= 200 && r.statusCode < 300;

    if (!exito) {
      // Un proxy puede devolver HTML (502, 503...): se informa el código en
      // vez de reventar con un FormatException al decodificar.
      var mensaje = 'Error ${r.statusCode}';
      try {
        final cuerpo = texto.isEmpty ? null : jsonDecode(texto);
        if (cuerpo is Map && cuerpo['error'] != null) {
          mensaje = cuerpo['error'].toString();
        }
      } catch (_) {
        // Cuerpo no JSON: se conserva el mensaje genérico con el código.
      }
      throw ApiException(r.statusCode, mensaje);
    }

    if (texto.isEmpty) return null;
    return jsonDecode(texto);
  }

  // ---------------------------------------------------------------------------
  // Transporte
  // ---------------------------------------------------------------------------

  static Future<dynamic> _real(
    String metodo,
    String ruta, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? cuerpo,
  }) async {
    final uri = _uri(ruta, query);
    final http.Response r;
    switch (metodo) {
      case 'POST':
        r = await http
            .post(uri, headers: _headers(), body: jsonEncode(cuerpo ?? {}))
            .timeout(_timeout);
      case 'PUT':
        r = await http
            .put(uri, headers: _headers(), body: jsonEncode(cuerpo ?? {}))
            .timeout(_timeout);
      case 'PATCH':
        r = await http
            .patch(uri, headers: _headers(), body: jsonEncode(cuerpo ?? {}))
            .timeout(_timeout);
      case 'DELETE':
        r = await http.delete(uri, headers: _headers()).timeout(_timeout);
      default:
        r = await http.get(uri, headers: _headers()).timeout(_timeout);
    }
    return _procesar(r);
  }

  static Future<dynamic> _enviar(
    String metodo,
    String ruta, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? cuerpo,
  }) {
    final alternativo = transporte;
    if (alternativo != null) {
      return alternativo(metodo, ruta, query: query, cuerpo: cuerpo);
    }
    return _real(metodo, ruta, query: query, cuerpo: cuerpo);
  }

  /// Envía sin pasar por caché ni por la cola. Lo usa SyncService para reenviar
  /// el outbox (si no, un fallo al reenviar volvería a encolar lo mismo).
  static Future<dynamic> enviarDirecto(
    String metodo,
    String ruta, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? cuerpo,
  }) =>
      _enviar(metodo, ruta, query: query, cuerpo: cuerpo);

  /// ¿La excepción significa "no hay red" (y no una respuesta del servidor)?
  static bool esFalloRed(Object error) {
    if (error is http.ClientException || error is TimeoutException) return true;
    final tipo = error.runtimeType.toString();
    if (tipo == 'SocketException' ||
        tipo == 'HttpException' ||
        tipo == 'HandshakeException') {
      return true;
    }
    // Web: el navegador reporta la caída como TypeError/Failed to fetch.
    return error.toString().contains('Failed to fetch');
  }

  // ---------------------------------------------------------------------------
  // Operaciones públicas
  // ---------------------------------------------------------------------------

  static Future<dynamic> get(String ruta, {Map<String, dynamic>? query}) async {
    final propietario = Sesion.usuario?.id;
    final usarCache = !ruta.startsWith('/auth') && Sesion.activa;

    if (proveedorOnline?.call() == false) {
      if (usarCache) {
        final guardado = await AlmacenLocal.leer(ruta, query);
        if (guardado != null && Sesion.usuario?.id == propietario) return guardado.datos;
      }
      throw http.ClientException('Sin conexión', _uri(ruta, query));
    }

    try {
      final datos = await _enviar('GET', ruta, query: query);
      if (usarCache && Sesion.usuario?.id == propietario) {
        await AlmacenLocal.paraUsuario(propietario!, () => AlmacenLocal.guardar(ruta, query, datos));
      }
      return datos;
    } catch (e) {
      if (usarCache && esFalloRed(e)) {
        final guardado = await AlmacenLocal.leer(ruta, query);
        if (guardado != null && Sesion.usuario?.id == propietario) return guardado.datos;
      }
      rethrow;
    }
  }

  static Future<dynamic> post(String ruta,
      [Map<String, dynamic>? cuerpo]) async {
    final datos = Map<String, dynamic>.from(cuerpo ?? const {});
    final encolable = _esEncolable(ruta);
    // Idempotencia: el mismo id_local en un reintento no duplica el documento.
    if (encolable && _esBaseEncolable(ruta)) {
      datos['id_local'] ??= const Uuid().v4();
    }
    return _escritura('POST', ruta, datos, encolable: encolable);
  }

  static Future<dynamic> put(String ruta, Map<String, dynamic> cuerpo) {
    return _escritura('PUT', ruta, cuerpo, encolable: _esEncolable(ruta));
  }

  /// PATCH (p. ej. marcar una notificación como leída). Sin encolar offline:
  /// las rutas que lo usan no están en [_basesEncolables], así que sin red la
  /// escritura falla con un error claro en vez de perderse en la cola.
  static Future<dynamic> patch(String ruta, Map<String, dynamic> cuerpo) {
    return _escritura('PATCH', ruta, cuerpo, encolable: _esEncolable(ruta));
  }

  static Future<dynamic> delete(String ruta, {Map<String, dynamic>? query}) {
    return _escritura(
      'DELETE',
      ruta,
      const {},
      query: query,
      encolable: _esEncolable(ruta),
    );
  }

  static Future<dynamic> _escritura(
    String metodo,
    String ruta,
    Map<String, dynamic> cuerpo, {
    Map<String, dynamic>? query,
    required bool encolable,
  }) async {
    final propietario = Sesion.usuario?.id;
    dynamic normalizar(String clave, dynamic valor) {
      const monetarios = {'saldo', 'saldo_inicial', 'monto', 'monto_origen', 'monto_destino',
        'ingreso_periodo', 'limite', 'umbral_gasto_hormiga', 'tasa'};
      if (monetarios.contains(clave)) return Dinero.texto(valor, tasa: clave == 'tasa');
      if (valor is Map) return valor.map((k, v) => MapEntry(k, normalizar(k.toString(), v)));
      if (valor is List) return valor.map((v) => normalizar('', v)).toList();
      return valor;
    }
    cuerpo = Map<String, dynamic>.from(normalizar('', cuerpo) as Map);
    final sinRed = proveedorOnline?.call() == false;

    if (sinRed) {
      if (!encolable || !Sesion.activa) {
        throw http.ClientException('Sin conexión', _uri(ruta, query));
      }
      return _encolarYReflejar(metodo, ruta, cuerpo, query);
    }

    try {
      return await _enviar(metodo, ruta, query: query, cuerpo: cuerpo);
    } catch (e) {
      if (encolable && Sesion.activa && Sesion.usuario?.id == propietario && esFalloRed(e)) {
        return _encolarYReflejar(metodo, ruta, cuerpo, query);
      }
      rethrow;
    }
  }

  /// Guarda la escritura en el outbox y la refleja en la caché local.
  static Future<dynamic> _encolarYReflejar(
    String metodo,
    String ruta,
    Map<String, dynamic> cuerpo,
    Map<String, dynamic>? query,
  ) async {
    final propietario = Sesion.usuario?.id;
    if (ruta == '/transferencias' && metodo == 'POST') {
      final cache = await AlmacenLocal.leer('/cuentas', null);
      final cuentas = cache?.datos is List ? cache!.datos as List : const [];
      String? monedaDe(dynamic id) {
        for (final c in cuentas) {
          if (c is Map && c['_id'] == id && c['moneda'] is String) return c['moneda'] as String;
        }
        return null;
      }
      final origen = monedaDe(cuerpo['cuenta_origen_id']);
      final destino = monedaDe(cuerpo['cuenta_destino_id']);
      if (origen == null || destino == null || origen != destino || cuerpo.containsKey('tasa') || cuerpo.containsKey('monto_destino')) {
        throw ApiException(409, 'La transferencia requiere conexión para verificar las monedas y cotizaciones.');
      }
    }
    final guardar = encolador;
    if (guardar == null || !Sesion.activa) {
      throw http.ClientException('Sin conexión', _uri(ruta, query));
    }

    if (Sesion.usuario?.id != propietario || propietario == null) throw ApiException(401, 'La sesión cambió; vuelve a iniciar sesión');
    final idLocal = cuerpo['id_local'] as String?;
    final nueva = await guardar(OperacionPendiente.nueva(
      metodo: metodo,
      ruta: ruta,
      uid: propietario,
      cuerpo: cuerpo,
      query: query ?? const {},
      idLocal: idLocal,
    ));
    if (nueva && Sesion.usuario?.id == propietario) await AlmacenLocal.paraUsuario(propietario, () => ActualizacionOptimista.aplicar(
      metodo: metodo,
      ruta: ruta,
      cuerpo: cuerpo,
      query: query ?? const {},
      idLocal: idLocal,
    ));

    // Respuesta sintética: los llamadores actuales no leen el cuerpo de estas
    // escrituras; solo necesitan saber que se guardó.
    if (metodo == 'DELETE') return null;
    return {'_id': idLocal, ...cuerpo, 'pendiente': true};
  }

  /// `true` para las rutas base (o sus subrutas) que se encolan sin conexión.
  static bool _esEncolable(String ruta) {
    if (ruta == '/cuentas/convertir-divisa') return false; // operación global
    return _basesEncolables
        .any((base) => ruta == base || ruta.startsWith('$base/'));
  }

  static bool _esBaseEncolable(String ruta) => _basesEncolables.contains(ruta);

  /// "gasto" -> "Gasto": la UI compara con 'Gasto' / 'Ingreso'.
  static String capitalizar(String? texto) {
    if (texto == null || texto.isEmpty) return '';
    return texto[0].toUpperCase() + texto.substring(1).toLowerCase();
  }

  static double aDouble(dynamic v) => Dinero.visual(v);
}

class ApiException implements Exception {
  final int status;
  final String mensaje;
  ApiException(this.status, this.mensaje);

  @override
  String toString() => mensaje;
}
