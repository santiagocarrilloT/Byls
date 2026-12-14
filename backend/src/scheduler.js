// Tareas periódicas del backend, sin dependencias externas. Se inicia desde
// server.js y se apaga con SCHEDULER=off.
//
// Cada minuto:
//   1. Ejecuta los pagos automáticos vencidos (con catch-up si el servidor
//      estuvo apagado). El id_local determinista evita duplicar el saldo.
//   2. Genera/actualiza el snapshot de saldos_diarios de hoy.
//
// Pensado para una sola instancia. Aun con dos, el índice único
// {uid, id_local} de transacciones impide duplicar movimientos (a lo sumo se
// repite trabajo).
const { getDb } = require('./db');
const { ejecutarPago } = require('./pagos');
const { actualizarSaldoDelDia } = require('./saldos');

const INTERVALO = 60 * 1000;
const LOTE = 100;
const MAX_POR_PAGO = 366; // tope de operaciones atrasadas por pago en un minuto

let timer = null;
let enCurso = false;

/** Ejecuta todas las ocurrencias vencidas de los pagos activos. */
async function ejecutarPagosVencidos(ahora = new Date()) {
  const db = getDb();
  const pagos = db.collection('transacciones_automaticas');
  const cuentas = db.collection('cuentas');

  const vencidos = await pagos
    .find({ activa: true, proxima_fecha: { $ne: null, $lte: ahora } })
    .sort({ proxima_fecha: 1 })
    .limit(LOTE)
    .toArray();

  const resumen = { pagos: vencidos.length, ejecutados: 0, repetidos: 0, errores: 0 };
  for (const pago of vencidos) {
    for (let i = 0; i < MAX_POR_PAGO; i++) {
      const actual = await pagos.findOne({ _id: pago._id });
      if (!actual || !actual.activa || !actual.proxima_fecha || actual.proxima_fecha > ahora) break;

      // Cuenta borrada: el pago queda huérfano y se desactiva para no reintentar siempre.
      const cuenta = await cuentas.findOne({ _id: actual.cuenta_id, uid: actual.uid }, { projection: { _id: 1 } });
      if (!cuenta) {
        await pagos.updateOne({ _id: actual._id }, { $set: { activa: false, actualizado_en: new Date() } });
        console.warn(`[scheduler] Pago ${actual._id.toHexString()} sin cuenta: se desactiva`);
        resumen.errores++;
        break;
      }

      try {
        const r = await ejecutarPago(actual._id);
        if (r.repetida) resumen.repetidos++;
        else resumen.ejecutados++;
      } catch (e) {
        resumen.errores++;
        console.error(`[scheduler] Error ejecutando el pago ${actual._id.toHexString()}: ${e.message}`);
        break;
      }
    }
  }
  return resumen;
}

/** Genera el snapshot de hoy para todos los usuarios con cuentas. */
async function generarSaldosDiarios(ahora = new Date()) {
  const db = getDb();
  const uids = await db.collection('cuentas').distinct('uid');
  let guardados = 0;
  for (const uid of uids) {
    await actualizarSaldoDelDia(uid, ahora);
    guardados++;
  }
  return { usuarios: guardados };
}

async function tick() {
  if (enCurso) return; // el ciclo anterior sigue: se salta este minuto
  enCurso = true;
  try {
    const pagos = await ejecutarPagosVencidos();
    if (pagos.ejecutados || pagos.errores) {
      console.log(`[scheduler] pagos: ${pagos.ejecutados} ejecutados, ${pagos.repetidos} ya aplicados, ${pagos.errores} errores`);
    }
    await generarSaldosDiarios();
  } catch (e) {
    console.error('[scheduler] Error en el ciclo:', e.message);
  } finally {
    enCurso = false;
  }
}

function iniciarScheduler() {
  if (timer) return timer;
  console.log('[scheduler] Activo (cada minuto)');
  tick(); // primera pasada inmediata: vencidos y snapshot de hoy
  timer = setInterval(tick, INTERVALO);
  if (typeof timer.unref === 'function') timer.unref();
  return timer;
}

function detenerScheduler() {
  if (!timer) return;
  clearInterval(timer);
  timer = null;
  console.log('[scheduler] Detenido');
}

module.exports = { iniciarScheduler, detenerScheduler, ejecutarPagosVencidos, generarSaldosDiarios, tick };
