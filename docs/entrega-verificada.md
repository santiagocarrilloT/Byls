# Entrega web verificada — 15 de diciembre de 2026 UTC

Estado: **LISTO PARA ENTREGA académica web**. No certifica un despliegue comercial
ni una compilación Android. Verificación realizada sobre la rama
`integration/estabilizacion-colaborativa`, conservando `5eb1844` y el merge
colaborativo `0a103db`.

## Correcciones finales indispensables

- La comprobación real en Chromium detectó que `digitsOnly` convertía `200.25`
  en `20025`. Se retiró ese filtro de creación/edición de movimientos y
  transferencias. El validador decimal existente sigue rechazando formatos
  ambiguos; se añadió su ayuda a los campos. Cuatro regresiones nuevas verifican
  el texto tecleado y el JSON enviado, sin modificar expectativas anteriores.
- El release anterior no tenía `API_URL`. Se regeneró con
  `https://localhost:8443/api` y CanvasKit local. El ejecutor de demostración sirve
  frontend y la API Express existente con TLS real y `NODE_ENV=production`.
- Se retiraron dos artefactos ya versionados por error: el reporte generado de
  Gradle y `node_modules/.package-lock.json`. No se versionan build ni dependencias.

## Evidencia funcional

MongoDB 8.0 exclusivo de demostración, replica set, tmpfs, puerto aleatorio en
loopback; identidad del proceso comprobada antes de inicializar la base vacía.
Sin Atlas, Redis, scheduler ni cotizaciones externas. Datos inventados, cuentas COP.
El cierre se volvió a ejecutar después de ajustar la espera de retirada de Docker
`--rm`: ambos contenedores de demostración quedaron retirados y la comprobación
finalizó correctamente. El navegador temporal también quedó cerrado.

**API real:** 32 peticiones `fetch` desde Chromium contra el servidor HTTPS.
Registro y login, dos cuentas, ingreso, gasto, transferencia, edición y borrado,
presupuesto, reportes y conservación tras reautenticación. Además: reintento
idempotente, acceso ajeno 404 y JWT anterior rechazado con 401 después del cambio
de contraseña. En este recorrido API el cierre se simula retirando el token;
el cierre real del cliente se comprobó por separado en la interfaz.

**Interfaz real del release:** registro, dos cuentas, ingreso y gasto con punto
decimal, transferencia, edición del gasto, eliminación y reversión, creación de
presupuesto, consulta de reportes, cierre mediante el perfil y login mediante el
formulario. Tras reingresar se ven las cuentas y el presupuesto conservados.
Se guardaron capturas y respuestas HTTP sin tokens. No hubo excepciones JavaScript
ni fallos de red de la aplicación durante ese recorrido conectado.

**Offline real en Chromium:** con red desactivada se encoló un gasto de `1.25`;
el cierre desde el perfil conservó la cola byte a byte. Al restablecer la red y
volver a ingresar se vació tras confirmar una única transacción. Una consulta API
independiente comprobó un solo movimiento y saldo `1099.05`; se eliminó esa fixture
y se verificó la vuelta a `1100.3`, sin alterar el presupuesto ni la transferencia.
No hubo recursos locales con respuesta HTTP >=400 en la comprobación final.

| Paso comprobado en API y en interfaz | Banco COP | Efectivo COP |
| --- | ---: | ---: |
| Cuentas iniciales | 1000.1 | 0 |
| Ingreso 200.25 | 1200.35 | 0 |
| Gasto 50.15 | 1150.2 | 0 |
| Transferencia 100.05 | 1050.15 | 100.05 |
| Editar gasto a 60.15 | 1040.15 | 100.05 |
| Eliminar gasto y revertir | 1100.3 | 100.05 |
| Cerrar y volver a ingresar | 1100.3 | 100.05 |

Se revisaron las rutas de escritura, modelos y cola utilizados: importes textuales
y cálculo autoritativo decimal; los `Number` restantes en las rutas comprobadas
son contadores, filtros o fechas. Los getters `double` de modelos son visuales;
los métodos antiguos de ajuste de saldo son inactivos y la conversión masiva sigue
restringida. No se habilitaron tasas ficticias ni mezcla de monedas sin cotización.

