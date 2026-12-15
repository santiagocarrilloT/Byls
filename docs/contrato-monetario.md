# Contrato monetario del backend — BYLS-H06.1

## Estado y alcance

El núcleo se utiliza ahora en las operaciones activas del backend mediante
`utils.js`, movimientos, transferencias, pagos, presupuestos y reportes. Flutter
conserva cadenas en modelos, formularios, caché versionada y cola; usa coeficientes
BigInt para sumar/restar/comparar, y double solo para representación visual.

Se eligió una actualización coordinada del contrato existente `/api`, sin duplicar
rutas v2. Backend y frontend deben desplegarse juntos. La validación de integración
MongoDB y widgets de esta revisión sigue pendiente cuando el sandbox impide Docker
o sockets; la activación en código no implica certificación de esos recorridos.

## Representación y entradas

- Cantidades públicas: cadenas decimales, nunca números JSON.
- Gramática: `^-?[0-9]+(?:\.[0-9]+)?$`. Punto decimal; sin agrupación, espacios,
  signo `+`, notación científica, símbolos monetarios ni prefijos hexadecimales.
- No se convierten booleanos, objetos, arreglos, BigInt, null o undefined.
- NaN e infinitos no son valores financieros válidos.
- Máximo de entrada: 256 caracteres, comprobado antes de construir el decimal.
- Los ceros iniciales y finales son admisibles; la salida canónica los normaliza.
  `1000.0` → `1000`, `0001.230000` → `1.23`, `-0.000` → `0`.
- No se utiliza Number, parseFloat o parseInt para representar cantidades.
  Los números JavaScript se limitan a escalas, tamaños y resultados de comparación.

La representación interna es un objeto inmutable del núcleo, con BigNumber
privado. No expone su configuración ni permite coerción aritmética implícita.
`serializar()` y `toJSON()` producen cadenas sin exponentes, también en las
respuestas actuales. El reviver HTTP acepta por compatibilidad exclusivamente
números cuyo token original sea entero seguro sin exponentes; rechaza fracciones
numéricas incluso si Number las habría redondeado a un entero.

## Importes

- Valor absoluto estrictamente inferior a `1000000000000000000`.
- Máximo positivo: `999999999999999999.999999`.
- Hasta seis posiciones decimales efectivas: los ceros finales no cuentan.
- Mínimo positivo: `0.000001`. Cero es válido salvo política de signo positiva.
- Saldos y resultados netos: signo `cualquiera` por defecto.
- Movimientos, transferencias y pagos: signo `positivo`.
- También existe `noNegativo` para contextos que permitan cero.
- Exceso de escala o magnitud se rechaza; nunca se corrige redondeando entradas.

Seis posiciones constituyen la escala contable de esta etapa, no una afirmación
sobre las unidades menores oficiales de todas las monedas. La presentación por
moneda y las reglas de negocio de presupuestos/preferencias no cambian aquí.

## Tasas y porcentajes

- Una tasa expresa unidades de destino por una unidad de origen.
- Es estrictamente positiva, con hasta 18 posiciones decimales efectivas y
  hasta 16 posiciones enteras: `0 < tasa < 10000000000000000`.
- Mínimo positivo: `0.000000000000000001`.
- Máximo: `9999999999999999.999999999999999999` (34 dígitos significativos).
- `0.0000001` es tasa válida, pero importe inválido por escala.
- Porcentajes no se parsean como dinero ni tasas. Los endpoints actuales conservan
  el porcentaje de alerta entero 1..100; las comparaciones usan productos exactos.

El núcleo no asigna códigos de moneda ni obtiene tasas. El llamador deberá
verificar origen/destino; no hay tasa predeterminada 1 para monedas distintas.

## Operaciones y fronteras

