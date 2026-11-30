import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/models/user.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/media_storage_service.dart';
import 'package:ficha_pet/services/notification_service.dart';
import 'package:ficha_pet/services/qr_service.dart';
import 'package:ficha_pet/services/storage_service.dart';
import 'package:ficha_pet/utils/app_config.dart';
import 'package:ficha_pet/utils/date_utils.dart';

class PetProvider with ChangeNotifier {
  final StorageService _storageService;
  final MediaStorageService _mediaStorage;
  final NotificationService _notificationService;
  final ApiService _apiService;
  VoidCallback? _onUnauthorized;

  List<Pet> _pets = [];
  SyncState _syncState = SyncState();
  String _activeUserId = '';
  bool _isActiveUserVet = false;
  int _advanceDays = 14;
  bool _pushEnabled = true;
  bool _isLoading = false;

  List<PushNotificationItem> _pushInbox = [];
  List<PushNotificationItem> _latestTriggered = [];

  PetProvider({
    StorageService? storageService,
    MediaStorageService? mediaStorage,
    NotificationService? notificationService,
    ApiService? apiService,
    VoidCallback? onUnauthorized,
  })  : _mediaStorage = mediaStorage ?? MediaStorageService(),
        _storageService =
            storageService ?? StorageService(mediaStorage: mediaStorage),
        _notificationService = notificationService ?? NotificationService(),
        _apiService = apiService ?? ApiService(),
        _onUnauthorized = onUnauthorized;

  void setOnUnauthorized(VoidCallback? callback) {
    _onUnauthorized = callback;
  }

  List<Pet> get pets => List.unmodifiable(_pets);
  bool get isLoading => _isLoading;
  String get activeUserId => _activeUserId;
  bool get isActiveUserVet => _isActiveUserVet;
  int get advanceDays => _advanceDays;
  bool get pushEnabled => _pushEnabled;
  MediaStorageService get mediaStorage => _mediaStorage;
  int get pendingSyncCount =>
      _syncState.dirtyPetIds.length + _syncState.deletedPetIds.length;

  List<PushNotificationItem> get pushInbox => List.unmodifiable(_pushInbox);
  List<PushNotificationItem> get latestTriggered =>
      List.unmodifiable(_latestTriggered);
  int get unreadPushCount => _pushInbox.where((n) => !n.isRead).length;

  List<PushNotificationItem> get schedulePreview =>
      _notificationService.buildSchedulePreview(
        pets: _pets,
        advanceDays: _advanceDays,
      );

  void consumeLatestTriggered() {
    _latestTriggered = [];
  }

  Future<void> setActiveUser(AppUser? user) async {
    final newId = user?.id ?? '';
    final newIsVet = user?.isVet ?? false;
    final newAdvance = user?.advanceDays ?? 14;
    final newPush = user?.pushEnabled ?? true;

    final userChanged = _activeUserId != newId || _isActiveUserVet != newIsVet;
    final notifPrefsChanged =
        _advanceDays != newAdvance || _pushEnabled != newPush;

    _activeUserId = newId;
    _isActiveUserVet = newIsVet;
    _advanceDays = newAdvance;
    _pushEnabled = newPush;

    if (newId.isEmpty) {
      _pets = [];
      _syncState = SyncState();
      _pushInbox = [];
      _latestTriggered = [];
      notifyListeners();
      return;
    }

    if (userChanged) {
      await loadPets();
    } else if (notifPrefsChanged) {
      await _refreshNotifications();
      notifyListeners();
    }
  }

  Pet? getPetById(int? id) {
    if (id == null) return null;
    for (final pet in _pets) {
      if (pet.id == id) return pet;
    }
    return null;
  }

