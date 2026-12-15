// Pruebas del contrato de la Fase 5 (modelos + controller de notificaciones).
// Usan fixtures con la forma exacta que serializa el backend
// (ObjectId->string, Decimal128->number, Date->ISO) y el punto de inyección
// ApiService.transporte para no tocar la red.
import 'package:byls_app/controllers/notificacion_controller.dart';
import 'package:byls_app/models/preferencia_model.dart';
import 'package:byls_app/models/presupuesto_model.dart';
import 'package:byls_app/models/transacciones_model.dart';
import 'package:byls_app/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PresupuestoModel.fromMap (respuesta evaluada del backend)', () {
    final p = PresupuestoModel.fromMap({
      '_id': '665f00000000000000000001',
      'nombre': 'Enero',
      'tipo_periodo': 'mensual',
      'periodo_inicio': '2026-01-01T00:00:00.000Z',
      'periodo_fin': '2026-01-31T00:00:00.000Z',
      'moneda': 'COP',
      'ingreso_periodo': '3000000',
      'disponible_para_gastar': '2100000',
      'gastado_periodo_anterior': 950000,
      'tendencia': 'mejora',
      'categorias': [
        {
          'categoria_id': '665f00000000000000000002',
          'nombre_categoria': 'Alimentación',
          'limite': '500000',
          'gastado': '620000',
          'estado': 'excedido',
        },
        {
          'categoria_id': '665f00000000000000000003',
          'nombre_categoria': 'Transporte',
          'limite': '200000',
          'gastado': '160000',
          'estado': 'al_limite',
        },
      ],
    });

    test('parsea montos, fechas y categorías', () {
      expect(p.id, '665f00000000000000000001');
      expect(p.ingresoPeriodo, 3000000);
      expect(p.disponibleParaGastar, 2100000);
      expect(p.tendencia, 'mejora');
      expect(p.categorias, hasLength(2));
      expect(p.categorias.first.nombreCategoria, 'Alimentación');
      expect(p.categorias.first.porcentaje, closeTo(1.24, 0.001));
    });

    test('totales y estado global (peor caso)', () {
      expect(p.gastadoTotal, 780000);
      expect(p.limiteTotal, 700000);
      expect(p.estadoGlobal, 'excedido');
    });

    test('toMap genera el cuerpo de POST/PUT', () {
      final cuerpo = p.toMap();
      expect(cuerpo['tipo_periodo'], 'mensual');
      expect(cuerpo['categorias'], [
        {'categoria_id': '665f00000000000000000002', 'limite': '500000'},
        {'categoria_id': '665f00000000000000000003', 'limite': '200000'},
      ]);
    });
  });

  group('PreferenciaModel', () {
    test('defaults del backend cuando no hay documento', () {
      // GET /preferencias sin guardar responde estos valores.
      final prefs = PreferenciaModel.fromMap({
        'moneda_principal': 'COP',
        'umbral_gasto_hormiga': '20000',
        'frecuencia_hormiga_minima': 3,
        'porcentaje_alerta_presupuesto': 80,
      });
      expect(prefs.monedaPrincipal, 'COP');
      expect(prefs.umbralGastoHormiga, 20000);
      expect(prefs.toMap()['porcentaje_alerta_presupuesto'], 80);
    });
  });

  group('IncomeModel (RF-12)', () {
    test('expone categoriaId desde la categoría embebida', () {
      final t = IncomeModel.fromMap({
        '_id': 't1',
        'cuenta_id': 'c1',
        'monto': '45000',
        'tipo': 'gasto',
        'fecha': '2026-01-05T00:00:00.000Z',
        'descripcion': 'Bus',
        'categoria': {
          'id': '665f00000000000000000002',
          'nombre_categoria': 'Transporte',
          'color_categoria': '0xFF2196F3',
        },
      });
      expect(t.categoriaId, '665f00000000000000000002');
      expect(t.idCategoria, t.categoriaId);
    });
  });

  group('NotificacionController con transporte stub', () {
    final llamadas = <(String, String, Map<String, dynamic>?)>[];

    setUp(() {
      llamadas.clear();
      ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
        llamadas.add((metodo, ruta, cuerpo));
        if (metodo == 'GET' && ruta == '/notificaciones') {
          return [
            {
              '_id': 'n1',
              'presupuesto_id': 'p1',
              'categoria_id': 'c1',
              'tipo': 'excedido',
              'mensaje': 'Te pasaste del presupuesto de Alimentación.',
              'leida': false,
              'creada_en': '2026-01-06T12:00:00.000Z',
            },
            {
              '_id': 'n2',
              'presupuesto_id': 'p1',
              'categoria_id': 'c2',
              'tipo': 'al_limite',
              'mensaje': 'Estás cerca del límite en Transporte.',
              'leida': true,
              'creada_en': '2026-01-05T12:00:00.000Z',
            },
          ];
        }
        if (metodo == 'PATCH') return {'ok': true, 'leida': true};
        if (metodo == 'POST') return {'ok': true, 'marcadas': 1};
        return null;
      };
    });

    tearDown(() => ApiService.transporte = null);

    test('cargar cuenta las no leídas y marcarLeida usa PATCH', () async {
      final ctrl = NotificacionController();
      await ctrl.cargar();
      expect(ctrl.notificaciones, hasLength(2));
      expect(ctrl.noLeidas, 1);
      expect(ctrl.notificaciones.first.presupuestoId, 'p1');
      expect(ctrl.notificaciones.first.esExcedido, isTrue);

      await ctrl.marcarLeida('n1');
      expect(llamadas.any((l) => l.$1 == 'PATCH'), isTrue);
      expect(llamadas.firstWhere((l) => l.$1 == 'PATCH').$2,
          '/notificaciones/n1/leida');
      expect(llamadas.firstWhere((l) => l.$1 == 'PATCH').$3, {'leida': true});
      expect(ctrl.noLeidas, 0);
      expect(ctrl.notificaciones.first.leida, isTrue);
    });
  });
}
