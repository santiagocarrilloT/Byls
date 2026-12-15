# Formularios monetarios

`ImporteFormulario` usa `Dinero` para interpretar texto decimal, sin pasar por double.
Aplica a cuentas, ingresos/gastos, transferencias, presupuestos y preferencias.

- Punto decimal sin miles: `1000.0` conserva el valor mil y se normaliza a `1000`.
  `1.000` significa uno. Comas, formatos mixtos, símbolos y exponentes se rechazan.
- Hasta seis posiciones efectivas y magnitud absoluta menor que 10^18. Los ceros
  finales no cuentan. Cuentas admite negativos; movimientos y límites son positivos.
- La precarga usa cadenas históricas completas, sin redondear a dos decimales.
  Los modelos conservan `...Exacto`; los getters double son únicamente visuales.
- Guardar/renombrar cuenta omite saldo sin cambios y no envía moneda. Los límites
  presupuestales y preferencias monetarias sin cambios también se omiten.
- No existe campo de descripción de cuenta: no se inventa una validación de ese campo.
- Cada formulario conserva una clave de intención y bloquea envíos simultáneos.
  Reintentos de una intención mantienen `id_local`; no se crea otra intención por timeout.
- No se modifica la moneda contable ni se permite conversión masiva de cuentas.

Las escrituras JSON y offline contienen cadenas. Una cantidad histórica fuera del
contrato puede leerse y conservarse en una edición no financiera, pero una operación
nueva incompatible se rechaza; no se intenta reconstruir precisión ya perdida.

Pruebas con mocks, sin servicios:

```bash
flutter test --no-pub test/importe_formulario_test.dart test/formularios_importes_test.dart
dart tool/verificar_dinero.dart
```

La suite de widgets necesita sockets locales del runner Flutter. Si el sandbox los
prohíbe, ejecutar en terminal normal; no reportar las pruebas como aprobadas.
