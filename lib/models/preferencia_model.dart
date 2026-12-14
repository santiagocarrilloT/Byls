import 'package:byls_app/services/api_service.dart';

/// Preferencias del usuario (colección preferencias_usuario, 1 a 1).
/// GET /preferencias devuelve estos valores con defaults del backend si el
/// usuario aún no guardó ninguno (COP, 20000, 3, 80).
class PreferenciaModel {
  final String monedaPrincipal;
  final double umbralGastoHormiga;
  final int frecuenciaHormigaMinima;
  final int porcentajeAlertaPresupuesto;

  const PreferenciaModel({
    required this.monedaPrincipal,
    required this.umbralGastoHormiga,
    required this.frecuenciaHormigaMinima,
    required this.porcentajeAlertaPresupuesto,
  });

  factory PreferenciaModel.fromMap(Map<String, dynamic> map) {
    return PreferenciaModel(
      monedaPrincipal: map['moneda_principal']?.toString() ?? 'COP',
      umbralGastoHormiga: ApiService.aDouble(map['umbral_gasto_hormiga']),
      frecuenciaHormigaMinima:
          (map['frecuencia_hormiga_minima'] as num?)?.toInt() ?? 3,
      porcentajeAlertaPresupuesto:
          (map['porcentaje_alerta_presupuesto'] as num?)?.toInt() ?? 80,
    );
  }

  /// Cuerpo para PUT /preferencias.
  Map<String, dynamic> toMap() => {
        'moneda_principal': monedaPrincipal,
        'umbral_gasto_hormiga': umbralGastoHormiga,
        'frecuencia_hormiga_minima': frecuenciaHormigaMinima,
        'porcentaje_alerta_presupuesto': porcentajeAlertaPresupuesto,
      };

  PreferenciaModel copyWith({
    String? monedaPrincipal,
    double? umbralGastoHormiga,
    int? frecuenciaHormigaMinima,
    int? porcentajeAlertaPresupuesto,
  }) =>
      PreferenciaModel(
        monedaPrincipal: monedaPrincipal ?? this.monedaPrincipal,
        umbralGastoHormiga: umbralGastoHormiga ?? this.umbralGastoHormiga,
        frecuenciaHormigaMinima:
            frecuenciaHormigaMinima ?? this.frecuenciaHormigaMinima,
        porcentajeAlertaPresupuesto:
            porcentajeAlertaPresupuesto ?? this.porcentajeAlertaPresupuesto,
      );
}
