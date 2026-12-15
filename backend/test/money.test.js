// Sin DB, .env, red ni servicios. mongodb solo proporciona el tipo BSON.
const test = require('node:test');
const assert = require('node:assert/strict');
const { Decimal128 } = require('mongodb');
const BigNumber = require('bignumber.js');
const m = require('../src/money');

const texto = m.serializar;
const error = (fn, codigo) => assert.throws(fn, e => e instanceof m.ErrorMonetario && e.codigo === codigo);
const maximo = '999999999999999999.999999';

test('suma y resta exactas; no alteran sus operandos', () => {
  const a = m.parsearImporte('0.1');
  assert.equal(texto(m.sumar(a, '0.2')), '0.3');
  assert.equal(texto(m.restar('1.00', '0.90')), '0.1');
  assert.equal(texto(a), '0.1');
  let acumulado = m.parsearImporte('0');
  for (let i = 0; i < 10; i++) acumulado = m.sumar(acumulado, a);
  assert.equal(texto(acumulado), '1');
});

test('entero superior a MAX_SAFE_INTEGER y reversión exacta', () => {
  const inicial = m.parsearImporte('9007199254740993');
  assert.equal(texto(inicial), '9007199254740993');
  const final = m.restar(m.sumar(inicial, '123.456789'), '123.456789');
  assert.equal(m.comparar(inicial, final), 0);
});

for (const [entrada, esperado] of [
  [maximo, maximo], [`-${maximo}`, `-${maximo}`], ['0.000001', '0.000001'],
  ['1000.0', '1000'], ['0001.23000000', '1.23'], ['-0.0000000000', '0'],
]) {
  test(`importe válido: ${entrada}`, () => assert.equal(texto(m.parsearImporte(entrada)), esperado));
}

for (const entrada of ['1000000000000000000', '-1000000000000000000']) {
  test(`rechaza magnitud: ${entrada}`, () => error(() => m.parsearImporte(entrada), 'MAGNITUD'));
}
test('no redondea entradas con exceso de escala', () => {
  for (const entrada of ['0.0000001', '-0.0000001', '1.2345678']) {
    error(() => m.parsearImporte(entrada), 'ESCALA');
  }
});

for (const entrada of [null, undefined, true, false, {}, [], 1, 0.1, NaN, Infinity, 1n]) {
  test(`rechaza tipo público ${typeof entrada}: ${String(entrada)}`, () => error(() => m.parsearImporte(entrada), 'TIPO'));
}
for (const entrada of ['', 'NaN', 'Infinity', '-Infinity', '1e30', '1E-7', '1,000', '1 000', ' 1', '1 ', '1\n', '1\r', '1\u2028', '+1', '.5', '1.', '0x10']) {
  test(`rechaza formato público: ${entrada}`, () => error(() => m.parsearImporte(entrada), 'FORMATO'));
}
test('acota entradas antes de interpretarlas', () => {
  error(() => m.decimal('0'.repeat(m.MAX_ENTRADA + 1)), 'LONGITUD');
  error(() => m.parsearTasa('0'.repeat(m.MAX_ENTRADA + 1)), 'LONGITUD');
});

test('tasas con escala y magnitud independientes del dinero', () => {
  assert.equal(texto(m.parsearTasa('0.0000001')), '0.0000001');
  assert.equal(texto(m.parsearTasa('0.000000000000000001')), '0.000000000000000001');
  const limite = '9999999999999999.999999999999999999';
  assert.equal(texto(m.parsearTasa(limite)), limite);
  assert.equal(m.aDecimal128Tasa(limite).toString(), limite);
  error(() => m.parsearTasa('10000000000000000'), 'MAGNITUD');
  error(() => m.parsearTasa('0.0000000000000000001'), 'ESCALA');
  for (const entrada of ['0', '-0', '-0.1']) error(() => m.parsearTasa(entrada), 'SIGNO');
});

test('validaciones de signo, magnitud y escala explícitas', () => {
  assert.equal(texto(m.parsearImporte('-12.25')), '-12.25');
  error(() => m.parsearImporte('-12.25', { signo: 'noNegativo' }), 'SIGNO');
  error(() => m.parsearImporte('0', { signo: 'positivo' }), 'SIGNO');
  assert.equal(texto(m.parsearImporte('1', { signo: 'positivo' })), '1');
  error(() => m.validarSigno('1', 'desconocido'), 'SIGNO');
  error(() => m.validarMagnitud('10', '10'), 'MAGNITUD');
  error(() => m.validarMagnitud('1', '0'), 'MAGNITUD');
  assert.equal(texto(m.validarEscala('1.20000', 1)), '1.2');
});

