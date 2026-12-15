// Núcleo optativo: las rutas existentes siguen utilizando utils.js.
const BigNumber = require('bignumber.js');
const { Decimal128 } = require('mongodb');

// Constructor privado: ninguna configuración global ni aritmética binaria.
// El rango amplio evita underflow de la biblioteca antes de nuestros límites.
const Decimal = BigNumber.clone({ RANGE: [-1000000, 1000000] });
const MAX_ENTRADA = 256;
const MAX_REPRESENTACION = 13000;
const ESCALA_IMPORTE = 6;
const ESCALA_TASA = 18;
const LIMITE_IMPORTE = new Decimal('1000000000000000000');
const LIMITE_TASA = new Decimal('10000000000000000');
const valores = new WeakMap();
const claveInterna = Symbol('decimal');

class ErrorMonetario extends Error {
  constructor(codigo, mensaje) {
    super(mensaje);
    this.name = 'ErrorMonetario';
    this.codigo = codigo;
  }
}

function fallo(codigo, mensaje) {
  throw new ErrorMonetario(codigo, mensaje);
}

// Los objetos no exponen el BigNumber mutable ni su constructor privado.
class DecimalExacto {
  constructor(clave, valor) {
    if (clave !== claveInterna) fallo('TIPO', 'Utiliza los constructores públicos del núcleo');
    valores.set(this, valor);
    Object.freeze(this);
  }

  toString() { return serializar(this); }
  toJSON() { return serializar(this); }
  valueOf() { return fallo('COERCION', 'Utiliza las operaciones decimales explícitas'); }
}

function envolver(valor) {
  if (!valor.isFinite()) fallo('NO_FINITO', 'El decimal debe ser finito');
  // Acota tanto la magnitud como la expansión de valores históricos muy pequeños.
  // Decimal128 (incluidos sus subnormales) cabe dentro de este límite.
  const longitud = Math.max(1, valor.e + 1) + valor.decimalPlaces() + 2;
  if (longitud > MAX_REPRESENTACION) fallo('RECURSOS', 'Resultado decimal demasiado extenso');
  return new DecimalExacto(claveInterna, valor.isZero() ? new Decimal('0') : valor);
}

/** Decimal público/intermedio sin política contable; no acepta números JSON. */
function decimal(texto) {
  if (typeof texto !== 'string') fallo('TIPO', 'El decimal debe ser una cadena');
  if (texto.length > MAX_ENTRADA) fallo('LONGITUD', 'Entrada decimal demasiado extensa');
  // En JavaScript `$` también coincide antes de un salto final de línea.
  if (texto.trim() !== texto || !/^-?[0-9]+(?:\.[0-9]+)?$/.test(texto)) {
    fallo('FORMATO', 'Usa punto decimal, sin espacios, agrupación ni exponentes');
  }
  return envolver(new Decimal(texto));
}

function valor(entrada) {
  if (typeof entrada === 'string') return valores.get(decimal(entrada));
  if (entrada !== null && typeof entrada === 'object' && valores.has(entrada)) return valores.get(entrada);
  return fallo('TIPO', 'Se requiere una cadena o un decimal del núcleo');
}

function escalaValida(escala) {
  if (!Number.isInteger(escala) || escala < 0 || escala > ESCALA_TASA) {
    fallo('ESCALA', 'La escala técnica debe ser un entero entre 0 y 18');
  }
}

function validarEscala(entrada, escala) {
  escalaValida(escala);
  const n = valor(entrada);
  if (n.decimalPlaces() > escala) fallo('ESCALA', 'El decimal excede la escala permitida');
  return envolver(n);
}

function validarMagnitud(entrada, limiteExclusivo = '1000000000000000000') {
  const n = valor(entrada);
  const limite = valor(limiteExclusivo);
  if (!limite.isPositive() || limite.isZero()) fallo('MAGNITUD', 'Límite inválido');
  if (n.abs().gte(limite)) fallo('MAGNITUD', 'El decimal excede la magnitud permitida');
  return envolver(n);
}

function validarSigno(entrada, signo = 'cualquiera') {
  const n = valor(entrada);
  if (!['cualquiera', 'noNegativo', 'positivo'].includes(signo)) fallo('SIGNO', 'Política de signo inválida');
  if ((signo === 'noNegativo' && n.lt('0')) || (signo === 'positivo' && n.lte('0'))) {
    fallo('SIGNO', 'El decimal no cumple la política de signo');
  }
  return envolver(n);
}

function validarImporte(entrada, { signo = 'cualquiera' } = {}) {
  const n = valor(entrada);
  if (n.abs().gte(LIMITE_IMPORTE)) fallo('MAGNITUD', 'Importe fuera de rango');
  return validarSigno(validarEscala(envolver(n), ESCALA_IMPORTE), signo);
}

function validarTasa(entrada) {
  const n = valor(entrada);
  if (n.gte(LIMITE_TASA)) fallo('MAGNITUD', 'Tasa fuera de rango');
  return validarSigno(validarEscala(envolver(n), ESCALA_TASA), 'positivo');
}

