/// Contrato contable compartido: texto canónico y coeficientes BigInt.
/// Nunca usar [visual] como fuente para guardar, comparar saldos o sincronizar.
class Dinero {
  static String texto(Object? valor, {bool tasa = false, bool historico = false}) {
    if (valor is int && valor.abs() <= 9007199254740991) valor = valor.toString();
    if (valor is double && valor.isFinite && valor.abs() <= 9007199254740991 && valor == valor.truncateToDouble()) {
      valor = valor.toInt().toString(); // Compatibilidad: solo enteros exactos.
    }
    if (valor is! String || valor.length > (historico ? 13000 : 256) || valor.trim() != valor ||
        !RegExp(r'^-?[0-9]+(?:\.[0-9]+)?$').hasMatch(valor)) {
      throw const FormatException('Se requiere una cadena decimal exacta');
    }
    final negativo = valor.startsWith('-');
    final partes = (negativo ? valor.substring(1) : valor).split('.');
    final entero = partes[0].replaceFirst(RegExp(r'^0+'), '');
    final fraccion = partes.length > 1 ? partes[1].replaceFirst(RegExp(r'0+$'), '') : '';
    if (!historico && (entero.length > (tasa ? 16 : 18) || fraccion.length > (tasa ? 18 : 6))) {
      throw const FormatException('Importe fuera de escala o magnitud');
    }
    final cero = entero.isEmpty && fraccion.isEmpty;
    if (tasa && (negativo || cero)) throw const FormatException('La tasa debe ser positiva');
    return '${negativo && !cero ? '-' : ''}${entero.isEmpty ? '0' : entero}${fraccion.isEmpty ? '' : '.$fraccion'}';
  }

  static String lectura(Object? valor) => texto(valor, historico: true);

  static BigInt _unidades(Object valor) {
    final t = texto(valor);
    final partes = t.split('.');
    final coeficiente = '${partes[0]}${(partes.length > 1 ? partes[1] : '').padRight(6, '0')}';
    return BigInt.parse(coeficiente);
  }

  static String _desdeUnidades(BigInt u) {
    final t = u.abs().toString().padLeft(7, '0');
    return texto('${u.isNegative ? '-' : ''}${t.substring(0, t.length - 6)}.${t.substring(t.length - 6)}');
  }
  static String sumar(Object a, Object b) => _desdeUnidades(_unidades(a) + _unidades(b));
  static String restar(Object a, Object b) => _desdeUnidades(_unidades(a) - _unidades(b));
  static int comparar(Object a, Object b) => _unidades(a).compareTo(_unidades(b));
  static String negar(Object a) => _desdeUnidades(-_unidades(a));
  static double visual(Object? a) => double.tryParse(a?.toString() ?? '') ?? 0;
}