test('sumas y restas contables rechazan resultados fuera del contrato', () => {
  error(() => m.sumar(maximo, '0.000001'), 'MAGNITUD');
  error(() => m.restar(`-${maximo}`, '0.000001'), 'MAGNITUD');
  error(() => m.sumar('0.0000001', '0'), 'ESCALA');
});

test('producto intermedio exacto, comparación, negación y absoluto', () => {
  assert.equal(texto(m.multiplicar('0.1', '3')), '0.3');
  assert.equal(texto(m.multiplicar('1.000001', '1.000001')), '1.000002000001');
  assert.equal(m.comparar('1.0', '1'), 0);
  assert.equal(m.comparar('-1', '1'), -1);
  assert.equal(m.comparar('2', '1'), 1);
  assert.equal(texto(m.negar('12.25')), '-12.25');
  assert.equal(texto(m.absoluto('-12.25')), '12.25');
});

for (const [entrada, esperado] of [
  ['1.2345665', '1.234566'], ['1.2345675', '1.234568'],
  ['-1.2345665', '-1.234566'], ['-1.2345675', '-1.234568'],
  ['1.234566499999999999', '1.234566'], ['1.234566500000000001', '1.234567'],
  ['1.234567499999999999', '1.234567'], ['1.234567500000000001', '1.234568'],
]) {
  test(`HALF_EVEN ${entrada}`, () => assert.equal(texto(m.cuantizar(entrada, 6)), esperado));
}

test('división directa a escala explícita, con signos y cero normalizado', () => {
  assert.equal(texto(m.dividir('1', '3', 6)), '0.333333');
  assert.equal(texto(m.dividir('1', '-3', 6)), '-0.333333');
  assert.equal(texto(m.dividir('-1', '-3', 6)), '0.333333');
  assert.equal(texto(m.dividir('-0.0000001', '3', 6)), '0');
  assert.equal(texto(m.dividir('5', '2', 0)), '2');
  assert.equal(texto(m.dividir('7', '2', 0)), '4');
  error(() => m.dividir('1', '0', 6), 'DIVISION_CERO');
});

test('escala obligatoria y acotada para división y cuantización', () => {
  for (const escala of [undefined, null, -1, 19, 1.5, '6', Infinity]) {
    error(() => m.dividir('1', '3', escala), 'ESCALA');
    error(() => m.cuantizar('1', escala), 'ESCALA');
  }
});

test('conversiones directas e inversas exactas', () => {
  assert.equal(texto(m.convertirDirecta('0.1', '3')), '0.3');
  assert.equal(texto(m.convertirDirecta('10', '4000.123456')), '40001.23456');
  assert.equal(texto(m.convertirInversa('1', '3')), '0.333333');
  assert.equal(texto(m.convertirDirecta('-12.25', '2')), '-24.5');
  assert.equal(texto(m.convertirInversa('-12.25', '2')), '-6.125');
  assert.equal(texto(m.convertirDirecta('0', '2')), '0');
});

test('inversas próximas a empate: no se redondea primero el cociente', () => {
  // 1/1.999994000017999947 está justo por debajo de 0.5000015.
  // A 18 decimales parecería un empate; redondear después a 6 sería incorrecto.
  assert.equal(texto(m.convertirInversa('1', '1.999994000017999947')), '0.500001');
  assert.equal(texto(m.convertirInversa('1', '1.999994000017999946')), '0.500002');
});

test('conversión positiva a cero, signo y límites rechazados', () => {
  error(() => m.convertirDirecta('0.000001', '0.1'), 'CONVERSION_CERO');
  error(() => m.convertirInversa('0.000001', '10'), 'CONVERSION_CERO');
  error(() => m.convertirDirecta(maximo, '2'), 'MAGNITUD');
  error(() => m.convertirInversa(maximo, '0.5'), 'MAGNITUD');
  error(() => m.convertirDirecta('-1', '1', { signo: 'positivo' }), 'SIGNO');
  error(() => m.convertirDirecta('0', '1', { signo: 'positivo' }), 'SIGNO');
  error(() => m.convertirDirecta('-0.000001', '0.1'), 'CONVERSION_CERO');
  error(() => m.convertirDirecta('1', '0'), 'SIGNO');
});

