import 'package:byls_app/controllers/presupuesto_controller.dart';
import 'package:byls_app/models/presupuesto_model.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

/// Lista de presupuestos (RF-16). Por defecto muestra los vigentes; un toggle
/// cambia a todos. Cada tarjeta resume disponible, avance y estado global.
class PresupuestosPage extends StatefulWidget {
  const PresupuestosPage({super.key});

  @override
  State<PresupuestosPage> createState() => _PresupuestosPageState();
}

class _PresupuestosPageState extends State<PresupuestosPage> {
  final PresupuestoController _controller = PresupuestoController();
  final NumberFormat _formato = NumberFormat.decimalPattern('es');

  List<PresupuestoModel> _presupuestos = [];
  bool _soloVigentes = true;
  bool _cargando = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final lista = await _controller.listar(vigentes: _soloVigentes);
      if (!mounted) return;
      setState(() => _presupuestos = lista);
    } catch (e) {
      if (mounted)
        setState(() => _error = 'No se pudieron cargar los presupuestos: $e');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  String _fmt(Object v) => v is String ? v : _formato.format(v);

  String _rango(PresupuestoModel p) {
    final f = DateFormat('dd/MM/yyyy');
    return '${f.format(p.periodoInicio)} – ${f.format(p.periodoFin)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF04242C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF044454),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => context.canPop()
              ? context.pop()
              : context.go('/app_entry', extra: 0),
        ),
        title:
            const Text('Presupuestos', style: TextStyle(color: Colors.white)),
        actions: [
          TextButton(
            onPressed: () {
              setState(() => _soloVigentes = !_soloVigentes);
              _cargar();
            },
            child: Text(
              _soloVigentes ? 'Vigentes' : 'Todos',
              style: const TextStyle(color: Color(0xFF00BFA5)),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: const Color(0xFF00BFA5),
        onPressed: () async {
          await context.push('/presupuestoForm');
          if (mounted) _cargar();
        },
        child: const Icon(Icons.add, color: Colors.white),
      ),
      body: _cuerpo(),
    );
  }

  Widget _cuerpo() {
    if (_cargando) {
      return const Center(
          child: CircularProgressIndicator(color: Color(0xFF00BFA5)));
    }
    if (_error != null) {
      return Center(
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
      );
    }
    if (_presupuestos.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.account_balance_wallet_outlined,
                  color: Colors.white38, size: 64),
              const SizedBox(height: 12),
              Text(
                _soloVigentes
                    ? 'No tienes presupuestos vigentes'
                    : 'Aún no tienes presupuestos',
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () async {
                  await context.push('/presupuestoForm');
                  if (mounted) _cargar();
                },
                icon: const Icon(Icons.add),
                label: const Text('Crear presupuesto'),
              ),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      color: const Color(0xFF00BFA5),
      onRefresh: _cargar,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _presupuestos.length,
        itemBuilder: (_, i) => _tarjeta(_presupuestos[i]),
      ),
    );
  }

  Widget _tarjeta(PresupuestoModel p) {
    final avance = p.porcentajeGlobal.clamp(0.0, 1.0);
    return Card(
      color: const Color(0xFF044454),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        onTap: () async {
          await context.push('/presupuestoDetalle', extra: p);
          if (mounted) _cargar();
        },
        title: Row(
          children: [
            Expanded(
              child: Text(p.nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold)),
            ),
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                  color: p.colorEstadoGlobal, shape: BoxShape.circle),
            ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            Text('${_rango(p)} · ${p.tipoPeriodo}',
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: avance,
                minHeight: 8,
                backgroundColor: const Color(0xFF04242C),
                color: p.colorEstadoGlobal,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Disponible: ${_fmt(p.disponibleParaGastarExacto)} ${p.moneda}'
              ' · Gastado: ${_fmt(p.gastadoTotalExacto)} de ${_fmt(p.limiteTotalExacto)}',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ),
        trailing: const Icon(Icons.chevron_right, color: Colors.white54),
      ),
    );
  }
}