| Función | Responsabilidad |
| --- | --- |
| `decimal(texto)` | Decimal exacto intermedio, sin imponer límites de negocio. |
| `parsearImporte(texto, {signo})` | Entrada pública y contrato monetario. |
| `parsearTasa(texto)` | Entrada pública y contrato de tasa. |
| `validarImporte`, `validarTasa` | Aplicar contrato a texto o decimal del núcleo, también históricos. |
| `validarMagnitud`, `validarEscala`, `validarSigno` | Validaciones explícitas reutilizables. |
| `sumar`, `restar` | Operación exacta; el resultado debe cumplir el contrato monetario. |
| `multiplicar` | Producto exacto intermedio, sin cuantización implícita. |
| `dividir(a, b, escala)` | Cociente cuantizado directamente con HALF_EVEN; escala obligatoria. |
| `cuantizar(valor, escala)` | Redondeo explícito HALF_EVEN. |
| `comparar`, `negar`, `absoluto` | Operaciones exactas, sin política de escritura implícita. |
| `convertirDirecta`, `convertirInversa` | Importe con política de signo opcional y tasa positiva; resultado monetario a seis posiciones. |
| `serializar` | Texto canónico exacto, sin agrupar ni redondear. |

Los operandos de las operaciones exactas pueden ser cadenas públicas o decimales
del núcleo. Para aceptar nuevas entradas contables se debe usar `parsearImporte`;
`decimal` no sustituye esa validación. Sumas/restas validan el resultado, mientras
que productos/divisiones genéricos pueden producir intermedios fuera del contrato.
**Antes de contabilizar un intermedio, aplicar `validarImporte` o el adaptador de
nueva escritura correspondiente.**

No se ofrece división periódica supuestamente exacta. `dividir` conserva el
cociente racional mediante coeficientes BigInt y calcula cociente/resto a la
escala de salida. Redondea una sola vez: si `2*resto` supera el denominador sube;
si coincide, sube solamente cuando el último dígito conservado es impar.
No utiliza una inversa decimal aproximada como paso intermedio.

La escala técnica explícita admitida es un entero 0..18. Esto permite cuantizar
importes y tasas; no relaja sus contratos particulares.

HALF_EVEN a seis posiciones:

- `1.2345665` → `1.234566`.
- `1.2345675` → `1.234568`.
- `-1.2345665` → `-1.234566`.
- `-1.2345675` → `-1.234568`.

Conversión directa: producto exacto seguido de cuantización única. Inversa:
división directa por la tasa original a la escala contable. Ambas admiten saldos
negativos y cero por defecto; `{signo: 'positivo'}` exige magnitudes positivas para
los contextos futuros de movimientos. Rechazan resultados no nulos cuantizados a
cero (también negativos) y resultados finales fuera de rango.

Ejemplos: `0.1 + 0.2 = 0.3`; `1.00 - 0.90 = 0.1`;
`10 * 4000.123456 = 40001.23456`; `1 / 3` a seis posiciones = `0.333333`.

## Adaptadores Decimal128 e históricos

- `desdeDecimal128(bson)`: lectura histórica de cualquier Decimal128 finito,
  incluidos exponentes válidos y subnormales. No aplica límites nuevos.
- `aDecimal128Exacto(valor)`: adaptador técnico de representabilidad; utiliza
  `Decimal128.fromString`, sin redondeo, y verifica igualdad decimal posterior.
  **No autoriza nuevas escrituras financieras.** Sirve para roundtrip técnico e
  históricos controlados; nunca debe usarse como atajo a la validación de negocio.
- `aDecimal128Importe(valor, opciones)`: contrato monetario y adaptación exacta.
- `aDecimal128Tasa(valor)`: contrato de tasas y adaptación exacta.

No existe conversión intermedia a Number. Los valores no finitos o que requieran
redondear para caber en Decimal128 son rechazados. Los objetos originales no se
modifican. La identidad preservada es el valor, no el formato del exponente,
la escala textual ni el signo del cero.

`1E+30` histórico se lee como `1000000000000000000000000000000`; no se admite como
nueva escritura monetaria. `1E-7` se lee como `0.0000001`; no se admite como nuevo
importe, aunque sí como tasa positiva. No se reparan datos históricos.

Las representaciones internas se acotan a 13 000 caracteres estimados para limitar
memoria. Este límite admite todos los Decimal128 finitos (34 dígitos significativos
y sus exponentes), pero puede rechazar productos intermedios históricos muy grandes.
Es un error explícito, no truncamiento. La biblioteca tiene un constructor privado
y un rango más amplio para no aplicar underflow antes de este control.

