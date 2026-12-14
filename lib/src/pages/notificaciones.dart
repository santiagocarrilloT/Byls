import 'package:byls_app/controllers/notificacion_controller.dart';
import 'package:byls_app/models/notificacion_model.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

/// Página de notificaciones (RF-21). El backend ya devuelve no-leídas
/// primero; tocar una la marca como leída y abre su presupuesto. El estado
/// vive en [NotificacionController] (compartido con el badge de Home).
class NotificacionesPage extends StatefulWidget {
  const NotificacionesPage({super.key});

  @override
  State<NotificacionesPage> createState() => _NotificacionesPageState();
}

class _NotificacionesPageState extends State<NotificacionesPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<NotificacionController>().cargar();
    });
  }

  Future<void> _abrir(NotificacionModel n) async {
    final ctrl = context.read<NotificacionController>();
    if (!n.leida) {
      try {
        await ctrl.marcarLeida(n.id);
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('No se pudo marcar como leída: $e'),
          backgroundColor: Colors.red,
        ));
      }
    }
    if (!mounted) return;
    final presupuestoId = n.presupuestoId;
    if (presupuestoId != null && presupuestoId.isNotEmpty) {
      await context.push('/presupuestoDetalle', extra: presupuestoId);
    }
  }

  Future<void> _marcarTodas() async {
    try {
      await context.read<NotificacionController>().marcarTodas();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Error al marcar todas: $e'),
        backgroundColor: Colors.red,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<NotificacionController>(
      builder: (context, ctrl, _) {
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
            title: const Text('Notificaciones',
                style: TextStyle(color: Colors.white)),
            actions: [
              IconButton(
                icon: const Icon(Icons.done_all, color: Colors.white),
                tooltip: 'Marcar todas como leídas',
                onPressed: ctrl.noLeidas > 0 ? _marcarTodas : null,
              ),
            ],
          ),
          body: _cuerpo(ctrl),
        );
      },
    );
  }

  Widget _cuerpo(NotificacionController ctrl) {
    if (ctrl.cargando && ctrl.notificaciones.isEmpty) {
      return const Center(
          child: CircularProgressIndicator(color: Color(0xFF00BFA5)));
    }
    if (ctrl.error != null && ctrl.notificaciones.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(ctrl.error!,
                  style: const TextStyle(color: Colors.white70),
                  textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: ctrl.cargar,
                icon: const Icon(Icons.refresh),
                label: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }
    if (ctrl.notificaciones.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.notifications_none, color: Colors.white38, size: 64),
            SizedBox(height: 12),
            Text('Sin notificaciones', style: TextStyle(color: Colors.white70)),
          ],
        ),
      );
    }
    return RefreshIndicator(
      color: const Color(0xFF00BFA5),
      onRefresh: ctrl.cargar,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: ctrl.notificaciones.length,
        itemBuilder: (_, i) => _item(ctrl.notificaciones[i]),
      ),
    );
  }

  Widget _item(NotificacionModel n) {
    final formato = DateFormat('dd/MM/yyyy HH:mm');
    return Card(
      color: n.leida ? const Color(0xFF044454) : const Color(0xFF065A6E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        onTap: () => _abrir(n),
        leading: Stack(
          children: [
            CircleAvatar(
              backgroundColor: n.colorTipo.withValues(alpha: 0.2),
              child: Icon(n.iconoTipo, color: n.colorTipo),
            ),
            if (!n.leida)
              const Positioned(
                right: 0,
                top: 0,
                child:
                    CircleAvatar(radius: 5, backgroundColor: Color(0xFF00BFA5)),
              ),
          ],
        ),
        title: Text(
          n.mensaje,
          style: TextStyle(
            color: Colors.white,
            fontWeight: n.leida ? FontWeight.normal : FontWeight.bold,
          ),
        ),
        subtitle: Text(
          formato.format(n.creadaEn),
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
        trailing: n.leida
            ? const Icon(Icons.drafts_outlined, color: Colors.white38)
            : const Icon(Icons.mark_email_read_outlined,
                color: Color(0xFF00BFA5)),
      ),
    );
  }
}
