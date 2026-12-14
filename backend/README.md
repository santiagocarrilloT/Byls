# Byls · Backend MongoDB

API REST en Node.js + Express sobre MongoDB Atlas (base de datos `finanzas`).
La app de Flutter ya **no usa Supabase para nada**: los datos, el registro y el inicio
de sesión pasan por esta API y viven en MongoDB. La recuperación está temporalmente
deshabilitada hasta disponer de un canal de entrega verificado.

```
Flutter (lib/services/api_service.dart)  ──HTTP──►  backend (Express)  ──►  MongoDB Atlas "finanzas"
         token JWT en Authorization               valida el token y filtra todo por uid
                                                   │
                                                   ├──► Redis (caché opcional, RF-28)
                                                   └──► Frankfurter (tasas de cambio, gratis)
```

Mapa del código:

| Archivo | Qué hace |
|---|---|
| `src/server.js` | Arranca la API, conecta MongoDB, inicia el scheduler y hace apagado ordenado (SIGINT/SIGTERM) |
| `src/app.js` | Rutas, CORS, manejo de errores (validación, duplicados, JSON inválido) |
| `src/auth.js` | Middleware de autenticación (JWT / Firebase / dev) y firma de tokens |
| `src/db.js` | Conexión a MongoDB (`MONGODB_URI`, `MONGODB_DB`) |
| `src/cache.js` | Caché Redis opcional con invalidación por versiones |
| `src/schema.js` | Validador `$jsonSchema`, índices y categorías del sistema de cada colección |
| `src/movimientos.js` | Helpers compartidos: sesiones, saldos, categorías, `monto_base`, preferencias |
| `src/pagos.js` | Reglas de recurrencia y ejecución de pagos automáticos |
| `src/saldos.js` | Snapshot diario del patrimonio y cálculo de respaldo |
| `src/scheduler.js` | Tarea periódica (pagos vencidos + saldos del día) |
| `src/utils.js` | `HttpError`, conversión Decimal128/ObjectId/fechas, filtros de periodo |
| `src/routes/` | Un router por recurso (`cuentas`, `transacciones`, `reportes`, …) |
| `scripts/init-db.js` | Crea/actualiza colecciones, validadores e índices |

## Paso a paso

### 1. Requisitos
- Node.js 18 o superior (`node -v`)
- En **Atlas → Network Access**, agrega tu IP (o `0.0.0.0/0` solo mientras desarrollan).

### 2. Instalar
```bash
cd backend
npm install
```

### 3. Configurar `.env`
Ya viene un `.env` con la URI del cluster. Está en `.gitignore`: **no lo suban a git**.
Si lo pierden, copien `.env.example` a `.env` y llenen los valores.

### 4. Variables de entorno
Todo lo que lee el backend. Las que no tienen valor por defecto son obligatorias.

| Variable | Por defecto | Para qué |
|---|---|---|
| `MONGODB_URI` | — (obligatoria) | Cadena de conexión a Atlas. Sin ella `src/db.js` aborta al arrancar |
| `MONGODB_DB` | `finanzas` | Base de datos dentro del cluster |
| `PORT` | `3000` | Puerto HTTP |
| `AUTH_PROVIDER` | `mongo` | `mongo` (usuarios propios) · `firebase` · `dev` (solo pruebas, confía en el header `x-user-id`) |
| `JWT_SECRET` | — (obligatoria) | Clave para firmar los tokens. Mínimo 32 caracteres |
| `JWT_DURACION` | `30d` | Vigencia del token (formato de `jsonwebtoken`) |
| `MONEDA_BASE_DEFECTO` | `COP` | Moneda principal si el usuario aún no guardó preferencias |
| `FRANKFURTER_API_URL` | `https://api.frankfurter.dev/v2` | API de tasas. Se puede apuntar a un stub en pruebas |
| `REDIS_URL` | *(vacía)* | Caché. Sin valor (o si Redis no responde) la API funciona igual, sin caché |
| `SCHEDULER` | `on` | `on` u `off`: apaga las tareas periódicas (pruebas o proceso aparte) |
| `SCHEDULER_TZ` | `America/Bogota` | Zona horaria para agrupar los días del snapshot de saldos |

Generar un secreto para `JWT_SECRET`:
```bash
node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"
```

### 5. Crear la base de datos (una sola vez)
```bash
npm run init-db
```
Crea `finanzas` con las colecciones del documento (en el mismo orden del JSON), más las que
agregaron las fases nuevas. Es idempotente: si vuelven a correrlo actualiza los validadores
(`collMod`) y crea los índices que falten.