## Validaciones ejecutadas nuevamente

| Validación | Resultado |
| --- | --- |
| Backend unitario, dinero, autenticación, aislamiento e integración MongoDB | 103/103, cero omitidas |
| Flutter Test, incluida regresión de formularios y suites offline | 97/97 |
| Dart puro | 26/26 |
| Flutter Analyze | Cero errores y advertencias; 99 observaciones informativas |
| Web release con API_URL HTTPS y recursos locales | Compilación exitosa y ejecución real en Chromium |
| npm ci desde lockfile, directorio vacío, caché offline | 249 paquetes instalados |
| git diff --check | Sin errores |

Total: **226 comprobaciones automatizadas aprobadas**. Analyze devuelve código 1
por sus observaciones informativas. npm omite por su política el postinstall de
`protobufjs`, de Firebase opcional. Las pruebas Flutter necesitaron sockets locales
fuera del sandbox. No se quitaron guardas ni se modificaron permisos globales.

Integración destructiva ejecutada exclusivamente mediante `byls-integration-v2.sh`;
la evidencia de la repetición está en `/tmp/byls-integration-k9VINHYa/` y confirma
tmpfs, replica set, identidad y retirada del contenedor. La ejecución previa
`/tmp/byls-integration-J1qidiAP/` también contiene 103 aprobadas. Los logs finales,
capturas y scripts temporales de comprobación se conservan en el respaldo externo.

## Reproducir la entrega

Desde la raíz del repositorio, con Flutter 3.47.7 / Dart 3.13.5, Node >=26,
npm 11, Docker local y OpenSSL:

```bash
npm --prefix backend ci --no-audit --no-fund
flutter pub get --enforce-lockfile
flutter build web --release --no-web-resources-cdn --dart-define=API_URL=https://localhost:8443/api
node tool/demo-local.cjs
```

El último comando inicia MongoDB, inicializa el esquema y arranca backend y
frontend juntos en **https://localhost:8443**. No ejecutar otro `npm start`.
Aceptar el certificado autofirmado únicamente en localhost para esta demostración.
El ejecutor imprime su ruta, ignora `.env` y fija sus variables aisladas; consultar
el [README](../README.md#demostración-web-local-con-https) para la lista completa.
API compilada: `API_URL=https://localhost:8443/api`. Artefacto: `build/web/`.
Ctrl+C elimina el MongoDB efímero; el cierre de sesión no detiene la base.

## Límites y Git

No quedan bloqueantes conocidos del recorrido web verificado. Limitaciones no
bloqueantes: Android SDK ausente, certificado local autofirmado, sesión solo en
memoria, caché sin cifrado integral y datos de demo efímeros. Recuperación por
correo, carga manual de tasas, conversión masiva y cambio de moneda contable
permanecen restringidos. Los históricos patrimoniales no verificables no se
inventan. Esas limitaciones están documentadas en el README y se conservan los
rechazos explícitos existentes del cliente/API.

`git fetch origin` se completó sin nuevos cambios remotos: `origin/main` sigue
en `b39567c`. Los merges de los demás desarrolladores son ancestros de la rama.
`main` original sigue en `89bc94c`, con su trabajo pendiente preexistente intacto;
se comprobaron hashes de sus 303 archivos/enlaces. `git fsck` no detectó corrupción
(solo un árbol no referenciado anterior). No se hizo push, force push ni cambios
en main. El respaldo final incluye bundle, fuentes, estado pendiente original,
artefacto, evidencia y manifiesto SHA-256; el respaldo anterior se conserva.

Publicar únicamente cuando el responsable lo decida:

```bash
git push -u origin integration/estabilizacion-colaborativa
```

Título PR: **Cerrar estabilización y verificar entrega web HTTPS**.

Descripción: Integra la estabilización colaborativa de seguridad, dinero exacto
y sincronización sin pérdidas. Corrige la eliminación de decimales en los
formularios y deja una demostración HTTPS aislada y reproducible. Validación:
103 pruebas backend/MongoDB, 97 Flutter y 26 Dart aprobadas; Analyze sin errores,
release web y recorrido real en Chromium verificados. Android no verificado por
ausencia del SDK. Se conservan las restricciones de funcionalidades inseguras.
