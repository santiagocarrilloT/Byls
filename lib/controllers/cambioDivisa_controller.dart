import 'package:byls_app/services/api_service.dart';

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
    throw ApiException(409, 'Conversión masiva deshabilitada. Conserva cada cuenta en su moneda original.');
  }
}
