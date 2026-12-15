import 'package:byls_app/utils/dinero.dart';
import 'package:flutter/foundation.dart';

import 'package:byls_app/services/offline/almacen_local.dart';

/// Refleja al instante en la caché local las escrituras que quedaron en la
/// cola (RF-30), para que la UI no tenga que esperar a recuperar la red.
///
/// Nunca lanza: si la caché no tiene la forma esperada (o no existe todavía),
/// la cola sigue siendo la fuente de verdad y el refresco posterior a la
/// sincronización corrige los datos.
class ActualizacionOptimista {
  static Future<void> aplicar({
    required String metodo,
    required String ruta,
    Map<String, dynamic> cuerpo = const {},
    Map<String, dynamic> query = const {},
    String? idLocal,
  }) async {
    try {
      final segmentos = ruta.split('/').where((s) => s.isNotEmpty).toList();
      if (segmentos.isEmpty) return;
      final base = '/${segmentos.first}';
      final id = segmentos.length > 1 ? segmentos[1] : null;

      switch (base) {
        case '/transacciones':
          if (metodo == 'POST') {
            await _transaccionCreada(cuerpo, idLocal);
          } else if (metodo == 'PUT' && id != null) {
            await _transaccionActualizada(id, cuerpo);
          } else if (metodo == 'DELETE') {
            await _transaccionesEliminadas(id, query);
          }
        case '/cuentas':
          if (id == 'convertir-divisa') return; // nunca se encola
          if (metodo == 'POST') {
            await _cuentaCreada(cuerpo, idLocal);
          } else if (metodo == 'PUT' && id != null) {
            await _cuentaActualizada(id, cuerpo);
          } else if (metodo == 'DELETE' && id != null) {
            await _cuentaEliminada(id);
          }
        case '/transferencias':
          if (metodo == 'POST') {
            await _transferenciaCreada(cuerpo, idLocal);
          } else if (metodo == 'DELETE' && id != null) {
            await _transferenciaEliminada(id);
          }
        case '/categorias':
          if (metodo == 'POST') {
            await _categoriaCreada(cuerpo, idLocal);
          } else if (metodo == 'PUT' && id != null) {
            await _categoriaActualizada(id, cuerpo);
          } else if (metodo == 'DELETE' && id != null) {
            await _categoriaEliminada(id);
          }
      }
    } catch (e) {
      debugPrint('Actualización optimista pendiente de refrescar: ${e.runtimeType}');
    }
  }

  // ---------------------------------------------------------------------------
  // Transacciones
  // ---------------------------------------------------------------------------

  static Future<void> _transaccionCreada(
      Map<String, dynamic> cuerpo, String? idLocal) async {
    final entidad = _entidadTransaccion(cuerpo, idLocal);
    if (entidad == null) return;
    final cuentaId = _texto(entidad['cuenta_id']);
    final fecha = DateTime.tryParse(_texto(entidad['fecha']) ?? '')?.toLocal();

    await AlmacenLocal.mutar('/transacciones', (clave, datos) {
      if (datos is! List) return;
      if (!_aplicaQuery(clave, cuentaId: cuentaId, fecha: fecha)) return;
      datos.add(Map<String, dynamic>.from(entidad));
    });

    await _ajustarSaldo(cuentaId, _firma(entidad));
    await _invalidarReportes();
  }

