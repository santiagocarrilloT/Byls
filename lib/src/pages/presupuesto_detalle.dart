import 'package:byls_app/controllers/presupuesto_controller.dart';
import 'package:byls_app/models/presupuesto_model.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

/// Detalle de un presupuesto (RF-18–20): gastado vs límite por categoría con
/// color según estado, disponible, tendencia vs. periodo anterior y botón
/// para recalcular (`POST /presupuestos/:id/evaluar`).
///
/// Recibe el modelo por `extra` desde la lista, o solo el id (p. ej. desde una
/// notificación): en ese caso carga el documento al entrar.
class PresupuestoDetalle extends StatefulWidget {
  final PresupuestoModel? presupuesto;
  final String? presupuestoId;

  const PresupuestoDetalle({super.key, this.presupuesto, this.presupuestoId});

  @override
  State<PresupuestoDetalle> createState() => _PresupuestoDetalleState();
}

class _PresupuestoDetalleState extends State<PresupuestoDetalle> {
  final PresupuestoController _controller = PresupuestoController();
  final NumberFormat _formato = NumberFormat.decimalPattern('es');

  PresupuestoModel? _presupuesto;
  bool _cargando = true;
  bool _recalculando = false;
  String? _error;

  String get _id =>
      widget.presupuestoId ?? widget.presupuesto?.id ?? _presupuesto?.id ?? '';

  @override
  void initState() {
    super.initState();
    _presupuesto = widget.presupuesto;
    if (widget.presupuesto == null) {
      _cargar();
    } else {
      _cargando = false;
    }
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final datos = await _controller.obtener(_id);
      if (!mounted) return;
      setState(() => _presupuesto = datos);
    } catch (e) {
      if (mounted)
        setState(() => _error = 'No se pudo cargar el presupuesto: $e');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _recalcular() async {
    setState(() => _recalculando = true);
    try {
      final actualizado = await _controller.recalcular(_id);
      if (!mounted) return;
      setState(() => _presupuesto = actualizado);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Presupuesto recalculado'),
        backgroundColor: Colors.green,
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Error al recalcular: $e'),
        backgroundColor: Colors.red,
      ));
    } finally {
      if (mounted) setState(() => _recalculando = false);
    }
  }

  Future<void> _confirmarEliminar() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF04242C),
        title: const Text('Eliminar presupuesto',
            style: TextStyle(color: Colors.white)),
        content: const Text(
          'Se eliminará este presupuesto y sus límites. Esta acción no se puede deshacer.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar',
                style: TextStyle(color: Color(0xFF00BFA5))),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Eliminar',
                style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _controller.eliminar(_id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Presupuesto eliminado'),
        backgroundColor: Colors.green,
      ));
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/presupuestos');
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Error al eliminar: $e'),
        backgroundColor: Colors.red,
      ));
    }
  }

  String _fmt(Object v) => v is String ? v : _formato.format(v);

  (IconData, Color, String) _tendenciaUI(PresupuestoModel p) {
    // mejora = gastó menos que el periodo anterior (buena señal, verde).
    switch (p.tendencia) {
      case 'mejora':
        return (Icons.trending_down, const Color(0xFF4CAF50), 'Mejora');
      case 'desmejora':
        return (Icons.trending_up, const Color(0xFFF44336), 'Desmejora');
      default:
        return (Icons.remove, Colors.white70, 'Igual');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _presupuesto;
    return Scaffold(
      backgroundColor: const Color(0xFF04242C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF044454),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/presupuestos'),
        ),
        title: Text(p?.nombre ?? 'Presupuesto',
            style: const TextStyle(color: Colors.white),
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
        actions: [
          if (p != null)
            IconButton(
              icon: const Icon(Icons.edit_outlined, color: Colors.white),
              tooltip: 'Editar',
              onPressed: () async {
                await context.push('/presupuestoForm', extra: p);
                if (mounted) _cargar();
              },
            ),
          if (p != null)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.white),
              tooltip: 'Eliminar',
              onPressed: _confirmarEliminar,
            ),
        ],
      ),
      body: _cargando
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF00BFA5)))
          : _error != null || p == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error ?? 'Presupuesto no encontrado',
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
              : _contenido(p),
    );
  }

  Widget _contenido(PresupuestoModel p) {
    final (iconoTendencia, colorTendencia, etiquetaTendencia) = _tendenciaUI(p);
    final formatoFecha = DateFormat('dd/MM/yyyy');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Resumen del periodo
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF044454),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${formatoFecha.format(p.periodoInicio)} – ${formatoFecha.format(p.periodoFin)} · ${p.tipoPeriodo}',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                      child: _dato('Ingreso del periodo',
                          '${_fmt(p.ingresoPeriodoExacto)} ${p.moneda}')),
                  Expanded(
                    child: _dato(
                      'Disponible para gastar',
                      '${_fmt(p.disponibleParaGastarExacto)} ${p.moneda}',
                      color: p.disponibleParaGastar < 0
                          ? const Color(0xFFF44336)
                          : const Color(0xFF4CAF50),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                      child: _dato('Gastado en el periodo',
                          '${_fmt(p.gastadoTotalExacto)} ${p.moneda}')),
                  Expanded(
                      child: _dato('Periodo anterior',
                          '${_fmt(p.gastadoPeriodoAnteriorExacto)} ${p.moneda}')),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(iconoTendencia, color: colorTendencia),
                  const SizedBox(width: 6),
                  Text('Tendencia: $etiquetaTendencia',
                      style: TextStyle(
                          color: colorTendencia, fontWeight: FontWeight.bold)),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 48,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF00BFA5),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: _recalculando ? null : _recalcular,
            icon: _recalculando
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.refresh, color: Colors.white),
            label: const Text('Recalcular',
                style: TextStyle(color: Colors.white, fontSize: 16)),
          ),
        ),
        const SizedBox(height: 18),
        const Text('Por categoría',
            style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 16)),
        const SizedBox(height: 10),
        if (p.categorias.isEmpty)
          const Text('Este presupuesto no tiene categorías con límite.',
              style: TextStyle(color: Colors.white70))
        else
          for (final c in p.categorias) _tarjetaCategoria(p, c),
      ],
    );
  }

  Widget _dato(String etiqueta, String valor, {Color color = Colors.white}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(etiqueta,
            style: const TextStyle(color: Colors.white70, fontSize: 12)),
        const SizedBox(height: 2),
        Text(valor,
            style: TextStyle(
                color: color, fontWeight: FontWeight.bold, fontSize: 15),
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
      ],
    );
  }

  Widget _tarjetaCategoria(PresupuestoModel p, CategoriaPresupuesto c) {
    final pct = c.limite > 0 ? (c.gastado / c.limite * 100) : 0.0;
    return Card(
      color: const Color(0xFF044454),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(c.nombreCategoria,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.bold)),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: c.colorEstado.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(c.etiquetaEstado,
                      style: TextStyle(
                          color: c.colorEstado,
                          fontSize: 11,
                          fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: c.porcentaje.clamp(0.0, 1.0),
                minHeight: 10,
                backgroundColor: const Color(0xFF04242C),
                color: c.colorEstado,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${_fmt(c.gastadoExacto)} de ${_fmt(c.limiteExacto)} ${p.moneda} (${pct.toStringAsFixed(0)}%)',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
