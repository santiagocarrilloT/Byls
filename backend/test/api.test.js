// Exclusiva del ejecutor byls-integration-v2.sh: nunca ejecutar contra una BD existente.
process.env.AUTH_PROVIDER = 'mongo';
process.env.JWT_SECRET = 'secreto-de-prueba-'.padEnd(64, 'x');
// Sin Redis en las pruebas: la caché es opcional y solo añadiría estado entre casos.
process.env.REDIS_URL = '';
const test = require('node:test');
const assert = require('node:assert/strict');
function igualImporte(actual, esperado, mensaje) {
  assert.equal(typeof actual, 'string', 'Contrato monetario textual');
  assert.equal(actual, String(esperado), mensaje);
}
const { connect, close, getDb } = require('../src/db');
const app = require('../src/app');

let base, server, TOKEN, TOKEN_OTRO;
async function api(metodo, ruta, cuerpo, token = TOKEN, extras = {}) {
  const headers = { ...extras, 'content-type': 'application/json' };
  if (token) headers.authorization = `Bearer ${token}`;
  const r = await fetch(base + ruta, { method: metodo, headers, body: cuerpo ? JSON.stringify(cuerpo) : undefined });
  const json = await r.json();
  return { status: r.status, json };
}

// Fixtures internas: la API pública ya no acepta carga manual de tasas.
async function sembrarTasa(origen, destino, tasa) {
  const fecha = new Date();
  fecha.setUTCHours(0, 0, 0, 0);
  const filtro = { moneda_origen: origen, moneda_destino: destino, fecha };
  await getDb().collection('tasas_cambio').updateOne(filtro, {
    $set: { ...filtro, tasa: require('mongodb').Decimal128.fromString(String(tasa)), fuente: 'frankfurter' },
  }, { upsert: true });
}

