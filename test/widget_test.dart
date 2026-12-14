import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:byls_app/services/offline/sync_service.dart';
import 'package:byls_app/widgets/sync_banner.dart';

void main() {
  tearDown(() {
    SyncService.online.value = true;
    SyncService.pendientes.value = 0;
    SyncService.sincronizando.value = false;
    SyncService.rechazadas.value = 0;
  });

  Future<void> montarBanner(WidgetTester tester) {
    return tester.pumpWidget(MaterialApp(
      home: Scaffold(
        appBar: AppBar(bottom: const SyncBanner()),
      ),
    ));
  }

  testWidgets('sin conexión muestra el aviso y el botón', (tester) async {
    SyncService.online.value = false;
    SyncService.pendientes.value = 2;

    await montarBanner(tester);

    expect(find.text('Sin conexión · 2 cambios pendientes'), findsOneWidget);
    expect(find.text('Sincronizar'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_off), findsOneWidget);
  });

  testWidgets('usa singular para un solo cambio', (tester) async {
    SyncService.online.value = false;
    SyncService.pendientes.value = 1;

    await montarBanner(tester);

    expect(find.text('Sin conexión · 1 cambio pendiente'), findsOneWidget);
  });

  testWidgets('con conexión y sin pendientes solo queda el botón',
      (tester) async {
    SyncService.online.value = true;
    SyncService.pendientes.value = 0;

    await montarBanner(tester);

    expect(find.text('Sin conexión'), findsNothing);
    expect(find.textContaining('cambios pendientes'), findsNothing);
    expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);
  });

  testWidgets('mientras sincroniza muestra el indicador', (tester) async {
    SyncService.online.value = true;
    SyncService.pendientes.value = 3;
    SyncService.sincronizando.value = true;

    await montarBanner(tester);

    expect(find.text('3 cambios pendientes'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Sincronizar'), findsNothing);
  });

  testWidgets('avisa cuando el servidor rechazó cambios', (tester) async {
    SyncService.online.value = true;
    SyncService.pendientes.value = 0;
    SyncService.rechazadas.value = 2;

    await montarBanner(tester);

    expect(find.text('2 cambios fueron rechazados por el servidor'),
        findsOneWidget);
    await tester.tap(find.text('Entendido'));
    await tester.pump();
    expect(SyncService.rechazadas.value, 0);
  });
}
