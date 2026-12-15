const M = require('./money');
// Ejecución de pagos automáticos (sección 3). La usan la ruta
// POST /api/pagos-automaticos/:id/ejecutar y el scheduler.
//
// Cada ocurrencia crea una transacción normal (con pago_automatico_id) e
// id_local determinista "auto-<id>-<aaaa-mm-dd>": si el scheduler reintenta o
// dos instancias corren a la vez, el índice único de transacciones impide
// duplicar el saldo.
const { getDb } = require('./db');
const { HttpError, dec, num, oid } = require('./utils');
const { enTransaccion, cuentaDelUsuario, montoBase, signo, moverSaldo } = require('./movimientos');
const { evaluarPorFecha } = require('./routes/presupuestos');
const { invalidar } = require('./cache');

const FRECUENCIAS = ['unica', 'diaria', 'semanal', 'mensual', 'anual'];
const DIA_MS = 24 * 60 * 60 * 1000;

function fechaDe(valor) {
  return valor instanceof Date ? valor : new Date(valor);
}

/** Suma meses conservando la hora y el día ancla, sin desbordar (31-ene -> 28-feb -> 31-mar). */
function sumarMeses(desde, meses, diaAncla) {
  const base = fechaDe(desde);
  const y = base.getUTCFullYear();
  const m = base.getUTCMonth() + meses;
  const primerDia = new Date(Date.UTC(y, m, 1, base.getUTCHours(), base.getUTCMinutes(), base.getUTCSeconds(), base.getUTCMilliseconds()));
  const ultimoDiaMes = new Date(Date.UTC(primerDia.getUTCFullYear(), primerDia.getUTCMonth() + 1, 0)).getUTCDate();
  return new Date(
    Date.UTC(
      primerDia.getUTCFullYear(),
      primerDia.getUTCMonth(),
      Math.min(diaAncla, ultimoDiaMes),
      base.getUTCHours(),
      base.getUTCMinutes(),
      base.getUTCSeconds(),
      base.getUTCMilliseconds()
    )
  );
}

/** Siguiente ocurrencia después de `desde`; null si el pago es de una sola vez. */
function siguienteFecha(pago, desde) {
  const base = fechaDe(desde);
  switch (pago.frecuencia) {
    case 'diaria':
      return new Date(base.getTime() + DIA_MS);
    case 'semanal':
      return new Date(base.getTime() + 7 * DIA_MS);
    case 'mensual':
      return sumarMeses(base, 1, fechaDe(pago.fecha_inicio).getUTCDate());
    case 'anual':
      return sumarMeses(base, 12, fechaDe(pago.fecha_inicio).getUTCDate());
    default:
      return null; // "unica" o frecuencia desconocida
  }
}

/** Primera ocurrencia >= desde (se usa al reprogramar un pago). */
function proximaOcurrencia(pago, desde = new Date()) {
  const inicio = fechaDe(pago.fecha_inicio);
  if (pago.frecuencia === 'unica') return inicio;
  let f = inicio;
  for (let i = 0; i < 1000 && f < desde; i++) f = siguienteFecha(pago, f);
  return f;
}

/** Idempotencia: la misma ocurrencia siempre produce el mismo id_local. */
function idLocalPara(pago, fecha) {
  return `auto-${pago._id.toHexString()}-${fechaDe(fecha).toISOString().slice(0, 10)}`;
}

/** Avanza el pago a la siguiente ocurrencia (o lo cierra si era de una sola vez). */
async function avanzar(pagos, pago, session) {
  const ejecutada = pago.proxima_fecha;
  const siguiente = siguienteFecha(pago, ejecutada);
  await pagos.updateOne(
    { _id: pago._id },
    { $set: { ultima_ejecucion: ejecutada, proxima_fecha: siguiente, activa: siguiente !== null, actualizado_en: new Date() } },
    { session }
  );
  return siguiente;
}

/**
 * Ejecuta la ocurrencia pendiente de un pago automático.
 *   esperada: fecha que el cliente cree pendiente. Si ya se ejecutó, 409
 *             (evita que un doble clic ejecute dos ocurrencias seguidas).
 * Devuelve { doc: transaccion, repetida, pago }.
 */
async function ejecutarPago(pagoId, { esperada = null } = {}) {
  const resultado = await enTransaccion(async (session) => {
    const pagos = getDb().collection('transacciones_automaticas');
    const transacciones = getDb().collection('transacciones');
    const actual = await pagos.findOne({ _id: oid(pagoId, 'id') }, { session });
    if (!actual) throw new HttpError(404, 'Pago automático no encontrado');
    if (!actual.activa) throw new HttpError(409, 'El pago automático está inactivo');
    if (!actual.proxima_fecha) throw new HttpError(409, 'El pago automático no tiene una fecha pendiente');
    if (esperada && Math.abs(actual.proxima_fecha.getTime() - fechaDe(esperada).getTime()) > 1000) {
      throw new HttpError(409, 'Ese pago ya fue ejecutado; revisa la próxima fecha');
    }

    const fecha = actual.proxima_fecha;
    const idLocal = idLocalPara(actual, fecha);
    const existente = await transacciones.findOne({ uid: actual.uid, id_local: idLocal }, { session });
    if (existente) {
      // La ocurrencia ya se aplicó (reintento o dos instancias): solo se avanza.
      const siguiente = await avanzar(pagos, actual, session);
      return { doc: existente, repetida: true, pago: { ...actual, proxima_fecha: siguiente } };
    }

    const cuenta = await cuentaDelUsuario(actual.uid, actual.cuenta_id.toHexString(), session);
    const monto = num(actual.monto);
    const base = await montoBase(actual.uid, monto, cuenta.moneda, session);
    const ahora = new Date();
    const doc = {
      uid: actual.uid,
      cuenta_id: cuenta._id,
      tipo: actual.tipo,
      monto: dec(monto),
      moneda: cuenta.moneda, // la moneda actual de la cuenta (puede haber cambiado)
      ...base,
      fecha,
      descripcion: actual.nombre,
      categoria: actual.categoria || null,
      transferencia_id: null,
      pago_automatico_id: actual._id,
      id_local: idLocal,
      sincronizada: true,
      creada_en: ahora,
      actualizada_en: ahora,
    };
    const { insertedId } = await transacciones.insertOne(doc, { session });
    await moverSaldo(cuenta._id, M.multiplicar(String(signo(actual.tipo)), monto), session);
    const siguiente = await avanzar(pagos, actual, session);
    return { doc: { _id: insertedId, ...doc }, repetida: false, pago: { ...actual, proxima_fecha: siguiente } };
  });

  // Mismos efectos secundarios que POST /transacciones: presupuestos y caché.
  if (!resultado.repetida) {
    if (resultado.doc.tipo === 'gasto') {
      await evaluarPorFecha(resultado.doc.uid, resultado.doc.fecha).catch((e) =>
        console.error('Error evaluando presupuestos del pago automático:', e.message)
      );
    }
    await invalidar('rep', resultado.doc.uid);
  }
  return resultado;
}

module.exports = { FRECUENCIAS, siguienteFecha, proximaOcurrencia, idLocalPara, ejecutarPago };
