import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/media_storage_service.dart';
import 'package:ficha_pet/services/qr_service.dart';
import 'package:ficha_pet/services/secure_session_storage.dart';
import 'package:ficha_pet/services/storage_service.dart';
import 'package:ficha_pet/utils/app_config.dart';

void main() {
  test('Pet.generateSecureId and Pet.generateShareCode produce safe random identifiers', () {
    final id1 = Pet.generateSecureId();
    final id2 = Pet.generateSecureId();
    expect(id1, greaterThan(0));
    expect(id1, lessThanOrEqualTo(9007199254740991));
    expect(id1, isNot(id2));

    final code1 = Pet.generateShareCode();
    final code2 = Pet.generateShareCode();
    final pattern = RegExp(r'^FP-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{8}$');
    expect(pattern.hasMatch(code1), isTrue);
    expect(pattern.hasMatch(code2), isTrue);
    expect(code1, isNot(code2));

    final pet = Pet.empty().copyWith(
      id: id1,
      shareCode: code1,
      ownerUpdatedAt: '2026-11-30T10:00:00.000Z',
      clinicalUpdatedAt: '2026-11-30T11:00:00.000Z',
      files: PetFiles(
        petImage: '',
        petImageLocalPath: '/tmp/pet.jpg',
        vaccineCard: '',
        vaccineCardLocalPath: '/tmp/card.jpg',
        exams: [
          ExamFile(
            id: 'ex_1',
            name: 'Hemograma',
            type: 'image/jpeg',
            data: '',
            localPath: '/tmp/exam.jpg',
          ),
        ],
      ),
    );
    final roundTrip = Pet.fromJson(pet.toJson());
    expect(roundTrip.shareCode, code1);
    expect(roundTrip.ownerUpdatedAt, '2026-11-30T10:00:00.000Z');
    expect(roundTrip.clinicalUpdatedAt, '2026-11-30T11:00:00.000Z');
    expect(roundTrip.files.petImageLocalPath, '/tmp/pet.jpg');
    expect(roundTrip.files.exams.first.localPath, '/tmp/exam.jpg');
  });

  test('QRService.parseQRPayload parses v2 JSON and FP-XXXXXXXX shareCodes', () {
    final parsedShort = QRService.parseQRPayload(' fp-ab12cd34 ');
    expect(parsedShort, isNotNull);
    expect(parsedShort!.shareCode, 'FP-AB12CD34');

    final parsedJson = QRService.parseQRPayload(
      '{"app":"ficha_pet","v":2,"petId":42,"shareCode":"FP-AB12CD34"}',
    );
    expect(parsedJson, isNotNull);
    expect(parsedJson!.petId, 42);
    expect(parsedJson.shareCode, 'FP-AB12CD34');

    expect(QRService.parseQRPayload('   '), isNull);
    expect(QRService.parseQRPayload('{invalid json'), isNull);
  });

  test('AppConfig.isValidServerUrl enforces HTTPS in release and allows LAN HTTP in devMode', () {
    expect(
      AppConfig.isValidServerUrl('http://192.168.1.50:3000/api', devModeOverride: false),
      isFalse,
    );
    expect(
      AppConfig.isValidServerUrl('http://192.168.1.50:3000/api', devModeOverride: true),
      isTrue,
    );
    expect(
      AppConfig.isValidServerUrl('https://api.fichapet.com/api', devModeOverride: false),
      isTrue,
    );
    expect(
      AppConfig.isValidServerUrl('ftp://invalid.com', devModeOverride: true),
      isFalse,
    );
  });

  test('SecureSessionStorage verifies PBKDF2 offline password and rejects missing verifier', () async {
    final store = InMemorySecureKeyValueStore();
    final session = SecureSessionStorage(store: store);

    await session.saveToken('jwt_abc');
    await session.saveActiveUserId('usr_1');
    expect(await session.readToken(), 'jwt_abc');
    expect(await session.readActiveUserId(), 'usr_1');

    expect(await session.verifyOfflinePassword('usr_1', 'anything'), isFalse);

    await session.saveOfflineVerifier('usr_1', 'ClaveSegura123');
    expect(await session.verifyOfflinePassword('usr_1', 'ClaveSegura123'), isTrue);
    expect(await session.verifyOfflinePassword('usr_1', 'ClaveIncorrecta'), isFalse);

    await session.clearUserCredentials('usr_1');
    expect(await session.verifyOfflinePassword('usr_1', 'ClaveSegura123'), isFalse);
  });

  test('Prescription, ClinicalLocks, authored entries, PetMessage serialize and preserve defaults', () {
    final legacyEntry = MedicalHistoryEntry(date: '2026-12-01', text: '[Vet: Dra. Ana] Control');
    expect(legacyEntry.isVetAuthored, isTrue);

    final ownerEntry = MedicalHistoryEntry(date: '2026-12-01', text: 'Estornudos leves');
    expect(ownerEntry.isVetAuthored, isFalse);

    final vetExam = ExamFile(
      id: 'ex_vet',
      name: 'Hemograma',
      type: 'image/jpeg',
      data: '',
      authorRole: 'vet',
      authorId: 'usr_vet',
      authorName: 'Dra. Ana',
    );
    expect(vetExam.isVetAuthored, isTrue);

    final rx = Prescription(
      id: 'rx_1',
      vetId: 'usr_vet',
      vetName: 'Dra. Ana',
      clinicName: 'Vet Norte',
      diagnosis: 'Otitis',
      generalNotes: 'Limpiar oídos',
      createdAt: '2026-12-02T08:00:00Z',
      updatedAt: '2026-12-02T08:00:00Z',
      items: [
        PrescriptionItem(
          id: 'rxi_1',
          medicine: 'Cefalexina',
          dose: '1 comprimido',
          intervalHours: 8,
          durationDays: 7,
          startAt: '2026-12-02T08:00:00Z',
        ),
      ],
    );

    final pet = Pet.empty().copyWith(
      id: 42,
      prescriptions: [rx],
      clinicalLocks: const ClinicalLocks(
        vaccineByVet: true,
        vaccineVetName: 'Dra. Ana',
      ),
      isPinned: true,
      pinnedNote: 'Post-op',
      pinnedByVetCount: 1,
      pinnedNotes: ['Post-op'],
      files: PetFiles(petImage: '', vaccineCard: '', exams: [vetExam]),
      medicalHistory: [legacyEntry, ownerEntry],
    );

    final roundTrip = Pet.fromJson(pet.toJson());
    expect(roundTrip.prescriptions.length, 1);
    expect(roundTrip.prescriptions.first.items.first.intervalHours, 8);
    expect(roundTrip.clinicalLocks.vaccineByVet, isTrue);
    expect(roundTrip.clinicalLocks.vaccineVetName, 'Dra. Ana');
    expect(roundTrip.clinicalLocks.dewormingByVet, isFalse);
    expect(roundTrip.isPinned, isTrue);
    expect(roundTrip.pinnedNote, 'Post-op');
    expect(roundTrip.pinnedByVetCount, 1);
    expect(roundTrip.pinnedNotes, ['Post-op']);
    expect(roundTrip.files.exams.first.isVetAuthored, isTrue);

    final msg = PetMessage.fromJson({
      'id': 'm1',
      'petId': 42,
      'senderId': 'usr_owner',
      'senderName': 'Luis',
      'senderRole': 'owner',
      'body': 'Ya tomó la dosis',
      'readBy': ['usr_owner'],
      'createdAt': '2026-12-02T09:00:00Z',
    });
    expect(msg.isReadBy('usr_owner'), isTrue);
    expect(msg.isReadBy('usr_vet'), isFalse);
  });

  test('StorageService isolates messages per user and cleans them in deleteUserData', () async {
    final tmp = Directory.systemTemp.createTempSync('fp_msg_store_');
    try {
      final media = MediaStorageService(baseDirProvider: () async => tmp);
      final storage = StorageService(baseDirProvider: () async => tmp, mediaStorage: media);
      const m1 = PetMessage(
        id: 'm1',
        petId: 10,
        senderId: 'u1',
        senderName: 'Ana',
        senderRole: 'owner',
        body: 'Hola',
        readBy: ['u1'],
        createdAt: '2026-12-02T09:00:00Z',
      );
      await storage.saveMessages('u1', [m1]);
      expect((await storage.loadMessages('u1')).length, 1);
      expect(await storage.loadMessages('u2'), isEmpty);

      await storage.deleteUserData('u1');
      expect(await storage.loadMessages('u1'), isEmpty);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  });

  test('ApiService calls pin and message endpoints and parses syncDeltaRemote messages', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final methods = <String>[];
    final session = SecureSessionStorage(store: InMemorySecureKeyValueStore());
    await session.saveToken('tok_1');
    final api = ApiService(
      sessionStorage: session,
      client: MockClient((req) async {
        methods.add('${req.method} ${req.url.path}');
        if (req.url.path.endsWith('/pin')) {
          return http.Response(
            json.encode({
              'pet': Pet.empty().copyWith(id: 55, isPinned: true, pinnedNote: 'Obs').toJson(),
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/messages/read')) {
          return http.Response(json.encode({'updated': 1}), 200);
        }
        if (req.url.path.endsWith('/messages') && req.method == 'POST') {
          return http.Response(
            json.encode({
              'message': {
                'id': 'm99',
                'petId': 55,
                'senderId': 'u1',
                'senderName': 'Ana',
                'senderRole': 'owner',
                'body': 'Alerta prueba',
                'readBy': ['u1'],
                'createdAt': '2026-12-02T10:00:00Z',
              },
            }),
            201,
          );
        }
        if (req.url.path.endsWith('/messages') && req.method == 'GET') {
          return http.Response(json.encode({'messages': []}), 200);
        }
        if (req.url.path.endsWith('/pets/sync')) {
          return http.Response(
            json.encode({
              'pets': [],
              'deletedIds': [],
              'activePetIds': [55],
              'messages': [
                {
                  'id': 'm100',
                  'petId': 55,
                  'senderId': 'u2',
                  'senderName': 'Vet',
                  'senderRole': 'vet',
                  'body': 'Control',
                  'readBy': ['u2'],
                  'createdAt': '2026-12-02T10:05:00Z',
                },
              ],
              'serverTime': '2026-12-02T10:05:00Z',
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      }),
    );

    final pinRes = await api.setPetPinRemote(petId: 55, isPinned: true, note: 'Obs');
    expect(pinRes.isOk, isTrue);
    expect(pinRes.data!.isPinned, isTrue);

    final sendRes = await api.sendPetMessageRemote(petId: 55, body: 'Alerta prueba');
    expect(sendRes.isOk, isTrue);
    expect(sendRes.data!.id, 'm99');

    final listRes = await api.fetchPetMessagesRemote(55);
    expect(listRes.isOk, isTrue);

    final readRes = await api.markPetMessagesReadRemote(55);
    expect(readRes.isOk, isTrue);

    final syncRes = await api.syncDeltaRemote(deletedIds: []);
    expect(syncRes.isOk, isTrue);
    expect(syncRes.data!.messages.length, 1);
    expect(syncRes.data!.messages.first.body, 'Control');
    expect(methods.any((m) => m.startsWith('PATCH ')), isTrue);
  });
}
