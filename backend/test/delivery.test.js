const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const jwt = require('jsonwebtoken');
const { ObjectId, Int32, Decimal128 } = require('mongodb');
const U = require('../src/utils');
const { leerTasaJSON } = require('../src/tasa_json');
const { reviverMonetario } = require('../src/http_json');

test('JSON legado solo acepta tokens enteros seguros, nunca decimales redondeados', () => {
  assert.equal(JSON.parse('{"monto":1000}', reviverMonetario).monto, '1000');
  assert.equal(JSON.parse('{"monto":"9007199254740993"}', reviverMonetario).monto, '9007199254740993');
  for (const token of ['1.0000000000000001', '9007199254740993', '1e3', '0.1']) {
    assert.throws(() => JSON.parse(`{"monto":${token}}`, reviverMonetario));
  }
});

test('adaptadores activos conservan texto, enteros grandes y cantidades pequeñas válidas', () => {
  assert.equal(U.dec('9007199254740993').toString(), '9007199254740993');
  assert.equal(U.num(U.dec('0.000001')), '0.000001');
  assert.equal(U.serializar(Decimal128.fromString('1E+30')), '1000000000000000000000000000000');
  assert.equal(U.serializar(new Int32(80)), 80);
  for (const valor of [null, true, 0.1, '0.0000001', '1e30', 9007199254740992]) assert.throws(() => U.dec(valor));
});

test('el token JSON del proveedor se conserva incluso si Number perdería dígitos', () => {
  assert.equal(leerTasaJSON('{"rate":4000.123456789012345678}').rate, '4000.123456789012345678');
  assert.equal(leerTasaJSON('{"rate":1e-7}').rate, '0.0000001');
  for (const texto of ['{"rate":"0.5"}', '{"rate":0}', '{"rate":-1}', '{"rate":1e30}', '{"rate":null}', '{"rate":{"texto":"1"}}']) assert.throws(() => leerTasaJSON(texto));
});

function authEntorno(env = {}) {
  const usuario = { _id: new ObjectId('0123456789abcdef01234567'), email: 'u@example.test', session_version: 0 };
  const secreto = 'prueba-local-sin-valor-de-produccion'.padEnd(64, 'x');
  const modulo = { exports: {} };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, '../src/auth.js'), 'utf8'), {
    module: modulo, process: { env: { AUTH_PROVIDER: 'mongo', JWT_SECRET: secreto, NODE_ENV: 'test', ...env } },
    require(n) {
      if (n === 'jsonwebtoken') return jwt;
      if (n === './utils') return U;
      if (n === './db') return { getDb: () => ({ collection: () => ({ findOne: async () => usuario }) }) };
      throw new Error('Dependencia inesperada');
    },
  });
  async function comprobar(token) {
    const req = { get: () => `Bearer ${token}` };
    let error;
    await modulo.exports.autenticar(req, {}, e => { error = e; });
    return { req, error };
  }
  return { auth: modulo.exports, usuario, comprobar, secreto };
}

test('una sesión revocada no autoriza recursos; las nuevas sesiones sí', async () => {
  const e = authEntorno();
  const viejo = e.auth.firmarToken(e.usuario);
  assert.equal((await e.comprobar(viejo)).error, undefined);
  e.usuario.session_version++;
  assert.equal((await e.comprobar(viejo)).error.status, 401);
  const nueva = await e.comprobar(e.auth.firmarToken(e.usuario));
  assert.equal(nueva.error, undefined);
  assert.equal(nueva.req.uid, e.usuario._id.toHexString());
});

test('JWT legados sin versionado son rechazados, sin cambiar usuarios', async () => {
  const e = authEntorno();
  const viejo = jwt.sign({ email: e.usuario.email }, e.secreto, { subject: e.usuario._id.toHexString() });
  assert.equal((await e.comprobar(viejo)).error.status, 401);
  assert.equal(e.usuario.session_version, 0);
});

test('el proveedor dev no se activa fuera del desarrollo explícito', () => {
  assert.throws(() => authEntorno({ AUTH_PROVIDER: 'dev', NODE_ENV: 'production', ALLOW_DEV_AUTH: 'true' }));
  assert.throws(() => authEntorno({ AUTH_PROVIDER: 'dev', NODE_ENV: 'development' }));
});

test('limitar intentos de autenticación sin consultar usuarios', () => {
  const limitar = require('../src/auth_limiter');
  let autorizados = 0; let status;
  const res = { set() {}, status(n) { status = n; return this; }, json() {} };
  for (let i = 0; i < 21; i++) limitar({ ip: 'fixture-limit', path: '/login' }, res, () => autorizados++);
  assert.equal(autorizados, 20);
  assert.equal(status, 429);
});

test('el servidor no arranca silenciosamente sin índices de idempotencia', async () => {
  const { verificarEstructura } = require('../src/readiness');
  let escrituras = 0;
  const db = { collection: () => ({
    listIndexes: () => ({ toArray: async () => [] }),
    createIndex: () => { escrituras++; },
  }) };
  await assert.rejects(() => verificarEstructura(db), /Falta índice único/);
  assert.equal(escrituras, 0);
});


test('idempotencia de creación separada por usuario e intención', () => {
  const { idIntencion } = require('../src/intencion');
  const id = idIntencion('usuario-a', 'pago', 'intencion-1').toHexString();
  assert.equal(idIntencion('usuario-a', 'pago', 'intencion-1').toHexString(), id);
  assert.notEqual(idIntencion('usuario-b', 'pago', 'intencion-1').toHexString(), id);
  assert.notEqual(idIntencion('usuario-a', 'presupuesto', 'intencion-1').toHexString(), id);
  for (const invalida of ['', {}, 'x'.repeat(129)]) assert.throws(() => idIntencion('u', 'p', invalida));
});


test('la conversión activa usa el par original y rechaza cotizaciones ausentes', async () => {
  const modulo = { exports: {} };
  const consultas = [];
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, '../src/movimientos.js'), 'utf8'), {
    module: modulo, process: { env: {} }, require(n) {
      if (n === './money') return require('../src/money');
      if (n === './utils') return U;
      if (n === './db') return { client: {}, getDb: () => ({ collection: () => ({ findOne: async filtro => {
        consultas.push(filtro);
        return filtro.moneda_origen === 'COP' && filtro.moneda_destino === 'USD' ? { tasa: Decimal128.fromString('3') } : null;
      } }) }) };
      throw new Error('Dependencia inesperada');
    },
  });
  assert.equal((await modulo.exports.convertirMoneda('1', 'USD', 'COP')).monto, '0.333333');
  assert.equal((await modulo.exports.convertirMoneda('0.1', 'COP', 'USD')).monto, '0.3');
  await assert.rejects(() => modulo.exports.convertirMoneda('1', 'EUR', 'JPY'), e => e.status === 422);
  assert.ok(consultas.every(c => c.fuente === 'frankfurter'));
});