test.before(async () => {
  if (process.env.BYLS_TEST_GUARD !== '1' || !require('./helpers/mongo-aislado.cjs').guardasActivas()) throw new Error('Usa exclusivamente byls-integration-v2.sh con sus guardas activas');
  await connect();
  await require('../src/password_recovery').registrarAislamiento(getDb(), {
    uri: process.env.MONGODB_URI, base: process.env.MONGODB_DB, replica: 'bylsTestRs', proceso: process.env.BYLS_TEST_PROCESS_ID,
  });
  await getDb().dropDatabase();
  const { execFileSync } = require('node:child_process');
  execFileSync(process.execPath, [require.resolve('../scripts/init-db.js')], { env: process.env, stdio: 'ignore' });
  await require('../src/readiness').verificarEstructura(getDb());
  server = app.listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}/api`;
});
test.after(async () => {
  if (server) await new Promise(resolve => server.close(resolve));
  await require('../src/cache').cerrar();
  await close();
});

test('autenticación con usuarios en MongoDB', async () => {
  const reg = await api('POST', '/auth/registro', { email: 'Ana@Correo.com', password: 'secreta1' }, null);
  assert.equal(reg.status, 201);
  assert.equal(reg.json.usuario.email, 'ana@correo.com');
  TOKEN = reg.json.token;
  assert.equal((await api('POST', '/auth/registro', { email: 'ana@correo.com', password: 'otra123' }, null)).status, 409);
  assert.equal((await api('POST', '/auth/registro', { email: 'b@c.com', password: '123' }, null)).status, 400);
  assert.equal((await api('POST', '/auth/login', { email: 'ana@correo.com', password: 'mala' }, null)).status, 401);
  const login = await api('POST', '/auth/login', { email: 'ana@correo.com', password: 'secreta1' }, null);
  assert.equal(login.status, 200);
  assert.equal((await api('GET', '/auth/yo')).json.email, 'ana@correo.com');
  assert.equal((await api('GET', '/cuentas', null, null)).status, 401, 'sin token no entra');
  assert.equal((await api('GET', '/cuentas', null, 'token-falso')).status, 401);
  const db = getDb();
  const guardado = await db.collection('usuarios').findOne({ email: 'ana@correo.com' });
  assert.ok(guardado.password_hash.startsWith('$2'), 'la contraseña se guarda cifrada');

  // Cambiar contraseña sigue requiriendo una sesión obtenida por login.
  assert.equal((await api('POST', '/auth/cambiar-password', { nueva: 'nueva123' }, login.json.token)).status, 200);
  assert.equal((await api('GET', '/cuentas', null, login.json.token)).status, 401);
  const renovada = await api('POST', '/auth/login', { email: 'ana@correo.com', password: 'nueva123' }, null);
  assert.equal(renovada.status, 200);
  TOKEN = renovada.json.token;

  TOKEN_OTRO = (await api('POST', '/auth/registro', { email: 'otro@correo.com', password: 'secreta2' }, null)).json.token;
});

test('BYLS-H02: recuperación deshabilitada, sin enumeración ni sesiones con códigos legados', async () => {
  const usuarios = getDb().collection('usuarios');
  const usuario = await usuarios.findOne({ email: 'ana@correo.com' });
  const desconocido = await api('POST', '/auth/recuperar', { email: 'inexistente@correo.com' }, null);
  assert.equal(desconocido.status, 503);
  assert.deepEqual(await api('POST', '/auth/recuperar', { email: usuario.email }, null), desconocido);
  const hashLegado = await require('bcryptjs').hash('123456', 4);
  try {
    // Vigente, vencido y consumido: ninguno puede activar el flujo antiguo.
    for (const expira of [new Date(Date.now() + 60000), new Date(0), null]) {
      await usuarios.updateOne({ _id: usuario._id }, { $set: {
        codigo_recuperacion_hash: expira ? hashLegado : null,
        codigo_recuperacion_expira: expira,
      } });
      const antes = await usuarios.findOne({ _id: usuario._id });
      assert.deepEqual(await api('POST', '/auth/recuperar', { email: usuario.email }, null), desconocido);
      for (const codigo of ['incorrecto', '123456', '', null]) {
        assert.deepEqual(await api('POST', '/auth/verificar-codigo', { email: usuario.email, codigo }, null), desconocido);
      }
      // Reutilización, más de cinco intentos y verificaciones simultáneas.
      const respuestas = await Promise.all(Array.from({ length: 10 }, () =>
        api('POST', '/auth/verificar-codigo', { email: usuario.email, codigo: '123456' }, null)));
      for (const r of respuestas) assert.deepEqual(r, desconocido);
      assert.deepEqual(await usuarios.findOne({ _id: usuario._id }), antes);
    }
    assert.deepEqual(await api('POST', '/auth/verificar-codigo', { email: 'inexistente@correo.com', codigo: '123456' }, null), desconocido);
    assert.equal((await api('GET', '/cuentas', null, '123456')).status, 401);
    assert.equal((await api('POST', '/auth/cambiar-password', { nueva: 'no-aplicada' }, '123456')).status, 401);
    assert.equal((await usuarios.findOne({ _id: usuario._id })).password_hash, usuario.password_hash);
    assert.equal((await api('POST', '/auth/login', { email: usuario.email, password: 'nueva123' }, null)).status, 200);
  } finally {
    await usuarios.updateOne({ _id: usuario._id }, { $set: {
      codigo_recuperacion_hash: usuario.codigo_recuperacion_hash,
      codigo_recuperacion_expira: usuario.codigo_recuperacion_expira,
    } });
  }
});

test('BYLS-C01: la carga global está prohibida y los rechazos no alteran MongoDB', async () => {
  const tasas = getDb().collection('tasas_cambio');
  // Par independiente de las fixtures USD/COP de los otros flujos financieros.
  await sembrarTasa('CAD', 'COP', '4000');
  const antes = await tasas.find({}).sort({ _id: 1 }).toArray();
  const cuerpo = { moneda_origen: 'CAD', moneda_destino: 'COP', tasa: 1, fecha: '2099-01-01', fuente: 'manual', role: 'admin' };
  const intentos = [
    { token: null, status: 401 },
    { token: 'token-invalido', status: 401 },
    { token: TOKEN, status: 403 },
    { token: TOKEN_OTRO, status: 403 },
  ];
  for (const { token, status } of intentos) {
    const r = await api('POST', '/tasas-cambio', cuerpo, token, { 'x-role': 'admin', 'x-user-id': 'admin' });
    assert.equal(r.status, status);
    assert.deepEqual(await tasas.find({}).sort({ _id: 1 }).toArray(), antes);
  }
  // La autorización precede a cualquier validación del cuerpo o escritura.
  assert.equal((await api('POST', '/tasas-cambio', {}, TOKEN)).status, 403);
  assert.deepEqual(await tasas.find({}).sort({ _id: 1 }).toArray(), antes);
  assert.equal((await api('GET', '/tasas-cambio', null, null)).status, 401);
  const consulta = await api('GET', '/tasas-cambio?moneda_origen=CAD&moneda_destino=COP');
  assert.equal(consulta.status, 200);
  igualImporte(consulta.json.tasa, 4000);
  assert.equal((await api('GET', '/tasas-cambio')).status, 200);
  const { tasaCambio, montoBase } = require('../src/movimientos');
  assert.equal(await tasaCambio('CAD', 'COP'), '4000');
  assert.equal(await tasaCambio('COP', 'CAD'), '0.00025');
  const convertido = await montoBase('byls-c01-test', '2', 'CAD');
  assert.equal(Number(convertido.monto_base.toString()), 8000);
  assert.deepEqual(await tasas.find({}).sort({ _id: 1 }).toArray(), antes);
});

test('flujo completo: cuentas, movimientos, transferencias, reportes y presupuestos', async () => {
  const a = (await api('POST', '/cuentas', { nombre_cuenta: 'Bancolombia', saldo: 1000000, moneda: 'COP', icono_cuenta: 'bank' })).json;
  const b = (await api('POST', '/cuentas', { nombre_cuenta: 'Nequi', saldo: 0, moneda: 'COP', tipo_cuenta: 'billetera' })).json;
  igualImporte(a.saldo, 1000000);

  const g = await api('POST', '/transacciones', { cuenta_id: a._id, tipo: 'Gasto', monto: 50000, descripcion: 'Almuerzo', nombre_categoria: 'Alimentación', fecha: new Date().toISOString() });
  assert.equal(g.status, 201);
  assert.equal(g.json.categoria.nombre_categoria, 'Alimentación');
  assert.ok(g.json.categoria.id, 'la categoría del sistema se resolvió por nombre');
  await api('POST', '/transacciones', { cuenta_id: a._id, tipo: 'ingreso', monto: 200000, nombre_categoria: 'Salario' });
  igualImporte((await api('GET', `/cuentas/${a._id}/saldo`)).json.saldo, 1150000);

  // editar: 50.000 -> 80.000 y pasarlo a la otra cuenta
  await api('PUT', `/transacciones/${g.json._id}`, { monto: 80000, cuenta_id: b._id });
  igualImporte((await api('GET', `/cuentas/${a._id}/saldo`)).json.saldo, 1200000);
  igualImporte((await api('GET', `/cuentas/${b._id}/saldo`)).json.saldo, -80000);

  // idempotencia offline
  const o1 = await api('POST', '/transacciones', { cuenta_id: a._id, tipo: 'gasto', monto: 3000, id_local: 'tel-1', nombre_categoria: 'Alimentación' });
  const o2 = await api('POST', '/transacciones', { cuenta_id: a._id, tipo: 'gasto', monto: 3000, id_local: 'tel-1', nombre_categoria: 'Alimentación' });
  assert.equal(o1.status, 201); assert.equal(o2.status, 200); assert.equal(o1.json._id, o2.json._id);
  // varias sin id_local no chocan con el índice único
  await api('POST', '/transacciones', { cuenta_id: a._id, tipo: 'gasto', monto: 4000, nombre_categoria: 'Alimentación' });
  await api('POST', '/transacciones', { cuenta_id: a._id, tipo: 'gasto', monto: 5000, nombre_categoria: 'Alimentación' });

  // transferencia
  const t = await api('POST', '/transferencias', { cuenta_origen_id: a._id, cuenta_destino_id: b._id, monto: 100000, descripcion: 'Paso a Nequi' });
  assert.equal(t.status, 201);
  igualImporte((await api('GET', `/cuentas/${a._id}/saldo`)).json.saldo, 1200000 - 3000 - 4000 - 5000 - 100000);
  igualImporte((await api('GET', `/cuentas/${b._id}/saldo`)).json.saldo, 20000);
  assert.equal((await api('GET', `/transacciones?cuenta_id=${a._id}`)).json.length, 4, 'por defecto no lista las transferencias');
  assert.equal((await api('GET', `/transferencias?cuenta_origen_id=${a._id}&periodo=Mes`)).json.length, 1);

  // reportes
  const resumen = (await api('GET', '/reportes/resumen?periodo=Año')).json;
  igualImporte(resumen.gastos, 92000); igualImporte(resumen.ingresos, 200000);
  const saldo = (await api('GET', '/reportes/saldo-diario')).json;
  assert.deepEqual(saldo, [], 'no presentar snapshots históricos no verificables');
  const hormiga = (await api('GET', '/reportes/gastos-hormiga?periodo=Año')).json;
  igualImporte(hormiga.total_acumulado, 12000);
  const top = (await api('GET', '/reportes/categorias?periodo=Año')).json;
  assert.equal(top[0].nombre_categoria, 'Alimentación');

  // presupuesto + notificación
  const cats = (await api('GET', '/categorias?tipo=gasto')).json;
  const alim = cats.find((c) => c.nombre_categoria === 'Alimentación');
  const hoy = new Date();
  const p = await api('POST', '/presupuestos', { nombre: 'Mes', tipo_periodo: 'mensual', periodo_inicio: new Date(hoy.getFullYear(), hoy.getMonth(), 1), periodo_fin: new Date(hoy.getFullYear(), hoy.getMonth() + 1, 0, 23, 59), ingreso_periodo: 500000, categorias: [{ categoria_id: alim._id, limite: 90000 }] });
  assert.equal(p.status, 201);
  igualImporte(p.json.categorias[0].gastado, 92000);
  assert.equal(p.json.categorias[0].estado, 'excedido');
  igualImporte(p.json.disponible_para_gastar, 408000);
  const n = (await api('GET', '/notificaciones?leida=false')).json;
  assert.equal(n.length, 1); assert.equal(n[0].tipo, 'excedido');

  // aislamiento entre usuarios (RF-04)
  assert.equal((await api('GET', `/cuentas/${a._id}`, null, TOKEN_OTRO)).status, 404);
  assert.equal((await api('GET', '/cuentas', null, TOKEN_OTRO)).json.length, 0);

  // borrar transferencia y cuenta
  await api('DELETE', `/transferencias/${t.json._id}`);
  igualImporte((await api('GET', `/cuentas/${b._id}/saldo`)).json.saldo, -80000);
  const del = await api('DELETE', `/cuentas/${b._id}`);
  assert.equal(del.json.transacciones_borradas, 1);

  // categorías propias
  const c = await api('POST', '/categorias', { nombre_categoria: 'Gym', tipo_categoria: 'Gasto', icono_categoria: 'fitness_center', color_categoria: '0xFF00BFA5' });
  assert.equal(c.status, 201);
  assert.equal((await api('GET', '/categorias?solo_usuario=true')).json.length, 1);
  assert.equal((await api('DELETE', `/categorias/${alim._id}`)).status, 404, 'no se borran las del sistema');

  // conversión de divisa
  assert.equal((await api('POST', '/cuentas/convertir-divisa', { moneda: 'USD', tasa: '0.00025' })).status, 409);
  const cuentaUsd = (await api('GET', `/cuentas/${a._id}`)).json;
  assert.equal(cuentaUsd.moneda, 'COP');
  igualImporte(cuentaUsd.saldo, 1188000); // la transferencia borrada devolvió los 100.000

  // validación de entrada
  assert.equal((await api('POST', '/transacciones', { cuenta_id: a._id, tipo: 'regalo', monto: 1 })).status, 400);
  assert.equal((await api('POST', '/transacciones', { cuenta_id: 'abc', tipo: 'gasto', monto: 1 })).status, 400);
});

test('pagos automáticos, recordatorios y saldos diarios', async () => {
  const { ejecutarPagosVencidos, generarSaldosDiarios } = require('../src/scheduler');
  const db = getDb();

  // ---------------- recordatorios ----------------
  assert.equal((await api('POST', '/recordatorios', { titulo: 'Pagar luz' })).status, 400, 'falta la fecha');
  assert.equal((await api('POST', '/recordatorios', { fecha_recordatorio: new Date().toISOString() })).status, 400, 'falta el título');
  const rec = await api('POST', '/recordatorios', { titulo: 'Pagar luz', fecha_recordatorio: '2026-12-20T10:00:00Z' });
  assert.equal(rec.status, 201);
  assert.equal(rec.json.activo, true);
  assert.equal(rec.json.descripcion, '');
  assert.equal((await api('GET', '/recordatorios?activo=true')).json.length, 1);
  assert.equal((await api('PATCH', `/recordatorios/${rec.json._id}/activo`, { activo: 'no' })).status, 400);
  assert.equal((await api('PATCH', `/recordatorios/${rec.json._id}/activo`, { activo: false })).json.activo, false);
  assert.equal((await api('GET', '/recordatorios?activo=false')).json.length, 1);
  assert.equal((await api('PUT', `/recordatorios/${rec.json._id}`, { titulo: 'Pagar luz y agua' })).json.titulo, 'Pagar luz y agua');
  assert.equal((await api('GET', `/recordatorios/${rec.json._id}`, null, TOKEN_OTRO)).status, 404, 'aislamiento entre usuarios');
  assert.equal((await api('DELETE', `/recordatorios/${rec.json._id}`)).status, 200);
  assert.equal((await api('GET', `/recordatorios/${rec.json._id}`)).status, 404);

  // ---------------- pagos automáticos: CRUD ----------------
  const cuenta = (await api('POST', '/cuentas', { nombre_cuenta: 'Pagos', saldo: 100000, moneda: 'COP' })).json;
  assert.equal((await api('POST', '/pagos-automaticos', { cuenta_id: cuenta._id, nombre: 'X', tipo: 'gasto', monto: 0 })).status, 400);
  assert.equal((await api('POST', '/pagos-automaticos', { cuenta_id: cuenta._id, nombre: 'X', tipo: 'gasto', monto: 10, frecuencia: 'cada rato' })).status, 400);
  assert.equal((await api('POST', '/pagos-automaticos', { cuenta_id: '64b000000000000000000000', nombre: 'X', tipo: 'gasto', monto: 10 })).status, 404, 'cuenta ajena');

  const hoy = new Date();
  const inicioMes = new Date(Date.UTC(hoy.getUTCFullYear(), hoy.getUTCMonth(), 1));
  const pago = await api('POST', '/pagos-automaticos', {
    cuenta_id: cuenta._id,
    nombre: 'Arriendo',
    tipo: 'gasto',
    monto: 50000,
    nombre_categoria: 'Renta',
    frecuencia: 'mensual',
    fecha_inicio: inicioMes.toISOString(),
  });
  assert.equal(pago.status, 201);
  assert.equal(pago.json.moneda, 'COP', 'la moneda sale de la cuenta');
  assert.equal(pago.json.categoria.nombre_categoria, 'Renta');
  assert.equal(pago.json.activa, true);
  assert.equal(pago.json.ultima_ejecucion, null);
  assert.equal(pago.json.proxima_fecha, inicioMes.toISOString());

  assert.equal((await api('GET', `/pagos-automaticos/${pago.json._id}`, null, TOKEN_OTRO)).status, 404, 'aislamiento entre usuarios');
  assert.equal((await api('GET', '/pagos-automaticos', null, TOKEN_OTRO)).json.length, 0);

  // Ejecución manual: crea la transacción con pago_automatico_id e id_local determinista.
  const ejecutado = await api('POST', `/pagos-automaticos/${pago.json._id}/ejecutar`);
  assert.equal(ejecutado.status, 201);
  assert.equal(ejecutado.json.pago_automatico_id, pago.json._id);
  const idLocal = `auto-${pago.json._id}-${inicioMes.toISOString().slice(0, 10)}`;
  assert.equal(ejecutado.json.id_local, idLocal);
  igualImporte((await api('GET', `/cuentas/${cuenta._id}/saldo`)).json.saldo, 50000);

  const reprogramado = (await api('GET', `/pagos-automaticos/${pago.json._id}`)).json;
  assert.equal(reprogramado.ultima_ejecucion, inicioMes.toISOString());
  assert.ok(new Date(reprogramado.proxima_fecha) > new Date(reprogramado.fecha_inicio), 'avanza a la siguiente ocurrencia');
  assert.equal(reprogramado.activa, true);

  // ---------------- scheduler: vencido, reintento y catch-up ----------------
  const ayer = new Date(Date.now() - 24 * 60 * 60 * 1000);
  const unico = (await api('POST', '/pagos-automaticos', {
    cuenta_id: cuenta._id,
    nombre: 'Café',
    tipo: 'gasto',
    monto: 5000,
    nombre_categoria: 'Alimentación',
    frecuencia: 'unica',
    fecha_inicio: ayer.toISOString(),
  })).json;

  const r1 = await ejecutarPagosVencidos();
  assert.ok(r1.ejecutados >= 1, 'ejecuta el pago de una sola vez vencido');
  const unicoDespues = (await api('GET', `/pagos-automaticos/${unico._id}`)).json;
  assert.equal(unicoDespues.activa, false);
  assert.equal(unicoDespues.proxima_fecha, null);
  igualImporte((await api('GET', `/cuentas/${cuenta._id}/saldo`)).json.saldo, 45000);

  // reintento: ya no hay nada vencido y el saldo no cambia
  const r2 = await ejecutarPagosVencidos();
  assert.equal(r2.ejecutados, 0);
  igualImporte((await api('GET', `/cuentas/${cuenta._id}/saldo`)).json.saldo, 45000);

  // replay de una ocurrencia ya aplicada: el id_local evita duplicar el saldo
  const replay = (await api('POST', '/pagos-automaticos', {
    cuenta_id: cuenta._id,
    nombre: 'Gimnasio',
    tipo: 'gasto',
    monto: 20000,
    nombre_categoria: 'Salud',
    frecuencia: 'unica',
    fecha_inicio: ayer.toISOString(),
  })).json;
  const idReplay = `auto-${replay._id}-${ayer.toISOString().slice(0, 10)}`;
  await api('POST', '/transacciones', { cuenta_id: cuenta._id, tipo: 'gasto', monto: 20000, id_local: idReplay, nombre_categoria: 'Salud' });
  const r3 = await ejecutarPagosVencidos();
  assert.equal(r3.repetidos, 1, 'encuentra la ocurrencia ya aplicada');
  assert.equal((await api('GET', `/pagos-automaticos/${replay._id}`)).json.activa, false, 'igualmente avanza/cierra el pago');

  // catch-up: 3 días atrasado + hoy = 4 ocurrencias
  const diario = (await api('POST', '/pagos-automaticos', {
    cuenta_id: cuenta._id,
    nombre: 'Transporte',
    tipo: 'gasto',
    monto: 1000,
    nombre_categoria: 'Transporte',
    frecuencia: 'diaria',
    fecha_inicio: new Date(Date.now() - 3 * 24 * 60 * 60 * 1000 - 60000).toISOString(),
  })).json;
  const saldoAntes = (await api('GET', `/cuentas/${cuenta._id}/saldo`)).json.saldo;
  await ejecutarPagosVencidos();
  const saldoDespues = (await api('GET', `/cuentas/${cuenta._id}/saldo`)).json.saldo;
  assert.equal(saldoAntes - saldoDespues, 4000, 'una transacción por cada día atrasado');
  const generadas = await db.collection('transacciones').find({ pago_automatico_id: new (require('mongodb').ObjectId)(diario._id) }).toArray();
  assert.equal(generadas.length, 4);
  assert.equal(new Set(generadas.map((t) => t.id_local)).size, 4, 'cada ocurrencia tiene su propio id_local');

  // ---------------- saldos diarios ----------------
  const uid = pago.json.uid;
  await db.collection('saldos_diarios').deleteMany({ uid }); // el flujo anterior ya hizo backfill
  await generarSaldosDiarios();
  await generarSaldosDiarios(); // el índice único evita duplicar el día
  const snapshots = await db.collection('saldos_diarios').find({ uid }).toArray();
  assert.equal(snapshots.length, 1);
  assert.equal(snapshots[0].moneda, 'COP');
  const totalCuentas = (await api('GET', '/cuentas')).json.reduce((a, c) => require('../src/money').serializar(require('../src/money').sumar(a, c.saldo)), '0');
  assert.equal(snapshots[0].saldo_total.toString(), totalCuentas);

  // Si el historial no está completo, el reporte calcula con la aggregation y
  // hace backfill de los días que falten.
  await db.collection('saldos_diarios').deleteMany({ uid });
  const saldoDiario = (await api('GET', '/reportes/saldo-diario')).json;
  assert.deepEqual(saldoDiario, []);
  const rellenados = await db.collection('saldos_diarios').countDocuments({ uid });
  assert.equal(rellenados, saldoDiario.length, 'rellena los días calculados');

  // Con el historial completo, el reporte responde desde la colección.
  const { Decimal128 } = require('mongodb');
  await generarSaldosDiarios();
  const ultimo = await db.collection('saldos_diarios').find({ uid }).sort({ fecha: -1 }).limit(1).next();
  await db.collection('saldos_diarios').updateOne({ uid, fecha: ultimo.fecha }, { $set: { saldo_total: Decimal128.fromString('123456') } });
  const desdeColeccion = (await api('GET', '/reportes/saldo-diario')).json;
  assert.deepEqual(desdeColeccion, [], 'un snapshot manipulado no se publica como histórico confiable');

  // ---------------- efectos en cuentas ----------------
  const conversion = await api('POST', '/cuentas/convertir-divisa', { moneda: 'USD', tasa: '0.5' });
  assert.equal(conversion.status, 409);
  const pagoUsd = (await api('GET', `/pagos-automaticos/${pago.json._id}`)).json;
  assert.equal(pagoUsd.moneda, 'COP');
  igualImporte(pagoUsd.monto, 50000);

  const borrada = await api('DELETE', `/cuentas/${cuenta._id}`);
  assert.ok(borrada.json.pagos_automaticos_borrados >= 1);
  assert.equal((await api('GET', '/pagos-automaticos')).json.length, 0);
});

test('reportes por cuenta, filtro cuenta_id e idempotencia de cuentas/categorías/transferencias', async () => {
  const token = (await api('POST', '/auth/registro', { email: 'fase3@correo.com', password: 'secreta3' }, null)).json.token;
  const a = (await api('POST', '/cuentas', { nombre_cuenta: 'Efectivo', saldo: 500000, moneda: 'COP', tipo_cuenta: 'efectivo' }, token)).json;
  const b = (await api('POST', '/cuentas', { nombre_cuenta: 'Banco', saldo: 100000, moneda: 'COP' }, token)).json;

  await api('POST', '/transacciones', { cuenta_id: a._id, tipo: 'gasto', monto: 30000, nombre_categoria: 'Alimentación' }, token);
  await api('POST', '/transacciones', { cuenta_id: a._id, tipo: 'ingreso', monto: 100000, nombre_categoria: 'Salario' }, token);
  await api('POST', '/transacciones', { cuenta_id: b._id, tipo: 'gasto', monto: 20000, nombre_categoria: 'Transporte' }, token);

  // transferencia idempotente: el reintento no duplica ni vuelve a mover saldos
  const tr = await api('POST', '/transferencias', { cuenta_origen_id: a._id, cuenta_destino_id: b._id, monto: 50000, id_local: 'tr-1' }, token);
  assert.equal(tr.status, 201);
  const trRep = await api('POST', '/transferencias', { cuenta_origen_id: a._id, cuenta_destino_id: b._id, monto: 50000, id_local: 'tr-1' }, token);
  assert.equal(trRep.status, 200);
  assert.equal(trRep.json._id, tr.json._id);
  assert.equal((await api('GET', `/transferencias?cuenta_id=${a._id}`, null, token)).json.length, 1, 'el reintento no duplica la transferencia');
  assert.equal(await getDb().collection('transacciones').countDocuments({ uid: tr.json.uid, tipo: 'transferencia' }), 2);
  igualImporte((await api('GET', `/cuentas/${a._id}/saldo`, null, token)).json.saldo, 500000 - 30000 + 100000 - 50000, 'el reintento no vuelve a mover el saldo');

  // ?cuenta_id= real en resumen y categorias
  const resumenA = (await api('GET', `/reportes/resumen?periodo=Año&cuenta_id=${a._id}`, null, token)).json;
  igualImporte(resumenA.ingresos, 100000);
  igualImporte(resumenA.gastos, 30000);
  igualImporte(resumenA.balance, 70000);
  assert.equal(resumenA.cantidad, 2);
  const resumenTodos = (await api('GET', '/reportes/resumen?periodo=Año', null, token)).json;
  igualImporte(resumenTodos.gastos, 50000);
  assert.equal(resumenTodos.cantidad, 3, 'las transferencias no cuentan como movimiento');

  const catA = (await api('GET', `/reportes/categorias?periodo=Año&cuenta_id=${a._id}`, null, token)).json;
  assert.equal(catA.length, 1);
  assert.equal(catA[0].nombre_categoria, 'Alimentación');
  igualImporte(catA[0].total, 30000);
  assert.equal((await api('GET', '/reportes/resumen?cuenta_id=abc', null, token)).status, 400);
  assert.equal((await api('GET', '/reportes/por-cuenta?periodo=Año', null, TOKEN_OTRO)).json.length, 0, 'aislamiento entre usuarios');

  // pastel por cuenta (RF-24)
  const porCuenta = (await api('GET', '/reportes/por-cuenta?periodo=Año', null, token)).json;
  assert.equal(porCuenta.length, 2);
  assert.equal(porCuenta[0].cuenta_id, a._id, 'ordena por gastos desc');
  assert.equal(porCuenta[0].nombre_cuenta, 'Efectivo');
  igualImporte(porCuenta[0].ingresos, 100000);
  igualImporte(porCuenta[0].gastos, 30000);
  igualImporte(porCuenta[0].balance, 70000);
  assert.equal(porCuenta[0].cantidad, 2);
  assert.equal(porCuenta[0].moneda_base, 'COP');
  assert.equal(porCuenta[1].cuenta_id, b._id);
  igualImporte(porCuenta[1].gastos, 20000);
  assert.equal(porCuenta[1].cantidad, 1);
  const soloB = (await api('GET', `/reportes/por-cuenta?periodo=Año&cuenta_id=${b._id}`, null, token)).json;
  assert.equal(soloB.length, 1);
  assert.equal(soloB[0].cuenta_id, b._id);

  // idempotencia de cuentas
  const c1 = await api('POST', '/cuentas', { nombre_cuenta: 'Ahorro', saldo: 0, moneda: 'COP', id_local: 'cuenta-1' }, token);
  assert.equal(c1.status, 201);
  const c2 = await api('POST', '/cuentas', { nombre_cuenta: 'Ahorro', saldo: 0, moneda: 'COP', id_local: 'cuenta-1' }, token);
  assert.equal(c2.status, 200);
  assert.equal(c2.json._id, c1.json._id);
  // sin id_local no chocan con el índice único parcial
  await api('POST', '/cuentas', { nombre_cuenta: 'Sin id 1', saldo: 0, moneda: 'COP' }, token);
  await api('POST', '/cuentas', { nombre_cuenta: 'Sin id 2', saldo: 0, moneda: 'COP' }, token);
  assert.equal((await api('GET', '/cuentas', null, token)).json.length, 5, 'a, b, Ahorro y dos sin id_local');
  // el mismo id_local de otro usuario crea un documento distinto (scope por uid)
  const otro = await api('POST', '/cuentas', { nombre_cuenta: 'Otra', saldo: 0, moneda: 'COP', id_local: 'cuenta-1' }, TOKEN_OTRO);
  assert.equal(otro.status, 201);
  assert.notEqual(otro.json._id, c1.json._id);

  // idempotencia de categorías
  const cat1 = await api('POST', '/categorias', { nombre_categoria: 'Gym', tipo_categoria: 'gasto', id_local: 'cat-1' }, token);
  assert.equal(cat1.status, 201);
  const cat2 = await api('POST', '/categorias', { nombre_categoria: 'Gym', tipo_categoria: 'gasto', id_local: 'cat-1' }, token);
  assert.equal(cat2.status, 200);
  assert.equal(cat2.json._id, cat1.json._id);
  assert.equal((await api('GET', '/categorias?solo_usuario=true', null, token)).json.length, 1, 'el reintento no duplica la categoría');
});

test('tasas de cambio: consulta externa (Frankfurter), upsert y respaldo con la última tasa', async () => {
  const http = require('node:http');
  const peticiones = [];
  let respuestaInvalida;
  // Stub local: cotiza USD->COP y permite ensayar respuestas inválidas para NZD->CHF.
  const stub = http.createServer((req, res) => {
    peticiones.push(req.url);
    res.setHeader('content-type', 'application/json');
    if (req.url === '/v2/rate/USD/COP') {
      res.end(JSON.stringify({ date: '2026-01-01', base: 'USD', quote: 'COP', rate: 4000 }));
    } else if (req.url === '/v2/rate/NZD/CHF') {
      res.end(JSON.stringify(respuestaInvalida));
    } else {
      res.statusCode = 404;
      res.end(JSON.stringify({ message: 'not found' }));
    }
  });
  await new Promise((ok) => stub.listen(0, '127.0.0.1', ok));
  process.env.FRANKFURTER_API_URL = `http://127.0.0.1:${stub.address().port}/v2`;
  try {
    const r1 = await api('GET', '/tasas-cambio?moneda_origen=USD&moneda_destino=COP&actualizar=true');
    assert.equal(r1.status, 200);
    igualImporte(r1.json.tasa, 4000);
    assert.equal(r1.json.fuente, 'frankfurter');
    assert.match(peticiones[0], /\/v2\/rate\/USD\/COP$/);
    const filtro = { moneda_origen: 'USD', moneda_destino: 'COP' };
    assert.equal(await getDb().collection('tasas_cambio').countDocuments(filtro), 1);

    // segundo llamado: hace upsert de la tasa del día, no duplica
    const r2 = await api('GET', '/tasas-cambio?moneda_origen=USD&moneda_destino=COP&actualizar=true');
    assert.equal(r2.status, 200);
    assert.equal(await getDb().collection('tasas_cambio').countDocuments(filtro), 1);
    const manipulada = await api('GET', '/tasas-cambio?moneda_origen=USD&moneda_destino=COP&actualizar=true&tasa=1&fuente=manual&fecha=2099-01-01');
    assert.equal(manipulada.status, 200);
    igualImporte(manipulada.json.tasa, 4000, 'la tasa solo procede del proveedor');
    assert.equal(manipulada.json.fuente, 'frankfurter');
    assert.notEqual(manipulada.json.fecha.slice(0, 10), '2099-01-01');

    // sin actualizar: lee la tasa guardada
    igualImporte((await api('GET', '/tasas-cambio?moneda_origen=USD&moneda_destino=COP')).json.tasa, 4000);

    // mismo par: identidad, sin llamar a la API externa
    const antes = peticiones.length;
    const identidad = await api('GET', '/tasas-cambio?moneda_origen=USD&moneda_destino=USD&actualizar=true');
    igualImporte(identidad.json.tasa, 1);
    assert.equal(peticiones.length, antes);

    // la API no cotiza el par y no hay tasa previa -> 502
    assert.equal((await api('GET', '/tasas-cambio?moneda_origen=EUR&moneda_destino=JPY&actualizar=true')).status, 502);

    // con una tasa previa, si la API falla se devuelve la última guardada
    await sembrarTasa('EUR', 'JPY', 160);
    const datosAntes = await getDb().collection('tasas_cambio').find({}).sort({ _id: 1 }).toArray();
    for (const query of [
      '?moneda_origen=USD', '?moneda_destino=COP', '?moneda_origen=&moneda_destino=COP',
      '?moneda_origen=US&moneda_destino=COP', '?moneda_origen=USD&moneda_destino=123',
      '?moneda_origen=USD&moneda_origen=EUR&moneda_destino=COP', '?actualizar=si',
    ]) {
      assert.equal((await api('GET', `/tasas-cambio${query}`)).status, 400, query);
    }
    const valida = { date: '2026-01-01', base: 'NZD', quote: 'CHF', rate: 0.5 };
    for (const respuesta of [
      null, {}, { ...valida, rate: 0 }, { ...valida, rate: -1 },
      { ...valida, rate: 'Infinity' }, { ...valida, rate: 'NaN' },
      { ...valida, rate: '0.5' }, { ...valida, rate: true },
      { ...valida, rate: null },
      { ...valida, base: 'USD' }, { ...valida, quote: 'EUR' },
      { ...valida, date: 'invalida' }, { ...valida, date: '2026-02-30' },
      { ...valida, date: null },
    ]) {
      respuestaInvalida = respuesta;
      assert.equal((await api('GET', '/tasas-cambio?moneda_origen=NZD&moneda_destino=CHF&actualizar=true')).status, 502);
      assert.deepEqual(await getDb().collection('tasas_cambio').find({}).sort({ _id: 1 }).toArray(), datosAntes);
    }
    process.env.FRANKFURTER_API_URL = 'http://127.0.0.1:1/v2';
    const stale = await api('GET', '/tasas-cambio?moneda_origen=EUR&moneda_destino=JPY&actualizar=true');
    assert.equal(stale.status, 200);
    igualImporte(stale.json.tasa, 160);
    assert.equal((await api('GET', '/tasas-cambio?moneda_origen=GBP&moneda_destino=CHF&actualizar=true')).status, 502);
    assert.equal((await api('GET', '/tasas-cambio?actualizar=true')).status, 400);
  } finally {
    await new Promise((ok) => stub.close(ok));
    delete process.env.FRANKFURTER_API_URL;
  }
});

