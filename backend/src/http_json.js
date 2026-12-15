const { HttpError } = require('./utils');
const campos = new Set(['saldo', 'saldo_inicial', 'monto', 'monto_origen', 'monto_destino',
  'tasa', 'ingreso_periodo', 'limite', 'umbral_gasto_hormiga']);
// Compatibilidad numérica limitada por el token original, no por su Number ya
// redondeado: 1.0000000000000001 no puede hacerse pasar por el entero 1.
function reviverMonetario(clave, valor, contexto) {
  if (!campos.has(clave) || typeof valor !== 'number') return valor;
  if (!contexto?.source || !/^-?(?:0|[1-9][0-9]*)$/.test(contexto.source) || !Number.isSafeInteger(valor)) {
    throw new HttpError(400, 'Envía los importes como cadenas decimales exactas');
  }
  return contexto.source;
}
module.exports = { reviverMonetario };
