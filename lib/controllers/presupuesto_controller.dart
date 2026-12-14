import 'package:byls_app/models/presupuesto_model.dart';
import 'package:byls_app/services/api_service.dart';

/// Presupuestos (RF-16–20). El backend evalúa al crear/editar/recalcular y
/// tras cada gasto del periodo, así que las respuestas ya traen gastado,
/// estado, disponible y tendencia calculados.
class PresupuestoController {
  Future<List<PresupuestoModel>> listar({bool vigentes = false}) async {
    final datos = await ApiService.get('/presupuestos', query: {
      if (vigentes) 'vigentes': 'true',
    });
    return (datos as List<dynamic>)
        .map((p) => PresupuestoModel.fromMap(p as Map<String, dynamic>))
        .toList();
  }

  Future<PresupuestoModel> obtener(String id) async {
    final datos = await ApiService.get('/presupuestos/$id');
    return PresupuestoModel.fromMap(datos as Map<String, dynamic>);
  }

  Future<PresupuestoModel> crear(PresupuestoModel presupuesto) async {
    final datos = await ApiService.post('/presupuestos', presupuesto.toMap());
    return PresupuestoModel.fromMap(datos as Map<String, dynamic>);
  }

  Future<PresupuestoModel> actualizar(
      String id, PresupuestoModel presupuesto) async {
    final datos =
        await ApiService.put('/presupuestos/$id', presupuesto.toMap());
    return PresupuestoModel.fromMap(datos as Map<String, dynamic>);
  }

  /// POST /presupuestos/:id/evaluar — fuerza el recálculo (botón en el detalle).
  Future<PresupuestoModel> recalcular(String id) async {
    final datos = await ApiService.post('/presupuestos/$id/evaluar', {});
    return PresupuestoModel.fromMap(datos as Map<String, dynamic>);
  }

  Future<void> eliminar(String id) async {
    await ApiService.delete('/presupuestos/$id');
  }
}
