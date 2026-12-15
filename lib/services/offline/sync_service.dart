import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/offline/almacen_local.dart';
import 'package:byls_app/services/offline/cola_sincronizacion.dart';
import 'package:byls_app/services/sesion.dart';

/// Vigila la conectividad, reenvía la cola de escrituras pendientes y refresca
/// la caché local cuando vuelve la red (RF-29/30).
///
/// Igual que [Sesion], es estático: la app es una sola instancia y así la UI
/// puede escucharlo desde cualquier pantalla sin pasarlo por el árbol.
class SyncService {
  static final Connectivity _conectividad = Connectivity();

  /// Fuentes de conectividad sustituibles en las pruebas.
  @visibleForTesting
  static Future<List<ConnectivityResult>> Function()? leerConectividad;

  @visibleForTesting
  static Stream<List<ConnectivityResult>>? cambiosConectividad;

  /// ¿Hay red ahora mismo?
  static final ValueNotifier<bool> online = ValueNotifier<bool>(true);

  /// Escrituras esperando a llegar al backend.
  static final ValueNotifier<int> pendientes = ValueNotifier<int>(0);

  /// Escrituras rechazadas (4xx) conservadas para revisión.
  /// La UI las muestra hasta que el usuario cierre el aviso.
  static final ValueNotifier<int> rechazadas = ValueNotifier<int>(0);
  static final ValueNotifier<bool> colaIlegible = ValueNotifier<bool>(false);

  /// Hay una ronda de sincronización en curso.
  static final ValueNotifier<bool> sincronizando = ValueNotifier<bool>(false);

  static StreamSubscription<List<ConnectivityResult>>? _suscripcion;
  static bool _iniciado = false;
  static bool _enCurso = false;

  static const List<String> _rutasRefrescables = [
    '/transacciones',
    '/transferencias',
    '/cuentas',
    '/categorias',
    '/reportes',
  ];

  /// Registra el estado de conectividad en [ApiService] y empieza a escuchar
  /// los cambios. Se llama antes de validar la sesión para que, sin red, el
  /// arranque no espere el timeout de 20 s.
  static Future<void> preparar() async {
    ApiService.proveedorOnline = () => online.value;
    ApiService.encolador = _encolar;

    if (_iniciado) return;
    _iniciado = true;

    try {
      final leer = leerConectividad ?? _conectividad.checkConnectivity;
      online.value = _hayRed(await leer());
    } catch (e) {
      debugPrint('No se pudo leer la conectividad: $e');
    }
    final cambios = cambiosConectividad ?? _conectividad.onConnectivityChanged;
    _suscripcion ??= cambios.listen(
      (resultados) {
        final hay = _hayRed(resultados);
        final habia = online.value;
        online.value = hay;
        if (hay && !habia) unawaited(sincronizar());
      },
      onError: (Object e) => debugPrint('Conectividad: $e'),
    );
  }

  /// Arranca el servicio. Es idempotente: se puede llamar al iniciar la app y
  /// otra vez después de un login.
  static Future<void> iniciar() async {
    await preparar();

    await _refrescarPendientes();
    if (online.value && Sesion.activa) unawaited(sincronizar());
  }

  /// Deja de escuchar al cerrar sesión; la cola se conserva.
  ///
  /// También desregistra los ganchos en [ApiService] y vuelve `online` a
  /// `true`: desconocido = intentar la red. Así la próxima sesión no hereda
  /// un "sin conexión" viejo que la haga saltarse el backend.
  static Future<void> detener() async {
    await _suscripcion?.cancel();
    _suscripcion = null;
    _iniciado = false;
    ApiService.proveedorOnline = null;
    ApiService.encolador = null;
    online.value = true;
    pendientes.value = 0;
    rechazadas.value = 0;
    colaIlegible.value = false;
  }

  /// Cierra el aviso de cambios rechazados.
  static void descartarAvisoRechazadas() => rechazadas.value = 0;

  /// Limpia la caché de [uid], conservando su cola.
  static Future<void> cerrarSesionLocal(String uid) async {
    // La cola pertenece al usuario y debe sobrevivir al logout/reautenticación.
    await AlmacenLocal.paraUsuario(uid, AlmacenLocal.limpiarTodo);
    pendientes.value = 0;
    await detener();
  }

  /// `true` cuando el banner debe ocupar espacio en la barra superior.
  static bool get hayAviso =>
      !online.value || pendientes.value > 0 || rechazadas.value > 0 || colaIlegible.value;

