import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Una escritura hecha sin conexión que aún no llegó al backend (RF-30).
class OperacionPendiente {
  final String id; // id de la operación en la cola (uuid)
  final String metodo; // POST | PUT | DELETE
  final String ruta; // p. ej. /transacciones/<id>
  final Map<String, dynamic> cuerpo;
  final Map<String, dynamic> query;
  final String?
      idLocal; // uuid enviado al backend para que el reintento sea idempotente
  final String uid; // dueño de la operación
  final int intentos;
  final DateTime creadaEn;

  const OperacionPendiente({
    required this.id,
    required this.metodo,
    required this.ruta,
    required this.uid,
    this.cuerpo = const {},
    this.query = const {},
    this.idLocal,
    this.intentos = 0,
    required this.creadaEn,
  });

  factory OperacionPendiente.nueva({
    required String metodo,
    required String ruta,
    required String uid,
    Map<String, dynamic> cuerpo = const {},
    Map<String, dynamic> query = const {},
    String? idLocal,
  }) {
    return OperacionPendiente(
      id: const Uuid().v4(),
      metodo: metodo,
      ruta: ruta,
      cuerpo: cuerpo,
      query: query,
      idLocal: idLocal,
      uid: uid,
      creadaEn: DateTime.now(),
    );
  }

