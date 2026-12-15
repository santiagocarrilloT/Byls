const { ObjectId, Decimal128, Int32 } = require('mongodb');

class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

// Contrato activo: texto decimal exacto. Compatibilidad numérica solo enteros seguros.
const M = require('./money');
function entrada(valor) {
  if (typeof valor === 'number') {
    if (!Number.isSafeInteger(valor)) throw new HttpError(400, 'Envía el importe como cadena decimal exacta');
    return String(valor);
  }
  return valor;
}
function dec(valor) {
  return M.aDecimal128Importe(valor instanceof Decimal128 ? M.desdeDecimal128(valor) : entrada(valor));
}
function decONull(valor) { return valor === null || valor === undefined ? null : dec(valor); }
function num(valor) {
  return M.serializar(valor instanceof Decimal128 ? M.desdeDecimal128(valor) : entrada(valor));
}
function positivo(valor) { return M.serializar(M.validarImporte(entrada(valor), { signo: 'positivo' })); }
function tasa(valor) { return M.serializar(M.validarTasa(entrada(valor))); }
function decTasa(valor) { return M.aDecimal128Tasa(tasa(valor)); }

function oid(valor, campo = 'id') {
  if (valor instanceof ObjectId) return valor;
  if (typeof valor !== 'string' || !ObjectId.isValid(valor)) throw new HttpError(400, `${campo} inválido`);
  return new ObjectId(valor);
}

function oidONull(valor, campo) {
  return valor === null || valor === undefined || valor === '' ? null : oid(valor, campo);
}

function fecha(valor, campo = 'fecha') {
  if (valor === undefined || valor === null || valor === '') return new Date();
  const d = new Date(valor);
  if (Number.isNaN(d.getTime())) throw new HttpError(400, `${campo} inválida`);
  return d;
}

function moneda(valor, defecto) {
  const m = String(valor || defecto || '').trim().toUpperCase();
  if (!/^[A-Z]{3}$/.test(m)) throw new HttpError(400, `Moneda inválida (usa ISO 4217, ej. COP, USD): ${valor}`);
  return m;
}

/** "Ingreso" / "GASTO" / "gasto" -> "ingreso" | "gasto" */
function tipoMovimiento(valor) {
  const t = String(valor || '').trim().toLowerCase();
  if (t !== 'ingreso' && t !== 'gasto') throw new HttpError(400, 'tipo debe ser "ingreso" o "gasto"');
  return t;
}

/** Recorre un documento y deja ObjectId como texto, Decimal128 como cadena decimal y Date como ISO. */
function serializar(valor) {
  if (valor === null || valor === undefined) return valor;
  if (valor instanceof Int32) return valor.value;
  if (valor instanceof ObjectId) return valor.toHexString();
  if (valor instanceof Decimal128) return M.serializar(M.desdeDecimal128(valor));
  if (valor instanceof Date) return valor.toISOString();
  if (Array.isArray(valor)) return valor.map(serializar);
  if (typeof valor === 'object') {
    const out = {};
    for (const [k, v] of Object.entries(valor)) out[k] = serializar(v);
    return out;
  }
  return valor;
}

/**
 * Rango de fechas para los filtros de la app: Día, Semana, Mes, Año, Todos
 * (acepta con o sin tilde / mayúsculas). mes es 1-12.
 */
function rangoPeriodo(periodo, { mes, anio, ahora = new Date() } = {}) {
  const p = String(periodo || '')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase();
  const y = ahora.getFullYear();
  const m = ahora.getMonth();
  switch (p) {
    case 'dia':
      return { desde: new Date(y, m, ahora.getDate()), hasta: ahora };
    case 'semana': {
      const diasDesdeLunes = (ahora.getDay() + 6) % 7;
      const desde = new Date(y, m, ahora.getDate() - diasDesdeLunes);
      return { desde, hasta: new Date(desde.getFullYear(), desde.getMonth(), desde.getDate() + 7, 0, 0, 0, -1) };
    }
    case 'mes': {
      const mm = mes ? Number(mes) - 1 : m;
      const yy = anio ? Number(anio) : y;
      return { desde: new Date(yy, mm, 1), hasta: new Date(yy, mm + 1, 1, 0, 0, 0, -1) };
    }
    case 'ano':
    case 'anio': {
      const yy = anio ? Number(anio) : y;
      return { desde: new Date(yy, 0, 1), hasta: new Date(yy + 1, 0, 1, 0, 0, 0, -1) };
    }
    case '':
    case 'todos':
      return null;
    default:
      throw new HttpError(400, `Periodo no válido: ${periodo}`);
  }
}

/** Arma el filtro de fecha a partir de ?periodo= o ?desde=&hasta= */
function filtroFecha(query, campo = 'fecha') {
  let desde = query.desde ? fecha(query.desde, 'desde') : null;
  let hasta = query.hasta ? fecha(query.hasta, 'hasta') : null;
  if (query.periodo) {
    const r = rangoPeriodo(query.periodo, { mes: query.mes, anio: query.anio });
    if (r) ({ desde, hasta } = r);
  }
  if (!desde && !hasta) return {};
  const f = {};
  if (desde) f.$gte = desde;
  if (hasta) f.$lte = hasta;
  return { [campo]: f };
}

/** Envuelve un handler async para que los errores lleguen al middleware de errores. */
const ah = (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);

module.exports = { HttpError, dec, decONull, num, positivo, tasa, decTasa, oid, oidONull, fecha, moneda, tipoMovimiento, serializar, rangoPeriodo, filtroFecha, ah };
