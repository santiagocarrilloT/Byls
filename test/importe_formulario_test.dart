import 'package:byls_app/utils/importe_formulario.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('1000.0 conserva su valor, nunca se interpreta como 10000', () {
    for (final texto in ['1000.0', '1000', ' 001000.00 ']) {
      expect(ImporteFormulario.interpretar(texto), '1000');
    }
  });
  test('el punto es decimal y no se infieren separadores de miles', () {
    expect(ImporteFormulario.interpretar('1000.50'), '1000.5');
    expect(ImporteFormulario.interpretar('1.000'), '1');
    expect(ImporteFormulario.interpretar('0.001'), '0.001');
    expect(ImporteFormulario.interpretar('1000.123456'), '1000.123456');
  });
  test('los negativos dependen del dominio y el cero es canónico', () {
    expect(ImporteFormulario.interpretar('-1000.25'), isNull);
    expect(ImporteFormulario.interpretar('-1000.25', permiteNegativos: true), '-1000.25');
    expect(ImporteFormulario.interpretar('-0.00'), '0');
  });
  test('rechaza formatos regionales, mixtos, vacíos y caracteres inválidos', () {
    for (final t in ['', ' ', '1,000', '12,50', '1.000,50', '1,000.50', '1 000',
      '1.234.567', '1..0', '--1', 'NaN', 'Infinity', '1e3', '12abc', 'COP 1000', '.50', '1.', '+10']) {
      expect(ImporteFormulario.interpretar(t), isNull, reason: t);
    }
  });
  test('la precarga textual conserva los dígitos sin conversión double', () {
    for (final t in ['1000', '1000.123456', '0.005', '-123.456789', '9007199254740993']) {
      expect(ImporteFormulario.paraEditar(t), t);
      expect(ImporteFormulario.interpretar(t, permiteNegativos: true), t);
    }
    expect(ImporteFormulario.paraEditar('1000000000000000000000000000000'), '1000000000000000000000000000000');
  });
  test('rechaza escala, magnitud y binarios inseguros sin perder importes grandes', () {
    expect(ImporteFormulario.interpretar('9007199254740993'), '9007199254740993');
    for (final t in ['0.10000000000000001', '0.0000001', '1000000000000000000', '1${List.filled(400, '0').join()}']) {
      expect(ImporteFormulario.interpretar(t), isNull);
    }
    expect(() => ImporteFormulario.paraEditar(double.infinity), throwsFormatException);
    expect(() => ImporteFormulario.paraEditar(0.1 + 0.2), throwsFormatException);
  });
}
