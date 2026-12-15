// Autenticación propia sobre MongoDB (RF-01, RF-02, RF-03), sin Supabase.
// Contraseñas cifradas con bcrypt y sesiones con token JWT.
const express = require('express');
const bcrypt = require('bcryptjs');
const { getDb } = require('../db');
const { HttpError, ah, oid } = require('../utils');
const limitarIntentos = require('../auth_limiter');
const { firmarToken, autenticar } = require('../auth');

const r = express.Router();
const usuarios = () => getDb().collection('usuarios');

const MIN_PASSWORD = 6;

function limpiarEmail(email) {
  const e = String(email || '').trim().toLowerCase();
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(e)) throw new HttpError(400, 'Correo inválido');
  return e;
}

function validarPassword(password) {
  if (typeof password !== 'string' || password.length < MIN_PASSWORD || Buffer.byteLength(password, 'utf8') > 72) {
    throw new HttpError(400, `La contraseña debe tener al menos ${MIN_PASSWORD} caracteres y como máximo 72 bytes UTF-8`);
  }
  return password;
}

const respuestaSesion = (u) => ({ token: firmarToken(u), usuario: { id: u._id.toHexString(), email: u.email } });

// POST /api/auth/registro { email, password } -> { token, usuario }
r.post('/registro', limitarIntentos, ah(async (req, res) => {
  const email = limpiarEmail(req.body.email);
  const password = validarPassword(req.body.password);
  const doc = {
    email,
    password_hash: await bcrypt.hash(password, 10),
    codigo_recuperacion_hash: null,
    codigo_recuperacion_expira: null,
    creado_en: new Date(),
    ultimo_acceso: new Date(),
  };
  try {
    const { insertedId } = await usuarios().insertOne(doc);
    res.status(201).json(respuestaSesion({ _id: insertedId, ...doc }));
  } catch (e) {
    if (e.code === 11000) throw new HttpError(409, 'Ese correo ya está registrado');
    throw e;
  }
}));

// POST /api/auth/login { email, password } -> { token, usuario }
r.post('/login', limitarIntentos, ah(async (req, res) => {
  const email = limpiarEmail(req.body.email);
  if (typeof req.body.password !== 'string' || Buffer.byteLength(req.body.password, 'utf8') > 72) throw new HttpError(401, 'Correo o contraseña incorrectos');
  const u = await usuarios().findOne({ email });
  const ok = u && (await bcrypt.compare(String(req.body.password || ''), u.password_hash));
  if (!ok) throw new HttpError(401, 'Correo o contraseña incorrectos');
  await usuarios().updateOne({ _id: u._id }, { $set: { ultimo_acceso: new Date() } });
  res.json(respuestaSesion(u));
}));

// GET /api/auth/yo -> usuario de la sesión actual (sirve para validar el token guardado)
r.get('/yo', autenticar, ah(async (req, res) => {
  res.json({ id: req.uid, email: req.email });
}));

// BYLS-H02: no hay un canal de entrega verificado. Fallar de forma cerrada,
// incluso para códigos legados vigentes: no consultar usuarios, generar códigos,
// validar secretos ni emitir sesiones. No habilitar hasta completar el flujo seguro.
const recuperacionNoDisponible = (_req, res) => res.status(503).json({
  error: 'La recuperación de contraseña no está disponible: falta un canal de entrega verificado.',
});
r.post('/recuperar', recuperacionNoDisponible);
r.post('/verificar-codigo', recuperacionNoDisponible);

// POST /api/auth/cambiar-password { nueva } (requiere sesión)
r.post('/cambiar-password', autenticar, ah(async (req, res) => {
  const nueva = validarPassword(req.body.nueva);
  const r = await usuarios().updateOne({ _id: oid(req.uid), $expr: {
    $eq: [{ $ifNull: ['$session_version', 0] }, req.sessionVersion],
  } }, { $set: { password_hash: await bcrypt.hash(nueva, 10) }, $inc: { session_version: 1 } });
  if (!r.matchedCount) throw new HttpError(401, 'La sesión ha caducado');
  res.json({ ok: true });
}));

module.exports = r;
