import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:image/image.dart' as img;
import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/services/api_service.dart';

class FirestorePetBundle {
  final Map<String, dynamic> petDoc;
  final List<Map<String, dynamic>> examDocs;

  const FirestorePetBundle({
    required this.petDoc,
    required this.examDocs,
  });
}

class MappedFirebaseError {
  final ApiErrorKind kind;
  final String message;

  const MappedFirebaseError(this.kind, this.message);
}

class FirestoreMapper {
  static const int maxInlineImageBytes = 150 * 1024;
  static const int maxExamBinaryBytes = 450 * 1024;
  static const String _nonceCharset =
      '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
  static final Random _secureRandom = Random.secure();

  static String generateRawNonce([int length = 32]) {
    final buffer = StringBuffer();
    for (var i = 0; i < length; i++) {
      buffer.write(_nonceCharset[_secureRandom.nextInt(_nonceCharset.length)]);
    }
    return buffer.toString();
  }

  static String sha256Hex(String input) {
    final bytes = utf8.encode(input);
    return crypto.sha256.convert(bytes).toString();
  }

  static String sanitizeDocId(String rawId) {
    final cleaned = rawId.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    if (cleaned.isNotEmpty) return cleaned;
    return 'doc_${Pet.generateSecureId()}';
  }

  static bool hasSameSyncSnapshot(Pet a, Pet b) {
    if (a.updatedAt != b.updatedAt ||
        a.clinicalUpdatedAt != b.clinicalUpdatedAt ||
        a.ownerUpdatedAt != b.ownerUpdatedAt ||
        a.shareCode != b.shareCode ||
        a.isPinned != b.isPinned ||
        a.pinnedNote != b.pinnedNote ||
        a.pinnedByVetCount != b.pinnedByVetCount) {
      return false;
    }
    if (a.linkedVetIds.length != b.linkedVetIds.length) return false;
    for (var i = 0; i < a.linkedVetIds.length; i++) {
      if (a.linkedVetIds[i] != b.linkedVetIds[i]) return false;
    }
    if (a.pinnedNotes.length != b.pinnedNotes.length) return false;
    for (var i = 0; i < a.pinnedNotes.length; i++) {
      if (a.pinnedNotes[i] != b.pinnedNotes[i]) return false;
    }
    return true;
  }

