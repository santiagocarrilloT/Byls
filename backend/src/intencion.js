const { createHash } = require('node:crypto');
const { ObjectId } = require('mongodb');
const { HttpError } = require('./utils');

// La clave primaria proporciona exclusión atómica sin índices ni migraciones nuevos.
function idIntencion(uid, tipo, idLocal) {
  if (idLocal === undefined) return new ObjectId();
  if (typeof idLocal !== 'string' || !/^[a-zA-Z0-9_-]{1,128}$/.test(idLocal)) throw new HttpError(400, 'id_local inválido');
  return new ObjectId(createHash('sha256').update(JSON.stringify([uid, tipo, idLocal])).digest('hex').slice(0, 24));
}
module.exports = { idIntencion };
