// Preloader exclusivo del ejecutor desechable; nunca se importa desde src/.
const assert = require('node:assert/strict');
let guardasActivas = false;

function instalarGuardas(mongodb, net, { uri, base, proceso }) {
  assert.match(uri, /^mongodb:\/\/127\.0\.0\.1:[1-9][0-9]*\/\?replicaSet=bylsTestRs&directConnection=true$/);
  assert.match(base, /^byls_test_byls_integration_[A-Za-z0-9_]+$/);
  assert.match(proceso, /^[0-9a-f]{24}$/);
  guardasActivas = true;
  const Original = mongodb.MongoClient;
  async function verificar(cliente) {
    const h = await cliente.db('admin').command({ hello: 1 });
    assert.equal(h.isWritablePrimary, true, 'MongoDB no es primario');
    assert.equal(h.setName, 'bylsTestRs', 'Replica set inesperado');
    assert.equal(h.topologyVersion?.processId?.toHexString(), proceso, 'Proceso MongoDB diferente del contenedor');
  }
  class ClienteAislado extends Original {
    constructor(destino, opciones) {
      assert.equal(destino, uri, 'URI distinta de la instancia desechable');
      super(destino, opciones);
    }
    async connect() {
      await super.connect();
      try { await verificar(this); }
      catch (error) { await super.close(); throw error; }
      return this;
    }
    db(nombre, opciones) {
      assert.ok(nombre === base || nombre === 'admin', 'Base distinta de la ejecución');
      return super.db(nombre, opciones);
    }
  }
  Object.defineProperty(mongodb, 'MongoClient', { value: ClienteAislado });
  const dropOriginal = mongodb.Db.prototype.dropDatabase;
  mongodb.Db.prototype.dropDatabase = async function (...args) {
    assert.equal(this.databaseName, base, 'Borrado fuera de la base exclusiva');
    await verificar(this.client);
    assert.equal((await this.listCollections({}, { nameOnly: true }).toArray()).length, 0,
      'La base debe estar vacía antes del drop inicial');
    return dropOriginal.apply(this, args);
  };

  // Todas las conexiones de Node quedan limitadas a loopback. No es un firewall
  // del anfitrión; limita estos procesos, incluidos init-db.js y servidores stub.
  const conectar = net.Socket.prototype.connect;
  net.Socket.prototype.connect = function (...args) {
    const normalizados = Array.isArray(args[0]) ? args[0] : args;
    const o = typeof normalizados[0] === 'object'
      ? normalizados[0]
      : { host: normalizados[1] };
    assert.ok(['127.0.0.1', '::1'].includes(o?.host ?? o?.hostname), 'Conexión fuera de loopback');
    return conectar.apply(this, args);
  };
  const escuchar = net.Server.prototype.listen;
  net.Server.prototype.listen = function (...args) {
    if (typeof args[0] === 'number') {
      if (typeof args[1] !== 'string') args.splice(1, 0, '127.0.0.1');
      assert.ok(['127.0.0.1', '::1'].includes(args[1]), 'Servidor fuera de loopback');
    } else {
      assert.ok(args[0] && typeof args[0] === 'object', 'Listener inesperado');
      args[0] = { ...args[0], host: args[0].host ?? '127.0.0.1' };
      assert.ok(['127.0.0.1', '::1'].includes(args[0].host), 'Servidor fuera de loopback');
    }
    return escuchar.apply(this, args);
  };
}

module.exports = { instalarGuardas, guardasActivas: () => guardasActivas };
if (process.env.BYLS_TEST_GUARD === '1') {
  instalarGuardas(require('mongodb'), require('node:net'), {
    uri: process.env.MONGODB_URI,
    base: process.env.MONGODB_DB,
    proceso: process.env.BYLS_TEST_PROCESS_ID,
  });
}
