# Ficha Pet v2.1 Mobile Production Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Endurecer Ficha Pet (backend Node/SQLite + app Flutter) con seguridad de producción, almacenamiento offline-first aislado, notificaciones locales nativas, escáner QR por cámara, proyecto iOS completo y cumplimiento de Google Play y Apple App Store.

**Architecture:** Enfoque A (Offline-First + Sync con Servidor propio): el teléfono almacena fichas aisladas por `userId` y medios comprimidos en disco con cola `dirtyPetIds`/`deletedPetIds`, y sincroniza contra un servidor Node.js 22 + SQLite (`node:sqlite` WAL) con autenticación JWT HS256, hashing `scrypt` y partición de campos dueño vs. veterinario. Las alertas usan notificaciones locales programadas respetando el límite de 64 de iOS.

**Tech Stack:** Node.js `>=22` (`node:sqlite`, `node:crypto`, `node:http`, `node:test`), Docker (`node:22-alpine`), Flutter `3.47.7` / Dart `>=3.3.0 <4.0.0`, `provider`, `flutter_secure_storage`, `path_provider`, `image`, `flutter_local_notifications`, `timezone`, `flutter_timezone`, `mobile_scanner`, `qr_flutter`, `pdf`, `printing`.

**Spec:** [docs/superpowers/specs/2026-11-30-ficha-pet-mobile-production-design.md](../specs/2026-11-30-ficha-pet-mobile-production-design.md)

## Global Constraints

- Identificador de aplicación Android/iOS: `com.fichapet.app`; alcance de v2.1: Android, iOS y `flutter test` en host (sin exigir Web/Windows).
- Versiones fijadas en `pubspec.yaml`: prohibido `any`; Dart SDK `>=3.3.0 <4.0.0`.
- Backend Node.js `>=22` en Docker (`node:22-alpine`, `USER node` no-root) usando `node:sqlite` (`DatabaseSync`, `WAL`, `foreign_keys = ON`, `busy_timeout = 5000`).
- Contraseñas mínimo `8` caracteres; servidor hashea con `crypto.scryptSync` (`N=16384, r=8, p=1, keylen=64`) + sal aleatoria de `16` bytes (`scrypt$<saltHex>$<hashHex>`) y verificación `crypto.timingSafeEqual`.
- JWT estándar HS256 con `exp` de `30` días; en `NODE_ENV=production` `JWT_SECRET` es obligatorio (`>= 32` chars); en dev se persiste secreto aleatorio en `server/data/.dev_jwt_secret` si falta env var.
- `DEV_MODE` (`kDebugMode || bool.fromEnvironment('DEV_MODE', defaultValue: false)`): en `DEV_MODE=false` exige `https://` y oculta botones Demo, mascota de ejemplo y editor de URL del servidor.
- Imágenes comprimidas a máx. `900px` (avatar) / `1200px` (carnet/exámenes), JPEG calidad `70`, tope `600 KB` binarios por archivo, máx. `10` exámenes por mascota; límite de body del servidor `15 MB`.
- Notificaciones locales a las `09:00` hora local: hitos `{30, 21, 14, 7, 3, 2, 1, 0}` dentro de `advanceDays`, y ventana rodante de máx. `10` repeticiones cada `48 h` en vencidas, manteniéndose siempre `< 64` pendientes para iOS.
- Ícono maestro App Store `1024x1024` RGB opaco (sin canal alfa) + Adaptive Icons Android `mipmap-anydpi-v26`.

## Review Focus

1. **Veterinario intentando editar campos del dueño (`PUT /api/pets/:id`):** el servidor descarta silenciosamente campos exclusivos del dueño (`ownerId`, `shareCode`, `name`, `type`, `birthday`, `gender`, `breed`, `chip`, `emergencyContact`, `files.petImage`) y conserva los valores originales del dueño (verificado en Task 2).
2. **JWT expirado (`401`) durante sincronización con cambios locales pendientes (`dirtyPetIds`):** el cliente conserva `currentUser`, mascotas locales y `dirtyPetIds` intactos y activa `needsReauth = true` sin cerrar sesión destructivamente (verificado en Task 4 y Task 5).
3. **Usuario con más de `7` mascotas con vacunas/desparasitaciones vencidas (`> 64` alertas naive):** `NotificationService` limita las notificaciones programadas al SO a `<= 60` ordenadas por urgencia para no violar el límite de 64 de iOS (verificado en Task 6).
4. **Exportación PDF offline con acentos (`ñ`, `á`) y emojis (`🐶💉`) en notas médicas:** `PDFService` usa fuentes Roboto embebidas y sanitiza glifos no soportados generando bytes PDF válidos offline sin lanzar excepciones (verificado en Task 7).
5. **Ícono de origen `assets/images/logo.png` tiene canal alfa RGBA:** el ícono generado `ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png` debe ser `1024x1024` RGB opaco (`hasAlpha == false`) para evitar rechazo de App Store Connect (verificado en Task 8).

---

### Task 1: Backend SQLite Storage, Crypto & Rate Limiter

**Files:**
- Create: `server/security.js`
- Create: `server/db.js`
- Modify: `server/schema.sql`
- Test: `server/test/security_and_db.test.js`

