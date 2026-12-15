// Notificaciones, preferencias de usuario y tasas de cambio.
const express = require('express');
const { Int32 } = require('mongodb');
const { getDb } = require('../db');
const { HttpError, dec, positivo, decTasa, oid, moneda, serializar, ah } = require('../utils');
const { preferencias } = require('../movimientos');
const { cachear, clave, invalidar } = require('../cache');

// ---------------- notificaciones ----------------
const notificaciones = express.Router();
const notis = () => getDb().collection('notificaciones');

// GET /api/notificaciones ?leida=false
notificaciones.get('/', ah(async (req, res) => {
  const filtro = { uid: req.uid };
  if (req.query.leida !== undefined) filtro.leida = req.query.leida === 'true';
  res.json(serializar(await notis().find(filtro).sort({ leida: 1, creada_en: -1 }).limit(200).toArray()));
}));

// PATCH /api/notificaciones/:id/leida  { leida: true }
notificaciones.patch('/:id/leida', ah(async (req, res) => {
  const leida = req.body.leida !== false;
  const { matchedCount } = await notis().updateOne({ _id: oid(req.params.id), uid: req.uid }, { $set: { leida } });
  if (!matchedCount) throw new HttpError(404, 'Notificación no encontrada');
  res.json({ ok: true, leida });
}));

// POST /api/notificaciones/leer-todas
notificaciones.post('/leer-todas', ah(async (req, res) => {
  const { modifiedCount } = await notis().updateMany({ uid: req.uid, leida: false }, { $set: { leida: true } });
  res.json({ ok: true, marcadas: modifiedCount });
}));

notificaciones.delete('/:id', ah(async (req, res) => {
  const { deletedCount } = await notis().deleteOne({ _id: oid(req.params.id), uid: req.uid });
  if (!deletedCount) throw new HttpError(404, 'Notificación no encontrada');
  res.json({ ok: true });
}));

// ---------------- preferencias_usuario (1 a 1 con el usuario) ----------------
const prefs = express.Router();

// GET /api/preferencias -> si no existen, devuelve los valores por defecto
prefs.get('/', ah(async (req, res) => {
  res.json({ uid: req.uid, ...(await preferencias(req.uid)) });
}));

// PUT /api/preferencias { moneda_principal?, umbral_gasto_hormiga?, frecuencia_hormiga_minima?, porcentaje_alerta_presupuesto? }
prefs.put('/', ah(async (req, res) => {
  const b = req.body;
  const actual = await preferencias(req.uid);
  const entero = (v, campo, min, max) => {
    const n = Number(v);
    if (!Number.isInteger(n) || n < min || n > max) throw new HttpError(400, `${campo} debe ser un entero entre ${min} y ${max}`);
    return new Int32(n);
  };
  if (b.moneda_principal !== undefined && moneda(b.moneda_principal) !== actual.moneda_principal) throw new HttpError(409, 'La moneda contable permanece fija para conservar el histórico');
  const guardada = await getDb().collection('preferencias_usuario').findOne({ uid: req.uid });
  const doc = {
    uid: req.uid,
    moneda_principal: moneda(b.moneda_principal ?? actual.moneda_principal),
    umbral_gasto_hormiga: b.umbral_gasto_hormiga !== undefined ? dec(positivo(b.umbral_gasto_hormiga)) : (guardada?.umbral_gasto_hormiga ?? dec('20000')),
    frecuencia_hormiga_minima: entero(b.frecuencia_hormiga_minima ?? actual.frecuencia_hormiga_minima, 'frecuencia_hormiga_minima', 1, 1000),
    porcentaje_alerta_presupuesto: entero(b.porcentaje_alerta_presupuesto ?? actual.porcentaje_alerta_presupuesto, 'porcentaje_alerta_presupuesto', 1, 100),
    actualizado_en: new Date(),
  };
  await getDb().collection('preferencias_usuario').updateOne({ uid: req.uid }, { $set: doc }, { upsert: true });
  // moneda_principal y umbral_* alimentan reportes cacheados (saldo-diario / gastos-hormiga).
  await invalidar('rep', req.uid);
  res.json(serializar(doc));
}));

// ---------------- tasas_cambio (compartidas; solo lectura para usuarios) ----------------
const tasas = express.Router();
const tc = () => getDb().collection('tasas_cambio');
const TTL_TASAS = 60 * 60; // RF-28: tasas de cambio 1 h
const TIMEOUT_API_TASAS = 5000;

/**
 * Consulta la API externa de tasas (Frankfurter, gratis y sin clave).
 * Endpoint: GET {FRANKFURTER_API_URL}/rate/{origen}/{destino} -> { rate }.
 * FRANKFURTER_API_URL permite apuntar a un stub en las pruebas.
 */
