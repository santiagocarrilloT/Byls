import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/offline/almacen_local.dart';
import 'package:byls_app/services/offline/cola_sincronizacion.dart';
import 'package:byls_app/services/offline/sync_service.dart';
import 'package:byls_app/services/sesion.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Sesion.token = 'token';
    Sesion.usuario = const UsuarioSesion(id: 'u1', email: 'a@b.c');
    SyncService.online.value = true;
    SyncService.colaIlegible.value = false;
    SyncService.rechazadas.value = 0;
    SyncService.pendientes.value = 0;
    SyncService.sincronizando.value = false;
    ApiService.transporte = null;
    ApiService.proveedorOnline = null;
  });

  tearDown(() {
    ApiService.transporte = null;
    ApiService.proveedorOnline = null;
    Sesion.token = null;
    Sesion.usuario = null;
    SyncService.online.value = true;
    SyncService.colaIlegible.value = false;
    SyncService.rechazadas.value = 0;
    SyncService.pendientes.value = 0;
    SyncService.leerConectividad = null;
    SyncService.cambiosConectividad = null;
  });

  Future<void> encolar(String metodo, String ruta,
      {Map<String, dynamic> cuerpo = const {}, String? idLocal}) {
    return ColaSincronizacion.encolar(OperacionPendiente.nueva(
      metodo: metodo,
      ruta: ruta,
      uid: 'u1',
      cuerpo: cuerpo,
      idLocal: idLocal,
    ));
  }

  Future<void> esperar(bool Function() condicion) async {
    for (var i = 0; i < 200; i++) {
      if (condicion()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('La condición no se cumplió a tiempo');
  }

  test('reenvía en orden y reescribe el id temporal por el real', () async {
    final llamadas = <({String ruta, Map<String, dynamic>? cuerpo})>[];
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      llamadas.add((ruta: ruta, cuerpo: cuerpo));
      if (ruta == '/cuentas') {
        return {'_id': 'real-1', 'nombre_cuenta': 'Ahorro'};
      }
      return {'_id': 't-1'};
    };

    await encolar('POST', '/cuentas',
        cuerpo: {'nombre_cuenta': 'Ahorro'}, idLocal: 'tmp-1');
    await encolar('POST', '/transacciones',
        cuerpo: {'cuenta_id': 'tmp-1', 'monto': '5', 'tipo': 'gasto'},
        idLocal: 'tmp-2');
    SyncService.pendientes.value = 2;

    await SyncService.sincronizar();

    expect(llamadas.map((l) => l.ruta), ['/cuentas', '/transacciones']);
    expect(llamadas.last.cuerpo!['cuenta_id'], 'real-1');
    expect(await ColaSincronizacion.cargar('u1'), isEmpty);
    expect(SyncService.pendientes.value, 0);
  });

  test('un 401 conserva la cola y cuenta el intento', () async {
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async =>
        throw ApiException(401, 'token vencido');

    await encolar('POST', '/transacciones', cuerpo: {'monto': '5'});

    await SyncService.sincronizar();

    final cola = await ColaSincronizacion.cargar('u1');
    expect(cola, hasLength(1));
    expect(cola.single.intentos, 1);
    expect(SyncService.pendientes.value, 1);
  });

  test('un 400 conserva la operación y sus dependientes para revisión', () async {
    var llamada = 0;
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      llamada++;
      if (llamada == 1) throw ApiException(400, 'inválida');
      return {'_id': 'ok'};
    };

    await encolar('POST', '/transacciones', cuerpo: {'monto': '1'});
    await encolar('POST', '/transacciones', cuerpo: {'monto': '2'});

    await SyncService.sincronizar();

    expect(llamada, 1);
    expect(await ColaSincronizacion.cargar('u1'), hasLength(2));
    expect(SyncService.pendientes.value, 2);
  });

  test('si la red se cae a mitad de la ronda conserva el resto', () async {
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async =>
        throw http.ClientException('sin red');

    await encolar('POST', '/transacciones', cuerpo: {'monto': '1'});
    await encolar('POST', '/transacciones', cuerpo: {'monto': '2'});

    await SyncService.sincronizar();

    final cola = await ColaSincronizacion.cargar('u1');
    expect(cola, hasLength(2));
    expect(cola.first.intentos, 1);
    expect(cola.last.intentos, 0);
    expect(SyncService.pendientes.value, 2);
  });

  test('sin conexión no intenta reenviar', () async {
    var llamadas = 0;
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      llamadas++;
      return {'_id': 'x'};
    };
    await encolar('POST', '/transacciones', cuerpo: {'monto': '1'});
    SyncService.online.value = false;

    await SyncService.sincronizar();

    expect(llamadas, 0);
    expect(await ColaSincronizacion.cargar('u1'), hasLength(1));
  });

  test('cerrarSesionLocal conserva cola y limpia caché del usuario', () async {
    await encolar('POST', '/transacciones', cuerpo: {'monto': '1'});
    SyncService.pendientes.value = 1;

    await SyncService.cerrarSesionLocal('u1');

    expect(await ColaSincronizacion.cargar('u1'), hasLength(1));
    expect(SyncService.pendientes.value, 0);
  });

  test('una escritura encolada durante el replay no se pierde', () async {
    var llamada = 0;
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      llamada++;
      if (llamada == 1) {
        // Como SyncService._encolar: otra escritura llega mientras se envía.
        await encolar('POST', '/transacciones', cuerpo: {'monto': '99'});
        return {'_id': 'real-1'};
      }
      throw http.ClientException('red caída en el segundo envío');
    };

    await encolar('POST', '/transacciones',
        cuerpo: {'monto': '1'}, idLocal: 'tmp-1');

    await SyncService.sincronizar();

    final cola = await ColaSincronizacion.cargar('u1');
    expect(cola, hasLength(1));
    expect(cola.single.cuerpo['monto'], '99');
  });

  test('detener olvida el estado offline para la próxima sesión', () async {
    SyncService.online.value = false;
    ApiService.proveedorOnline = () => SyncService.online.value;
    ApiService.encolador = (_) async => true;

    await SyncService.detener();

    expect(SyncService.online.value, true);
    expect(ApiService.proveedorOnline, isNull);
    expect(ApiService.encolador, isNull);
  });

  test('al sincronizar refresca la caché con los datos del servidor', () async {
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'tmp-1', 'saldo': '5'},
    ]);
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      if (metodo == 'GET') {
        return [
          {'_id': 'real-1', 'saldo': '5'},
        ];
      }
      return {'_id': 'real-1'};
    };

    await encolar('POST', '/cuentas',
        cuerpo: {'nombre_cuenta': 'Ahorro'}, idLocal: 'tmp-1');

    await SyncService.sincronizar();

    final cuentas = (await AlmacenLocal.leer('/cuentas', null))!.datos as List;
    expect(cuentas.single['_id'], 'real-1');
    expect(SyncService.pendientes.value, 0);
  });

  test('hayAviso se activa sin conexión o con cambios pendientes', () {
    SyncService.online.value = true;
    SyncService.colaIlegible.value = false;
    SyncService.rechazadas.value = 0;
    SyncService.pendientes.value = 0;
    expect(SyncService.hayAviso, false);

    SyncService.pendientes.value = 2;
    expect(SyncService.hayAviso, true);

    SyncService.pendientes.value = 0;
    SyncService.online.value = false;
    expect(SyncService.hayAviso, true);
  });

  test('preparar detecta la red y reenvía sola al recuperarla', () async {
    await SyncService.detener();
    final cambios = StreamController<List<ConnectivityResult>>.broadcast();
    SyncService.leerConectividad = () async => [ConnectivityResult.none];
    SyncService.cambiosConectividad = cambios.stream;
    ApiService.transporte =
        (metodo, ruta, {query, cuerpo}) async => {'_id': 'real-1'};

    await encolar('POST', '/transacciones', cuerpo: {'monto': '1'});
    SyncService.pendientes.value = 1;
    await SyncService.preparar();
    expect(SyncService.online.value, false);
    expect(await ColaSincronizacion.cargar('u1'), hasLength(1));

    cambios.add([ConnectivityResult.wifi]);
    await esperar(() => SyncService.pendientes.value == 0);

    expect(SyncService.online.value, true);
    expect(await ColaSincronizacion.cargar('u1'), isEmpty);

    await cambios.close();
    await SyncService.detener();
  });

  test('si la conectividad falla se conserva el estado anterior', () async {
    await SyncService.detener();
    SyncService.online.value = false;
    SyncService.leerConectividad = () async => throw StateError('sin plugin');
    SyncService.cambiosConectividad = const Stream.empty();

    await SyncService.preparar();

    expect(SyncService.online.value, false);
    await SyncService.detener();
  });

  test('iniciar sin sesión deja los pendientes en cero', () async {
    await SyncService.detener();
    SyncService.pendientes.value = 4;
    SyncService.leerConectividad = () async => [ConnectivityResult.none];
    SyncService.cambiosConectividad = const Stream.empty();
    Sesion.usuario = null;

    await SyncService.iniciar();

    expect(SyncService.pendientes.value, 0);
    expect(ApiService.proveedorOnline, isNotNull);
    expect(ApiService.encolador, isNotNull);
    await SyncService.detener();
  });

  test('iniciar con sesión carga la cola pendiente', () async {
    await SyncService.detener();
    await encolar('POST', '/transacciones', cuerpo: {'monto': '1'});
    SyncService.online.value = false;
    SyncService.leerConectividad = () async => [ConnectivityResult.none];
    SyncService.cambiosConectividad = const Stream.empty();

    await SyncService.iniciar();

    expect(SyncService.pendientes.value, 1);
    await SyncService.detener();
  });

  test('encolar sin sesión falla en vez de guardar datos huérfanos', () async {
    await SyncService.detener();
    SyncService.leerConectividad = () async => [ConnectivityResult.none];
    SyncService.cambiosConectividad = const Stream.empty();
    await SyncService.preparar();

    final encolar = ApiService.encolador!;
    Sesion.usuario = null;

    await expectLater(
      encolar(OperacionPendiente.nueva(
          metodo: 'POST', ruta: '/cuentas', uid: 'u1')),
      throwsStateError,
    );
    await SyncService.detener();
  });

  test('un fallo al refrescar la caché no rompe la sincronización', () async {
    await AlmacenLocal.guardar('/cuentas', null, []);
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      if (metodo == 'GET') throw ApiException(500, 'caído');
      return {'_id': 'real-1'};
    };

    await encolar('POST', '/cuentas', cuerpo: {'nombre_cuenta': 'Ahorro'});

    await SyncService.sincronizar();

    expect(await ColaSincronizacion.cargar('u1'), isEmpty);
    expect(SyncService.pendientes.value, 0);
  });
}
