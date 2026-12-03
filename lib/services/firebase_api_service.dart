import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import 'package:ficha_pet/firebase_options.dart';
import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/models/support_ticket.dart';
import 'package:ficha_pet/models/user.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/firestore_mapper.dart';

class _AccountSuspendedException implements Exception {
  const _AccountSuspendedException();
}

class FirebaseApiService extends ApiService {
  final FirebaseAuth _auth;
  final FirebaseFirestore _firestore;
  bool _googleInitialized = false;

  FirebaseApiService({
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
    super.sessionStorage,
  })  : _auth = auth ?? FirebaseAuth.instance,
        _firestore = firestore ?? FirebaseFirestore.instance;

  @override
  bool get isFirebaseBackend => true;

  @override
  bool get supportsPasswordReset => true;

  @override
  bool get supportsSocialAuth => true;

  String? get _uid => _auth.currentUser?.uid;

  DocumentReference<Map<String, dynamic>> _userRef(String uid) =>
      _firestore.collection('users').doc(uid);

  DocumentReference<Map<String, dynamic>> _petRef(int petId) =>
      _firestore.collection('pets').doc('$petId');

  DocumentReference<Map<String, dynamic>> _shareRef(String shareCode) =>
      _firestore.collection('share_codes').doc(shareCode.trim().toUpperCase());

  String _nowIso() => DateTime.now().toUtc().toIso8601String();

  ApiResult<T> _failFirebase<T>(Object e) {
    if (e is _AccountSuspendedException) {
      return const ApiResult.fail(
        ApiErrorKind.accountSuspended,
        'Cuenta suspendida por administración',
      );
    }
    if (e is FirebaseAuthException) {
      final mapped = FirestoreMapper.mapFirebaseError(e.code, e.message);
      return ApiResult.fail(mapped.kind, mapped.message);
    }
    if (e is FirebaseException) {
      final mapped = FirestoreMapper.mapFirebaseError(e.code, e.message);
      return ApiResult.fail(mapped.kind, mapped.message);
    }
    debugPrint('Firebase unexpected error: $e');
    return const ApiResult.fail(
      ApiErrorKind.serverError,
      'Ocurrió un error al comunicarse con Firebase',
    );
  }

  Future<AppUser?> _loadUserDoc(String uid) async {
    final snap = await _userRef(uid).get();
    final data = snap.data();
    if (!snap.exists || data == null) return null;
    if (data['isSuspended'] == true) {
      throw const _AccountSuspendedException();
    }
    return AppUser.fromJson({...data, 'id': uid});
  }

  @override
  Future<String?> getToken() async {
    final uid = _uid;
    if (uid != null && uid.isNotEmpty) return uid;
    return super.getToken();
  }

  @override
  Future<bool> checkServerHealth() async {
    try {
      return _auth.app.name.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> logoutRemote() async {
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS)) {
      try {
        await _ensureGoogleInitialized();
        await GoogleSignIn.instance.signOut();
      } catch (_) {}
    }
    await _auth.signOut();
    await setToken(null);
  }

  Future<void> _ensureGoogleInitialized() async {
    if (kIsWeb || _googleInitialized) return;
    final isAppleMobile = defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS;
    await GoogleSignIn.instance.initialize(
      clientId: isAppleMobile ? DefaultFirebaseOptions.iosGoogleClientId : null,
      serverClientId: DefaultFirebaseOptions.googleServerClientId,
    );
    _googleInitialized = true;
  }

  Future<ApiResult<SocialAuthOutcome>> _resolvePostSocialSignIn({
    required User user,
    required String provider,
    String fallbackDisplayName = '',
  }) async {
    final tombstoneSnap =
        await _firestore.collection('account_tombstones').doc(user.uid).get();
    if (tombstoneSnap.exists) {
      await logoutRemote();
      return const ApiResult.fail(
        ApiErrorKind.forbidden,
        'Esta cuenta fue eliminada permanentemente. Registra una cuenta nueva.',
      );
    }

    final docSnap = await _userRef(user.uid).get();
    final data = docSnap.data();
    if (docSnap.exists && data != null) {
      if (data['isSuspended'] == true) {
        await logoutRemote();
        return const ApiResult.fail(
          ApiErrorKind.accountSuspended,
          'Cuenta suspendida por administración',
        );
      }
      await setToken(user.uid);
      return ApiResult.ok(
        SocialAuthOutcome(
          authenticated: AuthPayload(
            token: user.uid,
            user: AppUser.fromJson({...data, 'id': user.uid}),
          ),
        ),
      );
    }

    final resolvedName = fallbackDisplayName.trim().isNotEmpty
        ? fallbackDisplayName.trim()
        : (user.displayName ?? '').trim();
    return ApiResult.ok(
      SocialAuthOutcome(
        pendingProfile: SocialPendingProfile(
          uid: user.uid,
          email: (user.email ?? '').trim().toLowerCase(),
          displayName: resolvedName,
          provider: provider,
        ),
      ),
    );
  }

