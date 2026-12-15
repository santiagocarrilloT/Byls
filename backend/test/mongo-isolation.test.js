// Comprueba las guardas con dobles: ninguna conexión ni operación MongoDB real.
const test = require('node:test');
const assert = require('node:assert/strict');
const { instalarGuardas } = require('./helpers/mongo-aislado.cjs');
const config = {
  uri: 'mongodb://127.0.0.1:49152/?replicaSet=bylsTestRs&directConnection=true',
  base: 'byls_test_byls_integration_unit',
  proceso: '0123456789abcdef01234567',
};

function escenario(cambios = {}) {
  const estado = { conexiones: 0, cierres: 0, borrados: 0, colecciones: [], proceso: config.proceso, primario: true };
  class Db {
    constructor(cliente, nombre) { this.client = cliente; this.databaseName = nombre; }
    async command() {
      return { isWritablePrimary: estado.primario, setName: 'bylsTestRs', topologyVersion: {
        processId: { toHexString: () => estado.proceso },
      } };
    }
    listCollections() { return { toArray: async () => estado.colecciones }; }
    async dropDatabase() { estado.borrados++; return true; }
  }
  class MongoClient {
    async connect() { estado.conexiones++; return this; }
    async close() { estado.cierres++; }
    db(nombre) { return new Db(this, nombre); }
  }
  class Socket { connect(...args) { return args; } }
  class Server { listen(...args) { return args; } }
  const mongodb = { MongoClient, Db };
  const net = { Socket, Server };
  instalarGuardas(mongodb, net, { ...config, ...cambios });
  return { mongodb, net, estado };
}

test('ejecutor: rechaza URI y base ajenas antes de conectar', () => {
  const { mongodb, estado } = escenario();
  assert.throws(() => new mongodb.MongoClient('mongodb://127.0.0.1:27017'), /URI distinta/);
  const c = new mongodb.MongoClient(config.uri);
  assert.throws(() => c.db('finanzas'), /Base distinta/);
  assert.equal(estado.conexiones, 0);
});

test('ejecutor: rechaza configuración no exclusiva', () => {
  assert.throws(() => escenario({ uri: 'mongodb+srv://example.invalid' }));
  assert.throws(() => escenario({ base: 'finanzas_test' }));
  assert.throws(() => escenario({ proceso: '' }));
});

test('ejecutor: verifica identidad y primario al conectar', async () => {
  const { mongodb, estado } = escenario();
  const c = new mongodb.MongoClient(config.uri);
  assert.equal(await c.connect(), c);
  estado.proceso = 'ffffffffffffffffffffffff';
  await assert.rejects(() => c.connect(), /Proceso MongoDB diferente/);
  assert.equal(estado.cierres, 1);
  estado.proceso = config.proceso;
  estado.primario = false;
  await assert.rejects(() => c.connect(), /no es primario/);
});

test('ejecutor: permite drop únicamente con proceso correcto y base vacía', async () => {
  const { mongodb, estado } = escenario();
  const c = new mongodb.MongoClient(config.uri);
  assert.equal(await c.db(config.base).dropDatabase(), true);
  assert.equal(estado.borrados, 1);
});

test('ejecutor: rechazos no ejecutan dropDatabase', async () => {
  const { mongodb, estado } = escenario();
  const c = new mongodb.MongoClient(config.uri);
  await assert.rejects(() => c.db('admin').dropDatabase(), /Borrado fuera/);
  estado.colecciones = [{ name: 'existente' }];
  await assert.rejects(() => c.db(config.base).dropDatabase(), /debe estar vacía/);
  estado.colecciones = [];
  estado.proceso = 'ffffffffffffffffffffffff';
  await assert.rejects(() => c.db(config.base).dropDatabase(), /Proceso MongoDB diferente/);
  assert.equal(estado.borrados, 0);
});

test('ejecutor: limita sockets a loopback, también argumentos normalizados', () => {
  const { net } = escenario();
  const s = new net.Socket();
  assert.throws(() => s.connect({ host: 'example.invalid', port: 443 }), /fuera de loopback/);
  assert.throws(() => s.connect('/var/run/otro.sock'), /fuera de loopback/);
  assert.equal(s.connect({ host: '127.0.0.1', port: 49152 })[0].host, '127.0.0.1');
  assert.ok(s.connect([{ host: '::1', port: 49152 }]));
});

test('ejecutor: listeners sin host se limitan a loopback', () => {
  const { net } = escenario();
  const s = new net.Server();
  assert.equal(s.listen(0)[1], '127.0.0.1');
  assert.equal(s.listen({ port: 0 })[0].host, '127.0.0.1');
  assert.throws(() => s.listen(0, '0.0.0.0'), /fuera de loopback/);
  assert.throws(() => s.listen({ port: 0, host: '::' }), /fuera de loopback/);
});