test('presupuestos: consulta, evaluación, notificación única y evolución', async () => {
  const token = (await api('POST', '/auth/registro', { email: 'presu@correo.com', password: 'secreta4' }, null)).json.token;
  const cuenta = (await api('POST', '/cuentas', { nombre_cuenta: 'Cuenta P', saldo: 1000000, moneda: 'COP' }, token)).json;
  const cats = (await api('GET', '/categorias?tipo=gasto', null, token)).json;
  const alim = cats.find((c) => c.nombre_categoria === 'Alimentación');
  await api('POST', '/transacciones', { cuenta_id: cuenta._id, tipo: 'gasto', monto: 30000, nombre_categoria: 'Alimentación' }, token);

  const hoy = new Date();
  const p = (await api('POST', '/presupuestos', {
    nombre: 'Mes',
    tipo_periodo: 'mensual',
    periodo_inicio: new Date(hoy.getFullYear(), hoy.getMonth(), 1),
    periodo_fin: new Date(hoy.getFullYear(), hoy.getMonth() + 1, 0, 23, 59),
    ingreso_periodo: 500000,
    categorias: [{ categoria_id: alim._id, limite: 30000 }],
  }, token)).json;
  igualImporte(p.categorias[0].gastado, 30000);
  assert.equal(p.categorias[0].estado, 'al_limite');
  igualImporte(p.disponible_para_gastar, 470000);
  assert.equal((await api('GET', '/presupuestos?vigentes=true', null, token)).json.length, 1);
  assert.equal((await api('GET', `/presupuestos/${p._id}`, null, token)).json.nombre, 'Mes');
  assert.equal((await api('GET', `/presupuestos/${p._id}`, null, TOKEN_OTRO)).status, 404, 'aislamiento entre usuarios');

  const updated = (await api('PUT', `/presupuestos/${p._id}`, { ingreso_periodo: 600000, categorias: [{ categoria_id: alim._id, limite: 50000 }] }, token)).json;
  assert.equal(updated.categorias[0].estado, 'cumplido');
  igualImporte(updated.disponible_para_gastar, 570000);

  // volver a al_limite no duplica la notificación ya creada
  await api('PUT', `/presupuestos/${p._id}`, { categorias: [{ categoria_id: alim._id, limite: 30000 }] }, token);
  await api('POST', `/presupuestos/${p._id}/evaluar`, null, token);
  const notis = (await api('GET', '/notificaciones?leida=false', null, token)).json;
  assert.equal(notis.length, 1);
  assert.equal(notis[0].tipo, 'al_limite');

  const evolucion = (await api('GET', '/reportes/evolucion-presupuestal', null, token)).json;
  assert.equal(evolucion.length, 1);
  igualImporte(evolucion[0].gastado, 30000);
  igualImporte(evolucion[0].limite_total, 30000);
  assert.equal(evolucion[0].categorias_excedidas, 0);
  assert.ok(['mejora', 'desmejora', 'igual'].includes(evolucion[0].tendencia));

  assert.equal((await api('DELETE', `/presupuestos/${p._id}`, null, token)).status, 200);
  assert.equal((await api('GET', `/presupuestos/${p._id}`, null, token)).status, 404);
});