  /// Reenvía la cola en orden. Los errores de red, 401 y 5xx conservan el
  /// resto de la cola; los 4xx detienen el envío y conservan la operación.
  static Future<void> sincronizar() async {
    if (_enCurso) return;
    final usuario = Sesion.usuario;
    if (usuario == null || !online.value) return;

    _enCurso = true;
    sincronizando.value = true;
    var huboExito = false;

    try {
      // Cada vuelta relee la cola guardada y opera por id: una escritura que
      // se encole mientras esperamos la respuesta nunca se pierde, porque ya
      // no se guarda una foto vieja de la lista al terminar cada envío.
      while (true) {
        if (Sesion.usuario?.id != usuario.id) break; // cambió la sesión

        final cola = await ColaSincronizacion.cargar(usuario.id);
        if (Sesion.usuario?.id != usuario.id) break;
        pendientes.value = cola.length;
        if (cola.isEmpty) break;

        final operacion = cola.first;
        try {
          final respuesta = await ApiService.enviarDirecto(
            operacion.metodo,
            operacion.ruta,
            query: operacion.query.isEmpty ? null : operacion.query,
            cuerpo: operacion.metodo == 'DELETE' ? null : operacion.cuerpo,
          );

          if (Sesion.usuario?.id != usuario.id) break;
          huboExito = true;

          // El backend asignó el _id real: reescribir las operaciones que
          // todavía usen el id temporal (cuenta creada offline, etc.).
          final idReal = _idDeRespuesta(respuesta);
          final ids = <String, String>{
            if (operacion.idLocal != null && idReal != null && idReal != operacion.idLocal)
              operacion.idLocal!: idReal,
          };
          await ColaSincronizacion.confirmar(usuario.id, operacion.id, ids);

          pendientes.value =
              (await ColaSincronizacion.cargar(usuario.id)).length;
        } on ApiException catch (e) {
          if (Sesion.usuario?.id != usuario.id) break;
          if (e.status == 401 || e.status >= 500) {
            await ColaSincronizacion.incrementarIntentos(
                usuario.id, operacion.id);
            break;
          }
          // Un rechazo requiere revisión, no destruir la intención financiera.
          await ColaSincronizacion.incrementarIntentos(usuario.id, operacion.id);
          rechazadas.value = 1;
          pendientes.value =
              (await ColaSincronizacion.cargar(usuario.id)).length;
          break;
        } catch (e) {
          if (Sesion.usuario?.id != usuario.id) break;
          // Red caída a mitad de la ronda: conservar y reintentar más tarde.
          debugPrint('Cola offline: sin red al reenviar (${e.runtimeType})');
          await ColaSincronizacion.incrementarIntentos(
              usuario.id, operacion.id);
          break;
        }
      }

      // Se refresca con el spinner aún visible: al terminar, la caché ya tiene
      // los ids y saldos reales del servidor.
      if (huboExito && Sesion.usuario?.id == usuario.id) await _refrescarCache();
    } catch (_) {
      if (Sesion.usuario?.id == usuario.id) {
        colaIlegible.value = true;
        rechazadas.value = 1;
      }
    } finally {
      _enCurso = false;
      sincronizando.value = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Interno
  // ---------------------------------------------------------------------------

  static Future<bool> _encolar(OperacionPendiente operacion) async {
    final usuario = Sesion.usuario;
    if (usuario == null) throw StateError('No hay sesión para encolar');
    final nueva = await ColaSincronizacion.encolar(operacion);
    try {
      pendientes.value = (await ColaSincronizacion.cargar(usuario.id)).length;
      colaIlegible.value = false;
    } catch (_) {
      colaIlegible.value = true;
      rechazadas.value = 1;
    }
    if (online.value) unawaited(sincronizar());
    return nueva;
  }

  static Future<void> _refrescarPendientes() async {
    final usuario = Sesion.usuario;
    if (usuario == null) {
      pendientes.value = 0;
      return;
    }
    try {
      pendientes.value = (await ColaSincronizacion.cargar(usuario.id)).length;
      colaIlegible.value = false;
    } catch (_) {
      colaIlegible.value = true;
      rechazadas.value = 1;
    }
  }

  /// Vuelve a pedir al backend las consultas cacheadas de las rutas que la
  /// cola pudo dejar desactualizadas (ids temporales, saldos optimistas).
  static Future<void> _refrescarCache() async {
    final propietario = Sesion.usuario?.id;
    for (final clave in await AlmacenLocal.claves()) {
      if (Sesion.usuario?.id != propietario) break;
      final ubicacion = AlmacenLocal.descomponer(clave);
      if (!_esRefrescable(ubicacion.ruta)) continue;
      try {
        await ApiService.get(
          ubicacion.ruta,
          query: ubicacion.query.isEmpty ? null : ubicacion.query,
        );
      } catch (e) {
        debugPrint('No se pudo refrescar ${ubicacion.ruta}: $e');
      }
    }
  }

  static bool _esRefrescable(String ruta) => _rutasRefrescables
      .any((base) => ruta == base || ruta.startsWith('$base/'));

  static String? _idDeRespuesta(dynamic respuesta) {
    if (respuesta is Map && respuesta['_id'] != null) {
      return respuesta['_id'].toString();
    }
    return null;
  }

  static bool _hayRed(List<ConnectivityResult> resultados) =>
      resultados.isNotEmpty &&
      resultados.any((r) => r != ConnectivityResult.none);
}