**Interfaces:**
- Consumes: `node:sqlite`, `node:crypto`, `node:fs`, `node:path`.
- Produces:
  - `server/security.js`: `resolveJwtSecret({ envSecret, nodeEnv, devSecretFile }) -> string`, `hashPassword(password) -> string`, `verifyPassword(password, stored) -> boolean`, `signJwt(payload, secret, ttlSeconds?) -> string`, `verifyJwt(token, secret) -> object|null`, `createRateLimiter({ windowMs, max }) -> (key) => boolean`.
  - `server/db.js`: `openDatabase(dbPath) -> DatabaseSync`, `DbStore(db)` with `createUser`, `findUserByEmail`, `findUserById`, `updateUserProfile`, `deleteUserCascade`, `listPetsForUser`, `findPetById`, `findPetByShareCode`, `upsertPetForOwner`, `updatePetClinicalForVet`, `deletePetForOwner`, `linkVetToPet`, `unlinkVetFromPet`, `syncTombstonesAndFetchSince`.

- [ ] **Step 1: Write failing tests for security primitives and SQLite store**

Create `server/test/security_and_db.test.js` testing:
1. `resolveJwtSecret` throws in `production` when missing or `< 32` chars; generates and persists 64-hex secret in dev.
2. `hashPassword` + `verifyPassword` uses `scrypt$<salt>$<hash>` with unique random salts and rejects wrong passwords (`timingSafeEqual`).
3. `signJwt` + `verifyJwt` returns payload when valid, returns `null` when tampered or expired (`exp` in past).
4. `createRateLimiter` allows `max` calls per key and blocks call `max + 1`.
5. `DbStore` on `:memory:` enforces `foreign_keys`, creates owner/vet users, isolates `listPetsForUser`, links vet by `share_code`, blocks duplicate/unknown codes, prevents pet resurrection via `deleted_pets` tombstones, and cascades user deletion.

- [ ] **Step 2: Run test to verify it fails**

Run: `node --test server/test/security_and_db.test.js`
Expected: FAIL (`Cannot find module '../security.js'`)

- [ ] **Step 3: Implement `server/security.js`, `server/db.js`, and update `server/schema.sql`**

- `server/security.js`: implement `resolveJwtSecret`, `hashPassword` (`scryptSync(..., 64, { N: 16384, r: 8, p: 1 })` + 16-byte random salt), `verifyPassword` (`timingSafeEqual`), HS256 `signJwt` (default `ttlSeconds = 30 * 24 * 60 * 60`) / `verifyJwt`, and `createRateLimiter`.
- `server/schema.sql`: update tables for SQLite/PostgreSQL compatibility adding `share_code` (`UNIQUE`), `owner_updated_at`, `clinical_updated_at`, `deleted_pets (pet_id, owner_id, deleted_at)`, and removing unused `push_dispatch_log` assumptions where appropriate or keeping schema clean.
- `server/db.js`: open `DatabaseSync(dbPath)`, execute `PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;`, run DDL, and expose parameterized prepared-statement methods in `DbStore`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `node --test server/test/security_and_db.test.js`
Expected: PASS (all tests green, 0 failures)

- [ ] **Step 5: Commit**

```bash
git add server/security.js server/db.js server/schema.sql server/test/security_and_db.test.js
git commit -m "feat(server): add SQLite WAL store, scrypt/JWT security, and rate limiter"
```

---

### Task 2: Backend Authenticated REST API, RBAC, Sync & Docker Hardening

**Files:**
- Create: `server/app.js`
- Modify: `server/server.js`
- Modify: `server/package.json`
- Modify: `server/Dockerfile`
- Modify: `server/docker-compose.yml`
- Test: `server/test/api.test.js`

**Interfaces:**
- Consumes: `server/security.js`, `server/db.js` (`DbStore`).
- Produces:
  - `server/app.js`: `createApp({ store, jwtSecret, corsOrigin, maxBodyBytes, rateLimiter }) -> http.Server`
  - Endpoints: `GET /api/health`, `POST /api/auth/register`, `POST /api/auth/login`, `GET /api/users/me`, `PUT /api/users/me`, `DELETE /api/users/me`, `GET /api/pets`, `PUT /api/pets/:id`, `DELETE /api/pets/:id`, `POST /api/pets/sync`, `POST /api/vet/link`, `DELETE /api/pets/:id/vets/:vetId`.

- [ ] **Step 1: Write failing API integration tests**

Create `server/test/api.test.js` spinning up `createApp` with in-memory `DbStore` on ephemeral port `0` (`server.listen(0, '127.0.0.1')`):
1. `GET /api/health` returns `{ status: 'ok', service: 'ficha-pet-api', version: '2.1.0' }` without `usersCount`/`petsCount`.
2. Unauthenticated `GET /api/pets`, `PUT /api/users/me`, `POST /api/vet/link` return `401`.
3. `POST /api/auth/register` rejects password `< 8` chars (`400`), rejects duplicate email (`409`), returns `201 { token, user }` for valid owner/vet; `POST /api/auth/login` verifies password and rate-limits after 20 attempts (`429`).
4. `PUT /api/users/me` ignores `role`/`id`/`email`/`passwordHash` tampering; `DELETE /api/users/me` removes account + pets (`GET /api/pets` with old token fails `401`).
5. Owner creates pet (`PUT /api/pets/:id`), links vet via `POST /api/vet/link` (`{ shareCode }`). **Review Focus #1:** linked vet sends `PUT /api/pets/:id` modifying both `vaccineType` (clinical) and `name`/`ownerId`/`shareCode`/`emergencyContact` (owner-only) -> returns `200`, updates `vaccineType`, and preserves original owner-only fields.
6. Owner deletes pet via `DELETE /api/pets/:id` -> returns `200`; subsequent `POST /api/pets/sync` returns `deletedIds` containing that `petId` and does NOT resurrect it.
7. Owner revokes vet via `DELETE /api/pets/:id/vets/:vetId` -> subsequent vet `PUT /api/pets/:id` returns `403`.
8. Oversized body `> maxBodyBytes` returns `413`; malformed JSON returns `400`; internal error never leaks stack trace.