async function consultarFrankfurter(origen, destino) {
  const base = (process.env.FRANKFURTER_API_URL || 'https://api.frankfurter.dev/v2').replace(/\/+$/, '');
  const url = `${base}/rate/${encodeURIComponent(origen)}/${encodeURIComponent(destino)}`;

  const control = new AbortController();
  const timer = setTimeout(() => control.abort(), TIMEOUT_API_TASAS);
  try {
    const r = await fetch(url, { signal: control.signal });
    if (!r.ok) throw new HttpError(502, `La API de tasas respondió ${r.status}`);
    const json = require('../tasa_json').leerTasaJSON(await r.text());
    // Frankfurter devuelve { date, base, quote, rate }; en error, { message }.
    const tasa = json?.rate;
    if (typeof tasa !== 'string') {
      throw new HttpError(502, `La API no devolvió una tasa válida para ${origen}->${destino}`);
    }
    const fechaTasa = typeof json.date === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(json.date)
      ? new Date(`${json.date}T00:00:00.000Z`)
      : new Date(NaN);
    if (json.base !== origen || json.quote !== destino ||
        !Number.isFinite(fechaTasa.getTime()) || fechaTasa.toISOString().slice(0, 10) !== json.date) {
      throw new HttpError(502, 'La API devolvió monedas o fecha inconsistentes');
    }
    return { tasa, fechaTasa };
  } catch (e) {
    if (e instanceof HttpError) throw e;
    if (e.name === 'AbortError') throw new HttpError(504, 'La API de tasas no respondió a tiempo');
    throw new HttpError(502, 'No se pudo consultar el proveedor de tasas');
  } finally {
    clearTimeout(timer);
  }
}

/** Solo persiste respuestas validadas del proveedor; nunca valores del cliente. */
async function guardarTasa(origen, destino, tasa) {
  const f = tasa.fechaTasa;
  const decimal = decTasa(tasa.tasa);
  const doc = { moneda_origen: origen, moneda_destino: destino, tasa: decimal, fecha: f, fuente: 'frankfurter' };
  await tc().updateOne({ moneda_origen: origen, moneda_destino: destino, fecha: f }, { $set: doc }, { upsert: true });
  await invalidar('tasas'); // contador global: las tasas son públicas, sin uid
  return doc;
}

// GET /api/tasas-cambio ?moneda_origen=USD&moneda_destino=COP[&actualizar=true]
//   -> la más reciente; sin filtros, las últimas 100.
// Con actualizar=true consulta la API externa, hace upsert de la tasa del día
// y devuelve esa. Si la API falla pero hay una tasa previa, devuelve la previa.
tasas.get('/', ah(async (req, res) => {
  const { moneda_origen: o, moneda_destino: d } = req.query;
  const actualizar = req.query.actualizar === 'true';
  if (req.query.actualizar !== undefined && !['true', 'false'].includes(req.query.actualizar)) {
    throw new HttpError(400, 'actualizar debe ser true o false');
  }
  if (o !== undefined || d !== undefined || actualizar) {
    if (typeof o !== 'string' || !o.trim() || typeof d !== 'string' || !d.trim()) {
      throw new HttpError(400, 'Se requieren moneda_origen y moneda_destino');
    }
    const origen = moneda(o);
    const destino = moneda(d);
    // Mismo par: la API externa no cotiza USD->USD y no hay nada que guardar.
    if (origen === destino) {
      return res.json({ moneda_origen: origen, moneda_destino: destino, tasa: '1', fecha: new Date().toISOString(), fuente: 'identidad' });
    }
    if (actualizar) {
      let tasa;
      try {
        tasa = await consultarFrankfurter(origen, destino);
      } catch (e) {
        const previa = await tc().findOne({ moneda_origen: origen, moneda_destino: destino, fuente: 'frankfurter' }, { sort: { fecha: -1 } });
        if (previa) return res.json(serializar(previa));
        throw e;
      }
      return res.json(serializar(await guardarTasa(origen, destino, tasa)));
    }
    const k = await clave('tasas', null, `${origen}:${destino}`);
    const t = await cachear(k, TTL_TASAS, async () => {
      const encontrada = await tc().findOne({ moneda_origen: origen, moneda_destino: destino, fuente: 'frankfurter' }, { sort: { fecha: -1 } });
      if (!encontrada) throw new HttpError(404, `No hay tasa ${origen}->${destino}`);
      return serializar(encontrada);
    });
    return res.json(t);
  }
  const k = await clave('tasas', null, 'ultimas');
  res.json(await cachear(k, TTL_TASAS, async () => serializar(await tc().find({ fuente: 'frankfurter' }).sort({ fecha: -1 }).limit(100).toArray())));
}));

// No existe un rol administrativo confiable. Un JWT solo permite consultar o
// solicitar actualización desde Frankfurter, nunca cargar tasas arbitrarias.
// app.js autentica antes de llegar aquí: sin sesión responde 401.
tasas.post('/', (_req, res) => {
  res.status(403).json({ error: 'La carga manual de tasas globales está deshabilitada' });
});

module.exports = { notificaciones, prefs, tasas };
