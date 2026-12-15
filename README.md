# Byls

Aplicación de finanzas personales con Flutter/Dart, Express/Node.js y MongoDB
Decimal128. Incluye cuentas, ingresos y gastos, transferencias, presupuestos,
reportes, pagos programados y cola offline por usuario. Redis es opcional.

## Entorno reproducible

- Flutter **3.47.7**, Dart **3.13.5**; usar el mismo SDK en todo el equipo.
- Node.js **26** (validado con 26.13.0), npm 11; MongoDB **8.0 con replica set**.
- Docker local para la integración desechable. Android SDK/JDK para APK;
  herramientas web de Flutter para navegador.

El lockfile se alineó con el SDK disponible: `test_api 0.7.14 → 0.7.12` y retirada
exclusiva de su dependencia `listen`. No hubo actualización masiva de paquetes.
FVM no es obligatorio; no versionar enlaces absolutos de otros equipos.

## Instalar y ejecutar

```bash
npm --prefix backend ci --no-audit --no-fund
flutter pub get --enforce-lockfile
```

Configura un `backend/.env` local siguiendo `.env.example`, sin subir secretos.
Consulta [backend/README.md](backend/README.md) para las variables y el esquema.
El backend se inicia **desde backend** para cargar ese archivo:

```bash
cd backend
# Solo para una base NUEVA, exclusiva y cuyo destino hayas revisado:
# npm run init-db
npm start
```

El arranque comprueba índices de idempotencia y validadores decimales sin modificar
la base. Una instancia sin el esquema requerido no arranca silenciosamente.
No ejecutar `init-db` contra datos existentes sin revisión y autorización.

```bash
# Desarrollo: emulador Android -> http://10.0.2.2:3000/api
flutter run
# Navegador con backend local:
flutter run -d chrome --dart-define=API_URL=http://localhost:3000/api
```

HTTP se admite solo en debug con destino local/privado. En release se exige
`API_URL` HTTPS explícita. El backend en `NODE_ENV=production` también exige HTTPS;
un proxy local autorizado puede usar `TRUST_PROXY=loopback`.

## Contrato y límites de entrega

- Backend y frontend deben desplegarse juntos: los importes JSON son **cadenas
  decimales**, también en modelos, formularios y cola. Hasta seis decimales efectivos,
  magnitud absoluta menor que 10^18. Las tasas tienen escala independiente.
  Solo se admiten números JSON legados si su token es un entero seguro sin exponente.
- El núcleo decimal hace cálculos autoritativos exactos y HALF_EVEN al convertir.
  Los `double` quedan para gráficos, proporciones y compatibilidad visual.
  [Contrato monetario](docs/contrato-monetario.md).
- Registro/login y cambio de contraseña usan bcrypt y JWT versionados. Cambiar
  contraseña invalida todas las sesiones; JWT antiguos sin versión requieren login.
- **La sesión es solo en memoria**: al reiniciar hay que ingresar nuevamente.
  Se eliminan JWT antiguos de SharedPreferences. No se simula almacenamiento seguro
  persistente mientras no pueda integrarse y validarse el plugin de plataforma.
- La cola se conserva al cerrar sesión, por usuario, también ante 4xx o corrupción.
  La confirmación y los identificadores dependientes se guardan juntos. Un rechazo
  detiene la sincronización y requiere revisión; no se descarta automáticamente.
  Reautenticar con el mismo usuario permite recuperar su cola.
- La caché y la cola financiera siguen en almacenamiento local **sin cifrado integral**;
  el aislamiento lógico por usuario no sustituye cifrado del dispositivo.
- Sin conexión, las transferencias requieren cuentas conocidas de la **misma moneda**.
  Transferencias entre monedas distintas requieren red y cotizaciones verificables.
- La recuperación de contraseña está deshabilitada por defecto y en producción;
  solo se habilita en la demostración aislada descrita abajo. La escritura manual
  de tasas, conversión masiva y cambio de moneda contable siguen deshabilitados.
- El gráfico histórico patrimonial no ofrece snapshots antiguos no verificables.
  El resumen y reportes de movimientos continúan disponibles; una mezcla histórica
  de monedas base se rechaza explícitamente, sin inventar conversiones.
- No se reparan históricos ni se migran datos reales automáticamente. Las colas
  antiguas con números inseguros se conservan, pero requieren revisión antes de reenviar.

## Validar de forma segura

```bash
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
# Verificación Dart pura, sin sockets ni plugins:
dart tool/verificar_dinero.dart
# Node aislado, sin MongoDB ni red:
node --test backend/test/money.test.js backend/test/recovery-disabled.test.js backend/test/mongo-isolation.test.js backend/test/executor-cleanup.test.js backend/test/delivery.test.js
# Todas las suites, incluida integración, SOLO con MongoDB desechable:
node_para_pruebas=$(command -v node)
env -i PATH=/usr/local/bin:/usr/bin:/bin /bin/bash --noprofile --norc ./byls-integration-v2.sh "$node_para_pruebas"
```

