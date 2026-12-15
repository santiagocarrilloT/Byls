const M = require('./money');
// Saldos diarios: snapshot del patrimonio por usuario y día (colección
// saldos_diarios) y cálculo con aggregation como respaldo/backfill.
//
// Lo usan el scheduler (escribe el snapshot de hoy cada minuto) y
// /reportes/saldo-diario (lee la colección; si el historial no está completo,
// lo calcula y lo rellena una sola vez).
const { MongoServerError } = require('mongodb');
const { getDb } = require('./db');
const { dec, num } = require('./utils');
const { preferencias, tasaCambio, convertirMoneda } = require('./movimientos');

const ZONA = process.env.SCHEDULER_TZ || 'America/Bogota';
const firmado = { $cond: [{ $eq: ['$tipo', 'ingreso'] }, '$monto_base', { $multiply: ['$monto_base', -1] }] };

/** Minutos/ms que la zona está adelantada respecto a UTC en ese instante. */
function desfaseZona(instante, zona) {
  const partes = {};
  const fmt = new Intl.DateTimeFormat('en-US', {
    timeZone: zona,
    hour12: false,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
  });
  for (const { type, value } of fmt.formatToParts(instante)) partes[type] = value;
  const comoUtc = Date.UTC(Number(partes.year), Number(partes.month) - 1, Number(partes.day), Number(partes.hour) % 24, Number(partes.minute), Number(partes.second));
  return comoUtc - instante.getTime();
}

/**
 * Instante UTC de la medianoche del día de `fecha` en la zona indicada.
 * Coincide con lo que devuelve $dateTrunc con la misma zona, para que los
 * snapshots y la aggregation sean intercambiables.
 */
function inicioDelDia(fecha = new Date(), zona = ZONA) {
  const partes = {};
  const fmt = new Intl.DateTimeFormat('en-US', { timeZone: zona, year: 'numeric', month: '2-digit', day: '2-digit' });
  for (const { type, value } of fmt.formatToParts(fecha)) partes[type] = value;
  const comoUtc = Date.UTC(Number(partes.year), Number(partes.month) - 1, Number(partes.day));
  return new Date(comoUtc - desfaseZona(new Date(comoUtc), zona));
}

/** Patrimonio total del usuario en su moneda principal (suma de saldos). */
async function patrimonio(uid) {
  const db = getDb();
  const { moneda_principal: monedaPrincipal } = await preferencias(uid);
  const cuentas = await db.collection('cuentas').find({ uid }).toArray();
  let total = '0';
  for (const c of cuentas) {
    const cambio = await convertirMoneda(num(c.saldo), c.moneda, monedaPrincipal);
    total = M.serializar(M.sumar(total, cambio.monto));
  }
  return { total: dec(total), moneda: monedaPrincipal };
}

/**
 * Upsert de un día. Si ya existe con otra moneda (el usuario cambió su moneda
 * principal) se reemplaza el monto, porque el índice único es por {uid, fecha}.
 */
async function guardarSnapshot(uid, fecha, saldoTotal, moneda, { soloSiFalta = false } = {}) {
  const col = getDb().collection('saldos_diarios');
  const ahora = new Date();
  const monto = dec(saldoTotal);
  const filtro = soloSiFalta ? { uid, fecha } : { uid, fecha, moneda };
  try {
    const r = await col.updateOne(
      filtro,
      soloSiFalta
        ? { $setOnInsert: { uid, fecha, saldo_total: monto, moneda, actualizado_en: ahora } }
        : { $set: { saldo_total: monto, moneda, actualizado_en: ahora }, $setOnInsert: { uid, fecha } },
      { upsert: true }
    );
    if (r.upsertedCount || r.modifiedCount) return true;
  } catch (e) {
    if (!(e instanceof MongoServerError) || e.code !== 11000) throw e;
    // Ya había un documento para ese día con otra moneda.
    await col.updateOne({ uid, fecha }, { $set: { saldo_total: monto, moneda, actualizado_en: ahora } });
    return true;
  }
  return false;
}

/** Recalcula y guarda el snapshot de hoy para un usuario. */
async function actualizarSaldoDelDia(uid, ahora = new Date()) {
  const { total, moneda } = await patrimonio(uid);
  await guardarSnapshot(uid, inicioDelDia(ahora), total, moneda);
  return num(total);
}

/**
 * Cálculo original con aggregation (respaldo): patrimonio por día =
 * saldos iniciales + ingresos - gastos acumulados. Las transferencias no
 * cambian el patrimonio total, por eso no entran.
 */
async function saldoDiarioCalculado(uid, { desde = null, zona = ZONA } = {}) {
  const db = getDb();
  const { moneda_principal: monedaPrincipal } = await preferencias(uid);
  const cuentas = await db.collection('cuentas').find({ uid }).toArray();
  let inicial = '0';
  for (const c of cuentas) {
    const tasa = await tasaCambio(c.moneda, monedaPrincipal);
    if (c.moneda !== monedaPrincipal && tasa === null) throw new Error('Valoración histórica no verificable sin tasa');
    inicial = M.serializar(M.sumar(inicial, tasa === null ? num(c.saldo_inicial) : M.convertirDirecta(num(c.saldo_inicial), tasa)));
  }

  const filas = await db
    .collection('transacciones')
    .aggregate([
      { $match: { uid, tipo: { $in: ['ingreso', 'gasto'] } } },
      { $group: { _id: { $dateTrunc: { date: '$fecha', unit: 'day', timezone: zona } }, neto: { $sum: firmado } } },
      { $sort: { _id: 1 } },
      { $setWindowFields: { sortBy: { _id: 1 }, output: { acumulado: { $sum: '$neto', window: { documents: ['unbounded', 'current'] } } } } },
    ])
    .toArray();

  return filas
    .map((f) => ({ fecha: f._id, total: M.serializar(M.sumar(inicial, num(f.acumulado))) }))
    .filter((f) => !desde || f.fecha >= desde);
}

/** Rellena en saldos_diarios los días calculados, sin pisar snapshots del scheduler. */
async function backfill(uid, filas, moneda) {
  for (const f of filas) await guardarSnapshot(uid, f.fecha, f.total, moneda, { soloSiFalta: true });
}

module.exports = { ZONA, inicioDelDia, patrimonio, guardarSnapshot, actualizarSaldoDelDia, saldoDiarioCalculado, backfill };