  static Future<void> _transaccionActualizada(
      String id, Map<String, dynamic> cuerpo) async {
    final vieja = await _buscarTransaccion(id);

    await AlmacenLocal.mutar('/transacciones', (clave, datos) {
      if (datos is! List) return;
      for (var i = 0; i < datos.length; i++) {
        final actual = datos[i];
        if (actual is! Map || actual['_id'] != id) continue;
        final actualizada = Map<String, dynamic>.from(actual);
        if (cuerpo['monto'] != null) {
          actualizada['monto'] = _num(cuerpo['monto']);
        }
        if (cuerpo['tipo'] != null) {
          actualizada['tipo'] = _texto(cuerpo['tipo'])?.toLowerCase();
        }
        if (cuerpo['fecha'] != null) actualizada['fecha'] = cuerpo['fecha'];
        if (cuerpo.containsKey('descripcion')) {
          actualizada['descripcion'] = cuerpo['descripcion'];
        }
        if (cuerpo['cuenta_id'] != null) {
          actualizada['cuenta_id'] = cuerpo['cuenta_id'];
        }
        if (cuerpo['nombre_categoria'] != null) {
          actualizada['categoria'] = {
            'nombre_categoria': cuerpo['nombre_categoria']
          };
        }
        datos[i] = actualizada;
      }
    });

    if (vieja == null) {
      return; // sin datos previos no hay delta fiable que aplicar
    }
    await _ajustarSaldo(_texto(vieja['cuenta_id']), Dinero.negar(_firma(vieja)));
    final nueva = Map<String, dynamic>.from(vieja)
      ..addAll({
        if (cuerpo['monto'] != null) 'monto': _num(cuerpo['monto']),
        if (cuerpo['tipo'] != null)
          'tipo': _texto(cuerpo['tipo'])?.toLowerCase(),
        if (cuerpo['cuenta_id'] != null) 'cuenta_id': cuerpo['cuenta_id'],
      });
    await _ajustarSaldo(_texto(nueva['cuenta_id']), _firma(nueva));
    await _invalidarReportes();
  }

  static Future<void> _transaccionesEliminadas(
      String? id, Map<String, dynamic> query) async {
    final cuentaFiltro = id == null ? _texto(query['cuenta_id']) : null;
    if (id != null) {
      final vieja = await _buscarTransaccion(id);
      await AlmacenLocal.mutar('/transacciones', (clave, datos) {
        if (datos is! List) return;
        datos.removeWhere((t) => t is Map && t['_id'] == id);
      });
      if (vieja != null) {
        await _ajustarSaldo(_texto(vieja['cuenta_id']), Dinero.negar(_firma(vieja)));
        await _invalidarReportes();
      }
      return;
    }

    if (cuentaFiltro == null) return;
    var delta = '0';
    final vistos = <String>{};
    await AlmacenLocal.mutar('/transacciones', (clave, datos) {
      if (datos is! List) return;
      datos.removeWhere((t) {
        if (t is! Map || _texto(t['cuenta_id']) != cuentaFiltro || !['ingreso', 'gasto'].contains(_texto(t['tipo'])?.toLowerCase())) return false;
        if (vistos.add(t['_id'].toString())) delta = Dinero.sumar(delta, _firma(Map<String, dynamic>.from(t)));
        return true;
      });
    });
    await _ajustarSaldo(cuentaFiltro, Dinero.negar(delta));
    await _invalidarReportes();
  }

  static Map<String, dynamic>? _entidadTransaccion(
      Map<String, dynamic> cuerpo, String? idLocal) {
    final cuentaId = _texto(cuerpo['cuenta_id']);
    if (cuentaId == null) return null;
    final fecha = DateTime.tryParse(_texto(cuerpo['fecha']) ?? '')?.toUtc() ??
        DateTime.now().toUtc();
    return {
      '_id': idLocal,
      'cuenta_id': cuentaId,
      'monto': _num(cuerpo['monto']),
      'tipo': _texto(cuerpo['tipo'])?.toLowerCase() ?? 'gasto',
      'fecha': fecha.toIso8601String(),
      'descripcion': cuerpo['descripcion'],
      'categoria': {'nombre_categoria': cuerpo['nombre_categoria']},
      'id_local': idLocal,
      'pendiente': true,
    };
  }