| Colección | Grupo | Para qué | Índice clave |
|---|---|---|---|
| `cuentas` | modificada | Cuentas del usuario; el saldo lo mueve el backend | `uid` · `(uid, id_local)` único parcial |
| `transacciones` | modificada | Ingresos y gastos; también los 2 lados de cada transferencia | `uid,cuenta_id,fecha` · `uid,fecha` · `(uid, id_local)` único parcial · `transferencia_id` · `pago_automatico_id` |
| `transferencias` | modificada | Cabecera de la transferencia (enlaza las 2 transacciones) | `uid,fecha` · `(uid, id_local)` único parcial |
| `categorias` | modificada | 23 categorías del sistema (`uid: null`) + las propias | `uid,tipo_categoria` · `(uid, id_local)` único parcial |
| `presupuestos` | nueva | Límite por categoría y periodo; `gastado` y `estado` se recalculan | `uid,periodo_inicio,periodo_fin` |
| `tasas_cambio` | nueva | Última tasa por par y día, obtenida de Frankfurter | `(moneda_origen, moneda_destino, fecha)` único |
| `notificaciones` | nueva | Avisos `al_limite` / `excedido` de los presupuestos | `uid,leida,creada_en` |
| `preferencias_usuario` | nueva | Moneda principal, umbral de gasto hormiga, % de alerta | `uid` único |
| `transacciones_automaticas` | nueva | Pagos programados que ejecuta el scheduler | `uid,activa,proxima_fecha` |
| `recordatorios` | nueva | Recordatorios; la notificación local la programa el teléfono | `uid,activo,fecha_recordatorio` |
| `saldos_diarios` | nueva | Snapshot diario del patrimonio, lo escribe el scheduler | `(uid, fecha)` único |
| `usuarios` | extra | Login propio: email único + contraseña con bcrypt | `email` único |

Los índices únicos sobre `id_local` son **parciales** (`partialFilterExpression: id_local: {$type: "string"}`):
solo aplican a documentos que traen `id_local`, así los movimientos normales nunca chocan entre sí.
Cada colección tiene además su validador `$jsonSchema` (tipos, `Decimal128` en montos, enums) con
`validationAction: "error"`, y `init-db` siembra las 23 categorías del sistema sin duplicarlas.

### 6. Levantar la API
```bash
npm run dev      # con recarga automática
# o
npm start
```
Prueben con `http://localhost:3000/salud` → `{"ok":true,"auth":"mongo"}`

### 7. Correr la app
```bash
flutter pub get
flutter run                       # emulador Android usa http://10.0.2.2:3000/api
flutter run -d chrome             # web usa http://localhost:3000/api
flutter run --dart-define=API_URL=http://IP-DE-TU-PC:3000/api   # celular físico (misma red wifi)
```

## Caché con Redis (opcional, RF-28)

La API cachea reportes, categorías y tasas de cambio en Redis. Es **opcional**:
sin `REDIS_URL`, o si Redis no responde, todo sigue funcionando sin caché.

```bash
cd backend
docker compose up -d                 # redis:7-alpine en 127.0.0.1:6379
# .env -> REDIS_URL=redis://localhost:6379
npm run dev
docker compose down -v               # detener y borrar la caché
```

| Dato | TTL | Clave | Invalidación |
|---|---|---|---|
| Reportes | 60 s | `byls:rep:<uid>:v<n>:<ruta+query>` | escrituras en transacciones, transferencias, cuentas, categorías, presupuestos, pagos automáticos y preferencias |
| Categorías | 5 min | `byls:cat:<uid>:v<n>:<tipo>:<solo_usuario>` | crear/editar/borrar categorías |
| Tasas de cambio | 1 h | `byls:tasas:v<n>:<filtros>` | `GET ...&actualizar=true`, solo con datos validados de Frankfurter |

La invalidación es por versiones: al escribir se hace `INCR byls:ver:<uid>` (o
`byls:ver:tasas` para las tasas, que son públicas) y las lecturas nuevas usan esa
versión. Las claves viejas caducan solas por su TTL; no se usa `KEYS`/`SCAN`.

