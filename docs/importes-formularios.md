# Edición monetaria en formularios (BYLS-H10)

Aplica a cuentas, presupuestos y preferencias. No modifica los cálculos del backend.

## Formato de entrada

- Se usa exclusivamente punto decimal, sin agrupación de miles: `1000`, `1000.0`,
  `1000.50`, `0.001`. Por contrato, `1.000` significa uno, nunca mil.
- Se rechazan comas, agrupaciones, espacios internos, símbolos monetarios, formatos
  mixtos y notación científica introducida manualmente. `1,000`, `12,50`,
  `1.000,50` y `1,000.50` no se reinterpretan.
- Se permiten espacios exteriores. Vacíos, NaN e infinitos son inválidos.
- Cuentas acepta saldo negativo porque el dominio y la API lo permiten.
  Presupuestos y preferencias conservan su validación de importes mayores que cero.
- Los campos monetarios no borran caracteres al escribir: una entrada inválida se
  conserva para que la validación pueda rechazarla, sin convertirla en otro importe.

`ImporteFormulario` precarga la representación completa del double sin redondeo a
dos decimales. Si hay notación científica, la expande sin aritmética monetaria.
Al interpretar, rechaza entradas cuya representación decimal no puede conservarse
en una conversión de ida y vuelta con el double existente.

## Edición sin cambios financieros

- Cuentas omite `saldo` si su valor no cambió y omite `moneda` siempre: este formulario
  no tiene un editor de moneda. La creación conserva el valor predeterminado COP.
- Presupuestos omite ingreso, moneda y límites por categoría cuando coinciden con
  el modelo original. El PUT existente acepta esos campos opcionales.
- Preferencias no envía un PUT si todos los valores siguen iguales. Si se edita
  otra preferencia, omite umbral y moneda principal cuando no fueron modificados.
- No existe un campo de descripción de cuenta en el formulario, modelo ni contrato
  implementados. No se añadió uno ni se simuló una prueba de edición de ese campo.

## Límite de esta corrección: BYLS-H06

Los modelos Dart y el JSON de la API siguen utilizando double/números binarios.
No se puede recuperar precisión perdida antes de recibir el modelo. El backend
también convierte a Number y redondea con `dec()` a seis decimales.

Omitir el saldo evita que guardar solo el nombre dispare el ajuste financiero del
backend. Los límites presupuestales sin cambios también pueden conservarse sin
reenviarlos. Si se edita un límite, el contrato actual exige reenviar el arreglo
completo; los demás límites vuelven a pasar por `dec()` en ese caso.

El backend de preferencias vuelve a convertir el umbral existente incluso cuando
se omite del PUT al cambiar otra preferencia. Guardar sin cambios evita ese PUT.
Esta corrección elimina las alteraciones del formulario, pero no
garantiza conservación decimal arbitraria en MongoDB. Eso depende de BYLS-H06 y no
se modificó aquí. Tampoco se añade control de concurrencia entre dispositivos.

## Pruebas locales previstas

Con Flutter y las dependencias existentes disponibles:

```bash
flutter test test/importe_formulario_test.dart test/formularios_importes_test.dart
```

Las pruebas de widgets interceptan `ApiService.transporte` y usan preferencias en
memoria. Comprueban la precarga y el cuerpo solicitado por los formularios; no
acceden a la red, MongoDB ni datos de usuarios reales.