- [ ] **Step 2: Run test to verify it fails**

Run: `node --test server/test/api.test.js`
Expected: FAIL (`Cannot find module '../app.js'`)

- [ ] **Step 3: Implement `server/app.js`, refactor `server/server.js`, and harden Docker/package files**

- `server/app.js`: implement routing, `requireAuth` Bearer JWT verification (also verifying user still exists in DB), strict `15 * 1024 * 1024` body limit (`413`), rate limiting on `/api/auth/*` and `/api/vet/link` (`windowMs: 15 * 60 * 1000, max: 20`), configurable `CORS_ORIGIN`, field-level partitioning for owner vs. linked vet (`ownerUpdatedAt` / `clinicalUpdatedAt`), and sanitized `500` responses.
- `server/server.js`: wire `resolveJwtSecret`, `openDatabase(path.join(DATA_DIR, 'ficha_pet.sqlite'))`, `createApp`, `--init-only`, and `PORT`/`HOST`.
- `server/package.json`: set `"engines": { "node": ">=22.0.0" }`, `"test": "node --test test/*.test.js"`.
- `server/Dockerfile`: use `FROM node:22-alpine`, `chown -R node:node /usr/src/app`, `USER node`.
- `server/docker-compose.yml`: remove hardcoded default `JWT_SECRET` (use `${JWT_SECRET:?JWT_SECRET is required}`), set `NODE_ENV=production`.

- [ ] **Step 4: Run all server tests to verify they pass**

Run: `node --test server/test/*.test.js`
Expected: PASS (all tests in `security_and_db.test.js` and `api.test.js` green)

- [ ] **Step 5: Commit**

```bash
git add server/app.js server/server.js server/package.json server/Dockerfile server/docker-compose.yml server/test/api.test.js
git commit -m "feat(server): implement authenticated REST API, RBAC, delta sync, and non-root Docker"
```

---

### Task 3: Flutter Dependencies, `AppConfig`, Domain Models v2.1 & `SecureSessionStorage`

**Files:**
- Modify: `pubspec.yaml`
- Create: `lib/utils/app_config.dart`
- Modify: `lib/models/pet.dart`
- Modify: `lib/models/user.dart`
- Modify: `lib/services/qr_service.dart`
- Create: `lib/services/secure_session_storage.dart`
- Test: `test/models_and_security_test.dart`

**Interfaces:**
- Consumes: `flutter_secure_storage`, `crypto`.
- Produces:
  - `AppConfig`: `static bool get devMode`, `static String get defaultApiBaseUrl`, `static bool isValidServerUrl(String url, {bool? devModeOverride})`.
  - `Pet`: `int? id`, `String shareCode`, `String ownerUpdatedAt`, `String clinicalUpdatedAt`, `PetFiles` (`petImageLocalPath`, `vaccineCardLocalPath`, `ExamFile.id`, `ExamFile.localPath`), `MedicalHistoryEntry.id`, `static int generateSecureId()`, `static String generateShareCode()`.
  - `QRService.parseQRPayload(String raw) -> ParsedClinicalQR?` (supports JSON v2 and `FP-XXXXXXXX` / `FP-XXXXXX`).
  - `SecureSessionStorage`: `saveToken(String?)`, `readToken()`, `saveActiveUserId(String?)`, `readActiveUserId()`, `saveOfflineVerifier(String userId, String password)`, `verifyOfflinePassword(String userId, String password) -> Future<bool>`, `clearUserCredentials(String userId)`, plus in-memory test driver override (`SecureKeyValueStore` interface).

- [ ] **Step 1: Update `pubspec.yaml` with pinned versions and run `flutter pub get`**

Pin all direct dependencies (replace `any` with `http: ^1.5.0`, `crypto: ^3.0.6`, `intl: ^0.20.2`; add `flutter_secure_storage: ^11.2.0`, `path_provider: ^2.1.6`, `image: ^4.5.4`, `flutter_local_notifications: ^23.0.4`, `timezone: ^0.11.2`, `flutter_timezone: ^5.1.1`, `mobile_scanner: ^7.5.0`; add `assets/fonts/` under `flutter.assets`). Run `flutter pub get`.

- [ ] **Step 2: Write failing tests in `test/models_and_security_test.dart`**

Test:
1. `Pet.generateSecureId()` generates positive integers `<= 9007199254740991`; `Pet.generateShareCode()` matches `^FP-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{8}$` and two calls differ; `Pet.fromJson(pet.toJson())` preserves `shareCode`, `ownerUpdatedAt`, `clinicalUpdatedAt`, `ExamFile.localPath`.
2. `QRService.parseQRPayload` parses both `FP-AB12CD34` and JSON `{ "app": "ficha_pet", "petId": 1, "shareCode": "FP-AB12CD34" }`, rejects empty/invalid.
3. `AppConfig.isValidServerUrl`: rejects `http://192.168.1.10:3000/api` when `devModeOverride: false` (requires `https://`), allows `http://192.168.1.10:3000/api` when `devModeOverride: true`, always allows `https://api.fichapet.com/api`.
4. `SecureSessionStorage` (using in-memory `SecureKeyValueStore` fake): PBKDF2-HMAC-SHA256 (`10000` rounds, 16-byte random salt) verifies correct password, rejects wrong password, and returns `false` when no verifier exists (proving no empty-hash bypass).

