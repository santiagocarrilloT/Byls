const M = require('../money');
// Reportes con aggregation pipeline (RF-22 a RF-27).
const express = require('express');
const { getDb } = require('../db');
const { HttpError, dec, num, oid, serializar, filtroFecha, ah } = require('../utils');
const { preferencias } = require('../movimientos');
const { saldoDiarioCalculado, backfill } = require('../saldos');
const { cachear, clave } = require('../cache');

const r = express.Router();
r.use(ah(async (req, _res, next) => {
  const pref = await preferencias(req.uid);
  if (await getDb().collection('transacciones').findOne({ uid: req.uid,
    tipo: { $in: ['ingreso', 'gasto'] }, moneda_base: { $ne: pref.moneda_principal } })) {
    throw new HttpError(409, 'Reporte no verificable: contiene monedas base diferentes');
  }
  next();
}));
const TTL = 60; // RF-28: los reportes se cachean 60 s
const tz = (q) => q.zona_horaria || 'America/Bogota';

// ?cuenta_id= limita el reporte a una cuenta. El $match ya filtra por uid, así
// que una cuenta ajena devuelve ceros/vacío (igual que GET /transacciones).
function filtroCuenta(req) {
  return req.query.cuenta_id ? { cuenta_id: oid(req.query.cuenta_id, 'cuenta_id') } : {};
}

// GET /api/reportes/resumen ?periodo=Mes (o desde/hasta) ?cuenta_id=
//   -> { ingresos, gastos, balance, cantidad }
r.get('/resumen', ah(async (req, res) => {
  const k = await clave('rep', req.uid, req.originalUrl);
  const datos = await cachear(k, TTL, async () => {
    const [fila] = await getDb()
      .collection('transacciones')
      .aggregate([
        { $match: { uid: req.uid, tipo: { $in: ['ingreso', 'gasto'] }, ...filtroFecha(req.query), ...filtroCuenta(req) } },
        {
          $group: {
            _id: null,
            ingresos: { $sum: { $cond: [{ $eq: ['$tipo', 'ingreso'] }, '$monto_base', 0] } },
            gastos: { $sum: { $cond: [{ $eq: ['$tipo', 'gasto'] }, '$monto_base', 0] } },
            cantidad: { $sum: 1 },
          },
        },
      ])
      .toArray();
    const ingresos = num(fila?.ingresos ?? 0);
    const gastos = num(fila?.gastos ?? 0);
    return { ingresos, gastos, balance: M.serializar(M.restar(ingresos, gastos)), cantidad: fila?.cantidad || 0 };
  });
  res.json(datos);
}));

// GET /api/reportes/saldo-diario -> [{ fecha, total }]  (reemplaza la tabla totalcuentasdiario)
// Lee el snapshot de saldos_diarios que escribe el scheduler. Si el historial
// no está completo (p. ej. transacciones anteriores al scheduler), se calcula
// con la aggregation original y se rellenan los días que falten.
r.get('/saldo-diario', (_req, res) => {
  res.set('X-Byls-History-Status', 'unavailable');
  res.json([]); // UI informa la limitación; no inventar un histórico patrimonial.
});

// GET /api/reportes/categorias ?tipo=gasto|ingreso ?periodo= | desde/hasta ?limite=5
//   -> categorías con mayor gasto (RF-22) y datos para el diagrama de pastel (RF-24)
r.get('/categorias', ah(async (req, res) => {
  const k = await clave('rep', req.uid, req.originalUrl);
  const datos = await cachear(k, TTL, async () => {
    const tipo = req.query.tipo === 'ingreso' ? 'ingreso' : 'gasto';
    const filas = await getDb()
      .collection('transacciones')
      .aggregate([
        { $match: { uid: req.uid, tipo, ...filtroFecha(req.query), ...filtroCuenta(req) } },
        {
          $group: {
            _id: '$categoria.nombre_categoria',
            categoria_id: { $first: '$categoria.id' },
            color_categoria: { $first: '$categoria.color_categoria' },
            total: { $sum: '$monto_base' },
            cantidad: { $sum: 1 },
          },
        },
        { $sort: { total: -1 } },
        { $limit: Math.min(Number(req.query.limite) || 50, 200) },
        { $project: { _id: 0, nombre_categoria: { $ifNull: ['$_id', 'Sin categoría'] }, categoria_id: 1, color_categoria: 1, total: 1, cantidad: 1 } },
      ])
      .toArray();
    return serializar(filas);
  });
  res.json(datos);
}));