  static Future<Map<String, dynamic>?> _buscarTransaccion(String id) async {
    for (final clave in await AlmacenLocal.claves()) {
      final ubicacion = AlmacenLocal.descomponer(clave);
      if (ubicacion.ruta != '/transacciones') continue;
      final datos =
          (await AlmacenLocal.leer(ubicacion.ruta, ubicacion.query))?.datos;
      if (datos is! List) continue;
      for (final t in datos) {
        if (t is Map && t['_id'] == id) return Map<String, dynamic>.from(t);
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Cuentas
  // ---------------------------------------------------------------------------

  static Future<void> _cuentaCreada(
      Map<String, dynamic> cuerpo, String? idLocal) async {
    final nombre = _texto(cuerpo['nombre_cuenta']);
    if (nombre == null) return;
    final entidad = {
      '_id': idLocal,
      'uid': '',
      'nombre_cuenta': nombre,
      'saldo': _num(cuerpo['saldo_inicial'] ?? cuerpo['saldo'] ?? '0'),
      'moneda': cuerpo['moneda'],
      'icono_cuenta': cuerpo['icono_cuenta'],
      'tipo_cuenta': cuerpo['tipo_cuenta'] ?? 'banco',
      'id_local': idLocal,
      'pendiente': true,
    };
    await AlmacenLocal.mutar('/cuentas', (clave, datos) {
      if (datos is List) datos.add(Map<String, dynamic>.from(entidad));
    });
  }

  static Future<void> _cuentaActualizada(
      String id, Map<String, dynamic> cuerpo) async {
    await AlmacenLocal.mutar('/cuentas', (clave, datos) {
      if (datos is List) {
        for (var i = 0; i < datos.length; i++) {
          final c = datos[i];
          if (c is! Map || c['_id'] != id) continue;
          final actualizada = Map<String, dynamic>.from(c);
          if (cuerpo['saldo'] != null) {
            actualizada['saldo'] = _num(cuerpo['saldo']);
          }
          if (cuerpo['nombre_cuenta'] != null) {
            actualizada['nombre_cuenta'] = cuerpo['nombre_cuenta'];
          }
          if (cuerpo['moneda'] != null) {
            actualizada['moneda'] = cuerpo['moneda'];
          }
          if (cuerpo['icono_cuenta'] != null) {
            actualizada['icono_cuenta'] = cuerpo['icono_cuenta'];
          }
          datos[i] = actualizada;
        }
      } else if (datos is Map && clave.contains('/cuentas/$id/saldo')) {
        if (cuerpo['saldo'] != null) {
          datos['saldo'] = _num(cuerpo['saldo']);
        }
      }
    });
  }

  static Future<void> _cuentaEliminada(String id) async {
    await AlmacenLocal.mutar('/cuentas', (clave, datos) {
      if (datos is List) datos.removeWhere((c) => c is Map && c['_id'] == id);
    });
    await AlmacenLocal.eliminar('/cuentas/$id/saldo');

    // El backend borra en cascada: se replica en la caché.
    await AlmacenLocal.mutar('/transacciones', (clave, datos) {
      if (datos is List) {
        datos.removeWhere((t) => t is Map && t['cuenta_id'] == id);
      }
    });
    await AlmacenLocal.mutar('/transferencias', (clave, datos) {
      if (datos is List) {
        datos.removeWhere((t) =>
            t is Map &&
            (t['cuenta_origen_id'] == id || t['cuenta_destino_id'] == id));
      }
    });
    await _invalidarReportes();
  }

  // ---------------------------------------------------------------------------
  // Transferencias
  // ---------------------------------------------------------------------------

  static Future<void> _transferenciaCreada(
      Map<String, dynamic> cuerpo, String? idLocal) async {
    final origen = _texto(cuerpo['cuenta_origen_id']);
    final destino = _texto(cuerpo['cuenta_destino_id']);
    final monto = _num(cuerpo['monto']);
    if (origen == null || destino == null) return;
    final fecha = DateTime.tryParse(_texto(cuerpo['fecha']) ?? '')?.toUtc() ??
        DateTime.now().toUtc();

    final entidad = {
      '_id': idLocal,
      'uid': '',
      'cuenta_origen_id': origen,
      'cuenta_destino_id': destino,
      'monto_origen': monto,
      'monto_destino': monto,
      'descripcion': cuerpo['descripcion'],
      'fecha': fecha.toIso8601String(),
      'id_local': idLocal,
      'pendiente': true,
    };

    await AlmacenLocal.mutar('/transferencias', (clave, datos) {
      if (datos is! List) return;
      final filtro =
          _texto(AlmacenLocal.descomponer(clave).query['cuenta_origen_id']);
      if (filtro != null && filtro != origen) return;
      datos.add(Map<String, dynamic>.from(entidad));
    });

    // Dos movimientos enlazados, igual que los crea el backend.
    final movimientos = [
      {
        '_id': '$idLocal-salida',
        'cuenta_id': origen,
        'monto': monto,
        'tipo': 'transferencia',
        'fecha': fecha.toIso8601String(),
        'descripcion': cuerpo['descripcion'] ?? 'Transferencia',
        'transferencia_id': idLocal,
        'pendiente': true,
      },
      {
        '_id': '$idLocal-entrada',
        'cuenta_id': destino,
        'monto': monto,
        'tipo': 'transferencia',
        'fecha': fecha.toIso8601String(),
        'descripcion': cuerpo['descripcion'] ?? 'Transferencia',
        'transferencia_id': idLocal,
        'pendiente': true,
      },
    ];
    await AlmacenLocal.mutar('/transacciones', (clave, datos) {
      if (datos is! List) return;
      for (final movimiento in movimientos) {
        final cuentaId = _texto(movimiento['cuenta_id']);
        if (!_aplicaQuery(clave, cuentaId: cuentaId, fecha: fecha.toLocal())) {
          continue;
        }
        datos.add(Map<String, dynamic>.from(movimiento));
      }
    });

    await _ajustarSaldo(origen, Dinero.negar(monto));
    await _ajustarSaldo(destino, monto);
    await _invalidarReportes();
  }

  static Future<void> _transferenciaEliminada(String id) async {
    Map<String, dynamic>? vieja;
    await AlmacenLocal.mutar('/transferencias', (clave, datos) {
      if (datos is! List) return;
      for (final t in datos) {
        if (t is Map && t['_id'] == id) {
          vieja ??= Map<String, dynamic>.from(t);
        }
      }
      datos.removeWhere((t) => t is Map && t['_id'] == id);
    });

    await AlmacenLocal.mutar('/transacciones', (clave, datos) {
      if (datos is! List) return;
      datos.removeWhere((t) => t is Map && t['transferencia_id'] == id);
    });

    if (vieja == null) return;
    final monto = _num(vieja!['monto_origen']);
    await _ajustarSaldo(_texto(vieja!['cuenta_origen_id']), monto);
    await _ajustarSaldo(_texto(vieja!['cuenta_destino_id']), Dinero.negar(_num(vieja!['monto_destino'])));
    await _invalidarReportes();
  }

  // ---------------------------------------------------------------------------
  // Categorías
  // ---------------------------------------------------------------------------

  static Future<void> _categoriaCreada(
      Map<String, dynamic> cuerpo, String? idLocal) async {
    final nombre = _texto(cuerpo['nombre_categoria']);
    if (nombre == null) return;
    final entidad = {
      '_id': idLocal,
      'uid': '',
      'nombre_categoria': nombre,
      'color_categoria': cuerpo['color_categoria'] ?? '0xFF9E9E9E',
      'tipo_categoria':
          _texto(cuerpo['tipo_categoria'])?.toLowerCase() ?? 'gasto',
      'icono_categoria': cuerpo['icono_categoria'] ?? '',
      'es_sistema': false,
      'id_local': idLocal,
      'pendiente': true,
    };
    await AlmacenLocal.mutar('/categorias', (clave, datos) {
      if (datos is List) datos.add(Map<String, dynamic>.from(entidad));
    });
  }

  static Future<void> _categoriaActualizada(
      String id, Map<String, dynamic> cuerpo) async {
    await AlmacenLocal.mutar('/categorias', (clave, datos) {
      if (datos is! List) return;
      for (var i = 0; i < datos.length; i++) {
        final c = datos[i];
        if (c is! Map || c['_id'] != id) continue;
        final actualizada = Map<String, dynamic>.from(c);
        if (cuerpo['nombre_categoria'] != null) {
          actualizada['nombre_categoria'] = cuerpo['nombre_categoria'];
        }
        if (cuerpo['color_categoria'] != null) {
          actualizada['color_categoria'] = cuerpo['color_categoria'];
        }
        if (cuerpo['tipo_categoria'] != null) {
          actualizada['tipo_categoria'] =
              _texto(cuerpo['tipo_categoria'])?.toLowerCase();
        }
        if (cuerpo['icono_categoria'] != null) {
          actualizada['icono_categoria'] = cuerpo['icono_categoria'];
        }
        datos[i] = actualizada;
      }
    });
  }

  static Future<void> _categoriaEliminada(String id) async {
    await AlmacenLocal.mutar('/categorias', (clave, datos) {
      if (datos is List) datos.removeWhere((c) => c is Map && c['_id'] == id);
    });
  }

  // ---------------------------------------------------------------------------
  // Utilidades
  // ---------------------------------------------------------------------------

  /// Cuánto suma la transacción al saldo de su cuenta (un gasto resta).
  static String _firma(Map<String, dynamic> transaccion) {
    final monto = _num(transaccion['monto']);
    final tipo = (_texto(transaccion['tipo']) ?? '').toLowerCase();
    return tipo == 'ingreso' ? monto : Dinero.negar(monto);
  }

  static Future<void> _ajustarSaldo(String? cuentaId, String delta) async {
    if (cuentaId == null || delta == '0') return;
    final rutaSaldo = '/cuentas/$cuentaId/saldo';
    await AlmacenLocal.mutar('/cuentas', (clave, datos) {
      if (datos is List) {
        for (final c in datos) {
          if (c is Map && c['_id'] == cuentaId) {
            c['saldo'] = Dinero.sumar(_num(c['saldo']), delta);
          }
        }
      } else if (datos is Map &&
          AlmacenLocal.descomponer(clave).ruta == rutaSaldo) {
        datos['saldo'] = Dinero.sumar(_num(datos['saldo']), delta);
      }
    });
  }

  /// Los reportes no se pueden recalcular en el teléfono: se descartan para no
  /// mostrar cifras viejas; si hay red se vuelven a pedir al sincronizar.
  static Future<void> _invalidarReportes() =>
      AlmacenLocal.invalidarPorPrefijo('/reportes');

  /// ¿La lista cacheada en [clave] incluiría una transacción de esa cuenta y fecha?
  static bool _aplicaQuery(String clave, {String? cuentaId, DateTime? fecha}) {
    final query = AlmacenLocal.descomponer(clave).query;
    final desde = DateTime.tryParse(_texto(query['desde']) ?? '');
    final hasta = DateTime.tryParse(_texto(query['hasta']) ?? '');
    if (fecha != null && ((desde != null && fecha.isBefore(desde)) || (hasta != null && fecha.isAfter(hasta)))) return false;
    final filtroCuenta = _texto(query['cuenta_id']);
    if (filtroCuenta != null && filtroCuenta != cuentaId) return false;

    final periodo = _texto(query['periodo']);
    if (fecha == null || periodo == null || periodo == 'Todos') return true;

    final ahora = DateTime.now();
    final hoy = DateTime(ahora.year, ahora.month, ahora.day);
    final dia = DateTime(fecha.year, fecha.month, fecha.day);

    switch (periodo) {
      case 'Día':
        return dia == hoy;
      case 'Semana':
        final lunes = hoy.subtract(Duration(days: hoy.weekday - 1));
        return !dia.isBefore(lunes) && dia.isBefore(lunes.add(const Duration(days: 7)));
      case 'Mes':
        final mes = int.tryParse(_texto(query['mes']) ?? '') ?? ahora.month;
        final anio = int.tryParse(_texto(query['anio']) ?? '') ?? ahora.year;
        return fecha.month == mes && fecha.year == anio;
      case 'Año':
        final anio = int.tryParse(_texto(query['anio']) ?? '') ?? ahora.year;
        return fecha.year == anio;
      default:
        return true;
    }
  }

  static String _num(dynamic valor) => Dinero.texto(valor);

  static String? _texto(dynamic valor) {
    if (valor == null) return null;
    final texto = valor.toString();
    return texto.isEmpty ? null : texto;
  }
}