## Errores

`ErrorMonetario` expone `codigo`, sin adjuntar el valor financiero a su mensaje:

| Código | Motivo |
| --- | --- |
| `TIPO` | Tipo no admitido o intento de construcción interna. |
| `FORMATO` | Cadena pública inválida. |
| `LONGITUD` | Entrada pública superior al límite. |
| `NO_FINITO` | Decimal histórico no finito. |
| `MAGNITUD` | Límite de cantidad o tasa excedido. |
| `ESCALA` | Exceso de posiciones o escala técnica inválida. |
| `SIGNO` | Signo incompatible o política desconocida. |
| `DIVISION_CERO` | Divisor cero. |
| `CONVERSION_CERO` | Conversión no nula que quedaría contabilizada como cero. |
| `DECIMAL128` | Persistir requeriría pérdida de valor. |
| `RECURSOS` | Resultado intermedio demasiado extenso. |
| `COERCION` | Intento de aritmética JavaScript implícita. |

Los errores del contrato devuelven HTTP 400 y un código sin incluir el importe.
Cotización ausente: 422; operación contable restringida: 409.

## Dependencia y pruebas

`bignumber.js` 9.3.1 se declara como dependencia directa exacta. Ya estaba en el
lockfile como dependencia opcional transitiva; no se actualizan otros paquetes.
El backend requiere Node >=26, línea validada para el reviver JSON con token
original. El motor BigInt y CommonJS no requieren una dependencia adicional.

Pruebas aisladas, sin MongoDB ni servicios (desde la raíz):

```bash
node --test backend/test/money.test.js backend/test/recovery-disabled.test.js
```

Si el sandbox oculta el detalle del runner por procesos, cada archivo también se
puede ejecutar con `node backend/test/money.test.js` y
`node backend/test/recovery-disabled.test.js`; ambos utilizan `node:test`.
No ejecutar `npm test` sin MongoDB desechable: también selecciona la integración.

## Integración activa, restricciones y pendientes

- Cuentas: entradas/saldos exactos; ajustar saldo usa transacción MongoDB con
  relectura/reintento, conservando `saldo_inicial + movimientos`.
- Ingresos, gastos, transferencias y pagos: importes positivos; cálculos exactos,
  escrituras Decimal128 y reversiones con cantidades almacenadas. Renombrar un
  movimiento no revalora su importe base con una tasa nueva.
- Presupuestos/reportes: sumas y comparaciones decimales, fin de periodo incluido;
  moneda base diferente produce rechazo explícito en lugar de sumar unidades.
- Tasas: el reviver JSON nativo captura el token original del proveedor antes de
  Number; admite exponentes internos sin pérdida. No acepta tasas cargadas por
  usuarios. Inversa directa por cociente/resto, sin invertir primero una tasa
  redondeada para calcular el importe.
- H07/H09: conversión global y cambio de moneda contable restringidos (409).
- H08: falta de tasa confiable produce 422, nunca equivalencia implícita.
- H12: gráfico histórico patrimonial restringido; no hay reconstrucción automática.
- H13/H14: cola conservada por usuario, incluso después de logout o 4xx; confirmación
  y reescritura de identificadores en una sola persistencia JSON. Corrupción se
  comunica sin sobrescribir los datos. No implica cifrado integral del dispositivo.

No se migran documentos históricos ni se intenta adivinar valores originales ya
alterados. La lectura histórica permite representar texto Decimal128 fuera del
nuevo contrato. Operaciones contables que no lo puedan conservar se rechazan.
Los clientes antiguos deben actualizarse junto al servidor; colas antiguas con
números inseguros quedan retenidas para revisión, sin conversión ficticiamente exacta.

Las pruebas cambiaron de expectativas únicamente donde el comportamiento anterior
violaba estas garantías: números JSON ahora son texto, conversión masiva se rechaza,
snapshots dudosos no se muestran y los rechazos/logout ya no eliminan la cola.
Se mantienen regresiones y se añaden casos de exactitud, revocación e idempotencia.
Falta ejecutar las pruebas MongoDB desechable y Flutter completas en un entorno
que permita sus sockets; no se consideran aprobadas por inspección.
