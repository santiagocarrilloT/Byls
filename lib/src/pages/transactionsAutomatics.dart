import 'package:byls_app/utils/envio_formulario.dart';
import 'package:byls_app/controllers/pago_automatico_controller.dart';
import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/notification_service.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

class NotificationsTransactions extends StatefulWidget {
  final String idCuenta;
  final String descripcionTransaccion;
  final String categoriaSeleccionada;
  final String montoTransaccion;
  final String tipoTransaccion;
  final DateTime fechaTransaccion;

  const NotificationsTransactions({
    super.key,
    required this.idCuenta,
    required this.descripcionTransaccion,
    required this.categoriaSeleccionada,
    required this.montoTransaccion,
    required this.tipoTransaccion,
    required this.fechaTransaccion,
  });

  @override
  State<NotificationsTransactions> createState() =>
      _NotificationsTransactionsState();
}

class _NotificationsTransactionsState extends State<NotificationsTransactions> {
  DateTime? fechaSeleccionada;
  TimeOfDay? horaSeleccionada;
  bool _guardando = false;
  final _envio = EnvioFormulario();

  late String idCuenta;
  late String descripcionTransaccion;
  late String categoriaSeleccionada;
  late String montoTransaccion;
  late String tipoTransaccion;
  late DateTime fechaTransaccion;

  @override
  void initState() {
    super.initState();
    idCuenta = widget.idCuenta;
    descripcionTransaccion = widget.descripcionTransaccion;
    categoriaSeleccionada = widget.categoriaSeleccionada;
    montoTransaccion = widget.montoTransaccion;
    tipoTransaccion = widget.tipoTransaccion;
    fechaTransaccion = widget.fechaTransaccion;
  }

  //Función para visualizar el selector de fecha
  Future<void> seleccionarFecha(BuildContext context) async {
    final DateTime? fechaSeleccionada = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(
        const Duration(days: 365),
      ),
    );
    if (fechaSeleccionada != null) {
      setState(() {
        this.fechaSeleccionada = fechaSeleccionada;
      });
    }
  }

  //Función para visualizar el selector de hora
  Future<void> seleccionarHora(BuildContext context) async {
    final TimeOfDay? horaSeleccionada = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (horaSeleccionada != null) {
      setState(() {
        this.horaSeleccionada = horaSeleccionada;
      });
    }
  }

  void _avisar(String mensaje) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensaje)));
  }

  //El pago se crea en el backend; el teléfono solo programa el recordatorio.
  Future<void> _programarPago() async {
    if (_guardando) return;
    if (fechaSeleccionada == null || horaSeleccionada == null) {
      _avisar('Selecciona la fecha y la hora del pago');
      return;
    }

    final fechaHora = DateTime(
      fechaSeleccionada!.year,
      fechaSeleccionada!.month,
      fechaSeleccionada!.day,
      horaSeleccionada!.hour,
      horaSeleccionada!.minute,
    );
    if (!fechaHora.isAfter(DateTime.now())) {
      _avisar('Elige una fecha y hora futuras');
      return;
    }

    setState(() => _guardando = true);
    try {
      // La transacción la ejecuta el backend (scheduler) en la fecha indicada.
      await PagoAutomaticoController.crear(
        idLocal: _envio.id,
        cuentaId: idCuenta,
        nombre: descripcionTransaccion,
        categoria: categoriaSeleccionada,
        monto: montoTransaccion,
        tipo: tipoTransaccion,
        fecha: fechaHora,
      );

      // Recordatorio local: no crea la transacción, solo avisa.
      try { await NotificationService.programar(
        fechaHora,
        id: fechaHora.millisecondsSinceEpoch ~/ 1000,
        titulo: 'Pago programado',
        cuerpo:
            '$descripcionTransaccion por ${montoTransaccion}',
      );

      } catch (_) {
        if (mounted) _avisar('Pago registrado; el recordatorio local no pudo programarse.');
      }
      if (!mounted) return;
      _avisar(
        'Pago programado para ${DateFormat('yyyy-MM-dd HH:mm').format(fechaHora)}',
      );
      context.go('/transaccion');
    } on ApiException catch (e) {
      if (mounted) _avisar(e.mensaje);
    } catch (e) {
      if (mounted) _avisar('No se pudo programar el pago: $e');
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Programar Pago Automático',
            style: TextStyle(color: Colors.white)),
        backgroundColor: const Color(0xFF044454),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () {
            context.go("/transaccion");
          },
        ),
      ),
      backgroundColor: const Color(0xFF04242C),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Selecciona la Fecha y Hora',
              style: TextStyle(fontSize: 18, color: Colors.white),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  fechaSeleccionada == null
                      ? 'Fecha no seleccionada'
                      : DateFormat('yyyy-MM-dd').format(fechaSeleccionada!),
                  style: const TextStyle(color: Colors.white),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF044454),
                  ),
                  onPressed: () => seleccionarFecha(context),
                  child: const Text('Seleccionar Fecha',
                      style: TextStyle(color: Colors.white)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  horaSeleccionada == null
                      ? 'Hora no seleccionada'
                      : horaSeleccionada!.format(context),
                  style: const TextStyle(color: Colors.white),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF044454),
                  ),
                  onPressed: () => seleccionarHora(context),
                  child: const Text('Seleccionar Hora',
                      style: TextStyle(color: Colors.white)),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Center(
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF044454),
                ),
                onPressed: _guardando ? null : _programarPago,
                child: _guardando
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Programar Pago',
                        style: TextStyle(color: Colors.white)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
