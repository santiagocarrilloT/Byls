import 'package:flutter/material.dart';

import 'package:byls_app/services/offline/sync_service.dart';

/// Franja bajo la barra de la app con el estado del modo offline:
/// "Sin conexión · N cambios pendientes" y el botón "Sincronizar".
///
/// Home solo lo coloca cuando [SyncService.hayAviso] es `true`, así que su
/// altura es fija y no deja huecos.
class SyncBanner extends StatelessWidget implements PreferredSizeWidget {
  const SyncBanner({super.key});

  static const double altura = 40;

  @override
  Size get preferredSize => const Size.fromHeight(altura);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: SyncService.online,
      builder: (context, conectado, _) {
        return ValueListenableBuilder<int>(
          valueListenable: SyncService.pendientes,
          builder: (context, pendientes, __) {
            return ValueListenableBuilder<int>(
              valueListenable: SyncService.rechazadas,
              builder: (context, _, ____) => ValueListenableBuilder<bool>(
              valueListenable: SyncService.sincronizando,
              builder: (context, trabajando, ___) {
                final rechazadas = SyncService.rechazadas.value;
                final texto = _texto(conectado, pendientes, rechazadas);
                return Material(
                  color: conectado
                      ? const Color(0xFF0B5D3B)
                      : const Color(0xFF7A4300),
                  child: SizedBox(
                    height: altura,
                    child: Row(
                      children: [
                        const SizedBox(width: 12),
                        Icon(
                          conectado
                              ? Icons.cloud_upload_outlined
                              : Icons.cloud_off,
                          color: Colors.white,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            texto,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 13),
                          ),
                        ),
                        if (trabajando)
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 14),
                            child: SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor:
                                    AlwaysStoppedAnimation<Color>(Colors.white),
                              ),
                            ),
                          )
                        else if (rechazadas > 0)
                          TextButton(
                            onPressed: SyncService.descartarAvisoRechazadas,
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              minimumSize: const Size(0, altura),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('Entendido',
                                style: TextStyle(fontSize: 13)),
                          )
                        else
                          TextButton(
                            onPressed:
                                conectado ? SyncService.sincronizar : null,
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              disabledForegroundColor: Colors.white54,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              minimumSize: const Size(0, altura),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('Sincronizar',
                                style: TextStyle(fontSize: 13)),
                          ),
                      ],
                    ),
                  ),
                );
              },
              ),
            );
          },
        );
      },
    );
  }

  String _texto(bool conectado, int pendientes, int rechazadas) {
    if (SyncService.colaIlegible.value) return 'Cola ilegible: los datos se conservan y requieren revisión';
    if (rechazadas > 0 && pendientes > 0) return 'Hay cambios rechazados conservados para revisión';
    if (rechazadas > 0 && pendientes == 0 && conectado) {
      return rechazadas == 1
          ? '1 cambio fue rechazado por el servidor'
          : '$rechazadas cambios fueron rechazados por el servidor';
    }
    final cambios = pendientes == 1
        ? '1 cambio pendiente'
        : '$pendientes cambios pendientes';
    if (!conectado) {
      return pendientes > 0 ? 'Sin conexión · $cambios' : 'Sin conexión';
    }
    return pendientes > 0 ? cambios : '';
  }
}
