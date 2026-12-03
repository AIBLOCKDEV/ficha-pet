import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/firestore_mapper.dart';

String _samplePngDataUri(int width, int height) {
  final rng = Random(42);
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      image.setPixelRgba(
        x,
        y,
        rng.nextInt(256),
        rng.nextInt(256),
        rng.nextInt(256),
        255,
      );
    }
  }
  final png = Uint8List.fromList(img.encodePng(image));
  return 'data:image/png;base64,${base64Encode(png)}';
}

void main() {
  test('FirestoreMapper splits pet doc + exam subcollections and merges by viewer role', () {
    final pet = Pet(
      id: 101,
      ownerId: 'owner_1',
      linkedVetIds: const ['vet_1'],
      shareCode: 'FP-TEST1234',
      name: 'Milo',
      type: 'dog',
      birthday: '2022-05-10',
      weight: '12.5',
      gender: 'male',
      breed: 'Beagle',
      chip: 'yes',
      lastVaccineDate: '2026-01-10',
      nextVaccineDate: '2027-01-10',
      vaccineType: 'Óctuple',
      lastDewormingDate: '2026-02-01',
      nextDewormingDate: '2026-05-01',
      dewormingProduct: 'Milbemax',
      medicalHistory: [
        MedicalHistoryEntry(
          id: 'h_owner',
          date: '2026-01-01',
          text: 'Control general',
          authorRole: 'owner',
          authorId: 'owner_1',
          authorName: 'Ana',
        ),
        MedicalHistoryEntry(
          id: 'h_vet',
          date: '2026-01-10',
          text: '[Vet: Dra. Sofía] Mucosas rosadas',
          authorRole: 'vet',
          authorId: 'vet_1',
          authorName: 'Dra. Sofía',
        ),
      ],
      weightHistory: [WeightHistoryEntry(date: '2026-01-10', weight: 12.5)],
      files: PetFiles(
        petImage: 'data:image/jpeg;base64,AAAA',
        vaccineCard: 'data:image/jpeg;base64,BBBB',
        exams: [
          ExamFile(
            id: 'ex_owner',
            name: 'Foto herida',
            type: 'image/jpeg',
            data: 'data:image/jpeg;base64,T1dORVJEQVRB',
            authorRole: 'owner',
            authorId: 'owner_1',
            authorName: 'Ana',
          ),
          ExamFile(
            id: 'ex_vet',
            name: 'Hemograma',
            type: 'image/jpeg',
            data: 'data:image/jpeg;base64,VkVUREFUQQ==',
            authorRole: 'vet',
            authorId: 'vet_1',
            authorName: 'Dra. Sofía',
          ),
        ],
      ),
      emergencyContact: EmergencyContact(
        name: 'Clínica Sur',
        phone: '+56912345678',
        address: 'Av. Central 100',
      ),
      prescriptions: [
        Prescription(
          id: 'rx_1',
          vetId: 'vet_1',
          vetName: 'Dra. Sofía',
          clinicName: 'VetCare',
          diagnosis: 'Otitis',
          createdAt: '2026-01-10T10:00:00Z',
          updatedAt: '2026-01-10T10:00:00Z',
          items: [
            PrescriptionItem(
              id: 'rxi_1',
              medicine: 'Gotas óticas',
              dose: '2 gotas',
              intervalHours: 12,
              durationDays: 7,
            ),
          ],
        ),
      ],
      clinicalLocks: const ClinicalLocks(
        vaccineByVet: true,
        vaccineVetName: 'Dra. Sofía',
        dewormingByVet: false,
      ),
      ownerUpdatedAt: '2026-01-11T00:00:00Z',
      clinicalUpdatedAt: '2026-01-10T10:00:00Z',
      updatedAt: '2026-01-11T00:00:00Z',
    );

    final bundle = FirestoreMapper.splitPetToFirestore(pet);
    final doc = bundle.petDoc;

    // El documento principal NO debe guardar blobs inline de exámenes
    expect((doc['ownerMedicalHistory'] as List).length, 1);
    expect((doc['vetMedicalHistory'] as List).length, 1);
    final filesMap = doc['files'] as Map<String, dynamic>;
    final ownerMeta = filesMap['ownerExamsMeta'] as List;
    expect(ownerMeta.length, 1);
    expect((ownerMeta.first as Map).containsKey('data'), isFalse);
    final vetMeta = doc['vetExamsMeta'] as List;
    expect(vetMeta.length, 1);
    expect((vetMeta.first as Map).containsKey('data'), isFalse);
    expect(bundle.examDocs.length, 2);

    // Reconstrucción para dueño vs veterinario con vet_pins
    final vetPins = [
      {
        'vetId': 'vet_1',
        'petId': 101,
        'isPinned': true,
        'pinnedNote': 'Control en 48h',
        'updatedAt': '2026-01-12T00:00:00Z',
      },
      {
        'vetId': 'vet_2',
        'petId': 101,
        'isPinned': true,
        'pinnedNote': 'Revisar peso',
        'updatedAt': '2026-01-12T01:00:00Z',
      },
    ];

    final asOwner = FirestoreMapper.mergePetFromFirestore(
      petDoc: doc,
      examDocs: bundle.examDocs,
      vetPins: vetPins,
      viewerUserId: 'owner_1',
      viewerIsVet: false,
    );
    expect(asOwner.medicalHistory.length, 2);
    expect(asOwner.files.exams.length, 2);
    expect(asOwner.files.exams.first.data, isNotEmpty);
    expect(asOwner.pinnedByVetCount, 2);
    expect(asOwner.pinnedNotes, ['Control en 48h', 'Revisar peso']);
    expect(asOwner.isPinned, isTrue);

    final asVet = FirestoreMapper.mergePetFromFirestore(
      petDoc: doc,
      examDocs: bundle.examDocs,
      vetPins: vetPins,
      viewerUserId: 'vet_1',
      viewerIsVet: true,
    );
    expect(asVet.isPinned, isTrue);
    expect(asVet.pinnedNote, 'Control en 48h');
  });

  test('FirestoreMapper preserves vet-authored data when non-vet owner builds update', () {
    final existingPet = Pet(
      id: 202,
      ownerId: 'owner_1',
      linkedVetIds: const ['vet_1'],
      shareCode: 'FP-ABCD1234',
      name: 'Luna',
      type: 'cat',
      birthday: '2023-03-01',
      weight: '4.1',
      gender: 'female',
      breed: 'Siamés',
      chip: 'no',
      lastVaccineDate: '2026-02-01',
      nextVaccineDate: '2027-02-01',
      vaccineType: 'Triple Felina',
      lastDewormingDate: '2026-02-10',
      nextDewormingDate: '2026-05-10',
      dewormingProduct: 'Drontal',
      medicalHistory: [
        MedicalHistoryEntry(
          id: 'v1',
          date: '2026-02-01',
          text: '[Vet: Dr. Pérez] Sin fiebre',
          authorRole: 'vet',
          authorId: 'vet_1',
          authorName: 'Dr. Pérez',
        ),
      ],
      weightHistory: [WeightHistoryEntry(date: '2026-02-01', weight: 4.1)],
      files: PetFiles.empty(),
      emergencyContact: EmergencyContact.empty(),
      prescriptions: [
        Prescription(
          id: 'rx_vet',
          vetId: 'vet_1',
          vetName: 'Dr. Pérez',
          diagnosis: 'Rinitis',
          createdAt: '2026-02-01T12:00:00Z',
          updatedAt: '2026-02-01T12:00:00Z',
          items: const [],
        ),
      ],
      clinicalLocks: const ClinicalLocks(
        vaccineByVet: true,
        vaccineVetName: 'Dr. Pérez',
        dewormingByVet: false,
      ),
      clinicalUpdatedAt: '2026-02-01T12:00:00Z',
    );

    final existingDoc = FirestoreMapper.splitPetToFirestore(existingPet).petDoc;

    // Dueño intenta modificar vacuna bloqueada, historial vet y recetas
    final tamperedOwnerEdit = existingPet.copyWith(
      name: 'Luna Estrella',
      lastVaccineDate: '2025-01-01',
      vaccineType: 'Cambiada por dueño',
      lastDewormingDate: '2026-03-01', // desparasitación NO estaba bloqueada
      medicalHistory: [
        MedicalHistoryEntry(
          id: 'o1',
          date: '2026-03-01',
          text: 'Nota del dueño',
          authorRole: 'owner',
          authorId: 'owner_1',
          authorName: 'Ana',
        ),
      ],
      prescriptions: const [],
      clinicalLocks: const ClinicalLocks(vaccineByVet: false),
    );

    final updateDoc = FirestoreMapper.buildOwnerUpdateDoc(
      edited: tamperedOwnerEdit,
      existingDoc: existingDoc,
      nowIso: '2026-03-02T10:00:00Z',
    );

    expect(updateDoc['name'], 'Luna Estrella');
    expect((updateDoc['ownerMedicalHistory'] as List).length, 1);
    // Campos veterinarios inmutables deben preservarse intactos
    expect((updateDoc['vetMedicalHistory'] as List).length, 1);
    expect((updateDoc['prescriptions'] as List).length, 1);
    expect(updateDoc['lastVaccineDate'], '2026-02-01');
    expect(updateDoc['vaccineType'], 'Triple Felina');
    // Campo NO bloqueado sí puede actualizarse
    expect(updateDoc['lastDewormingDate'], '2026-03-01');
    expect(
      (updateDoc['clinicalLocks'] as Map<String, dynamic>)['vaccineByVet'],
      isTrue,
    );
  });

  test('FirestoreMapper builds restricted clinical update payload for linked vet', () {
    final vetEdit = Pet(
      id: 303,
      ownerId: 'owner_1',
      linkedVetIds: const ['vet_1'],
      shareCode: 'FP-ZZZ11122',
      name: 'Nombre Que No Debe Ir',
      type: 'dog',
      birthday: '2020-01-01',
      weight: '18.2',
      gender: 'male',
      breed: 'Labrador',
      chip: 'yes',
      lastVaccineDate: '2026-04-01',
      nextVaccineDate: '2027-04-01',
      vaccineType: 'Antirrábica',
      lastDewormingDate: '',
      nextDewormingDate: '',
      dewormingProduct: '',
      medicalHistory: [
        MedicalHistoryEntry(
          id: 'v2',
          date: '2026-04-01',
          text: '[Vet] Vacuna aplicada',
          authorRole: 'vet',
          authorId: 'vet_1',
          authorName: 'Dra. Sofía',
        ),
      ],
      weightHistory: [WeightHistoryEntry(date: '2026-04-01', weight: 18.2)],
      files: PetFiles.empty(),
      emergencyContact: EmergencyContact.empty(),
      clinicalLocks: const ClinicalLocks(vaccineByVet: true, vaccineVetName: 'Dra. Sofía'),
    );

    final patch = FirestoreMapper.buildLinkedVetPatch(
      edited: vetEdit,
      nowIso: '2026-04-01T15:00:00Z',
    );

    expect(patch.containsKey('name'), isFalse);
    expect(patch.containsKey('ownerId'), isFalse);
    expect(patch.containsKey('shareCode'), isFalse);
    expect(patch['weight'], '18.2');
    expect(patch['vaccineType'], 'Antirrábica');
    expect((patch['vetMedicalHistory'] as List).length, 1);
  });

  test('compactDataUriForFirestore compacts oversized images under target cap', () {
    final huge = _samplePngDataUri(500, 500);
    final compacted = FirestoreMapper.compactDataUriForFirestore(
      huge,
      maxBinaryBytes: 60 * 1024,
      maxDimension: 420,
    );
    expect(compacted.startsWith('data:image/jpeg;base64,'), isTrue);
    final b64 = compacted.split(',').last;
    expect(base64Decode(b64).lengthInBytes <= 60 * 1024, isTrue);
  });

  test('mapFirebaseErrorCode maps auth & firestore errors cleanly', () {
    final e1 = FirestoreMapper.mapFirebaseError('email-already-in-use');
    expect(e1.kind, ApiErrorKind.conflict);
    final e2 = FirestoreMapper.mapFirebaseError('wrong-password');
    expect(e2.kind, ApiErrorKind.unauthorized);
    final e3 = FirestoreMapper.mapFirebaseError('network-request-failed');
    expect(e3.kind, ApiErrorKind.networkUnavailable);
    final e4 = FirestoreMapper.mapFirebaseError('permission-denied');
    expect(e4.kind, ApiErrorKind.forbidden);
    final e5 = FirestoreMapper.mapFirebaseError('requires-recent-login');
    expect(e5.kind, ApiErrorKind.unauthorized);
  });

  test('buildOwnerUpdateDoc allows shareCode rotation and preserves lastLinkCode presence', () {
    final basePet = Pet(
      id: 404,
      ownerId: 'owner_1',
      shareCode: 'FP-OLD11111',
      name: 'Rocky',
      type: 'dog',
      birthday: '2021-01-01',
      weight: '10',
      gender: 'male',
      breed: 'Mestizo',
      chip: 'no',
      lastVaccineDate: '',
      nextVaccineDate: '',
      vaccineType: '',
      lastDewormingDate: '',
      nextDewormingDate: '',
      dewormingProduct: '',
      medicalHistory: [],
      weightHistory: [],
      files: PetFiles.empty(),
      emergencyContact: EmergencyContact.empty(),
    );

    final docWithoutLastLink = FirestoreMapper.splitPetToFirestore(basePet).petDoc
      ..remove('lastLinkCode');
    final rotated = basePet.copyWith(shareCode: 'fp-new99999');

    final updateNoLink = FirestoreMapper.buildOwnerUpdateDoc(
      edited: rotated,
      existingDoc: docWithoutLastLink,
      nowIso: '2026-05-01T00:00:00Z',
    );
    expect(updateNoLink['shareCode'], 'FP-NEW99999');
    expect(updateNoLink.containsKey('lastLinkCode'), isFalse);

    final docWithLastLink = {
      ...docWithoutLastLink,
      'lastLinkCode': 'FP-OLD11111',
    };
    final updateWithLink = FirestoreMapper.buildOwnerUpdateDoc(
      edited: rotated,
      existingDoc: docWithLastLink,
      nowIso: '2026-05-01T00:00:00Z',
    );
    expect(updateWithLink['lastLinkCode'], 'FP-OLD11111');
  });

  test('buildOwnerUpdateDoc locks files.vaccineCard when vaccineByVet and merge forces owner role on owner arrays', () {
    final basePet = Pet(
      id: 505,
      ownerId: 'owner_1',
      shareCode: 'FP-LOCK999',
      name: 'Nala',
      type: 'cat',
      birthday: '2024-01-01',
      weight: '3.5',
      gender: 'female',
      breed: 'Europeo',
      chip: 'yes',
      lastVaccineDate: '2026-01-10',
      nextVaccineDate: '2027-01-10',
      vaccineType: 'Triple',
      lastDewormingDate: '',
      nextDewormingDate: '',
      dewormingProduct: '',
      medicalHistory: [],
      weightHistory: [],
      files: PetFiles(
        petImage: '',
        vaccineCard: 'data:image/jpeg;base64,VkVUU1RBTFA=',
        exams: [],
      ),
      emergencyContact: EmergencyContact.empty(),
      clinicalLocks: const ClinicalLocks(vaccineByVet: true, vaccineVetName: 'Dra. Ana'),
    );

    final existingDoc = FirestoreMapper.splitPetToFirestore(basePet).petDoc;
    // Simula dueño intentando borrar/reemplazar carnet certificado o falsificar authorRole='vet'
    final tampered = basePet.copyWith(
      files: PetFiles(
        petImage: '',
        vaccineCard: 'data:image/jpeg;base64,RkFLRQ==',
        exams: [],
      ),
    );
    final updateDoc = FirestoreMapper.buildOwnerUpdateDoc(
      edited: tampered,
      existingDoc: existingDoc,
      nowIso: '2026-05-01T00:00:00Z',
    );
    expect(
      (updateDoc['files'] as Map<String, dynamic>)['vaccineCard'],
      'data:image/jpeg;base64,VkVUU1RBTFA=',
    );

    final spoofedDoc = {
      ...existingDoc,
      'ownerMedicalHistory': [
        {
          'id': 'spoof_h',
          'date': '2026-05-01',
          'text': '[Vet: Falso] Alterado',
          'authorRole': 'vet',
          'authorId': 'owner_1',
          'authorName': 'Falso',
        }
      ],
      'files': {
        'petImage': '',
        'vaccineCard': '',
        'ownerExamsMeta': [
          {
            'id': 'spoof_ex',
            'name': 'Fake',
            'type': 'image/jpeg',
            'authorRole': 'vet',
            'authorId': 'owner_1',
            'authorName': 'Falso',
          }
        ],
      },
    };
    final merged = FirestoreMapper.mergePetFromFirestore(
      petDoc: spoofedDoc,
      examDocs: const [],
      vetPins: const [],
      viewerUserId: 'owner_1',
      viewerIsVet: false,
    );
    expect(merged.medicalHistory.single.authorRole, 'owner');
    expect(merged.medicalHistory.single.isVetAuthored, isFalse);
    expect(merged.files.exams.single.authorRole, 'owner');
    expect(merged.files.exams.single.isVetAuthored, isFalse);
  });
}
