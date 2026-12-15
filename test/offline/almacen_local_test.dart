import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:byls_app/services/offline/almacen_local.dart';
import 'package:byls_app/services/sesion.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Sesion.token = 'token';
    Sesion.usuario = const UsuarioSesion(id: 'u1', email: 'a@b.c');
  });

  tearDown(() {
    Sesion.token = null;
    Sesion.usuario = null;
  });

  test('guarda y lee con marca de tiempo', () async {
    await AlmacenLocal.guardar('/cuentas', null, [
      {'_id': 'c1', 'saldo': '100'},
    ]);

    final entrada = await AlmacenLocal.leer('/cuentas', null);

    expect(entrada, isNotNull);
    expect(entrada!.datos, [
      {'_id': 'c1', 'saldo': '100'},
    ]);
    expect(entrada.ts, greaterThan(0));
  });

  test('el orden del query no cambia la clave', () async {
    await AlmacenLocal.guardar(
        '/transacciones', {'periodo': 'Mes', 'mes': 5}, ['x']);

    final entrada =
        await AlmacenLocal.leer('/transacciones', {'mes': 5, 'periodo': 'Mes'});

    expect(entrada?.datos, ['x']);
  });

  test('la caché queda separada por usuario', () async {
    await AlmacenLocal.guardar('/cuentas', null, ['de u1']);

    Sesion.usuario = const UsuarioSesion(id: 'u2', email: 'b@b.c');

    expect(await AlmacenLocal.leer('/cuentas', null), isNull);
    expect(await AlmacenLocal.claves(), isEmpty);
  });

  test('mutar alcanza la ruta y sus subrutas pero no rutas parecidas',
      () async {
    await AlmacenLocal.guardar('/cuentas', null, [
      {'saldo': '10'},
    ]);
    await AlmacenLocal.guardar('/cuentas/c1/saldo', null, {'saldo': '10'});
    await AlmacenLocal.guardar('/cuentas-viejas', null, [
      {'saldo': '10'},
    ]);

    await AlmacenLocal.mutar('/cuentas', (clave, datos) {
      if (datos is List) datos.first['saldo'] = '99';
      if (datos is Map) datos['saldo'] = '99';
    });

    expect((await AlmacenLocal.leer('/cuentas', null))!.datos, [
      {'saldo': '99'},
    ]);
    expect((await AlmacenLocal.leer('/cuentas/c1/saldo', null))!.datos,
        {'saldo': '99'});
    expect((await AlmacenLocal.leer('/cuentas-viejas', null))!.datos, [
      {'saldo': '10'},
    ]);
  });

  test('descompone la clave en ruta y query', () async {
    await AlmacenLocal.guardar(
        '/transacciones', {'cuenta_id': 'c1', 'periodo': 'Todos'}, []);
    final clave = (await AlmacenLocal.claves()).single;

    final ubicacion = AlmacenLocal.descomponer(clave);

    expect(ubicacion.ruta, '/transacciones');
    expect(ubicacion.query, {'cuenta_id': 'c1', 'periodo': 'Todos'});
  });

  test('invalida por prefijo y limpia todo', () async {
    await AlmacenLocal.guardar('/reportes/saldo-diario', null, [1]);
    await AlmacenLocal.guardar('/reportes/por-cuenta', {'periodo': 'Mes'}, [2]);
    await AlmacenLocal.guardar('/cuentas', null, [3]);

    await AlmacenLocal.invalidarPorPrefijo('/reportes');

    expect(await AlmacenLocal.leer('/reportes/saldo-diario', null), isNull);
    expect(await AlmacenLocal.leer('/reportes/por-cuenta', {'periodo': 'Mes'}),
        isNull);
    expect(await AlmacenLocal.leer('/cuentas', null), isNotNull);

    await AlmacenLocal.limpiarTodo();

    expect(await AlmacenLocal.claves(), isEmpty);
  });

  test('el query sobrevive valores con caracteres especiales', () async {
    final query = {'nota': 'a&b=c', 'periodo': 'Mes'};
    await AlmacenLocal.guardar('/reportes/por-cuenta', query, [1]);
    final clave = (await AlmacenLocal.claves()).single;

    final ubicacion = AlmacenLocal.descomponer(clave);

    expect(ubicacion.ruta, '/reportes/por-cuenta');
    expect(ubicacion.query, query);
    expect(
        (await AlmacenLocal.leer('/reportes/por-cuenta', query))?.datos, [1]);
  });

  test('descomponer funciona aunque la sesión haya cambiado de usuario',
      () async {
    await AlmacenLocal.guardar('/cuentas', {'solo_usuario': 'true'}, []);
    final clave = (await AlmacenLocal.claves()).single;

    Sesion.usuario = const UsuarioSesion(id: 'u2', email: 'b@b.c');

    final ubicacion = AlmacenLocal.descomponer(clave);

    expect(ubicacion.ruta, '/cuentas');
    expect(ubicacion.query, {'solo_usuario': 'true'});
  });
}
