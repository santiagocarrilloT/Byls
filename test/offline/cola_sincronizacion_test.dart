import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:byls_app/services/offline/cola_sincronizacion.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('persiste y recarga la cola en orden', () async {
    await ColaSincronizacion.encolar(OperacionPendiente.nueva(
      metodo: 'POST',
      ruta: '/transacciones',
      uid: 'u1',
      cuerpo: {'monto': '10'},
      idLocal: 'tmp-1',
    ));
    await ColaSincronizacion.encolar(OperacionPendiente.nueva(
      metodo: 'DELETE',
      ruta: '/cuentas/c2',
      uid: 'u1',
      query: {'cuenta_id': 'c2'},
    ));

    final cola = await ColaSincronizacion.cargar('u1');

    expect(cola, hasLength(2));
    expect(cola[0].metodo, 'POST');
    expect(cola[0].idLocal, 'tmp-1');
    expect(cola[1].metodo, 'DELETE');
    expect(cola[1].query, {'cuenta_id': 'c2'});
    expect(await ColaSincronizacion.cargar('u2'), isEmpty);
  });

  test('eliminar y limpiar', () async {
    final op =
        OperacionPendiente.nueva(metodo: 'POST', ruta: '/cuentas', uid: 'u1');
    await ColaSincronizacion.encolar(op);

    await ColaSincronizacion.eliminar('u1', op.id);

    expect(await ColaSincronizacion.cargar('u1'), isEmpty);

    await ColaSincronizacion.encolar(op);
    await ColaSincronizacion.limpiar('u1');

    expect(await ColaSincronizacion.cargar('u1'), isEmpty);
  });

  test('conIntento incrementa y conserva el resto', () async {
    final op = OperacionPendiente.nueva(
      metodo: 'POST',
      ruta: '/transacciones',
      uid: 'u1',
      cuerpo: {'monto': '1'},
    );

    final reintento = op.conIntento();

    expect(reintento.intentos, 1);
    expect(reintento.id, op.id);
    expect(reintento.cuerpo, op.cuerpo);
  });

  test('reescribir cambia el id temporal en ruta, cuerpo y query', () {
    final op = OperacionPendiente.nueva(
      metodo: 'POST',
      ruta: '/cuentas/tmp-1/movimientos',
      uid: 'u1',
      cuerpo: {'cuenta_id': 'tmp-1', 'cuenta_destino_id': 'tmp-2', 'monto': '5'},
      query: {'cuenta_id': 'tmp-1'},
    );

    final reescrita = op.reescribir({'tmp-1': 'real-1'});

    expect(reescrita.ruta, '/cuentas/real-1/movimientos');
    expect(reescrita.cuerpo['cuenta_id'], 'real-1');
    expect(reescrita.cuerpo['cuenta_destino_id'], 'tmp-2');
    expect(reescrita.cuerpo['monto'], '5');
    expect(reescrita.query['cuenta_id'], 'real-1');
    expect(reescrita.idLocal, op.idLocal);
  });

  test('encolar dos operaciones al tiempo no pierde ninguna', () async {
    final a =
        OperacionPendiente.nueva(metodo: 'POST', ruta: '/cuentas', uid: 'u1');
    final b = OperacionPendiente.nueva(
        metodo: 'POST', ruta: '/categorias', uid: 'u1');

    await Future.wait(
        [ColaSincronizacion.encolar(a), ColaSincronizacion.encolar(b)]);

    expect(await ColaSincronizacion.cargar('u1'), hasLength(2));
  });
  test('confirmar persiste juntos el borrado y los ids dependientes', () async {
    final padre = OperacionPendiente.nueva(metodo: 'POST', ruta: '/cuentas', uid: 'u1', idLocal: 'tmp');
    final hija = OperacionPendiente.nueva(metodo: 'POST', ruta: '/transacciones', uid: 'u1', cuerpo: {'cuenta_id': 'tmp', 'monto': '0.1'});
    await ColaSincronizacion.encolar(padre);
    await ColaSincronizacion.encolar(hija);
    await ColaSincronizacion.confirmar('u1', padre.id, {'tmp': 'real'});
    final recargada = await ColaSincronizacion.cargar('u1');
    expect(recargada, hasLength(1));
    expect(recargada.single.cuerpo['cuenta_id'], 'real');
    expect(recargada.single.cuerpo['monto'], '0.1');
  });
  test('una cola ilegible no se interpreta vacía ni se sobrescribe', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('byls_cola_u1', '{ilegible');
    await expectLater(ColaSincronizacion.cargar('u1'), throwsStateError);
    await expectLater(ColaSincronizacion.encolar(OperacionPendiente.nueva(metodo: 'POST', ruta: '/cuentas', uid: 'u1')), throwsStateError);
    expect(prefs.getString('byls_cola_u1'), '{ilegible');
  });

  test('un reintento del mismo POST no duplica la intención persistida', () async {
    SharedPreferences.setMockInitialValues({});
    final a = OperacionPendiente.nueva(metodo: 'POST', ruta: '/cuentas', uid: 'u1', idLocal: 'intencion-1');
    final b = OperacionPendiente.nueva(metodo: 'POST', ruta: '/cuentas', uid: 'u1', idLocal: 'intencion-1');
    expect(await ColaSincronizacion.encolar(a), isTrue);
    expect(await ColaSincronizacion.encolar(b), isFalse);
    expect((await ColaSincronizacion.cargar('u1')).length, 1);
  });

}
