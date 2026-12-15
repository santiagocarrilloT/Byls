const { idIntencion } = require('../intencion');
const M = require('../money');
// Pagos automáticos (colección transacciones_automaticas): CRUD y ejecución
// manual. La ejecución programada la hace el scheduler (src/scheduler.js).
const express = require('express');
const { getDb } = require('../db');
const { HttpError, dec, positivo, oid, fecha, tipoMovimiento, serializar, ah } = require('../utils');
const { cuentaDelUsuario, resolverCategoria } = require('../movimientos');
const { FRECUENCIAS, proximaOcurrencia, ejecutarPago } = require('../pagos');
const { invalidar } = require('../cache');

const r = express.Router();
const col = () => getDb().collection('transacciones_automaticas');

function frecuencia(valor) {
  const f = String(valor || '').trim().toLowerCase();
  if (!FRECUENCIAS.includes(f)) throw new HttpError(400, `frecuencia debe ser una de: ${FRECUENCIAS.join(', ')}`);
  return f;
}

function montoPositivo(valor) {
  const m = positivo(valor);
  return m;
}

function nombreRequerido(valor) {
  const n = String(valor ?? '').trim();
  if (!n) throw new HttpError(400, 'nombre es requerido');
  return n;
}

// GET /api/pagos-automaticos ?activa=true|false ?cuenta_id=
r.get('/', ah(async (req, res) => {
  const filtro = { uid: req.uid };
  if (req.query.activa !== undefined) filtro.activa = req.query.activa === 'true';
  if (req.query.cuenta_id) filtro.cuenta_id = oid(req.query.cuenta_id, 'cuenta_id');
  const lista = await col().find(filtro).sort({ activa: -1, proxima_fecha: 1, creado_en: 1 }).toArray();
  res.json(serializar(lista));
}));

r.get('/:id', ah(async (req, res) => {
  const pago = await col().findOne({ _id: oid(req.params.id), uid: req.uid });
  if (!pago) throw new HttpError(404, 'Pago automático no encontrado');
  res.json(serializar(pago));
}));

// POST /api/pagos-automaticos
//   { cuenta_id, nombre, tipo, monto, categoria_id | nombre_categoria,
//     frecuencia?, fecha_inicio?, proxima_fecha?, activa? }
// La moneda se toma de la cuenta (no se acepta del cliente).
r.post('/', ah(async (req, res) => {
  const b = req.body;
  const id = idIntencion(req.uid, 'pago', b.id_local);
  const previa = await col().findOne({ _id: id, uid: req.uid });
  if (previa) return res.json(serializar(previa));
  const nombre = nombreRequerido(b.nombre);
  const tipo = tipoMovimiento(b.tipo);
  const monto = montoPositivo(b.monto);
  const cuenta = await cuentaDelUsuario(req.uid, b.cuenta_id);
  const ahora = new Date();
  const inicio = fecha(b.fecha_inicio ?? b.proxima_fecha, 'fecha_inicio');
  const doc = {
    _id: id,
    uid: req.uid,
    cuenta_id: cuenta._id,
    nombre,
    tipo,
    monto: dec(monto),
    moneda: cuenta.moneda,
    categoria: await resolverCategoria(req.uid, { categoria_id: b.categoria_id, nombre_categoria: b.nombre_categoria, tipo }),
    frecuencia: frecuencia(b.frecuencia || 'unica'),
    fecha_inicio: inicio,
    proxima_fecha: b.proxima_fecha ? fecha(b.proxima_fecha, 'proxima_fecha') : inicio,
    ultima_ejecucion: null,
    activa: b.activa !== false,
    creado_en: ahora,
    actualizado_en: ahora,
  };
  let insertedId;
  try { ({ insertedId } = await col().insertOne(doc)); }
  catch (error) {
    if (error.code !== 11000) throw error;
    const repetida = await col().findOne({ _id: id, uid: req.uid });
    if (!repetida) throw error;
    return res.json(serializar(repetida));
  }
  await invalidar('rep', req.uid);
  res.status(201).json(serializar({ _id: insertedId, ...doc }));
}));

// PUT /api/pagos-automaticos/:id  (parcial; solo los campos presentes)
r.put('/:id', ah(async (req, res) => {
  const b = req.body;
  const actual = await col().findOne({ _id: oid(req.params.id), uid: req.uid });
  if (!actual) throw new HttpError(404, 'Pago automático no encontrado');

  const set = { actualizado_en: new Date() };
  if (b.nombre !== undefined) set.nombre = nombreRequerido(b.nombre);
  if (b.tipo !== undefined) set.tipo = tipoMovimiento(b.tipo);
  if (b.monto !== undefined) set.monto = dec(montoPositivo(b.monto));
  if (b.cuenta_id !== undefined) {
    const cuenta = await cuentaDelUsuario(req.uid, b.cuenta_id);
    set.cuenta_id = cuenta._id;
    set.moneda = cuenta.moneda;
  }
  if (b.categoria_id !== undefined || b.nombre_categoria !== undefined) {
    set.categoria = await resolverCategoria(req.uid, {
      categoria_id: b.categoria_id,
      nombre_categoria: b.nombre_categoria,
      tipo: set.tipo || actual.tipo,
    });
  }
  if (b.frecuencia !== undefined) set.frecuencia = frecuencia(b.frecuencia);
  if (b.fecha_inicio !== undefined) set.fecha_inicio = fecha(b.fecha_inicio, 'fecha_inicio');
  if (b.proxima_fecha !== undefined) set.proxima_fecha = b.proxima_fecha ? fecha(b.proxima_fecha, 'proxima_fecha') : null;
  if (b.activa !== undefined) {
    if (typeof b.activa !== 'boolean') throw new HttpError(400, 'activa debe ser true o false');
    set.activa = b.activa;
  }

  const base = { ...actual, ...set };
  if (set.proxima_fecha === undefined && (set.frecuencia || set.fecha_inicio)) {
    // Reprogramación: la próxima ocurrencia se recalcula desde fecha_inicio.
    set.proxima_fecha = proximaOcurrencia(base, new Date());
    if (b.activa === undefined) set.activa = true;
  } else if (b.proxima_fecha === undefined && base.activa && !base.proxima_fecha) {
    // Se reactiva un pago que ya no tenía fecha pendiente.
    set.proxima_fecha = proximaOcurrencia(base, new Date());
  }

  await col().updateOne({ _id: actual._id }, { $set: set });
  await invalidar('rep', req.uid);
  res.json(serializar({ ...actual, ...set }));
}));

// DELETE /api/pagos-automaticos/:id
// Las transacciones ya generadas conservan su pago_automatico_id como histórico.
r.delete('/:id', ah(async (req, res) => {
  const { deletedCount } = await col().deleteOne({ _id: oid(req.params.id), uid: req.uid });
  if (!deletedCount) throw new HttpError(404, 'Pago automático no encontrado');
  await invalidar('rep', req.uid);
  res.json({ ok: true });
}));

// POST /api/pagos-automaticos/:id/ejecutar
// Ejecuta la ocurrencia pendiente (no "ahora"): así el id_local es determinista.
r.post('/:id/ejecutar', ah(async (req, res) => {
  const pago = await col().findOne({ _id: oid(req.params.id), uid: req.uid });
  if (!pago) throw new HttpError(404, 'Pago automático no encontrado');
  if (!pago.activa) throw new HttpError(409, 'El pago automático está inactivo');
  const resultado = await ejecutarPago(pago._id, { esperada: pago.proxima_fecha });
  res.status(resultado.repetida ? 200 : 201).json(serializar(resultado.doc));
}));

module.exports = r;
