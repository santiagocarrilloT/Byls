import 'package:byls_app/utils/dinero.dart';
import 'package:flutter/material.dart';

/// Límite por categoría dentro de un presupuesto (RF-16–20).
/// `estado` lo calcula el backend al evaluar: cumplido | al_limite | excedido.
class CategoriaPresupuesto {
  final String categoriaId;
  final String nombreCategoria;
  final String limiteExacto;
  double get limite => Dinero.visual(limiteExacto);
  final String gastadoExacto;
  double get gastado => Dinero.visual(gastadoExacto);
  final String estado;

  CategoriaPresupuesto({
    required this.categoriaId,
    required this.nombreCategoria,
    required Object limite,
    Object gastado = 0,
    this.estado = 'cumplido',
  }) : limiteExacto = Dinero.lectura(limite), gastadoExacto = Dinero.lectura(gastado);

  factory CategoriaPresupuesto.fromMap(Map<String, dynamic> map) {
    return CategoriaPresupuesto(
      categoriaId: map['categoria_id']?.toString() ?? '',
      nombreCategoria: map['nombre_categoria']?.toString() ?? 'Categoría',
      limite: map['limite'],
      gastado: map['gastado'],
      estado: map['estado']?.toString() ?? 'cumplido',
    );
  }

  /// Forma que espera POST/PUT /presupuestos.
  Map<String, dynamic> toMap() => {
        'categoria_id': categoriaId,
        'limite': limiteExacto,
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
  final String ingresoPeriodoExacto;
  double get ingresoPeriodo => Dinero.visual(ingresoPeriodoExacto);
  final String disponibleParaGastarExacto;
  double get disponibleParaGastar => Dinero.visual(disponibleParaGastarExacto);
  final String gastadoPeriodoAnteriorExacto;
  double get gastadoPeriodoAnterior => Dinero.visual(gastadoPeriodoAnteriorExacto);
  final String tendencia; // mejora | desmejora | igual
  final DateTime? creadoEn;
  final DateTime? actualizadoEn;
  final List<CategoriaPresupuesto> categorias;

  PresupuestoModel({
    required this.id,
    required this.nombre,
    required this.tipoPeriodo,
    required this.periodoInicio,
    required this.periodoFin,
    required this.moneda,
    required Object ingresoPeriodo,
    required Object disponibleParaGastar,
    required Object gastadoPeriodoAnterior,
    required this.tendencia,
    this.creadoEn,
    this.actualizadoEn,
    required this.categorias,
  }) : ingresoPeriodoExacto = Dinero.lectura(ingresoPeriodo), disponibleParaGastarExacto = Dinero.lectura(disponibleParaGastar), gastadoPeriodoAnteriorExacto = Dinero.lectura(gastadoPeriodoAnterior);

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
      ingresoPeriodo: map['ingreso_periodo'],
      disponibleParaGastar: map['disponible_para_gastar'],
      gastadoPeriodoAnterior:
          map['gastado_periodo_anterior'],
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
        'ingreso_periodo': ingresoPeriodoExacto,
        'categorias': categorias.map((c) => c.toMap()).toList(),
      };

  String get gastadoTotalExacto => categorias.fold('0', (String suma, c) => Dinero.sumar(suma, c.gastadoExacto));
  double get gastadoTotal => Dinero.visual(gastadoTotalExacto);

  String get limiteTotalExacto => categorias.fold('0', (String suma, c) => Dinero.sumar(suma, c.limiteExacto));
  double get limiteTotal => Dinero.visual(limiteTotalExacto);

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
