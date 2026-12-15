// Caché opcional con Redis (RF-28).
//
// - Si REDIS_URL no está definida (o ioredis no carga), la API funciona igual, sin caché.
// - Si Redis está caído o deja de responder, cachear() ejecuta la función directamente
//   e invalidar() no hace nada: un fallo de caché nunca se convierte en un error 500.
// - La invalidación es por versiones: cada escritura hace INCR de un contador y las
//   claves nuevas incluyen esa versión. Así no hay que borrar claves por patrón
//   (SCAN/KEYS) y la entrada vieja simplemente caduca por su TTL.
require('dotenv').config();

const PREFIX = 'byls:decimal-v1';
const TTL_VERSION = 60 * 60 * 24 * 30; // 30 días: el contador se refresca en cada INCR

let cliente = null;
let avisado = false;

const url = process.env.REDIS_URL;
if (url) {
  try {
    const Redis = require('ioredis');
    cliente = new Redis(url, {
      lazyConnect: true,
      enableOfflineQueue: false,
      maxRetriesPerRequest: 1,
      connectTimeout: 2000,
      commandTimeout: 500, // una caché lenta nunca debe retrasar la respuesta de la API
      retryStrategy: (intentos) => Math.min(intentos * 200, 2000),
    });
    cliente.on('ready', () => {
      avisado = false;
      console.log('[cache] Redis conectado');
    });
    cliente.on('error', (e) => {
      if (avisado) return;
      avisado = true;
      console.warn(`[cache] Redis no disponible (${e.message}); la API sigue sin caché.`);
    });
    // Se conecta en segundo plano: la API no espera a Redis para arrancar.
    cliente.connect().catch(() => {
      // El evento "error" ya dejó el aviso; los reintentos siguen en segundo plano.
    });
  } catch (e) {
    cliente = null;
    console.warn(`[cache] No se pudo cargar ioredis (${e.message}); la API sigue sin caché.`);
  }
}

/** Solo se usa Redis cuando la conexión está lista; si no, todo degrada a "sin caché". */
function activa() {
  return cliente !== null && cliente.status === 'ready';
}

/**
 * Devuelve el valor cacheado de `clave` o ejecuta `fn()` y lo guarda durante `ttlSegundos`.
 * `fn` debe devolver datos ya serializables (números, strings, objetos planos).
 */
async function cachear(clave, ttlSegundos, fn) {
  if (!activa()) return fn();

  try {
    const bruto = await cliente.get(clave);
    if (bruto !== null) return JSON.parse(bruto);
  } catch {
    // Falló la lectura de Redis: se calcula sin caché.
  }

  const valor = await fn();

  if (activa()) {
    try {
      await cliente.set(clave, JSON.stringify(valor), 'EX', Math.max(1, Math.ceil(ttlSegundos)));
    } catch {
      // No se pudo guardar: la próxima petición vuelve a calcular.
    }
  }
  return valor;
}

async function version(uid) {
  if (!activa()) return 0;
  try {
    return Number(await cliente.get(`${PREFIX}:ver:${uid}`)) || 0;
  } catch {
    return 0;
  }
}

async function versionTasas() {
  if (!activa()) return 0;
  try {
    return Number(await cliente.get(`${PREFIX}:ver:tasas`)) || 0;
  } catch {
    return 0;
  }
}

/**
 * Arma la clave versionada de un dato cacheado.
 *   clave('rep', uid, '/api/reportes/resumen?periodo=Año')
 *     -> byls:rep:<uid>:v3:/api/reportes/resumen?periodo=Año
 *   clave('tasas', null, 'USD:COP')
 *     -> byls:tasas:v1:USD:COP
 */
async function clave(ambito, uid, sufijo = '') {
  if (ambito === 'tasas') return `${PREFIX}:tasas:v${await versionTasas()}:${sufijo}`;
  return `${PREFIX}:${ambito}:${uid}:v${await version(uid)}:${sufijo}`;
}

/**
 * Sube la versión que invalida las lecturas cacheadas.
 * - ambito 'tasas' -> contador global (las tasas son públicas, sin uid).
 * - cualquier otro  -> contador del usuario. En Fase 1 reportes y categorías comparten
 *   el mismo contador `byls:ver:<uid>`; separarlos luego no cambia esta firma.
 */
async function invalidar(ambito, uid) {
  if (!activa()) return;
  const contador = ambito === 'tasas' ? `${PREFIX}:ver:tasas` : `${PREFIX}:ver:${uid}`;
  try {
    await cliente.incr(contador);
    // El contador es diminuto; el TTL evita basura si un uid deja de usarse.
    await cliente.expire(contador, TTL_VERSION);
  } catch {
    // Redis caído: las entradas caducan solas por su TTL.
  }
}

/** Cierra la conexión (para un apagado ordenado y pruebas). */
async function cerrar() {
  if (!cliente) return;
  try {
    await cliente.quit();
  } catch {
    cliente.disconnect();
  } finally {
    cliente = null;
  }
}

module.exports = { cachear, clave, invalidar, version, cerrar };
