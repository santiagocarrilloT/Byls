import 'package:byls_app/utils/importe_formulario.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('1000.0 conserva su valor, nunca se interpreta como 10000', () {
    expect(ImporteFormulario.interpretar('1000.0'), 1000.0);
    expect(ImporteFormulario.interpretar('1000'), 1000.0);
    expect(ImporteFormulario.interpretar(' 001000.00 '), 1000.0);
  });

  test('el punto siempre es decimal; no se infieren separadores de miles', () {
    expect(ImporteFormulario.interpretar('1000.50'), 1000.5);
    expect(ImporteFormulario.interpretar('1.000'), 1.0);
    expect(ImporteFormulario.interpretar('0.001'), 0.001);
    expect(ImporteFormulario.interpretar('1000.123456'), 1000.123456);
  });

  test('los negativos se aceptan solo cuando lo permite el dominio', () {
    expect(ImporteFormulario.interpretar('-1000.25'), isNull);
    expect(ImporteFormulario.interpretar('-1000.25', permiteNegativos: true),
        -1000.25);
    expect(ImporteFormulario.interpretar('0'), 0.0);
  });

  test('rechaza formatos regionales, mixtos, vacíos y caracteres inválidos', () {
    for (final texto in [
      '', ' ', '1,000', '12,50', '1.000,50', '1,000.50', '1 000',
      '1.234.567', '1..0', '--1', 'NaN', 'Infinity', '1e3', '12abc',
      'COP 1000', '.50', '1.', '+10',
    ]) {
      expect(ImporteFormulario.interpretar(texto), isNull, reason: texto);
    }
  });

  test('la precarga conserva el double completo sin redondear a dos decimales', () {
    for (final original in [
      1000.0, 1000.123456, 0.005, -123.456789, 0.1 + 0.2,
      1e-7, 1e21, 1.7976931348623157e308,
    ]) {
      final texto = ImporteFormulario.paraEditar(original);
      expect(texto.contains('e'), isFalse);
      expect(ImporteFormulario.interpretar(texto, permiteNegativos: true),
          original, reason: texto);
    }
  });

  test('rechaza pérdida visible de precisión, infinito y subdesbordamiento', () {
    expect(ImporteFormulario.interpretar('9007199254740993'), isNull);
    expect(ImporteFormulario.interpretar('0.10000000000000001'), isNull);
    expect(ImporteFormulario.interpretar('1${List.filled(400, '0').join()}'),
        isNull);
    expect(ImporteFormulario.interpretar('0.${List.filled(400, '0').join()}1'),
        isNull);
    expect(() => ImporteFormulario.paraEditar(double.infinity),
        throwsArgumentError);
  });
}