  Future<void> loadPets() async {
    _isLoading = true;
    notifyListeners();

    try {
      final uid = _storageUserKey();
      _pets = await _storageService.loadPets(uid);
      _syncState = await _storageService.loadSyncState(uid);

      var changed = false;
      for (final pet in _pets) {
        if (pet.id == null) {
          pet.id = Pet.generateSecureId();
          changed = true;
        }
        if (pet.ownerId.isEmpty && _activeUserId.isNotEmpty && !_isActiveUserVet) {
          pet.ownerId = _activeUserId;
          _syncState.dirtyPetIds.add(pet.id!);
          changed = true;
        }
      }
      if (changed) {
        await _storageService.savePets(uid, _pets);
        await _storageService.saveSyncState(uid, _syncState);
      }

      if (_activeUserId.isNotEmpty) {
        await _runDeltaSyncInternal();
      }

      await _refreshNotifications();
    } catch (e) {
      debugPrint('Error loading pets: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> syncNow() async {
    if (_activeUserId.isEmpty) return;
    await _runDeltaSyncInternal();
    await _refreshNotifications();
    notifyListeners();
  }

  Future<void> _runDeltaSyncInternal() async {
    final uid = _storageUserKey();
    var syncChanged = false;
    var petsChanged = false;

    // 1. Subir mascotas modificadas o creadas localmente
    final dirtyIds = _syncState.dirtyPetIds.toList();
    for (final id in dirtyIds) {
      final pet = getPetById(id);
      if (pet == null) {
        _syncState.dirtyPetIds.remove(id);
        syncChanged = true;
        continue;
      }

      final payloadPet = await _preparePetForRemote(pet);
      final res = await _apiService.upsertPetRemote(payloadPet);
      if (res.isOk && res.data != null) {
        final idx = _pets.indexWhere((p) => p.id == id);
        if (idx != -1) {
          _pets[idx] = res.data!;
          petsChanged = true;
        }
        _syncState.dirtyPetIds.remove(id);
        syncChanged = true;
      } else if (res.error == ApiErrorKind.unauthorized) {
        _onUnauthorized?.call();
        if (syncChanged) await _storageService.saveSyncState(uid, _syncState);
        return;
      } else if (res.error == ApiErrorKind.forbidden ||
          res.error == ApiErrorKind.conflict) {
        // Acceso revocado para veterinario o mascota tombstoned
        _pets.removeWhere((p) => p.id == id);
        _syncState.dirtyPetIds.remove(id);
        petsChanged = true;
        syncChanged = true;
      } else if (res.isNetworkError) {
        if (syncChanged) await _storageService.saveSyncState(uid, _syncState);
        return;
      }
    }

    // 2. Enviar borrados y traer deltas desde el servidor
    final deletedList = _syncState.deletedPetIds.toList();
    final deltaRes = await _apiService.syncDeltaRemote(
      deletedIds: deletedList,
      since: _syncState.lastSyncAt.isEmpty ? null : _syncState.lastSyncAt,
    );

    if (deltaRes.error == ApiErrorKind.unauthorized) {
      _onUnauthorized?.call();
      if (petsChanged) await _storageService.savePets(uid, _pets);
      if (syncChanged) await _storageService.saveSyncState(uid, _syncState);
      return;
    }

    if (deltaRes.isOk && deltaRes.data != null) {
      final payload = deltaRes.data!;
      _syncState.deletedPetIds.clear();

      for (final delId in payload.deletedIds) {
        final before = _pets.length;
        _pets.removeWhere((p) => p.id == delId && !_syncState.dirtyPetIds.contains(delId));
        if (_pets.length != before) petsChanged = true;
      }

      if (payload.activePetIds != null) {
        final activeSet = payload.activePetIds!.toSet();
        final before = _pets.length;
        _pets.removeWhere(
          (p) =>
              p.id != null &&
              !activeSet.contains(p.id!) &&
              !_syncState.dirtyPetIds.contains(p.id!),
        );
        if (_pets.length != before) petsChanged = true;
      }

      for (final remotePet in payload.pets) {
        if (remotePet.id != null &&
            _syncState.dirtyPetIds.contains(remotePet.id!)) {
          continue;
        }
        final idx = _pets.indexWhere((p) => p.id == remotePet.id);
        if (idx == -1) {
          _pets.add(remotePet);
        } else {
          _pets[idx] = remotePet;
        }
        petsChanged = true;
      }

      final nextSync = SyncState(
        dirtyPetIds: _syncState.dirtyPetIds,
        deletedPetIds: _syncState.deletedPetIds,
        lastSyncAt: payload.serverTime.isNotEmpty
            ? payload.serverTime
            : DateTime.now().toUtc().toIso8601String(),
      );
      _syncState = nextSync;
      syncChanged = true;
    }

    if (petsChanged) {
      await _storageService.savePets(uid, _pets);
      _pets = await _storageService.loadPets(uid);
    }
    if (syncChanged) {
      await _storageService.saveSyncState(uid, _syncState);
    }
  }

  Future<Pet> _preparePetForRemote(Pet pet) async {
    final petImg = pet.files.petImageLocalPath.isNotEmpty
        ? await _mediaStorage.toDataUri(pet.files.petImageLocalPath)
        : pet.files.petImage;
    final cardImg = pet.files.vaccineCardLocalPath.isNotEmpty
        ? await _mediaStorage.toDataUri(pet.files.vaccineCardLocalPath)
        : pet.files.vaccineCard;

    final exams = <ExamFile>[];
    for (final ex in pet.files.exams) {
      final data = ex.localPath.isNotEmpty
          ? await _mediaStorage.toDataUri(ex.localPath)
          : ex.data;
      exams.add(
        ExamFile(
          id: ex.id,
          name: ex.name,
          type: ex.type,
          data: data,
          localPath: ex.localPath,
        ),
      );
    }

    return pet.copyWith(
      files: PetFiles(
        petImage: petImg,
        petImageLocalPath: pet.files.petImageLocalPath,
        vaccineCard: cardImg,
        vaccineCardLocalPath: pet.files.vaccineCardLocalPath,
        exams: exams,
      ),
    );
  }

  String _storageUserKey() => _activeUserId.isEmpty ? 'default' : _activeUserId;

  Future<void> _refreshNotifications({bool forceDispatchAll = false}) async {
    final userKey = _storageUserKey();
    final triggered = await _notificationService.evaluateAndDispatch(
      userId: userKey,
      pets: _pets,
      advanceDays: _advanceDays,
      pushEnabled: _pushEnabled,
      forceDispatchAll: forceDispatchAll,
    );
    await _notificationService.rescheduleAllForUser(
      userId: userKey,
      pets: _pets,
      advanceDays: _advanceDays,
      pushEnabled: _pushEnabled,
    );
    if (triggered.isNotEmpty) {
      _latestTriggered = triggered;
    }
    _pushInbox = await _notificationService.loadInbox(userKey);
  }

  Future<int> triggerPushCheckNow() async {
    await _notificationService.requestPermission();
    await _refreshNotifications(forceDispatchAll: true);
    notifyListeners();
    return _latestTriggered.length;
  }

  Future<void> markAllNotificationsRead() async {
    final userKey = _storageUserKey();
    await _notificationService.markAllAsRead(userKey);
    _pushInbox = await _notificationService.loadInbox(userKey);
    notifyListeners();
  }

  Future<void> clearNotifications() async {
    final userKey = _storageUserKey();
    await _notificationService.clearInbox(userKey);
    _pushInbox = [];
    notifyListeners();
  }

  Future<void> addPet(Pet pet) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    pet.id = Pet.generateSecureId();
    pet.ownerId = _activeUserId;
    pet.ownerUpdatedAt = nowIso;
    pet.clinicalUpdatedAt = nowIso;
    pet.updatedAt = nowIso;
    _recordWeight(pet, null);

    _pets.add(pet);
    _syncState.dirtyPetIds.add(pet.id!);
    await _saveLocalAndTrySync(petToSync: pet);
  }

  Future<Pet> linkPetByQR(String qrData) async {
    if (_activeUserId.isEmpty) {
      throw StateError('Debes iniciar sesión como veterinario');
    }
    final parsed = QRService.parseQRPayload(qrData);
    if (parsed == null || parsed.shareCode.isEmpty) {
      throw StateError('Código QR o código clínico no válido');
    }

    final remoteRes = await _apiService.linkPetForVetRemote(
      petId: parsed.petId,
      shareCode: parsed.shareCode,
    );
    if (!remoteRes.isOk || remoteRes.data == null) {
      if (remoteRes.isNetworkError) {
        throw StateError(
          'Necesitas conexión con el servidor para vincular una mascota por QR.',
        );
      }
      if (remoteRes.error == ApiErrorKind.unauthorized) {
        _onUnauthorized?.call();
      }
      throw StateError(
        remoteRes.message ?? 'No se encontró ninguna mascota con ese código QR',
      );
    }

    final remoteLinked = remoteRes.data!;
    final idx = _pets.indexWhere((p) => p.id == remoteLinked.id);
    if (idx == -1) {
      _pets.add(remoteLinked);
    } else {
      _pets[idx] = remoteLinked;
    }

    final uid = _storageUserKey();
    await _storageService.savePets(uid, _pets);
    _pets = await _storageService.loadPets(uid);
    await _refreshNotifications();
    notifyListeners();
    return getPetById(remoteLinked.id) ?? remoteLinked;
  }

  Future<void> unlinkVetPatient(int petId) async {
    final uid = _storageUserKey();
    _pets.removeWhere((p) => p.id == petId);
    _syncState.dirtyPetIds.remove(petId);
    await _storageService.savePets(uid, _pets);
    await _storageService.saveSyncState(uid, _syncState);

    if (_activeUserId.isNotEmpty) {
      final res = await _apiService.deletePetRemote(petId);
      if (res.error == ApiErrorKind.unauthorized) {
        _onUnauthorized?.call();
      }
    }

    await _refreshNotifications();
    notifyListeners();
  }

  Future<void> revokeVet(int petId, String vetId) async {
    final idx = _pets.indexWhere((p) => p.id == petId);
    if (idx == -1) return;

    final res = await _apiService.revokeVetRemote(petId: petId, vetId: vetId);
    if (!res.isOk) {
      if (res.error == ApiErrorKind.unauthorized) {
        _onUnauthorized?.call();
      }
      throw StateError(
        res.message ?? 'No se pudo revocar al veterinario (requiere conexión)',
      );
    }

    final existing = _pets[idx];
    final nextVets = List<String>.from(existing.linkedVetIds)..remove(vetId);
    _pets[idx] = existing.copyWith(linkedVetIds: nextVets);
    await _storageService.savePets(_storageUserKey(), _pets);
    notifyListeners();
  }

  Future<String> regenerateShareCode(int petId) async {
    final idx = _pets.indexWhere((p) => p.id == petId);
    if (idx == -1) {
      throw StateError('Mascota no encontrada');
    }
    final newCode = Pet.generateShareCode();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final updated = _pets[idx].copyWith(
      shareCode: newCode,
      ownerUpdatedAt: nowIso,
      updatedAt: nowIso,
    );
    await updatePet(updated);
    return newCode;
  }

  Future<void> updatePet(Pet pet) async {
    final index = _pets.indexWhere((p) => p.id == pet.id);
    if (index == -1) {
      throw StateError('Mascota no encontrada');
    }
    final existing = _pets[index];
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final isLinkedVet = _isActiveUserVet && existing.ownerId != _activeUserId;

    final Pet effective;
    if (isLinkedVet) {
      // Bloquea cambios en campos exclusivos del dueño si es un veterinario vinculado
      effective = existing.copyWith(
        weight: pet.weight,
        lastVaccineDate: pet.lastVaccineDate,
        nextVaccineDate: pet.nextVaccineDate,
        vaccineType: pet.vaccineType,
        lastDewormingDate: pet.lastDewormingDate,
        nextDewormingDate: pet.nextDewormingDate,
        dewormingProduct: pet.dewormingProduct,
        medicalHistory: pet.medicalHistory,
        weightHistory: pet.weightHistory,
        files: existing.files.copyWith(
          vaccineCard: pet.files.vaccineCard,
          vaccineCardLocalPath: pet.files.vaccineCardLocalPath,
          exams: pet.files.exams,
        ),
        clinicalUpdatedAt: nowIso,
        updatedAt: nowIso,
      );
    } else {
      effective = pet.copyWith(
        ownerId: existing.ownerId.isNotEmpty ? existing.ownerId : _activeUserId,
        linkedVetIds: List<String>.from(
          {...existing.linkedVetIds, ...pet.linkedVetIds},
        ),
        ownerUpdatedAt: nowIso,
        clinicalUpdatedAt: nowIso,
        updatedAt: nowIso,
      );
    }

    _recordWeight(effective, existing);
    _pets[index] = effective;
    if (effective.id != null) {
      _syncState.dirtyPetIds.add(effective.id!);
    }
    await _saveLocalAndTrySync(petToSync: effective);
  }

  Future<void> deletePet(int id) async {
    final idx = _pets.indexWhere((p) => p.id == id);
    if (idx == -1) return;

    if (_isActiveUserVet && _pets[idx].ownerId != _activeUserId) {
      await unlinkVetPatient(id);
      return;
    }

    _pets.removeWhere((p) => p.id == id);
    _syncState.dirtyPetIds.remove(id);
    _syncState.deletedPetIds.add(id);

    final uid = _storageUserKey();
    await _storageService.savePets(uid, _pets);
    await _storageService.saveSyncState(uid, _syncState);

    if (_activeUserId.isNotEmpty) {
      final res = await _apiService.deletePetRemote(id);
      if (res.isOk || res.error == ApiErrorKind.notFound) {
        _syncState.deletedPetIds.remove(id);
        await _storageService.saveSyncState(uid, _syncState);
      } else if (res.error == ApiErrorKind.unauthorized) {
        _onUnauthorized?.call();
      }
    }

    await _refreshNotifications();
    notifyListeners();
  }

  Future<void> _saveLocalAndTrySync({Pet? petToSync}) async {
    final uid = _storageUserKey();
    await _storageService.savePets(uid, _pets);
    await _storageService.saveSyncState(uid, _syncState);
    _pets = await _storageService.loadPets(uid);

    if (_activeUserId.isNotEmpty && petToSync != null && petToSync.id != null) {
      final payload = await _preparePetForRemote(
        getPetById(petToSync.id) ?? petToSync,
      );
      final res = await _apiService.upsertPetRemote(payload);
      if (res.isOk && res.data != null) {
        final idx = _pets.indexWhere((p) => p.id == petToSync.id);
        if (idx != -1) {
          _pets[idx] = res.data!;
          await _storageService.savePets(uid, _pets);
          _pets = await _storageService.loadPets(uid);
        }
        _syncState.dirtyPetIds.remove(petToSync.id);
        await _storageService.saveSyncState(uid, _syncState);
      } else if (res.error == ApiErrorKind.unauthorized) {
        _onUnauthorized?.call();
      } else if (res.error == ApiErrorKind.forbidden) {
        _pets.removeWhere((p) => p.id == petToSync.id);
        _syncState.dirtyPetIds.remove(petToSync.id);
        await _storageService.savePets(uid, _pets);
        await _storageService.saveSyncState(uid, _syncState);
      }
    }

    await _refreshNotifications();
    notifyListeners();
  }

  Future<void> deleteAllDataForUser(String userId) async {
    await _storageService.deleteUserData(userId);
    await _notificationService.clearUserNotifications(userId);
    if (_activeUserId == userId) {
      _pets = [];
      _syncState = SyncState();
      _pushInbox = [];
      _latestTriggered = [];
      notifyListeners();
    }
  }

  void _recordWeight(Pet pet, Pet? previous) {
    final weight = double.tryParse(pet.weight.replaceAll(',', '.'));
    if (weight == null || weight <= 0) return;
    final previousWeight =
        double.tryParse((previous?.weight ?? '').replaceAll(',', '.'));
    final hasHistory = pet.weightHistory.isNotEmpty;
    if (hasHistory && previousWeight == weight) return;

    final today = DateTime.now();
    final todayKey =
        '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    final history = List<WeightHistoryEntry>.from(pet.weightHistory)
      ..removeWhere((e) => e.date.startsWith(todayKey));
    history.add(WeightHistoryEntry(date: todayKey, weight: weight));
    pet.weightHistory = history;
  }

  List<Reminder> getReminders() {
    final reminders = <Reminder>[];
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final windowDays = _advanceDays > 30 ? _advanceDays : 30;
    final limit = today.add(Duration(days: windowDays));

    void check(Pet pet, String dateString, String type) {
      if (dateString.isEmpty) return;
      final date = DateTime.tryParse(dateString);
      if (date == null) return;
      final day = DateTime(date.year, date.month, date.day);
      if (!day.isAfter(limit)) {
        reminders.add(Reminder(pet: pet, type: type, date: day));
      }
    }

    for (final pet in _pets) {
      check(pet, pet.nextVaccineDate, 'Vacuna');
      check(pet, pet.nextDewormingDate, 'Desparasitación');
    }

    reminders.sort((a, b) => a.date.compareTo(b.date));
    return reminders;
  }

  Future<String> exportBackupJsonAsync() async {
    final exported = <Map<String, dynamic>>[];
    for (final pet in _pets) {
      final prepared = await _preparePetForRemote(pet);
      exported.add(prepared.toJson(includeLocalPaths: false));
    }
    return const JsonEncoder.withIndent('  ').convert({'allPets': exported});
  }

  String exportBackupJson() {
    final data = {
      'allPets': _pets.map((p) => p.toJson(includeLocalPaths: false)).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  Future<int> importBackupJson(String rawJson) async {
    final decoded = json.decode(rawJson);
    final List<dynamic> list;
    if (decoded is Map<String, dynamic> && decoded['allPets'] is List) {
      list = decoded['allPets'] as List<dynamic>;
    } else if (decoded is List) {
      list = decoded;
    } else {
      throw const FormatException('Formato JSON no reconocido');
    }

    final imported = list
        .whereType<Map<String, dynamic>>()
        .map(Pet.fromJson)
        .toList();
    if (imported.isEmpty) return 0;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    for (final pet in imported) {
      pet.ownerId = _activeUserId;
      final exists = pet.id != null && _pets.any((p) => p.id == pet.id);
      if (pet.id == null || exists) {
        pet.id = Pet.generateSecureId();
      }
      pet.ownerUpdatedAt = nowIso;
      pet.clinicalUpdatedAt = nowIso;
      pet.updatedAt = nowIso;
      _pets.add(pet);
      _syncState.dirtyPetIds.add(pet.id!);
    }

    await _saveLocalAndTrySync();
    return imported.length;
  }

  Future<void> addSamplePet() async {
    if (!AppConfig.devMode) {
      throw StateError('Mascota de ejemplo disponible solo en desarrollo');
    }
    final now = DateTime.now();
    final sample = Pet(
      id: Pet.generateSecureId(),
      ownerId: _activeUserId,
      name: 'Rocky',
      type: 'dog',
      birthday: formatDateForInput(DateTime(now.year - 3, 5, 15)),
      weight: '12.5',
      gender: 'male',
      breed: 'Beagle',
      chip: 'yes',
      lastVaccineDate:
          formatDateForInput(now.subtract(const Duration(days: 369))),
      nextVaccineDate:
          formatDateForInput(now.subtract(const Duration(days: 4))),
      vaccineType: 'Polivalente Anual',
      lastDewormingDate:
          formatDateForInput(now.subtract(const Duration(days: 173))),
      nextDewormingDate: formatDateForInput(now.add(const Duration(days: 7))),
      dewormingProduct: 'Pastilla Masticable',
      medicalHistory: [
        MedicalHistoryEntry(
          date: now.subtract(const Duration(days: 120)).toIso8601String(),
          text: 'Limpieza dental de rutina y control general.',
        ),
        MedicalHistoryEntry(
          date: now.subtract(const Duration(days: 30)).toIso8601String(),
          text:
              'Consulta por alergia leve en la piel. Se indicó champú hipoalergénico.',
        ),
      ],
      weightHistory: [
        WeightHistoryEntry(
          date: formatDateForInput(now.subtract(const Duration(days: 180))),
          weight: 11.8,
        ),
        WeightHistoryEntry(
          date: formatDateForInput(now.subtract(const Duration(days: 90))),
          weight: 12.1,
        ),
        WeightHistoryEntry(
          date: formatDateForInput(now),
          weight: 12.5,
        ),
      ],
      files: PetFiles.empty(),
      emergencyContact: EmergencyContact(
        name: 'Juan Pérez',
        phone: '+56 9 5551 2345',
        address: 'Av. Principal 123',
      ),
      ownerUpdatedAt: now.toUtc().toIso8601String(),
      clinicalUpdatedAt: now.toUtc().toIso8601String(),
      updatedAt: now.toUtc().toIso8601String(),
    );
    _pets.add(sample);
    _syncState.dirtyPetIds.add(sample.id!);
    await _saveLocalAndTrySync(petToSync: sample);
  }
}

class Reminder {
  final Pet pet;
  final String type;
  final DateTime date;

  Reminder({
    required this.pet,
    required this.type,
    required this.date,
  });

  int get daysLeft {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return date.difference(today).inDays;
  }

  bool get isOverdue => daysLeft < 0;

  String get pushCadenceBadge {
    if (isOverdue) {
      return 'Push cada 2 días (Vencida)';
    }
    if (daysLeft == 0) {
      return 'Push hoy';
    }
    return 'Push anticipado ($daysLeft d)';
  }
}
