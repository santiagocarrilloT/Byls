import 'package:byls_app/models/preferencia_model.dart';
import 'package:byls_app/services/api_service.dart';

/// Preferencias del usuario: moneda principal, umbral/frecuencia de gasto
/// hormiga y % de alerta de presupuestos. Alimentan reportes y evaluaciones
/// del backend, así que la UI solo guarda y el servidor recalcula.
class PreferenciaController {
  Future<PreferenciaModel> obtener() async {
    final datos = await ApiService.get('/preferencias');
    return PreferenciaModel.fromMap(datos as Map<String, dynamic>);
  }

  Future<PreferenciaModel> guardar(PreferenciaModel preferencias,
      {PreferenciaModel? original}) async {
    // Evita que guardar sin cambios vuelva a procesar el umbral en el backend.
    if (original != null &&
        preferencias.monedaPrincipal == original.monedaPrincipal &&
        preferencias.umbralGastoHormigaExacto == original.umbralGastoHormigaExacto &&
        preferencias.frecuenciaHormigaMinima == original.frecuenciaHormigaMinima &&
        preferencias.porcentajeAlertaPresupuesto ==
            original.porcentajeAlertaPresupuesto) {
      return original;
    }
    final cuerpo = preferencias.toMap();
    if (original != null) {
      if (preferencias.umbralGastoHormigaExacto == original.umbralGastoHormigaExacto) {
        cuerpo.remove('umbral_gasto_hormiga');
      }
      if (preferencias.monedaPrincipal == original.monedaPrincipal) {
        cuerpo.remove('moneda_principal');
      }
    }
    final datos = await ApiService.put('/preferencias', cuerpo);
    return PreferenciaModel.fromMap(datos as Map<String, dynamic>);
  }
}