  static FirestorePetBundle splitPetToFirestore(
    Pet pet, {
    String? nowIso,
  }) {
    final ts = nowIso ??
        (pet.updatedAt.isNotEmpty
            ? pet.updatedAt
            : DateTime.now().toUtc().toIso8601String());

    final ownerHistory = <Map<String, dynamic>>[];
    final vetHistory = <Map<String, dynamic>>[];
    for (final entry in pet.medicalHistory) {
      final json = entry.toJson();
      if (entry.isVetAuthored) {
        vetHistory.add(json);
      } else {
        ownerHistory.add(json);
      }
    }

    final ownerExamsMeta = <Map<String, dynamic>>[];
    final vetExamsMeta = <Map<String, dynamic>>[];
    final examDocs = <Map<String, dynamic>>[];

    for (final ex in pet.files.exams) {
      final meta = {
        'id': ex.id,
        'name': ex.name,
        'type': ex.type,
        'authorRole': ex.authorRole,
        'authorId': ex.authorId,
        'authorName': ex.authorName,
      };
      if (ex.isVetAuthored) {
        vetExamsMeta.add(meta);
      } else {
        ownerExamsMeta.add(meta);
      }

      final compactData = ex.data.isNotEmpty
          ? compactDataUriForFirestore(
              ex.data,
              maxBinaryBytes: maxExamBinaryBytes,
              maxDimension: 1200,
            )
          : '';
      examDocs.add({
        'id': ex.id,
        'name': ex.name,
        'type': ex.type,
        'data': compactData,
        'authorRole': ex.authorRole == 'vet' ? 'vet' : 'owner',
        'authorId': ex.authorId.isNotEmpty ? ex.authorId : pet.ownerId,
        'authorName': ex.authorName,
        'createdAt': ts,
      });
    }

    final compactedPetImg = pet.files.petImage.isNotEmpty
        ? compactDataUriForFirestore(
            pet.files.petImage,
            maxBinaryBytes: maxInlineImageBytes,
            maxDimension: 640,
          )
        : '';
    final compactedVaccineImg = pet.files.vaccineCard.isNotEmpty
        ? compactDataUriForFirestore(
            pet.files.vaccineCard,
            maxBinaryBytes: maxInlineImageBytes,
            maxDimension: 720,
          )
        : '';

    final petDoc = <String, dynamic>{
      'id': pet.id,
      'ownerId': pet.ownerId,
      'linkedVetIds': List<String>.from(pet.linkedVetIds),
      'shareCode': pet.shareCode.trim().toUpperCase(),
      'lastLinkCode': '',
      'name': pet.name,
      'type': pet.type,
      'birthday': pet.birthday,
      'weight': pet.weight,
      'gender': pet.gender,
      'breed': pet.breed,
      'chip': pet.chip,
      'lastVaccineDate': pet.lastVaccineDate,
      'nextVaccineDate': pet.nextVaccineDate,
      'vaccineType': pet.vaccineType,
      'lastDewormingDate': pet.lastDewormingDate,
      'nextDewormingDate': pet.nextDewormingDate,
      'dewormingProduct': pet.dewormingProduct,
      'ownerMedicalHistory': ownerHistory,
      'vetMedicalHistory': vetHistory,
      'weightHistory': pet.weightHistory.map((e) => e.toJson()).toList(),
      'files': {
        'petImage': compactedPetImg,
        'vaccineCard': compactedVaccineImg,
        'ownerExamsMeta': ownerExamsMeta,
      },
      'vetExamsMeta': vetExamsMeta,
      'emergencyContact': pet.emergencyContact.toJson(),
      'prescriptions': pet.prescriptions.map((e) => e.toJson()).toList(),
      'clinicalLocks': pet.clinicalLocks.toJson(),
      'ownerUpdatedAt':
          pet.ownerUpdatedAt.isNotEmpty ? pet.ownerUpdatedAt : ts,
      'clinicalUpdatedAt':
          pet.clinicalUpdatedAt.isNotEmpty ? pet.clinicalUpdatedAt : ts,
      'updatedAt': ts,
    };

    return FirestorePetBundle(petDoc: petDoc, examDocs: examDocs);
  }