`GET /api/tasas-cambio?moneda_origen=USD&moneda_destino=COP&actualizar=true` consulta la API
externa ([Frankfurter](https://frankfurter.dev), gratis y sin clave), hace upsert de la tasa
del día en `tasas_cambio` y la devuelve. Si la API falla y hay una tasa previa, responde esa;
si no hay ninguna, `502`. Para el mismo par (`USD→USD`) devuelve `1` sin consultar.

La carga manual mediante `POST /api/tasas-cambio` está deshabilitada: responde `401`
sin sesión válida y `403` con sesión. No hay roles administrativos implementados;
un JWT, roles en el cuerpo o encabezados del cliente no conceden permiso para escribir
tasas globales. Flutter usa únicamente el `GET` y puede seguir solicitando la
actualización desde Frankfurter, sin elegir la tasa, la fuente ni la fecha almacenada.
Los filtros requieren ambas monedas o ninguna. Las respuestas del proveedor deben
traer el par solicitado, una fecha calendario válida y una tasa numérica, finita,
positiva y representable con la precisión actual; de lo contrario no se guardan.

El contenedor de `docker-compose.yml` corre con AOF y `maxmemory 256mb`/`allkeys-lru` (las
claves de versiones viejas no crecen sin límite) y solo escucha en `127.0.0.1`. El cliente
(`src/cache.js`) se conecta en segundo plano con `connectTimeout` de 2 s y `commandTimeout` de
500 ms: una caché lenta nunca retrasa la respuesta, y cualquier fallo de Redis se degrada a
"sin caché" con un aviso en consola, nunca en un `500`.

## Endpoints

Todas las rutas van bajo `/api` y (menos las de `/api/auth`) piden `Authorization: Bearer <token>`.
La única ruta pública fuera de `/api` es `GET /salud`.

| Recurso | Métodos |
|---|---|
| `/cuentas` | `GET` · `POST` · `GET/PUT/DELETE /:id` · `GET /:id/saldo` · `POST /convertir-divisa` |
| `/transacciones` | `GET ?cuenta_id&categoria_id&tipo&periodo&mes&anio&desde&hasta&incluir_transferencias&limite` · `POST` · `GET/PUT/DELETE /:id` · `DELETE ?cuenta_id` |
| `/transferencias` | `GET ?cuenta_id&cuenta_origen_id&cuenta_destino_id&periodo&desde&hasta` · `GET/POST/DELETE /:id` (no hay `PUT`) |
| `/categorias` | `GET ?tipo&solo_usuario=true` · `POST` · `PUT/DELETE /:id` (solo las propias; no hay `GET /:id`) |
| `/presupuestos` | `GET ?vigentes=true` · `POST` · `GET/PUT/DELETE /:id` · `POST /:id/evaluar` |
| `/pagos-automaticos` | `GET ?activa&cuenta_id` · `POST` · `GET/PUT/DELETE /:id` · `POST /:id/ejecutar` |
| `/recordatorios` | `GET ?activo` · `POST` · `GET/PUT/DELETE /:id` · `PATCH /:id/activo` |
| `/reportes` | `GET /resumen` · `/saldo-diario` · `/categorias` · `/por-cuenta` · `/gastos-hormiga` · `/evolucion-presupuestal` |
| `/notificaciones` | `GET ?leida=false` · `PATCH /:id/leida` · `POST /leer-todas` · `DELETE /:id` |
| `/preferencias` | `GET` · `PUT` |
| `/tasas-cambio` | `GET ?moneda_origen&moneda_destino&actualizar=true` · `POST` deshabilitado (`403` con sesión) |
| `/auth` | `registro` · `login` · `yo` · `recuperar` · `verificar-codigo` · `cambiar-password` (ver más abajo) |

Filtros de fecha (los comparten transacciones, transferencias y casi todos los reportes):
`?periodo=Día|Semana|Mes|Año|Todos` (acepta sin tilde) con `&mes=1-12&anio=2026`, o directamente
`?desde=&hasta=` en ISO 8601. `?limite=` acota transacciones (máx. 5000) y `/reportes/categorias`
(máx. 200).

Parámetros propios de reportes:
- `/resumen`, `/categorias` y `/por-cuenta` aceptan `?cuenta_id=` para limitarse a una cuenta.
- `/categorias` acepta `?tipo=gasto|ingreso` (por defecto `gasto`) y `?limite=`.
- `/gastos-hormiga` acepta `?umbral=` y `?frecuencia_minima=`; si no llegan usa los de
  `preferencias_usuario`.
- `/saldo-diario` acepta `?desde=` y `?zona_horaria=` (por defecto `America/Bogota`).

Reglas importantes:
- **El saldo lo mueve el backend.** Crear, editar o borrar un movimiento o una transferencia
  actualiza `cuentas.saldo` en la misma sesión transaccional, así que la app ya no lo calcula.
- Cada transferencia crea 2 transacciones `tipo: "transferencia"` enlazadas. `GET /transacciones`
  no las muestra a menos que se pida `?incluir_transferencias=true`, y no se pueden editar ni
  borrar por `/:id` (responde `409`: se hace desde `/transferencias`).
- Borrar una cuenta borra en cascada sus movimientos, sus transferencias (devolviendo el saldo a
  la otra cuenta) y sus pagos automáticos.
- Cada gasto vuelve a evaluar los presupuestos de esa fecha y crea notificaciones `al_limite` / `excedido`.
- `id_local` vuelve idempotentes los `POST` de `transacciones`, `cuentas`, `categorias` y
  `transferencias`: un reintento con el mismo `id_local` devuelve `200` con el documento ya
  creado (sin mover saldos ni duplicar) en vez de `201`. Los documentos sin `id_local` no
  chocan entre sí gracias al índice único parcial.
- `GET /reportes/por-cuenta` es el pastel real por cuenta (RF-24): agrupa ingresos/gastos
  por `cuenta_id` y trae `nombre_cuenta`, `moneda`, `saldo`, etc. con `$lookup`.
- `POST /cuentas/convertir-divisa` pasa cuentas, movimientos, transferencias y pagos
  automáticos a la nueva moneda. `monto_base` se conserva en la moneda principal y
  `tasa_aplicada` se reescala (`1/tasa` si no había), así los reportes históricos no cambian.

## Pagos automáticos y scheduler

`transacciones_automaticas` guarda los pagos programados (`frecuencia`: `unica`, `diaria`,
`semanal`, `mensual` o `anual`; `proxima_fecha` es la ocurrencia pendiente).

- `backend/src/scheduler.js` corre cada minuto al levantar `server.js` (con una primera pasada
  inmediata): ejecuta las ocurrencias vencidas (con *catch-up* si el servidor estuvo apagado) y
  actualiza el snapshot de `saldos_diarios` del día. Se apaga con `SCHEDULER=off`
  (`SCHEDULER_TZ` define la zona para agrupar los días, por defecto `America/Bogota`).
- Si un ciclo tarda más de un minuto, el siguiente se salta (no se solapan). Cada pasada toma
  hasta 100 pagos vencidos y hasta 366 ocurrencias atrasadas por pago.
- Cada ocurrencia crea una transacción normal con `pago_automatico_id` e
  `id_local = auto-<id>-<aaaa-mm-dd>`. El índice único de `transacciones` hace que
  reintentos o dos instancias del backend nunca dupliquen el saldo.
- `POST /api/pagos-automaticos/:id/ejecutar` ejecuta la ocurrencia pendiente (no "ahora"),
  para que la ejecución manual también sea idempotente.
- Si la cuenta del pago ya no existe, el pago se desactiva solo en lugar de reintentar cada minuto.
- `GET /api/reportes/saldo-diario` lee `saldos_diarios`; si el historial no está completo
  (transacciones anteriores al scheduler) lo calcula con la aggregation original y
  rellena solo los días que falten, sin pisar los snapshots ya guardados.
- En la app, la pantalla de pagos programados crea el pago en el backend y deja la
  notificación local únicamente como recordatorio.

## Modo offline (RF-29/RF-30)

El modo offline vive en la app (`lib/services/offline/`); el backend solo aporta el contrato de
idempotencia que hace seguros los reintentos.

**En la app**
- `AlmacenLocal`: caché JSON de las respuestas `GET` en `SharedPreferences`, separada por usuario
  y con clave derivada de ruta + query. `/auth/*` nunca se cachea (un `401` no se puede enmascarar).
- `ColaSincronizacion`: outbox persistente (también por usuario) con las escrituras que no llegaron.
- `ActualizacionOptimista`: al encolar, aplica el cambio sobre la caché (saldo incluido) para que
  la UI no muestre datos viejos.
- `SyncService`: escucha la conectividad y, al volver la red, reenvía la cola en orden; reescribe
  el `id_local` temporal por el `_id` real que asigna el backend (así una cuenta creada offline se
  puede usar en una transacción posterior), refresca las consultas cacheadas al terminar y muestra
  el estado en el `SyncBanner` del home. Con `401`, `5xx` o red caída conserva la cola; con un `4xx`
  de validación descarta solo esa operación. Al cerrar sesión borra cola y caché del usuario.
- Solo se encolan escrituras de `/transacciones`, `/transferencias`, `/cuentas` y `/categorias`.
  Quedan fuera `/auth`, `/cuentas/convertir-divisa`, `PATCH` (notificaciones y recordatorios),
  pagos automáticos, presupuestos y preferencias: sin red fallan con un error claro en vez de
  quedar en la cola.

**Lo que garantiza el backend**
- `id_local` (string) en `cuentas`, `transacciones`, `transferencias` y `categorias`, con índice
  único parcial por `(uid, id_local)`. La app genera un UUID v4 en cada `POST` encolable.
- Reintentar un `POST` con el mismo `id_local` devuelve `200` con el documento existente en vez de
  `201`, sin mover saldos ni crear duplicados. Un `POST` nuevo responde `201`.
- Los movimientos que genera el scheduler usan un `id_local` determinista, así que también son
  idempotentes sin intervención de la app.

## Autenticación (usuarios en MongoDB)
Colección adicional `usuarios` (email único + contraseña cifrada con bcrypt). El backend entrega
un token JWT que la app guarda en el dispositivo y envía en `Authorization: Bearer <token>`.

| Ruta | Para qué |
|---|---|
| `POST /api/auth/registro` `{ email, password }` | Crea el usuario y devuelve `{ token, usuario }` |
| `POST /api/auth/login` `{ email, password }` | Inicia sesión |
| `GET /api/auth/yo` | Valida el token guardado |
| `POST /api/auth/recuperar` `{ email }` | Deshabilitado: `503`, sin generar ni entregar códigos |
| `POST /api/auth/verificar-codigo` `{ email, codigo }` | Deshabilitado: `503`, nunca inicia sesión |
| `POST /api/auth/cambiar-password` `{ nueva }` | Cambia la contraseña (requiere sesión) |

### Recuperación: mitigación temporal BYLS-H02

No existe infraestructura de entrega de correo ni un estado de correo verificado
en los usuarios actuales. No se añadieron proveedores, dependencias ni variables
de configuración nuevas. Los dos endpoints devuelven el mismo `503` y mensaje,
sin distinguir cuentas existentes, validar códigos, consultar MongoDB o emitir JWT.
Flutter informa esta indisponibilidad, deshabilita el formulario y tampoco acepta
el contrato antiguo `{ token, usuario }` como resultado de verificar un código.

Los campos legados `codigo_recuperacion_hash` y `codigo_recuperacion_expira` se
conservan por compatibilidad, pero se ignoran incluso si contienen un código vigente.
No se modifican datos existentes. No hay intentos de verificación aceptados; por eso
esta mitigación no implementa un contador de intentos ni un restablecimiento completo.

Antes de habilitar el flujo será necesario:

- Aprobar e integrar un canal de entrega confiable y verificar la titularidad del
  destino, incluyendo un procedimiento para usuarios existentes sin correo verificado.
- Generar credenciales criptográficas de vigencia limitada, almacenar solo su hash
  y aplicar límites persistentes de solicitudes e intentos, sin enumeración de cuentas.
- Usar una autorización exclusiva de restablecimiento que no permita acceso financiero;
  consumirla atómicamente al cambiar la contraseña, impedir carreras y reutilización.
- Invalidar los códigos legados y probar entrega, vencimiento, concurrencia, consumo
  y aislamiento de la autorización en un entorno desechable antes de habilitarlo.

La mitigación no revoca JWT de sesión emitidos anteriormente por el flujo antiguo:
son indistinguibles de otras sesiones con el contrato existente. No se implementó
revocación global ni se alteró el login, el registro o el cambio autenticado de contraseña.

`AUTH_PROVIDER=firebase` queda disponible si luego quieren cumplir RF-01 al pie de la letra
(requiere `firebase-admin` y credenciales de aplicación por defecto). `AUTH_PROVIDER=dev` solo
para pruebas locales: confía en el header `x-user-id` y no valida nada.

## Pruebas
Las comprobaciones de handlers con dobles pueden ejecutarse sin MongoDB,
dependencias instaladas, archivo `.env` ni red:
```bash
cd backend
node --test test/recovery-disabled.test.js
```
No validan el enrutamiento HTTP ni la criptografía JWT real. La suite de integración
completa incluye pruebas de códigos legados, concurrencia y acceso financiero; usa
`dropDatabase()` y solo debe ejecutarse después de verificar que el servidor y la
base de datos son inequívocamente aislados y desechables. El nombre que contiene
`test`, por sí solo, no garantiza ese aislamiento.

Necesitan un MongoDB local con replica set (las sesiones transaccionales lo exigen):
```bash
MONGODB_URI="mongodb://127.0.0.1:27017/?replicaSet=rs0" MONGODB_DB=finanzas_test npm test
```
- `MONGODB_DB` debe contener `test`: es una comprobación adicional del arranque,
  no una garantía de aislamiento del servidor.
- Las pruebas fuerzan `REDIS_URL=""` (sin caché) y levantan un stub HTTP local para
  `FRANKFURTER_API_URL`, así que no necesitan ni Redis ni internet.
- `npm test` corre `node --test test/*.test.js` (runner nativo de Node, sin frameworks extra).
