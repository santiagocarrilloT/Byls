import 'package:byls_app/utils/dinero.dart';
import 'package:byls_app/services/api_service.dart';

class TransferenciaController {
  // El backend crea la transferencia + las 2 transacciones enlazadas y mueve
  // ambos saldos en una sola sesión transaccional.
  Future<void> insertarTransferencia(
      String idCuentaOrigen,
      String idCuentaDestino,
      Object cantidad,
      String descripcion,
      DateTime fechaTransferencia,
      {String? idLocal}) async {
    await ApiService.post('/transferencias', {
      'cuenta_origen_id': idCuentaOrigen,
      'cuenta_destino_id': idCuentaDestino,
      'monto': Dinero.texto(cantidad),
      'descripcion': descripcion,
      'fecha': fechaTransferencia.toUtc().toIso8601String(),
      if (idLocal != null) 'id_local': idLocal,
    });
  }

  Future<void> deleteTransferencia(String idTransferencia) async {
    await ApiService.delete('/transferencias/$idTransferencia');
  }
}
