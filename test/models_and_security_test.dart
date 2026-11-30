import 'package:flutter_test/flutter_test.dart';

import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/services/qr_service.dart';
import 'package:ficha_pet/services/secure_session_storage.dart';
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
}