test('convertir-divisa: rechaza la conversión masiva sin alterar cuentas', async () => {
  const antes = (await api('GET', '/cuentas')).json;
  const r = await api('POST', '/cuentas/convertir-divisa', { moneda: 'USD', tasa: '0.001' });
  assert.equal(r.status, 409);
  assert.deepEqual((await api('GET', '/cuentas')).json, antes);
});


test('importes textuales exactos, reversión y ausencia de tasa sin mutaciones', async () => {
  const cuenta = await api('POST', '/cuentas', { nombre_cuenta: 'Exacta', saldo: '9007199254740993', moneda: 'COP', id_local: 'exacta-cuenta' });
  assert.equal(cuenta.status, 201);
  igualImporte(cuenta.json.saldo, '9007199254740993');
  assert.equal((await api('PUT', `/cuentas/${cuenta.json._id}`, { nombre_cuenta: 'Renombrada' })).status, 200);
  igualImporte((await api('GET', `/cuentas/${cuenta.json._id}/saldo`)).json.saldo, '9007199254740993');
  const movimiento = await api('POST', '/transacciones', { cuenta_id: cuenta.json._id, tipo: 'ingreso', monto: '0.1', id_local: 'exacta-ingreso' });
  assert.equal(movimiento.status, 201);
  igualImporte((await api('GET', `/cuentas/${cuenta.json._id}/saldo`)).json.saldo, '9007199254740993.1');
  assert.equal((await api('POST', '/transacciones', { cuenta_id: cuenta.json._id, tipo: 'ingreso', monto: '0.1', id_local: 'exacta-ingreso' })).status, 200);
  igualImporte((await api('GET', `/cuentas/${cuenta.json._id}/saldo`)).json.saldo, '9007199254740993.1');
  assert.equal((await api('DELETE', `/transacciones/${movimiento.json._id}`)).status, 200);
  igualImporte((await api('GET', `/cuentas/${cuenta.json._id}/saldo`)).json.saldo, '9007199254740993');
  for (const monto of ['0.0000001', '1e30', '1000000000000000000', null, 0.1]) {
    assert.equal((await api('POST', '/transacciones', { cuenta_id: cuenta.json._id, tipo: 'ingreso', monto })).status, 400);
  }
  const extranjera = await api('POST', '/cuentas', { nombre_cuenta: 'Sin cotización', saldo: '1', moneda: 'JPY' });
  assert.equal(extranjera.status, 201);
  assert.equal((await api('POST', '/transacciones', { cuenta_id: extranjera.json._id, tipo: 'ingreso', monto: '0.1' })).status, 422);
  igualImporte((await api('GET', `/cuentas/${extranjera.json._id}/saldo`)).json.saldo, '1');
  assert.equal((await api('PUT', `/cuentas/${cuenta.json._id}`, { saldo: '1' }, TOKEN_OTRO)).status, 404);
});

