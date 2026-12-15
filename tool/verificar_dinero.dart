// Verificación pura Dart: no necesita sockets, plugins ni servicios.
// ignore_for_file: avoid_relative_lib_imports, avoid_print
import 'dart:async';
import '../lib/utils/dinero.dart';
import '../lib/utils/envio_formulario.dart';

Future<void> main() async {
  var comprobaciones = 0;
  void igual(Object a, Object b) {
    if (a != b) throw StateError('Esperado $b; obtenido $a');
    comprobaciones++;
  }
  void invalido(Object? valor, {bool tasa = false}) {
    try { Dinero.texto(valor, tasa: tasa); }
    on FormatException { comprobaciones++; return; }
    throw StateError('Se aceptó una entrada inválida');
  }
  igual(Dinero.sumar('0.1', '0.2'), '0.3');
  igual(Dinero.restar('1.00', '0.90'), '0.1');
  igual(Dinero.texto('9007199254740993'), '9007199254740993');
  igual(Dinero.sumar(Dinero.sumar('9007199254740993', '0.1'), '-0.1'), '9007199254740993');
  igual(Dinero.texto('999999999999999999.999999'), '999999999999999999.999999');
  igual(Dinero.texto('0.000001'), '0.000001');
  igual(Dinero.texto('0.0000001', tasa: true), '0.0000001');
  igual(Dinero.texto('-0.000'), '0');
  igual(Dinero.negar('-0.1'), '0.1');
  igual(Dinero.comparar('1.00', '1'), 0);
  igual(Dinero.lectura('1000000000000000000000000000000'), '1000000000000000000000000000000');
  var total = '0';
  for (var i = 0; i < 10; i++) { total = Dinero.sumar(total, '0.1'); }
  igual(total, '1');
  for (final v in [null, true, 0.1, '1e30', '1,000', '0.0000001', '1000000000000000000']) { invalido(v); }
  invalido('0', tasa: true);
  invalido('-1', tasa: true);
  final envio = EnvioFormulario();
  final pendiente = Completer<void>();
  var llamadas = 0;
  final primera = envio.guardar(() { llamadas++; return pendiente.future; });
  igual(await envio.guardar(() async { llamadas++; }), false);
  igual(llamadas, 1);
  pendiente.complete();
  igual(await primera, true);
  igual(await envio.guardar(() async { llamadas++; }), true);
  igual(llamadas, 2);
  print('$comprobaciones comprobaciones Dart aprobadas');
}
