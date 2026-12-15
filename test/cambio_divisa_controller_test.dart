import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:byls_app/controllers/cambioDivisa_controller.dart';
import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/offline/almacen_local.dart';
import 'package:byls_app/services/sesion.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Sesion.token = 'token';
    Sesion.usuario = const UsuarioSesion(id: 'u1', email: 'a@b.c');
    ApiService.transporte = null;
    ApiService.proveedorOnline = null;
    ApiService.encolador = null;
  });

  tearDown(() {
    ApiService.transporte = null;
    ApiService.proveedorOnline = null;
    Sesion.token = null;
    Sesion.usuario = null;
  });

  /// Deja una entrada en la caché offline para comprobar si se invalida.
  Future<void> sembrar(String ruta, dynamic datos,
      [Map<String, dynamic>? query]) async {
    await AlmacenLocal.guardar(ruta, query, datos);
  }

  test('conversión masiva restringida no envía cambios ni altera la caché',
      () async {
    await sembrar('/cuentas', [
      {'_id': 'c1', 'moneda': 'COP', 'saldo': '4000000'},
    ]);
    await sembrar('/transacciones', [
      {'_id': 't1', 'moneda': 'COP'},
    ], {
      'cuenta_id': 'c1'
    });
    await sembrar('/transferencias', [], {'cuenta_origen_id': 'c1'});
    await sembrar('/reportes/resumen', {'balance': 0});
    await sembrar('/pagos-automaticos', [
      {'_id': 'p1', 'moneda': 'COP'},
    ]);
    // No la toca la conversión: debe seguir en caché.
    await sembrar('/categorias', [
      {'_id': 'cat1', 'nombre_categoria': 'Ocio'},
    ]);

    String? rutaLlamada;
    Map<String, dynamic>? cuerpoLlamado;
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      rutaLlamada = ruta;
      cuerpoLlamado = cuerpo;
      return {'ok': true, 'cuentas': 1};
    };

    await expectLater(CambiosDivisaController(cantidadConversion: 0.00025, tipoMoneda: 'USD').convertirDivisas(), throwsA(isA<ApiException>().having((e) => e.status, 'status', 409)));

    expect(rutaLlamada, isNull);
    expect(cuerpoLlamado, isNull);

    expect(await AlmacenLocal.leer('/cuentas', null), isNotNull);
    expect(
        await AlmacenLocal.leer('/transacciones', {'cuenta_id': 'c1'}), isNotNull);
    expect(
        await AlmacenLocal.leer('/transferencias', {'cuenta_origen_id': 'c1'}),
        isNotNull);
    expect(await AlmacenLocal.leer('/reportes/resumen', null), isNotNull);
    expect(await AlmacenLocal.leer('/pagos-automaticos', null), isNotNull);
    expect(await AlmacenLocal.leer('/categorias', null), isNotNull);
  });

  test('si el backend falla, propaga el error y conserva la caché', () async {
    await sembrar('/cuentas', [
      {'_id': 'c1', 'moneda': 'COP', 'saldo': '4000000'},
    ]);
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async =>
        throw ApiException(502, 'No se pudo cambiar la divisa');

    await expectLater(
      CambiosDivisaController(
        cantidadConversion: 0.00025,
        tipoMoneda: 'USD',
      ).convertirDivisas(),
      throwsA(isA<ApiException>()),
    );

    expect(await AlmacenLocal.leer('/cuentas', null), isNotNull);
  });
}
