const { connect, close, dbName } = require('./db');
const app = require('./app');
const { iniciarScheduler, detenerScheduler } = require('./scheduler');

const port = Number(process.env.PORT) || 3000;
// El scheduler se puede apagar con SCHEDULER=off (pruebas, o un proceso aparte).
const conScheduler = String(process.env.SCHEDULER || 'on').toLowerCase() !== 'off';

connect()
  .then(async (db) => {
    await require('./readiness').verificarEstructura(db);
    const server = app.listen(port, '0.0.0.0', () => {
      console.log(`API de Byls escuchando en http://localhost:${port} (BD: ${dbName})`);
      if (conScheduler) iniciarScheduler();
      else console.log('[scheduler] Apagado (SCHEDULER=off)');
    });

    // Apagado ordenado: se detiene el scheduler, se dejan de aceptar peticiones
    // y se cierra la conexión a MongoDB.
    const apagar = (senal) => {
      console.log(`\n${senal}: cerrando…`);
      detenerScheduler();
      server.close(async () => {
        await close();
        process.exit(0);
      });
      setTimeout(() => process.exit(0), 5000).unref();
    };
    process.on('SIGINT', () => apagar('SIGINT'));
    process.on('SIGTERM', () => apagar('SIGTERM'));
  })
  .catch((err) => {
    console.error('No se pudo iniciar el backend:', err.name, err.code || 'configuracion');
    if (err.message.startsWith('Falta índice') || err.message.startsWith('Validador decimal')) console.error(err.message);
    console.error('Revisa MONGODB_URI en .env y que tu IP esté permitida en Atlas → Network Access.');
    process.exit(1);
  });
