import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/models/user.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/firestore_mapper.dart';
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
  String _activeUserName = '';
  String _activeClinicName = '';
  bool _isActiveUserVet = false;
  int _advanceDays = 14;
  bool _pushEnabled = true;
  bool _isLoading = false;

  List<PushNotificationItem> _pushInbox = [];
  List<PushNotificationItem> _latestTriggered = [];
  List<PetMessage> _messages = [];
  Timer? _messagePollTimer;
  Future<void>? _syncInFlight;
  int _dataVersion = 0;
  bool _disposed = false;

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

  bool get _isFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  void setOnUnauthorized(VoidCallback? callback) {
    _onUnauthorized = callback;
  }

  List<Pet> get pets => List.unmodifiable(_pets);
  List<Pet> get sortedPets => sortPetsByPriority(
        _pets,
        isVet: _isActiveUserVet,
        reminders: getReminders(),
        unreadCountForPet: unreadMessagesCountForPet,
      );
  bool get isLoading => _isLoading;
  String get activeUserId => _activeUserId;
  String get activeUserName => _activeUserName;
  String get activeClinicName => _activeClinicName;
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

  int get totalUnreadMessagesCount => _messages
      .where((m) =>
          m.senderId != _activeUserId && !m.readBy.contains(_activeUserId))
      .length;

  List<PetMessage> messagesForPet(int? petId) {
    if (petId == null) return const [];
    final list = _messages.where((m) => m.petId == petId).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return List.unmodifiable(list);
  }

  int unreadMessagesCountForPet(int? petId) {
    if (petId == null || _activeUserId.isEmpty) return 0;
    return _messages
        .where((m) =>
            m.petId == petId &&
            m.senderId != _activeUserId &&
            !m.readBy.contains(_activeUserId))
        .length;
  }

  bool isPetPinnedForUser(Pet pet) {
    return _isActiveUserVet
        ? pet.isPinned
        : (pet.isPinned || pet.pinnedByVetCount > 0);
  }

  List<Reminder> remindersForPet(int? petId) {
    if (petId == null) return const [];
    return getReminders().where((r) => r.pet.id == petId).toList();
  }

  static List<Pet> sortPetsByPriority(
    List<Pet> source, {
    required bool isVet,
    required List<Reminder> reminders,
    required int Function(int? petId) unreadCountForPet,
  }) {
    final earliestReminderByPet = <int, int>{};
    for (final r in reminders) {
      final pid = r.pet.id;
      if (pid == null) continue;
      final cur = earliestReminderByPet[pid];
      if (cur == null || r.daysLeft < cur) {
        earliestReminderByPet[pid] = r.daysLeft;
      }
    }

    int bucketFor(Pet pet) {
      final pinned = isVet
          ? pet.isPinned
          : (pet.isPinned || pet.pinnedByVetCount > 0);
      if (pinned) return 0;
      final hasRem = pet.id != null && earliestReminderByPet.containsKey(pet.id);
      final unread = unreadCountForPet(pet.id) > 0;
      if (hasRem || unread) return 1;
      return 2;
    }

    final list = List<Pet>.from(source);
    list.sort((a, b) {
      final ba = bucketFor(a);
      final bb = bucketFor(b);
      if (ba != bb) return ba.compareTo(bb);
      if (ba == 1) {
        final da = earliestReminderByPet[a.id];
        final db = earliestReminderByPet[b.id];
        if (da != null && db != null && da != db) {
          return da.compareTo(db);
        }
        if (da != null && db == null) return -1;
        if (da == null && db != null) return 1;
        final ua = unreadCountForPet(a.id);
        final ub = unreadCountForPet(b.id);
        if (ua != ub) return ub.compareTo(ua);
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  List<PushNotificationItem> get schedulePreview =>
      _notificationService.buildSchedulePreview(
        pets: _pets,
        advanceDays: _advanceDays,
        isVet: _isActiveUserVet,
      );

  void consumeLatestTriggered() {
    _latestTriggered = [];
  }

  void _stopMessagePolling() {
    _messagePollTimer?.cancel();
    _messagePollTimer = null;
  }

  void _startMessagePollingIfNeeded() {
    if (_isFlutterTest || _activeUserId.isEmpty || _disposed) return;
    _messagePollTimer ??= Timer.periodic(
      const Duration(seconds: 20),
      (_) => _pollTick(),
    );
  }

  /// Tick de sondeo: sincroniza y solo reprograma notificaciones del SO
  /// cuando cambiaron mascotas o avisos (evita cancelAll + 60 alarmas cada 20s).
  Future<void> _pollTick() async {
    if (_disposed || _activeUserId.isEmpty) return;
    final before = _dataVersion;
    await _runDeltaSyncInternal();
    if (_disposed || _dataVersion == before) return;
    await _refreshNotifications();
    if (!_disposed) notifyListeners();
  }

  Future<void> setActiveUser(AppUser? user) async {
    final newId = user?.id ?? '';
    final newName = user?.name ?? '';
    final newClinic = user?.clinicName ?? '';
    final newIsVet = user?.isVet ?? false;
    final newAdvance = user?.advanceDays ?? 14;
    final newPush = user?.pushEnabled ?? true;

    final userChanged = _activeUserId != newId || _isActiveUserVet != newIsVet;
    final notifPrefsChanged =
        _advanceDays != newAdvance || _pushEnabled != newPush;

    _activeUserId = newId;
    _activeUserName = newName;
    _activeClinicName = newClinic;
    _isActiveUserVet = newIsVet;
    _advanceDays = newAdvance;
    _pushEnabled = newPush;

    if (newId.isEmpty) {
      _stopMessagePolling();
      _pets = [];
      _syncState = SyncState();
      _pushInbox = [];
      _latestTriggered = [];
      _messages = [];
      notifyListeners();
      return;
    }

    if (newPush && (userChanged || notifPrefsChanged)) {
      await _notificationService.requestPermission();
    }

    if (userChanged) {
      _stopMessagePolling();
      await loadPets();
    } else if (notifPrefsChanged) {
      await _refreshNotifications();
      notifyListeners();
    }
    _startMessagePollingIfNeeded();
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
      _messages = await _storageService.loadMessages(uid);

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
        _startMessagePollingIfNeeded();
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
    if (_activeUserId.isEmpty || _disposed) return;
    await _runDeltaSyncInternal();
    if (_disposed) return;
    await _refreshNotifications();
    if (!_disposed) notifyListeners();
  }

  bool _isAccountSuspendedError(ApiResult<dynamic> res) {
    return res.error == ApiErrorKind.accountSuspended;
  }

  /// Evita sincronizaciones concurrentes (poll de 20s + pull-to-refresh +
  /// loadPets) que competirían sobre dirtyPetIds.
  Future<void> _runDeltaSyncInternal() {
    final inFlight = _syncInFlight;
    if (inFlight != null) return inFlight;
    final future = _runDeltaSyncCore().whenComplete(() => _syncInFlight = null);
    _syncInFlight = future;
    return future;
  }

  bool _pruneOrphanMessages() {
    final petIds = {for (final p in _pets) if (p.id != null) p.id!};
    final before = _messages.length;
    _messages = _messages.where((m) => petIds.contains(m.petId)).toList();
    return _messages.length != before;
  }

  Future<void> _runDeltaSyncCore() async {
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
        if (_isAccountSuspendedError(res)) {
          // Cuenta suspendida: conservar fichas locales y cambios pendientes
          if (syncChanged) await _storageService.saveSyncState(uid, _syncState);
          return;
        }
        final isLinkedVetPet = _isActiveUserVet &&
            pet.ownerId.isNotEmpty &&
            pet.ownerId != _activeUserId;
        if (res.error == ApiErrorKind.conflict || isLinkedVetPet) {
          // Acceso revocado para veterinario vinculado o mascota tombstoned
          _pets.removeWhere((p) => p.id == id);
          _syncState.dirtyPetIds.remove(id);
          petsChanged = true;
          syncChanged = true;
        }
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
          petsChanged = true;
        } else {
          final existing = _pets[idx];
          if (FirestoreMapper.hasSameSyncSnapshot(existing, remotePet)) {
            continue;
          }
          _pets[idx] = _mergePreservingLocalMedia(existing, remotePet);
          petsChanged = true;
        }
      }

      if (payload.messages.isNotEmpty) {
        final byId = <String, PetMessage>{
          for (final m in _messages) m.id: m,
        };
        final newlyArrived = <PetMessage>[];
        for (final msg in payload.messages) {
          if (getPetById(msg.petId) == null) continue;
          final isNew = !byId.containsKey(msg.id);
          byId[msg.id] = msg;
          if (isNew &&
              msg.senderId != _activeUserId &&
              !msg.readBy.contains(_activeUserId)) {
            newlyArrived.add(msg);
          }
        }
        _messages = byId.values.toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
        await _storageService.saveMessages(uid, _messages);
        if (newlyArrived.isNotEmpty) _dataVersion++;
        for (final msg in newlyArrived) {
          final petName = getPetById(msg.petId)?.name ?? 'Mascota';
          await _notificationService.dispatchIncomingMessageAlert(
            userId: _storageUserKey(),
            message: msg,
            petName: petName,
            pushEnabled: _pushEnabled,
          );
        }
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
      _dataVersion++;
    }
    if (_pruneOrphanMessages()) {
      await _storageService.saveMessages(uid, _messages);
      _dataVersion++;
    }
    if (syncChanged) {
      await _storageService.saveSyncState(uid, _syncState);
    }
  }

  Pet _mergePreservingLocalMedia(Pet existing, Pet remote) {
    final existingExamsById = {for (final e in existing.files.exams) e.id: e};
    final mergedExams = remote.files.exams.map((rem) {
      final old = existingExamsById[rem.id];
      if (old == null) return rem;
      final effectiveData = rem.data.isNotEmpty ? rem.data : old.data;
      final keepLocal = rem.data.isEmpty || rem.data == old.data;
      return ExamFile(
        id: rem.id,
        name: rem.name,
        type: rem.type,
        data: effectiveData,
        localPath: keepLocal ? old.localPath : rem.localPath,
        authorRole: rem.authorRole,
        authorId: rem.authorId,
        authorName: rem.authorName,
      );
    }).toList();

    final keepPetImgLocal = existing.files.petImageLocalPath.isNotEmpty &&
        remote.files.petImageLocalPath.isEmpty &&
        (remote.ownerUpdatedAt == existing.ownerUpdatedAt ||
            remote.files.petImage == existing.files.petImage);
    final keepVaccineLocal = existing.files.vaccineCardLocalPath.isNotEmpty &&
        remote.files.vaccineCardLocalPath.isEmpty &&
        (remote.ownerUpdatedAt == existing.ownerUpdatedAt ||
            remote.files.vaccineCard == existing.files.vaccineCard);

    return remote.copyWith(
      files: remote.files.copyWith(
        petImage: keepPetImgLocal ? '' : remote.files.petImage,
        petImageLocalPath: keepPetImgLocal
            ? existing.files.petImageLocalPath
            : remote.files.petImageLocalPath,
        vaccineCard: keepVaccineLocal ? '' : remote.files.vaccineCard,
        vaccineCardLocalPath: keepVaccineLocal
            ? existing.files.vaccineCardLocalPath
            : remote.files.vaccineCardLocalPath,
        exams: mergedExams,
      ),
    );
  }

  Future<Pet> _preparePetForRemote(Pet pet) async {
    var petImg = pet.files.petImageLocalPath.isNotEmpty
        ? await _mediaStorage.toDataUri(pet.files.petImageLocalPath)
        : pet.files.petImage;
    if (petImg.isEmpty && pet.files.petImage.isNotEmpty) {
      petImg = pet.files.petImage;
    }

    var cardImg = pet.files.vaccineCardLocalPath.isNotEmpty
        ? await _mediaStorage.toDataUri(pet.files.vaccineCardLocalPath)
        : pet.files.vaccineCard;
    if (cardImg.isEmpty && pet.files.vaccineCard.isNotEmpty) {
      cardImg = pet.files.vaccineCard;
    }

    final exams = <ExamFile>[];
    for (final ex in pet.files.exams) {
      var data = ex.localPath.isNotEmpty
          ? await _mediaStorage.toDataUri(ex.localPath)
          : ex.data;
      if (data.isEmpty && ex.data.isNotEmpty) {
        data = ex.data;
      }
      exams.add(
        ExamFile(
          id: ex.id,
          name: ex.name,
          type: ex.type,
          data: data,
          localPath: ex.localPath,
          authorRole: ex.authorRole,
          authorId: ex.authorId,
          authorName: ex.authorName,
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
      isVet: _isActiveUserVet,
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
    _messages.removeWhere((m) => m.petId == petId);
    await _storageService.savePets(uid, _pets);
    await _storageService.saveSyncState(uid, _syncState);
    await _storageService.saveMessages(uid, _messages);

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

  List<MedicalHistoryEntry> _mergeHistoryRespectingVetAuthorship({
    required List<MedicalHistoryEntry> existing,
    required List<MedicalHistoryEntry> incoming,
  }) {
    final vetEntries = existing.where((e) => e.isVetAuthored).toList();
    final vetIds = {for (final e in vetEntries) e.id};
    final vetKeys = {for (final e in vetEntries) '${e.date}::${e.text}'};
    final ownerEntries = <MedicalHistoryEntry>[];
    for (final e in incoming) {
      if (vetIds.contains(e.id) || vetKeys.contains('${e.date}::${e.text}')) {
        continue;
      }
      final safeText =
          e.text.startsWith('[Vet:') ? e.text.replaceFirst('[Vet:', '[Nota:') : e.text;
      ownerEntries.add(
        MedicalHistoryEntry(
          id: e.id,
          date: e.date,
          text: safeText,
          authorRole: 'owner',
          authorId: e.authorId,
          authorName: e.authorName,
        ),
      );
    }
    return [...vetEntries, ...ownerEntries];
  }

  List<ExamFile> _mergeExamsRespectingVetAuthorship({
    required List<ExamFile> existing,
    required List<ExamFile> incoming,
  }) {
    final vetExams = existing.where((e) => e.isVetAuthored).toList();
    final vetIds = {for (final e in vetExams) e.id};
    final ownerExams = <ExamFile>[];
    for (final e in incoming) {
      if (vetIds.contains(e.id)) continue;
      ownerExams.add(
        ExamFile(
          id: e.id,
          name: e.name,
          type: e.type,
          data: e.data,
          localPath: e.localPath,
          authorRole: 'owner',
          authorId: e.authorId,
          authorName: e.authorName,
        ),
      );
    }
    return [...vetExams, ...ownerExams];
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
      final vetDisplayName =
          _activeUserName.isNotEmpty ? _activeUserName : 'Veterinario';
      final vaccineChanged =
          pet.lastVaccineDate != existing.lastVaccineDate ||
              pet.nextVaccineDate != existing.nextVaccineDate ||
              pet.vaccineType != existing.vaccineType ||
              pet.files.vaccineCard != existing.files.vaccineCard ||
              pet.files.vaccineCardLocalPath !=
                  existing.files.vaccineCardLocalPath;
      final dewormingChanged =
          pet.lastDewormingDate != existing.lastDewormingDate ||
              pet.nextDewormingDate != existing.nextDewormingDate ||
              pet.dewormingProduct != existing.dewormingProduct;

      final nextLocks = existing.clinicalLocks.copyWith(
        vaccineByVet: vaccineChanged ? true : existing.clinicalLocks.vaccineByVet,
        vaccineVetName: vaccineChanged
            ? vetDisplayName
            : existing.clinicalLocks.vaccineVetName,
        dewormingByVet:
            dewormingChanged ? true : existing.clinicalLocks.dewormingByVet,
        dewormingVetName: dewormingChanged
            ? vetDisplayName
            : existing.clinicalLocks.dewormingVetName,
      );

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
        clinicalLocks: nextLocks,
        files: existing.files.copyWith(
          vaccineCard: pet.files.vaccineCard,
          vaccineCardLocalPath: pet.files.vaccineCardLocalPath,
          exams: pet.files.exams,
        ),
        clinicalUpdatedAt: nowIso,
        updatedAt: nowIso,
      );
    } else {
      final locks = existing.clinicalLocks;
      // Un veterinario editando SU propia mascota conserva su autoría clínica
      final ownerIsVet = _isActiveUserVet;
      final mergedHistory = ownerIsVet
          ? List<MedicalHistoryEntry>.from(pet.medicalHistory)
          : _mergeHistoryRespectingVetAuthorship(
              existing: existing.medicalHistory,
              incoming: pet.medicalHistory,
            );
      final mergedExams = ownerIsVet
          ? List<ExamFile>.from(pet.files.exams)
          : _mergeExamsRespectingVetAuthorship(
              existing: existing.files.exams,
              incoming: pet.files.exams,
            );
      effective = pet.copyWith(
        ownerId: existing.ownerId.isNotEmpty ? existing.ownerId : _activeUserId,
        linkedVetIds: List<String>.from(
          {...existing.linkedVetIds, ...pet.linkedVetIds},
        ),
        lastVaccineDate:
            locks.vaccineByVet ? existing.lastVaccineDate : pet.lastVaccineDate,
        nextVaccineDate:
            locks.vaccineByVet ? existing.nextVaccineDate : pet.nextVaccineDate,
        vaccineType:
            locks.vaccineByVet ? existing.vaccineType : pet.vaccineType,
        lastDewormingDate: locks.dewormingByVet
            ? existing.lastDewormingDate
            : pet.lastDewormingDate,
        nextDewormingDate: locks.dewormingByVet
            ? existing.nextDewormingDate
            : pet.nextDewormingDate,
        dewormingProduct: locks.dewormingByVet
            ? existing.dewormingProduct
            : pet.dewormingProduct,
        medicalHistory: mergedHistory,
        prescriptions: existing.prescriptions,
        clinicalLocks: locks,
        isPinned: existing.isPinned,
        pinnedNote: existing.pinnedNote,
        pinnedByVetCount: existing.pinnedByVetCount,
        pinnedNotes: existing.pinnedNotes,
        files: pet.files.copyWith(
          vaccineCard: locks.vaccineByVet
              ? existing.files.vaccineCard
              : pet.files.vaccineCard,
          vaccineCardLocalPath: locks.vaccineByVet
              ? existing.files.vaccineCardLocalPath
              : pet.files.vaccineCardLocalPath,
          exams: mergedExams,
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

  Future<void> toggleVetPin(
    int petId, {
    required bool isPinned,
    String pinnedNote = '',
  }) async {
    if (!_isActiveUserVet) {
      throw StateError('Solo el veterinario puede anclar pacientes en observación.');
    }
    final index = _pets.indexWhere((p) => p.id == petId);
    if (index == -1) {
      throw StateError('Mascota no encontrada');
    }
    final existing = _pets[index];
    if (existing.ownerId == _activeUserId) {
      throw StateError(
        'El anclaje "En observación" solo aplica a pacientes vinculados, no a tus propias mascotas.',
      );
    }
    final cleanedNote = isPinned ? pinnedNote.trim() : '';
    final optimistic = existing.copyWith(
      isPinned: isPinned,
      pinnedNote: cleanedNote,
    );
    _pets[index] = optimistic;
    final uid = _storageUserKey();
    await _storageService.savePets(uid, _pets);
    notifyListeners();

    if (_activeUserId.isNotEmpty) {
      final res = await _apiService.setPetPinRemote(
        petId: petId,
        isPinned: isPinned,
        note: cleanedNote,
      );
      if (res.isOk && res.data != null) {
        final idx = _pets.indexWhere((p) => p.id == petId);
        if (idx != -1) {
          _pets[idx] = _syncState.dirtyPetIds.contains(petId)
              ? _pets[idx].copyWith(
                  isPinned: res.data!.isPinned,
                  pinnedNote: res.data!.pinnedNote,
                  pinnedByVetCount: res.data!.pinnedByVetCount,
                  pinnedNotes: res.data!.pinnedNotes,
                )
              : res.data!;
          await _storageService.savePets(uid, _pets);
          notifyListeners();
        }
      } else if (res.error == ApiErrorKind.unauthorized) {
        _onUnauthorized?.call();
      } else if (res.error == ApiErrorKind.forbidden &&
          !_isAccountSuspendedError(res)) {
        _pets.removeWhere((p) => p.id == petId);
        await _storageService.savePets(uid, _pets);
        notifyListeners();
      } else if (res.isNetworkError || !res.isOk) {
        // Revierte el cambio optimista: el anclaje requiere servidor
        final idx = _pets.indexWhere((p) => p.id == petId);
        if (idx != -1) {
          _pets[idx] = _pets[idx].copyWith(
            isPinned: existing.isPinned,
            pinnedNote: existing.pinnedNote,
          );
          await _storageService.savePets(uid, _pets);
          notifyListeners();
        }
        throw StateError(
          res.isNetworkError
              ? 'Se requiere conexión con el servidor para anclar pacientes.'
              : (res.message ?? 'No se pudo actualizar el anclaje.'),
        );
      }
    }
  }

  Future<void> savePrescription({
    required int petId,
    Prescription? existing,
    required String diagnosis,
    required List<PrescriptionItem> items,
    String generalNotes = '',
  }) async {
    if (!_isActiveUserVet) {
      throw StateError('Solo el veterinario puede emitir o editar récipes.');
    }
    final index = _pets.indexWhere((p) => p.id == petId);
    if (index == -1) {
      throw StateError('Mascota no encontrada');
    }
    final currentPet = _pets[index];
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final rx = Prescription(
      id: existing?.id,
      vetId: existing?.vetId.isNotEmpty == true ? existing!.vetId : _activeUserId,
      vetName: existing?.vetName.isNotEmpty == true
          ? existing!.vetName
          : (_activeUserName.isNotEmpty ? _activeUserName : 'Veterinario'),
      clinicName: existing?.clinicName.isNotEmpty == true
          ? existing!.clinicName
          : _activeClinicName,
      diagnosis: diagnosis.trim(),
      items: List<PrescriptionItem>.from(items),
      generalNotes: generalNotes.trim(),
      createdAt: existing?.createdAt.isNotEmpty == true
          ? existing!.createdAt
          : nowIso,
      updatedAt: nowIso,
    );

    final nextList = List<Prescription>.from(currentPet.prescriptions);
    final rxIdx = nextList.indexWhere((p) => p.id == rx.id);
    if (rxIdx == -1) {
      nextList.insert(0, rx);
    } else {
      nextList[rxIdx] = rx;
    }

    final updated = currentPet.copyWith(
      prescriptions: nextList,
      clinicalUpdatedAt: nowIso,
      updatedAt: nowIso,
    );
    _pets[index] = updated;
    _syncState.dirtyPetIds.add(petId);
    await _saveLocalAndTrySync(petToSync: updated);
  }

  Future<void> togglePrescriptionItemActive({
    required int petId,
    required String prescriptionId,
    required String itemId,
    required bool isActive,
  }) async {
    if (!_isActiveUserVet) {
      throw StateError('Solo el veterinario puede modificar el estado del tratamiento.');
    }
    final index = _pets.indexWhere((p) => p.id == petId);
    if (index == -1) return;
    final currentPet = _pets[index];
    final nowIso = DateTime.now().toUtc().toIso8601String();

    final nextList = currentPet.prescriptions.map((rx) {
      if (rx.id != prescriptionId) return rx;
      return rx.copyWith(
        items: rx.items
            .map((it) => it.id == itemId ? it.copyWith(isActive: isActive) : it)
            .toList(),
        updatedAt: nowIso,
      );
    }).toList();

    final updated = currentPet.copyWith(
      prescriptions: nextList,
      clinicalUpdatedAt: nowIso,
      updatedAt: nowIso,
    );
    _pets[index] = updated;
    _syncState.dirtyPetIds.add(petId);
    await _saveLocalAndTrySync(petToSync: updated);
  }

  Future<void> deletePrescription({
    required int petId,
    required String prescriptionId,
  }) async {
    if (!_isActiveUserVet) {
      throw StateError('Solo el veterinario puede eliminar récipes.');
    }
    final index = _pets.indexWhere((p) => p.id == petId);
    if (index == -1) return;
    final currentPet = _pets[index];
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextList = currentPet.prescriptions
        .where((rx) => rx.id != prescriptionId)
        .toList();

    final updated = currentPet.copyWith(
      prescriptions: nextList,
      clinicalUpdatedAt: nowIso,
      updatedAt: nowIso,
    );
    _pets[index] = updated;
    _syncState.dirtyPetIds.add(petId);
    await _saveLocalAndTrySync(petToSync: updated);
  }

  Future<void> refreshMessagesForPet(int petId) async {
    if (_activeUserId.isEmpty) return;
    final res = await _apiService.fetchPetMessagesRemote(petId);
    if (res.error == ApiErrorKind.unauthorized) {
      _onUnauthorized?.call();
      return;
    }
    if (res.isOk && res.data != null) {
      _messages.removeWhere((m) => m.petId == petId);
      _messages.addAll(res.data!);
      _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      await _storageService.saveMessages(_storageUserKey(), _messages);
      notifyListeners();
    }
  }

  Future<void> sendPetMessage({
    required int petId,
    required String body,
  }) async {
    final trimmed = body.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('El mensaje no puede estar vacío');
    }
    if (trimmed.length > 500) {
      throw ArgumentError('El mensaje excede el límite de 500 caracteres');
    }

    if (_activeUserId.isNotEmpty) {
      final res = await _apiService.sendPetMessageRemote(
        petId: petId,
        body: trimmed,
      );
      if (res.isOk && res.data != null) {
        final sent = res.data!;
        _messages.removeWhere((m) => m.id == sent.id);
        _messages.add(sent);
        _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
        await _storageService.saveMessages(_storageUserKey(), _messages);
        notifyListeners();
        return;
      }
      if (res.error == ApiErrorKind.unauthorized) {
        _onUnauthorized?.call();
        throw StateError('Sesión expirada. Inicia sesión nuevamente.');
      }
      if (res.isNetworkError) {
        throw StateError('Se requiere conexión con el servidor para enviar avisos.');
      }
      throw StateError(res.message ?? 'No se pudo enviar el aviso.');
    }

    // Fallback offline demo mode when no user token is bound
    final localMsg = PetMessage(
      id: 'local_msg_${Pet.generateSecureId()}',
      petId: petId,
      senderId: _storageUserKey(),
      senderName: _activeUserName.isNotEmpty ? _activeUserName : 'Usuario',
      senderRole: _isActiveUserVet ? 'vet' : 'owner',
      body: trimmed,
      readBy: [_storageUserKey()],
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );
    _messages.add(localMsg);
    await _storageService.saveMessages(_storageUserKey(), _messages);
    notifyListeners();
  }

  Future<void> markPetMessagesRead(int petId) async {
    if (_activeUserId.isEmpty) return;
    var changed = false;
    _messages = _messages.map((m) {
      if (m.petId == petId && !m.readBy.contains(_activeUserId)) {
        changed = true;
        return m.copyWith(readBy: [...m.readBy, _activeUserId]);
      }
      return m;
    }).toList();

    if (changed) {
      await _storageService.saveMessages(_storageUserKey(), _messages);
      notifyListeners();
    }

    final res = await _apiService.markPetMessagesReadRemote(petId);
    if (res.error == ApiErrorKind.unauthorized) {
      _onUnauthorized?.call();
    }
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
    _messages.removeWhere((m) => m.petId == id);

    final uid = _storageUserKey();
    await _storageService.savePets(uid, _pets);
    await _storageService.saveSyncState(uid, _syncState);
    await _storageService.saveMessages(uid, _messages);

    if (_activeUserId.isNotEmpty) {
      final res = await _apiService.deletePetRemote(id);
      if (res.isOk ||
          res.error == ApiErrorKind.notFound ||
          res.error == ApiErrorKind.forbidden) {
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
      } else if (res.error == ApiErrorKind.forbidden &&
          !_isAccountSuspendedError(res) &&
          _isActiveUserVet &&
          petToSync.ownerId.isNotEmpty &&
          petToSync.ownerId != _activeUserId) {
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
      _stopMessagePolling();
      _pets = [];
      _syncState = SyncState();
      _pushInbox = [];
      _latestTriggered = [];
      _messages = [];
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopMessagePolling();
    super.dispose();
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
