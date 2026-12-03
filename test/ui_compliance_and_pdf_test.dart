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
import 'package:ficha_pet/screens/notifications_screen.dart';
import 'package:ficha_pet/screens/profile_screen.dart';
import 'package:ficha_pet/screens/view_pet_screen.dart';
import 'package:ficha_pet/widgets/exams_widget.dart';
import 'package:ficha_pet/widgets/medical_history_widget.dart';
import 'package:ficha_pet/widgets/pet_messages_widget.dart';
import 'package:ficha_pet/widgets/prescriptions_widget.dart';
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
      find.widgetWithText(TextFormField, 'Tipo de vacuna *'),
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

  testWidgets('Vet Dashboard removes QR banner & top ReminderCard list, shows search/filters and priority-sorted PetCards', (tester) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_vet');
    final now = DateTime.now();
    final overdueDate =
        '${now.subtract(const Duration(days: 2)).year.toString().padLeft(4, '0')}-${now.subtract(const Duration(days: 2)).month.toString().padLeft(2, '0')}-${now.subtract(const Duration(days: 2)).day.toString().padLeft(2, '0')}';

    final zoe = Pet.empty().copyWith(
      id: 1,
      ownerId: 'usr_owner',
      linkedVetIds: ['usr_vet'],
      shareCode: 'FP-ZOE00001',
      name: 'Zoe',
      type: 'cat',
      breed: 'Siamés',
    );
    final rex = Pet.empty().copyWith(
      id: 2,
      ownerId: 'usr_owner',
      linkedVetIds: ['usr_vet'],
      shareCode: 'FP-REX00002',
      name: 'Rex',
      type: 'dog',
      breed: 'Labrador',
      nextVaccineDate: overdueDate,
    );
    final luna = Pet.empty().copyWith(
      id: 3,
      ownerId: 'usr_owner',
      linkedVetIds: ['usr_vet'],
      shareCode: 'FP-LUNA0003',
      name: 'Luna',
      type: 'dog',
      breed: 'Poodle',
      isPinned: true,
      pinnedNote: 'Control post-quirúrgico',
    );
    const vetUser = AppUser(
      id: 'usr_vet',
      name: 'Dr. Ruiz',
      email: 'vet@test.com',
      role: 'vet',
      clinicName: 'VetCare',
      createdAt: '2026-12-01T10:00:00Z',
    );

    final api = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/auth/login')) {
          return http.Response(
            json.encode({'token': 'tok_vet', 'user': vetUser.toJson()}),
            200,
          );
        }
        if (req.url.path.endsWith('/pets/sync')) {
          return http.Response(
            json.encode({
              'pets': [zoe.toJson(), rex.toJson(), luna.toJson()],
              'activePetIds': [1, 2, 3],
              'deletedIds': [],
              'messages': [],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
      sessionStorage: session,
    );
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );

    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.login(email: 'vet@test.com', password: 'Password123');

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
          home: DashboardScreen(showDevControls: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Redundant QR banner & standalone top reminders list are gone; FAB remains
    expect(find.text('Panel Veterinario'), findsNothing);
    expect(find.text('Escanear QR / Ingresar Código'), findsNothing);
    expect(find.text('Recordatorios Importantes'), findsNothing);
    expect(find.text('Escanear QR'), findsOneWidget);

    // Search bar & filter chips exist
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Todos'), findsOneWidget);
    expect(find.text('En observación'), findsWidgets);
    expect(find.text('Con alertas'), findsOneWidget);
    expect(find.text('Avisos'), findsOneWidget);

    // Priority order: Luna (top) before Rex before Zoe
    final lunaDy = tester.getTopLeft(find.text('Luna')).dy;
    final rexDy = tester.getTopLeft(find.text('Rex')).dy;
    final zoeDy = tester.getTopLeft(find.text('Zoe')).dy;
    expect(lunaDy, lessThan(rexDy));
    expect(rexDy, lessThan(zoeDy));

    // Inline observation note & status pills inside cards
    expect(find.textContaining('Control post-quirúrgico'), findsOneWidget);
    expect(find.text('Al día'), findsOneWidget);

    // Filter chip 'En observación' shows only Luna
    await tester.tap(find.widgetWithText(FilterChip, 'En observación'));
    await tester.pumpAndSettle();
    expect(find.text('Luna'), findsOneWidget);
    expect(find.text('Rex'), findsNothing);

    // Search by clinical shareCode works across 'Todos'
    await tester.tap(find.widgetWithText(FilterChip, 'Todos'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'FP-REX');
    await tester.pumpAndSettle();
    expect(find.text('Rex'), findsOneWidget);
    expect(find.text('Luna'), findsNothing);
  });

  testWidgets('Owner cannot delete vet-authored history/exams or edit vet-certified vaccine locks in EditPetScreen', (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_owner');
    const ownerUser = AppUser(
      id: 'usr_owner',
      name: 'Carlos',
      email: 'carlos@test.com',
      role: 'owner',
      createdAt: '2026-12-01T10:00:00Z',
    );
    final api = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/auth/login')) {
          return http.Response(
            json.encode({'token': 'tok_owner', 'user': ownerUser.toJson()}),
            200,
          );
        }
        if (req.url.path.endsWith('/pets/sync')) {
          return http.Response(
            json.encode({
              'pets': [],
              'activePetIds': [7701],
              'deletedIds': [],
            }),
            200,
          );
        }
        if (req.method == 'PUT') {
          final body = json.decode(req.body) as Map<String, dynamic>;
          return http.Response(json.encode({'pet': body['pet']}), 200);
        }
        return http.Response('{}', 200);
      }),
      sessionStorage: session,
    );
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );

    final rx = Prescription(
      id: 'rx_keep',
      vetId: 'usr_vet',
      vetName: 'Dr. Ruiz',
      diagnosis: 'Bronquitis',
      items: [
        PrescriptionItem(
          id: 'item_keep',
          medicine: 'Jarabe',
          dose: '5 ml',
          intervalHours: 8,
          durationDays: 7,
        ),
      ],
      createdAt: '2026-12-02T09:00:00Z',
      updatedAt: '2026-12-02T09:00:00Z',
    );
    final lockedPet = Pet.empty().copyWith(
      id: 7701,
      ownerId: 'usr_owner',
      linkedVetIds: ['usr_vet'],
      shareCode: 'FP-LOCK7701',
      name: 'Kira',
      type: 'dog',
      gender: 'female',
      chip: 'yes',
      vaccineType: 'Rabia Certificada',
      nextVaccineDate: '2027-05-01',
      clinicalLocks: const ClinicalLocks(
        vaccineByVet: true,
        vaccineVetName: 'Dr. Ruiz',
      ),
      prescriptions: [rx],
      medicalHistory: [
        MedicalHistoryEntry(
          id: 'h_vet',
          date: '2026-12-01T10:00:00Z',
          text: 'Control post operatorio',
          authorRole: 'vet',
          authorId: 'usr_vet',
          authorName: 'Dr. Ruiz',
        ),
        MedicalHistoryEntry(
          id: 'h_owner',
          date: '2026-12-01T11:00:00Z',
          text: 'Comió bien hoy',
          authorRole: 'owner',
          authorId: 'usr_owner',
          authorName: 'Carlos',
        ),
      ],
      files: PetFiles.empty().copyWith(
        exams: [
          ExamFile(
            id: 'e_vet',
            name: 'radiografia_vet.jpg',
            type: 'image/jpeg',
            data: 'abc',
            authorRole: 'vet',
            authorId: 'usr_vet',
            authorName: 'Dr. Ruiz',
          ),
          ExamFile(
            id: 'e_owner',
            name: 'nota_propia.jpg',
            type: 'image/jpeg',
            data: 'abc',
            authorRole: 'owner',
            authorId: 'usr_owner',
            authorName: 'Carlos',
          ),
        ],
      ),
    );
    await storage.savePets('usr_owner', [lockedPet]);

    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.login(email: 'carlos@test.com', password: 'Password123');
    final petProvider = PetProvider(
      storageService: storage,
      mediaStorage: media,
      apiService: api,
    );
    await petProvider.setActiveUser(ownerUser);

    // 1. MedicalHistoryWidget & ExamsWidget hide delete button on vet items
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  MedicalHistoryWidget(pet: lockedPet),
                  ExamsWidget(pet: lockedPet),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Only 1 delete icon in MedicalHistoryWidget and 1 in ExamsWidget (for owner items, not vet items)
    expect(find.byIcon(Icons.delete_outline_rounded), findsNWidgets(2));
    expect(find.textContaining('Certificado'), findsWidgets);

    // 2. EditPetScreen locks vaccine fields while preserving prescriptions on owner save
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: const MaterialApp(
          home: EditPetScreen(petId: 7701),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Certificado por veterinario'), findsOneWidget);
    final vacField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Tipo de vacuna *'),
    );
    expect(vacField.enabled, isFalse);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nombre de la mascota *'),
      'Kira Editada',
    );
    final saveBtn = find.widgetWithText(ElevatedButton, 'Guardar');
    await tester.scrollUntilVisible(
      saveBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    final saved = petProvider.getPetById(7701)!;
    expect(saved.name, 'Kira Editada');
    expect(saved.prescriptions.length, 1);
    expect(saved.vaccineType, 'Rabia Certificada');
  });

  testWidgets('ViewPetScreen integrates PrescriptionsWidget & PetMessagesWidget with vet/owner role gating', (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_vet');
    final rx = Prescription(
      id: 'rx_view_1',
      vetId: 'usr_vet',
      vetName: 'Dr. Ruiz',
      clinicName: 'VetCare',
      diagnosis: 'Conjuntivitis',
      items: [
        PrescriptionItem(
          id: 'i_view_1',
          medicine: 'Colirio oftálmico',
          dose: '2 gotas',
          intervalHours: 8,
          durationDays: 7,
          isActive: true,
        ),
      ],
      createdAt: '2026-12-02T09:00:00Z',
      updatedAt: '2026-12-02T09:00:00Z',
    );
    final pet = Pet.empty().copyWith(
      id: 6601,
      ownerId: 'usr_owner',
      linkedVetIds: ['usr_vet'],
      shareCode: 'FP-VIEW6601',
      name: 'Milo',
      type: 'dog',
      prescriptions: [rx],
      pinnedByVetCount: 1,
      pinnedNotes: const ['Post-op ojos'],
      isPinned: true,
      pinnedNote: 'Post-op ojos',
    );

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
      email: 'carlos@test.com',
      role: 'owner',
      createdAt: '2026-12-01T10:00:00Z',
    );
    var loginAsOwner = false;

    final api = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/auth/login')) {
          final user = loginAsOwner ? ownerUser : vetUser;
          return http.Response(
            json.encode({
              'token': loginAsOwner ? 'tok_owner' : 'tok_vet',
              'user': user.toJson(),
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/pets/sync')) {
          return http.Response(
            json.encode({
              'pets': [pet.toJson()],
              'activePetIds': [6601],
              'deletedIds': [],
              'messages': [],
            }),
            200,
          );
        }
        if (req.method == 'POST' && req.url.path.endsWith('/messages')) {
          final body = json.decode(req.body) as Map<String, dynamic>;
          return http.Response(
            json.encode({
              'message': {
                'id': 'm_new',
                'petId': 6601,
                'senderId': 'usr_vet',
                'senderName': 'Dr. Ruiz',
                'senderRole': 'vet',
                'body': body['body'],
                'readBy': ['usr_vet'],
                'createdAt': '2026-12-02T12:00:00Z',
              },
            }),
            201,
          );
        }
        return http.Response('{}', 200);
      }),
      sessionStorage: session,
    );
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );

    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.login(email: 'vet@test.com', password: 'Password123');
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
          home: ViewPetScreen(petId: 6601),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PrescriptionsWidget), findsOneWidget);
    expect(find.byType(PetMessagesWidget), findsOneWidget);
    expect(find.text('Emitir récipe'), findsOneWidget);
    expect(find.text('PDF Récipe'), findsOneWidget);
    expect(find.textContaining('En observación'), findsWidgets);

    // Vet can send message via PetMessagesWidget
    await tester.scrollUntilVisible(
      find.byType(PetMessagesWidget),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Escribe un aviso corto...'),
      'Aplicar compresa tibia',
    );
    await tester.tap(find.byTooltip('Enviar aviso'));
    await tester.pumpAndSettle();
    expect(find.text('Aplicar compresa tibia'), findsOneWidget);

    // Owner view hides 'Emitir récipe' and shows owner treatment alarm badge
    loginAsOwner = true;
    await auth.login(email: 'carlos@test.com', password: 'Password123');
    await petProvider.setActiveUser(ownerUser);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: const MaterialApp(
          home: ViewPetScreen(petId: 6601),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Emitir récipe'), findsNothing);
    expect(find.text('PDF Récipe'), findsOneWidget);
    expect(find.textContaining('Alarma activa cada 8h'), findsOneWidget);
  });

  testWidgets('PrescriptionsWidget and PetMessagesWidget render without overflow on a 360px phone', (tester) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final pet = Pet.empty().copyWith(
      id: 7,
      ownerId: 'usr_owner',
      linkedVetIds: ['usr_vet'],
      name: 'Toby',
      type: 'dog',
      prescriptions: [
        Prescription(
          id: 'rx_narrow',
          vetId: 'usr_vet',
          vetName: 'Dra. Maria Fernanda de los Angeles Gutierrez',
          clinicName: 'Clinica Veterinaria Integral del Norte',
          diagnosis: 'Dermatitis atopica cronica con sobreinfeccion bacteriana',
          items: [
            PrescriptionItem(
              id: 'it_n',
              medicine: 'Cefalexina 500 mg comprimidos recubiertos',
              dose: '1 comprimido',
              intervalHours: 12,
              durationDays: 14,
            ),
          ],
          createdAt: '2026-12-02T09:00:00Z',
          updatedAt: '2026-12-02T09:00:00Z',
        ),
      ],
    );

    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_vet');
    final api = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/pets/sync')) {
          return http.Response(
            json.encode({
              'pets': [pet.toJson()],
              'activePetIds': [7],
              'deletedIds': [],
              'messages': [
                {
                  'id': 'm_long',
                  'petId': 7,
                  'senderId': 'usr_owner',
                  'senderName': 'Juan Sebastian Alejandro Rodriguez Montenegro',
                  'senderRole': 'owner',
                  'body': 'Hola doctora',
                  'readBy': ['usr_owner', 'usr_vet'],
                  'createdAt': '2026-12-02T10:00:00Z',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
      sessionStorage: session,
    );
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(baseDirProvider: () async => tempDir, mediaStorage: media);
    final petProvider = PetProvider(storageService: storage, mediaStorage: media, apiService: api);
    await petProvider.setActiveUser(const AppUser(
      id: 'usr_vet',
      name: 'Dra. Maria',
      email: 'vet@test.com',
      role: 'vet',
      createdAt: '2026-12-01T10:00:00Z',
    ));
    final auth = AuthProvider(apiService: api, sessionStorage: session);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  PrescriptionsWidget(pet: petProvider.getPetById(7)!),
                  PetMessagesWidget(pet: petProvider.getPetById(7)!),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('PDF Récipe'), findsOneWidget);
    expect(find.textContaining('Juan Sebastian'), findsOneWidget);
  });

  testWidgets('Pin observation dialog disposes TextEditingController cleanly across close animation', (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_vet');
    final pet = Pet.empty().copyWith(
      id: 6602,
      ownerId: 'usr_owner',
      linkedVetIds: ['usr_vet'],
      name: 'Nala',
      type: 'cat',
    );
    const vetUser = AppUser(
      id: 'usr_vet',
      name: 'Dr. Ruiz',
      email: 'vet@test.com',
      role: 'vet',
      createdAt: '2026-12-01T10:00:00Z',
    );
    final api = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/auth/login')) {
          return http.Response(
            json.encode({'token': 'tok_vet', 'user': vetUser.toJson()}),
            200,
          );
        }
        if (req.url.path.endsWith('/pets/sync')) {
          return http.Response(
            json.encode({
              'pets': [pet.toJson()],
              'activePetIds': [6602],
              'deletedIds': [],
              'messages': [],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
      sessionStorage: session,
    );
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(baseDirProvider: () async => tempDir, mediaStorage: media);
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.login(email: 'vet@test.com', password: 'Password123');
    final petProvider = PetProvider(storageService: storage, mediaStorage: media, apiService: api);
    await petProvider.setActiveUser(vetUser);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: const MaterialApp(
          home: ViewPetScreen(petId: 6602),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Anclar en observación'));
    await tester.pumpAndSettle();
    expect(find.text('Anclar a Nala en observación'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'EditPetScreen enforces mandatory fields and allows skipping via "No la tengo" checkboxes',
      (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = ApiService(
      client: MockClient((_) async => http.Response('{}', 200)),
      sessionStorage: session,
    );
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );
    const owner = AppUser(
      id: 'usr_owner_new',
      name: 'Renny',
      email: 'renny@test.com',
      role: 'owner',
      createdAt: '2026-12-01T10:00:00Z',
    );
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    final petProvider = PetProvider(
      storageService: storage,
      mediaStorage: media,
      apiService: api,
    );
    await petProvider.setActiveUser(owner);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: const MaterialApp(
          home: EditPetScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Fill only Name + Tipo + Sexo + Microchip and attempt to save -> blocked by mandatory fields.
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nombre de la mascota *'),
      'Cachorro',
    );
    await tester.tap(find.text('Perro'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Macho'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Macho'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('No'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();

    final saveBtn = find.widgetWithText(ElevatedButton, 'Guardar');
    await tester.scrollUntilVisible(
      saveBtn,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(petProvider.pets, isEmpty);
    expect(find.text('Revisa los campos marcados en rojo'), findsOneWidget);

    // Tick all 6 "No la tengo" checkboxes to skip unavailable info.
    for (final key in const [
      ValueKey('skip_birthday'),
      ValueKey('skip_weight'),
      ValueKey('skip_breed'),
      ValueKey('skip_vaccine'),
      ValueKey('skip_deworming'),
      ValueKey('skip_emergency'),
    ]) {
      final cb = find.byKey(key);
      await tester.ensureVisible(cb);
      await tester.pumpAndSettle();
      await tester.tap(cb);
      await tester.pumpAndSettle();
    }

    await tester.scrollUntilVisible(
      saveBtn,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(petProvider.pets.length, 1);
    expect(petProvider.pets.first.name, 'Cachorro');
    expect(petProvider.pets.first.birthday, '');
  });

  testWidgets(
      'Production UI cleanup: Dashboard menu, ProfileScreen, and NotificationsScreen hide JSON/sync/push test UI',
      (tester) async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_owner_ui');
    const owner = AppUser(
      id: 'usr_owner_ui',
      name: 'Renny',
      email: 'renny@test.com',
      role: 'owner',
      createdAt: '2026-12-01T10:00:00Z',
    );
    final api = ApiService(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/auth/login')) {
          return http.Response(
            json.encode({'token': 'tok_owner_ui', 'user': owner.toJson()}),
            200,
          );
        }
        return http.Response(
          json.encode({
            'pets': [],
            'activePetIds': [],
            'deletedIds': [],
            'messages': [],
          }),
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
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    await auth.login(email: 'renny@test.com', password: 'Password123');
    final petProvider = PetProvider(
      storageService: storage,
      mediaStorage: media,
      apiService: api,
    );
    await petProvider.setActiveUser(owner);

    // 1. Dashboard 3-dots menu: ONLY "Cerrar sesión"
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

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Cerrar sesión'), findsOneWidget);
    expect(find.textContaining('JSON'), findsNothing);
    expect(find.textContaining('Rocky'), findsNothing);

    // 2. ProfileScreen: no JSON export, no cloud sync tile
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: MaterialApp(
          key: UniqueKey(),
          home: const Scaffold(body: ProfileScreen(showDevControls: false)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Cuenta y Privacidad'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('JSON'), findsNothing);
    expect(find.textContaining('Sincronización en la nube'), findsNothing);
    expect(find.text('Cuenta y Privacidad'), findsOneWidget);

    // 3. NotificationsScreen: title "Notificaciones", no "Motor de", no "Push", no test button
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PetProvider>.value(value: petProvider),
        ],
        child: MaterialApp(
          key: UniqueKey(),
          home: const Scaffold(body: NotificationsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Notificaciones'), findsOneWidget);
    expect(find.textContaining('Motor de'), findsNothing);
    expect(find.textContaining('Push'), findsNothing);
    expect(find.textContaining('push'), findsNothing);
    expect(find.textContaining('Probar'), findsNothing);
  });
}
