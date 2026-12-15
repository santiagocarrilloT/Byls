// Recuperación académica: solo el ejecutor desechable puede registrar su BD vacía.
const crypto = require('node:crypto');
const bcrypt = require('bcryptjs');
const { HttpError, ah } = require('./utils');
const limitar = require('./auth_limiter');
let aislado;
const entornoPermitido = () => ['development', 'test'].includes(process.env.NODE_ENV);
const hash = valor => crypto.createHash('sha256').update(valor).digest('hex');

async function registrarAislamiento(db, { uri, base, replica, proceso }) {
  if (!entornoPermitido() || uri !== process.env.MONGODB_URI || base !== process.env.MONGODB_DB || db.databaseName !== base ||
      !/^mongodb:\/\/127\.0\.0\.1:[1-9][0-9]*\/\?replicaSet=(bylsDemoRs|bylsTestRs)&directConnection=true$/.test(uri) ||
      !/^(byls_demo_[a-z0-9]+|byls_test_byls_integration_[A-Za-z0-9_]+)$/.test(base) ||
      !['bylsDemoRs', 'bylsTestRs'].includes(replica) || !/^[0-9a-f]{24}$/.test(proceso)) {
    throw new Error('Recuperación demo: aislamiento no autorizado');
  }
  const h = await db.admin().command({ hello: 1 });
  if (!h.isWritablePrimary || h.setName !== replica || h.topologyVersion?.processId?.toHexString() !== proceso ||
      (await db.listCollections().toArray()).length !== 0) throw new Error('Recuperación demo: requiere el proceso desechable y una base nueva vacía');
  aislado = { db, uri, base, replica, proceso };
}

async function permitida() {
  if (process.env.PASSWORD_RECOVERY_DEMO !== 'true' || !entornoPermitido() || !aislado ||
      process.env.MONGODB_URI !== aislado.uri || process.env.MONGODB_DB !== aislado.base) return false;
  const h = await aislado.db.admin().command({ hello: 1 });
  return h.isWritablePrimary && h.setName === aislado.replica && h.topologyVersion?.processId?.toHexString() === aislado.proceso;
}

function rutas(router, { limpiarEmail, validarPassword }) {
  const proteccion = ah(async (req, res, next) => {
    if (!await permitida()) return res.status(503).json({ error: 'La recuperación de contraseña solo está disponible en una demostración local aislada habilitada.' });
    limitar(req, res, next);
  });
  const usuarios = () => aislado.db.collection('usuarios');
  const invalido = () => new HttpError(400, 'Código inválido, vencido o sin intentos disponibles');
  router.post('/recuperar', proteccion, ah(async (req, res) => {
    const email = limpiarEmail(req.body.email);
    const codigo = crypto.randomInt(0, 1000000).toString().padStart(6, '0');
    const codigoHash = await bcrypt.hash(codigo, 10);
    await usuarios().updateOne({ email }, {
      $set: { codigo_recuperacion_hash: codigoHash, codigo_recuperacion_expira: new Date(Date.now() + 300000), recuperacion_intentos: 0 },
      $unset: { recuperacion_permiso_hash: '', recuperacion_permiso_expira: '', recuperacion_version: '', recuperacion_password_hash: '' },
    });
    // También se genera y muestra un código ficticio para correos desconocidos.
    // Nunca mostrar contraseñas ni emitir una sesión en este flujo.
    console.log(`[recuperacion-demo] Código temporal (5 minutos): ${codigo}`);
    res.json({ mensaje: 'Si el correo está registrado, se ha generado un código temporal. En la demo aislada consulta la consola del backend.' });
  }));
  router.post('/verificar-codigo', proteccion, ah(async (req, res) => {
    const email = limpiarEmail(req.body.email);
    const u = await usuarios().findOneAndUpdate({ email, codigo_recuperacion_hash: { $type: 'string' },
      codigo_recuperacion_expira: { $gt: new Date() }, recuperacion_intentos: { $lt: 5 },
    }, { $inc: { recuperacion_intentos: 1 } }, { returnDocument: 'after' });
    const codigo = req.body.codigo;
    if (!u || typeof codigo !== 'string' || !/^\d{6}$/.test(codigo) || !await bcrypt.compare(codigo, u.codigo_recuperacion_hash)) throw invalido();
    const permiso = crypto.randomBytes(32).toString('hex');
    const cambio = await usuarios().updateOne({ _id: u._id, codigo_recuperacion_hash: u.codigo_recuperacion_hash,
      codigo_recuperacion_expira: { $gt: new Date() },
    }, { $set: { codigo_recuperacion_hash: null, codigo_recuperacion_expira: null,
      recuperacion_permiso_hash: hash(permiso), recuperacion_permiso_expira: u.codigo_recuperacion_expira,
      recuperacion_version: u.session_version ?? 0, recuperacion_password_hash: u.password_hash,
    } });
    if (!cambio.matchedCount) throw invalido();
    res.json({ permiso, expira: u.codigo_recuperacion_expira.toISOString() });
  }));
  router.post('/restablecer-password', proteccion, ah(async (req, res) => {
    const nueva = validarPassword(req.body.nueva);
    if (req.body.confirmacion !== nueva) throw new HttpError(400, 'Las contraseñas no coinciden');
    const permiso = req.body.permiso;
    const denegado = () => new HttpError(400, 'Autorización de recuperación inválida o vencida');
    if (typeof permiso !== 'string' || !/^[0-9a-f]{64}$/.test(permiso)) throw denegado();
    const filtro = { recuperacion_permiso_hash: hash(permiso), recuperacion_permiso_expira: { $gt: new Date() } };
    const u = await usuarios().findOne(filtro);
    if (!u) throw denegado();
    const passwordHash = await bcrypt.hash(nueva, 10);
    const cambio = await usuarios().updateOne({ ...filtro, _id: u._id, password_hash: u.recuperacion_password_hash,
      $expr: { $eq: [{ $ifNull: ['$session_version', 0] }, u.recuperacion_version] },
    }, { $set: { password_hash: passwordHash }, $inc: { session_version: 1 },
      $unset: { recuperacion_permiso_hash: '', recuperacion_permiso_expira: '', recuperacion_version: '', recuperacion_password_hash: '', recuperacion_intentos: '' },
    });
    if (!cambio.matchedCount) throw denegado();
    res.json({ mensaje: 'Contraseña restablecida. Vuelve a iniciar sesión.' });
  }));
}
module.exports = { registrarAislamiento, permitida, rutas };
