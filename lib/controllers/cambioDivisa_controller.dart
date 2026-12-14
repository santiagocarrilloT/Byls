import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/offline/almacen_local.dart';

/// Cambia la moneda de todas las cuentas y movimientos del usuario.
class CambiosDivisaController {
  /// Tasa: 1 unidad de la moneda actual equivale a [cantidadConversion] de
  /// [tipoMoneda].
  final double cantidadConversion;

  /// Moneda destino (ISO 4217).
  final String tipoMoneda;

  CambiosDivisaController({
    required this.cantidadConversion,
    required this.tipoMoneda,
  });

  /// Convierte todas las cuentas y movimientos en una sola operación del
  /// backend. Al terminar, descarta la caché offline de las colecciones
  /// afectadas: si no, al quedarse sin red se verían montos en la moneda vieja.
  Future<void> convertirDivisas() async {
    await ApiService.post('/cuentas/convertir-divisa', {
      'moneda': tipoMoneda,
      'tasa': cantidadConversion,
    });

    for (final prefijo in const [
      '/cuentas',
      '/transacciones',
      '/transferencias',
      '/reportes',
      '/pagos-automaticos',
    ]) {
      await AlmacenLocal.invalidarPorPrefijo(prefijo);
    }
  }
}
