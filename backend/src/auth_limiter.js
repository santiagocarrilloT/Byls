// Límite por IP y ruta; no confía en X-Forwarded-For por defecto.
const intentos = new Map();
function limitar(req, res, next) {
  const ahora = Date.now();
  for (const [k, v] of intentos) if (v.hasta <= ahora) intentos.delete(k);
  const clave = `${req.ip}:${req.path}`;
  if (!intentos.has(clave)) {
    if (intentos.size >= 10000) return res.status(429).json({ error: 'Inténtalo más tarde' });
    intentos.set(clave, { cantidad: 0, hasta: ahora + 60000 });
  }
  if (++intentos.get(clave).cantidad > 20) {
    res.set('Retry-After', '60');
    return res.status(429).json({ error: 'Demasiados intentos. Espera un minuto.' });
  }
  next();
}
module.exports = limitar;
