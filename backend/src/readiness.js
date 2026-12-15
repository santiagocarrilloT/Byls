// Solo lectura: no crear índices ni modificar validadores sobre datos existentes.
async function verificarEstructura(db) {
  const necesarios = {
    usuarios: { email: 1 }, cuentas: { uid: 1, id_local: 1 },
    transacciones: { uid: 1, id_local: 1 }, transferencias: { uid: 1, id_local: 1 },
    categorias: { uid: 1, id_local: 1 }, saldos_diarios: { uid: 1, fecha: 1 },
    tasas_cambio: { moneda_origen: 1, moneda_destino: 1, fecha: -1 },
  };
  for (const [nombre, clave] of Object.entries(necesarios)) {
    const indices = await db.collection(nombre).listIndexes().toArray();
    if (!indices.some(i => i.unique && JSON.stringify(i.key) === JSON.stringify(clave) && (!('id_local' in clave) || i.partialFilterExpression?.id_local?.$type === 'string'))) {
      throw new Error(`Falta índice único requerido: ${nombre}. Inicializa solo una base nueva autorizada.`);
    }
  }
  const colecciones = await db.listCollections({}, { nameOnly: false }).toArray();
  for (const [nombre, campo] of [['cuentas', 'saldo'], ['transacciones', 'monto'], ['transferencias', 'monto_origen']]) {
    if (colecciones.find(c => c.name === nombre)?.options?.validator?.$jsonSchema?.properties?.[campo]?.bsonType !== 'decimal') {
      throw new Error(`Validador decimal ausente: ${nombre}. No se modifica automáticamente la base.`);
    }
  }
}
module.exports = { verificarEstructura };