- [ ] **Step 3: Run test to verify it fails**

Run: `flutter test test/models_and_security_test.dart`
Expected: FAIL (missing `app_config.dart`, `secure_session_storage.dart`, and new `Pet` members)

- [ ] **Step 4: Implement `AppConfig`, update `Pet`/`AppUser`/`QRService`, and create `SecureSessionStorage`**

- `lib/utils/app_config.dart`: implement `devMode`, `defaultApiBaseUrl`, `isValidServerUrl`.
- `lib/models/pet.dart`: add `shareCode` (auto-generated via `Random.secure()` if empty), `ownerUpdatedAt`, `clinicalUpdatedAt`, `MedicalHistoryEntry.id`, `ExamFile.id`, `ExamFile.localPath`, `PetFiles.petImageLocalPath`, `PetFiles.vaccineCardLocalPath` while keeping `toJson`/`fromJson` backward-compatible.
- `lib/services/qr_service.dart`: serialize and parse persisted `pet.shareCode` (`FP-XXXXXXXX` and legacy `FP-XXXXXX`).
- `lib/services/secure_session_storage.dart`: implement `SecureKeyValueStore` abstraction (defaulting to `FlutterSecureStorage` with encrypted Android options), token/userId storage, and PBKDF2-HMAC-SHA256 offline password verifier.

- [ ] **Step 5: Run test to verify it passes**

Run: `flutter test test/models_and_security_test.dart`
Expected: PASS

- [ ] **Step 6: Commit**

```bash
git add pubspec.yaml pubspec.lock lib/utils/app_config.dart lib/models/pet.dart lib/models/user.dart lib/services/qr_service.dart lib/services/secure_session_storage.dart test/models_and_security_test.dart
git commit -m "feat(app): pin dependencies, add AppConfig, hardened Pet/QR models, and SecureSessionStorage"
```

---

### Task 4: Typed `ApiService` & Hardened `AuthProvider`

**Files:**
- Modify: `lib/services/api_service.dart`
- Modify: `lib/providers/auth_provider.dart`
- Test: `test/auth_provider_test.dart`

**Interfaces:**
- Consumes: `AppConfig`, `SecureSessionStorage`, `AppUser`, `Pet`, `http`.
- Produces:
  - `ApiErrorKind` enum: `{ none, networkUnavailable, unauthorized, forbidden, conflict, validationError, rateLimited, serverError }`.
  - `ApiResult<T>`: `{ T? data, ApiErrorKind error, String? message, bool get isOk }`.
  - `ApiService`: `getBaseUrl()`, `setBaseUrl(String)`, `checkServerHealth()`, `registerRemote(...) -> ApiResult<AuthPayload>`, `loginRemote(...) -> ApiResult<AuthPayload>`, `updateProfileRemote(AppUser) -> ApiResult<AppUser>`, `deleteAccountRemote() -> ApiResult<bool>`, `fetchPetsRemote() -> ApiResult<List<Pet>>`, `syncDeltaRemote({ required List<int> deletedIds, String? since }) -> ApiResult<DeltaSyncPayload>`, `upsertPetRemote(Pet) -> ApiResult<Pet>`, `deletePetRemote(int petId) -> ApiResult<bool>`, `linkPetForVetRemote({ required String shareCode, int? petId }) -> ApiResult<Pet>`, `revokeVetRemote({ required int petId, required String vetId }) -> ApiResult<bool>`.
  - `AuthProvider`: `bool get needsReauth`, `void markNeedsReauth()`, `void setOnAccountDeleted(Future<void> Function(String userId)? callback)`, `register(...)`, `login(...)`, `reauthenticate(String password)`, `updateProfile(...)`, `deleteAccount()`, `logout()`.

- [ ] **Step 1: Write failing tests in `test/auth_provider_test.dart`**

Using `http/testing.dart` (`MockClient`) + in-memory `SecureSessionStorage` + `SharedPreferences.setMockInitialValues({})`:
1. `register` sends plaintext password over API (`>= 8` chars), rejects `< 8` chars locally, surfaces `409 Conflict` from server WITHOUT creating a local fallback user, and on `201` stores JWT + PBKDF2 offline verifier in `SecureSessionStorage` (not in `SharedPreferences`).
2. `login` when server is unreachable (`SocketException` / timeout) succeeds ONLY if offline PBKDF2 verifier matches, and throws if verifier is wrong or missing (no bypass).
3. `login` when server returns `401` throws invalid credentials error without falling back to local cache.
4. `updateProfile` syncs allowed fields via `PUT /api/users/me`.
5. **Review Focus #2 (part 1):** `markNeedsReauth()` sets `needsReauth == true` without clearing `currentUser` or `activeUserId`; `reauthenticate(password)` calls login and clears `needsReauth = false`.
6. `deleteAccount()` fails if server is unreachable or `401` (preserving account until remote deletion succeeds), and on `200` removes user profile, JWT, and offline verifier.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/auth_provider_test.dart`
Expected: FAIL (missing `ApiResult`, `needsReauth`, `deleteAccount`, etc.)

- [ ] **Step 3: Implement typed `ApiService` and hardened `AuthProvider`**

- `lib/services/api_service.dart`: inject optional `http.Client` and `SecureSessionStorage` for testability; implement all v2.1 endpoints returning `ApiResult<T>` mapping HTTP `401/403/409/429/400/5xx` and `SocketException`/`TimeoutException` cleanly; validate URL via `AppConfig.isValidServerUrl`.
- `lib/providers/auth_provider.dart`: remove `_passwordsKey` and `_hashPassword` fixed-salt SHA-256; require server connectivity for `register` and initial `login`; use `SecureSessionStorage` for JWT + `active_user_id` + PBKDF2 offline verifier; implement `needsReauth`, `reauthenticate`, remote profile sync, and `deleteAccount` (invoking optional cleanup callback for pets/media/notifications). Keep demo helpers gated under `AppConfig.devMode` with 8+ char passwords.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/auth_provider_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/services/api_service.dart lib/providers/auth_provider.dart test/auth_provider_test.dart
git commit -m "feat(auth): implement typed ApiResult client, secure session storage, and hardened AuthProvider"
```

