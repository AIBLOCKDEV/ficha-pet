import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/providers/auth_provider.dart';
import 'package:ficha_pet/providers/pet_provider.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/notification_service.dart';
import 'package:ficha_pet/services/secure_session_storage.dart';
import 'package:ficha_pet/utils/date_utils.dart';
import 'package:ficha_pet/utils/pet_labels.dart';

Pet _pet({String name = 'Toby', String weight = '', String nextVaccine = ''}) {
  return Pet.empty().copyWith(
    name: name,
    type: 'dog',
    gender: 'male',
    chip: 'no',
    weight: weight,
    nextVaccineDate: nextVaccine,
  );
}

ApiService _createInMemoryServerApi(SecureSessionStorage session) {
  final usersByEmail = <String, Map<String, dynamic>>{};
  final passwordsById = <String, String>{};
  final petsById = <int, Map<String, dynamic>>{};
  var seq = 1;

  String? userIdFromHeader(http.Request req) {
    final auth = req.headers['Authorization'] ?? '';
    if (!auth.startsWith('Bearer tok_')) return null;
    return auth.substring('Bearer tok_'.length);
  }

  final client = MockClient((req) async {
    final path = req.url.path;
    if (req.method == 'POST' && path.endsWith('/auth/register')) {
      final body = json.decode(req.body) as Map<String, dynamic>;
      final email = body['email'].toString().toLowerCase();
      if (usersByEmail.containsKey(email)) {
        return http.Response(json.encode({'error': 'Duplicado'}), 409);
      }
      final id = 'usr_${seq++}';
      final user = {
        'id': id,
        'name': body['name'],
        'email': email,
        'phone': body['phone'] ?? '',
        'role': body['role'] ?? 'owner',
        'clinicName': body['clinicName'] ?? '',
        'createdAt': DateTime.now().toIso8601String(),
      };
      usersByEmail[email] = user;
      passwordsById[id] = body['password'].toString();
      return http.Response(json.encode({'token': 'tok_$id', 'user': user}), 201);
    }

    if (req.method == 'POST' && path.endsWith('/auth/login')) {
      final body = json.decode(req.body) as Map<String, dynamic>;
      final email = body['email'].toString().toLowerCase();
      final user = usersByEmail[email];
      if (user == null || passwordsById[user['id']] != body['password']) {
        return http.Response(json.encode({'error': 'Credenciales inválidas'}), 401);
      }
      return http.Response(
        json.encode({'token': 'tok_${user['id']}', 'user': user}),
        200,
      );
    }

    final uid = userIdFromHeader(req);
    if (uid == null) {
      return http.Response(json.encode({'error': 'Unauthorized'}), 401);
    }

    if (req.method == 'GET' && path.endsWith('/pets')) {
      final list = petsById.values.where((p) {
        final vets = (p['linkedVetIds'] as List?)?.cast<String>() ?? const [];
        return p['ownerId'] == uid || vets.contains(uid);
      }).toList();
      return http.Response(json.encode({'pets': list}), 200);
    }

    if (req.method == 'POST' && path.endsWith('/pets/sync')) {
      final list = petsById.values.where((p) {
        final vets = (p['linkedVetIds'] as List?)?.cast<String>() ?? const [];
        return p['ownerId'] == uid || vets.contains(uid);
      }).toList();
      return http.Response(
        json.encode({
          'pets': list,
          'deletedIds': <int>[],
          'activePetIds': list.map((p) => p['id']).toList(),
          'serverTime': DateTime.now().toUtc().toIso8601String(),
        }),
        200,
      );
    }

    if (req.method == 'POST' && path.endsWith('/vet/link')) {
      final body = json.decode(req.body) as Map<String, dynamic>;
      final code = body['shareCode']?.toString().toUpperCase() ?? '';
      for (final p in petsById.values) {
        if (p['shareCode'] == code) {
          final vets = List<String>.from((p['linkedVetIds'] as List?) ?? []);
          if (!vets.contains(uid)) vets.add(uid);
          p['linkedVetIds'] = vets;
          return http.Response(json.encode({'pet': p}), 200);
        }
      }
      return http.Response(json.encode({'error': 'No encontrado'}), 404);
    }

    final putMatch = RegExp(r'/pets/(\d+)$').firstMatch(path);
    if (req.method == 'PUT' && putMatch != null) {
      final id = int.parse(putMatch.group(1)!);
      final body = json.decode(req.body) as Map<String, dynamic>;
      final incoming = Map<String, dynamic>.from(body['pet'] as Map);
      final existing = petsById[id];
      if (existing != null) {
        incoming['ownerId'] = existing['ownerId'];
        incoming['linkedVetIds'] = existing['linkedVetIds'];
      }
      petsById[id] = incoming;
      return http.Response(json.encode({'pet': incoming}), 200);
    }

    return http.Response('{}', 404);
  });

  return ApiService(client: client, sessionStorage: session);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('Pet se serializa y deserializa sin perder datos ni cambiar id', () {
    final pet = _pet()
      ..id = 42
      ..ownerId = 'usr_1';
    final copy = Pet.fromJson(pet.toJson());
    expect(copy.id, 42);
    expect(copy.ownerId, 'usr_1');
    expect(copy.name, 'Toby');
    expect(copy.toJson()['id'], 42);
  });

  test('Registro, login y aislamiento de mascotas por usuario', () async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = _createInMemoryServerApi(session);
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    final provider = PetProvider(apiService: api);

    final userA = await auth.register(
      name: 'Ana',
      email: 'ana@test.com',
      password: 'Password123',
    );
    await provider.setActiveUser(userA);
    await provider.addPet(_pet(name: 'Luna', weight: '8'));
    expect(provider.pets.map((p) => p.name), ['Luna']);

    await auth.logout();
    final userB = await auth.register(
      name: 'Carlos',
      email: 'carlos@test.com',
      password: 'Password123',
    );
    await provider.setActiveUser(userB);
    expect(provider.pets, isEmpty);

    await provider.addPet(_pet(name: 'Thor', weight: '22'));
    expect(provider.pets.map((p) => p.name), ['Thor']);

    await auth.login(email: 'ana@test.com', password: 'Password123');
    await provider.setActiveUser(auth.currentUser);
    expect(provider.pets.map((p) => p.name), ['Luna']);
  });

  test('Veterinario escanea QR y sincroniza actualizaciones bidireccionalmente',
      () async {
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    final api = _createInMemoryServerApi(session);
    final auth = AuthProvider(apiService: api, sessionStorage: session);
    final provider = PetProvider(apiService: api);

    final owner = await auth.register(
      name: 'Dueño Test',
      email: 'dueno@test.com',
      password: 'Password123',
      role: 'owner',
    );
    await provider.setActiveUser(owner);
    await provider.addPet(_pet(name: 'Yoya', weight: '6.5'));
    final yoya = provider.pets.first;
    final qrCode = yoya.shareCode;

    await auth.logout();
    final vet = await auth.register(
      name: 'Dra. Vet',
      email: 'vet@test.com',
      password: 'Password123',
      role: 'vet',
      clinicName: 'Clínica Central',
    );
    await provider.setActiveUser(vet);
    expect(provider.pets, isEmpty);

    final linked = await provider.linkPetByQR(qrCode);
    expect(linked.name, 'Yoya');
    expect(provider.pets.length, 1);

    await provider.updatePet(linked.copyWith(
      weight: '6.8',
      medicalHistory: [
        MedicalHistoryEntry(
          date: DateTime.now().toIso8601String(),
          text: '[Vet: Dra. Vet] Vacuna séxtuple aplicada.',
        ),
      ],
    ));

    await auth.login(email: 'dueno@test.com', password: 'Password123');
    await provider.setActiveUser(auth.currentUser);
    final updatedForOwner = provider.pets.first;
    expect(updatedForOwner.weight, '6.8');
    expect(updatedForOwner.medicalHistory.length, 1);
    expect(updatedForOwner.medicalHistory.first.text, contains('Dra. Vet'));

    await provider.updatePet(updatedForOwner.copyWith(weight: '7.0'));
    await auth.login(email: 'vet@test.com', password: 'Password123');
    await provider.setActiveUser(auth.currentUser);
    expect(provider.pets.first.weight, '7.0');
  });

  test('Recordatorios incluyen vencidos (cada 2 días) y próximos', () async {
    final provider = PetProvider();
    await provider.loadPets();
    final now = DateTime.now();
    await provider.addPet(_pet(
        name: 'Vencido',
        nextVaccine: formatDateForInput(now.subtract(const Duration(days: 3)))));
    await provider.addPet(_pet(
        name: 'Pronto',
        nextVaccine: formatDateForInput(now.add(const Duration(days: 5)))));
    await provider.addPet(_pet(
        name: 'Lejano',
        nextVaccine: formatDateForInput(now.add(const Duration(days: 90)))));

    final reminders = provider.getReminders();
    expect(reminders.map((r) => r.pet.name), ['Vencido', 'Pronto']);
    expect(reminders.first.isOverdue, isTrue);
    expect(reminders.first.pushCadenceBadge, contains('cada 2 días'));

    final service = NotificationService();
    final schedule = service.buildSchedulePreview(
      pets: provider.pets,
      advanceDays: 14,
    );
    expect(schedule.length, 2);
    expect(schedule.first.isOverdue, isTrue);
    expect(schedule.first.cadenceLabel, contains('cada 2 días'));
  });

  test('Etiquetas y edad', () {
    expect(petTypeLabel('cat'), 'Gato');
    expect(petTypeLabel(''), 'Sin especificar');
    final twoYearsAgo =
        DateTime.now().subtract(const Duration(days: 365 * 2 + 5));
    expect(petAgeLabel(formatDateForInput(twoYearsAgo)), '2 años');
  });
}
