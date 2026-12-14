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

  Future<PreferenciaModel> guardar(PreferenciaModel preferencias) async {
    final datos = await ApiService.put('/preferencias', preferencias.toMap());
    return PreferenciaModel.fromMap(datos as Map<String, dynamic>);
  }
}
