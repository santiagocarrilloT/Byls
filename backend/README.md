# Backend de Byls

Express sobre MongoDB Decimal128. Autenticación propia bcrypt/JWT; Redis opcional;
Frankfurter como proveedor de cotizaciones. La app no usa Supabase como backend.
La instalación general, pruebas y compilación están en el [README principal](../README.md).

## Requisitos y configuración

Node.js **26 o superior**, MongoDB **8.0 con replica set** y esquema inicializado.
Node 26 es la línea validada y permite preservar el token original en el reviver
JSON (`context.source`), sin convertir una tasa binaria ya redondeada a texto.
`bignumber.js 9.3.1` es dependencia directa fijada.

Ejecutar desde `backend/`. `dotenv` carga `.env` sin sobrescribir variables ya
exportadas. Nunca versionar este archivo ni usar credenciales reales en pruebas.

| Variable | Uso |
| --- | --- |
| `MONGODB_URI` | Obligatoria; destino revisado explícitamente por el operador. |
| `MONGODB_DB` | Nombre de base; el valor legado por defecto es `finanzas`. Configurarlo explícitamente. |
| `JWT_SECRET` | Secreto privado aleatorio de al menos 32 caracteres; sin valor predeterminado. |
| `AUTH_PROVIDER` | `mongo`, predeterminado y proveedor de entrega. |
| `JWT_DURACION` | Duración de sesión; por defecto 12 horas. |
| `NODE_ENV` | `development` local; `production` exige HTTPS. |
| `TRUST_PROXY` | Solo `loopback` si existe proxy local controlado que termina TLS. |
| `PORT` | Puerto local del proceso; por defecto 3000. |
| `REDIS_URL` | Opcional; vacío deshabilita Redis. |
| `SCHEDULER` | `off` desactiva pagos/snapshots; por defecto activo. |
| `SCHEDULER_TZ` | Zona horaria contable del scheduler. |
| `MONEDA_BASE_DEFECTO` | Moneda contable predeterminada, COP si no se configura. Mantener estable. |
| `FRANKFURTER_API_URL` | Proveedor controlado por servidor; por defecto HTTPS oficial. Stub loopback solo en pruebas. |
| `PASSWORD_RECOVERY_DEMO` | Solo `true` en el ejecutor desechable autorizado; deshabilitado por defecto, en producción y en el backend normal. |
| `ALLOW_DEV_AUTH` | No usar en entrega. Proveedores alternativos requieren `development` y valor `true`. |

No abrir Atlas a todas las IP como solución de instalación. No ejecutar migraciones
ni inicializadores contra una base existente sin revisión. Para una **base nueva y
exclusiva**, verificar URI y nombre antes de `npm run init-db`; crea validadores,
índices y categorías. `npm start` solo comprueba el esquema y falla si faltan las
garantías básicas, sin modificarlo.

## Contrato activo

Todos los recursos financieros están bajo `/api` y requieren el JWT del login.
Las búsquedas utilizan el usuario autenticado; el cliente no selecciona su identidad.
Los importes se reciben/devuelven como cadenas decimales. Compatibilidad numérica
limitada a tokens enteros seguros. No se añade un árbol duplicado de rutas v2.
El frontend anterior que envía decimales JSON numéricos debe actualizarse junto al
backend; recibe 400 en lugar de perder precisión silenciosamente.

| Recurso | Comportamiento |
| --- | --- |
| `/auth/registro`, `/auth/login` | Públicos, límite 20 intentos/IP/ruta/minuto en memoria. |
| `/auth/yo`, `/auth/cambiar-password` | JWT versionado y usuario existente. Cambiar contraseña incrementa versión atómicamente. |
| `/auth/recuperar`, `/auth/verificar-codigo` | 503 por defecto; códigos de 5 minutos y permisos restringidos solo en demo aislada. |
| `/auth/restablecer-password` | Consume permiso de un solo uso; cambia contraseña y revoca sesiones. Nunca emite JWT. |
| `/cuentas` | CRUD; ajuste de saldo transaccional; no cambia moneda existente. |
| `/transacciones` | Ingresos/gastos positivos; reversiones exactas; transferencias se gestionan por su recurso. |
| `/transferencias` | Débito/crédito atómicos, importes por cada moneda y reversión almacenada. |
| `/pagos-automaticos` | Programación, edición y ejecución idempotente por ocurrencia. |
| `/presupuestos` | Periodo válido, moneda contable, evaluación exacta y avisos sin duplicación por estado. |
| `/reportes` | Resumen, categorías, cuentas, gastos hormiga y evolución; rechazo explícito de monedas base mezcladas. |
| `/categorias`, `/recordatorios`, `/notificaciones`, `/preferencias` | Recursos propios; categorías del sistema visibles para consulta. |
| `/tasas-cambio` | GET autenticado; actualización desde proveedor validado. POST siempre 403. |

`id_local` estable evita duplicar cuentas, movimientos y transferencias mediante
índices únicos. Presupuestos y programación de pagos admiten `id_local` con clave
primaria derivada de usuario/tipo/intención; no requieren migración adicional.
Un reintento concurrente de un movimiento puede recibir 409 y debe conservar su
misma clave: el siguiente intento recupera el documento previamente confirmado.

Las tasas expresan destino/origen. Falta de cotización nunca equivale a tasa 1
entre monedas distintas. Solo se consumen cotizaciones `fuente=frankfurter`.
La conversión inversa utiliza la tasa original sin doble redondeo.

Se restringen por seguridad `/cuentas/convertir-divisa` y cambio de moneda contable
(409). `/reportes/saldo-diario` devuelve lista vacía y cabecera
`X-Byls-History-Status: unavailable`; no repara ni presenta históricos dudosos.
Los snapshots actuales pueden generarse, pero no certifican periodos pasados.

## Sesiones y límites residuales

JWT HS256 con issuer, audiencia y versión; usuarios sin contador se consideran
versión cero. JWT anteriores sin esos campos se rechazan. Un cambio de contraseña
invalida todas las sesiones, incluida la que solicitó el cambio. Login convencional
sigue disponible. El límite de intentos vive en cada proceso y no sustituye una
protección compartida para despliegues de múltiples instancias.

No habilitar Firebase/dev en una entrega. No existe recuperación por correo configurada. La recuperación por consola es
exclusiva del ejecutor aislado; consultar el README principal. La integridad de registros históricos previamente degradados no puede
reconstruirse por suposiciones. No se alteran esos registros automáticamente.

## Pruebas

Usar los comandos del README principal. `byls-integration-v2.sh` verifica un MongoDB
nuevo y desechable y ejecuta todas las suites. La integración se niega a arrancar
sin preloader de aislamiento; jamás usar una URI de desarrollo/producción como
sustituto. Docker inaccesible es un bloqueo de validación, no permiso para quitar
guardas. La base puede borrarse solo dentro de ese ejecutor.