**No ejecutar `npm test` contra una conexión existente.** La integración ejecuta
`dropDatabase()`. El ejecutor crea MongoDB 8.0 nuevo, replica set, tmpfs y puerto
aleatorio en loopback; verifica identidad del proceso, base vacía y URI, restringe
las conexiones y limpia exclusivamente su contenedor. La suite rechaza iniciarse
sin esas guardas. No basta con incluir `test` en el nombre de la base.

La instalación npm se verificó desde el lockfile en un directorio vacío con
`npm ci --offline --no-audit --no-fund`, usando la caché disponible. La política
de npm omitió el único lifecycle de `protobufjs`, transitivo de Firebase opcional;
no compila binarios ni afecta el proveedor Mongo. La instalación normal del equipo
puede usar la red con el comando de instalación indicado arriba.

## Compilar

```bash
# Artefacto release para la demostración HTTPS local de abajo:
flutter build web --release --no-web-resources-cdn --dart-define=API_URL=https://localhost:8443/api
# Para otro despliegue, recompilar con su API_URL HTTPS real.
```

Artefacto web: `build/web/` (ignorado por Git). `API_URL` se fija al compilar;
servir un release sin esa variable o apuntarlo a HTTP no permite usar la API.
`--no-web-resources-cdn` incluye CanvasKit local para esta demostración.
La compilación Android debug se describe al final de este README; la prueba física
requiere un celular conectado y autorizado.

## Demostración web local con HTTPS

Requisitos adicionales: Docker local accesible sin sudo y OpenSSL. Desde la raíz,
después de instalar dependencias y compilar el release anterior:

```bash
node tool/demo-local.cjs
# Abrir https://localhost:8443
```

El comando inicia, en orden, MongoDB 8.0 desechable con replica set y tmpfs,
comprueba identidad del proceso y base vacía, inicializa índices/validadores y
sirve la API Express y `build/web/` bajo el mismo origen HTTPS en loopback.
No necesita otro `npm start` ni servidor de frontend; no utiliza `backend/.env`.
Frontend y API comparten origen, por lo que no requieren excepciones CORS ni un
proxy que simule HTTPS. El middleware mantiene `NODE_ENV=production` y recibe TLS
real. `10.0.2.2` no interviene en la web.

El certificado es autofirmado, temporal y solo para localhost. Aceptar su aviso
en el navegador **solo para esta demostración local**, o confiar en el certificado
`cert.pem` cuya ruta imprime el comando. No desactivar la validación TLS global.
El puerto 8443 debe estar libre. Los recursos y la API usan ese mismo certificado.

Variables que el ejecutor fija sin heredar servicios externos:
`MONGODB_URI` (puerto Docker aleatorio en 127.0.0.1), `MONGODB_DB` (nombre exclusivo),
`JWT_SECRET` (aleatorio, solo en memoria), `AUTH_PROVIDER=mongo`,
`NODE_ENV=production`, `REDIS_URL=` y `SCHEDULER=off`,
`MONEDA_BASE_DEFECTO=COP`, `TZ=America/Bogota`, `SCHEDULER_TZ=America/Bogota` y
`FRANKFURTER_API_URL=http://127.0.0.1:1/v2` (sin servicio de cotizaciones).
Usar dos cuentas COP y datos inventados; no se necesitan tasas ni servicios reales.

Registrar un correo de demostración (por ejemplo `demo@example.invalid`) y una
contraseña nueva de al menos seis caracteres. Crear cuentas, ingreso, gasto y
transferencia; editar/eliminar un movimiento, consultar presupuesto y reportes.
Cerrar sesión y volver a entrar conserva los datos durante la ejecución.
**Ctrl+C elimina exclusivamente el contenedor creado; los datos de demo son
efímeros y no se conservan al detener MongoDB.** El ejecutor no llama `dropDatabase()`.
Las pruebas destructivas siguen ejecutándose exclusivamente mediante
`byls-integration-v2.sh`, nunca contra este servidor de demostración.


## Recuperación de contraseña en demostración aislada

No requiere correo ni servicios externos. Está deshabilitada por defecto. Para
habilitarla, compila el frontend como se indica arriba y, desde la raíz, ejecuta:

```bash
NODE_ENV=development PASSWORD_RECOVERY_DEMO=true node tool/demo-local.cjs
# Abrir https://localhost:8443 y aceptar el certificado únicamente para localhost.
```

Este ejecutor ignora `.env`, crea MongoDB nuevo con tmpfs y replica set, verifica
la identidad del proceso y la base vacía, y solo entonces autoriza la recuperación.
La variable sola **no habilita** el backend normal (`npm start`), Atlas ni bases
compartidas. `NODE_ENV=production` nunca permite este modo. No cambiar las guardas
ni reutilizar credenciales del equipo. Sin la variable, la demo sigue usando su
modo HTTPS de producción y la recuperación devuelve 503.

1. Registra un usuario ficticio en esa demo; después cierra sesión.
2. Pulsa «¿Olvidaste tu contraseña?» e introduce el correo del usuario ficticio.
3. Copia el código de seis dígitos mostrado en la consola del ejecutor e introdúcelo
   en el diálogo. Los correos desconocidos reciben la misma respuesta y un código
   ficticio en consola; no se informa si están registrados.
