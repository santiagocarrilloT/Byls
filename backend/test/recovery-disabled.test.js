// Pruebas de handlers con dobles: no cargan Express, MongoDB, .env ni proveedores.
// Ejecutar por separado: node --test test/recovery-disabled.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

function cargarRutas() {
  const rutas = new Map();
  const efectos = { db: 0, bcrypt: 0, tokens: 0, logs: 0 };
  const prohibido = (tipo) => () => {
    efectos[tipo]++;
    throw new Error(`Efecto inesperado: ${tipo}`);
  };
  const router = {
    post: (ruta, ...handlers) => rutas.set(`POST ${ruta}`, handlers),
    get: (ruta, ...handlers) => rutas.set(`GET ${ruta}`, handlers),
  };
  const dependencias = {
    express: { Router: () => router },
    '../password_recovery': require('../src/password_recovery'),
    '../auth_limiter': (_req, _res, next) => next(),
    bcryptjs: { hash: prohibido('bcrypt'), compare: prohibido('bcrypt') },
    '../db': { getDb: prohibido('db') },
    '../auth': { firmarToken: prohibido('tokens'), autenticar: prohibido('tokens') },
    '../utils': {
      HttpError: class extends Error {},
      ah: (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next),
    },
  };
  const modulo = { exports: {} };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, '../src/routes/auth.js'), 'utf8'), {
    module: modulo,
    require(nombre) {
      if (!(nombre in dependencias)) throw new Error(`Dependencia no permitida: ${nombre}`);
      return dependencias[nombre];
    },
    console: new Proxy({}, { get: () => prohibido('logs') }),
  });
  async function solicitar(ruta, cuerpo) {
    const handlers = rutas.get(`POST ${ruta}`);
    assert.ok(handlers, `Ruta ausente: ${ruta}`);
    const respuesta = { status: 200 };
    const res = {
      status(valor) { respuesta.status = valor; return this; },
      json(valor) { respuesta.body = JSON.parse(JSON.stringify(valor)); return this; },
    };
    for (const handler of handlers) {
      if (respuesta.body) break;
      await handler({ body: cuerpo }, res, (error) => { if (error) throw error; });
    }
    return respuesta;
  }
  return { solicitar, efectos };
}

function sinEfectos(efectos) {
  assert.deepEqual(efectos, { db: 0, bcrypt: 0, tokens: 0, logs: 0 });
}

test('solicitudes de recuperación no distinguen correos ni consultan usuarios', async () => {
  const { solicitar, efectos } = cargarRutas();
  const referencia = await solicitar('/recuperar', { email: 'existente@ejemplo.test' });
  assert.equal(referencia.status, 503);
  for (const body of [{ email: 'inexistente@ejemplo.test' }, { email: 'invalido' }, {}, null]) {
    assert.deepEqual(await solicitar('/recuperar', body), referencia);
  }
  sinEfectos(efectos);
});

test('ningún código, incluidos los legados, inicia sesión o revela credenciales', async () => {
  const { solicitar, efectos } = cargarRutas();
  const referencia = await solicitar('/recuperar', {});
  for (const codigo of ['incorrecto', '123456', '', null, { $ne: null }]) {
    const r = await solicitar('/verificar-codigo', { email: 'existente@ejemplo.test', codigo });
    assert.deepEqual(r, referencia);
    assert.deepEqual(Object.keys(r.body), ['error']);
    assert.ok(!r.body.error.includes('existente@ejemplo.test'));
    assert.ok(!r.body.error.includes('123456'));
  }
  sinEfectos(efectos);
});

test('reutilización y más intentos no habilitan el mecanismo', async () => {
  const { solicitar, efectos } = cargarRutas();
  for (let i = 0; i < 20; i++) {
    assert.equal((await solicitar('/verificar-codigo', { email: 'existente@ejemplo.test', codigo: '123456' })).status, 503);
  }
  sinEfectos(efectos);
});

test('verificaciones simultáneas no emiten tokens ni producen efectos', async () => {
  const { solicitar, efectos } = cargarRutas();
  const respuestas = await Promise.all(Array.from({ length: 20 }, () =>
    solicitar('/verificar-codigo', { email: 'existente@ejemplo.test', codigo: '123456' })));
  for (const r of respuestas) {
    assert.equal(r.status, 503);
    assert.equal(r.body.token, undefined);
    assert.equal(r.body.usuario, undefined);
  }
  sinEfectos(efectos);
});

test('una variable por sí sola no habilita recuperación, tampoco en producción o bases compartidas', async () => {
  const recovery = require('../src/password_recovery');
  const anteriores = { PASSWORD_RECOVERY_DEMO: process.env.PASSWORD_RECOVERY_DEMO, NODE_ENV: process.env.NODE_ENV };
  try {
    process.env.PASSWORD_RECOVERY_DEMO = 'true';
    for (const env of ['production', 'development', 'test', undefined]) {
      if (env) process.env.NODE_ENV = env; else delete process.env.NODE_ENV;
      assert.equal(await recovery.permitida(), false);
    }
    const opciones = { uri: 'mongodb://127.0.0.1:27017/finanzas', base: 'finanzas', replica: 'bylsTestRs', proceso: 'a'.repeat(24) };
    process.env.NODE_ENV = 'development';
    await assert.rejects(recovery.registrarAislamiento({ databaseName: 'finanzas' }, opciones), /aislamiento no autorizado/);
  } finally {
    for (const [k,v] of Object.entries(anteriores)) if (v === undefined) delete process.env[k]; else process.env[k] = v;
  }
});