// GET /api/reportes/por-cuenta ?periodo= | desde/hasta ?cuenta_id=
//   -> [{ cuenta_id, nombre_cuenta, moneda, tipo_cuenta, icono_cuenta, saldo,
//         ingresos, gastos, balance, cantidad, moneda_base }]
// Alimenta el pastel real por cuenta (RF-24): agrupa los movimientos por
// cuenta y trae los datos de la cuenta con $lookup. Los montos van en
// monto_base (moneda principal); las transferencias no suman ingreso ni gasto.
r.get('/por-cuenta', ah(async (req, res) => {
  const k = await clave('rep', req.uid, req.originalUrl);
  const datos = await cachear(k, TTL, async () => {
    const { moneda_principal } = await preferencias(req.uid);
    const filas = await getDb()
      .collection('transacciones')
      .aggregate([
        { $match: { uid: req.uid, tipo: { $in: ['ingreso', 'gasto'] }, ...filtroFecha(req.query), ...filtroCuenta(req) } },
        {
          $group: {
            _id: '$cuenta_id',
            ingresos: { $sum: { $cond: [{ $eq: ['$tipo', 'ingreso'] }, '$monto_base', 0] } },
            gastos: { $sum: { $cond: [{ $eq: ['$tipo', 'gasto'] }, '$monto_base', 0] } },
            cantidad: { $sum: 1 },
          },
        },
        { $lookup: { from: 'cuentas', localField: '_id', foreignField: '_id', as: 'cuenta' } },
        { $unwind: { path: '$cuenta', preserveNullAndEmptyArrays: true } },
        {
          $project: {
            _id: 0,
            cuenta_id: '$_id',
            nombre_cuenta: { $ifNull: ['$cuenta.nombre_cuenta', 'Cuenta'] },
            moneda: '$cuenta.moneda',
            tipo_cuenta: '$cuenta.tipo_cuenta',
            icono_cuenta: '$cuenta.icono_cuenta',
            saldo: '$cuenta.saldo',
            ingresos: 1,
            gastos: 1,
            cantidad: 1,
            balance: { $subtract: ['$ingresos', '$gastos'] },
            moneda_base: { $literal: moneda_principal },
          },
        },
        { $sort: { gastos: -1 } },
      ])
      .toArray();
    return serializar(filas);
  });
  res.json(datos);
}));

// GET /api/reportes/gastos-hormiga ?periodo=Mes | desde/hasta
//   Gastos pequeños (monto_base <= umbral) que se repiten al menos N veces (RF-23).
r.get('/gastos-hormiga', ah(async (req, res) => {
  const k = await clave('rep', req.uid, req.originalUrl);
  const datos = await cachear(k, TTL, async () => {
    const pref = await preferencias(req.uid);
    const umbral = num(dec(req.query.umbral ?? pref.umbral_gasto_hormiga));
    const minimo = Number(req.query.frecuencia_minima ?? pref.frecuencia_hormiga_minima);
    const detalle = await getDb()
      .collection('transacciones')
      .aggregate([
        { $match: { uid: req.uid, tipo: 'gasto', ...filtroFecha(req.query) } },
        { $match: { $expr: { $lte: ['$monto_base', dec(umbral)] } } },
        {
          $group: {
            _id: { $ifNull: ['$categoria.nombre_categoria', '$descripcion'] },
            total: { $sum: '$monto_base' },
            veces: { $sum: 1 },
            ultimo: { $max: '$fecha' },
          },
        },
        { $match: { veces: { $gte: minimo } } },
        { $sort: { total: -1 } },
        { $project: { _id: 0, concepto: '$_id', total: 1, veces: 1, promedio: 1, ultimo: 1 } },
      ])
      .toArray();
    const total = detalle.reduce((a, d) => M.serializar(M.sumar(a, num(d.total))), '0');
    for (const d of detalle) d.promedio = dec(M.dividir(num(d.total), String(d.veces), 6));
    return serializar({ umbral, frecuencia_minima: minimo, moneda: pref.moneda_principal, total_acumulado: total, detalle });
  });
  res.json(datos);
}));

// GET /api/reportes/evolucion-presupuestal -> histórico de presupuestos con su tendencia (RF-25, RF-26)
r.get('/evolucion-presupuestal', ah(async (req, res) => {
  const k = await clave('rep', req.uid, req.originalUrl);
  const datos = await cachear(k, TTL, async () => {
    const presupuestos = await getDb().collection('presupuestos').find({ uid: req.uid }).toArray();
    for (const p of presupuestos) await require('./presupuestos').evaluar(p);
    const filas = await getDb()
      .collection('presupuestos')
      .aggregate([
        { $match: { uid: req.uid } },
        { $sort: { periodo_inicio: 1 } },
        {
          $project: {
            nombre: 1,
            periodo_inicio: 1,
            periodo_fin: 1,
            ingreso_periodo: 1,
            gastado: { $sum: '$categorias.gastado' },
            limite_total: { $sum: '$categorias.limite' },
            gastado_periodo_anterior: 1,
            tendencia: 1,
            categorias_excedidas: { $size: { $filter: { input: '$categorias', cond: { $eq: ['$$this.estado', 'excedido'] } } } },
          },
        },
      ])
      .toArray();
    return serializar(filas);
  });
  res.json(datos);
}));

module.exports = r;