  @override
  Future<ApiResult<SocialAuthOutcome>> signInWithGoogleRemote() async {
    try {
      final UserCredential cred;
      if (kIsWeb) {
        cred = await _auth.signInWithPopup(GoogleAuthProvider());
      } else {
        await _ensureGoogleInitialized();
        final account = await GoogleSignIn.instance.authenticate();
        final googleAuth = account.authentication;
        if (googleAuth.idToken == null || googleAuth.idToken!.isEmpty) {
          return const ApiResult.fail(
            ApiErrorKind.unauthorized,
            'No se recibió el token de Google',
          );
        }
        final credential = GoogleAuthProvider.credential(
          idToken: googleAuth.idToken,
        );
        cred = await _auth.signInWithCredential(credential);
      }

      final user = cred.user;
      if (user == null) {
        return const ApiResult.fail(
          ApiErrorKind.unauthorized,
          'No se pudo iniciar sesión con Google',
        );
      }
      return await _resolvePostSocialSignIn(
        user: user,
        provider: 'google',
      );
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        return const ApiResult.fail(
          ApiErrorKind.validationError,
          'Inicio con Google cancelado',
        );
      }
      debugPrint('Google Sign-In error (${e.code}): ${e.description}');
      return const ApiResult.fail(
        ApiErrorKind.unauthorized,
        'No se pudo iniciar sesión con Google',
      );
    } catch (e) {
      return _failFirebase<SocialAuthOutcome>(e);
    }
  }

  @override
  Future<ApiResult<SocialAuthOutcome>> signInWithAppleRemote() async {
    try {
      final rawNonce = FirestoreMapper.generateRawNonce();
      final hashedNonce = FirestoreMapper.sha256Hex(rawNonce);

      final appleCred = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: hashedNonce,
      );

      final idToken = appleCred.identityToken;
      if (idToken == null || idToken.isEmpty) {
        return const ApiResult.fail(
          ApiErrorKind.unauthorized,
          'Apple no devolvió un token válido',
        );
      }

      final credential = OAuthProvider('apple.com').credential(
        idToken: idToken,
        rawNonce: rawNonce,
        accessToken: appleCred.authorizationCode,
      );
      final cred = await _auth.signInWithCredential(credential);
      final user = cred.user;
      if (user == null) {
        return const ApiResult.fail(
          ApiErrorKind.unauthorized,
          'No se pudo iniciar sesión con Apple',
        );
      }

      final fullName = [
        appleCred.givenName ?? '',
        appleCred.familyName ?? '',
      ].where((s) => s.trim().isNotEmpty).join(' ').trim();
      if (fullName.isNotEmpty && (user.displayName ?? '').trim().isEmpty) {
        try {
          await user.updateDisplayName(fullName);
        } catch (_) {}
      }

      return await _resolvePostSocialSignIn(
        user: user,
        provider: 'apple',
        fallbackDisplayName: fullName,
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) {
        return const ApiResult.fail(
          ApiErrorKind.validationError,
          'Inicio con Apple cancelado',
        );
      }
      debugPrint('Apple Sign-In error (${e.code}): ${e.message}');
      return const ApiResult.fail(
        ApiErrorKind.unauthorized,
        'No se pudo iniciar sesión con Apple',
      );
    } catch (e) {
      return _failFirebase<SocialAuthOutcome>(e);
    }
  }

  @override
  Future<ApiResult<AuthPayload>> completeSocialProfileRemote({
    required String name,
    required String role,
    String phone = '',
    String clinicName = '',
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      return const ApiResult.fail(
        ApiErrorKind.unauthorized,
        'Tu sesión expiró. Vuelve a intentarlo.',
      );
    }
    try {
      final rawName = name.trim();
      final cleanName = rawName.length > 120 ? rawName.substring(0, 120) : rawName;
      if (cleanName.length < 2) {
        return const ApiResult.fail(
          ApiErrorKind.validationError,
          'Ingresa tu nombre completo',
        );
      }
      final cleanRole = role == 'vet' ? 'vet' : 'owner';
      final rawClinic = cleanRole == 'vet' ? clinicName.trim() : '';
      final cleanClinic =
          rawClinic.length > 120 ? rawClinic.substring(0, 120) : rawClinic;
      final rawPhone = phone.trim();
      final cleanPhone =
          rawPhone.length > 40 ? rawPhone.substring(0, 40) : rawPhone;
      final cleanEmail = (user.email ?? '').trim().toLowerCase();
      final nowIso = _nowIso();
      final userDoc = <String, dynamic>{
        'id': user.uid,
        'name': cleanName,
        'email': cleanEmail.length > 200
            ? cleanEmail.substring(0, 200)
            : cleanEmail,
        'phone': cleanPhone,
        'role': cleanRole,
        'clinicName': cleanClinic,
        'avatarBase64': '',
        'themeSeedIndex': 0,
        'themeMode': 'light',
        'pushEnabled': true,
        'advanceDays': 14,
        'isSuspended': false,
        'createdAt': nowIso,
        'updatedAt': nowIso,
      };
      await _userRef(user.uid).set(userDoc);
      try {
        await user.updateDisplayName(cleanName);
      } catch (_) {}
      await setToken(user.uid);
      return ApiResult.ok(
        AuthPayload(
          token: user.uid,
          user: AppUser.fromJson(userDoc),
        ),
      );
    } catch (e) {
      return _failFirebase<AuthPayload>(e);
    }
  }

  @override
  Future<ApiResult<bool>> sendPasswordResetEmailRemote(String email) async {
    try {
      final clean = email.trim().toLowerCase();
      if (clean.isEmpty || !clean.contains('@')) {
        return const ApiResult.fail(
          ApiErrorKind.validationError,
          'Ingresa un correo válido',
        );
      }
      await _auth.sendPasswordResetEmail(email: clean);
      return const ApiResult.ok(true);
    } catch (e) {
      return _failFirebase<bool>(e);
    }
  }

  @override
  Future<ApiResult<AppUser?>> restoreSessionUserRemote() async {
    final firebaseUser = _auth.currentUser;
    if (firebaseUser == null) return const ApiResult.ok(null);
    try {
      final docSnap = await _userRef(firebaseUser.uid).get();
      final data = docSnap.data();
      if (!docSnap.exists || data == null) {
        return const ApiResult.ok(null);
      }
      if (data['isSuspended'] == true) {
        await _auth.signOut();
        return const ApiResult.fail(
          ApiErrorKind.accountSuspended,
          'Cuenta suspendida por administración',
        );
      }
      await setToken(firebaseUser.uid);
      return ApiResult.ok(AppUser.fromJson({...data, 'id': firebaseUser.uid}));
    } catch (e) {
      return _failFirebase<AppUser?>(e);
    }
  }

  @override
  Future<ApiResult<AuthPayload>> registerRemote({
    required String name,
    required String email,
    required String password,
    String phone = '',
    String role = 'owner',
    String clinicName = '',
  }) async {
    UserCredential? cred;
    try {
      final cleanEmail = email.trim().toLowerCase();
      final cleanName = name.trim();
      final cleanRole = role == 'vet' ? 'vet' : 'owner';
      final cleanClinic = cleanRole == 'vet' ? clinicName.trim() : '';

      cred = await _auth.createUserWithEmailAndPassword(
        email: cleanEmail,
        password: password,
      );
      final user = cred.user;
      if (user == null) {
        return const ApiResult.fail(
          ApiErrorKind.serverError,
          'No se pudo inicializar el usuario en Firebase',
        );
      }

      await user.updateDisplayName(cleanName);
      final nowIso = _nowIso();
      final userDoc = <String, dynamic>{
        'id': user.uid,
        'name': cleanName,
        'email': cleanEmail,
        'phone': phone.trim(),
        'role': cleanRole,
        'clinicName': cleanClinic,
        'avatarBase64': '',
        'themeSeedIndex': 0,
        'themeMode': 'light',
        'pushEnabled': true,
        'advanceDays': 14,
        'isSuspended': false,
        'createdAt': nowIso,
        'updatedAt': nowIso,
      };
      await _userRef(user.uid).set(userDoc);
      await setToken(user.uid);

      return ApiResult.ok(
        AuthPayload(
          token: user.uid,
          user: AppUser.fromJson(userDoc),
        ),
      );
    } catch (e) {
      if (cred?.user != null) {
        try {
          await cred!.user!.delete();
        } catch (_) {}
      }
      return _failFirebase<AuthPayload>(e);
    }
  }

  @override
  Future<ApiResult<AuthPayload>> loginRemote({
    required String email,
    required String password,
  }) async {
    try {
      final cleanEmail = email.trim().toLowerCase();
      final cred = await _auth.signInWithEmailAndPassword(
        email: cleanEmail,
        password: password,
      );
      final user = cred.user;
      if (user == null) {
        return const ApiResult.fail(
          ApiErrorKind.unauthorized,
          'No se pudo iniciar sesión',
        );
      }

      final docSnap = await _userRef(user.uid).get();
      Map<String, dynamic>? data = docSnap.data();

      if (!docSnap.exists || data == null) {
        final rawLocalPart = cleanEmail.split('@').first.trim();
        final safeFallbackName = (user.displayName != null &&
                user.displayName!.trim().length >= 2)
            ? user.displayName!.trim()
            : (rawLocalPart.length >= 2 ? rawLocalPart : 'Usuario $rawLocalPart');
        final nowIso = _nowIso();
        data = <String, dynamic>{
          'id': user.uid,
          'name': safeFallbackName,
          'email': cleanEmail,
          'phone': '',
          'role': 'owner',
          'clinicName': '',
          'avatarBase64': '',
          'themeSeedIndex': 0,
          'themeMode': 'light',
          'pushEnabled': true,
          'advanceDays': 14,
          'isSuspended': false,
          'createdAt': nowIso,
          'updatedAt': nowIso,
        };
        await _userRef(user.uid).set(data);
      }

      if (data['isSuspended'] == true) {
        await _auth.signOut();
        return const ApiResult.fail(
          ApiErrorKind.accountSuspended,
          'Cuenta suspendida por administración',
        );
      }

      await setToken(user.uid);
      return ApiResult.ok(
        AuthPayload(
          token: user.uid,
          user: AppUser.fromJson({...data, 'id': user.uid}),
        ),
      );
    } catch (e) {
      return _failFirebase<AuthPayload>(e);
    }
  }

  @override
  Future<ApiResult<AppUser>> updateProfileRemote(AppUser user) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final compactedAvatar = user.avatarBase64.isNotEmpty
          ? FirestoreMapper.compactDataUriForFirestore(
              user.avatarBase64,
              maxBinaryBytes: FirestoreMapper.maxInlineImageBytes,
              maxDimension: 512,
            )
          : '';
      final safeName = user.name.trim().length >= 2 ? user.name.trim() : 'Usuario';
      final nowIso = _nowIso();

      await _userRef(uid).update({
        'name': safeName,
        'phone': user.phone.trim(),
        'clinicName': user.isVet ? user.clinicName.trim() : '',
        'avatarBase64': compactedAvatar,
        'themeSeedIndex': user.themeSeedIndex.clamp(0, 20),
        'themeMode': ['light', 'dark', 'system'].contains(user.themeMode)
            ? user.themeMode
            : 'light',
        'pushEnabled': user.pushEnabled,
        'advanceDays': user.advanceDays.clamp(1, 90),
        'updatedAt': nowIso,
      });

      final updated = await _loadUserDoc(uid);
      if (updated == null) {
        return const ApiResult.fail(ApiErrorKind.notFound, 'Perfil no encontrado');
      }
      return ApiResult.ok(updated);
    } catch (e) {
      return _failFirebase<AppUser>(e);
    }
  }

  Future<void> _bestEffortDeleteSubcollection(
    CollectionReference<Map<String, dynamic>> col,
  ) async {
    try {
      final snap = await col.get();
      for (final doc in snap.docs) {
        try {
          await doc.reference.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  @override
  Future<ApiResult<bool>> deleteAccountRemote() async {
    final firebaseUser = _auth.currentUser;
    if (firebaseUser == null) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    final lastSignIn = firebaseUser.metadata.lastSignInTime;
    if (lastSignIn == null ||
        DateTime.now().toUtc().difference(lastSignIn.toUtc()) >
            const Duration(minutes: 4)) {
      return const ApiResult.fail(
        ApiErrorKind.unauthorized,
        'Por seguridad, vuelve a iniciar sesión para eliminar tu cuenta',
      );
    }

    final uid = firebaseUser.uid;
    try {
      // 1. Validar que la cuenta esté activa (no suspendida) antes de eliminar
      final current = await _loadUserDoc(uid);
      if (current == null) {
        return const ApiResult.fail(ApiErrorKind.notFound, 'Perfil no encontrado');
      }

      // 2. Eliminar mascotas propias y subcolecciones accesibles
      final ownedPetsSnap = await _firestore
          .collection('pets')
          .where('ownerId', isEqualTo: uid)
          .get();
      for (final petDoc in ownedPetsSnap.docs) {
        final data = petDoc.data();
        final shareCode = data['shareCode']?.toString() ?? '';
        await _bestEffortDeleteSubcollection(petDoc.reference.collection('exams'));
        await _bestEffortDeleteSubcollection(petDoc.reference.collection('vet_pins'));
        await _bestEffortDeleteSubcollection(petDoc.reference.collection('messages'));
        if (shareCode.isNotEmpty) {
          try {
            await _shareRef(shareCode).delete();
          } catch (_) {}
        }
        await petDoc.reference.delete();
      }

      // 3. Desvincular si era veterinario vinculado en pacientes de otros dueños
      final linkedPetsSnap = await _firestore
          .collection('pets')
          .where('linkedVetIds', arrayContains: uid)
          .get();
      for (final petDoc in linkedPetsSnap.docs) {
        try {
          await petDoc.reference.collection('vet_pins').doc(uid).delete();
        } catch (_) {}
        await petDoc.reference.update({
          'linkedVetIds': FieldValue.arrayRemove([uid]),
          'updatedAt': _nowIso(),
        });
      }

      // 4. Registrar tombstone atómico + eliminar users/{uid} (evita recreación/escalada)
      final tombstoneRef =
          _firestore.collection('account_tombstones').doc(uid);
      final batch = _firestore.batch();
      batch.set(tombstoneRef, {'deletedAt': _nowIso()});
      batch.delete(_userRef(uid));
      await batch.commit();

      // 5. Eliminar usuario en Firebase Auth
      await firebaseUser.delete();
      await setToken(null);
      return const ApiResult.ok(true);
    } catch (e) {
      return _failFirebase<bool>(e);
    }
  }

  Future<Pet> _hydratePetDoc(
    DocumentSnapshot<Map<String, dynamic>> petSnap, {
    required String viewerId,
    required bool viewerIsVet,
    bool fetchExams = true,
  }) async {
    final data = petSnap.data() ?? <String, dynamic>{};
    final examDocs = fetchExams
        ? (await petSnap.reference.collection('exams').get())
            .docs
            .map((d) => d.data())
            .toList()
        : const <Map<String, dynamic>>[];
    final pinsSnap = await petSnap.reference.collection('vet_pins').get();
    return FirestoreMapper.mergePetFromFirestore(
      petDoc: data,
      examDocs: examDocs,
      vetPins: pinsSnap.docs.map((d) => d.data()).toList(),
      viewerUserId: viewerId,
      viewerIsVet: viewerIsVet,
    );
  }

  Future<List<DocumentSnapshot<Map<String, dynamic>>>> _fetchAccessiblePetSnaps(
    String uid,
    bool isVet,
  ) async {
    final byId = <String, DocumentSnapshot<Map<String, dynamic>>>{};
    final ownedSnap = await _firestore
        .collection('pets')
        .where('ownerId', isEqualTo: uid)
        .get();
    for (final doc in ownedSnap.docs) {
      byId[doc.id] = doc;
    }

    if (isVet) {
      final linkedSnap = await _firestore
          .collection('pets')
          .where('linkedVetIds', arrayContains: uid)
          .get();
      for (final doc in linkedSnap.docs) {
        byId[doc.id] = doc;
      }
    }
    return byId.values.toList();
  }

  @override
  Future<ApiResult<List<Pet>>> fetchPetsRemote() async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final user = await _loadUserDoc(uid);
      if (user == null) {
        return const ApiResult.fail(ApiErrorKind.unauthorized, 'Perfil no encontrado');
      }
      final snaps = await _fetchAccessiblePetSnaps(uid, user.isVet);
      final pets = await Future.wait(
        snaps.map((s) => _hydratePetDoc(s, viewerId: uid, viewerIsVet: user.isVet)),
      );
      return ApiResult.ok(pets);
    } catch (e) {
      return _failFirebase<List<Pet>>(e);
    }
  }

  @override
  Future<ApiResult<DeltaSyncPayload>> syncDeltaRemote({
    required List<int> deletedIds,
    String? since,
  }) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final user = await _loadUserDoc(uid);
      if (user == null) {
        return const ApiResult.fail(ApiErrorKind.unauthorized, 'Perfil no encontrado');
      }
      for (final id in deletedIds) {
        await deletePetRemote(id);
      }

      final snaps = await _fetchAccessiblePetSnaps(uid, user.isVet);
      final pets = <Pet>[];
      final activeIds = <int>[];
      final messages = <PetMessage>[];

      for (final snap in snaps) {
        final data = snap.data() ?? const <String, dynamic>{};
        final remoteUpdated = data['updatedAt']?.toString() ?? '';
        final changedSinceLast = since == null ||
            since.isEmpty ||
            remoteUpdated.isEmpty ||
            remoteUpdated.compareTo(since) > 0;

        final pet = await _hydratePetDoc(
          snap,
          viewerId: uid,
          viewerIsVet: user.isVet,
          fetchExams: changedSinceLast,
        );
        pets.add(pet);
        if (pet.id != null) activeIds.add(pet.id!);

        final msgCol = snap.reference.collection('messages');
        final Query<Map<String, dynamic>> msgQuery =
            (since != null && since.isNotEmpty)
                ? msgCol.where('createdAt', isGreaterThan: since).orderBy('createdAt')
                : msgCol.orderBy('createdAt');
        final msgSnap = await msgQuery.get();
        for (final m in msgSnap.docs) {
          messages.add(PetMessage.fromJson(m.data()));
        }
      }

      return ApiResult.ok(
        DeltaSyncPayload(
          pets: pets,
          deletedIds: deletedIds,
          activePetIds: activeIds,
          messages: messages,
          serverTime: _nowIso(),
        ),
      );
    } catch (e) {
      return _failFirebase<DeltaSyncPayload>(e);
    }
  }

  Future<void> _syncExamsSubcollection({
    required DocumentReference<Map<String, dynamic>> petDocRef,
    required List<Map<String, dynamic>> desiredExamDocs,
    required bool canManageOwnerExams,
    required bool canManageVetExams,
  }) async {
    final existingSnap = await petDocRef.collection('exams').get();
    final existingById = {for (final d in existingSnap.docs) d.id: d};

    final desiredIds = <String>{};
    for (final ex in desiredExamDocs) {
      final rawId = ex['id']?.toString() ?? '';
      if (rawId.isEmpty) continue;
      final safeId = FirestoreMapper.sanitizeDocId(rawId);
      final role = ex['authorRole']?.toString() ?? 'owner';
      final allowed =
          (role == 'owner' && canManageOwnerExams) || (role == 'vet' && canManageVetExams);
      if (!allowed) continue;

      desiredIds.add(safeId);
      final existing = existingById[safeId];
      if (existing == null) {
        await petDocRef.collection('exams').doc(safeId).set({
          ...ex,
          'id': safeId,
        });
      } else {
        final oldData = existing.data();
        await petDocRef.collection('exams').doc(safeId).update({
          ...ex,
          'id': oldData['id'] ?? safeId,
          'authorId': oldData['authorId'] ?? ex['authorId'],
          'createdAt': oldData['createdAt'] ?? ex['createdAt'],
        });
      }
    }

    for (final entry in existingById.entries) {
      if (desiredIds.contains(entry.key)) continue;
      final role = entry.value.data()['authorRole']?.toString() ?? 'owner';
      final canDelete =
          (role == 'owner' && canManageOwnerExams) || (role == 'vet' && canManageVetExams);
      if (canDelete) {
        await entry.value.reference.delete();
      }
    }
  }

  @override
  Future<ApiResult<Pet>> upsertPetRemote(Pet pet) async {
    final uid = _uid;
    final id = pet.id;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    if (id == null) {
      return const ApiResult.fail(ApiErrorKind.validationError, 'pet.id requerido');
    }
    try {
      final user = await _loadUserDoc(uid);
      if (user == null) {
        return const ApiResult.fail(ApiErrorKind.unauthorized, 'Perfil no encontrado');
      }

      final nowIso = _nowIso();
      final docRef = _petRef(id);
      final existingSnap = await docRef.get();
      final normalizedPet = pet.copyWith(
        ownerId: pet.ownerId.isEmpty ? uid : pet.ownerId,
      );
      final bundle = FirestoreMapper.splitPetToFirestore(
        normalizedPet,
        nowIso: nowIso,
      );

      if (!existingSnap.exists || existingSnap.data() == null) {
        // Un veterinario vinculado NO debe resucitar como propia una mascota ya borrada por su dueño.
        if (pet.ownerId.isNotEmpty && pet.ownerId != uid) {
          return const ApiResult.fail(
            ApiErrorKind.forbidden,
            'La mascota ya no existe o tu acceso fue revocado',
          );
        }

        final createDoc = Map<String, dynamic>.from(bundle.petDoc);
        createDoc['ownerId'] = uid;
        createDoc['linkedVetIds'] = const <String>[];
        if (!user.isVet) {
          createDoc['prescriptions'] = const <Map<String, dynamic>>[];
          createDoc['vetMedicalHistory'] = const <Map<String, dynamic>>[];
          createDoc['vetExamsMeta'] = const <Map<String, dynamic>>[];
          createDoc['clinicalLocks'] = const ClinicalLocks().toJson();
        }

        final batch = _firestore.batch();
        batch.set(docRef, createDoc);
        batch.set(_shareRef(normalizedPet.shareCode), {
          'petId': id,
          'ownerId': uid,
          'updatedAt': nowIso,
        });
        await batch.commit();

        await _syncExamsSubcollection(
          petDocRef: docRef,
          desiredExamDocs: bundle.examDocs,
          canManageOwnerExams: true,
          canManageVetExams: user.isVet,
        );
      } else {
        final existingData = existingSnap.data()!;
        final ownerId = existingData['ownerId']?.toString() ?? '';
        final oldShareCode =
            (existingData['shareCode']?.toString() ?? '').trim().toUpperCase();
        final candidateShareCode = normalizedPet.shareCode.trim().toUpperCase();
        final safeNextShareCode = candidateShareCode.length >= 6
            ? candidateShareCode
            : oldShareCode;

        if (ownerId == uid && !user.isVet) {
          final safeDoc = FirestoreMapper.buildOwnerUpdateDoc(
            edited: normalizedPet,
            existingDoc: existingData,
            nowIso: nowIso,
          );
          final resolvedShare = safeDoc['shareCode']?.toString() ?? safeNextShareCode;
          final batch = _firestore.batch();
          batch.update(docRef, safeDoc);
          if (resolvedShare.isNotEmpty && resolvedShare != oldShareCode) {
            batch.set(_shareRef(resolvedShare), {
              'petId': id,
              'ownerId': uid,
              'updatedAt': nowIso,
            });
            if (oldShareCode.isNotEmpty) {
              batch.delete(_shareRef(oldShareCode));
            }
          }
          await batch.commit();

          await _syncExamsSubcollection(
            petDocRef: docRef,
            desiredExamDocs: bundle.examDocs,
            canManageOwnerExams: true,
            canManageVetExams: false,
          );
        } else if (ownerId == uid && user.isVet) {
          final existingVets =
              (existingData['linkedVetIds'] as List<dynamic>? ?? const [])
                  .map((e) => e.toString())
                  .toSet();
          final safeLinkedVets = normalizedPet.linkedVetIds
              .where((vid) => existingVets.contains(vid))
              .toList();
          final vetOwnerDoc = <String, dynamic>{
            ...bundle.petDoc,
            'id': existingData['id'] ?? id,
            'ownerId': ownerId,
            'shareCode': safeNextShareCode,
            'linkedVetIds': safeLinkedVets,
          };
          if (existingData.containsKey('lastLinkCode')) {
            vetOwnerDoc['lastLinkCode'] = existingData['lastLinkCode'];
          } else {
            vetOwnerDoc.remove('lastLinkCode');
          }

          final batch = _firestore.batch();
          batch.update(docRef, vetOwnerDoc);
          if (safeNextShareCode.isNotEmpty && safeNextShareCode != oldShareCode) {
            batch.set(_shareRef(safeNextShareCode), {
              'petId': id,
              'ownerId': uid,
              'updatedAt': nowIso,
            });
            if (oldShareCode.isNotEmpty) {
              batch.delete(_shareRef(oldShareCode));
            }
          }
          await batch.commit();

          await _syncExamsSubcollection(
            petDocRef: docRef,
            desiredExamDocs: bundle.examDocs,
            canManageOwnerExams: true,
            canManageVetExams: true,
          );
        } else {
          final patch = FirestoreMapper.buildLinkedVetPatch(
            edited: normalizedPet,
            nowIso: nowIso,
          );
          await docRef.update(patch);
          await _syncExamsSubcollection(
            petDocRef: docRef,
            desiredExamDocs: bundle.examDocs,
            canManageOwnerExams: false,
            canManageVetExams: true,
          );
        }
      }

      final fresh = await docRef.get();
      if (!fresh.exists || fresh.data() == null) {
        return const ApiResult.fail(
          ApiErrorKind.notFound,
          'La mascota fue eliminada durante la sincronización',
        );
      }
      final hydrated = await _hydratePetDoc(
        fresh,
        viewerId: uid,
        viewerIsVet: user.isVet,
      );
      return ApiResult.ok(hydrated);
    } catch (e) {
      return _failFirebase<Pet>(e);
    }
  }

  @override
  Future<ApiResult<bool>> deletePetRemote(int petId) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final docRef = _petRef(petId);
      final snap = await docRef.get();
      if (!snap.exists || snap.data() == null) {
        return const ApiResult.ok(true);
      }
      final data = snap.data()!;
      final ownerId = data['ownerId']?.toString() ?? '';

      if (ownerId == uid) {
        final shareCode = data['shareCode']?.toString() ?? '';
        await _bestEffortDeleteSubcollection(docRef.collection('exams'));
        await _bestEffortDeleteSubcollection(docRef.collection('vet_pins'));
        await _bestEffortDeleteSubcollection(docRef.collection('messages'));
        if (shareCode.isNotEmpty) {
          try {
            await _shareRef(shareCode).delete();
          } catch (_) {}
        }
        await docRef.delete();
      } else {
        try {
          await docRef.collection('vet_pins').doc(uid).delete();
        } catch (_) {}
        await docRef.update({
          'linkedVetIds': FieldValue.arrayRemove([uid]),
          'updatedAt': _nowIso(),
        });
      }
      return const ApiResult.ok(true);
    } catch (e) {
      return _failFirebase<bool>(e);
    }
  }

  @override
  Future<ApiResult<Pet>> linkPetForVetRemote({
    required String shareCode,
    int? petId,
  }) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final user = await _loadUserDoc(uid);
      if (user == null || !user.isVet) {
        return const ApiResult.fail(
          ApiErrorKind.forbidden,
          'Solo veterinarios pueden vincular pacientes por QR',
        );
      }
      final cleanCode = shareCode.trim().toUpperCase();
      final shareSnap = await _shareRef(cleanCode).get();
      final resolvedPetId = (shareSnap.data()?['petId'] as num?)?.toInt() ?? petId;
      if (resolvedPetId == null) {
        return const ApiResult.fail(
          ApiErrorKind.notFound,
          'No se encontró ninguna mascota con ese código QR',
        );
      }

      final docRef = _petRef(resolvedPetId);
      // Solo intenta añadir vínculo si aún no está vinculado; evita error con regla !(uid in resource.linkedVetIds)
      var alreadyLinked = false;
      try {
        final existing = await docRef.get();
        if (existing.exists && existing.data() != null) {
          final currentVets =
              (existing.data()!['linkedVetIds'] as List<dynamic>? ?? const [])
                  .map((e) => e.toString())
                  .toList();
          alreadyLinked =
              existing.data()!['ownerId']?.toString() == uid ||
                  currentVets.contains(uid);
        }
      } catch (_) {}

      if (!alreadyLinked) {
        await docRef.update({
          'linkedVetIds': FieldValue.arrayUnion([uid]),
          'lastLinkCode': '$uid:$cleanCode',
          'updatedAt': _nowIso(),
        });
      }

      final snap = await docRef.get();
      if (!snap.exists || snap.data() == null) {
        return const ApiResult.fail(ApiErrorKind.notFound, 'Mascota no encontrada');
      }
      final hydrated = await _hydratePetDoc(
        snap,
        viewerId: uid,
        viewerIsVet: true,
      );
      return ApiResult.ok(hydrated);
    } catch (e) {
      return _failFirebase<Pet>(e);
    }
  }

  @override
  Future<ApiResult<bool>> revokeVetRemote({
    required int petId,
    required String vetId,
  }) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      await _petRef(petId).update({
        'linkedVetIds': FieldValue.arrayRemove([vetId]),
        'updatedAt': _nowIso(),
      });
      return const ApiResult.ok(true);
    } catch (e) {
      return _failFirebase<bool>(e);
    }
  }

  @override
  Future<ApiResult<Pet>> setPetPinRemote({
    required int petId,
    required bool isPinned,
    String note = '',
  }) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final user = await _loadUserDoc(uid);
      if (user == null || !user.isVet) {
        return const ApiResult.fail(
          ApiErrorKind.forbidden,
          'Solo veterinarios pueden fijar observaciones clínicas',
        );
      }

      final docRef = _petRef(petId);
      await docRef.collection('vet_pins').doc(uid).set({
        'vetId': uid,
        'petId': petId,
        'isPinned': isPinned,
        'pinnedNote': note.trim(),
        'updatedAt': _nowIso(),
      });

      final snap = await docRef.get();
      if (!snap.exists || snap.data() == null) {
        return const ApiResult.fail(ApiErrorKind.notFound, 'Mascota no encontrada');
      }
      final hydrated = await _hydratePetDoc(
        snap,
        viewerId: uid,
        viewerIsVet: true,
      );
      return ApiResult.ok(hydrated);
    } catch (e) {
      return _failFirebase<Pet>(e);
    }
  }

  @override
  Future<ApiResult<List<PetMessage>>> fetchPetMessagesRemote(int petId) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final snap = await _petRef(petId)
          .collection('messages')
          .orderBy('createdAt')
          .get();
      return ApiResult.ok(
        snap.docs.map((d) => PetMessage.fromJson(d.data())).toList(),
      );
    } catch (e) {
      return _failFirebase<List<PetMessage>>(e);
    }
  }

  @override
  Future<ApiResult<PetMessage>> sendPetMessageRemote({
    required int petId,
    required String body,
  }) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final user = await _loadUserDoc(uid);
      if (user == null) {
        return const ApiResult.fail(ApiErrorKind.unauthorized, 'Perfil no encontrado');
      }
      final cleanBody = body.trim();
      if (cleanBody.isEmpty || cleanBody.length > 1000) {
        return const ApiResult.fail(
          ApiErrorKind.validationError,
          'El mensaje debe tener entre 1 y 1000 caracteres',
        );
      }
      final msgId = 'msg_${Pet.generateSecureId()}';
      final msg = PetMessage(
        id: msgId,
        petId: petId,
        senderId: uid,
        senderName: user.name,
        senderRole: user.isVet ? 'vet' : 'owner',
        body: cleanBody,
        readBy: [uid],
        createdAt: _nowIso(),
      );
      await _petRef(petId).collection('messages').doc(msgId).set(msg.toJson());
      return ApiResult.ok(msg);
    } catch (e) {
      return _failFirebase<PetMessage>(e);
    }
  }

  @override
  Future<ApiResult<bool>> markPetMessagesReadRemote(int petId) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final snap = await _petRef(petId).collection('messages').get();
      for (final doc in snap.docs) {
        final readBy = (doc.data()['readBy'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
        if (!readBy.contains(uid)) {
          await doc.reference.update({
            'readBy': FieldValue.arrayUnion([uid]),
          });
        }
      }
      return const ApiResult.ok(true);
    } catch (e) {
      return _failFirebase<bool>(e);
    }
  }

  @override
  Future<ApiResult<SupportTicket>> submitSupportTicketRemote({
    required String category,
    required String title,
    required String description,
    String appVersion = '2.4.0',
    String platform = '',
  }) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final user = await _loadUserDoc(uid);
      if (user == null) {
        return const ApiResult.fail(ApiErrorKind.unauthorized, 'Perfil no encontrado');
      }
      final nowIso = _nowIso();
      final ticketId = 'tkt_${Pet.generateSecureId()}';
      final ticket = SupportTicket(
        id: ticketId,
        userId: uid,
        userName: user.name,
        userRole: user.isVet ? 'vet' : 'owner',
        clinicName: user.clinicName,
        category: category,
        title: title.trim(),
        description: description.trim(),
        appVersion: appVersion,
        platform: platform,
        status: 'open',
        priority: 'normal',
        adminReply: '',
        tags: const [],
        createdAt: nowIso,
        updatedAt: nowIso,
        resolvedAt: '',
      );
      await _firestore
          .collection('support_tickets')
          .doc(ticketId)
          .set(ticket.toJson());
      return ApiResult.ok(ticket);
    } catch (e) {
      return _failFirebase<SupportTicket>(e);
    }
  }

  @override
  Future<ApiResult<List<SupportTicket>>> fetchMySupportTicketsRemote() async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final snap = await _firestore
          .collection('support_tickets')
          .where('userId', isEqualTo: uid)
          .orderBy('createdAt', descending: true)
          .get();
      return ApiResult.ok(
        snap.docs.map((d) => SupportTicket.fromJson(d.data())).toList(),
      );
    } catch (e) {
      return _failFirebase<List<SupportTicket>>(e);
    }
  }

  @override
  Future<ApiResult<bool>> sendTelemetryEventRemote({
    String level = 'error',
    required String errorType,
    required String message,
    String stackExcerpt = '',
    String route = '',
    String appVersion = '2.4.0',
    String platform = '',
  }) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) {
      return const ApiResult.fail(ApiErrorKind.unauthorized, 'Sesión expirada');
    }
    try {
      final user = await _loadUserDoc(uid);
      if (user == null) {
        return const ApiResult.fail(ApiErrorKind.unauthorized, 'Perfil no encontrado');
      }
      final eventId = 'tel_${Pet.generateSecureId()}';
      await _firestore.collection('telemetry_events').doc(eventId).set({
        'id': eventId,
        'source': 'client',
        'level': ['error', 'fatal', 'warning'].contains(level) ? level : 'error',
        'userId': uid,
        'userRole': user.isVet ? 'vet' : 'owner',
        'errorType': errorType.length > 120 ? errorType.substring(0, 120) : errorType,
        'message': message.length > 600 ? message.substring(0, 600) : message,
        'stackExcerpt':
            stackExcerpt.length > 1200 ? stackExcerpt.substring(0, 1200) : stackExcerpt,
        'route': route.length > 200 ? route.substring(0, 200) : route,
        'appVersion': appVersion.length > 40 ? appVersion.substring(0, 40) : appVersion,
        'platform': platform.length > 40 ? platform.substring(0, 40) : platform,
        'createdAt': _nowIso(),
      });
      return const ApiResult.ok(true);
    } catch (e) {
      return _failFirebase<bool>(e);
    }
  }
}
