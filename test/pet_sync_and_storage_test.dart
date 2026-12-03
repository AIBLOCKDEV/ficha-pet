import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/models/user.dart';
import 'package:ficha_pet/providers/pet_provider.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/media_storage_service.dart';
import 'package:ficha_pet/services/secure_session_storage.dart';
import 'package:ficha_pet/services/storage_service.dart';

Pet _makePet({required String name, String nextVaccine = ''}) {
  return Pet.empty().copyWith(
    name: name,
    type: 'dog',
    gender: 'male',
    chip: 'yes',
    weight: '10.0',
    nextVaccineDate: nextVaccine,
  );
}

Uint8List _generateLargePng(int width, int height) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y += 2) {
    for (var x = 0; x < width; x += 2) {
      image.setPixelRgb(x, y, (x * 7) % 255, (y * 13) % 255, ((x + y) * 3) % 255);
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('fp_task5_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('MediaStorageService compresses oversized images to <= 600KB JPEG on disk and round-trips to data URI', () async {
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final rawPng = _generateLargePng(1800, 1800);

    final path = await media.saveCompressedImage(
      userId: 'usr_1',
      bytes: rawPng,
      kind: MediaKind.exam,
    );

    expect(path.startsWith(tempDir.path), isTrue);
    expect(path.contains('media/usr_1'), isTrue);
    final savedFile = File(path);
    expect(savedFile.existsSync(), isTrue);
    expect(savedFile.lengthSync(), lessThanOrEqualTo(600 * 1024));

    final decoded = img.decodeImage(savedFile.readAsBytesSync());
    expect(decoded, isNotNull);
    expect(decoded!.width, lessThanOrEqualTo(1200));
    expect(decoded.height, lessThanOrEqualTo(1200));

    final dataUri = await media.toDataUri(path);
    expect(dataUri.startsWith('data:image/jpeg;base64,'), isTrue);

    await media.deleteUserMedia('usr_1');
    expect(savedFile.existsSync(), isFalse);
  });

  test('StorageService isolates pets per user and migrates legacy SharedPreferences once', () async {
    final legacyPet = _makePet(name: 'LegacyDog')
      ..id = 9901
      ..ownerId = 'usr_owner';
    SharedPreferences.setMockInitialValues({
      'allPetsData': json.encode({
        'allPets': [legacyPet.toJson()],
      }),
    });

    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );

    final ownerPets = await storage.loadPets('usr_owner');
    expect(ownerPets.map((p) => p.name), ['LegacyDog']);

    final vetPets = await storage.loadPets('usr_vet');
    expect(vetPets, isEmpty);

    await storage.deleteUserData('usr_owner');
    expect(await storage.loadPets('usr_owner'), isEmpty);
  });

  test('PetProvider supports offline delete anti-resurrection, passive pruning, 401 non-destructive reauth, and 403 vet revocation', () async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_owner');

    final serverPets = <int, Map<String, dynamic>>{};
    final tombstones = <int>{};
    var offline = false;
    var force401 = false;
    var force403OnPetId = -1;

    var activeActor = 'usr_owner';
    final client = MockClient((req) async {
      if (offline) throw const SocketException('Offline');
      if (force401) {
        return http.Response(json.encode({'error': 'Token expirado'}), 401);
      }

      final path = req.url.path;
      if (req.method == 'POST' && path.endsWith('/pets/sync')) {
        final body = json.decode(req.body) as Map<String, dynamic>;
        for (final rawId in (body['deletedIds'] as List? ?? [])) {
          final id = (rawId as num).toInt();
          serverPets.remove(id);
          tombstones.add(id);
        }
        final visiblePets = serverPets.values.where((p) {
          final vets = (p['linkedVetIds'] as List?)?.cast<String>() ?? const [];
          return p['ownerId'] == activeActor || vets.contains(activeActor);
        }).toList();
        return http.Response(
          json.encode({
            'pets': visiblePets,
            'deletedIds': tombstones.toList(),
            'activePetIds': visiblePets.map((p) => p['id']).toList(),
            'serverTime': DateTime.now().toUtc().toIso8601String(),
          }),
          200,
        );
      }

      final putMatch = RegExp(r'/pets/(\d+)$').firstMatch(path);
      if (req.method == 'PUT' && putMatch != null) {
        final id = int.parse(putMatch.group(1)!);
        if (id == force403OnPetId) {
          return http.Response(json.encode({'error': 'Acceso revocado'}), 403);
        }
        final incoming = Map<String, dynamic>.from(
          (json.decode(req.body) as Map)['pet'] as Map,
        );
        serverPets[id] = incoming;
        return http.Response(json.encode({'pet': incoming}), 200);
      }

      final delMatch = RegExp(r'/pets/(\d+)$').firstMatch(path);
      if (req.method == 'DELETE' && delMatch != null) {
        final id = int.parse(delMatch.group(1)!);
        serverPets.remove(id);
        tombstones.add(id);
        return http.Response(json.encode({'deleted': true}), 200);
      }

      return http.Response('{}', 404);
    });

    final api = ApiService(client: client, sessionStorage: session);
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );

    var unauthorizedTriggered = false;
    final provider = PetProvider(
      storageService: storage,
      mediaStorage: media,
      apiService: api,
      onUnauthorized: () {
        unauthorizedTriggered = true;
      },
    );

    final owner = AppUser(
      id: 'usr_owner',
      name: 'Dueño',
      email: 'owner@test.com',
      role: 'owner',
      createdAt: DateTime.now().toIso8601String(),
    );
    await provider.setActiveUser(owner);

    // Create online -> synced to server
    await provider.addPet(_makePet(name: 'Rex'));
    final rexId = provider.pets.first.id!;
    expect(serverPets.containsKey(rexId), isTrue);

    // Delete offline -> queued in deletedPetIds; survives reload; deleted on server when online
    offline = true;
    await provider.deletePet(rexId);
    expect(provider.pets, isEmpty);
    var syncState = await storage.loadSyncState('usr_owner');
    expect(syncState.deletedPetIds, contains(rexId));

    offline = false;
    await provider.syncNow();
    expect(serverPets.containsKey(rexId), isFalse);
    syncState = await storage.loadSyncState('usr_owner');
    expect(syncState.deletedPetIds, isEmpty);

    // Review Focus #2 (part 2): 401 during sync preserves local pet & dirtyPetIds
    offline = true;
    await provider.addPet(_makePet(name: 'Pendiente401'));
    final pendingId = provider.pets.first.id!;
    offline = false;
    force401 = true;

    await provider.syncNow();
    expect(unauthorizedTriggered, isTrue);
    expect(provider.pets.map((p) => p.name), ['Pendiente401']);
    syncState = await storage.loadSyncState('usr_owner');
    expect(syncState.dirtyPetIds, contains(pendingId));

    // Clear 401, sync succeeds
    force401 = false;
    await provider.syncNow();
    syncState = await storage.loadSyncState('usr_owner');
    expect(syncState.dirtyPetIds, isEmpty);

    // 403 revocation removes pet locally for vet
    activeActor = 'usr_vet';
    final vet = AppUser(
      id: 'usr_vet',
      name: 'Vet',
      email: 'vet@test.com',
      role: 'vet',
      createdAt: DateTime.now().toIso8601String(),
    );
    await provider.setActiveUser(vet);
    final linkedLocal = _makePet(name: 'Revocada')
      ..id = 777001
      ..ownerId = 'usr_owner'
      ..linkedVetIds = ['usr_vet'];
    await storage.savePets('usr_vet', [linkedLocal]);
    await storage.saveSyncState(
      'usr_vet',
      SyncState(dirtyPetIds: {777001}),
    );
    force403OnPetId = 777001;
    await provider.loadPets();
    expect(provider.pets, isEmpty);

    // Passive pruning via activePetIds when owner revokes/deletes while vet is not editing
    final passiveRevoked = _makePet(name: 'PasivaRevocada')
      ..id = 888002
      ..ownerId = 'usr_owner'
      ..linkedVetIds = ['usr_vet'];
    await storage.savePets('usr_vet', [passiveRevoked]);
    await storage.saveSyncState('usr_vet', SyncState());
    await provider.loadPets();
    expect(provider.pets, isEmpty);
  });

  test('PetProvider clinical sorting, vet-immutability locks, prescriptions, pin, and messages work without lingering timers', () async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime.now();
    final todayIso = now.toUtc().toIso8601String();
    final overdueDate =
        '${now.subtract(const Duration(days: 2)).year.toString().padLeft(4, '0')}-${now.subtract(const Duration(days: 2)).month.toString().padLeft(2, '0')}-${now.subtract(const Duration(days: 2)).day.toString().padLeft(2, '0')}';

    final serverPets = <int, Map<String, dynamic>>{};
    final serverMessages = <int, List<Map<String, dynamic>>>{};

    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_owner');

    final client = MockClient((req) async {
      final path = req.url.path;
      final putMatch = RegExp(r'/pets/(\d+)$').firstMatch(path);
      if (req.method == 'PUT' && putMatch != null) {
        final id = int.parse(putMatch.group(1)!);
        final decoded = json.decode(req.body) as Map<String, dynamic>;
        final petMap = Map<String, dynamic>.from(
          (decoded['pet'] as Map<String, dynamic>?) ?? decoded,
        );
        serverPets[id] = petMap;
        return http.Response(json.encode({'pet': petMap}), 200);
      }
      if (req.method == 'POST' && path.endsWith('/pets/sync')) {
        final msgs = serverMessages.values.expand((e) => e).toList();
        return http.Response(
          json.encode({
            'pets': serverPets.values.toList(),
            'activePetIds': serverPets.keys.toList(),
            'deletedIds': [],
            'messages': msgs,
            'serverTime': DateTime.now().toUtc().toIso8601String(),
          }),
          200,
        );
      }
      final pinMatch = RegExp(r'/pets/(\d+)/pin$').firstMatch(path);
      if (req.method == 'PATCH' && pinMatch != null) {
        final id = int.parse(pinMatch.group(1)!);
        final body = json.decode(req.body) as Map<String, dynamic>;
        final p = Map<String, dynamic>.from(serverPets[id]!);
        p['isPinned'] = body['isPinned'] == true;
        p['pinnedNote'] = body['note'] ?? body['pinnedNote'] ?? '';
        serverPets[id] = p;
        return http.Response(json.encode({'pet': p}), 200);
      }
      final msgMatch = RegExp(r'/pets/(\d+)/messages$').firstMatch(path);
      if (req.method == 'POST' && msgMatch != null) {
        final id = int.parse(msgMatch.group(1)!);
        final body = json.decode(req.body) as Map<String, dynamic>;
        final msg = {
          'id': 'srv_msg_${(serverMessages[id]?.length ?? 0) + 1}',
          'petId': id,
          'senderId': 'usr_owner',
          'senderName': 'Dueño',
          'senderRole': 'owner',
          'body': body['body'],
          'readBy': ['usr_owner'],
          'createdAt': todayIso,
        };
        serverMessages.putIfAbsent(id, () => []).add(msg);
        return http.Response(json.encode({'message': msg}), 201);
      }
      final readMatch = RegExp(r'/pets/(\d+)/messages/read$').firstMatch(path);
      if (req.method == 'POST' && readMatch != null) {
        return http.Response(json.encode({'ok': true}), 200);
      }
      return http.Response('{}', 404);
    });

    final api = ApiService(client: client, sessionStorage: session);
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(
      baseDirProvider: () async => tempDir,
      mediaStorage: media,
    );
    final provider = PetProvider(
      storageService: storage,
      mediaStorage: media,
      apiService: api,
    );

    final zoeNormal = _makePet(name: 'Zoe')
      ..id = 1
      ..ownerId = 'usr_owner'
      ..linkedVetIds = ['usr_vet'];
    final rexAlert = _makePet(name: 'Rex')
      ..id = 2
      ..ownerId = 'usr_owner'
      ..linkedVetIds = ['usr_vet']
      ..nextVaccineDate = overdueDate;
    final lunaPinned = _makePet(name: 'Luna')
      ..id = 3
      ..ownerId = 'usr_owner'
      ..linkedVetIds = ['usr_vet']
      ..isPinned = true
      ..pinnedNote = 'Post-op';

    await storage.savePets('usr_vet', [zoeNormal, rexAlert, lunaPinned]);
    await storage.saveSyncState('usr_vet', SyncState());

    // Add one unread incoming message on Rex to verify unread helper too
    await storage.saveMessages('usr_vet', const [
      PetMessage(
        id: 'incoming_1',
        petId: 2,
        senderId: 'usr_owner',
        senderName: 'Dueño',
        senderRole: 'owner',
        body: 'Tiene fiebre',
        readBy: ['usr_owner'],
        createdAt: '2026-12-02T08:00:00Z',
      ),
    ]);

    final vetUser = AppUser(
      id: 'usr_vet',
      name: 'Dr. Ruiz',
      email: 'vet@test.com',
      role: 'vet',
      clinicName: 'VetCare',
      createdAt: todayIso,
    );
    // Store offline so loadPets keeps local fixtures
    serverPets[1] = zoeNormal.toJson();
    serverPets[2] = rexAlert.toJson();
    serverPets[3] = lunaPinned.toJson();
    serverMessages[2] = [
      const PetMessage(
        id: 'incoming_1',
        petId: 2,
        senderId: 'usr_owner',
        senderName: 'Dueño',
        senderRole: 'owner',
        body: 'Tiene fiebre',
        readBy: ['usr_owner'],
        createdAt: '2026-12-02T08:00:00Z',
      ).toJson(),
    ];

    await provider.setActiveUser(vetUser);

    // Sorting priority: Pinned -> Alerted/Unread -> Healthy alphabetical
    expect(provider.sortedPets.map((p) => p.name).toList(), ['Luna', 'Rex', 'Zoe']);
    expect(provider.unreadMessagesCountForPet(2), 1);
    await provider.markPetMessagesRead(2);
    expect(provider.unreadMessagesCountForPet(2), 0);

    // Vet saves prescription & locks vaccine via updatePet
    await provider.savePrescription(
      petId: 1,
      diagnosis: 'Dermatitis',
      items: [
        PrescriptionItem(
          id: 'rx_item_1',
          medicine: 'Crema dérmica',
          dose: '1 aplicación',
          intervalHours: 12,
          durationDays: 5,
        ),
      ],
    );
    final updatedZoe = provider.getPetById(1)!;
    expect(updatedZoe.prescriptions.length, 1);

    await provider.updatePet(
      updatedZoe.copyWith(
        nextVaccineDate: '2027-01-01',
        vaccineType: 'Rabia Certificada',
        medicalHistory: [
          MedicalHistoryEntry(
            date: '2026-12-02T09:00:00Z',
            text: '[Vet: Dr. Ruiz] Control post',
            authorRole: 'vet',
            authorId: 'usr_vet',
            authorName: 'Dr. Ruiz',
          ),
        ],
        files: updatedZoe.files.copyWith(
          exams: [
            ExamFile(
              id: 'ex_vet_1',
              name: 'hemograma.pdf',
              type: 'application/pdf',
              data: 'abc',
              authorRole: 'vet',
              authorId: 'usr_vet',
              authorName: 'Dr. Ruiz',
            ),
          ],
        ),
      ),
    );
    expect(provider.getPetById(1)!.clinicalLocks.vaccineByVet, isTrue);

    await provider.toggleVetPin(1, isPinned: true, pinnedNote: 'Control 24h');
    expect(provider.getPetById(1)!.isPinned, isTrue);

    // Switch to owner and test vet-authored immutability
    final owner = AppUser(
      id: 'usr_owner',
      name: 'Dueño',
      email: 'owner@test.com',
      role: 'owner',
      createdAt: todayIso,
    );
    serverPets[1] = provider.getPetById(1)!.toJson();
    await provider.setActiveUser(owner);
    final zoeOwner = provider.getPetById(1)!;

    // Owner tries to wipe vet vaccine, vet history, vet exam, and prescriptions while editing name
    await provider.updatePet(
      zoeOwner.copyWith(
        name: 'Zoe Actualizada',
        vaccineType: 'HackedVac',
        nextVaccineDate: '',
        prescriptions: const [],
        medicalHistory: [
          MedicalHistoryEntry(
            date: '2026-12-02T11:00:00Z',
            text: 'Nota del dueño',
            authorRole: 'vet', // spoofing attempt
          ),
        ],
        files: zoeOwner.files.copyWith(exams: const []),
      ),
    );

    final afterOwner = provider.getPetById(1)!;
    expect(afterOwner.name, 'Zoe Actualizada');
    expect(afterOwner.vaccineType, 'Rabia Certificada');
    expect(afterOwner.prescriptions.length, 1);
    expect(afterOwner.medicalHistory.any((e) => e.text.contains('Control post')), isTrue);
    final spoofed = afterOwner.medicalHistory.firstWhere((e) => e.text == 'Nota del dueño');
    expect(spoofed.authorRole, 'owner');
    expect(afterOwner.files.exams.any((e) => e.id == 'ex_vet_1'), isTrue);

    // Owner cannot create/save prescriptions
    expect(
      () => provider.savePrescription(
        petId: 1,
        diagnosis: 'Illegal',
        items: const [],
      ),
      throwsStateError,
    );

    // Owner sends message
    await provider.sendPetMessage(petId: 1, body: 'Ya le puse la crema');
    expect(provider.messagesForPet(1).any((m) => m.body == 'Ya le puse la crema'), isTrue);

    await provider.setActiveUser(null);
    provider.dispose();
  });

  test('PetProvider audit fixes: own-pet pin guard, offline pin revert, vet-owner authorship, orphan message pruning', () async {
    SharedPreferences.setMockInitialValues({});
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_vet');
    var pinOffline = false;

    final ownPet = _makePet(name: 'PropiaVet')
      ..id = 50
      ..ownerId = 'usr_vet';
    final linkedPet = _makePet(name: 'Paciente')
      ..id = 51
      ..ownerId = 'usr_owner'
      ..linkedVetIds = ['usr_vet'];
    final serverPets = <int, Map<String, dynamic>>{
      50: ownPet.toJson(),
      51: linkedPet.toJson(),
    };

    final client = MockClient((req) async {
      final path = req.url.path;
      final putMatch = RegExp(r'/pets/(\d+)$').firstMatch(path);
      if (req.method == 'PUT' && putMatch != null) {
        final id = int.parse(putMatch.group(1)!);
        final decoded = json.decode(req.body) as Map<String, dynamic>;
        final petMap = Map<String, dynamic>.from(decoded['pet'] as Map<String, dynamic>);
        serverPets[id] = petMap;
        return http.Response(json.encode({'pet': petMap}), 200);
      }
      if (req.method == 'POST' && path.endsWith('/pets/sync')) {
        return http.Response(
          json.encode({
            'pets': serverPets.values.toList(),
            'activePetIds': serverPets.keys.toList(),
            'deletedIds': [],
            'messages': [
              {
                'id': 'orphan_1',
                'petId': 999,
                'senderId': 'usr_other',
                'senderName': 'X',
                'senderRole': 'owner',
                'body': 'huérfano',
                'readBy': ['usr_other'],
                'createdAt': '2026-12-02T08:00:00Z',
              },
              {
                'id': 'valid_1',
                'petId': 51,
                'senderId': 'usr_owner',
                'senderName': 'Dueño',
                'senderRole': 'owner',
                'body': 'Tiene tos',
                'readBy': ['usr_owner'],
                'createdAt': '2026-12-02T08:05:00Z',
              },
            ],
            'serverTime': DateTime.now().toUtc().toIso8601String(),
          }),
          200,
        );
      }
      if (req.method == 'PATCH' && path.endsWith('/pin')) {
        if (pinOffline) throw const SocketException('Offline');
        return http.Response(json.encode({'error': 'forbidden'}), 403);
      }
      return http.Response('{}', 404);
    });

    final api = ApiService(client: client, sessionStorage: session);
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(baseDirProvider: () async => tempDir, mediaStorage: media);
    final provider = PetProvider(storageService: storage, mediaStorage: media, apiService: api);

    await provider.setActiveUser(AppUser(
      id: 'usr_vet',
      name: 'Dr. Ruiz',
      email: 'vet@test.com',
      role: 'vet',
      createdAt: DateTime.now().toIso8601String(),
    ));
    expect(provider.pets.length, 2);

    // #6: orphan messages for pets not in _pets are pruned
    expect(provider.totalUnreadMessagesCount, 1);
    expect(provider.messagesForPet(999), isEmpty);

    // #2a: vet cannot pin own pet; pet must NOT be removed locally
    await expectLater(
      provider.toggleVetPin(50, isPinned: true, pinnedNote: 'x'),
      throwsStateError,
    );
    expect(provider.getPetById(50), isNotNull);
    expect(provider.getPetById(50)!.isPinned, isFalse);

    // #2b: offline pin reverts optimistic state and throws
    pinOffline = true;
    await expectLater(
      provider.toggleVetPin(51, isPinned: true, pinnedNote: 'Post-op'),
      throwsStateError,
    );
    expect(provider.getPetById(51)!.isPinned, isFalse);

    // #5: vet editing own pet keeps vet authorship on history and exams
    final own = provider.getPetById(50)!;
    await provider.updatePet(own.copyWith(
      medicalHistory: [
        MedicalHistoryEntry(
          id: 'h_own_vet',
          date: '2026-12-02T09:00:00Z',
          text: '[Vet: Dr. Ruiz] Control propio',
          authorRole: 'vet',
          authorId: 'usr_vet',
          authorName: 'Dr. Ruiz',
        ),
      ],
      files: own.files.copyWith(exams: [
        ExamFile(
          id: 'ex_own_vet',
          name: 'rx.jpg',
          type: 'image/jpeg',
          data: 'abc',
          authorRole: 'vet',
          authorId: 'usr_vet',
          authorName: 'Dr. Ruiz',
        ),
      ]),
    ));
    final savedOwn = provider.getPetById(50)!;
    expect(savedOwn.medicalHistory.single.authorRole, 'vet');
    expect(savedOwn.medicalHistory.single.text, startsWith('[Vet:'));
    expect(savedOwn.files.exams.single.authorRole, 'vet');

    await provider.setActiveUser(null);
    provider.dispose();
  });

  test('Suspended owner 403 does not delete local pets or clear dirtyPetIds during sync', () async {
    SharedPreferences.setMockInitialValues({});
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_owner');

    final client = MockClient((req) async {
      return http.Response(
        json.encode({'error': 'Tu cuenta se encuentra suspendida. Contacta a soporte.'}),
        403,
      );
    });
    final api = ApiService(client: client, sessionStorage: session);
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(baseDirProvider: () async => tempDir, mediaStorage: media);
    final provider = PetProvider(storageService: storage, mediaStorage: media, apiService: api);

    await provider.setActiveUser(AppUser(
      id: 'usr_susp',
      name: 'Ana',
      email: 'ana@test.com',
      role: 'owner',
      createdAt: DateTime.now().toIso8601String(),
    ));
    await provider.addPet(_makePet(name: 'NoBorrar'));
    expect(provider.pets.map((p) => p.name), ['NoBorrar']);
    expect(provider.pendingSyncCount, 1);

    await provider.syncNow();
    expect(provider.pets.map((p) => p.name), ['NoBorrar']);
    expect(provider.pendingSyncCount, 1);
    provider.dispose();
  });

  test('Owner pet is NEVER silently deleted when remote returns generic 403 permission-denied', () async {
    SharedPreferences.setMockInitialValues({});
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_owner_2');

    final client = MockClient((req) async {
      return http.Response(
        json.encode({'error': 'No tienes permisos para realizar esta acción'}),
        403,
      );
    });
    final api = ApiService(client: client, sessionStorage: session);
    final media = MediaStorageService(baseDirProvider: () async => tempDir);
    final storage = StorageService(baseDirProvider: () async => tempDir, mediaStorage: media);
    final provider = PetProvider(storageService: storage, mediaStorage: media, apiService: api);

    await provider.setActiveUser(AppUser(
      id: 'usr_owner_new',
      name: 'Renny',
      email: 'renny@test.com',
      role: 'owner',
      createdAt: DateTime.now().toIso8601String(),
    ));
    await provider.addPet(_makePet(name: 'Max'));
    expect(provider.pets.map((p) => p.name), ['Max']);
    expect(provider.pendingSyncCount, 1);

    await provider.syncNow();
    expect(provider.pets.map((p) => p.name), ['Max']);
    expect(provider.pendingSyncCount, 1);
    provider.dispose();
  });
}