test('reintentos simultáneos conservan una intención financiera y de programación', async () => {
  const cuenta = (await api('POST', '/cuentas', { nombre_cuenta: 'Concurrente', saldo: '10', moneda: 'COP' })).json;
  const movimiento = { cuenta_id: cuenta._id, tipo: 'ingreso', monto: '0.1', id_local: 'concurrente-ingreso' };
  const enviados = await Promise.all([api('POST', '/transacciones', movimiento), api('POST', '/transacciones', movimiento)]);
  assert.equal(enviados.filter(r => r.status === 201).length, 1);
  // Un conflicto de clave puede responder 409: el mismo id_local se recupera al reintentar.
  assert.ok(enviados.every(r => [200, 201, 409].includes(r.status)));
  const recuperado = await api('POST', '/transacciones', movimiento);
  assert.equal(recuperado.status, 200);
  igualImporte((await api('GET', `/cuentas/${cuenta._id}/saldo`)).json.saldo, '10.1');
  const cuerpo = { cuenta_id: cuenta._id, tipo: 'gasto', nombre: 'Programado', monto: '0.1', fecha_inicio: '2099-01-01', id_local: 'pago-una-intencion' };
  const a = await api('POST', '/pagos-automaticos', cuerpo);
  const b = await api('POST', '/pagos-automaticos', cuerpo);
  assert.equal(a.status, 201); assert.equal(b.status, 200); assert.equal(a.json._id, b.json._id);
});

