import 'package:uuid/uuid.dart';

/// Una intención por formulario: bloquear doble pulsación y conservar id al reintentar.
class EnvioFormulario {
  final String id = const Uuid().v4();
  bool _enCurso = false;
  Future<bool> guardar(Future<void> Function() accion) async {
    if (_enCurso) return false;
    _enCurso = true;
    try { await accion(); return true; }
    finally { _enCurso = false; }
  }
}
