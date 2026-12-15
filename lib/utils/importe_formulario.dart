import 'dinero.dart';

class ImporteFormulario {
  static const ayuda = 'Usa punto decimal, sin separadores de miles (ej. 1000.50).';
  static String? interpretar(String texto, {bool permiteNegativos = false}) =>
      interpretarExacto(texto, permiteNegativos: permiteNegativos);
  static String? interpretarExacto(String texto, {bool permiteNegativos = false}) {
    try {
      final v = Dinero.texto(texto.trim());
      return !permiteNegativos && Dinero.comparar(v, '0') < 0 ? null : v;
    } on FormatException { return null; }
  }
  static String paraEditar(Object valor) => Dinero.lectura(valor);
}
