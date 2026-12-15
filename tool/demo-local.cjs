// Demostración aislada: MongoDB efímero y la misma API Express bajo HTTPS local.
// No ejecuta pruebas destructivas ni conecta con bases configuradas en .env.
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const https = require('node:https');
const crypto = require('node:crypto');
const assert = require('node:assert/strict');

const recuperacionDemo = process.env.PASSWORD_RECOVERY_DEMO === 'true';
assert.ok(!recuperacionDemo || process.env.NODE_ENV !== 'production', 'Recuperación demo prohibida en producción');
const repo = path.resolve(__dirname, '..');
const run = fs.mkdtempSync(path.join(os.tmpdir(), 'byls-demo-'));
const name = path.basename(run).toLowerCase();
const clean = { PATH: '/usr/local/bin:/usr/bin:/bin', HOME: run };
let cid, server, database;
const docker = (...args) => execFileSync('docker', ['--host', 'unix:///var/run/docker.sock', ...args], {
  env: clean, encoding: 'utf8', timeout: 120000, stdio: ['ignore', 'pipe', 'pipe'],
}).trim();
const pause = () => new Promise(resolve => setTimeout(resolve, 1000));

async function stop() {
  if (server) await new Promise(resolve => server.close(resolve));
  if (database) await database.close();
  if (cid) {
    docker('stop', cid);
    // Docker puede devolver stop antes de completar la retirada de --rm.
    let remaining;
    for (let i = 0; i < 30; i++) {
      remaining = docker('ps', '-aq', '--no-trunc', '--filter', `id=${cid}`);
      if (!remaining) break;
      await new Promise(resolve => setTimeout(resolve, 200));
    }
    assert.equal(remaining, '', 'Contenedor sin retirar');
    cid = undefined;
  }
  console.log(`Demostración detenida. Evidencias locales: ${run}`);
}

