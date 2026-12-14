// Recordatorios (colección recordatorios): CRUD y activar/desactivar.
// En esta fase solo se almacenan; la notificación local la programa el teléfono.
const express = require('express');
const { getDb } = require('../db');
const { HttpError, oid, fecha, serializar, ah } = require('../utils');

const r = express.Router();
const col = () => getDb().collection('recordatorios');

function tituloRequerido(valor) {
  const t = String(valor ?? '').trim();
  if (!t) throw new HttpError(400, 'titulo es requerido');
  return t;
}

function fechaRequerida(valor) {
  if (valor === undefined || valor === null || valor === '') throw new HttpError(400, 'fecha_recordatorio es requerida');
  return fecha(valor, 'fecha_recordatorio');
}

// GET /api/recordatorios ?activo=true|false
r.get('/', ah(async (req, res) => {
  const filtro = { uid: req.uid };
  if (req.query.activo !== undefined) filtro.activo = req.query.activo === 'true';
  const lista = await col().find(filtro).sort({ activo: -1, fecha_recordatorio: 1 }).toArray();
  res.json(serializar(lista));
}));

r.get('/:id', ah(async (req, res) => {
  const doc = await col().findOne({ _id: oid(req.params.id), uid: req.uid });
  if (!doc) throw new HttpError(404, 'Recordatorio no encontrado');
  res.json(serializar(doc));
}));

// POST /api/recordatorios { titulo, descripcion?, fecha_recordatorio, activo? }
r.post('/', ah(async (req, res) => {
  const b = req.body;
  const ahora = new Date();
  const doc = {
    uid: req.uid,
    titulo: tituloRequerido(b.titulo),
    descripcion: String(b.descripcion || ''),
    fecha_recordatorio: fechaRequerida(b.fecha_recordatorio),
    activo: b.activo !== false,
    creado_en: ahora,
    actualizado_en: ahora,
  };
  const { insertedId } = await col().insertOne(doc);
  res.status(201).json(serializar({ _id: insertedId, ...doc }));
}));

// PUT /api/recordatorios/:id  (parcial)
r.put('/:id', ah(async (req, res) => {
  const b = req.body;
  const actual = await col().findOne({ _id: oid(req.params.id), uid: req.uid });
  if (!actual) throw new HttpError(404, 'Recordatorio no encontrado');

  const set = { actualizado_en: new Date() };
  if (b.titulo !== undefined) set.titulo = tituloRequerido(b.titulo);
  if (b.descripcion !== undefined) set.descripcion = String(b.descripcion);
  if (b.fecha_recordatorio !== undefined) set.fecha_recordatorio = fechaRequerida(b.fecha_recordatorio);
  if (b.activo !== undefined) {
    if (typeof b.activo !== 'boolean') throw new HttpError(400, 'activo debe ser true o false');
    set.activo = b.activo;
  }

  await col().updateOne({ _id: actual._id }, { $set: set });
  res.json(serializar({ ...actual, ...set }));
}));

// PATCH /api/recordatorios/:id/activo { activo: true|false }
r.patch('/:id/activo', ah(async (req, res) => {
  if (typeof req.body.activo !== 'boolean') throw new HttpError(400, 'activo debe ser true o false');
  const { matchedCount } = await col().updateOne(
    { _id: oid(req.params.id), uid: req.uid },
    { $set: { activo: req.body.activo, actualizado_en: new Date() } }
  );
  if (!matchedCount) throw new HttpError(404, 'Recordatorio no encontrado');
  res.json({ ok: true, activo: req.body.activo });
}));

r.delete('/:id', ah(async (req, res) => {
  const { deletedCount } = await col().deleteOne({ _id: oid(req.params.id), uid: req.uid });
  if (!deletedCount) throw new HttpError(404, 'Recordatorio no encontrado');
  res.json({ ok: true });
}));

module.exports = r;