---

### Task 5: Per-User File `StorageService`, `MediaStorageService`, Delta Sync `PetProvider` & Cached Media Widget

**Files:**
- Create: `lib/services/media_storage_service.dart`
- Modify: `lib/services/storage_service.dart`
- Modify: `lib/providers/pet_provider.dart`
- Modify: `lib/widgets/base64_image.dart`
- Modify: `lib/main.dart`
- Test: `test/pet_sync_and_storage_test.dart`
- Modify: `test/widget_test.dart`

**Interfaces:**
- Consumes: `path_provider`, `image`, `ApiService`, `AuthProvider`, `Pet`, `NotificationService` (existing interface kept until Task 6 expands it).
- Produces:
  - `MediaStorageService`: `saveCompressedImage({ required String userId, required Uint8List bytes, required MediaKind kind }) -> Future<String>` (validates/compresses `<= 600 KB`, max `900px` avatar / `1200px` doc, JPEG 70), `materializeFromDataUri({ required String userId, required String dataUri }) -> Future<String?>`, `toDataUri(String pathOrDataUri) -> Future<String>`, `deleteUserMedia(String userId) -> Future<void>`.
  - `StorageService`: per-user file storage (`pets_<userId>.json` + `sync_<userId>.json` holding `dirtyPetIds`, `deletedPetIds`, `lastSyncAt`), one-time migration from legacy `SharedPreferences` (`allPetsData`), and `deleteUserData(String userId)`.
  - `PetProvider`: isolated per-user `_pets`, `SyncState`, `addPet`, `updatePet`, `deletePet` (adds to `deletedPetIds` if synced), `linkPetByQR` (online-only), `revokeVet(int petId, String vetId)`, `regenerateShareCode(int petId)`, `syncNow()`.
  - `Base64Image` (and `PetMediaImage`): decodes Base64 in `initState`/`didUpdateWidget` (never inside `build()`) and supports `localPath` file rendering via `Image.file` + `MemoryImage` cache.

- [ ] **Step 1: Write failing tests in `test/pet_sync_and_storage_test.dart` and update `test/widget_test.dart`**

Write tests using temporary directories (`Directory.systemTemp.createTempSync`) and an in-memory fake `ApiService`:
1. Per-user isolation: Owner A and Vet B share same storage root; Vet B's `PetProvider` sees zero pets of Owner A until `linkPetByQR` succeeds online; `unlinkedPetsInDevice` no longer exists.
2. Media compression & disk persistence: `MediaStorageService` resizes oversized PNG/JPEG (`2000x2000`) to `<= 1200px`, outputs JPEG `<= 600 KB`, saves under `<root>/media/<userId>/`, and `toDataUri` round-trips it cleanly.
3. Offline delete & anti-resurrection: Owner deletes pet while offline -> recorded in `deletedPetIds`; when `syncNow()` runs later, `deletePetRemote` / `syncDeltaRemote` deletes on server and pet stays deleted after reload.
4. **Review Focus #2 (part 2):** When `syncNow()` receives `ApiErrorKind.unauthorized` (`401`) while `dirtyPetIds` is non-empty -> calls `onUnauthorized` (`auth.markNeedsReauth()`), preserves all local pets and `dirtyPetIds` intact without throwing away user work.
5. Vet revocation (`403` on sync): if server returns `403` for a linked patient, `PetProvider` removes that patient from the vet's local store.
6. Update `test/widget_test.dart` to use `8+` char passwords and fake/mock `ApiService` for QR linking + `AuthProvider`/`PetProvider` isolation.

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/pet_sync_and_storage_test.dart test/widget_test.dart`
Expected: FAIL

- [ ] **Step 3: Implement `MediaStorageService`, per-user `StorageService`, `PetProvider`, cached `Base64Image`, and safe `main.dart` Provider wiring**

- `lib/services/media_storage_service.dart`: implement compression using `package:image` (`copyResize` + `encodeJpg(quality: 70)` + iterative quality step-down if `> 600 * 1024` bytes), disk storage, and `toDataUri` for sync/PDF/backup.
- `lib/services/storage_service.dart`: store per-user JSON files under injected base directory (default `getApplicationSupportDirectory()`); migrate legacy `SharedPreferences` `allPetsData` once for matching `ownerId`.
- `lib/providers/pet_provider.dart`: refactor to per-user storage + `dirtyPetIds`/`deletedPetIds`/`lastSyncAt` delta sync; remove `unlinkedPetsInDevice`; make `linkPetByQR` online-only; add `revokeVet` and `regenerateShareCode`; propagate `401` to `onUnauthorized` callback without losing local edits.
- `lib/widgets/base64_image.dart`: convert `Base64Image` to `StatefulWidget` supporting `localPath` (`Image.file`) and cached `Uint8List` decoded once on prop change (never inside `build()`).
- `lib/main.dart`: replace async `provider.setActiveUser` inside `ChangeNotifierProxyProvider.update` with post-frame / microtask guarded synchronization + `auth.addListener` or safe key check so `notifyListeners()` never runs during `build()`. Also wire `auth.setOnAccountDeleted` to purge user pets/media/notifications.

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/pet_sync_and_storage_test.dart test/widget_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/services/media_storage_service.dart lib/services/storage_service.dart lib/providers/pet_provider.dart lib/widgets/base64_image.dart lib/main.dart test/pet_sync_and_storage_test.dart test/widget_test.dart
git commit -m "feat(sync): isolate per-user pet storage, compress media to disk, and add delta sync"
```