test('recuperación demo aislada: códigos, permisos restringidos, vencimiento y sesiones', async () => {
  const recovery = require('../src/password_recovery');
  const envAnterior = process.env.PASSWORD_RECOVERY_DEMO;
  const originalLog = console.log;
  const codigos = [];
  console.log = (...args) => {
    const m = /^\[recuperacion-demo\] Código temporal \(5 minutos\): (\d{6})$/.exec(args[0]);
    if (m) codigos.push(m[1]); else originalLog(...args);
  };
  const email = 'recuperacion@ejemplo.test';
  const collection = getDb().collection('usuarios');
  async function pedir(correo = email) {
    const r = await api('POST', '/auth/recuperar', { email: correo }, null);
    assert.equal(r.status, 200); assert.equal(r.json.token, undefined);
    return { respuesta: r, codigo: codigos.at(-1) };
  }
  const verificar = codigo => api('POST', '/auth/verificar-codigo', { email, codigo }, null);
  const cambiar = (permiso, nueva = 'restablecida123') => api('POST', '/auth/restablecer-password', { permiso, nueva, confirmacion: nueva }, null);
  try {
    process.env.PASSWORD_RECOVERY_DEMO = 'true';
    // El permiso no existe fuera del ejecutor: ni en producción ni al cambiar destino.
    const entorno = process.env.NODE_ENV;
    process.env.NODE_ENV = 'production';
    assert.equal(await recovery.permitida(), false);
    assert.equal((await api('POST', '/auth/recuperar', { email }, null)).status, 400, 'HTTP también permanece prohibido en producción');
    assert.equal(codigos.length, 0);
    process.env.NODE_ENV = entorno;
    const uri = process.env.MONGODB_URI;
    process.env.MONGODB_URI = 'mongodb://127.0.0.1:1/finanzas';
    assert.equal(await recovery.permitida(), false);
    assert.equal((await api('POST', '/auth/recuperar', { email }, null)).status, 503);
    process.env.MONGODB_URI = uri;
    assert.equal(await recovery.permitida(), true);

    const registro = await api('POST', '/auth/registro', { email, password: 'original123' }, null);
    assert.equal(registro.status, 201);
    const tokenAnterior = registro.json.token;
    const { respuesta, codigo } = await pedir();
    assert.deepEqual((await pedir('desconocido@ejemplo.test')).respuesta, respuesta);
    const guardado = await collection.findOne({ email });
    assert.notEqual(guardado.codigo_recuperacion_hash, codigo);
    assert.ok(await require('bcryptjs').compare(codigo, guardado.codigo_recuperacion_hash));
    assert.ok(guardado.codigo_recuperacion_expira.getTime() - Date.now() <= 300000);
    const permiso = await verificar(codigo);
    assert.equal(permiso.status, 200); assert.match(permiso.json.permiso, /^[0-9a-f]{64}$/);
    assert.equal(permiso.json.token, undefined); assert.equal(permiso.json.usuario, undefined);
    const usado = await collection.findOne({ email });
    assert.notEqual(usado.recuperacion_permiso_hash, permiso.json.permiso);
    assert.equal((await api('GET', '/cuentas', null, permiso.json.permiso)).status, 401);
    assert.equal((await api('POST', '/auth/cambiar-password', { nueva: 'prohibida123' }, permiso.json.permiso)).status, 401);
    assert.equal((await verificar(codigo)).status, 400, 'código de un solo uso');
    assert.equal((await cambiar(permiso.json.permiso)).status, 200);
    assert.equal((await cambiar(permiso.json.permiso)).status, 400, 'permiso de un solo uso');
    assert.equal((await api('GET', '/cuentas', null, tokenAnterior)).status, 401);
    assert.equal((await api('POST', '/auth/login', { email, password: 'original123' }, null)).status, 401);
    assert.equal((await api('POST', '/auth/login', { email, password: 'restablecida123' }, null)).status, 200);
    const nuevo = await collection.findOne({ email });
    assert.equal(nuevo.session_version, 1);
    assert.ok(await require('bcryptjs').compare('restablecida123', nuevo.password_hash));

    const segundo = await pedir();
    const incorrecto = segundo.codigo === '000000' ? '111111' : '000000';
    for (let i = 0; i < 5; i++) assert.equal((await verificar(incorrecto)).status, 400);
    assert.equal((await collection.findOne({ email })).recuperacion_intentos, 5);
    assert.equal((await verificar(segundo.codigo)).status, 400, 'máximo cinco intentos');
    const vencido = await pedir();
    await collection.updateOne({ email }, { $set: { codigo_recuperacion_expira: new Date(0) } });
    assert.equal((await verificar(vencido.codigo)).status, 400);
    const paralelo = await pedir();
    const simultaneos = await Promise.all([verificar(paralelo.codigo), verificar(paralelo.codigo)]);
    assert.deepEqual(simultaneos.map(r => r.status).sort(), [200, 400]);
    const ganador = simultaneos.find(r => r.status === 200).json.permiso;
    await collection.updateOne({ email }, { $set: { recuperacion_permiso_expira: new Date(0) } });
    assert.equal((await cambiar(ganador)).status, 400, 'permiso vencido');
    const reemplazo = await pedir();
    const permisoViejo = (await verificar(reemplazo.codigo)).json.permiso;
    await pedir();
    assert.equal((await cambiar(permisoViejo)).status, 400, 'nueva solicitud invalida el permiso anterior');
    assert.equal((await cambiar(registro.json.token)).status, 400, 'un JWT normal no es un permiso de recuperación');
  } finally {
    if (envAnterior === undefined) delete process.env.PASSWORD_RECOVERY_DEMO; else process.env.PASSWORD_RECOVERY_DEMO = envAnterior;
    console.log = originalLog;
  }
});
