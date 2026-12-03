import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ficha_pet/models/support_ticket.dart';
import 'package:ficha_pet/models/user.dart';
import 'package:ficha_pet/providers/auth_provider.dart';
import 'package:ficha_pet/providers/pet_provider.dart';
import 'package:ficha_pet/screens/feedback_support_screen.dart';
import 'package:ficha_pet/screens/profile_screen.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/media_storage_service.dart';
import 'package:ficha_pet/services/secure_session_storage.dart';
import 'package:ficha_pet/services/storage_service.dart';
import 'package:ficha_pet/services/telemetry_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('fp_v23_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('SupportTicket serializes cleanly and exposes Spanish labels', () {
    final ticket = SupportTicket.fromJson({
      'id': 'tkt_1',
      'userId': 'usr_vet',
      'userName': 'Dra. Gómez',
      'userRole': 'vet',
      'category': 'feature_request',
      'title': 'Calculadora de dosis',
      'description': 'Calcular por kg automáticamente.',
      'status': 'resolved',
      'adminReply': 'Incluida en la próxima versión.',
      'createdAt': '2026-12-02T10:00:00Z',
      'updatedAt': '2026-12-02T11:00:00Z',
    });

    expect(ticket.categoryLabel, 'Nueva función');
    expect(ticket.statusLabel, 'Resuelto');
    expect(ticket.adminReply, 'Incluida en la próxima versión.');
    final roundTrip = SupportTicket.fromJson(ticket.toJson());
    expect(roundTrip.id, 'tkt_1');
    expect(roundTrip.title, 'Calculadora de dosis');
  });

  test('TelemetryService scrubs PII, throttles duplicates, and fails silently offline', () async {
    final sentPayloads = <Map<String, dynamic>>[];
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_secret_123');

    var throwNetwork = false;
    final api = ApiService(
      client: MockClient((req) async {
        if (throwNetwork) throw const SocketException('Offline');
        if (req.method == 'POST' && req.url.path.endsWith('/telemetry')) {
          sentPayloads.add(json.decode(req.body) as Map<String, dynamic>);
          return http.Response(json.encode({'event': {'id': 'tel_1'}}), 201);
        }
        return http.Response('{}', 404);
      }),
      sessionStorage: session,
    );

    final telemetry = TelemetryService(apiService: api);
    final first = await telemetry.captureError(
      error: 'Error para dr.juan@clinica.com Bearer myjwt.token.abc password=MiClaveSecreta',
      stackTrace: StackTrace.current,
      route: 'DashboardScreen',
    );
    expect(first, isTrue);
    expect(sentPayloads.length, 1);
    final msg = sentPayloads.first['message'] as String;
    expect(msg.contains('dr.juan@clinica.com'), isFalse);
    expect(msg.contains('myjwt.token.abc'), isFalse);
    expect(msg.contains('MiClaveSecreta'), isFalse);
    expect(msg.contains(r'$1'), isFalse);
    expect(msg, contains('password=[REDACTED]'));

    // Duplicate same error is throttled
    final dup = await telemetry.captureError(
      error: 'Error para dr.juan@clinica.com Bearer myjwt.token.abc password=MiClaveSecreta',
      route: 'DashboardScreen',
    );
    expect(dup, isFalse);
    expect(sentPayloads.length, 1);

    // Offline fails gracefully without throwing
    throwNetwork = true;
    final off = await telemetry.captureError(
      error: 'Otro error distinto',
      route: 'ProfileScreen',
    );
    expect(off, isFalse);
  });

  testWidgets('ProfileScreen shows vet feature-request card for vet and support tile for owner', (tester) async {
    const vetUser = AppUser(
      id: 'usr_vet',
      name: 'Dr. Ruiz',
      email: 'vet@test.com',
      role: 'vet',
      clinicName: 'VetCare',
      createdAt: '2026-12-01T10:00:00Z',
    );
    const ownerUser = AppUser(
      id: 'usr_owner',
      name: 'Carlos',
      email: 'owner@test.com',
      role: 'owner',
      createdAt: '2026-12-01T10:00:00Z',
    );
    var loginAsOwner = false;

    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/auth/login')) {
          final u = loginAsOwner ? ownerUser : vetUser;
          return http.Response(
            json.encode({
              'token': loginAsOwner ? 'tok_owner' : 'tok_vet',
              'user': u.toJson(),
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/feedback/mine')) {
          return http.Response(json.encode({'tickets': []}), 200);
        }
        return http.Response(json.encode({'pets': [], 'activePetIds': [], 'deletedIds': []}), 200);
      }),
      sessionStorage: session,
    );

    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.login(email: 'vet@test.com', password: 'Password123');
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(baseDirProvider: () async => tempDir, mediaStorage: media);
    final petProvider = PetProvider(storageService: storage, mediaStorage: media, apiService: api);
    await petProvider.setActiveUser(vetUser);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: const MaterialApp(
          home: Scaffold(body: ProfileScreen(showDevControls: false)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('¿Falta alguna función clínica?'), findsOneWidget);
    expect(find.text('Sugerir mejora o reportar problema'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Soporte y Sugerencias'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Soporte y Sugerencias'), findsOneWidget);

    // Owner view shows general tile without vet-specific card
    loginAsOwner = true;
    await auth.login(email: 'owner@test.com', password: 'Password123');
    await petProvider.setActiveUser(ownerUser);
    await tester.pumpAndSettle();

    expect(find.textContaining('¿Falta alguna función clínica?'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Soporte y Sugerencias'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Soporte y Sugerencias'), findsOneWidget);
  });

  testWidgets('FeedbackSupportScreen submits ticket, renders admin replies, and avoids 360px overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    const vetUser = AppUser(
      id: 'usr_vet',
      name: 'Dra. Gómez',
      email: 'gomez@vet.com',
      role: 'vet',
      createdAt: '2026-12-01T10:00:00Z',
    );
    final tickets = <Map<String, dynamic>>[
      {
        'id': 'tkt_existing',
        'userId': 'usr_vet',
        'userName': 'Dra. Gómez',
        'userRole': 'vet',
        'category': 'clinical_workflow',
        'title': 'Exportar receta térmica',
        'description': 'Formato 80mm para impresora de mostrador.',
        'status': 'resolved',
        'adminReply': 'Ya lo agregamos en la hoja de ruta v2.4.',
        'createdAt': '2026-12-01T10:00:00Z',
        'updatedAt': '2026-12-02T10:00:00Z',
      },
    ];

    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/auth/login')) {
          return http.Response(json.encode({'token': 'tok_vet', 'user': vetUser.toJson()}), 200);
        }
        if (req.method == 'GET' && req.url.path.endsWith('/feedback/mine')) {
          return http.Response(json.encode({'tickets': tickets}), 200);
        }
        if (req.method == 'POST' && req.url.path.endsWith('/feedback')) {
          final body = json.decode(req.body) as Map<String, dynamic>;
          final created = {
            'id': 'tkt_new',
            'userId': 'usr_vet',
            'userName': 'Dra. Gómez',
            'userRole': 'vet',
            'category': body['category'] ?? 'feature_request',
            'title': body['title'],
            'description': body['description'],
            'status': 'open',
            'adminReply': '',
            'createdAt': '2026-12-02T12:00:00Z',
            'updatedAt': '2026-12-02T12:00:00Z',
          };
          tickets.insert(0, created);
          return http.Response(json.encode({'ticket': created}), 201);
        }
        return http.Response('{}', 200);
      }),
      sessionStorage: session,
    );

    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.login(email: 'gomez@vet.com', password: 'Password123');

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: const MaterialApp(
          home: FeedbackSupportScreen(initialCategory: 'feature_request'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Exportar receta térmica'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Exportar receta térmica'), findsOneWidget);
    expect(find.textContaining('Ya lo agregamos en la hoja de ruta v2.4.'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, 'Resumen corto *'),
      -250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Resumen corto *'),
      'Calculadora dosis mg/kg',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cuéntanos qué falta o qué ocurrió *'),
      'Sería útil calcular mg/kg directo desde el peso actual.',
    );
    await tester.scrollUntilVisible(
      find.widgetWithText(FilledButton, 'Enviar al equipo'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Enviar al equipo'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('Calculadora dosis mg/kg'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Calculadora dosis mg/kg'), findsOneWidget);
  });
}
