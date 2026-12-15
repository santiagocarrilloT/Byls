import 'package:byls_app/controllers/auth_controller.dart';
import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/services/sesion.dart';
import 'package:byls_app/src/pages/newPassword.dart';
import 'package:byls_app/router/routes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late List<String> envios;
  final permiso = List.filled(64, 'a').join();
  bool deshabilitado = false;
  bool codigoIncorrecto = false;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Sesion.token = null; Sesion.usuario = null;
    envios = []; deshabilitado = false; codigoIncorrecto = false;
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async {
      envios.add(ruta);
      if (deshabilitado) throw ApiException(503, AuthController.recuperacionNoDisponible);
      if (ruta == '/auth/recuperar') return {'mensaje': 'Si el correo está registrado'};
      if (ruta == '/auth/verificar-codigo') {
        if (codigoIncorrecto) throw ApiException(400, 'Código inválido, vencido o sin intentos disponibles');
        return {'permiso': permiso};
      }
      if (ruta == '/auth/restablecer-password') {
        expect(cuerpo!['permiso'], permiso);
        expect(cuerpo['nueva'], 'nueva123'); expect(cuerpo['confirmacion'], 'nueva123');
        return {'mensaje': 'Contraseña restablecida'};
      }
      throw StateError('Solicitud inesperada: $ruta');
    };
  });
  tearDown(() { ApiService.transporte = null; Sesion.token = null; Sesion.usuario = null; });

  test('solicitud y código no crean sesión ni persisten credenciales', () async {
    await AuthController().resetPasswordCt('prueba@ejemplo.test');
    expect(await AuthController().verifyOTPandChangePassword('123456', 'prueba@ejemplo.test'), permiso);
    expect(Sesion.activa, isFalse);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
  });
  test('un JWT de sesión legado no se acepta como permiso ni reemplaza la sesión', () async {
    await Sesion.guardar('sesion-original', {'id':'original', 'email':'original@ejemplo.test'});
    ApiService.transporte = (metodo, ruta, {query, cuerpo}) async => {
      'token':'jwt-legado', 'usuario':{'id':'otro','email':'otro@ejemplo.test'}
    };
    await expectLater(AuthController().verifyOTPandChangePassword('123456', 'prueba@ejemplo.test'), throwsA(isA<ApiException>()));
    expect(Sesion.token, 'sesion-original');
  });
  test('el modo deshabilitado comunica 503', () async {
    deshabilitado = true;
    await expectLater(AuthController().resetPasswordCt('prueba@ejemplo.test'), throwsA(isA<ApiException>().having((e)=>e.status,'status',503)));
  });

  Future<void> montar(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    CustomRoutes.router.go('/resetPass');
    await tester.pumpWidget(Provider<AuthController>(create: (_) => AuthController(),
      child: MaterialApp.router(routerConfig: CustomRoutes.router)));
    await tester.pumpAndSettle();
  }
  testWidgets('formulario muestra error del modo deshabilitado', (tester) async {
    deshabilitado = true; await montar(tester);
    await tester.enterText(find.byType(TextFormField), 'prueba@ejemplo.test');
    await tester.tap(find.text('Recuperar Contraseña')); await tester.pumpAndSettle();
    expect(find.textContaining(AuthController.recuperacionNoDisponible), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });
  testWidgets('correo, código, confirmación y regreso a login sin iniciar sesión', (tester) async {
    await montar(tester);
    await tester.enterText(find.byType(TextFormField), 'prueba@ejemplo.test');
    await tester.tap(find.text('Recuperar Contraseña')); await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.enterText(find.descendant(of:find.byType(AlertDialog), matching:find.byType(TextFormField)), '000000');
    codigoIncorrecto = true;
    await tester.tap(find.text('Ingresar')); await tester.pumpAndSettle();
    expect(find.textContaining('Código inválido'), findsOneWidget);
    codigoIncorrecto = false;
    await tester.tap(find.text('Ingresar')); await tester.pumpAndSettle();
    expect(find.byType(NewPassword), findsOneWidget); expect(Sesion.activa, isFalse);
    await tester.enterText(find.byType(TextFormField).at(0), 'nueva123');
    await tester.enterText(find.byType(TextFormField).at(1), 'distinta123');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Cambiar Contraseña')); await tester.pumpAndSettle();
    expect(find.text('Las contraseñas no coinciden'), findsOneWidget);
    expect(envios.contains('/auth/restablecer-password'), isFalse);
    await tester.enterText(find.byType(TextFormField).at(1), 'nueva123');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Cambiar Contraseña')); await tester.pumpAndSettle();
    expect(CustomRoutes.router.routeInformationProvider.value.uri.path, '/signIn');
    expect(envios.contains('/auth/restablecer-password'), isTrue); expect(Sesion.activa, isFalse);
    expect(envios.contains('/auth/login'), isFalse);
  });
  testWidgets('no se accede al cambio recuperado sin permiso', (tester) async {
    await montar(tester); CustomRoutes.router.go('/restablecerPassword');
    await tester.pumpAndSettle();
    expect(CustomRoutes.router.routeInformationProvider.value.uri.path, '/signIn');
  });
}
