const M = require('../money');
const express = require('express');
const { getDb } = require('../db');
const { HttpError, dec, num, oid, moneda, serializar, ah } = require('../utils');
const { enTransaccion, cuentaDelUsuario, moverSaldo, preferencias } = require('../movimientos');
const { invalidar } = require('../cache');

const r = express.Router();
const cuentas = () => getDb().collection('cuentas');
const TIPOS = ['tarjeta', 'banco', 'efectivo', 'billetera'];

function tipoCuenta(valor) {
  const t = String(valor || 'banco').toLowerCase();
  if (!TIPOS.includes(t)) throw new HttpError(400, `tipo_cuenta debe ser uno de: ${TIPOS.join(', ')}`);
  return t;
}

// GET /api/cuentas -> cuentas del usuario
r.get('/', ah(async (req, res) => {
  const lista = await cuentas().find({ uid: req.uid }).sort({ creada_en: 1 }).toArray();
  res.json(serializar(lista));
}));

// GET /api/cuentas/:id
r.get('/:id', ah(async (req, res) => {
  res.json(serializar(await cuentaDelUsuario(req.uid, req.params.id)));
}));

// GET /api/cuentas/:id/saldo -> { saldo }
r.get('/:id/saldo', ah(async (req, res) => {
  const c = await cuentaDelUsuario(req.uid, req.params.id);
  res.json({ saldo: num(c.saldo), moneda: c.moneda });
}));

// POST /api/cuentas  { nombre_cuenta, saldo_inicial | saldo, moneda, icono_cuenta, tipo_cuenta }
r.post('/', ah(async (req, res) => {
  const b = req.body;
  if (!b.nombre_cuenta) throw new HttpError(400, 'nombre_cuenta es requerido');
  // Idempotencia para la sincronización offline (RF-30): un reintento con el
  // mismo id_local devuelve la cuenta ya creada en vez de duplicarla.
  if (b.id_local) {
    const existente = await cuentas().findOne({ uid: req.uid, id_local: String(b.id_local) });
    if (existente) return res.status(200).json(serializar(existente));
  }
  const { moneda_principal } = await preferencias(req.uid);
  const inicial = dec(b.saldo_inicial !== undefined ? b.saldo_inicial : b.saldo !== undefined ? b.saldo : '0');
  const ahora = new Date();
  const doc = {
    uid: req.uid,
    nombre_cuenta: String(b.nombre_cuenta),
    tipo_cuenta: tipoCuenta(b.tipo_cuenta),
    moneda: moneda(b.moneda, moneda_principal),
    icono_cuenta: String(b.icono_cuenta || ''),
    saldo_inicial: inicial,
    saldo: inicial,
    id_local: b.id_local ? String(b.id_local) : null,
    creada_en: ahora,
    actualizada_en: ahora,
  };
  const { insertedId } = await cuentas().insertOne(doc);
  await invalidar('rep', req.uid);
  res.status(201).json(serializar({ _id: insertedId, ...doc }));
}));

// PUT /api/cuentas/:id  { nombre_cuenta?, moneda?, icono_cuenta?, tipo_cuenta?, saldo? }
// Si llega "saldo", se ajusta saldo_inicial por la diferencia para que
// saldo = saldo_inicial + movimientos siga cuadrando.
r.put('/:id', ah(async (req, res) => {
  const b = req.body;
  const resultado = await enTransaccion(async (session) => {
    const actual = await cuentaDelUsuario(req.uid, req.params.id, session);
    const set = { actualizada_en: new Date() };
    if (b.moneda !== undefined && moneda(b.moneda) !== actual.moneda) throw new HttpError(409, 'No se permite cambiar la unidad de una cuenta existente');
    if (b.nombre_cuenta !== undefined) {
      if (!String(b.nombre_cuenta).trim()) throw new HttpError(400, 'Nombre requerido');
      set.nombre_cuenta = String(b.nombre_cuenta).trim();
    }
    if (b.icono_cuenta !== undefined) set.icono_cuenta = String(b.icono_cuenta);
    if (b.tipo_cuenta !== undefined) set.tipo_cuenta = tipoCuenta(b.tipo_cuenta);
    if (b.saldo !== undefined) {
      const nuevo = num(dec(b.saldo));
      set.saldo = dec(nuevo);
      set.saldo_inicial = dec(M.sumar(num(actual.saldo_inicial), M.restar(nuevo, num(actual.saldo))));
    }
    await cuentas().updateOne({ _id: actual._id, uid: req.uid }, { $set: set }, { session });
    return { ...actual, ...set };
  });
  await invalidar('rep', req.uid);
  res.json(serializar(resultado));
}));

// DELETE /api/cuentas/:id -> borra la cuenta, sus movimientos y sus transferencias
// (devolviendo el saldo a la otra cuenta de cada transferencia).
r.delete('/:id', ah(async (req, res) => {
  const db = getDb();
  const resumen = await enTransaccion(async (session) => {
    const cuenta = await cuentaDelUsuario(req.uid, req.params.id, session);
    const transfers = await db
      .collection('transferencias')
      .find({ uid: req.uid, $or: [{ cuenta_origen_id: cuenta._id }, { cuenta_destino_id: cuenta._id }] }, { session })
      .toArray();

    for (const t of transfers) {
      if (t.cuenta_origen_id.equals(cuenta._id) && !t.cuenta_destino_id.equals(cuenta._id)) {
        await moverSaldo(t.cuenta_destino_id, M.negar(num(t.monto_destino)), session);
      } else if (t.cuenta_destino_id.equals(cuenta._id) && !t.cuenta_origen_id.equals(cuenta._id)) {
        await moverSaldo(t.cuenta_origen_id, num(t.monto_origen), session);
      }
      await db.collection('transacciones').deleteMany({ _id: { $in: [t.transaccion_salida_id, t.transaccion_entrada_id] } }, { session });
    }
    await db.collection('transferencias').deleteMany({ _id: { $in: transfers.map((t) => t._id) } }, { session });
    const { deletedCount } = await db.collection('transacciones').deleteMany({ uid: req.uid, cuenta_id: cuenta._id }, { session });
    // Los pagos automáticos de la cuenta se van con ella (si no, el scheduler
    // los desactivaría uno por uno al encontrarlos huérfanos).
    const pagos = await db.collection('transacciones_automaticas').deleteMany({ uid: req.uid, cuenta_id: cuenta._id }, { session });
    await cuentas().deleteOne({ _id: cuenta._id }, { session });
    return { transacciones_borradas: deletedCount, transferencias_borradas: transfers.length, pagos_automaticos_borrados: pagos.deletedCount };
  });
  await invalidar('rep', req.uid);
  res.json({ ok: true, ...resumen });
}));

// POST /api/cuentas/convertir-divisa  { moneda, tasa }
// Reemplaza CambiosDivisaController: pasa todas las cuentas del usuario (y sus
// movimientos) a otra moneda multiplicando por la tasa.
r.post('/convertir-divisa', (_req, res) => {
  res.status(409).json({ error: 'Conversión masiva deshabilitada: conserva las cuentas en su moneda original' });
});

module.exports = r;
