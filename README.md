# Byls

App de finanzas personales (Flutter) con backend Node.js + MongoDB y caché Redis opcional.

- `lib/`: app Flutter (cuentas, transacciones, transferencias, presupuestos, notificaciones, reportes, pagos automáticos).
- `backend/`: API REST. Ver [backend/README.md](backend/README.md) (variables de entorno, Redis, scheduler, endpoints).

## Requisitos

- El lockfile exige Dart ≥ 3.13 y Flutter ≥ 3.38, además de versiones fijadas por
  `flutter_test`. El SDK elegido debe resolver `flutter pub get --enforce-lockfile`.
  Flutter 3.47.7 fija `test_api 0.7.12`, mientras este lockfile contiene `0.7.14`:
  esa combinación está pendiente de acuerdo del equipo. No regenerar el lockfile
  ni sustituir el SDK automáticamente.
- Node.js ≥ 20: `ioredis` exige esa versión aunque el manifiesto backend todavía
  declare ≥18. MongoDB debe permitir transacciones mediante replica set. Redis es
  opcional (`cd backend && docker compose up -d`).

## Ejecutar

```bash
# 1. Backend
cd backend
test -f .env || cp .env.example .env # completa MONGODB_URI, JWT_SECRET, etc.
npm ci
# init-db cambia esquemas e índices: revisar el destino antes de ejecutarlo.
# npm run init-db
npm start

# 2. App
cd ..
flutter pub get --enforce-lockfile
flutter run                                              # emulador Android: usa 10.0.2.2:3000
flutter run --dart-define=API_URL=http://192.168.1.50:3000/api   # celular físico / servidor
```

## Modo offline (RF-29/30)

Sin red, las lecturas salen de la caché local y las escrituras de transacciones, transferencias,
cuentas y categorías se guardan en una cola (`lib/services/offline/`) y se reenvían al volver la
conexión. Presupuestos, notificaciones y preferencias son solo lectura offline.
Para verlo: apaga el backend (o el modo avión), crea un movimiento y observa el banner
"Sin conexión · N cambios pendientes"; al volver la red se sincroniza solo o con el botón
"Sincronizar". Si el servidor rechaza un cambio, el banner lo indica.

## Pruebas

```bash
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub

# Pruebas Node aisladas, sin DB ni servicios (desde la raíz):
node --test backend/test/money.test.js backend/test/recovery-disabled.test.js backend/test/mongo-isolation.test.js backend/test/executor-cleanup.test.js

# Integración: solo desde una terminal con acceso autorizado a Docker local.
# Entorno limpio desde el lanzamiento, también sin BASH_ENV ni NODE_OPTIONS:
node_para_pruebas=$(command -v node) # conserva el ejecutable seleccionado por nvm
env -i PATH=/usr/local/bin:/usr/bin:/bin /bin/bash --noprofile --norc ./byls-integration-v2.sh "$node_para_pruebas"
```

**No ejecutar `npm test` contra una instancia existente.** La suite ejecuta
`dropDatabase()`: que el nombre contenga `test` no acredita aislamiento.
El ejecutor crea un MongoDB 8.0 nuevo con replica set, tmpfs y puerto aleatorio
solo en loopback. Comprueba su proceso desde Docker y Node, exige una base vacía,
limita los procesos Node a loopback e incluye todas las suites `*.test.js`.
El subproceso de inicialización hereda las mismas guardas. La limpieza solo detiene
el ID creado; si pierde acceso al daemon informa que no pudo comprobarla.
Las evidencias se guardan en el directorio temporal anunciado por el ejecutor.

El contrato y núcleo monetario se describen en [docs/contrato-monetario.md](docs/contrato-monetario.md).
Todavía no están integrados en los endpoints financieros. Los avisos de rechazos
offline no resuelven la conservación de operaciones pendientes (H13/H14).

## Seguridad

Nunca subas `backend/.env` a git. Si una credencial se expuso, rótala (contraseña de Atlas,
`JWT_SECRET` y contraseña de Redis).