function parsearImporte(texto, opciones) { return validarImporte(decimal(texto), opciones); }
function parsearTasa(texto) { return validarTasa(decimal(texto)); }

// Sumas/restas contables: el resultado también debe cumplir el contrato.
function sumar(a, b) { return validarImporte(envolver(valor(a).plus(valor(b)))); }
function restar(a, b) { return validarImporte(envolver(valor(a).minus(valor(b)))); }
// Producto intermedio exacto, sin cuantización ni validación de importe implícita.
function multiplicar(a, b) { return envolver(valor(a).times(valor(b))); }
function comparar(a, b) { return valor(a).comparedTo(valor(b)); }
function negar(a) { return envolver(valor(a).negated()); }
function absoluto(a) { return envolver(valor(a).abs()); }

function serializar(entrada) {
  const n = valor(entrada);
  return n.isZero() ? '0' : n.toFixed();
}

function coeficiente(entrada) {
  const texto = serializar(entrada);
  const partes = texto.split('.');
  return { entero: BigInt(partes.join('')), escala: partes[1]?.length || 0 };
}

/**
 * Divide el cociente racional directamente a la escala de salida con HALF_EVEN.
 * BigInt conserva cociente/resto: no existe una división decimal aproximada previa.
 * La escala es obligatoria; el resultado aún debe validarse antes de contabilizar.
 */
function dividir(a, b, escala) {
  escalaValida(escala);
  let { entero: numerador, escala: ea } = coeficiente(a);
  let { entero: denominador, escala: eb } = coeficiente(b);
  if (denominador === 0n) fallo('DIVISION_CERO', 'No se puede dividir por cero');
  const negativo = (numerador < 0n) !== (denominador < 0n);
  if (numerador < 0n) numerador = -numerador;
  if (denominador < 0n) denominador = -denominador;
  const desplazamiento = eb + escala - ea;
  if (desplazamiento >= 0) numerador *= 10n ** BigInt(desplazamiento);
  else denominador *= 10n ** BigInt(-desplazamiento);
  let cociente = numerador / denominador;
  const dobleResto = (numerador % denominador) * 2n;
  if (dobleResto > denominador || (dobleResto === denominador && cociente % 2n !== 0n)) cociente++;
  let texto = cociente.toString();
  if (escala > 0) {
    texto = texto.padStart(escala + 1, '0');
    texto = `${texto.slice(0, -escala)}.${texto.slice(-escala)}`;
  }
  return envolver(new Decimal(`${negativo ? '-' : ''}${texto}`));
}

function cuantizar(entrada, escala) { return dividir(entrada, '1', escala); }

function conversion(importe, tasa, inversa, opciones) {
  const monto = validarImporte(importe, opciones);
  const cambio = validarTasa(tasa);
  const resultado = inversa
    ? dividir(monto, cambio, ESCALA_IMPORTE)
    : cuantizar(multiplicar(monto, cambio), ESCALA_IMPORTE);
  if (!valor(monto).isZero() && valor(resultado).isZero()) fallo('CONVERSION_CERO', 'La conversión no nula se cuantiza a cero');
  return validarImporte(resultado, opciones);
}

function convertirDirecta(importe, tasa, opciones) { return conversion(importe, tasa, false, opciones); }
function convertirInversa(importe, tasa, opciones) { return conversion(importe, tasa, true, opciones); }

/** Lectura histórica: conserva cualquier Decimal128 finito, sin límites nuevos. */
function desdeDecimal128(entrada) {
  if (!(entrada instanceof Decimal128)) fallo('TIPO', 'Se requiere un Decimal128');
  return envolver(new Decimal(entrada.toString()));
}

/** Adaptador técnico exacto; NO autoriza nuevas escrituras de negocio. */
function aDecimal128Exacto(entrada) {
  const n = valor(entrada);
  let bson;
  try {
    bson = Decimal128.fromString(n.toString());
  } catch {
    return fallo('DECIMAL128', 'El decimal no es representable exactamente en Decimal128');
  }
  if (!valor(desdeDecimal128(bson)).eq(n)) fallo('DECIMAL128', 'Decimal128 alteraría el valor');
  return bson;
}

function aDecimal128Importe(entrada, opciones) { return aDecimal128Exacto(validarImporte(entrada, opciones)); }
function aDecimal128Tasa(entrada) { return aDecimal128Exacto(validarTasa(entrada)); }

module.exports = {
  ErrorMonetario, ESCALA_IMPORTE, ESCALA_TASA, MAX_ENTRADA,
  decimal, parsearImporte, parsearTasa, validarImporte, validarTasa,
  validarMagnitud, validarEscala, validarSigno,
  sumar, restar, multiplicar, dividir, comparar, negar, absoluto, cuantizar,
  convertirDirecta, convertirInversa, serializar,
  desdeDecimal128, aDecimal128Exacto, aDecimal128Importe, aDecimal128Tasa,
};