---

### Task 6: Native Local Notifications Engine (`NotificationService` + `LocalNotificationAdapter`)

**Files:**
- Create: `lib/services/local_notification_adapter.dart`
- Modify: `lib/services/notification_service.dart`
- Modify: `lib/services/notification_bridge_stub.dart`
- Test: `test/notification_service_test.dart`

**Interfaces:**
- Consumes: `flutter_local_notifications`, `timezone`, `flutter_timezone`, `Pet`.
- Produces:
  - `LocalNotificationGateway` abstract interface + `FlutterLocalNotificationAdapter` implementation: `initialize()`, `requestPermission() -> Future<bool>`, `showImmediate({ required int id, required String title, required String body, String? payload })`, `zonedSchedule({ required int id, required String title, required String body, required DateTime scheduledLocal, String? payload })`, `cancelAllForUser(List<int> ids)` / `cancelAll()`.
  - `NotificationService`: `rescheduleAllForUser({ required String userId, required List<Pet> pets, required int advanceDays, required bool pushEnabled }) -> Future<int>`, `buildPlannedSchedule({ required List<Pet> pets, required int advanceDays, DateTime? nowOverride }) -> List<PlannedOsNotification>` (max `60` items, sorted by trigger date ascending, `10` 48h repeats per overdue event, `09:00` local time), `triggerTestPushNow(...)`.

- [ ] **Step 1: Write failing tests in `test/notification_service_test.dart`**

Using a recording `FakeNotificationGateway`:
1. `buildPlannedSchedule` for an upcoming vaccine (`+20` days) with `advanceDays = 14` schedules milestones `{14, 7, 3, 2, 1, 0}` at `09:00` local time (ignoring `30` and `21` outside `advanceDays`).
2. `buildPlannedSchedule` for an overdue vaccine (`-3` days) schedules exactly `10` rolling occurrences spaced every `48 h` (`+0/+2/+4/...` or next 10 every 2 days at `09:00`).
3. **Review Focus #3:** With `8` pets each having overdue vaccine + overdue deworming (`16 * 10 = 160` potential triggers), `rescheduleAllForUser` schedules `<= 60` notifications prioritized by urgency (nearest triggers first) and cancels prior schedules first.
4. When `pushEnabled == false`, `rescheduleAllForUser` cancels all scheduled notifications and schedules `0`.
5. `triggerTestPushNow` requests permission and invokes `showImmediate` on the gateway when active alerts exist.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/notification_service_test.dart`
Expected: FAIL (`local_notification_adapter.dart` missing, `rescheduleAllForUser` / `buildPlannedSchedule` undefined)

- [ ] **Step 3: Implement `LocalNotificationAdapter` and update `NotificationService`**

- `lib/services/local_notification_adapter.dart`: implement `LocalNotificationGateway` and `FlutterLocalNotificationAdapter` initializing `tz.initializeTimeZones()`, `FlutterTimezone.getLocalTimezone()`, `AndroidInitializationSettings('@mipmap/ic_launcher')`, `DarwinInitializationSettings`, Android channel `ficha_pet_reminders`, `requestNotificationsPermission()` (Android 13+) and `IOSFlutterLocalNotificationsPlugin.requestPermissions`, and `AndroidScheduleMode.inexactAllowWhileIdle`.
- `lib/services/notification_service.dart`: integrate `LocalNotificationGateway`, implement deterministic notification IDs (`userId + petId + eventType + occurrenceIndex`), `buildPlannedSchedule` capped at `60`, `rescheduleAllForUser`, `clearUserNotifications`, and wire `showImmediate` in `evaluateAndDispatch` / `triggerTestPushNow`. Update `PetProvider` calls if needed to trigger `rescheduleAllForUser` on load/save/delete/settings change.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/notification_service_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/services/local_notification_adapter.dart lib/services/notification_service.dart lib/services/notification_bridge_stub.dart lib/providers/pet_provider.dart test/notification_service_test.dart
git commit -m "feat(notifications): add real local notification scheduling with iOS 64-limit cap"
```

---

### Task 7: Camera QR Scanner, Vet Read-Only Lock, Legal/Privacy & Account Deletion UI, Offline Unicode PDF & Controller Hygiene

**Files:**
- Create: `assets/fonts/Roboto-Regular.ttf` (copied from `/Users/renly/flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf`)
- Create: `assets/fonts/Roboto-Bold.ttf` (copied from `/Users/renly/flutter/bin/cache/artifacts/material_fonts/Roboto-Bold.ttf`)
- Create: `assets/fonts/Roboto_LICENSE.txt`
- Create: `lib/screens/qr_scanner_screen.dart`
- Create: `lib/screens/legal_privacy_screen.dart`
- Modify: `lib/screens/auth_screen.dart`
- Modify: `lib/screens/dashboard_screen.dart`
- Modify: `lib/screens/profile_screen.dart`
- Modify: `lib/screens/edit_pet_screen.dart`
- Modify: `lib/screens/view_pet_screen.dart`
- Modify: `lib/widgets/exams_widget.dart`
- Modify: `lib/widgets/care_assistant_widget.dart`
- Modify: `lib/services/pdf_service.dart`
- Test: `test/ui_compliance_and_pdf_test.dart`

