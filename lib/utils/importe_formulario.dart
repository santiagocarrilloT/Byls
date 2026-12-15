/// Formato de edición explícito: punto decimal y ningún separador de miles.
/// No redondea la precarga ni intenta adivinar la configuración regional.
class ImporteFormulario {
  static const ayuda =
      'Usa punto decimal, sin separadores de miles (ej. 1000.50).';

  static final _formato = RegExp(r'^-?[0-9]+(?:\.[0-9]+)?$');

  static double? interpretar(String texto, {bool permiteNegativos = false}) {
    final limpio = texto.trim();
    if (!_formato.hasMatch(limpio)) return null;
    final valor = double.tryParse(limpio);
    if (valor == null || !valor.isFinite) return null;
    if (!permiteNegativos && valor < 0) return null;
    // Rechaza entradas que double no puede conservar ni siquiera en su
    // representación decimal de ida y vuelta (incluido el subdesbordamiento).
    if (_normalizar(limpio) != _normalizar(paraEditar(valor))) return null;
    return valor;
  }

  static String paraEditar(double valor) {
    if (!valor.isFinite) throw ArgumentError('El importe debe ser finito');
    final texto = valor.toString();
    if (!texto.contains('e')) return texto;
    // Expande la notación científica sin redondear ni hacer aritmética monetaria.
    final partes = texto.split('e');
    final negativo = partes[0].startsWith('-');
    final mantisa = negativo ? partes[0].substring(1) : partes[0];
    final punto = mantisa.indexOf('.');
    final digitos = mantisa.replaceAll('.', '');
    final posicion = (punto < 0 ? mantisa.length : punto) + int.parse(partes[1]);
    final String expandido;
    if (posicion <= 0) {
      expandido = '0.${List.filled(-posicion, '0').join()}$digitos';
    } else if (posicion >= digitos.length) {
      expandido = '$digitos${List.filled(posicion - digitos.length, '0').join()}';
    } else {
      expandido = '${digitos.substring(0, posicion)}.${digitos.substring(posicion)}';
    }
    return '${negativo ? '-' : ''}$expandido';
  }

  static String _normalizar(String texto) {
    final negativo = texto.startsWith('-');
    final partes = (negativo ? texto.substring(1) : texto).split('.');
    final sinCeros = partes[0].replaceFirst(RegExp(r'^0+'), '');
    final entero = sinCeros.isEmpty ? '0' : sinCeros;
    final fraccion = partes.length > 1
        ? partes[1].replaceFirst(RegExp(r'0+$'), '')
        : '';
    final signo = negativo && (entero != '0' || fraccion.isNotEmpty) ? '-' : '';
    return '$signo$entero${fraccion.isEmpty ? '' : '.$fraccion'}';
  }
}
