import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/offline/almacen_local.dart';
import 'package:byls_app/services/offline/cola_sincronizacion.dart';
import 'package:byls_app/services/sesion.dart';

void main() {
  late List<OperacionPendiente> encoladas;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Sesion.token = 'token';
    Sesion.usuario = const UsuarioSesion(id: 'u1', email: 'a@b.c');
    encoladas = [];
    ApiService.transporte = null;
    ApiService.proveedorOnline = null;
    ApiService.baseUrlOverride = null;
    ApiService.encolador = (op) async { encoladas.add(op); return true; };
  });

  tearDown(() {
    ApiService.transporte = null;
    ApiService.proveedorOnline = null;
    ApiService.baseUrlOverride = null;
    ApiService.encolador = null;
    Sesion.token = null;
    Sesion.usuario = null;
  });

  test('GET online guarda la respuesta y la sirve si luego falla la red',
      () async {
    var sinRed = false;
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      if (sinRed) throw http.ClientException('sin red');
      return [
        {'_id': 'c1'},
      ];
    };

    expect(await ApiService.get('/cuentas'), [
      {'_id': 'c1'},
    ]);

    sinRed = true;

    expect(await ApiService.get('/cuentas'), [
      {'_id': 'c1'},
    ]);
  });

  test('GET sin red y sin caché propaga el error', () async {
    ApiService.proveedorOnline = () => false;

    expect(ApiService.get('/cuentas'), throwsA(isA<http.ClientException>()));
  });

  test('GET sin red usa la caché sin intentar la red', () async {
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'c1'},
    ]);
    var llamadas = 0;
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      llamadas++;
      throw http.ClientException('no debería llamarse');
    };
    ApiService.proveedorOnline = () => false;

    expect(await ApiService.get('/cuentas'), [
      {'_id': 'c1'},
    ]);
    expect(llamadas, 0);
  });

  test('/auth no se sirve desde caché (un 401 no se puede enmascarar)',
      () async {
    await AlmacenLocal.guardar('/auth/yo', null, {'email': 'a@b.c'});
    ApiService.proveedorOnline = () => false;

    expect(ApiService.get('/auth/yo'), throwsA(isA<http.ClientException>()));
  });

  test('POST sin red se encola y aplica el cambio optimista', () async {
    await AlmacenLocal.guardar('/transacciones', {'cuenta_id': 'c1'}, []);
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'c1', 'saldo': '100', 'moneda': 'COP'},
    ]);
    ApiService.proveedorOnline = () => false;

    final respuesta = await ApiService.post('/transacciones', {
      'cuenta_id': 'c1',
      'monto': '30',
      'tipo': 'gasto',
      'fecha': DateTime.now().toUtc().toIso8601String(),
      'descripcion': 'Café',
      'nombre_categoria': 'Ocio',
    });

    expect(encoladas, hasLength(1));
    final idLocal = encoladas.single.idLocal;
    expect(idLocal, isNotNull);
    expect(encoladas.single.cuerpo['id_local'], idLocal);
    expect(respuesta['_id'], idLocal);
    expect(respuesta['pendiente'], true);

    final transacciones =
        (await AlmacenLocal.leer('/transacciones', {'cuenta_id': 'c1'}))!.datos
            as List;
    expect(transacciones, hasLength(1));
    expect(transacciones.single['_id'], idLocal);
    expect(transacciones.single['categoria'], {'nombre_categoria': 'Ocio'});

    final cuentas = (await AlmacenLocal.leer('/cuentas', null))!.datos as List;
    expect(cuentas.single['saldo'], '70');
  });

  test('un error del servidor no se encola', () async {
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async =>
        throw ApiException(400, 'datos inválidos');

    await expectLater(
      ApiService.post('/transacciones', {'monto': '5'}),
      throwsA(isA<ApiException>()),
    );
    expect(encoladas, isEmpty);
  });

  test('las rutas fuera de la whitelist no se encolan', () async {
    ApiService.proveedorOnline = () => false;

    await expectLater(
      ApiService.post('/auth/login', {'email': 'a', 'password': 'b'}),
      throwsA(isA<http.ClientException>()),
    );
    await expectLater(
      ApiService.post(
          '/cuentas/convertir-divisa', {'moneda': 'USD', 'tasa': 1}),
      throwsA(isA<http.ClientException>()),
    );
    expect(encoladas, isEmpty);
  });

  test('DELETE sin red se encola y revierte el saldo cacheado', () async {
    await AlmacenLocal.guardar('/transacciones', null, [
      {'_id': 't1', 'cuenta_id': 'c1', 'monto': '40', 'tipo': 'gasto'},
    ]);
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'c1', 'saldo': '60', 'moneda': 'COP'},
    ]);
    ApiService.proveedorOnline = () => false;

    await ApiService.delete('/transacciones/t1');

    expect(encoladas, hasLength(1));
    expect(encoladas.single.ruta, '/transacciones/t1');
    expect((await AlmacenLocal.leer('/transacciones', null))!.datos, isEmpty);
    expect(
        ((await AlmacenLocal.leer('/cuentas', null))!.datos as List)
            .single['saldo'],
        '100');
  });

  test('PUT sin red actualiza el monto y corrige el saldo por el delta',
      () async {
    await AlmacenLocal.guardar('/transacciones', null, [
      {'_id': 't1', 'cuenta_id': 'c1', 'monto': '40', 'tipo': 'gasto'},
    ]);
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'c1', 'saldo': '60', 'moneda': 'COP'},
    ]);
    ApiService.proveedorOnline = () => false;

    await ApiService.put('/transacciones/t1', {'monto': '10'});

    expect(encoladas.single.metodo, 'PUT');
    final transaccion =
        ((await AlmacenLocal.leer('/transacciones', null))!.datos as List)
            .single;
    expect(transaccion['monto'], '10');
    expect(
        ((await AlmacenLocal.leer('/cuentas', null))!.datos as List)
            .single['saldo'],
        '90');
  });

  test('POST de cuenta sin red la agrega a la lista cacheada', () async {
    await AlmacenLocal.guardar('/cuentas', null, []);
    ApiService.proveedorOnline = () => false;

    await ApiService.post('/cuentas', {
      'nombre_cuenta': 'Ahorro',
      'saldo_inicial': 250,
      'moneda': 'COP',
      'icono_cuenta': 'savings',
      'tipo_cuenta': 'banco',
    });

    final cuentas = (await AlmacenLocal.leer('/cuentas', null))!.datos as List;
    expect(cuentas, hasLength(1));
    expect(cuentas.single['_id'], encoladas.single.idLocal);
    expect(cuentas.single['nombre_cuenta'], 'Ahorro');
    expect(cuentas.single['saldo'], '250');
  });

  test('POST de transferencia sin red mueve ambos saldos', () async {
    await AlmacenLocal.guardar('/transferencias', null, []);
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'origen', 'saldo': '100', 'moneda': 'COP'},
      {'_id': 'destino', 'saldo': '50', 'moneda': 'COP'},
    ]);
    ApiService.proveedorOnline = () => false;

    await ApiService.post('/transferencias', {
      'cuenta_origen_id': 'origen',
      'cuenta_destino_id': 'destino',
      'monto': '30',
      'descripcion': 'Ahorro',
      'fecha': DateTime.now().toUtc().toIso8601String(),
    });

    final transferencias =
        (await AlmacenLocal.leer('/transferencias', null))!.datos as List;
    expect(transferencias, hasLength(1));
    expect(transferencias.single['monto_origen'], '30');

    final cuentas = (await AlmacenLocal.leer('/cuentas', null))!.datos as List;
    expect(cuentas[0]['saldo'], '70');
    expect(cuentas[1]['saldo'], '80');
  });

  test('POST de categoría sin red la agrega a la lista del usuario', () async {
    await AlmacenLocal.guardar('/categorias', {'solo_usuario': 'true'}, []);
    ApiService.proveedorOnline = () => false;

    await ApiService.post('/categorias', {
      'nombre_categoria': 'Gym',
      'color_categoria': '0xFF112233',
      'tipo_categoria': 'Gasto',
      'icono_categoria': 'fitness',
    });

    final categorias =
        (await AlmacenLocal.leer('/categorias', {'solo_usuario': 'true'}))!
            .datos as List;
    expect(categorias, hasLength(1));
    expect(categorias.single['nombre_categoria'], 'Gym');
    expect(categorias.single['tipo_categoria'], 'gasto');
  });

  test('PUT de cuenta sin red refleja nombre y saldo en la caché', () async {
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'c1', 'nombre_cuenta': 'Vieja', 'saldo': '10'},
    ]);
    ApiService.proveedorOnline = () => false;

    await ApiService.put(
        '/cuentas/c1', {'nombre_cuenta': 'Nueva', 'saldo': '77'});

    final cuenta =
        ((await AlmacenLocal.leer('/cuentas', null))!.datos as List).single;
    expect(cuenta['nombre_cuenta'], 'Nueva');
    expect(cuenta['saldo'], '77');
  });

  test('DELETE de cuenta sin red la quita y purga sus movimientos cacheados',
      () async {
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'c1', 'saldo': '10', 'moneda': 'COP'},
      {'_id': 'c2', 'saldo': '20', 'moneda': 'COP'},
    ]);
    await AlmacenLocal.guardar('/transacciones', null, [
      {'_id': 't1', 'cuenta_id': 'c1', 'monto': '5', 'tipo': 'gasto'},
      {'_id': 't2', 'cuenta_id': 'c2', 'monto': '5', 'tipo': 'gasto'},
    ]);
    ApiService.proveedorOnline = () => false;

    await ApiService.delete('/cuentas/c1');

    final cuentas = (await AlmacenLocal.leer('/cuentas', null))!.datos as List;
    expect(cuentas, hasLength(1));
    expect(cuentas.single['_id'], 'c2');
    final transacciones =
        (await AlmacenLocal.leer('/transacciones', null))!.datos as List;
    expect(transacciones, hasLength(1));
    expect(transacciones.single['_id'], 't2');
  });

  test('DELETE de transferencia sin red revierte ambos saldos', () async {
    await AlmacenLocal.guardar('/transferencias', null, [
      {
        '_id': 'tr1',
        'cuenta_origen_id': 'a',
        'cuenta_destino_id': 'b',
        'monto_origen': 30.0,
        'monto_destino': 30.0,
      },
    ]);
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'a', 'saldo': '70', 'moneda': 'COP'},
      {'_id': 'b', 'saldo': '80', 'moneda': 'COP'},
    ]);
    ApiService.proveedorOnline = () => false;

    await ApiService.delete('/transferencias/tr1');

    expect((await AlmacenLocal.leer('/transferencias', null))!.datos, isEmpty);
    final cuentas = (await AlmacenLocal.leer('/cuentas', null))!.datos as List;
    expect(cuentas[0]['saldo'], '100');
    expect(cuentas[1]['saldo'], '50');
  });

  test('PUT y DELETE de categoría sin red se reflejan en la caché', () async {
    await AlmacenLocal.guardar('/categorias', {
      'solo_usuario': 'true'
    }, [
      {
        '_id': 'cat1',
        'nombre_categoria': 'Vieja',
        'color_categoria': '0xFF000000'
      },
      {
        '_id': 'cat2',
        'nombre_categoria': 'Otra',
        'color_categoria': '0xFF111111'
      },
    ]);
    ApiService.proveedorOnline = () => false;

    await ApiService.put('/categorias/cat1', {'nombre_categoria': 'Nueva'});
    await ApiService.delete('/categorias/cat2');

    final categorias =
        (await AlmacenLocal.leer('/categorias', {'solo_usuario': 'true'}))!
            .datos as List;
    expect(categorias, hasLength(1));
    expect(categorias.single['nombre_categoria'], 'Nueva');
    expect(encoladas, hasLength(2));
  });

  test('GET de presupuestos sin red sirve la caché (solo lectura)', () async {
    await AlmacenLocal.guardar('/presupuestos', {
      'vigentes': 'true'
    }, [
      {'_id': 'p1', 'nombre': 'Mes'},
    ]);
    ApiService.proveedorOnline = () => false;

    expect(await ApiService.get('/presupuestos', query: {'vigentes': 'true'}), [
      {'_id': 'p1', 'nombre': 'Mes'},
    ]);
  });

  test('PUT de transacción sin red cambia de cuenta y de tipo', () async {
    await AlmacenLocal.guardar('/transacciones', null, [
      {
        '_id': 't1',
        'cuenta_id': 'c1',
        'monto': '40',
        'tipo': 'gasto',
        'descripcion': 'vieja',
        'categoria': {'nombre_categoria': 'Vieja'},
      },
    ]);
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'c1', 'saldo': '60', 'moneda': 'COP'},
      {'_id': 'c2', 'saldo': '0', 'moneda': 'COP'},
    ]);
    ApiService.proveedorOnline = () => false;

    await ApiService.put('/transacciones/t1', {
      'cuenta_id': 'c2',
      'monto': '10',
      'tipo': 'ingreso',
      'descripcion': 'nueva',
      'nombre_categoria': 'Nueva',
    });

    final transaccion =
        ((await AlmacenLocal.leer('/transacciones', null))!.datos as List)
            .single;
    expect(transaccion['cuenta_id'], 'c2');
    expect(transaccion['monto'], '10');
    expect(transaccion['tipo'], 'ingreso');
    expect(transaccion['descripcion'], 'nueva');
    expect(transaccion['categoria'], {'nombre_categoria': 'Nueva'});

    final cuentas = (await AlmacenLocal.leer('/cuentas', null))!.datos as List;
    expect(cuentas[0]['saldo'], '100'); // revierte el gasto viejo
    expect(cuentas[1]['saldo'], '10'); // aplica el ingreso nuevo
  });

  test('DELETE de transacciones con query de cuenta ajusta el saldo una vez',
      () async {
    await AlmacenLocal.guardar('/transacciones', null, [
      {'_id': 't1', 'cuenta_id': 'c1', 'monto': '10', 'tipo': 'gasto'},
      {'_id': 't2', 'cuenta_id': 'c1', 'monto': '25', 'tipo': 'ingreso'},
      {'_id': 't3', 'cuenta_id': 'c2', 'monto': '5', 'tipo': 'gasto'},
    ]);
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'c1', 'saldo': '100', 'moneda': 'COP'},
    ]);
    ApiService.proveedorOnline = () => false;

    await ApiService.delete('/transacciones', query: {'cuenta_id': 'c1'});

    final transacciones =
        (await AlmacenLocal.leer('/transacciones', null))!.datos as List;
    expect(transacciones.single['_id'], 't3');
    expect(encoladas.single.query, {'cuenta_id': 'c1'});
    expect(
        ((await AlmacenLocal.leer('/cuentas', null))!.datos as List)
            .single['saldo'],
        '85'); // -(-10) - 25
  });

  test('PUT de cuenta y de su saldo sin red cubren lista y endpoint de saldo',
      () async {
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'c1', 'nombre_cuenta': 'Vieja', 'saldo': '10'},
    ]);
    await AlmacenLocal.guardar('/cuentas/c1/saldo', null, {'saldo': '10'});
    ApiService.proveedorOnline = () => false;

    await ApiService.put('/cuentas/c1', {
      'moneda': 'USD',
      'icono_cuenta': 'wallet',
    });
    var cuenta =
        ((await AlmacenLocal.leer('/cuentas', null))!.datos as List).single;
    expect(cuenta['moneda'], 'USD');
    expect(cuenta['icono_cuenta'], 'wallet');

    await ApiService.put('/cuentas/c1/saldo', {'saldo': '42'});

    final saldo = (await AlmacenLocal.leer('/cuentas/c1/saldo', null))!.datos;
    expect(saldo['saldo'], '42');
    cuenta =
        ((await AlmacenLocal.leer('/cuentas', null))!.datos as List).single;
    expect(cuenta['saldo'], '42');
  });

  test('POST de transferencia respeta el filtro de cada lista cacheada',
      () async {
    await AlmacenLocal.guardar(
        '/transferencias', {'cuenta_origen_id': 'a'}, []);
    await AlmacenLocal.guardar(
        '/transferencias', {'cuenta_origen_id': 'b'}, []);
    await AlmacenLocal.guardar('/transferencias', null, []);
    await AlmacenLocal.guardar('/transacciones', {'cuenta_id': 'origen'}, []);
    await AlmacenLocal.guardar('/transacciones', {'cuenta_id': 'otra'}, []);
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'origen', 'saldo': '100', 'moneda': 'COP'},
      {'_id': 'destino', 'saldo': '0', 'moneda': 'COP'},
    ]);
    ApiService.proveedorOnline = () => false;

    await ApiService.post('/transferencias', {
      'cuenta_origen_id': 'origen',
      'cuenta_destino_id': 'destino',
      'monto': '25',
    });

    expect(
        (await AlmacenLocal.leer('/transferencias', {'cuenta_origen_id': 'a'}))!
            .datos,
        isEmpty);
    expect(
        (await AlmacenLocal.leer('/transferencias', {'cuenta_origen_id': 'b'}))!
            .datos,
        isEmpty);
    expect(((await AlmacenLocal.leer('/transferencias', null))!.datos as List),
        hasLength(1));

    final delOrigen =
        (await AlmacenLocal.leer('/transacciones', {'cuenta_id': 'origen'}))!
            .datos as List;
    expect(delOrigen, hasLength(1));
    expect(delOrigen.single['tipo'], 'transferencia');
    expect(
        (await AlmacenLocal.leer('/transacciones', {'cuenta_id': 'otra'}))!
            .datos,
        isEmpty);

    final cuentas = (await AlmacenLocal.leer('/cuentas', null))!.datos as List;
    expect(cuentas[0]['saldo'], '75');
    expect(cuentas[1]['saldo'], '25');
  });

  test('las listas con periodo solo reciben transacciones del periodo',
      () async {
    final ahora = DateTime.now();
    final queries = <Map<String, dynamic>>[
      {'periodo': 'Día'},
      {'periodo': 'Semana'},
      {'periodo': 'Mes', 'mes': '${ahora.month}', 'anio': '${ahora.year}'},
      {'periodo': 'Mes'}, // sin mes/año: usa el actual
      {'periodo': 'Año', 'anio': '${ahora.year}'},
      {'periodo': 'Todos'},
      {'periodo': 'Personalizado'},
    ];
    for (final q in queries) {
      await AlmacenLocal.guardar('/transacciones', q, []);
    }
    ApiService.proveedorOnline = () => false;

    Future<void> crear(DateTime fecha) => ApiService.post('/transacciones', {
          'cuenta_id': 'c1',
          'monto': '5',
          'tipo': 'gasto',
          'fecha': fecha.toUtc().toIso8601String(),
        });

    await crear(ahora);

    for (final q in queries) {
      expect(((await AlmacenLocal.leer('/transacciones', q))!.datos as List),
          hasLength(1),
          reason: 'query $q');
    }

    // Una transacción de hace más de un año no entra en día/semana/mes/año.
    await crear(DateTime(ahora.year - 2, ahora.month, ahora.day));

    for (final q in queries) {
      final cantidad =
          ((await AlmacenLocal.leer('/transacciones', q))!.datos as List)
              .length;
      if (q['periodo'] == 'Todos' || q['periodo'] == 'Personalizado') {
        expect(cantidad, 2, reason: 'query $q');
      } else {
        expect(cantidad, 1, reason: 'query $q');
      }
    }
  });

  test('POST de transacción sin fecha usa la fecha actual', () async {
    await AlmacenLocal.guardar('/transacciones', {'periodo': 'Día'}, []);
    ApiService.proveedorOnline = () => false;

    await ApiService.post('/transacciones', {'cuenta_id': 'c1', 'monto': '1'});

    final lista =
        (await AlmacenLocal.leer('/transacciones', {'periodo': 'Día'}))!.datos
            as List;
    expect(lista, hasLength(1));
    expect(DateTime.parse(lista.single['fecha']).toLocal().day,
        DateTime.now().day);
  });

  test('el transporte HTTP real envía token, query, cuerpo y mapea errores',
      () async {
    final peticiones = <({
      String metodo,
      String ruta,
      String? auth,
      String? query,
      String? cuerpo
    })>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final cuerpo = await utf8.decoder.bind(req).join();
      peticiones.add((
        metodo: req.method,
        ruta: req.uri.path,
        auth: req.headers.value('authorization'),
        query: req.uri.query,
        cuerpo: cuerpo.isEmpty ? null : cuerpo,
      ));
      req.response.headers.contentType = ContentType.json;
      switch (req.uri.path) {
        case '/api/cuentas':
          req.response.write(jsonEncode([
            {'_id': 'c1'},
          ]));
        case '/api/transacciones':
          req.response.statusCode = 201;
          req.response.write(jsonEncode({'_id': 't1'}));
        case '/api/error':
          req.response.statusCode = 409;
          req.response.write(jsonEncode({'error': 'duplicado'}));
        case '/api/proxy':
          req.response.headers.contentType = ContentType.html;
          req.response.statusCode = 502;
          req.response.write('<html>bad gateway</html>');
        case '/api/vacia':
          req.response.statusCode = 204;
        default:
          req.response.write(jsonEncode({'ok': true}));
      }
      await req.response.close();
    });

    ApiService.baseUrlOverride = 'http://127.0.0.1:${server.port}/api';
    Sesion.token = 'secreto';

    expect(
        await ApiService.get('/cuentas',
            query: {'periodo': 'Mes', 'ignorado': null}),
        [
          {'_id': 'c1'},
        ]);
    expect(peticiones.last.auth, 'Bearer secreto');
    expect(peticiones.last.query, 'periodo=Mes');

    expect(
        await ApiService.post('/transacciones', {'monto': '5'}), {'_id': 't1'});
    final enviado = jsonDecode(peticiones.last.cuerpo!) as Map;
    expect(enviado['monto'], '5');
    expect(enviado['id_local'], isNotNull);

    await ApiService.put('/transacciones/t1', {'monto': '6'});
    await ApiService.patch('/notificaciones/n1', {'leida': true});
    await ApiService.delete('/transacciones/t1');
    expect(peticiones.map((p) => p.metodo).skip(1),
        ['POST', 'PUT', 'PATCH', 'DELETE']);

    await expectLater(
      ApiService.get('/error'),
      throwsA(isA<ApiException>()
          .having((e) => e.status, 'status', 409)
          .having((e) => e.mensaje, 'mensaje', 'duplicado')),
    );

    // Un 502 HTML no revienta con FormatException.
    await expectLater(
      ApiService.get('/proxy'),
      throwsA(isA<ApiException>()
          .having((e) => e.status, 'status', 502)
          .having((e) => e.mensaje, 'mensaje', 'Error 502')),
    );

    expect(await ApiService.get('/vacia'), isNull);

    await server.close(force: true);
  });
}
