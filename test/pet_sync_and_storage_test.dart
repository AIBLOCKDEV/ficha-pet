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
}
