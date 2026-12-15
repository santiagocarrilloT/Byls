// Regresiones de formulario -> cuerpo HTTP, sin red ni datos reales.
import 'package:byls_app/models/cuenta_model.dart';
import 'package:byls_app/models/icon_model.dart';
import 'package:byls_app/models/presupuesto_model.dart';
import 'package:byls_app/models/transacciones_model.dart';
import 'package:byls_app/controllers/auth_controller.dart';
import 'package:byls_app/src/pages/transaccion.dart';
import 'package:byls_app/src/pages/transaccion_edit.dart';
import 'package:byls_app/src/pages/transfer_accounts.dart';
import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/sesion.dart';
import 'package:byls_app/src/pages/accountsForm.dart';
import 'package:byls_app/src/pages/preferencias.dart';
import 'package:byls_app/src/pages/presupuesto_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';

void main() {
  late List<Map<String, dynamic>> escrituras;
  late Map<String, dynamic> presupuesto;
  late Map<String, dynamic> preferencias;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Sesion.token = 'sesion-de-prueba';
    Sesion.usuario = const UsuarioSesion(id: 'u1', email: 'u@ejemplo.test');
    ApiService.proveedorOnline = () => true;
    ApiService.encolador = null;
    escrituras = [];
    presupuesto = {
      '_id': 'p1', 'nombre': 'Mes', 'tipo_periodo': 'personalizado',
      'periodo_inicio': '2026-01-01T00:00:00Z',
      'periodo_fin': '2026-02-01T00:00:00Z', 'moneda': 'EUR',
      'ingreso_periodo': '1000.123456', 'disponible_para_gastar': '900',
      'gastado_periodo_anterior': 100.0, 'tendencia': 'igual',
      'categorias': [
        {'categoria_id': 'cat1', 'nombre_categoria': 'Comida',
          'limite': '123.456789', 'gastado': '100', 'estado': 'cumplido'},
      ],
    };
    preferencias = {
      'moneda_principal': 'USD', 'umbral_gasto_hormiga': '1000.123456',
      'frecuencia_hormiga_minima': 3, 'porcentaje_alerta_presupuesto': 80,
    };
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      if (metodo == 'GET' && ruta == '/cuentas') {
        return [
          {'_id': 'c1', 'nombre_cuenta': 'Origen', 'saldo': '1000.10', 'moneda': 'COP'},
          {'_id': 'c2', 'nombre_cuenta': 'Destino', 'saldo': '0', 'moneda': 'COP'},
        ];
      }
      if (metodo == 'GET' && ruta == '/transacciones') return [];
      if (metodo == 'GET' && ruta == '/categorias') {
        return [
          {'_id': 'cat1', 'nombre_categoria': 'Comida', 'tipo_categoria': 'gasto',
            'color_categoria': '0xFF2196F3', 'icono_categoria': 'restaurant',
            'es_sistema': true},
        ];
      }
      if (metodo == 'GET' && ruta == '/preferencias') return preferencias;
      if (metodo == 'PUT' || metodo == 'POST') {
        escrituras.add({'metodo': metodo, 'ruta': ruta,
          'cuerpo': Map<String, dynamic>.from(cuerpo ?? {})});
        if (ruta == '/presupuestos/p1') return {...presupuesto, ...?cuerpo};
        if (ruta == '/preferencias') return {...preferencias, ...?cuerpo};
        if (ruta == '/cuentas' || ruta == '/cuentas/c1') return {'ok': true};
        if (ruta == '/transacciones' || ruta == '/transacciones/t1' || ruta == '/transferencias') return {'ok': true};
      }
      throw StateError('Solicitud inesperada: $metodo $ruta');
    };
  });

  tearDown(() {
    ApiService.transporte = null;
    ApiService.proveedorOnline = null;
    ApiService.encolador = null;
    Sesion.token = null;
    Sesion.usuario = null;
  });

  Finder campo(String etiqueta) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == etiqueta);

  Future<void> montar(WidgetTester tester, Widget pantalla) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final router = GoRouter(initialLocation: '/form', routes: [
      GoRoute(path: '/form', builder: (_, __) => pantalla),
      GoRoute(path: '/app_entry', builder: (_, __) => const Scaffold()),
      GoRoute(path: '/presupuestos', builder: (_, __) => const Scaffold()),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(Provider<AuthController>(
      create: (_) => AuthController(),
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> guardar(WidgetTester tester, String texto) async {
    final boton = find.widgetWithText(ElevatedButton, texto);
    await tester.ensureVisible(boton);
    await tester.tap(boton);
    await tester.pumpAndSettle();
  }

  CuentaModel cuenta(String moneda, {Object saldo = '1000'}) => CuentaModel(
      idCuenta: 'c1', uid: 'u1', nombreCuenta: 'Original', saldo: saldo,
      tipoMoneda: moneda,
      icono: IconsByls.colecctionIcons.first['nombre'] as String);

  testWidgets('movimiento conserva el punto decimal al escribir y enviar', (tester) async {
    await montar(tester, const Transaccion());
    await tester.enterText(campo('Valor'), '200.25');
    expect(tester.widget<TextField>(campo('Valor')).controller!.text, '200.25');
    await tester.tap(find.text('Casa'));
    await guardar(tester, 'Guardar Transacción');
    expect(escrituras.single['cuerpo']['monto'], '200.25');
  });

  testWidgets('movimiento rechaza separadores ambiguos sin eliminar caracteres', (tester) async {
    await montar(tester, const Transaccion());
    await tester.enterText(campo('Valor'), '1,25');
    expect(tester.widget<TextField>(campo('Valor')).controller!.text, '1,25');
    await tester.tap(find.text('Casa'));
    await guardar(tester, 'Guardar Transacción');
    expect(escrituras, isEmpty);
  });

  testWidgets('edición conserva y envía los decimales del movimiento', (tester) async {
    await montar(tester, TransaccionEdit(transaccion: IncomeModel(
      idTransaccion: 't1', idCuenta: 'c1', montoTransaccion: '50.15',
      tipoTransaccion: 'Gasto', fechaTransaccion: DateTime(2026, 12, 14),
      descripcion: 'Prueba', nombreCategoria: 'Casa',
    )));
    expect(tester.widget<TextField>(campo('Valor')).controller!.text, '50.15');
    await tester.enterText(campo('Valor'), '60.15');
    expect(tester.widget<TextField>(campo('Valor')).controller!.text, '60.15');
    await guardar(tester, 'Editar Transacción');
    expect(escrituras.single['cuerpo']['monto'], '60.15');
  });

  testWidgets('transferencia conserva y envía el importe decimal exacto', (tester) async {
    await montar(tester, const TransferAccounts());
    await tester.enterText(campo('Cantidad COP'), '100.05');
    expect(tester.widget<TextField>(campo('Cantidad COP')).controller!.text, '100.05');
    await tester.enterText(campo('Descripción'), 'Transferencia exacta');
    await tester.tap(find.byWidgetPredicate((w) => w is DropdownButtonFormField).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Destino').last);
    await tester.pumpAndSettle();
    await guardar(tester, 'Transferir');
    expect(escrituras.single['cuerpo']['monto'], '100.05');
    expect(escrituras.single['cuerpo']['cuenta_destino_id'], 'c2');
  });

  for (final moneda in ['USD', 'EUR', 'COP']) {
    testWidgets('cuenta $moneda sin cambios no reescribe saldo ni moneda',
        (tester) async {
      await montar(tester, NewAccountMoney(cuenta: cuenta(moneda)));
      expect(tester.widget<TextField>(campo('Cantidad')).controller!.text,
          '1000');
      await guardar(tester, 'Actualizar cuenta');
      final cuerpo = escrituras.single['cuerpo'] as Map;
      expect(cuerpo.containsKey('saldo'), isFalse);
      expect(cuerpo.containsKey('moneda'), isFalse);
      expect(cuerpo['nombre_cuenta'], 'Original');
    });
  }

  testWidgets('cambiar solo nombre conserva el importe completo y la moneda',
      (tester) async {
    await montar(tester,
        NewAccountMoney(cuenta: cuenta('EUR', saldo: '1000.123456')));
    expect(tester.widget<TextField>(campo('Cantidad')).controller!.text,
        '1000.123456');
    await tester.enterText(campo('Nombre de la cuenta'), 'Nuevo nombre');
    await guardar(tester, 'Actualizar cuenta');
    expect(escrituras.single['cuerpo'], {
      'nombre_cuenta': 'Nuevo nombre',
      'icono_cuenta': IconsByls.colecctionIcons.first['nombre'],
    });
  });

  testWidgets('un saldo editado envía el decimal explícito sin cambiar moneda',
      (tester) async {
    await montar(tester, NewAccountMoney(cuenta: cuenta('USD')));
    await tester.enterText(campo('Cantidad'), '-1234.56');
    await guardar(tester, 'Actualizar cuenta');
    final cuerpo = escrituras.single['cuerpo'] as Map;
    expect(cuerpo['saldo'], '-1234.56');
    expect(cuerpo.containsKey('moneda'), isFalse);
  });

  for (final entry in {'1000': '1000', '1000.50': '1000.5'}.entries) {
    testWidgets('crear cuenta admite ${entry.key} sin eliminar decimales',
        (tester) async {
      await montar(tester, const NewAccountMoney());
      await tester.enterText(campo('Nombre de la cuenta'), 'Nueva');
      await tester.enterText(campo('Cantidad'), entry.key);
      await tester.tap(find.byType(CircleAvatar).first);
      await guardar(tester, 'Crear cuenta');
      final cuerpo = escrituras.single['cuerpo'] as Map;
      expect(cuerpo['saldo_inicial'], entry.value);
      expect(cuerpo['moneda'], 'COP');
    });
  }

  testWidgets('cuenta rechaza entrada inválida sin filtrar sus caracteres',
      (tester) async {
    await montar(tester, NewAccountMoney(cuenta: cuenta('COP')));
    for (final texto in ['1,000', '1.000,50', '12abc', '']) {
      await tester.enterText(campo('Cantidad'), texto);
      expect(tester.widget<TextField>(campo('Cantidad')).controller!.text, texto);
      await guardar(tester, 'Actualizar cuenta');
      expect(escrituras, isEmpty);
    }
  });

  testWidgets('presupuesto precarga sin redondear y omite importes sin cambios',
      (tester) async {
    await montar(tester,
        PresupuestoForm(presupuesto: PresupuestoModel.fromMap(presupuesto)));
    expect(tester.widget<TextField>(campo('Ingreso del periodo')).controller!.text,
        '1000.123456');
    expect(tester.widget<TextField>(campo('Límite')).controller!.text,
        '123.456789');
    await tester.enterText(campo('Nombre'), 'Solo nombre');
    await guardar(tester, 'Guardar cambios');
    final cuerpo = escrituras.single['cuerpo'] as Map;
    expect(cuerpo['nombre'], 'Solo nombre');
    expect(cuerpo.containsKey('ingreso_periodo'), isFalse);
    expect(cuerpo.containsKey('categorias'), isFalse);
    expect(cuerpo.containsKey('moneda'), isFalse);
  });

  testWidgets('presupuesto envía ingreso y límite editados sin reinterpretación',
      (tester) async {
    await montar(tester,
        PresupuestoForm(presupuesto: PresupuestoModel.fromMap(presupuesto)));
    await tester.enterText(campo('Ingreso del periodo'), '1500.25');
    await tester.enterText(campo('Límite'), '321.125');
    await guardar(tester, 'Guardar cambios');
    final cuerpo = escrituras.single['cuerpo'] as Map;
    expect(cuerpo['ingreso_periodo'], '1500.25');
    expect(cuerpo['categorias'], [
      {'categoria_id': 'cat1', 'limite': '321.125'},
    ]);
    expect(cuerpo.containsKey('moneda'), isFalse);
  });

  testWidgets('presupuesto mantiene validación positiva y rechaza formatos mixtos',
      (tester) async {
    await montar(tester,
        PresupuestoForm(presupuesto: PresupuestoModel.fromMap(presupuesto)));
    for (final texto in ['1,000.50', '-10', '0']) {
      await tester.enterText(campo('Ingreso del periodo'), texto);
      await guardar(tester, 'Guardar cambios');
      expect(escrituras, isEmpty);
    }
  });

  testWidgets('preferencias sin cambios no provoca una escritura innecesaria',
      (tester) async {
    await montar(tester, const PreferenciasPage());
    await guardar(tester, 'Guardar preferencias');
    expect(escrituras, isEmpty);
  });

  testWidgets('preferencias conserva umbral y moneda al modificar solo frecuencia',
      (tester) async {
    await montar(tester, const PreferenciasPage());
    expect(tester.widget<TextField>(campo('Umbral de gasto hormiga')).controller!.text,
        '1000.123456');
    await tester.enterText(campo('Frecuencia mínima (veces)'), '4');
    await guardar(tester, 'Guardar preferencias');
    final cuerpo = escrituras.single['cuerpo'] as Map;
    expect(cuerpo['frecuencia_hormiga_minima'], 4);
    expect(cuerpo.containsKey('umbral_gasto_hormiga'), isFalse);
    expect(cuerpo.containsKey('moneda_principal'), isFalse);
  });

  testWidgets('preferencias envía umbral decimal editado', (tester) async {
    await montar(tester, const PreferenciasPage());
    await tester.enterText(campo('Umbral de gasto hormiga'), '1234.50');
    await guardar(tester, 'Guardar preferencias');
    final cuerpo = escrituras.single['cuerpo'] as Map;
    expect(cuerpo['umbral_gasto_hormiga'], '1234.5');
    expect(cuerpo.containsKey('moneda_principal'), isFalse);
  });

  testWidgets('preferencias rechaza umbrales inválidos, negativos y cero',
      (tester) async {
    await montar(tester, const PreferenciasPage());
    for (final texto in ['1.000,50', '-10', '0']) {
      await tester.enterText(campo('Umbral de gasto hormiga'), texto);
      await guardar(tester, 'Guardar preferencias');
      expect(escrituras, isEmpty);
    }
  });
}
