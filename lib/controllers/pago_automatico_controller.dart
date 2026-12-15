import 'package:byls_app/utils/dinero.dart';
import 'package:byls_app/services/api_service.dart';

/// Pagos automáticos. El backend ejecuta la transacción en la fecha
/// (colección transacciones_automaticas + scheduler); el teléfono solo
/// programa una notificación local de recordatorio.
class PagoAutomaticoController {
  static Future<Map<String, dynamic>> crear({
    required String cuentaId,
    required String nombre,
    required String categoria,
    required Object monto,
    required String tipo, // 'Ingreso' | 'Gasto'
    required DateTime fecha,
    String frecuencia = 'unica',
    String? idLocal,
  }) async {
    final respuesta = await ApiService.post('/pagos-automaticos', {
      if (idLocal != null) 'id_local': idLocal,
      'cuenta_id': cuentaId,
      'nombre': nombre,
      'nombre_categoria': categoria,
      'monto': Dinero.texto(monto),
      'tipo': tipo.toLowerCase(),
      'frecuencia': frecuencia,
      'fecha_inicio': fecha.toUtc().toIso8601String(),
      'proxima_fecha': fecha.toUtc().toIso8601String(),
    });
    return Map<String, dynamic>.from(respuesta as Map);
  }
}
