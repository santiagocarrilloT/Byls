import 'package:byls_app/controllers/auth_controller.dart';
import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/sesion.dart';
import 'package:byls_app/src/pages/resetPassword.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  var envios = 0;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Sesion.token = null;
    Sesion.usuario = null;
    envios = 0;
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      envios++;
      // Una respuesta del contrato antiguo nunca debe convertirse en sesión.
      return {
        'token': 'token-legado-de-prueba',
        'usuario': {'id': 'otro', 'email': 'otro@ejemplo.test'},
      };
    };
  });

  tearDown(() {
    ApiService.transporte = null;
    Sesion.token = null;
    Sesion.usuario = null;
  });

  final noDisponible = isA<ApiException>()
      .having((e) => e.status, 'status', 503)
      .having((e) => e.mensaje, 'mensaje', AuthController.recuperacionNoDisponible);

  test('solicitar recuperación no envía credenciales ni crea sesión', () async {
    await expectLater(
        AuthController().resetPasswordCt('existente@ejemplo.test'),
        throwsA(noDisponible));
    expect(envios, 0);
    expect(Sesion.activa, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
  });

  test('verificar un código no sustituye la sesión existente', () async {
    await Sesion.guardar('sesion-original',
        {'id': 'original', 'email': 'original@ejemplo.test'});
    await expectLater(
        AuthController().verifyOTPandChangePassword(
            '123456', 'existente@ejemplo.test'),
        throwsA(noDisponible));
    expect(envios, 0);
    expect(Sesion.token, 'sesion-original');
    expect(Sesion.usuario!.id, 'original');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('byls_token'), isNull, reason: 'El token solo permanece en memoria');
  });

  testWidgets('la pantalla informa la indisponibilidad y no solicita códigos',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ResetPass()));
    expect(find.text(AuthController.recuperacionNoDisponible), findsOneWidget);
    final boton = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Recuperar Contraseña'));
    expect(boton.onPressed, isNull);
    expect(tester.widget<TextFormField>(find.byType(TextFormField)).enabled,
        isFalse);
    expect(find.byType(AlertDialog), findsNothing);
    expect(envios, 0);
  });
}
