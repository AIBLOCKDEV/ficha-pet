import 'dart:math';

class Pet {
  static const String _shareAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static final Random _secureRandom = Random.secure();

  int? id;
  String ownerId;
  List<String> linkedVetIds;
  String shareCode;
  String name;
  String type; // 'dog' or 'cat'
  String birthday;
  String weight;
  String gender; // 'male' or 'female'
  String breed;
  String chip; // 'yes' or 'no'
  String lastVaccineDate;
  String nextVaccineDate;
  String vaccineType;
  String lastDewormingDate;
  String nextDewormingDate;
  String dewormingProduct;
  List<MedicalHistoryEntry> medicalHistory;
  List<WeightHistoryEntry> weightHistory;
  PetFiles files;
  EmergencyContact emergencyContact;
  List<Prescription> prescriptions;
  ClinicalLocks clinicalLocks;
  bool isPinned;
  String pinnedNote;
  int pinnedByVetCount;
  List<String> pinnedNotes;
  String ownerUpdatedAt;
  String clinicalUpdatedAt;
  String updatedAt;

  Pet({
    this.id,
    this.ownerId = '',
    this.linkedVetIds = const [],
    String? shareCode,
    required this.name,
    required this.type,
    required this.birthday,
    required this.weight,
    required this.gender,
    required this.breed,
    required this.chip,
    required this.lastVaccineDate,
    required this.nextVaccineDate,
    required this.vaccineType,
    required this.lastDewormingDate,
    required this.nextDewormingDate,
    required this.dewormingProduct,
    required this.medicalHistory,
    required this.weightHistory,
    required this.files,
    required this.emergencyContact,
    this.prescriptions = const [],
    this.clinicalLocks = const ClinicalLocks(),
    this.isPinned = false,
    this.pinnedNote = '',
    this.pinnedByVetCount = 0,
    this.pinnedNotes = const [],
    this.ownerUpdatedAt = '',
    this.clinicalUpdatedAt = '',
    this.updatedAt = '',
  }) : shareCode = (shareCode != null && shareCode.trim().isNotEmpty)
            ? shareCode.trim().toUpperCase()
            : generateShareCode();

  static int generateSecureId() {
    // Positive 48-bit random integer safe in JS/SQLite/JSON.
    final high = _secureRandom.nextInt(0x7FFF) + 1;
    final low = _secureRandom.nextInt(0xFFFFFFFF);
    return (high << 32) | low;
  }

  static String generateShareCode() {
    final buffer = StringBuffer('FP-');
    for (var i = 0; i < 8; i++) {
      buffer.write(_shareAlphabet[_secureRandom.nextInt(_shareAlphabet.length)]);
    }
    return buffer.toString();
  }

  factory Pet.empty() {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    return Pet(
      name: '',
      type: '',
      birthday: '',
      weight: '',
      gender: '',
      breed: '',
      chip: '',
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
      ownerUpdatedAt: nowIso,
      clinicalUpdatedAt: nowIso,
      updatedAt: nowIso,
    );
  }

