import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/services/media_storage_service.dart';

class SyncState {
  final Set<int> dirtyPetIds;
  final Set<int> deletedPetIds;
  final String lastSyncAt;

  SyncState({
    Set<int>? dirtyPetIds,
    Set<int>? deletedPetIds,
    this.lastSyncAt = '',
  })  : dirtyPetIds = dirtyPetIds ?? <int>{},
        deletedPetIds = deletedPetIds ?? <int>{};

  factory SyncState.fromJson(Map<String, dynamic> json) {
    return SyncState(
      dirtyPetIds: (json['dirtyPetIds'] as List<dynamic>? ?? [])
          .map((e) => (e as num).toInt())
          .toSet(),
      deletedPetIds: (json['deletedPetIds'] as List<dynamic>? ?? [])
          .map((e) => (e as num).toInt())
          .toSet(),
      lastSyncAt: json['lastSyncAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'dirtyPetIds': dirtyPetIds.toList(),
        'deletedPetIds': deletedPetIds.toList(),
        'lastSyncAt': lastSyncAt,
      };
}

class StorageService {
  static const String _legacyPetsKey = 'allPetsData';

  final Future<Directory> Function()? _baseDirProvider;
  final MediaStorageService _mediaStorage;
  Directory? _cachedFallbackDir;

  bool get _isFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  StorageService({
    Future<Directory> Function()? baseDirProvider,
    MediaStorageService? mediaStorage,
  })  : _baseDirProvider = baseDirProvider,
        _mediaStorage = mediaStorage ??
            MediaStorageService(baseDirProvider: baseDirProvider);

  Future<Directory> _resolveAppDir() async {
    Directory base;
    if (_baseDirProvider != null) {
      base = await _baseDirProvider();
    } else {
      try {
        base = await getApplicationSupportDirectory();
      } on MissingPluginException {
        _cachedFallbackDir ??=
            Directory.systemTemp.createTempSync('ficha_pet_store_');
        base = _cachedFallbackDir!;
      }
    }
    final dir = Directory('${base.path}/ficha_pet');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  String _safeUserId(String userId) {
    final clean = userId.trim();
    if (clean.isEmpty) return 'guest';
    return clean.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  }

  Future<File> _petsFile(String userId) async {
    final dir = await _resolveAppDir();
    return File('${dir.path}/pets_${_safeUserId(userId)}.json');
  }

  Future<File> _syncFile(String userId) async {
    final dir = await _resolveAppDir();
    return File('${dir.path}/sync_${_safeUserId(userId)}.json');
  }

  Future<File> _messagesFile(String userId) async {
    final dir = await _resolveAppDir();
    return File('${dir.path}/messages_${_safeUserId(userId)}.json');
  }

  Future<void> _migrateLegacyIfNeeded(String userId) async {
    if (userId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final legacyRaw = prefs.getString(_legacyPetsKey);
    if (legacyRaw == null || legacyRaw.isEmpty) return;

    try {
      final decoded = json.decode(legacyRaw) as Map<String, dynamic>;
      final list = (decoded['allPets'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(Pet.fromJson)
          .toList();

      final userPets = list
          .where((p) => p.ownerId == userId || p.linkedVetIds.contains(userId))
          .toList();
      final remaining = list
          .where((p) => p.ownerId != userId && !p.linkedVetIds.contains(userId))
          .toList();

      if (userPets.isNotEmpty) {
        for (final pet in userPets) {
          await _materializePetMedia(userId, pet);
        }
        await savePets(userId, userPets);
      }

      if (remaining.isEmpty) {
        await prefs.remove(_legacyPetsKey);
      } else {
        await prefs.setString(
          _legacyPetsKey,
          json.encode({'allPets': remaining.map((p) => p.toJson()).toList()}),
        );
      }
    } catch (_) {}
  }

  Future<void> _materializePetMedia(String userId, Pet pet) async {
    if (pet.files.petImageLocalPath.isEmpty &&
        pet.files.petImage.startsWith('data:')) {
      final local = await _mediaStorage.materializeFromDataUri(
        userId: userId,
        dataUri: pet.files.petImage,
      );
      if (local != null) {
        pet.files.petImageLocalPath = local;
        pet.files.petImage = '';
      }
    }
    if (pet.files.vaccineCardLocalPath.isEmpty &&
        pet.files.vaccineCard.startsWith('data:')) {
      final local = await _mediaStorage.materializeFromDataUri(
        userId: userId,
        dataUri: pet.files.vaccineCard,
      );
      if (local != null) {
        pet.files.vaccineCardLocalPath = local;
        pet.files.vaccineCard = '';
      }
    }
    for (final exam in pet.files.exams) {
      if (exam.localPath.isEmpty && exam.data.startsWith('data:')) {
        final local = await _mediaStorage.materializeFromDataUri(
          userId: userId,
          dataUri: exam.data,
        );
        if (local != null) {
          exam.localPath = local;
          exam.data = '';
        }
      }
    }
  }

  Future<List<Pet>> loadPets(String userId) async {
    try {
      await _migrateLegacyIfNeeded(userId);
      final file = await _petsFile(userId);
      if (!file.existsSync()) return [];
      final raw =
          _isFlutterTest ? file.readAsStringSync() : await file.readAsString();
      if (raw.trim().isEmpty) return [];
      final map = json.decode(raw) as Map<String, dynamic>;
      final list = map['allPets'] as List<dynamic>? ?? [];
      return list.whereType<Map<String, dynamic>>().map(Pet.fromJson).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> savePets(String userId, List<Pet> pets) async {
    for (final pet in pets) {
      await _materializePetMedia(userId, pet);
    }
    final file = await _petsFile(userId);
    final payload = json.encode({
      'allPets': pets.map((pet) => pet.toJson()).toList(),
    });
    if (_isFlutterTest) {
      file.writeAsStringSync(payload, flush: true);
    } else {
      await file.writeAsString(payload, flush: true);
    }
  }

  Future<SyncState> loadSyncState(String userId) async {
    try {
      final file = await _syncFile(userId);
      if (!file.existsSync()) return SyncState();
      final raw =
          _isFlutterTest ? file.readAsStringSync() : await file.readAsString();
      if (raw.trim().isEmpty) return SyncState();
      return SyncState.fromJson(json.decode(raw) as Map<String, dynamic>);
    } catch (_) {
      return SyncState();
    }
  }

  Future<void> saveSyncState(String userId, SyncState state) async {
    final file = await _syncFile(userId);
    final payload = json.encode(state.toJson());
    if (_isFlutterTest) {
      file.writeAsStringSync(payload, flush: true);
    } else {
      await file.writeAsString(payload, flush: true);
    }
  }

  Future<List<PetMessage>> loadMessages(String userId) async {
    try {
      final file = await _messagesFile(userId);
      if (!file.existsSync()) return [];
      final raw =
          _isFlutterTest ? file.readAsStringSync() : await file.readAsString();
      if (raw.trim().isEmpty) return [];
      final decoded = json.decode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(PetMessage.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveMessages(String userId, List<PetMessage> messages) async {
    final file = await _messagesFile(userId);
    final payload = json.encode(messages.map((m) => m.toJson()).toList());
    if (_isFlutterTest) {
      file.writeAsStringSync(payload, flush: true);
    } else {
      await file.writeAsString(payload, flush: true);
    }
  }

  Future<void> deleteUserData(String userId) async {
    final pFile = await _petsFile(userId);
    if (pFile.existsSync()) {
      if (_isFlutterTest) {
        pFile.deleteSync();
      } else {
        await pFile.delete();
      }
    }
    final sFile = await _syncFile(userId);
    if (sFile.existsSync()) {
      if (_isFlutterTest) {
        sFile.deleteSync();
      } else {
        await sFile.delete();
      }
    }
    final mFile = await _messagesFile(userId);
    if (mFile.existsSync()) {
      if (_isFlutterTest) {
        mFile.deleteSync();
      } else {
        await mFile.delete();
      }
    }
    await _mediaStorage.deleteUserMedia(userId);
  }
}
