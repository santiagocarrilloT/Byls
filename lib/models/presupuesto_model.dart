import 'package:byls_app/services/api_service.dart';
import 'package:flutter/material.dart';

/// Límite por categoría dentro de un presupuesto (RF-16–20).
/// `estado` lo calcula el backend al evaluar: cumplido | al_limite | excedido.
class CategoriaPresupuesto {
  final String categoriaId;
  final String nombreCategoria;
  final double limite;
  final double gastado;
  final String estado;

  const CategoriaPresupuesto({
    required this.categoriaId,
    required this.nombreCategoria,
    required this.limite,
    this.gastado = 0,
    this.estado = 'cumplido',
  });

  factory CategoriaPresupuesto.fromMap(Map<String, dynamic> map) {
    return CategoriaPresupuesto(
      categoriaId: map['categoria_id']?.toString() ?? '',
      nombreCategoria: map['nombre_categoria']?.toString() ?? 'Categoría',
      limite: ApiService.aDouble(map['limite']),
      gastado: ApiService.aDouble(map['gastado']),
      estado: map['estado']?.toString() ?? 'cumplido',
    );
  }

  /// Forma que espera POST/PUT /presupuestos.
  Map<String, dynamic> toMap() => {
        'categoria_id': categoriaId,
        'limite': limite,
      };

  /// 0..n (puede pasar de 1 si está excedido; la UI lo acota para la barra).
  double get porcentaje => limite > 0 ? gastado / limite : 0;

  Color get colorEstado {
    switch (estado) {
      case 'excedido':
        return const Color(0xFFF44336);
      case 'al_limite':
        return const Color(0xFFFF9800);
      default:
        return const Color(0xFF4CAF50);
    }
  }

  String get etiquetaEstado {
    switch (estado) {
      case 'excedido':
        return 'Excedido';
      case 'al_limite':
        return 'Cerca del límite';
      default:
        return 'Cumplido';
    }
  }
}

/// Documento de la colección "presupuestos" (RF-16–20), ya evaluado por el
/// backend: trae gastado/estado por categoría, disponible y tendencia.
class PresupuestoModel {
  final String id;
  final String nombre;
  final String tipoPeriodo; // semanal | mensual | personalizado
  final DateTime periodoInicio;
  final DateTime periodoFin;
  final String moneda;
  final double ingresoPeriodo;
  final double disponibleParaGastar;
  final double gastadoPeriodoAnterior;
  final String tendencia; // mejora | desmejora | igual
  final DateTime? creadoEn;
  final DateTime? actualizadoEn;
  final List<CategoriaPresupuesto> categorias;

  const PresupuestoModel({
    required this.id,
    required this.nombre,
    required this.tipoPeriodo,
    required this.periodoInicio,
    required this.periodoFin,
    required this.moneda,
    required this.ingresoPeriodo,
    required this.disponibleParaGastar,
    required this.gastadoPeriodoAnterior,
    required this.tendencia,
    this.creadoEn,
    this.actualizadoEn,
    required this.categorias,
  });

  factory PresupuestoModel.fromMap(Map<String, dynamic> map) {
    DateTime? fecha(String clave) => map[clave] == null
        ? null
        : DateTime.parse(map[clave].toString()).toLocal();
    final cats = (map['categorias'] as List<dynamic>?) ?? const [];
    return PresupuestoModel(
      id: map['_id']?.toString() ?? map['id']?.toString() ?? '',
      nombre: map['nombre']?.toString() ?? 'Presupuesto',
      tipoPeriodo: map['tipo_periodo']?.toString() ?? 'mensual',
      periodoInicio: fecha('periodo_inicio') ?? DateTime.now(),
      periodoFin: fecha('periodo_fin') ?? DateTime.now(),
      moneda: map['moneda']?.toString() ?? '',
      ingresoPeriodo: ApiService.aDouble(map['ingreso_periodo']),
      disponibleParaGastar: ApiService.aDouble(map['disponible_para_gastar']),
      gastadoPeriodoAnterior:
          ApiService.aDouble(map['gastado_periodo_anterior']),
      tendencia: map['tendencia']?.toString() ?? 'igual',
      creadoEn: fecha('creado_en'),
      actualizadoEn: fecha('actualizado_en'),
      categorias: cats
          .map((c) => CategoriaPresupuesto.fromMap(c as Map<String, dynamic>))
          .toList(),
    );
  }

  /// Cuerpo para POST (crear) y PUT (editar, el backend acepta parcial).
  Map<String, dynamic> toMap() => {
        'nombre': nombre,
        'tipo_periodo': tipoPeriodo,
        'periodo_inicio': periodoInicio.toUtc().toIso8601String(),
        'periodo_fin': periodoFin.toUtc().toIso8601String(),
        'moneda': moneda,
        'ingreso_periodo': ingresoPeriodo,
        'categorias': categorias.map((c) => c.toMap()).toList(),
      };

  double get gastadoTotal =>
      categorias.fold(0.0, (suma, c) => suma + c.gastado);

  double get limiteTotal => categorias.fold(0.0, (suma, c) => suma + c.limite);

  double get porcentajeGlobal =>
      limiteTotal > 0 ? gastadoTotal / limiteTotal : 0;

  /// Estado "peor caso" entre las categorías, para la tarjeta en la lista.
  String get estadoGlobal {
    if (categorias.any((c) => c.estado == 'excedido')) return 'excedido';
    if (categorias.any((c) => c.estado == 'al_limite')) return 'al_limite';
    return 'cumplido';
  }

  Color get colorEstadoGlobal {
    switch (estadoGlobal) {
      case 'excedido':
        return const Color(0xFFF44336);
      case 'al_limite':
        return const Color(0xFFFF9800);
      default:
        return const Color(0xFF4CAF50);
    }
  }

  bool get esVigente {
    final ahora = DateTime.now();
    return !ahora.isBefore(periodoInicio) && !ahora.isAfter(periodoFin);
  }
}
