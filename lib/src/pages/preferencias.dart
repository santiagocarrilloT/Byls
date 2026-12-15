import 'package:byls_app/utils/envio_formulario.dart';
import 'package:byls_app/utils/dinero.dart';
import 'package:byls_app/controllers/preferencia_controller.dart';
import 'package:byls_app/models/preferencia_model.dart';
import 'package:byls_app/utils/importe_formulario.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

/// Formulario de preferencias (moneda principal, gasto hormiga y alerta de
/// presupuestos) contra PUT /preferencias. Se abre desde Ajustes.
class PreferenciasPage extends StatefulWidget {
  const PreferenciasPage({super.key});

  @override
  State<PreferenciasPage> createState() => _PreferenciasPageState();
}

class _PreferenciasPageState extends State<PreferenciasPage> {
  final _envio = EnvioFormulario();
  static const List<String> _monedas = [
    'COP',
    'USD',
    'EUR',
    'GBP',
    'CAD',
    'PLN'
  ];

  final PreferenciaController _controller = PreferenciaController();
  final _formKey = GlobalKey<FormState>();
  final _umbralCtrl = TextEditingController();
  final _frecuenciaCtrl = TextEditingController();
  final _alertaCtrl = TextEditingController();

  String _moneda = 'COP';
  bool _cargando = true;
  bool _guardando = false;
  String? _error;
  PreferenciaModel? _original;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _umbralCtrl.dispose();
    _frecuenciaCtrl.dispose();
    _alertaCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      // GET devuelve defaults del backend si el usuario aún no tiene preferencias.
      final prefs = await _controller.obtener();
      if (!mounted) return;
      setState(() {
        _original = prefs;
        _moneda = prefs.monedaPrincipal;
        _umbralCtrl.text = prefs.umbralGastoHormigaExacto;
        _frecuenciaCtrl.text = '${prefs.frecuenciaHormigaMinima}';
        _alertaCtrl.text = '${prefs.porcentajeAlertaPresupuesto}';
      });
    } catch (e) {
      if (mounted)
        setState(() => _error = 'No se pudieron cargar las preferencias: $e');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  String? _parseMonto(String texto) => ImporteFormulario.interpretarExacto(texto);

  Future<void> _guardar() async {
    if (!_formKey.currentState!.validate()) return;
    final umbral = _parseMonto(_umbralCtrl.text);
    final frecuencia = int.tryParse(_frecuenciaCtrl.text.trim());
    final alerta = int.tryParse(_alertaCtrl.text.trim());
    if (umbral == null || frecuencia == null || alerta == null) return;

    setState(() => _guardando = true);
    try {
      if (!await _envio.guardar(() async { await _controller.guardar(
        PreferenciaModel(
          monedaPrincipal: _moneda,
          umbralGastoHormiga: umbral,
          frecuenciaHormigaMinima: frecuencia,
          porcentajeAlertaPresupuesto: alerta,
        ),
        original: _original,
      ); })) return;
      if (!mounted) return;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Preferencias guardadas'),
        backgroundColor: Colors.green,
      ));
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/app_entry', extra: 3);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Error al guardar: $e'),
        backgroundColor: Colors.red,
      ));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  InputDecoration _decoracion(String etiqueta, IconData icono) {
    return InputDecoration(
      labelText: etiqueta,
      labelStyle: const TextStyle(color: Color(0xFF00BFA5)),
      prefixIcon: Icon(icono, color: const Color(0xFF00BFA5)),
      filled: true,
      fillColor: const Color(0xFF044454),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: Color(0xFF00BFA5)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: Color(0xFF00BFA5)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // El valor actual siempre es una opción válida aunque no esté en la lista fija.
    final monedas =
        _monedas.contains(_moneda) ? _monedas : [_moneda, ..._monedas];
    return Scaffold(
      backgroundColor: const Color(0xFF04242C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF044454),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => context.canPop()
              ? context.pop()
              : context.go('/app_entry', extra: 3),
        ),
        title:
            const Text('Preferencias', style: TextStyle(color: Colors.white)),
      ),
      body: _cargando
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF00BFA5)))
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!,
                            style: const TextStyle(color: Colors.white70),
                            textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: _cargar,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                )
              : Form(
                  key: _formKey,
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      const Text(
                        'Moneda principal\nMoneda contable fija para conservar los reportes y presupuestos.',
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        value: _moneda,
                        dropdownColor: const Color(0xFF04242C),
                        style: const TextStyle(color: Colors.white),
                        decoration: _decoracion('Moneda principal',
                            Icons.currency_exchange_outlined),
                        items: monedas
                            .map((m) =>
                                DropdownMenuItem(value: m, child: Text(m)))
                            .toList(),
                        onChanged: null,
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Gasto hormiga\nGastos pequeños que se repiten: se destacan en Reportes financieros.',
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _umbralCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        style: const TextStyle(color: Colors.white),
                        decoration: _decoracion('Umbral de gasto hormiga',
                                Icons.pest_control_outlined)
                            .copyWith(helperText: ImporteFormulario.ayuda,
                                helperMaxLines: 3),
                        validator: (_) {
                          final v = _parseMonto(_umbralCtrl.text);
                          if (v == null || Dinero.comparar(v, '0') <= 0)
                            return 'Escribe un umbral mayor que 0';
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _frecuenciaCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        style: const TextStyle(color: Colors.white),
                        decoration: _decoracion(
                            'Frecuencia mínima (veces)', Icons.repeat_outlined),
                        validator: (_) {
                          final v = int.tryParse(_frecuenciaCtrl.text);
                          if (v == null || v < 1 || v > 1000)
                            return 'Entre 1 y 1000 veces';
                          return null;
                        },
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Presupuestos\nAviso cuando una categoría alcanza este % de su límite.',
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _alertaCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        style: const TextStyle(color: Colors.white),
                        decoration: _decoracion('% de alerta de presupuesto',
                            Icons.notifications_active_outlined),
                        validator: (_) {
                          final v = int.tryParse(_alertaCtrl.text);
                          if (v == null || v < 1 || v > 100)
                            return 'Entre 1 y 100 %';
                          return null;
                        },
                      ),
                      const SizedBox(height: 28),
                      SizedBox(
                        height: 50,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF044454),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onPressed: _guardando ? null : _guardar,
                          child: _guardando
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Color(0xFF00BFA5)),
                                )
                              : const Text('Guardar preferencias',
                                  style: TextStyle(
                                      color: Colors.white, fontSize: 16)),
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }
}