**Interfaces:**
- Consumes: `mobile_scanner`, `AuthProvider`, `PetProvider`, `MediaStorageService`, `AppConfig`, `PDFService`.
- Produces:
  - `QrScannerScreen` (`Navigator.pop<String>(context, rawQrOrCode)`): live camera scanner via `MobileScanner` + torch toggle + permission denied fallback + manual `FP-XXXXXXXX` input.
  - `LegalPrivacyScreen`: privacy policy, permissions explanation, account deletion notice, and veterinary disclaimer.
  - `PDFService.buildPetPdfBytes(Pet pet, { MediaStorageService? media }) -> Future<Uint8List>` and `pdfSafeText(String input) -> String`.

- [ ] **Step 1: Write failing tests in `test/ui_compliance_and_pdf_test.dart`**

1. **Review Focus #4:** `PDFService().buildPetPdfBytes(pet)` with pet name `'Ñandú 🐶'` and medical entry `'Vacuna séxtuple aplicada hoy 💉 — revisión'` succeeds offline and returns non-empty `%PDF-` bytes without throwing.
2. `AuthScreen` widget test: renders `Política de Privacidad` link; when `AppConfig.devMode == false` (or explicit `showDevControls: false` override), Demo buttons are NOT rendered; password validator rejects `< 8` characters.
3. `EditPetScreen` widget test when logged in as linked vet (`pet.ownerId != currentUser.id`): owner-only fields (`Nombre`, `Raza`) are read-only/disabled while clinical fields (`Tipo de vacuna`, `Producto de desparasitación`) remain editable.
4. `ProfileScreen` widget test: renders `Eliminar mi cuenta` button and opens confirmation dialog; when `showDevControls: false`, server URL config tile is hidden.
5. `DashboardScreen` widget test: when `auth.needsReauth == true`, shows non-destructive re-authentication banner without logging out.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/ui_compliance_and_pdf_test.dart`
Expected: FAIL

- [ ] **Step 3: Bundle Roboto fonts and implement UI, QR scanner, Legal/Privacy, Account Deletion, Controller Disposal & PDF Unicode fix**

- Copy `Roboto-Regular.ttf`, `Roboto-Bold.ttf`, `Roboto_LICENSE.txt` into `assets/fonts/`.
- `lib/services/pdf_service.dart`: load `assets/fonts/Roboto-Regular.ttf` & `Roboto-Bold.ttf` via `rootBundle`, apply `pw.ThemeData.withFont`, sanitize unsupported emojis/surrogates in `pdfSafeText`, resolve local image paths via `MediaStorageService` or `decodeBase64Image`, and extract `buildPetPdfBytes(Pet)` for unit testing.
- `lib/screens/qr_scanner_screen.dart`: implement live `MobileScanner`, torch button, permission-denied card, and manual `FP-XXXXXXXX` input.
- `lib/screens/legal_privacy_screen.dart`: implement Privacy Policy + Veterinary Medical Disclaimer.
- `lib/screens/auth_screen.dart`: enforce `>= 8` char password validation, link `LegalPrivacyScreen`, gate Demo buttons on `AppConfig.devMode`.
- `lib/screens/dashboard_screen.dart`: replace manual-only QR dialog with `QrScannerScreen`, remove `unlinkedPetsInDevice` UI, gate sample pet menu item on `AppConfig.devMode`, show non-destructive re-auth banner when `auth.needsReauth == true`, and dispose all dialog `TextEditingController`s properly (extracting dialog `StatefulWidget`s).
- `lib/screens/profile_screen.dart`: gate server URL config tile on `AppConfig.devMode`, add `LegalPrivacyScreen` link, add `Eliminar mi cuenta y datos` confirmation flow calling `auth.deleteAccount()`, and dispose dialog controllers.
- `lib/screens/edit_pet_screen.dart`: compress/save picked images via `MediaStorageService` (`localPath`), lock owner-only fields when `isLinkedPatient == true`.
- `lib/screens/view_pet_screen.dart`: add `Regenerar código QR` and `Revocar veterinario` controls for owners, support `localPath` on pet/vaccine images, and dispose weight dialog controller.
- `lib/widgets/exams_widget.dart` & `lib/widgets/care_assistant_widget.dart`: enforce max `10` exams per pet, save compressed exam files via `MediaStorageService`, and dispose dialog controllers cleanly.

- [ ] **Step 4: Run all Flutter tests to verify they pass**

Run: `flutter test`
Expected: PASS (all test files green)

- [ ] **Step 5: Commit**

```bash
git add assets/fonts/ lib/services/pdf_service.dart lib/screens/ lib/widgets/exams_widget.dart lib/widgets/care_assistant_widget.dart test/ui_compliance_and_pdf_test.dart
git commit -m "feat(ui): add camera QR scanner, legal/privacy, account deletion, vet field locks, and offline Unicode PDF"
```

---

### Task 8: iOS Platform Generation, Android Store Hardening, Compliant App Icons & Full Build Verification

**Files:**
- Create: `ios/` (via `flutter create --platforms=ios --org com.fichapet .`)
- Modify: `ios/Runner/Info.plist`
- Create: `ios/Runner/PrivacyInfo.xcprivacy`
- Modify: `ios/Podfile` (set `platform :ios, '14.0'` and permission macros if needed by `mobile_scanner`)
- Modify: `ios/Runner.xcodeproj/project.pbxproj` (`IPHONEOS_DEPLOYMENT_TARGET = 14.0`, `PRODUCT_BUNDLE_IDENTIFIER = com.fichapet.app`)
- Modify: `android/app/build.gradle.kts` (`minSdk = 23`, R8 `isMinifyEnabled = true`, `isShrinkResources = true`, release signing gate unless `-PallowDebugSigning=true`, debug/localHttp manifest placeholders)
- Create: `android/app/proguard-rules.pro`
- Modify: `android/app/src/main/AndroidManifest.xml` (`allowBackup="false"`, `fullBackupContent="false"`, `networkSecurityConfig`, boot/scheduled notification receivers)
- Create: `android/app/src/debug/res/xml/network_security_config.xml` (allows local LAN HTTP in debug/dev)
- Create: `android/app/src/main/res/xml/network_security_config.xml` (blocks cleartext HTTP in release)
- Create: `tool/generate_icons.dart` (generates `1024x1024` opaque RGB iOS AppIcon + all `AppIcon.appiconset` sizes + Android adaptive icon `mipmap-anydpi-v26` + `mipmap-*` launcher PNGs from `assets/images/logo.png`/`logo_mark.png`)
- Modify: `.gitignore` (ignore `GeneratedPluginRegistrant.java` / `GeneratedPluginRegistrant.swift` / `server/data/.dev_jwt_secret` / `server/data/*.sqlite*`)
- Remove from git: `android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java`
- Modify: `DEPLOYMENT.md`
- Test: `test/icon_and_platform_config_test.dart`

**Interfaces:**
- Consumes: `package:image`, `assets/images/logo.png`, `assets/images/logo_mark.png`.
- Produces: compliant `ios/` and `android/` buildable targets + verified icon assets.

- [ ] **Step 1: Scaffold `ios/` and write failing platform/icon verification test**

Run `flutter create --platforms=ios --org com.fichapet .` (leaving `lib/`, `test/`, `android/` intact).
Create `test/icon_and_platform_config_test.dart` verifying:
1. **Review Focus #5:** `ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png` exists, decodes to `1024x1024`, and `decoded.hasAlpha == false` (opaque RGB).
2. `ios/Runner/Info.plist` contains `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `NSPhotoLibraryAddUsageDescription`, `NSAllowsLocalNetworking`, and `tel` under `LSApplicationQueriesSchemes`.
3. `ios/Runner/PrivacyInfo.xcprivacy` exists and declares `NSPrivacyAccessedAPICategoryUserDefaults`.
4. `android/app/src/main/AndroidManifest.xml` contains `android:allowBackup="false"` and `ScheduledNotificationBootReceiver`; `android/app/build.gradle.kts` sets `minSdk = 23` and `isMinifyEnabled = true`.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/icon_and_platform_config_test.dart`
Expected: FAIL (AppIcon has alpha from template/missing custom opaque 1024x1024, `PrivacyInfo.xcprivacy` missing, Android manifest/gradle updates missing)

- [ ] **Step 3: Configure `ios/`, harden `android/`, generate compliant icons via `tool/generate_icons.dart`, and clean git tracking**

- Write and run `dart run tool/generate_icons.dart` to generate all opaque RGB iOS AppIcons (`1024x1024` + every slot in `Contents.json`) and Android Adaptive Icons (`mipmap-anydpi-v26/ic_launcher.xml`, foreground/background, `mdpi..xxxhdpi`).
- Update `ios/Runner/Info.plist`, `ios/Runner/PrivacyInfo.xcprivacy`, `ios/Podfile` (`platform :ios, '14.0'`), and verify `IPHONEOS_DEPLOYMENT_TARGET = 14.0` in `project.pbxproj`. Run `cd ios && pod install` if needed.
- Update `android/app/build.gradle.kts`, `android/app/proguard-rules.pro`, `android/app/src/main/AndroidManifest.xml`, and debug/release `network_security_config.xml`.
- `git rm --cached android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java` and update `.gitignore` + `DEPLOYMENT.md` (with Node 22 + local Wi-Fi testing instructions for physical phones + VPS Docker deployment).

- [ ] **Step 4: Run full verification suite (tests, analyzer, Android debug APK, iOS no-codesign build)**

Run:
1. `node --test server/test/*.test.js` -> Expected: PASS
2. `flutter analyze` -> Expected: `No issues found!`
3. `flutter test` -> Expected: PASS (all tests including `icon_and_platform_config_test.dart`)
4. `flutter build apk --debug --dart-define=DEV_MODE=true` -> Expected: exits 0, produces `build/app/outputs/flutter-apk/app-debug.apk`
5. `flutter build apk --release -PallowDebugSigning=true --dart-define=API_BASE_URL=https://api.fichapet.com/api` -> Expected: exits 0 (verifies R8/ProGuard + shrinkResources)
6. `flutter build ios --no-codesign --dart-define=DEV_MODE=true` -> Expected: exits 0, produces `build/ios/iphoneos/Runner.app`

- [ ] **Step 5: Commit**

```bash
git add .
git commit -m "chore(mobile): add iOS platform, harden Android release config, and generate store-compliant icons"
```
