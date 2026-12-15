#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
tool_path=/usr/local/bin:/usr/bin:/bin
if (( $# > 1 )); then echo 'Uso: bash byls-integration-v2.sh [/ruta/absoluta/node]' >&2; exit 1; fi
node_bin=${1:-}
if [[ -z "$node_bin" ]]; then
  node_bin=$(PATH="$tool_path" command -v node) || {
    echo 'Node no está en el PATH limpio; pasa su ruta absoluta como argumento.' >&2
    exit 1
  }
fi
[[ "$node_bin" == /* && -x "$node_bin" ]] || { echo 'Ejecutable Node inválido' >&2; exit 1; }
docker_bin=$(PATH="$tool_path" command -v docker)

run_dir=$(mktemp -d /tmp/byls-integration-XXXXXXXX)
run_id=$(basename "$run_dir")
container="$run_id"
database="byls_test_${run_id//-/_}"
cid=""

clean_env() { env -i PATH="$tool_path" HOME="$run_dir" "$@"; }
# Solo daemon local: no heredar DOCKER_HOST, contexto ni credenciales del usuario.
docker_local() { clean_env "$docker_bin" --host unix:///var/run/docker.sock "$@"; }

cleanup() {
  [[ -n "$cid" ]] || return 0
  local remaining
  if ! remaining=$(docker_local ps -aq --no-trunc --filter "id=$cid"); then
    echo "Limpieza NO comprobada: daemon inaccesible; contenedor $cid" >&2
    return 1
  fi
  [[ -n "$remaining" ]] || return 0
  # ID completo obtenido de nuestro docker run; no se buscan nombres ajenos.
  if ! docker_local stop "$cid" > "$run_dir/stop.txt" 2>&1; then
    echo 'stop falló; comprobando si --rm ya retiró el contenedor.' >&2
  fi
  for ((j=0; j<30; j++)); do
    if ! remaining=$(docker_local ps -aq --no-trunc --filter "id=$cid"); then
      echo "Limpieza NO comprobada: se perdió el daemon; contenedor $cid" >&2
      return 1
    fi
    [[ -n "$remaining" ]] || return 0
    sleep 0.2
  done
  echo "Contenedor propio aún presente: $cid; ver $run_dir/stop.txt" >&2
  return 1
}
finish() {
  local result=$?
  trap - EXIT
  if ! cleanup; then result=1; fi
  printf 'Evidencias: %s\n' "$run_dir"
  exit "$result"
}
trap finish EXIT
printf 'Directorio de evidencias: %s\n' "$run_dir"

# Ningún Node del preflight hereda NODE_OPTIONS, NODE_PATH ni .env.
docker_local info >/dev/null
clean_env "$node_bin" -e 'if (+process.versions.node.split(".")[0] < 20) process.exit(1)'
test -d "$repo/backend/node_modules"
test -f "$repo/backend/test/helpers/mongo-aislado.cjs"
test -f "$repo/backend/test/money.test.js"
git -C "$repo" status --short > "$run_dir/git-before.txt"

# MongoDB exclusivo de pruebas, sin volúmenes persistentes.
cid=$(docker_local run -d --rm \
  --name "$container" \
  --label "byls.purpose=integration-test" \
  --label "byls.run=$run_id" \
  --publish 127.0.0.1::27017 \
  --tmpfs /data/db:rw,nosuid,nodev \
  --tmpfs /data/configdb:rw,nosuid,nodev \
  mongo:8.0 \
  mongod --replSet bylsTestRs --bind_ip_all)

[[ "$cid" =~ ^[0-9a-f]{64}$ ]]
docker_local inspect "$cid" > "$run_dir/container.json"

# Verificar identidad, etiquetas, montajes y puerto publicado.
port=$(clean_env python3 - "$run_dir/container.json" "$cid" "$run_id" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f:
    c = json.load(f)[0]
def require(condition, message):
    if not condition:
        raise SystemExit('Validación de aislamiento fallida: ' + message)
require(c['Id'] == sys.argv[2], 'ID inesperado')
require(c['Config']['Image'] == 'mongo:8.0', 'imagen inesperada')
labels = c['Config']['Labels']
require(labels.get('byls.purpose') == 'integration-test', 'etiqueta de propósito')
require(labels.get('byls.run') == sys.argv[3], 'etiqueta de ejecución')
expected = {'/data/db', '/data/configdb'}
host = c['HostConfig']
require(set(host.get('Tmpfs') or {}) == expected, 'configuración tmpfs inesperada')
require(not host.get('Binds'), 'montajes bind no permitidos')
require(not host.get('VolumesFrom'), 'volúmenes heredados no permitidos')
mounts = c.get('Mounts') or []
require(all(m.get('Type') == 'tmpfs' and m.get('Destination') in expected for m in mounts),
        'montajes inesperados: ' + str(mounts))
ports = c['NetworkSettings']['Ports']['27017/tcp']
require(len(ports) == 1 and ports[0]['HostIp'] == '127.0.0.1', 'puerto no aislado')
require(c['State']['Running'], 'contenedor detenido')
print(int(ports[0]['HostPort']))
PY
)

# Verificar los sistemas de archivos efectivos, no solo docker inspect.
docker_local exec "$cid" cat /proc/self/mountinfo > "$run_dir/mountinfo.txt"
clean_env python3 - "$run_dir/mountinfo.txt" <<'PY'
import sys
expected = {'/data/db', '/data/configdb'}
found = {}
with open(sys.argv[1], encoding='utf-8') as f:
    for line in f:
        left, right = line.split(' - ', 1)
        target = left.split()[4]
        if target in expected:
            found.setdefault(target, []).append(right.split()[0])
if found != {p: ['tmpfs'] for p in expected}:
    raise SystemExit('Montajes efectivos inesperados: ' + str(found))
print('Aislamiento comprobado: ambos directorios usan tmpfs.')
PY

ready=false
for ((i=0; i<60; i++)); do
  if docker_local exec "$cid" mongosh --quiet --eval \
    'quit(db.adminCommand({ping:1}).ok === 1 ? 0 : 1)' \
    >/dev/null 2>&1; then
    ready=true
    break
  fi
  sleep 1
done
[[ "$ready" == true ]] || { echo 'MongoDB no respondió a tiempo' >&2; exit 1; }

docker_local exec "$cid" mongosh --quiet --eval '
  const r = rs.initiate({
    _id: "bylsTestRs",
    members: [{_id: 0, host: "127.0.0.1:27017"}]
  });
  if (r.ok !== 1) throw new Error(JSON.stringify(r));
'

primary=false
for ((i=0; i<60; i++)); do
  if docker_local exec "$cid" mongosh --quiet --eval '
    const h = db.hello();
    quit(h.isWritablePrimary && h.setName === "bylsTestRs" ? 0 : 1);
  ' >/dev/null 2>&1; then
    primary=true
    break
  fi
  sleep 1
done
[[ "$primary" == true ]] || { echo 'Replica set sin primario' >&2; exit 1; }

docker_local exec "$cid" mongosh --quiet --eval '
  if (!db.version().startsWith("8.0.")) throw new Error("Versión inesperada");
  printjson({version: db.version(), hello: db.hello()});
' > "$run_dir/mongo-evidence.txt"

mongo_pid=$(docker_local exec "$cid" mongosh --quiet --eval \
  'print(db.hello().topologyVersion.processId.toHexString())')
[[ "$mongo_pid" =~ ^[0-9a-f]{24}$ ]]
printf '%s\n' "$mongo_pid" > "$run_dir/process-id.txt"

uri="mongodb://127.0.0.1:${port}/?replicaSet=bylsTestRs&directConnection=true"
printf 'Contenedor: %s\nBase exclusiva: %s\nURI: %s\n' "$cid" "$database" "$uri"

# Verificar desde Node que el destino sea el replica set esperado y la base esté vacía.
clean_env MONGODB_URI="$uri" MONGODB_DB="$database" BYLS_TEST_PROCESS_ID="$mongo_pid" \
"$node_bin" - "$repo/backend/node_modules/mongodb" <<'JS'
const { MongoClient } = require(process.argv[2]);
(async () => {
  const c = new MongoClient(process.env.MONGODB_URI, { serverSelectionTimeoutMS: 5000 });
  try {
    await c.connect();
    const h = await c.db('admin').command({ hello: 1 });
    if (!h.isWritablePrimary || h.setName !== 'bylsTestRs')
      throw new Error('Replica set inesperado');
    if (h.topologyVersion?.processId?.toHexString() !== process.env.BYLS_TEST_PROCESS_ID)
      throw new Error('El servidor conectado no es el proceso del contenedor');
    const collections = await c.db(process.env.MONGODB_DB)
      .listCollections().toArray();
    if (collections.length) throw new Error('Base no vacía');
  } finally {
    await c.close();
  }
})().catch(e => { console.error(e); process.exitCode = 1; });
JS

# Entorno limpio: no heredar variables de producción ni cargar .env del proyecto.
started=$SECONDS
set +e
(
  cd "$run_dir"
  clean_env \
    NODE_ENV=test \
    AUTH_PROVIDER=mongo \
    REDIS_URL= \
    SCHEDULER=off \
    MONEDA_BASE_DEFECTO=COP \
    SCHEDULER_TZ=America/Bogota \
    TZ=America/Bogota \
    FRANKFURTER_API_URL=http://127.0.0.1:1/v2 \
    MONGODB_URI="$uri" \
    MONGODB_DB="$database" \
    BYLS_TEST_GUARD=1 \
    BYLS_TEST_PROCESS_ID="$mongo_pid" \
    NODE_OPTIONS="--require=\"$repo/backend/test/helpers/mongo-aislado.cjs\"" \
    "$node_bin" --test --test-reporter=tap "$repo"/backend/test/*.test.js
) 2>&1 | tee "$run_dir/tests.tap"
pipeline_status=("${PIPESTATUS[@]}")
result=${pipeline_status[0]}
if [[ "${pipeline_status[1]}" != 0 ]]; then result=1; fi
set -e

printf 'Código de salida: %s\nDuración: %ss\n' "$result" "$((SECONDS-started))"
git -C "$repo" status --short > "$run_dir/git-after.txt"
diff -u "$run_dir/git-before.txt" "$run_dir/git-after.txt"

exit "$result"
