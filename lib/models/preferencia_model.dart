import 'package:byls_app/utils/dinero.dart';

/// Preferencias del usuario (colección preferencias_usuario, 1 a 1).
/// GET /preferencias devuelve estos valores con defaults del backend si el
/// usuario aún no guardó ninguno (COP, 20000, 3, 80).
class PreferenciaModel {
  final String monedaPrincipal;
  final String umbralGastoHormigaExacto;
  double get umbralGastoHormiga => Dinero.visual(umbralGastoHormigaExacto);
  final int frecuenciaHormigaMinima;
  final int porcentajeAlertaPresupuesto;

  PreferenciaModel({
    required this.monedaPrincipal,
    required Object umbralGastoHormiga,
    required this.frecuenciaHormigaMinima,
    required this.porcentajeAlertaPresupuesto,
  }) : umbralGastoHormigaExacto = Dinero.lectura(umbralGastoHormiga);

  factory PreferenciaModel.fromMap(Map<String, dynamic> map) {
    return PreferenciaModel(
      monedaPrincipal: map['moneda_principal']?.toString() ?? 'COP',
      umbralGastoHormiga: map['umbral_gasto_hormiga'],
      frecuenciaHormigaMinima:
          (map['frecuencia_hormiga_minima'] as num?)?.toInt() ?? 3,
      porcentajeAlertaPresupuesto:
          (map['porcentaje_alerta_presupuesto'] as num?)?.toInt() ?? 80,
    );
  }

  /// Cuerpo para PUT /preferencias.
  Map<String, dynamic> toMap() => {
        'moneda_principal': monedaPrincipal,
        'umbral_gasto_hormiga': umbralGastoHormigaExacto,
        'frecuencia_hormiga_minima': frecuenciaHormigaMinima,
        'porcentaje_alerta_presupuesto': porcentajeAlertaPresupuesto,
      };

  PreferenciaModel copyWith({
    String? monedaPrincipal,
    Object? umbralGastoHormiga,
    int? frecuenciaHormigaMinima,
    int? porcentajeAlertaPresupuesto,
  }) =>
      PreferenciaModel(
        monedaPrincipal: monedaPrincipal ?? this.monedaPrincipal,
        umbralGastoHormiga: umbralGastoHormiga ?? this.umbralGastoHormigaExacto,
        frecuenciaHormigaMinima:
            frecuenciaHormigaMinima ?? this.frecuenciaHormigaMinima,
        porcentajeAlertaPresupuesto:
            porcentajeAlertaPresupuesto ?? this.porcentajeAlertaPresupuesto,
      );
}
