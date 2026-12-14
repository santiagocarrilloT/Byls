import 'package:flutter/material.dart';

/// Documento de la colección "notificaciones" (RF-21). El backend la crea al
/// evaluar un presupuesto cuando una categoría entra en al_limite/excedido, y
/// el GET ya ordena no-leídas primero (leida asc, creada_en desc).
class NotificacionModel {
  final String id;
  final String? presupuestoId;
  final String? categoriaId;
  final String tipo; // al_limite | excedido
  final String mensaje;
  final bool leida;
  final DateTime creadaEn;

  const NotificacionModel({
    required this.id,
    this.presupuestoId,
    this.categoriaId,
    required this.tipo,
    required this.mensaje,
    required this.leida,
    required this.creadaEn,
  });

  factory NotificacionModel.fromMap(Map<String, dynamic> map) {
    final creada = map['creada_en'] == null
        ? DateTime.now()
        : DateTime.parse(map['creada_en'].toString()).toLocal();
    return NotificacionModel(
      id: map['_id']?.toString() ?? map['id']?.toString() ?? '',
      presupuestoId: map['presupuesto_id']?.toString(),
      categoriaId: map['categoria_id']?.toString(),
      tipo: map['tipo']?.toString() ?? 'al_limite',
      mensaje: map['mensaje']?.toString() ?? '',
      leida: map['leida'] == true,
      creadaEn: creada,
    );
  }

  NotificacionModel conLeida(bool valor) => NotificacionModel(
        id: id,
        presupuestoId: presupuestoId,
        categoriaId: categoriaId,
        tipo: tipo,
        mensaje: mensaje,
        leida: valor,
        creadaEn: creadaEn,
      );

  bool get esExcedido => tipo == 'excedido';

  Color get colorTipo =>
      esExcedido ? const Color(0xFFF44336) : const Color(0xFFFF9800);

  IconData get iconoTipo =>
      esExcedido ? Icons.alarm_on_outlined : Icons.warning_amber_outlined;
}
