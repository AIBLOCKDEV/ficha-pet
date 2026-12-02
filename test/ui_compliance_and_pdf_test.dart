import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/models/user.dart';
import 'package:ficha_pet/providers/auth_provider.dart';
import 'package:ficha_pet/providers/pet_provider.dart';
import 'package:ficha_pet/screens/auth_screen.dart';
import 'package:ficha_pet/screens/dashboard_screen.dart';
import 'package:ficha_pet/screens/edit_pet_screen.dart';
import 'package:ficha_pet/screens/profile_screen.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/media_storage_service.dart';
import 'package:ficha_pet/services/pdf_service.dart';
import 'package:ficha_pet/services/secure_session_storage.dart';
import 'package:ficha_pet/services/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('fp_task7_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('Review Focus #4: PDFService builds offline Unicode PDF with accents and emojis without throwing', () async {
    final pet = Pet.empty().copyWith(
      id: 12345,
      name: 'Ñandú 🐶',
      type: 'dog',
      breed: 'Mestizo Español',
      gender: 'male',
      chip: 'yes',
      weight: '14.2',
      medicalHistory: [
        MedicalHistoryEntry(
          date: '2026-11-30T10:00:00.000Z',
          text: 'Vacuna séxtuple aplicada hoy 💉 — revisión clínica óptima',
        ),
      ],
    );

    final bytes = await PDFService().buildPetPdfBytes(pet);
    expect(bytes, isNotEmpty);
    final header = ascii.decode(bytes.sublist(0, 5), allowInvalid: true);
    expect(header, '%PDF-');
  });

  testWidgets('AuthScreen hides demo buttons when showDevControls is false, links privacy, and enforces 8-char password', (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = ApiService(
      client: MockClient((_) async => http.Response('{}', 200)),
      sessionStorage: session,
    );
    final auth = AuthProvider(apiService: api, sessionStorage: session);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: const MaterialApp(
          home: AuthScreen(showDevControls: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Política de Privacidad'), findsOneWidget);
    expect(find.text('Configurar servidor'), findsNothing);
    expect(find.textContaining('Demo'), findsNothing);

    await tester.enterText(find.byType(TextFormField).first, 'ana@test.com');
    await tester.enterText(find.byType(TextFormField).last, '1234');
    await tester.ensureVisible(find.text('Entrar a mi cuenta'));
    await tester.tap(find.text('Entrar a mi cuenta'));
    await tester.pumpAndSettle();
    expect(find.text('Mínimo 8 caracteres'), findsOneWidget);
  });

  testWidgets('EditPetScreen locks owner-only fields when logged in as linked vet', (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_vet');
    final api = ApiService(
      client: MockClient((_) async => http.Response('{}', 200)),
      sessionStorage: session,
    );
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );

    const vetUser = AppUser(
      id: 'usr_vet',
      name: 'Dra. Sofía',
      email: 'vet@test.com',
      role: 'vet',
      createdAt: '2026-11-30T10:00:00.000Z',
    );
    final linkedPet = Pet.empty().copyWith(
      id: 9991,
      ownerId: 'usr_owner',
      linkedVetIds: ['usr_vet'],
      name: 'Firulais',
      type: 'dog',
      gender: 'male',
      chip: 'yes',
      breed: 'Labrador',
      vaccineType: 'Rabia',
      dewormingProduct: 'Drontal',
    );
    await storage.savePets('usr_vet', [linkedPet]);

    final auth = AuthProvider(apiService: api, sessionStorage: session);
    final petProvider = PetProvider(
      storageService: storage,
      mediaStorage: media,
      apiService: api,
    );
    await petProvider.setActiveUser(vetUser);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: const MaterialApp(
          home: EditPetScreen(petId: 9991),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final nameField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Nombre de la mascota *'),
    );
    expect(nameField.enabled, isFalse);

    final vaccineField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Tipo de vacuna'),
    );
    expect(vaccineField.enabled, isTrue);
  });

  testWidgets('ProfileScreen exposes Delete Account, Privacy link, and hides server config in release mode', (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/auth/login')) {
          return http.Response(
            json.encode({
              'token': 'tok_1',
              'user': {
                'id': 'usr_1',
                'name': 'Ana',
                'email': 'ana@test.com',
                'role': 'owner',
                'createdAt': '2026-11-30T10:00:00.000Z',
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
      sessionStorage: session,
    );
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.login(email: 'ana@test.com', password: 'Password123');

    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );
    final petProvider = PetProvider(
      storageService: storage,
      mediaStorage: media,
      apiService: api,
    );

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

    expect(find.text('Configurar servidor y base de datos'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Eliminar mi cuenta'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Política de Privacidad'), findsOneWidget);
    expect(find.text('Eliminar mi cuenta'), findsOneWidget);
  });

  testWidgets('DashboardScreen displays non-destructive re-auth banner when needsReauth is true', (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/auth/login')) {
          return http.Response(
            json.encode({
              'token': 'tok_1',
              'user': {
                'id': 'usr_1',
                'name': 'Ana',
                'email': 'ana@test.com',
                'role': 'owner',
                'createdAt': '2026-11-30T10:00:00.000Z',
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
      sessionStorage: session,
    );
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.login(email: 'ana@test.com', password: 'Password123');
    auth.markNeedsReauth();

    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );
    final petProvider = PetProvider(
      storageService: storage,
      mediaStorage: media,
      apiService: api,
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: const MaterialApp(
          home: DashboardScreen(showDevControls: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Sesión expirada'), findsOneWidget);
    expect(find.text('Reautenticar'), findsOneWidget);
  });

  testWidgets('EditPetScreen preserves existing shareCode when owner edits and saves a pet', (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/pets/sync')) {
          return http.Response(
            json.encode({
              'pets': [],
              'activePetIds': [8801],
              'deletedIds': [],
            }),
            200,
          );
        }
        if (req.method == 'PUT') {
          final body = json.decode(req.body) as Map<String, dynamic>;
          return http.Response(json.encode({'pet': body['pet']}), 200);
        }
        return http.Response(
          json.encode({'pet': Pet.empty().copyWith(id: 8801).toJson()}),
          200,
        );
      }),
      sessionStorage: session,
    );
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );

    const ownerUser = AppUser(
      id: 'usr_owner',
      name: 'Carlos',
      email: 'carlos@test.com',
      role: 'owner',
      createdAt: '2026-11-30T10:00:00.000Z',
    );
    final existingPet = Pet.empty().copyWith(
      id: 8801,
      ownerId: 'usr_owner',
      shareCode: 'FP-KEEPME12',
      name: 'Luna',
      type: 'dog',
      gender: 'female',
      chip: 'yes',
      breed: 'Mestizo',
    );
    await storage.savePets('usr_owner', [existingPet]);

    final auth = AuthProvider(apiService: api, sessionStorage: session);
    final petProvider = PetProvider(
      storageService: storage,
      mediaStorage: media,
      apiService: api,
    );
    await petProvider.setActiveUser(ownerUser);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: const MaterialApp(
          home: EditPetScreen(petId: 8801),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nombre de la mascota *'),
      'Luna Editada',
    );
    final saveButton = find.widgetWithText(ElevatedButton, 'Guardar');
    await tester.scrollUntilVisible(
      saveButton,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(petProvider.pets.first.name, 'Luna Editada');
    expect(petProvider.pets.first.shareCode, 'FP-KEEPME12');
  });

  testWidgets('AuthScreen shows server configuration button when showDevControls is true', (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = ApiService(
      client: MockClient((_) async => http.Response('{"status":"ok"}', 200)),
      sessionStorage: session,
    );
    final auth = AuthProvider(apiService: api, sessionStorage: session);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: const MaterialApp(
          home: AuthScreen(showDevControls: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Configurar servidor'), findsOneWidget);
  });

  test('PDFService includes prescriptions in buildPetPdfBytes and builds single-recipe PDF', () async {
    final rx = Prescription(
      id: 'rx_pdf_1',
      vetId: 'usr_vet',
      vetName: 'Dra. Gómez',
      clinicName: 'Clínica Veterinaria Norte',
      diagnosis: 'Otitis externa bacteriana',
      generalNotes: 'Mantener el canal auditivo limpio y seco.',
      items: [
        PrescriptionItem(
          id: 'item_1',
          medicine: 'Otomax Gotas',
          dose: '4 gotas',
          intervalHours: 8,
          durationDays: 10,
          notes: 'Aplicar tras limpieza suave',
          isActive: true,
        ),
      ],
      createdAt: '2026-12-02T10:00:00Z',
      updatedAt: '2026-12-02T10:00:00Z',
    );
    final petBase = Pet.empty().copyWith(
      id: 901,
      name: 'Toby',
      type: 'dog',
      breed: 'Beagle',
    );
    final petWithRx = petBase.copyWith(prescriptions: [rx]);

    final service = PDFService();
    final baseBytes = await service.buildPetPdfBytes(petBase);
    final fullBytes = await service.buildPetPdfBytes(petWithRx);
    final rxBytes = await service.buildPrescriptionPdfBytes(petWithRx, rx);

    expect(fullBytes.length, greaterThan(baseBytes.length));
    expect(String.fromCharCodes(fullBytes.take(5)), '%PDF-');
    expect(rxBytes.length, greaterThan(500));
    expect(String.fromCharCodes(rxBytes.take(5)), '%PDF-');
  });
}