4. Introduce y confirma una contraseña nueva; vuelve a iniciar sesión normalmente.

El código vence a los cinco minutos, se guarda con bcrypt, admite cinco intentos
como máximo y solo puede verificarse una vez. La verificación entrega un permiso
aleatorio de un solo uso, almacenado con hash, que vence al mismo tiempo que el
código y sirve exclusivamente para `POST /api/auth/restablecer-password`.
No es un JWT ni inicia sesión. El restablecimiento usa bcrypt, incrementa
`session_version` e invalida las sesiones anteriores. Una nueva solicitud invalida
los códigos y permisos anteriores. Los tres endpoints reutilizan el limitador de
autenticación. No se muestran contraseñas en consola.

Los endpoints existentes son `/api/auth/recuperar` y `/api/auth/verificar-codigo`.
El permiso se pasa al formulario sin guardarlo en la cola ni en SharedPreferences;
no se convierte en una sesión de usuario. Ctrl+C elimina la base desechable, incluidos sus usuarios.
Para probar, usar exclusivamente `byls-integration-v2.sh`; nunca `npm test` con el
`.env` real. Las pruebas Flutter simulan el transporte y no conectan a Atlas.


## APK Android para demostración en un celular

Usar Android SDK Command-line Tools, Platform Tools, plataforma Android 36,
Build Tools 36.0.0 y NDK 28.2.13676358. El wrapper del proyecto selecciona
Gradle 9.3.1; no se necesita Android Studio ni un emulador. Java debe ser
compatible con ese wrapper (el entorno dispone de OpenJDK 25). Flutter debe
estar en el PATH; en el entorno de entrega está en
`/tmp/byls-flutter-3.47.7/bin/flutter`. Algunos plugins también requieren la
plataformas Android 34 y 35, que Gradle instala al compilar con las licencias aceptadas.

Desde la raíz, con el celular y computador en la misma red Wi-Fi:

```bash
export ANDROID_HOME="$HOME/Android/Sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
# En equipos con memoria limitada, como el de esta entrega:
export GRADLE_OPTS="-Dorg.gradle.workers.max=1 -Dorg.gradle.jvmargs=-Xmx1536m"
export PATH="$ANDROID_HOME/platform-tools:$PATH"
# Consultar la IP Wi-Fi actual del computador:
ip -4 route get 1.1.1.1
# Esta demostración utiliza el puerto 3001; el 3000 ya estaba ocupado.
(cd backend && NODE_ENV=development SCHEDULER=off PORT=3001 npm start)
# En otra terminal, con la IP actual de este equipo:
flutter build apk --debug --no-pub \
  --target-platform android-arm,android-arm64 \
  --dart-define=API_URL=http://192.168.101.12:3001/api
```

El backend carga `backend/.env`; esas credenciales no son recursos de Flutter y
no deben copiarse al APK. El celular usa la IP del computador, no `localhost`
ni `10.0.2.2`. Comprobar desde su navegador
`http://192.168.101.12:3001/salud`. Si cambia la IP, recompilar con la nueva.
Mantener `SCHEDULER=off`; no ejecutar inicializadores ni pruebas destructivas
sobre Atlas. La recuperación por consola sigue reservada a la demo desechable.

APK debug generado y firmado: **118028915 bytes (112.6 MiB)**, ARM de 32 y 64
bits, Android 7/API 24 o superior. Se comprobaron el permiso de Internet, HTTP
solo en debug, la URL de API compilada y la ausencia de `.env`, URI, contraseñas
de MongoDB/Redis y `JWT_SECRET` del servidor. No había celular USB conectado:
la instalación y el recorrido físico siguen pendientes.

Artefacto: `build/app/outputs/flutter-apk/app-debug.apk`. En este entorno, para
evitar la cuota y el uso de RAM de `/tmp`, `build` es un enlace local a
`~/.cache/byls-build-20261215`; conserva también los artefactos web anteriores.
El enlace y los artefactos están ignorados por Git.
Activar depuración USB y aceptar la autorización del computador en el celular:

```bash
adb devices -l
# Solo cuando aparezca con estado device:
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell am start -n com.example.byls_app/.MainActivity
```

También puede copiarse el APK al celular e instalarlo autorizando esa fuente.
El manifiesto debug permite HTTP y el cliente solo lo admite para destinos
locales/privados; release conserva HTTP deshabilitado y exige API HTTPS.

Para generar posteriormente release, fijar `API_URL` a la dirección HTTPS real
acordada por el equipo, sin credenciales de MongoDB, Redis ni secretos JWT:

```bash
flutter build apk --release \
  --dart-define=API_URL="${API_URL:?Define la URL HTTPS real del backend}"
```

La configuración actual firma release con la clave debug para demostración
académica; no constituye una publicación en Google Play. El backend de producción
requiere `NODE_ENV=production` y terminación TLS; `TRUST_PROXY=loopback` únicamente
con un proxy local controlado.