  factory Pet.fromJson(Map<String, dynamic> json) {
    final fallbackShare = json['shareCode']?.toString().trim() ?? '';
    return Pet(
      id: (json['id'] as num?)?.toInt(),
      ownerId: json['ownerId']?.toString() ?? '',
      linkedVetIds: (json['linkedVetIds'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      shareCode: fallbackShare.isNotEmpty ? fallbackShare : generateShareCode(),
      name: json['name']?.toString() ?? '',
      type: json['type']?.toString() ?? '',
      birthday: json['birthday']?.toString() ?? '',
      weight: json['weight']?.toString() ?? '',
      gender: json['gender']?.toString() ?? '',
      breed: json['breed']?.toString() ?? '',
      chip: json['chip']?.toString() ?? '',
      lastVaccineDate: json['lastVaccineDate']?.toString() ?? '',
      nextVaccineDate: json['nextVaccineDate']?.toString() ?? '',
      vaccineType: json['vaccineType']?.toString() ?? '',
      lastDewormingDate: json['lastDewormingDate']?.toString() ?? '',
      nextDewormingDate: json['nextDewormingDate']?.toString() ?? '',
      dewormingProduct: json['dewormingProduct']?.toString() ?? '',
      medicalHistory: (json['medicalHistory'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(MedicalHistoryEntry.fromJson)
              .toList() ??
          [],
      weightHistory: (json['weightHistory'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(WeightHistoryEntry.fromJson)
              .toList() ??
          [],
      files: PetFiles.fromJson(
        json['files'] is Map<String, dynamic>
            ? json['files'] as Map<String, dynamic>
            : const {},
      ),
      emergencyContact: EmergencyContact.fromJson(
        json['emergencyContact'] is Map<String, dynamic>
            ? json['emergencyContact'] as Map<String, dynamic>
            : const {},
      ),
      prescriptions: (json['prescriptions'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(Prescription.fromJson)
              .toList() ??
          const [],
      clinicalLocks: ClinicalLocks.fromJson(
        json['clinicalLocks'] is Map<String, dynamic>
            ? json['clinicalLocks'] as Map<String, dynamic>
            : const {},
      ),
      isPinned: json['isPinned'] == true,
      pinnedNote: json['pinnedNote']?.toString() ?? '',
      pinnedByVetCount: (json['pinnedByVetCount'] as num?)?.toInt() ?? 0,
      pinnedNotes: (json['pinnedNotes'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      ownerUpdatedAt: json['ownerUpdatedAt']?.toString() ?? '',
      clinicalUpdatedAt: json['clinicalUpdatedAt']?.toString() ?? '',
      updatedAt: json['updatedAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson({bool includeLocalPaths = true}) {
    return {
      'id': id,
      'ownerId': ownerId,
      'linkedVetIds': linkedVetIds,
      'shareCode': shareCode,
      'name': name,
      'type': type,
      'birthday': birthday,
      'weight': weight,
      'gender': gender,
      'breed': breed,
      'chip': chip,
      'lastVaccineDate': lastVaccineDate,
      'nextVaccineDate': nextVaccineDate,
      'vaccineType': vaccineType,
      'lastDewormingDate': lastDewormingDate,
      'nextDewormingDate': nextDewormingDate,
      'dewormingProduct': dewormingProduct,
      'medicalHistory': medicalHistory.map((e) => e.toJson()).toList(),
      'weightHistory': weightHistory.map((e) => e.toJson()).toList(),
      'files': files.toJson(includeLocalPaths: includeLocalPaths),
      'emergencyContact': emergencyContact.toJson(),
      'prescriptions': prescriptions.map((e) => e.toJson()).toList(),
      'clinicalLocks': clinicalLocks.toJson(),
      'isPinned': isPinned,
      'pinnedNote': pinnedNote,
      'pinnedByVetCount': pinnedByVetCount,
      'pinnedNotes': pinnedNotes,
      'ownerUpdatedAt': ownerUpdatedAt,
      'clinicalUpdatedAt': clinicalUpdatedAt,
      'updatedAt': updatedAt,
    };
  }

  Pet copyWith({
    int? id,
    String? ownerId,
    List<String>? linkedVetIds,
    String? shareCode,
    String? name,
    String? type,
    String? birthday,
    String? weight,
    String? gender,
    String? breed,
    String? chip,
    String? lastVaccineDate,
    String? nextVaccineDate,
    String? vaccineType,
    String? lastDewormingDate,
    String? nextDewormingDate,
    String? dewormingProduct,
    List<MedicalHistoryEntry>? medicalHistory,
    List<WeightHistoryEntry>? weightHistory,
    PetFiles? files,
    EmergencyContact? emergencyContact,
    List<Prescription>? prescriptions,
    ClinicalLocks? clinicalLocks,
    bool? isPinned,
    String? pinnedNote,
    int? pinnedByVetCount,
    List<String>? pinnedNotes,
    String? ownerUpdatedAt,
    String? clinicalUpdatedAt,
    String? updatedAt,
  }) {
    return Pet(
      id: id ?? this.id,
      ownerId: ownerId ?? this.ownerId,
      linkedVetIds: linkedVetIds ?? this.linkedVetIds,
      shareCode: shareCode ?? this.shareCode,
      name: name ?? this.name,
      type: type ?? this.type,
      birthday: birthday ?? this.birthday,
      weight: weight ?? this.weight,
      gender: gender ?? this.gender,
      breed: breed ?? this.breed,
      chip: chip ?? this.chip,
      lastVaccineDate: lastVaccineDate ?? this.lastVaccineDate,
      nextVaccineDate: nextVaccineDate ?? this.nextVaccineDate,
      vaccineType: vaccineType ?? this.vaccineType,
      lastDewormingDate: lastDewormingDate ?? this.lastDewormingDate,
      nextDewormingDate: nextDewormingDate ?? this.nextDewormingDate,
      dewormingProduct: dewormingProduct ?? this.dewormingProduct,
      medicalHistory: medicalHistory ?? this.medicalHistory,
      weightHistory: weightHistory ?? this.weightHistory,
      files: files ?? this.files,
      emergencyContact: emergencyContact ?? this.emergencyContact,
      prescriptions: prescriptions ?? this.prescriptions,
      clinicalLocks: clinicalLocks ?? this.clinicalLocks,
      isPinned: isPinned ?? this.isPinned,
      pinnedNote: pinnedNote ?? this.pinnedNote,
      pinnedByVetCount: pinnedByVetCount ?? this.pinnedByVetCount,
      pinnedNotes: pinnedNotes ?? this.pinnedNotes,
      ownerUpdatedAt: ownerUpdatedAt ?? this.ownerUpdatedAt,
      clinicalUpdatedAt: clinicalUpdatedAt ?? this.clinicalUpdatedAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class MedicalHistoryEntry {
  String id;
  String date;
  String text;
  String authorRole;
  String authorId;
  String authorName;

  bool get isVetAuthored => authorRole == 'vet' || text.startsWith('[Vet:');

  MedicalHistoryEntry({
    String? id,
    required this.date,
    required this.text,
    this.authorRole = 'owner',
    this.authorId = '',
    this.authorName = '',
  }) : id = (id != null && id.isNotEmpty)
            ? id
            : '${date}_${text.hashCode.toRadixString(36)}';

  factory MedicalHistoryEntry.fromJson(Map<String, dynamic> json) {
    final date = json['date']?.toString() ?? '';
    final text = json['text']?.toString() ?? '';
    final rawRole = json['authorRole']?.toString() ?? '';
    final role = rawRole.isNotEmpty
        ? rawRole
        : (text.startsWith('[Vet:') ? 'vet' : 'owner');
    return MedicalHistoryEntry(
      id: json['id']?.toString(),
      date: date,
      text: text,
      authorRole: role,
      authorId: json['authorId']?.toString() ?? '',
      authorName: json['authorName']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'date': date,
      'text': text,
      'authorRole': authorRole,
      'authorId': authorId,
      'authorName': authorName,
    };
  }
}

class WeightHistoryEntry {
  String date;
  double weight;

  WeightHistoryEntry({
    required this.date,
    required this.weight,
  });

  factory WeightHistoryEntry.fromJson(Map<String, dynamic> json) {
    return WeightHistoryEntry(
      date: json['date']?.toString() ?? '',
      weight: (json['weight'] is num) ? (json['weight'] as num).toDouble() : 0.0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'date': date,
      'weight': weight,
    };
  }
}

class PetFiles {
  String petImage;
  String petImageLocalPath;
  String vaccineCard;
  String vaccineCardLocalPath;
  List<ExamFile> exams;

  PetFiles({
    required this.petImage,
    this.petImageLocalPath = '',
    required this.vaccineCard,
    this.vaccineCardLocalPath = '',
    required this.exams,
  });

  factory PetFiles.empty() {
    return PetFiles(
      petImage: '',
      petImageLocalPath: '',
      vaccineCard: '',
      vaccineCardLocalPath: '',
      exams: [],
    );
  }

  factory PetFiles.fromJson(Map<String, dynamic> json) {
    return PetFiles(
      petImage: json['petImage']?.toString() ?? '',
      petImageLocalPath: json['petImageLocalPath']?.toString() ?? '',
      vaccineCard: json['vaccineCard']?.toString() ?? '',
      vaccineCardLocalPath: json['vaccineCardLocalPath']?.toString() ?? '',
      exams: (json['exams'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(ExamFile.fromJson)
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toJson({bool includeLocalPaths = true}) {
    return {
      'petImage': petImage,
      if (includeLocalPaths) 'petImageLocalPath': petImageLocalPath,
      'vaccineCard': vaccineCard,
      if (includeLocalPaths) 'vaccineCardLocalPath': vaccineCardLocalPath,
      'exams': exams.map((e) => e.toJson(includeLocalPaths: includeLocalPaths)).toList(),
    };
  }

  PetFiles copyWith({
    String? petImage,
    String? petImageLocalPath,
    String? vaccineCard,
    String? vaccineCardLocalPath,
    List<ExamFile>? exams,
  }) {
    return PetFiles(
      petImage: petImage ?? this.petImage,
      petImageLocalPath: petImageLocalPath ?? this.petImageLocalPath,
      vaccineCard: vaccineCard ?? this.vaccineCard,
      vaccineCardLocalPath: vaccineCardLocalPath ?? this.vaccineCardLocalPath,
      exams: exams ?? this.exams,
    );
  }
}

class ExamFile {
  String id;
  String name;
  String type;
  String data;
  String localPath;
  String authorRole;
  String authorId;
  String authorName;

  bool get isVetAuthored => authorRole == 'vet';

  ExamFile({
    String? id,
    required this.name,
    required this.type,
    required this.data,
    this.localPath = '',
    this.authorRole = 'owner',
    this.authorId = '',
    this.authorName = '',
  }) : id = (id != null && id.isNotEmpty)
            ? id
            : 'ex_${Pet.generateSecureId()}';

  factory ExamFile.fromJson(Map<String, dynamic> json) {
    return ExamFile(
      id: json['id']?.toString(),
      name: json['name']?.toString() ?? '',
      type: json['type']?.toString() ?? '',
      data: json['data']?.toString() ?? '',
      localPath: json['localPath']?.toString() ?? '',
      authorRole: json['authorRole']?.toString() ?? 'owner',
      authorId: json['authorId']?.toString() ?? '',
      authorName: json['authorName']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson({bool includeLocalPaths = true}) {
    return {
      'id': id,
      'name': name,
      'type': type,
      'data': data,
      if (includeLocalPaths) 'localPath': localPath,
      'authorRole': authorRole,
      'authorId': authorId,
      'authorName': authorName,
    };
  }
}

class ClinicalLocks {
  final bool vaccineByVet;
  final String vaccineVetName;
  final bool dewormingByVet;
  final String dewormingVetName;

  const ClinicalLocks({
    this.vaccineByVet = false,
    this.vaccineVetName = '',
    this.dewormingByVet = false,
    this.dewormingVetName = '',
  });

  factory ClinicalLocks.fromJson(Map<String, dynamic> json) {
    return ClinicalLocks(
      vaccineByVet: json['vaccineByVet'] == true,
      vaccineVetName: json['vaccineVetName']?.toString() ?? '',
      dewormingByVet: json['dewormingByVet'] == true,
      dewormingVetName: json['dewormingVetName']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'vaccineByVet': vaccineByVet,
        'vaccineVetName': vaccineVetName,
        'dewormingByVet': dewormingByVet,
        'dewormingVetName': dewormingVetName,
      };

  ClinicalLocks copyWith({
    bool? vaccineByVet,
    String? vaccineVetName,
    bool? dewormingByVet,
    String? dewormingVetName,
  }) {
    return ClinicalLocks(
      vaccineByVet: vaccineByVet ?? this.vaccineByVet,
      vaccineVetName: vaccineVetName ?? this.vaccineVetName,
      dewormingByVet: dewormingByVet ?? this.dewormingByVet,
      dewormingVetName: dewormingVetName ?? this.dewormingVetName,
    );
  }
}

class PrescriptionItem {
  final String id;
  final String medicine;
  final String dose;
  final int intervalHours;
  final int durationDays;
  final String startAt;
  final String notes;
  final bool isActive;

  PrescriptionItem({
    String? id,
    required this.medicine,
    this.dose = '',
    this.intervalHours = 0,
    this.durationDays = 1,
    this.startAt = '',
    this.notes = '',
    this.isActive = true,
  }) : id = (id != null && id.isNotEmpty)
            ? id
            : 'rxi_${Pet.generateSecureId()}';

  factory PrescriptionItem.fromJson(Map<String, dynamic> json) {
    return PrescriptionItem(
      id: json['id']?.toString(),
      medicine: json['medicine']?.toString() ?? '',
      dose: json['dose']?.toString() ?? '',
      intervalHours: (json['intervalHours'] as num?)?.toInt() ?? 0,
      durationDays: (json['durationDays'] as num?)?.toInt() ?? 1,
      startAt: json['startAt']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
      isActive: json['isActive'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'medicine': medicine,
        'dose': dose,
        'intervalHours': intervalHours,
        'durationDays': durationDays,
        'startAt': startAt,
        'notes': notes,
        'isActive': isActive,
      };

  PrescriptionItem copyWith({
    String? id,
    String? medicine,
    String? dose,
    int? intervalHours,
    int? durationDays,
    String? startAt,
    String? notes,
    bool? isActive,
  }) {
    return PrescriptionItem(
      id: id ?? this.id,
      medicine: medicine ?? this.medicine,
      dose: dose ?? this.dose,
      intervalHours: intervalHours ?? this.intervalHours,
      durationDays: durationDays ?? this.durationDays,
      startAt: startAt ?? this.startAt,
      notes: notes ?? this.notes,
      isActive: isActive ?? this.isActive,
    );
  }
}

class Prescription {
  final String id;
  final String vetId;
  final String vetName;
  final String clinicName;
  final String diagnosis;
  final String generalNotes;
  final String createdAt;
  final String updatedAt;
  final List<PrescriptionItem> items;

  Prescription({
    String? id,
    required this.vetId,
    required this.vetName,
    this.clinicName = '',
    required this.diagnosis,
    this.generalNotes = '',
    required this.createdAt,
    required this.updatedAt,
    required this.items,
  }) : id = (id != null && id.isNotEmpty)
            ? id
            : 'rx_${Pet.generateSecureId()}';

  factory Prescription.fromJson(Map<String, dynamic> json) {
    return Prescription(
      id: json['id']?.toString(),
      vetId: json['vetId']?.toString() ?? '',
      vetName: json['vetName']?.toString() ?? '',
      clinicName: json['clinicName']?.toString() ?? '',
      diagnosis: json['diagnosis']?.toString() ?? '',
      generalNotes: json['generalNotes']?.toString() ?? '',
      createdAt: json['createdAt']?.toString() ?? '',
      updatedAt: json['updatedAt']?.toString() ?? '',
      items: (json['items'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(PrescriptionItem.fromJson)
              .toList() ??
          const [],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'vetId': vetId,
        'vetName': vetName,
        'clinicName': clinicName,
        'diagnosis': diagnosis,
        'generalNotes': generalNotes,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'items': items.map((e) => e.toJson()).toList(),
      };

  Prescription copyWith({
    String? id,
    String? vetId,
    String? vetName,
    String? clinicName,
    String? diagnosis,
    String? generalNotes,
    String? createdAt,
    String? updatedAt,
    List<PrescriptionItem>? items,
  }) {
    return Prescription(
      id: id ?? this.id,
      vetId: vetId ?? this.vetId,
      vetName: vetName ?? this.vetName,
      clinicName: clinicName ?? this.clinicName,
      diagnosis: diagnosis ?? this.diagnosis,
      generalNotes: generalNotes ?? this.generalNotes,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      items: items ?? this.items,
    );
  }
}

class PetMessage {
  final String id;
  final int petId;
  final String senderId;
  final String senderName;
  final String senderRole;
  final String body;
  final List<String> readBy;
  final String createdAt;

  const PetMessage({
    required this.id,
    required this.petId,
    required this.senderId,
    required this.senderName,
    required this.senderRole,
    required this.body,
    required this.readBy,
    required this.createdAt,
  });

  bool isReadBy(String userId) => userId.isNotEmpty && readBy.contains(userId);

  factory PetMessage.fromJson(Map<String, dynamic> json) {
    return PetMessage(
      id: json['id']?.toString() ?? '',
      petId: (json['petId'] as num?)?.toInt() ?? 0,
      senderId: json['senderId']?.toString() ?? '',
      senderName: json['senderName']?.toString() ?? '',
      senderRole: json['senderRole']?.toString() == 'vet' ? 'vet' : 'owner',
      body: json['body']?.toString() ?? '',
      readBy: (json['readBy'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      createdAt: json['createdAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'petId': petId,
        'senderId': senderId,
        'senderName': senderName,
        'senderRole': senderRole,
        'body': body,
        'readBy': readBy,
        'createdAt': createdAt,
      };

  PetMessage copyWith({List<String>? readBy}) {
    return PetMessage(
      id: id,
      petId: petId,
      senderId: senderId,
      senderName: senderName,
      senderRole: senderRole,
      body: body,
      readBy: readBy ?? this.readBy,
      createdAt: createdAt,
    );
  }
}

class EmergencyContact {
  String name;
  String phone;
  String address;

  EmergencyContact({
    required this.name,
    required this.phone,
    required this.address,
  });

  factory EmergencyContact.empty() {
    return EmergencyContact(
      name: '',
      phone: '',
      address: '',
    );
  }

  factory EmergencyContact.fromJson(Map<String, dynamic> json) {
    return EmergencyContact(
      name: json['name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'phone': phone,
      'address': address,
    };
  }
}
