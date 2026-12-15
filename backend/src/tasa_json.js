// Node >=26: context.source conserva el token original, no su aproximación Number.
const { Decimal128 } = require('mongodb');
const M = require('./money');
function leerTasaJSON(texto) {
  if (typeof texto !== 'string' || texto.length > 65536) throw new Error('Respuesta de tasas demasiado extensa');
  const tokens = new WeakSet();
  const json = JSON.parse(texto, (clave, valor, contexto) => {
    if (clave !== 'rate' || typeof valor !== 'number') return valor;
    if (!contexto?.source || contexto.source.length > 256) throw new Error('Falta el token decimal original');
    const token = { texto: contexto.source };
    tokens.add(token);
    return token;
  });
  if (!json || !tokens.has(json.rate)) throw new Error('El proveedor debe enviar una tasa JSON numérica');
  json.rate = M.serializar(M.validarTasa(M.desdeDecimal128(Decimal128.fromString(json.rate.texto))));
  return json;
}
module.exports = { leerTasaJSON };