async function main() {
  assert.ok(Number(process.versions.node.split('.')[0]) >= 26, 'Requiere Node >=26');
  assert.ok(fs.existsSync(path.join(repo, 'build/web/main.dart.js')), 'Compila primero build/web');
  // Se ignoran completamente las variables de servicios del entorno y .env.
  for (const key of Object.keys(process.env)) delete process.env[key];
  Object.assign(process.env, clean, {
    NODE_ENV: recuperacionDemo ? 'development' : 'production', PASSWORD_RECOVERY_DEMO: recuperacionDemo ? 'true' : 'false', AUTH_PROVIDER: 'mongo', REDIS_URL: '', SCHEDULER: 'off',
    MONEDA_BASE_DEFECTO: 'COP', TZ: 'America/Bogota', SCHEDULER_TZ: 'America/Bogota',
    JWT_SECRET: crypto.randomBytes(32).toString('hex'), MONGODB_DB: name.replaceAll('-', '_'),
    FRANKFURTER_API_URL: 'http://127.0.0.1:1/v2',
  });
  process.chdir(run);
  cid = docker('run', '-d', '--rm', '--name', name, '--label', `byls.demo=${name}`,
    '--publish', '127.0.0.1::27017', '--tmpfs', '/data/db:rw,nosuid,nodev',
    '--tmpfs', '/data/configdb:rw,nosuid,nodev', 'mongo:8.0',
    'mongod', '--replSet', 'bylsDemoRs', '--bind_ip_all');
  assert.match(cid, /^[0-9a-f]{64}$/);
  const inspection = docker('inspect', cid);
  fs.writeFileSync(path.join(run, 'container.json'), inspection);
  const c = JSON.parse(inspection)[0];
  assert.equal(c.Id, cid);
  assert.equal(c.Config.Image, 'mongo:8.0');
  assert.equal(c.Config.Labels['byls.demo'], name);
  assert.ok(!c.HostConfig.Binds?.length && !c.HostConfig.VolumesFrom?.length);
  assert.deepEqual(Object.keys(c.HostConfig.Tmpfs).sort(), ['/data/configdb', '/data/db']);
  assert.ok(c.Mounts.every(m => m.Type === 'tmpfs' && ['/data/db', '/data/configdb'].includes(m.Destination)));
  const mounts = docker('exec', cid, 'cat', '/proc/self/mountinfo');
  for (const target of ['/data/db', '/data/configdb']) {
    const entries = mounts.split('\n').filter(line => line.split(' ')[4] === target);
    assert.equal(entries.length, 1);
    assert.equal(entries[0].split(' - ')[1].split(' ')[0], 'tmpfs');
  }
  const ports = c.NetworkSettings.Ports['27017/tcp'];
  assert.equal(ports.length, 1);
  assert.equal(ports[0].HostIp, '127.0.0.1');
  let ready = false;
  for (let i = 0; i < 60; i++) {
    try { docker('exec', cid, 'mongosh', '--quiet', '--eval', 'quit(db.adminCommand({ping:1}).ok===1?0:1)'); ready = true; break; }
    catch { await pause(); }
  }
  assert.ok(ready, 'MongoDB no respondió');
  docker('exec', cid, 'mongosh', '--quiet', '--eval',
    'if(rs.initiate({_id:"bylsDemoRs",members:[{_id:0,host:"127.0.0.1:27017"}]}).ok!==1)quit(1)');
  ready = false;
  for (let i = 0; i < 60; i++) {
    try { docker('exec', cid, 'mongosh', '--quiet', '--eval', 'quit(db.hello().isWritablePrimary?0:1)'); ready = true; break; }
    catch { await pause(); }
  }
  assert.ok(ready, 'Replica set sin primario');
  const identity = docker('exec', cid, 'mongosh', '--quiet', '--eval', 'print(db.hello().topologyVersion.processId.toHexString())');
  process.env.MONGODB_URI = `mongodb://127.0.0.1:${ports[0].HostPort}/?replicaSet=bylsDemoRs&directConnection=true`;
  database = require(path.join(repo, 'backend/src/db'));
  const db = await database.connect();
  const hello = await db.admin().command({ hello: 1 });
  assert.equal(hello.topologyVersion.processId.toHexString(), identity);
  assert.equal(hello.setName, 'bylsDemoRs');
  assert.ok(hello.isWritablePrimary);
  assert.equal((await db.listCollections().toArray()).length, 0, 'La base debe ser nueva');
  if (recuperacionDemo) await require(path.join(repo, 'backend/src/password_recovery')).registrarAislamiento(db, {
    uri: process.env.MONGODB_URI, base: process.env.MONGODB_DB, replica: 'bylsDemoRs', proceso: identity,
  });
  execFileSync(process.execPath, [path.join(repo, 'backend/scripts/init-db.js')], { env: process.env, stdio: 'inherit' });
  await require(path.join(repo, 'backend/src/readiness')).verificarEstructura(db);
  execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '7',
    '-keyout', path.join(run, 'key.pem'), '-out', path.join(run, 'cert.pem'),
    '-subj', '/CN=localhost', '-addext', 'subjectAltName=DNS:localhost,IP:127.0.0.1'], { env: clean, stdio: 'ignore' });
  fs.chmodSync(path.join(run, 'key.pem'), 0o600);
  const express = require(path.join(repo, 'backend/node_modules/express'));
  const app = express();
  const api = require(path.join(repo, 'backend/src/app'));
  app.use((req, res, next) => /^\/(api(?:\/|$)|salud(?:\?|$))/.test(req.url) ? api(req, res) : next());
  app.use(express.static(path.join(repo, 'build/web'), { maxAge: 0 }));
  server = https.createServer({ key: fs.readFileSync(path.join(run, 'key.pem')), cert: fs.readFileSync(path.join(run, 'cert.pem')) }, app);
  await new Promise((resolve, reject) => { server.once('error', reject); server.listen(8443, '127.0.0.1', resolve); });
  fs.writeFileSync(path.join(run, 'ready.json'), JSON.stringify({ url: 'https://localhost:8443', pid: process.pid, cid, database: process.env.MONGODB_DB, processId: identity }));
  console.log(`LISTO: https://localhost:8443 — API /api, NODE_ENV=${process.env.NODE_ENV}, TLS real, datos exclusivos COP.`);
  console.log(`Certificado local autofirmado: ${run}/cert.pem. Aceptarlo solo para localhost en esta demostración.`);
  console.log(`Sin cotizaciones externas, Redis ni scheduler. Ctrl+C detiene y elimina el MongoDB efímero. Evidencias: ${run}`);
  for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, () => stop().then(() => process.exit(0)).catch(e => { console.error(e); process.exit(1); }));
}
main().catch(async error => { console.error(error); try { await stop(); } catch (e) { console.error(e); } process.exitCode = 1; });