  static Pet mergePetFromFirestore({
    required Map<String, dynamic> petDoc,
    required List<Map<String, dynamic>> examDocs,
    required List<Map<String, dynamic>> vetPins,
    required String viewerUserId,
    required bool viewerIsVet,
  }) {
    final ownerHistRaw = petDoc['ownerMedicalHistory'] as List<dynamic>? ?? const [];
    final vetHistRaw = petDoc['vetMedicalHistory'] as List<dynamic>? ?? const [];
    final legacyHistRaw = petDoc['medicalHistory'] as List<dynamic>? ?? const [];

    final mergedHistory = <MedicalHistoryEntry>[
      ...ownerHistRaw.whereType<Map<String, dynamic>>().map((raw) {
        final parsed = MedicalHistoryEntry.fromJson(raw);
        final safeText = parsed.text.startsWith('[Vet:')
            ? parsed.text.replaceFirst('[Vet:', '[Nota:')
            : parsed.text;
        return MedicalHistoryEntry(
          id: parsed.id,
          date: parsed.date,
          text: safeText,
          authorRole: 'owner',
          authorId: parsed.authorId,
          authorName: parsed.authorName,
        );
      }),
      ...vetHistRaw.whereType<Map<String, dynamic>>().map((raw) {
        final parsed = MedicalHistoryEntry.fromJson(raw);
        return MedicalHistoryEntry(
          id: parsed.id,
          date: parsed.date,
          text: parsed.text,
          authorRole: 'vet',
          authorId: parsed.authorId,
          authorName: parsed.authorName,
        );
      }),
      ...legacyHistRaw
          .whereType<Map<String, dynamic>>()
          .map(MedicalHistoryEntry.fromJson),
    ]..sort((a, b) => a.date.compareTo(b.date));

    final filesMap = petDoc['files'] is Map<String, dynamic>
        ? petDoc['files'] as Map<String, dynamic>
        : const <String, dynamic>{};

    final examsById = <String, ExamFile>{};
    for (final raw in (filesMap['ownerExamsMeta'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()) {
      final parsed = ExamFile.fromJson(raw);
      examsById[parsed.id] = ExamFile(
        id: parsed.id,
        name: parsed.name,
        type: parsed.type,
        data: '',
        authorRole: 'owner',
        authorId: parsed.authorId,
        authorName: parsed.authorName,
      );
    }
    for (final raw in (petDoc['vetExamsMeta'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()) {
      final parsed = ExamFile.fromJson(raw);
      examsById[parsed.id] = ExamFile(
        id: parsed.id,
        name: parsed.name,
        type: parsed.type,
        data: '',
        authorRole: 'vet',
        authorId: parsed.authorId,
        authorName: parsed.authorName,
      );
    }
    for (final doc in examDocs) {
      final ex = ExamFile.fromJson(doc);
      examsById[ex.id] = ex;
    }

    var isPinned = false;
    var pinnedNote = '';
    var pinnedByVetCount = 0;
    final pinnedNotes = <String>[];

    for (final pin in vetPins) {
      if (pin['isPinned'] != true) continue;
      pinnedByVetCount++;
      final note = pin['pinnedNote']?.toString().trim() ?? '';
      if (note.isNotEmpty) pinnedNotes.add(note);
      if (viewerIsVet && pin['vetId']?.toString() == viewerUserId) {
        isPinned = true;
        pinnedNote = note;
      }
    }

    if (!viewerIsVet) {
      isPinned = pinnedByVetCount > 0;
      pinnedNote = pinnedNotes.isNotEmpty ? pinnedNotes.first : '';
    }

    return Pet(
      id: (petDoc['id'] as num?)?.toInt(),
      ownerId: petDoc['ownerId']?.toString() ?? '',
      linkedVetIds: (petDoc['linkedVetIds'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      shareCode: petDoc['shareCode']?.toString() ?? '',
      name: petDoc['name']?.toString() ?? '',
      type: petDoc['type']?.toString() ?? '',
      birthday: petDoc['birthday']?.toString() ?? '',
      weight: petDoc['weight']?.toString() ?? '',
      gender: petDoc['gender']?.toString() ?? '',
      breed: petDoc['breed']?.toString() ?? '',
      chip: petDoc['chip']?.toString() ?? '',
      lastVaccineDate: petDoc['lastVaccineDate']?.toString() ?? '',
      nextVaccineDate: petDoc['nextVaccineDate']?.toString() ?? '',
      vaccineType: petDoc['vaccineType']?.toString() ?? '',
      lastDewormingDate: petDoc['lastDewormingDate']?.toString() ?? '',
      nextDewormingDate: petDoc['nextDewormingDate']?.toString() ?? '',
      dewormingProduct: petDoc['dewormingProduct']?.toString() ?? '',
      medicalHistory: mergedHistory,
      weightHistory: (petDoc['weightHistory'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(WeightHistoryEntry.fromJson)
              .toList() ??
          const [],
      files: PetFiles(
        petImage: filesMap['petImage']?.toString() ?? '',
        vaccineCard: filesMap['vaccineCard']?.toString() ?? '',
        exams: examsById.values.toList(),
      ),
      emergencyContact: EmergencyContact.fromJson(
        petDoc['emergencyContact'] is Map<String, dynamic>
            ? petDoc['emergencyContact'] as Map<String, dynamic>
            : const {},
      ),
      prescriptions: (petDoc['prescriptions'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(Prescription.fromJson)
              .toList() ??
          const [],
      clinicalLocks: ClinicalLocks.fromJson(
        petDoc['clinicalLocks'] is Map<String, dynamic>
            ? petDoc['clinicalLocks'] as Map<String, dynamic>
            : const {},
      ),
      isPinned: isPinned,
      pinnedNote: pinnedNote,
      pinnedByVetCount: pinnedByVetCount,
      pinnedNotes: pinnedNotes,
      ownerUpdatedAt: petDoc['ownerUpdatedAt']?.toString() ?? '',
      clinicalUpdatedAt: petDoc['clinicalUpdatedAt']?.toString() ?? '',
      updatedAt: petDoc['updatedAt']?.toString() ?? '',
    );
  }

  /// Construye la carga segura cuando un dueño (no veterinario) actualiza su mascota,
  /// preservando todos los campos bloqueados o creados por veterinarios.
  static Map<String, dynamic> buildOwnerUpdateDoc({
    required Pet edited,
    required Map<String, dynamic> existingDoc,
    String? nowIso,
  }) {
    final ts = nowIso ?? DateTime.now().toUtc().toIso8601String();
    final splitEdited = splitPetToFirestore(edited, nowIso: ts).petDoc;

    final existingLocks = ClinicalLocks.fromJson(
      existingDoc['clinicalLocks'] is Map<String, dynamic>
          ? existingDoc['clinicalLocks'] as Map<String, dynamic>
          : const {},
    );
    final existingFiles = existingDoc['files'] is Map<String, dynamic>
        ? existingDoc['files'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final nextFiles = Map<String, dynamic>.from(
      splitEdited['files'] as Map<String, dynamic>,
    );
    if (existingLocks.vaccineByVet) {
      nextFiles['vaccineCard'] =
          existingFiles['vaccineCard']?.toString() ?? '';
    }

    final existingVets = (existingDoc['linkedVetIds'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toSet();
    final safeLinkedVets = edited.linkedVetIds
        .where((vid) => existingVets.contains(vid))
        .toList();

    final editedShare = edited.shareCode.trim().toUpperCase();
    final safeShare = editedShare.length >= 6
        ? editedShare
        : (existingDoc['shareCode']?.toString() ??
            splitEdited['shareCode'].toString());

    final out = <String, dynamic>{
      ...splitEdited,
      'id': existingDoc['id'] ?? splitEdited['id'],
      'ownerId': existingDoc['ownerId'] ?? splitEdited['ownerId'],
      'shareCode': safeShare,
      'files': nextFiles,
      'linkedVetIds': safeLinkedVets,
      'vetMedicalHistory': existingDoc['vetMedicalHistory'] ?? const [],
      'vetExamsMeta': existingDoc['vetExamsMeta'] ?? const [],
      'prescriptions': existingDoc['prescriptions'] ?? const [],
      'clinicalLocks': existingLocks.toJson(),
      'clinicalUpdatedAt': existingDoc['clinicalUpdatedAt'] ?? ts,
      if (existingLocks.vaccineByVet) ...{
        'lastVaccineDate': existingDoc['lastVaccineDate'] ?? '',
        'nextVaccineDate': existingDoc['nextVaccineDate'] ?? '',
        'vaccineType': existingDoc['vaccineType'] ?? '',
      },
      if (existingLocks.dewormingByVet) ...{
        'lastDewormingDate': existingDoc['lastDewormingDate'] ?? '',
        'nextDewormingDate': existingDoc['nextDewormingDate'] ?? '',
        'dewormingProduct': existingDoc['dewormingProduct'] ?? '',
      },
      'ownerUpdatedAt': ts,
      'updatedAt': ts,
    };
    if (existingDoc.containsKey('lastLinkCode')) {
      out['lastLinkCode'] = existingDoc['lastLinkCode'];
    } else {
      out.remove('lastLinkCode');
    }
    return out;
  }

  /// Construye un patch estricto con solo campos clínicos para veterinario vinculado.
  static Map<String, dynamic> buildLinkedVetPatch({
    required Pet edited,
    String? nowIso,
  }) {
    final ts = nowIso ?? DateTime.now().toUtc().toIso8601String();
    final split = splitPetToFirestore(edited, nowIso: ts).petDoc;
    return {
      'weight': split['weight'],
      'weightHistory': split['weightHistory'],
      'lastVaccineDate': split['lastVaccineDate'],
      'nextVaccineDate': split['nextVaccineDate'],
      'vaccineType': split['vaccineType'],
      'lastDewormingDate': split['lastDewormingDate'],
      'nextDewormingDate': split['nextDewormingDate'],
      'dewormingProduct': split['dewormingProduct'],
      'vetMedicalHistory': split['vetMedicalHistory'],
      'vetExamsMeta': split['vetExamsMeta'],
      'prescriptions': split['prescriptions'],
      'clinicalLocks': split['clinicalLocks'],
      'clinicalUpdatedAt': ts,
      'updatedAt': ts,
    };
  }

  /// Reduce imágenes data-URI para que las fichas nunca excedan el límite de 1 MiB de Firestore.
  static String compactDataUriForFirestore(
    String rawDataUri, {
    int maxBinaryBytes = maxInlineImageBytes,
    int maxDimension = 640,
  }) {
    final trimmed = rawDataUri.trim();
    if (trimmed.isEmpty) return '';

    final commaIndex = trimmed.indexOf(',');
    final payload = trimmed.startsWith('data:') && commaIndex != -1
        ? trimmed.substring(commaIndex + 1)
        : trimmed;

    late Uint8List bytes;
    try {
      bytes = base64Decode(payload);
    } catch (_) {
      return '';
    }

    if (bytes.lengthInBytes <= maxBinaryBytes && trimmed.startsWith('data:')) {
      return trimmed;
    }

    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return bytes.lengthInBytes <= maxBinaryBytes ? trimmed : '';
    }

    var current = decoded;
    if (current.width > maxDimension || current.height > maxDimension) {
      current = current.width >= current.height
          ? img.copyResize(current, width: maxDimension)
          : img.copyResize(current, height: maxDimension);
    }

    Uint8List encoded = Uint8List.fromList(img.encodeJpg(current, quality: 72));
    var quality = 60;
    while (encoded.lengthInBytes > maxBinaryBytes && quality >= 25) {
      encoded = Uint8List.fromList(img.encodeJpg(current, quality: quality));
      quality -= 15;
    }

    var scale = 0.7;
    while (encoded.lengthInBytes > maxBinaryBytes && current.width > 120) {
      current = img.copyResize(
        current,
        width: (current.width * scale).round().clamp(120, maxDimension),
      );
      encoded = Uint8List.fromList(img.encodeJpg(current, quality: 50));
    }

    if (encoded.lengthInBytes > maxBinaryBytes) {
      return '';
    }
    return 'data:image/jpeg;base64,${base64Encode(encoded)}';
  }

  static MappedFirebaseError mapFirebaseError(
    String code, [
    String? fallbackMessage,
  ]) {
    final normalized = code.trim().toLowerCase();
    switch (normalized) {
      case 'email-already-in-use':
        return const MappedFirebaseError(
          ApiErrorKind.conflict,
          'Ya existe una cuenta registrada con ese correo electrónico',
        );
      case 'account-exists-with-different-credential':
        return const MappedFirebaseError(
          ApiErrorKind.conflict,
          'Ya existe una cuenta con ese correo usando otro método de acceso. Inicia sesión con ese método.',
        );
      case 'invalid-email':
        return const MappedFirebaseError(
          ApiErrorKind.validationError,
          'El correo electrónico no es válido',
        );
      case 'weak-password':
        return const MappedFirebaseError(
          ApiErrorKind.validationError,
          'La contraseña es demasiado débil (mínimo 8 caracteres)',
        );
      case 'wrong-password':
      case 'invalid-credential':
      case 'invalid-login-credentials':
      case 'user-not-found':
      case 'unauthenticated':
        return const MappedFirebaseError(
          ApiErrorKind.unauthorized,
          'Correo o contraseña incorrectos',
        );
      case 'requires-recent-login':
        return const MappedFirebaseError(
          ApiErrorKind.unauthorized,
          'Por seguridad, vuelve a iniciar sesión para completar esta acción',
        );
      case 'user-disabled':
        return const MappedFirebaseError(
          ApiErrorKind.accountSuspended,
          'Tu cuenta se encuentra suspendida por administración',
        );
      case 'permission-denied':
        return const MappedFirebaseError(
          ApiErrorKind.forbidden,
          'No tienes permisos para realizar esta acción',
        );
      case 'not-found':
        return const MappedFirebaseError(
          ApiErrorKind.notFound,
          'El registro solicitado no existe',
        );
      case 'already-exists':
      case 'aborted':
        return const MappedFirebaseError(
          ApiErrorKind.conflict,
          'Conflicto de actualización. Intenta nuevamente.',
        );
      case 'too-many-requests':
      case 'resource-exhausted':
        return const MappedFirebaseError(
          ApiErrorKind.rateLimited,
          'Demasiados intentos en poco tiempo. Espera un momento.',
        );
      case 'network-request-failed':
      case 'unavailable':
      case 'deadline-exceeded':
        return const MappedFirebaseError(
          ApiErrorKind.networkUnavailable,
          'Sin conexión con Firebase en este momento',
        );
      default:
        return MappedFirebaseError(
          ApiErrorKind.serverError,
          (fallbackMessage != null && fallbackMessage.trim().isNotEmpty)
              ? fallbackMessage
              : 'Ocurrió un error al comunicarse con Firebase',
        );
    }
  }
}
