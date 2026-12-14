import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/exchange_rate.dart';

/// Obtiene la tasa de cambio desde el backend (`GET /tasas-cambio` con
/// `actualizar=true`), que consulta Frankfurter (gratis, sin clave) y la
/// cachea en MongoDB.
///
/// La app no guarda credenciales de terceros: solo pide la tasa con su token
/// de sesión y el backend resuelve el proveedor.
class ConversorService {
  Future<ExchangeRate> getChangeRate(String from, String to) async {
    final datos = await ApiService.get('/tasas-cambio', query: {
      'moneda_origen': from,
      'moneda_destino': to,
      'actualizar': 'true',
    }) as Map<String, dynamic>;

    return ExchangeRate.fromJson(datos, from, to);
  }
}
