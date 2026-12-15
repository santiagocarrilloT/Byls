import 'package:byls_app/utils/dinero.dart';
class ExchangeRate {
  final String divisaActual;
  final String divisaNueva;
  final double cantidad;

  ExchangeRate({
    required this.divisaActual,
    required this.divisaNueva,
    required this.cantidad,
  });

  /// Formato del backend: { moneda_origen, moneda_destino, tasa, ... }.
  factory ExchangeRate.fromJson(
      Map<String, dynamic> json, String from, String to) {
    return ExchangeRate(
      divisaActual: from,
      divisaNueva: to,
      cantidad: Dinero.visual(json['tasa']),
    );
  }
}