  factory OperacionPendiente.fromJson(Map<String, dynamic> json) {
    return OperacionPendiente(
      id: json['id'] as String,
      metodo: json['metodo'] as String,
      ruta: json['ruta'] as String,
      cuerpo: _mapa(json['cuerpo']),
      query: _mapa(json['query']),
      idLocal: json['id_local'] as String?,
      uid: json['uid'] as String? ?? '',
      intentos: (json['intentos'] as num?)?.toInt() ?? 0,
      creadaEn: DateTime.tryParse(json['creada_en'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'metodo': metodo,
        'ruta': ruta,
        'cuerpo': cuerpo,
        'query': query,
        'id_local': idLocal,
        'uid': uid,
        'intentos': intentos,
        'creada_en': creadaEn.toIso8601String(),
      };

  static Map<String, dynamic> _mapa(dynamic valor) =>
      valor is Map ? Map<String, dynamic>.from(valor) : <String, dynamic>{};

  OperacionPendiente conIntento() => OperacionPendiente(
        id: id,
        metodo: metodo,
        ruta: ruta,
        cuerpo: cuerpo,
        query: query,
        idLocal: idLocal,
        uid: uid,
        intentos: intentos + 1,
        creadaEn: creadaEn,
      );

  /// Reemplaza los ids temporales (`id_local`) por los `_id` reales que ya
  /// asignó el backend, en la ruta, el cuerpo y el query.
  ///
  /// Es lo que permite crear una cuenta sin red y luego usarla en una
  /// transacción: al reenviar, la cuenta ya tiene su ObjectId real.
  OperacionPendiente reescribir(Map<String, String> cambios) {
    if (cambios.isEmpty) return this;

    String valor(String texto) => cambios[texto] ?? texto;

    String mapaRuta(String original) =>
        original.split('/').map(valor).join('/');

    Map<String, dynamic> mapaCampos(Map<String, dynamic> original) =>
        original.map((k, v) => MapEntry(k, v is String ? valor(v) : v));

    return OperacionPendiente(
      id: id,
      metodo: metodo,
      ruta: mapaRuta(ruta),
      cuerpo: mapaCampos(cuerpo),
      query: mapaCampos(query),
      idLocal: idLocal,
      uid: uid,
      intentos: intentos,
      creadaEn: creadaEn,
    );
  }
}

/// Cola persistente de escrituras pendientes (outbox), una por usuario.
///
/// Las mutaciones (encolar, eliminar, contar intentos, reescribir ids) se
/// serializan con una cadena de futures: dos escrituras que lleguen al tiempo
/// no pueden pisarse al leer-modificar-guardar la lista completa.
class ColaSincronizacion {
  static const String _prefijo = 'byls_cola';

  static String _clave(String uid) => '${_prefijo}_$uid';

  static Future<void> _cadena = Future<void>.value();

  static Future<T> _bloqueado<T>(Future<T> Function() accion) async {
    final previo = _cadena;
    final candado = Completer<void>();
    _cadena = candado.future;
    try {
      await previo;
      return await accion();
    } finally {
      candado.complete();
    }
  }

  static Future<List<OperacionPendiente>> cargar(String uid) => _cargar(uid);

  static Future<List<OperacionPendiente>> _cargar(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    final crudo = prefs.getString(_clave(uid));
    if (crudo == null || crudo.isEmpty) return <OperacionPendiente>[];
    try {
      final lista = jsonDecode(crudo) as List<dynamic>;
      final operaciones = lista.map((e) => OperacionPendiente.fromJson(
          Map<String, dynamic>.from(e as Map))).toList();
      if (operaciones.any((o) => o.uid != uid)) {
        throw StateError('La cola contiene operaciones de otro usuario');
      }
      return operaciones;
    } catch (_) {
      // Conservar el valor original: nunca sobrescribir una cola ilegible.
      throw StateError('No se puede leer la cola pendiente. Sus datos se conservan.');
    }
  }

  static Future<void> guardar(
          String uid, List<OperacionPendiente> operaciones) =>
      _bloqueado(() => _guardar(uid, operaciones));

  static Future<void> _guardar(
      String uid, List<OperacionPendiente> operaciones) async {
    if (operaciones.any((o) => o.uid != uid)) throw StateError('La cola pertenece a otro usuario');
    final prefs = await SharedPreferences.getInstance();
    if (operaciones.isEmpty) {
      if (!await prefs.remove(_clave(uid))) throw StateError('No se pudo confirmar la cola');
      return;
    }
    if (!await prefs.setString(
      _clave(uid),
      jsonEncode(operaciones.map((o) => o.toJson()).toList()),
    )) throw StateError('No se pudo persistir la cola');
  }

  /// Confirmación y reescritura se persisten en una única versión de la cola.
  /// Si falla, sigue pendiente y se reintenta con el mismo id_local.
  static Future<void> confirmar(String uid, String id, Map<String, String> ids) =>
      _bloqueado(() async {
        final cola = await _cargar(uid);
        await _guardar(uid, cola.where((o) => o.id != id)
            .map((o) => o.reescribir(ids)).toList());
      });

  static Future<bool> encolar(OperacionPendiente operacion) {
    return _bloqueado(() async {
      final operaciones = await _cargar(operacion.uid);
      if (operaciones.any((o) => o.id == operacion.id ||
          (operacion.metodo == 'POST' && operacion.idLocal != null &&
           o.metodo == operacion.metodo && o.ruta == operacion.ruta && o.idLocal == operacion.idLocal))) return false;
      operaciones.add(operacion);
      await _guardar(operacion.uid, operaciones);
      return true;
    });
  }

  static Future<void> eliminar(String uid, String idOperacion) {
    return _bloqueado(() async {
      final operaciones = await _cargar(uid);
      operaciones.removeWhere((o) => o.id == idOperacion);
      await _guardar(uid, operaciones);
    });
  }

  /// Suma un intento a la operación indicada (reenvío fallido).
  static Future<void> incrementarIntentos(String uid, String idOperacion) {
    return _bloqueado(() async {
      final operaciones = await _cargar(uid);
      for (var i = 0; i < operaciones.length; i++) {
        if (operaciones[i].id == idOperacion) {
          operaciones[i] = operaciones[i].conIntento();
        }
      }
      await _guardar(uid, operaciones);
    });
  }

  /// Aplica la reescritura de ids temporales a toda la cola guardada.
  static Future<void> reescribirIds(String uid, Map<String, String> cambios) {
    if (cambios.isEmpty) return Future<void>.value();
    return _bloqueado(() async {
      final operaciones = await _cargar(uid);
      await _guardar(
          uid, operaciones.map((o) => o.reescribir(cambios)).toList());
    });
  }

  static Future<void> limpiar(String uid) {
    return _bloqueado(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_clave(uid));
    });
  }
}