for (const entrada of ['9007199254740993', '0.000001', maximo]) {
  test(`Decimal128 ida y vuelta exacta: ${entrada}`, () => {
    const bson = m.aDecimal128Importe(entrada);
    assert.ok(bson instanceof Decimal128);
    assert.equal(texto(m.desdeDecimal128(bson)), entrada);
  });
}

test('exponentes históricos y valores fuera del contrato de nuevas escrituras', () => {
  for (const [entrada, esperado] of [
    ['1E+30', '1000000000000000000000000000000'], ['1E-7', '0.0000001'], ['-0E+3', '0'],
  ]) {
    const historico = m.desdeDecimal128(Decimal128.fromString(entrada));
    assert.equal(texto(historico), esperado);
    // Se conserva el valor; cero negativo y exponente no son identidad textual.
    assert.equal(texto(m.desdeDecimal128(m.aDecimal128Exacto(historico))), esperado);
  }
  error(() => m.aDecimal128Importe(m.desdeDecimal128(Decimal128.fromString('1E+30'))), 'MAGNITUD');
  error(() => m.aDecimal128Importe(m.desdeDecimal128(Decimal128.fromString('1E-7'))), 'ESCALA');
});

test('extremos finitos Decimal128, incluidos subnormales, se leen sin pérdida', () => {
  for (const entrada of ['1E-6176', '9.999999999999999999999999999999999E+6144']) {
    const original = Decimal128.fromString(entrada);
    const historico = m.desdeDecimal128(original);
    assert.equal(m.comparar(m.desdeDecimal128(m.aDecimal128Exacto(historico)), historico), 0);
    assert.ok(!texto(historico).includes('e') && !texto(historico).includes('E'));
  }
});

test('no persiste valores que exijan redondeo Decimal128', () => {
  error(() => m.aDecimal128Exacto('12345678901234567890123456789012345'), 'DECIMAL128');
  const diminuto = m.multiplicar(m.desdeDecimal128(Decimal128.fromString('1E-6176')), '0.1');
  error(() => m.aDecimal128Exacto(diminuto), 'DECIMAL128');
  const enorme = m.multiplicar(m.desdeDecimal128(Decimal128.fromString('1E+6144')), '10');
  error(() => m.aDecimal128Exacto(enorme), 'DECIMAL128');
});

test('rechaza Decimal128 no finitos y tipos BSON incorrectos', () => {
  for (const entrada of ['NaN', 'Infinity', '-Infinity']) {
    error(() => m.desdeDecimal128(Decimal128.fromString(entrada)), 'NO_FINITO');
  }
  error(() => m.desdeDecimal128('1'), 'TIPO');
  error(() => m.aDecimal128Importe(null), 'TIPO');
});

test('serialización canónica textual, sin coerción numérica ni constructor expuesto', () => {
  const n = m.parsearImporte('9007199254740993.100000');
  assert.equal(JSON.stringify({ monto: n }), '{"monto":"9007199254740993.1"}');
  assert.equal(n.toString(), '9007199254740993.1');
  assert.ok(Object.isFrozen(n));
  error(() => n + 1, 'COERCION');
  error(() => new n.constructor('1'), 'TIPO');
});

test('configuración BigNumber externa no afecta al constructor privado', () => {
  const anterior = BigNumber.config();
  try {
    BigNumber.config({ RANGE: [-2, 2], DECIMAL_PLACES: 0, ROUNDING_MODE: BigNumber.ROUND_UP });
    assert.equal(texto(m.parsearImporte('9007199254740993')), '9007199254740993');
    assert.equal(texto(m.dividir('1', '3', 6)), '0.333333');
  } finally { BigNumber.config(anterior); }
});

test('operaciones intermedias también tienen un límite de recursos', () => {
  let n = m.desdeDecimal128(Decimal128.fromString('1E+6144'));
  n = m.multiplicar(n, n);
  error(() => m.multiplicar(n, n), 'RECURSOS');
});
