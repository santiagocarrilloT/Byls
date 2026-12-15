# Contrato monetario del backend — BYLS-H06.1

## Estado y alcance

Implementado, pero **no activado en los endpoints**. `backend/src/money.js` es un
núcleo independiente. No reemplaza `dec()`, `num()` ni `serializar()` de `utils.js`.
No modifica saldos, documentos, rutas, JSON vigente, Flutter ni colas offline.

Las políticas siguientes están aprobadas para este núcleo. La futura versión de
la API, su mecanismo de negociación y el despliegue compatible siguen pendientes.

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
`serializar()` y `toJSON()` producen cadenas sin exponentes; esto no cambia las
respuestas existentes porque las rutas todavía no utilizan el módulo.

## Importes

- Valor absoluto estrictamente inferior a `1000000000000000000`.
- Máximo positivo: `999999999999999999.999999`.
- Hasta seis posiciones decimales efectivas: los ceros finales no cuentan.
- Mínimo positivo: `0.000001`. Cero es válido salvo política de signo positiva.
- Saldos y resultados netos: signo `cualquiera` por defecto.
- Contextos futuros de movimientos, transferencias y pagos: signo `positivo`.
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
  el porcentaje de alerta entero 1..100; su integración exacta queda pendiente.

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

No se asignan todavía estados HTTP ni mensajes a endpoints. Esa traducción será
responsabilidad de la futura integración.

## Dependencia y pruebas

`bignumber.js` 9.3.1 se declara como dependencia directa exacta. Ya estaba en el
lockfile como dependencia opcional transitiva; no se actualizan otros paquetes.
BigInt y CommonJS son compatibles con el requisito Node >=18 del backend.

Pruebas aisladas, sin MongoDB ni servicios (desde la raíz):

```bash
node --test backend/test/money.test.js backend/test/recovery-disabled.test.js
```

Si el sandbox oculta el detalle del runner por procesos, cada archivo también se
puede ejecutar con `node backend/test/money.test.js` y
`node backend/test/recovery-disabled.test.js`; ambos utilizan `node:test`.
No ejecutar `npm test` sin MongoDB desechable: también selecciona la integración.

## Integración pendiente y otros hallazgos

1. H06.1 (esta entrega): núcleo, contrato, dependencia y pruebas aisladas.
2. H06.2: diseñar y acordar la versión explícita de API y adaptar primero un flujo
   financiero completo; entradas, cálculos, persistencia y respuesta exactos.
   No sustituir helpers globalmente de manera parcial.
3. Extender escrituras/reversiones y lecturas derivadas, con pruebas de MongoDB
   desechable y regresiones C01/H01/H02/H10.
4. Integrar modelos/formularios Flutter y contrato textual; después cachés y colas
   versionadas, sin perder operaciones pendientes ni asumir exactitud retrospectiva.
5. Activar gradualmente; auditar históricos en modo lectura. Cualquier migración o
   reparación necesita autorización independiente.

Relaciones pendientes, sin correcciones en esta etapa:

- H07: una tasa única no sirve para cuentas de monedas diferentes. El núcleo no
  elige pares ni ejecuta conversión masiva.
- H08: tasa ausente no es equivalencia; los convertidores necesitan una tasa válida.
- H09: cambiar moneda principal necesita preservar unidades de reportes/presupuestos.
- H11: exactitud no evita sobrescritura concurrente de movimientos por ajustes.
- H12: exactitud no garantiza vigencia ni valoración correcta de snapshots históricos.
- H13/H14: conservar importes textuales no resuelve pérdida de cola ni confirmación
  y reescritura no atómica de identificadores offline.

Tampoco se instala un parser JSON del proveedor: el flujo de tasas activo sigue
recibiendo números y debe adaptarse posteriormente sin fingir que convertirlos a
texto recupera dígitos perdidos.
