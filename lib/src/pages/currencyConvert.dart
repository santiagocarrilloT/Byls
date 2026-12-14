import 'package:byls_app/controllers/cambioDivisa_controller.dart';
import 'package:byls_app/models/cuenta_model.dart';
import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/conversorMoneda_service.dart';
import 'package:byls_app/services/exchange_rate.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class ConversorDivisas extends StatefulWidget {
  const ConversorDivisas({super.key});

  @override
  State<ConversorDivisas> createState() => _ConversorDivisasState();
}

class _ConversorDivisasState extends State<ConversorDivisas> {
  double widthPantalla = 0;
  String? divisaActual;

  // Mientras se cargan las cuentas o el backend convierte, la pantalla bloquea
  // los toques y muestra el progreso: la conversión tarda y no se debe repetir.
  bool _cargandoCuentas = true;
  bool _convirtiendo = false;

  final _currencyService = ConversorService();

  @override
  void initState() {
    super.initState();
    informacionCuentas();
  }

  Future<void> informacionCuentas() async {
    try {
      final cuentasUsuario = await CuentaModel.getCuentas();
      if (!mounted) return;
      setState(() {
        divisaActual =
            cuentasUsuario.isEmpty ? null : cuentasUsuario.first.tipoMoneda;
        _cargandoCuentas = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _cargandoCuentas = false);
      _mostrarAviso('No se pudieron cargar tus cuentas.', error: true);
    }
  }

  /// Pide confirmación y, solo si el usuario acepta, cambia la divisa.
  Future<void> _confirmarCambio(String nuevaDivisa) async {
    final confirmado = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF044454),
        title: const Text(
          '¿Deseas cambiar la divisa?',
          style: TextStyle(color: Colors.white),
        ),
        content: Text(
          'Divisa elegida: $nuevaDivisa',
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        actions: [
          ElevatedButton(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.all<Color>(Colors.red),
              shape: WidgetStateProperty.all(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('No', style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.all<Color>(Colors.green),
              shape: WidgetStateProperty.all(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Sí', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmado != true || !mounted) return;
    await _cambiarDivisa(nuevaDivisa);
  }

  /// Obtiene la tasa y espera a que el backend termine de convertir cuentas,
  /// movimientos, transferencias y pagos automáticos. Solo vuelve a Ajustes si
  /// la operación tuvo éxito; si falla, avisa y permite reintentar.
  Future<void> _cambiarDivisa(String nuevaDivisa) async {
    if (_convirtiendo) return;
    if (divisaActual == null) {
      _mostrarAviso(
        _cargandoCuentas
            ? 'Espera a que se carguen tus cuentas.'
            : 'No tienes cuentas para convertir.',
        error: true,
      );
      return;
    }

    setState(() => _convirtiendo = true);
    try {
      final ExchangeRate tasa =
          await _currencyService.getChangeRate(divisaActual!, nuevaDivisa);
      await CambiosDivisaController(
        cantidadConversion: tasa.cantidad,
        tipoMoneda: nuevaDivisa,
      ).convertirDivisas();

      if (!mounted) return;
      setState(() => _convirtiendo = false);
      _mostrarAviso('Divisa cambiada a $nuevaDivisa.', error: false);
      // Ajustes vuelve a cargar las cuentas en su initState y el controlador
      // ya invalidó la caché offline, así que se ve la nueva moneda al volver.
      context.go('/settings');
    } catch (e) {
      if (!mounted) return;
      setState(() => _convirtiendo = false);
      _mostrarAviso(_mensajeError(e), error: true);
    }
  }

  void _mostrarAviso(String mensaje, {required bool error}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(mensaje),
        backgroundColor: error ? Colors.red : Colors.green,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// Los errores del backend traen un mensaje útil; los de red se explican
  /// aparte para no mostrar un texto técnico al usuario.
  String _mensajeError(Object e) {
    if (e is ApiException) return 'No se pudo cambiar la divisa: ${e.mensaje}';
    if (ApiService.esFalloRed(e)) {
      return 'Sin conexión. Revisa tu red e intenta de nuevo.';
    }
    return 'No se pudo cambiar la divisa: $e';
  }

  @override
  Widget build(BuildContext context) {
    widthPantalla = MediaQuery.of(context).size.width;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF044454),
        title: const Text(
          'Cambiar Divisas',
          style: TextStyle(color: Colors.white),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () {
            GoRouter.of(context).pushReplacement('/settings');
          },
        ),
      ),
      body: Stack(
        children: [
          Container(
            color: const Color(0xFF04242C),
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    width: widthPantalla * 0.1,
                    height: 80,
                    color: const Color(0xFF044454),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Text(
                          'Divisa Actual',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.normal,
                            color: Color.fromARGB(176, 255, 255, 255),
                          ),
                        ),
                        Text(
                          _cargandoCuentas
                              ? 'Cargando…'
                              : (divisaActual ?? '—'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                const Divider(
                  color: Colors.white,
                  thickness: 1.5,
                ),
                const SizedBox(height: 5),
                const Text(
                  'Convertir a: ',
                  style: TextStyle(color: Colors.white, fontSize: 18),
                ),
                const SizedBox(height: 10),
                divisasDisponibles('USD'),
                const SizedBox(height: 5),
                divisasDisponibles('EUR'),
                const SizedBox(height: 5),
                divisasDisponibles('GBP'),
                const SizedBox(height: 5),
                divisasDisponibles('CAD'),
                const SizedBox(height: 5),
                divisasDisponibles('PLN'),
                const SizedBox(height: 5),
                divisasDisponibles('COP'),
              ],
            ),
          ),
          // Velo que absorbe los toques mientras dura la conversión.
          if (_convirtiendo)
            const Positioned.fill(
              child: ModalBarrier(
                color: Colors.black54,
                dismissible: false,
              ),
            ),
          if (_convirtiendo)
            const Center(
              child: CircularProgressIndicator(color: Color(0xFF00BFA5)),
            ),
        ],
      ),
    );
  }

  ClipRRect divisasDisponibles(String nuevaDivisa) {
    if (nuevaDivisa != divisaActual) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          color: const Color(0xFF044454),
          child: ListTile(
            enabled: !_convirtiendo,
            title: Text(
              nuevaDivisa,
              style: const TextStyle(color: Colors.white),
            ),
            onTap: _convirtiendo ? null : () => _confirmarCambio(nuevaDivisa),
          ),
        ),
      );
    } else {
      //Retornar el componente inhabilitado
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          color: const Color.fromRGBO(50, 173, 240, 0.161),
          child: ListTile(
            enabled: false,
            title: Text(
              nuevaDivisa,
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ),
      );
    }
  }
}
