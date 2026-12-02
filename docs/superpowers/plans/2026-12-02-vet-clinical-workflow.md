# Ficha Pet v2.2 — Vet Clinical Workflow, Prescriptions & Messaging Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Convertir el rol Veterinario en una base clínica buscable, con alertas integradas dentro de cada `PetCard`, pacientes anclados ("En observación"), récipes con pautas horarias (exportables en PDF + alarmas OS para el dueño) y avisos bidireccionales Dueño ↔ Veterinario sobre SQLite WAL sin Firebase.

**Architecture:** Enfoque A sobre el backend existente (`server/`, Node.js 22+ `node:sqlite` WAL) y cliente Offline-First (`lib/`): los récipes viven dentro de `pets.prescriptions_json` bajo RBAC clínico (`clinicalUpdatedAt`), el anclado vive por vínculo en `vet_patients`, y los avisos bidireccionales viven en `pet_messages` sincronizados en `/api/pets/sync` + sondeo cada 20 s en primer plano.

**Tech Stack:** Flutter 3.47+ (Dart 3.3+, `provider`, `http`, `flutter_local_notifications`, `timezone`, `pdf`, `printing`, `mobile_scanner`), Node.js >=22 (`node:sqlite`, `node:test`).

**Spec:** `docs/superpowers/specs/2026-12-02-vet-clinical-workflow-design.md`

## Global Constraints

- Sin Firebase / FCM / APNs; todo funciona offline-first y vía API propia en Node.js + `node:sqlite` WAL.
- Migración idempotente en `server/db.js` (`openDatabase`): inspeccionar `PRAGMA table_info` antes de `ALTER TABLE` para no romper `ficha_pet.sqlite` existente.
- RBAC estricto: `prescriptions` y `clinicalLocks` (`pets.clinical_locks_json`) pertenecen al dominio clínico (`clinicalUpdatedAt`); ediciones de dueño (`role !== 'vet'`) en `EditPetScreen`, `PetProvider.updatePet` y `DbStore.upsertPetForOwner` preservan `prescriptions`, entradas de historial y exámenes con `authorRole == 'vet'` (o `[Vet:`), y los campos de vacunación/desparasitación cuando `clinicalLocks.vaccineByVet` / `clinicalLocks.dewormingByVet` están activos; solo veterinarios vinculados (y con rol `vet`) pueden modificar `vet_patients.is_pinned`; mensajes restringidos a `owner_id` o `vet_patients` activo (`403` si está revocado).
- Tope estricto `<= 60` notificaciones programadas en OS en `NotificationService`; alarmas de pautas cada X horas solo en el dispositivo del dueño (`!isVet`), nunca en el teléfono del veterinario.
- Timers de polling en `PetProvider` desactivados bajo `FLUTTER_TEST` y cancelados en `setActiveUser(null)` y `dispose()`.

## Review Focus

1. Un dueño editando su mascota en `EditPetScreen` o sincronizando vía `upsertPetForOwner` conserva intactos los `prescriptions` emitidos por el veterinario sin borrarlos.
2. Una base SQLite heredada (pre-v2.2, sin `pets.prescriptions_json`, `vet_patients.is_pinned` ni `pet_messages`) migra sin pérdida de datos ni errores al llamar `openDatabase()`.
3. Un veterinario revocado o no vinculado recibe HTTP `403` en `PATCH /api/pets/:id/pin`, `GET /api/pets/:id/messages` y `POST /api/pets/:id/messages`, y su estado de pin se elimina al desvincularlo.
4. Récipes de alta frecuencia (p. ej. cada `4 h` por `30 días` = 180 tomas) respetan el límite `<= 60` en `NotificationService.buildPlannedSchedule`, priorizando los disparos más cercanos, omitiendo tomas cuando `isVet == true` y omitiendo ítems con `isActive == false` o `intervalHours <= 0`.
5. El temporizador de sondeo cada 20 s de `PetProvider` no deja timers pendientes en widget tests (`FLUTTER_TEST`) y se cancela al cerrar sesión o destruir el provider.

---

### Task 1: Backend SQLite Migration, Prescriptions, Pinning & Pet Messages

**Files:**
- Modify: `server/schema.sql`
- Modify: `server/db.js`
- Modify: `server/app.js`
- Test: `server/test/security_and_db.test.js`
- Test: `server/test/api.test.js`

**Interfaces:**
- Consumes: `DbStore`, `openDatabase`, `requireAuth`, `rateLimiter` (`server/db.js`, `server/app.js`, `server/security.js`).
- Produces:
  - `DbStore.setVetPin(vetId, petId, { isPinned, note }) -> Pet | null`
  - `DbStore.listPetMessages(petId, limit?) -> PetMessage[]`
  - `DbStore.createPetMessage({ petId, senderId, senderName, senderRole, body }) -> PetMessage`
  - `DbStore.markPetMessagesRead(petId, userId) -> number`
  - REST routes: `PATCH /api/pets/:id/pin`, `GET /api/pets/:id/messages`, `POST /api/pets/:id/messages`, `POST /api/pets/:id/messages/read`
  - `POST /api/pets/sync` extended response: `{ pets, deletedIds, activePetIds, messages, serverTime }`

- [ ] **Step 1: Write failing DB migration, pinning, prescriptions, and messaging tests**

Add tests in `server/test/security_and_db.test.js`:
1. `'openDatabase migrates legacy v2.1 sqlite tables idempotently'` (Review Focus #2): create an in-memory or temp-file DB using pre-v2.2 DDL (without `prescriptions_json`, `is_pinned`, `pinned_note`, `pinned_updated_at`, `pet_messages`), insert a user + pet + `vet_patients` row, close, reopen via `openDatabase(dbPath)`, verify `PRAGMA table_info(pets)` has `prescriptions_json`, `vet_patients` has `is_pinned`, and existing pet survives intact.
2. `'DbStore preserves vet prescriptions on owner edit, manages per-vet pin, and stores pet_messages'` (Review Focus #1): link vet, vet adds `prescriptions` via `updatePetClinicalForVet`, owner updates `name` without sending `prescriptions` -> `prescriptions` preserved; vet calls `setVetPin(vetId, petId, { isPinned: true, note: 'Post-op' })` -> `listPetsForUser(vetId)` has `isPinned: true, pinnedNote: 'Post-op'` and `listPetsForUser(ownerId)` has `pinnedByVetCount: 1, pinnedNotes: ['Post-op']`; `createPetMessage` & `markPetMessagesRead` update `readBy`.

Add tests in `server/test/api.test.js`:
1. `'PATCH /api/pets/:id/pin and /api/pets/:id/messages enforce active link RBAC and sync includes messages'` (Review Focus #3):
   - Owner or unlinked vet calling `PATCH /api/pets/:id/pin` returns `403`.
   - Linked vet pins (`200`), owner/vet exchange `POST /api/pets/:id/messages` (`201`, empty/501-char body returns `400`), `GET /api/pets/:id/messages` (`200`), `POST /api/pets/:id/messages/read` (`200`).
   - `POST /api/pets/sync` returns `messages` array with the pet's messages.
   - Owner revokes vet -> vet receives `403` on `PATCH /pin`, `GET /messages`, and `POST /messages`.

- [ ] **Step 2: Run server tests to verify they fail**

Run: `node --test server/test/*.test.js`
Expected: FAIL (missing columns/methods/endpoints)

- [ ] **Step 3: Implement schema migration, DbStore methods, and REST endpoints**

1. Update `server/schema.sql`: add `prescriptions_json TEXT NOT NULL DEFAULT '[]'` to `pets`, `is_pinned`/`pinned_note`/`pinned_updated_at` to `vet_patients`, and `CREATE TABLE IF NOT EXISTS pet_messages (...)` + `idx_pet_messages_pet_time`.
2. Update `server/db.js`:
   - In `openDatabase(dbPath)`: after `db.exec(ddl)`, inspect `PRAGMA table_info(pets)` and `PRAGMA table_info(vet_patients)` and run idempotent `ALTER TABLE ... ADD COLUMN` if any new column is missing (for existing v2.1 DB files).
   - Add `_ensureColumn(db, table, column, definition)` helper.
   - Sanitize `prescriptions` array in `upsertPetForOwner` and `updatePetClinicalForVet`; preserve `existing.prescriptions` when `incoming.prescriptions` is omitted or empty while `updateClinicalFields` isn't replacing it with a non-empty vet update (specifically in `upsertPetForOwner`: only accept `incoming.prescriptions` when `updateClinicalFields && Array.isArray(incoming.prescriptions) && (incoming.prescriptions.length > 0 || existing.prescriptions.length === 0)`? Better: accept `incoming.prescriptions` when `updateClinicalFields && Array.isArray(incoming.prescriptions) && incoming._allowPrescriptionClear !== false` — wait, `EditPetScreen` will explicitly preserve `prescriptions: _currentPet?.prescriptions ?? []`, AND in `upsertPetForOwner` when `updateOwnerFields && !incoming.hasOwnProperty('prescriptions')`, keep `existing.prescriptions`!).
   - Hydrate `prescriptions` in `_hydratePetRow` and attach viewer-specific `isPinned`, `pinnedNote`, `pinnedByVetCount`, `pinnedNotes` in `listPetsForUser(userId)` / `findPetForViewer(petId, userId)`.
   - Implement `setVetPin`, `listPetMessages`, `createPetMessage`, `markPetMessagesRead`, `listMessagesForUser(userId)`, and include `messages` in `syncTombstonesAndFetchSince`.
3. Update `server/app.js`:
   - Helper `canAccessPet(userId, pet)` (`pet && (pet.ownerId === userId || store.isVetLinked(userId, pet.id))`).
   - Add `PATCH /api/pets/:id/pin` (strictly `user.role === 'vet' && store.isVetLinked(user.id, petId)` else `403`).
   - Add `GET /api/pets/:id/messages`, `POST /api/pets/:id/messages` (rate-limited, `body.trim()` 1..500 chars), and `POST /api/pets/:id/messages/read`.

- [ ] **Step 4: Run server tests to verify they pass**

Run: `node --test server/test/*.test.js`
Expected: PASS (all existing + new tests green)

- [ ] **Step 5: Commit Task 1**

```bash
git add server/schema.sql server/db.js server/app.js server/test/security_and_db.test.js server/test/api.test.js
git commit -m "feat(server): add SQLite migration, prescriptions RBAC, observation pinning, and pet messages"
```

---

### Task 2: Flutter Models (`Prescription`, `PetMessage`), Storage & Typed `ApiService`

**Files:**
- Modify: `lib/models/pet.dart`
- Modify: `lib/services/storage_service.dart`
- Modify: `lib/services/api_service.dart`
- Test: `test/models_and_security_test.dart`

**Interfaces:**
- Consumes: Task 1 JSON contract (`prescriptions`, `isPinned`, `pinnedNote`, `pinnedByVetCount`, `pinnedNotes`, `messages` payload).
- Produces:
  - `PrescriptionItem` & `Prescription` (`fromJson`, `toJson`, `copyWith`) in `lib/models/pet.dart`
  - `PetMessage` (`fromJson`, `toJson`, `isReadBy(String userId)`) in `lib/models/pet.dart`
  - `Pet.prescriptions`, `Pet.isPinned`, `Pet.pinnedNote`, `Pet.pinnedByVetCount`, `Pet.pinnedNotes` + `Pet.copyWith` / `toJson` / `fromJson`
  - `StorageService.loadMessages(String userId) -> Future<List<PetMessage>>` & `saveMessages(String userId, List<PetMessage> messages)` (cleaned in `deleteUserData`)
  - `DeltaSyncPayload.messages` (`List<PetMessage>`)
  - `ApiService.setPetPinRemote({ required int petId, required bool isPinned, String note }) -> Future<ApiResult<Pet>>`
  - `ApiService.fetchPetMessagesRemote(int petId) -> Future<ApiResult<List<PetMessage>>>`
  - `ApiService.sendPetMessageRemote({ required int petId, required String body }) -> Future<ApiResult<PetMessage>>`
  - `ApiService.markPetMessagesReadRemote(int petId) -> Future<ApiResult<bool>>`

- [ ] **Step 1: Write failing tests for `Prescription`, `PetMessage`, `StorageService` messages, and `ApiService` routes**

Add tests in `test/models_and_security_test.dart`:
1. `'Prescription, PrescriptionItem, PetMessage, and Pet serialize cleanly and preserve defaults for legacy JSON'` (verify round-trip of `prescriptions`, `isPinned`, `pinnedNote`, `pinnedByVetCount`, `pinnedNotes`, `PetMessage.isReadBy`, and legacy JSON without new keys).
2. `'StorageService isolates messages per user and removes them on deleteUserData'`.
3. `'ApiService calls PATCH /pets/:id/pin, GET/POST /pets/:id/messages, POST /messages/read, and parses sync messages'`.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/models_and_security_test.dart`
Expected: FAIL (undefined classes/fields/methods)

- [ ] **Step 3: Implement models, storage helpers, and `ApiService` methods**

1. In `lib/models/pet.dart`: add `PrescriptionItem`, `Prescription`, `PetMessage`, and add `prescriptions`, `isPinned`, `pinnedNote`, `pinnedByVetCount`, `pinnedNotes` to `Pet` (`fromJson`, `toJson`, `copyWith`, `Pet.empty`). Note `toJson` sends `prescriptions` cleanly and handles `includeLocalPaths` untouched.
2. In `lib/services/storage_service.dart`: add `_messagesFile(userId)` (`messages_<safeUid>.json`), `loadMessages`, `saveMessages`, and delete it in `deleteUserData`.
3. In `lib/services/api_service.dart`: add `messages` to `DeltaSyncPayload` (default `const []`), parse `messages` in `syncDeltaRemote`, and implement `patch` support (`_client.patch`) + `setPetPinRemote`, `fetchPetMessagesRemote`, `sendPetMessageRemote`, `markPetMessagesReadRemote`.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/models_and_security_test.dart`
Expected: PASS

- [ ] **Step 5: Commit Task 2**

```bash
git add lib/models/pet.dart lib/services/storage_service.dart lib/services/api_service.dart test/models_and_security_test.dart
git commit -m "feat(models): add Prescription, PetMessage, message storage, and API client routes"
```

---

### Task 3: Notification Sub-Daily Scheduling + `PetProvider` Sorting, Pinning, Prescriptions & Messaging

**Files:**
- Modify: `lib/services/notification_service.dart`
- Modify: `lib/providers/pet_provider.dart`
- Test: `test/notification_service_test.dart`
- Test: `test/pet_sync_and_storage_test.dart`

**Interfaces:**
- Consumes: Task 2 models, `StorageService`, `ApiService`.
- Produces:
  - `NotificationService.buildPlannedSchedule({ required List<Pet> pets, required int advanceDays, bool isVet = false, DateTime? nowOverride })`
  - `NotificationService.buildSchedulePreview({ required List<Pet> pets, required int advanceDays, bool isVet = false })`
  - `NotificationService.dispatchIncomingMessageAlert({ required String userId, required PetMessage message, required String petName, required bool pushEnabled })`
  - `PetProvider.messagesForPet(int petId) -> List<PetMessage>`
  - `PetProvider.unreadMessagesCountForPet(int petId) -> int`
  - `PetProvider.sortedPets` (static helper `PetProvider.sortPetsByPriority(...)` returning `List<Pet>`)
  - `PetProvider.toggleVetPin(int petId, { required bool isPinned, String note }) -> Future<void>`
  - `PetProvider.savePrescription(int petId, Prescription prescription) -> Future<void>`
  - `PetProvider.togglePrescriptionItemActive(int petId, String prescriptionId, String itemId, bool isActive) -> Future<void>`
  - `PetProvider.sendPetMessage(int petId, String body) -> Future<void>`
  - `PetProvider.markPetMessagesRead(int petId) -> Future<void>`

- [ ] **Step 1: Write failing tests for prescription alarms, priority sorting, pinning, and messaging**

Add tests in `test/notification_service_test.dart`:
1. `'buildPlannedSchedule generates sub-daily prescription alarms for owners within <= 60 cap and skips them for vets'` (Review Focus #4): pet with `intervalHours: 4, durationDays: 30` (180 doses) + inactive item + `intervalHours: 0` item -> owner schedule has `<= 60` items ordered chronologically, includes `'Tratamiento'` title, excludes inactive and 0h items; `isVet: true` produces `0` medication dose alarms.
2. `'dispatchIncomingMessageAlert records unread message once and avoids duplicates'`.

Add tests in `test/pet_sync_and_storage_test.dart`:
1. `'PetProvider sorts pinned pets first, then overdue/unread/upcoming alerts, then alphabetical'` (`PetProvider.sortPetsByPriority`).
2. `'PetProvider manages vet pin, prescription creation, message send/read, and cancels polling timer cleanly'` (Review Focus #5): mock server handles `/pets/:id/pin`, `/pets/:id/messages`, `/pets/:id/messages/read`; verify pin updates locally & remotely, prescription save marks `clinicalUpdatedAt` and reschedules notifications, message send/read updates unread count, and `dispose()` / `setActiveUser(null)` completes with zero pending timers.

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/notification_service_test.dart test/pet_sync_and_storage_test.dart`
Expected: FAIL

- [ ] **Step 3: Implement `NotificationService` prescription triggers and `PetProvider` clinical state & polling**

1. In `lib/services/notification_service.dart`:
   - Add `bool isVet = false` to `buildPlannedSchedule`, `rescheduleAllForUser`, `buildSchedulePreview`.
   - When `!isVet`, iterate active `PrescriptionItem` (`item.isActive && item.intervalHours > 0 && item.durationDays > 0`), parse `startAt`, generate upcoming occurrences (`k * intervalHours` up to `startAt + durationDays * 24h`, capping generation per item at 60 future triggers before global chronological sort & `take(maxScheduledNotifications)`).
   - Add active treatment summary items to `buildSchedulePreview` for owners.
   - Add `dispatchIncomingMessageAlert` deduplicated by `SharedPreferences` key `msg_notified_<userId>_<messageId>`.
2. In `lib/providers/pet_provider.dart`:
   - Store `_messagesByPet` (`Map<int, List<PetMessage>>`), load/save via `_storageService`, merge `payload.messages` during `_runDeltaSyncInternal()`, and trigger `dispatchIncomingMessageAlert` for newly synced unread messages where `msg.senderId != _activeUserId`.
   - Implement `sortPetsByPriority`, `sortedPets`, `unreadMessagesCountForPet`, `hasAlertsForPet`, `toggleVetPin` (call `setPetPinRemote`, require connection or throw informative `StateError` if vet offline), `savePrescription`, `togglePrescriptionItemActive`, `sendPetMessage`, `markPetMessagesRead`.
   - Add safe 20s foreground `Timer.periodic` when `_activeUserId.isNotEmpty && !Platform.environment.containsKey('FLUTTER_TEST')`; cancel it in `setActiveUser(null)` and override `dispose()`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/notification_service_test.dart test/pet_sync_and_storage_test.dart`
Expected: PASS

- [ ] **Step 5: Commit Task 3**

```bash
git add lib/services/notification_service.dart lib/providers/pet_provider.dart test/notification_service_test.dart test/pet_sync_and_storage_test.dart
git commit -m "feat(clinical): schedule sub-daily prescription alarms and add PetProvider pin/rx/message sync"
```

---

### Task 4: `PDFService` Prescriptions Integration & Individual Prescription PDF

**Files:**
- Modify: `lib/services/pdf_service.dart`
- Test: `test/ui_compliance_and_pdf_test.dart`

**Interfaces:**
- Consumes: Task 2 `Prescription`, `PrescriptionItem`.
- Produces:
  - `PDFService.buildPetPdfBytes(Pet pet, { MediaStorageService? media })` (now includes `"Récipes e Indicaciones Veterinarias"` section)
  - `PDFService.buildPrescriptionPdfBytes(Pet pet, Prescription prescription) -> Future<Uint8List>`
  - `PDFService.exportPrescriptionPdf(Pet pet, Prescription prescription) -> Future<void>`

- [ ] **Step 1: Write failing tests for prescription PDF rendering**

Add tests in `test/ui_compliance_and_pdf_test.dart`:
1. `'PDFService includes prescriptions in buildPetPdfBytes and builds standalone Unicode prescription PDF'`: create a `Pet` with a `Prescription` containing accents/emojis (`Amoxicilina 250 mg · Otitis 🐶`, `Cada 8 h durante 7 días`); verify both `buildPetPdfBytes` and `buildPrescriptionPdfBytes` return valid `%PDF-` bytes without throwing.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/ui_compliance_and_pdf_test.dart`
Expected: FAIL (`buildPrescriptionPdfBytes` undefined)

- [ ] **Step 3: Implement prescription rendering in `PDFService`**

1. Extract shared helper `_buildPrescriptionBlock(Prescription rx)` using `pdfSafeText`.
2. Render active/all `pet.prescriptions` inside `buildPetPdfBytes` (after Vacunación/Desparasitación, before Historial Médico).
3. Implement `buildPrescriptionPdfBytes(Pet pet, Prescription rx)` and `exportPrescriptionPdf(Pet pet, Prescription rx)` using `Printing.layoutPdf` / `sharePdf`.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/ui_compliance_and_pdf_test.dart`
Expected: PASS

- [ ] **Step 5: Commit Task 4**

```bash
git add lib/services/pdf_service.dart test/ui_compliance_and_pdf_test.dart
git commit -m "feat(pdf): include veterinary prescriptions in pet PDF and standalone Rx export"
```

---

### Task 5: Vet Database Dashboard, In-Card Alerts, Prescriptions & Messages UI

**Files:**
- Modify: `lib/screens/dashboard_screen.dart`
- Modify: `lib/widgets/pet_card.dart`
- Remove: `lib/widgets/reminder_card.dart` *(no longer referenced after moving alerts into `PetCard`; verify `grep` confirms 0 imports before `git rm`)*
- Modify: `lib/screens/edit_pet_screen.dart`
- Modify: `lib/screens/view_pet_screen.dart`
- Create: `lib/widgets/prescriptions_widget.dart`
- Create: `lib/widgets/pet_messages_widget.dart`
- Test: `test/ui_compliance_and_pdf_test.dart`
- Test: `test/widget_test.dart`

**Interfaces:**
- Consumes: Task 3 (`PetProvider.sortedPets`, `unreadMessagesCountForPet`, `toggleVetPin`, `savePrescription`, `sendPetMessage`, `markPetMessagesRead`), Task 4 (`PDFService.exportPrescriptionPdf`).
- Produces: Complete clinical Dashboard, `PetCard` with integrated alerts + observation pin, and `ViewPetScreen` prescriptions + owner↔vet clinical messages UI.

- [ ] **Step 1: Write failing widget tests for Vet Dashboard, `PetCard` alerts, Pinning, Prescriptions, Messaging, and Owner Edit preservation**

Add widget tests in `test/ui_compliance_and_pdf_test.dart`:
1. `'Vet Dashboard hides QR banner, always shows search bar, puts pinned and alerted pets on top inside PetCard'`:
   - Vet user with 2 pets (`Beto` al día, `Ana` with overdue vaccine + unread message, `Zoe` pinned `'Post-op'`):
     - Expect `'Panel Veterinario'` and `'Escanear QR / Ingresar Código'` NOT present (FAB `'Escanear QR'` IS present).
     - Expect search bar (`'Buscar por nombre, raza, código o indicación'`) IS visible even with 2 pets.
     - Expect order in tree: `Zoe` (pinned `'En observación'`) before `Ana` (alertas/avisos) before `Beto`.
     - Typing `'Ana'` filters list to only `Ana`.
2. `'ViewPetScreen allows vet to write a prescription, send message, and EditPetScreen owner save preserves prescriptions'` (Review Focus #1):
   - Open `ViewPetScreen` as vet -> add prescription (`'Cefalexina'`, cada `'8'` h, `'5'` días) and send message -> verify `PetProvider` stores prescription & message.
   - Open `EditPetScreen` as owner for that same pet -> edit name -> save -> verify `prescriptions` and `pinnedByVetCount` are preserved intact.

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/ui_compliance_and_pdf_test.dart test/widget_test.dart`
Expected: FAIL

- [ ] **Step 3: Implement Dashboard, `PetCard`, `EditPetScreen`, `ViewPetScreen`, `PrescriptionsWidget`, and `PetMessagesWidget`**

1. Update `lib/widgets/pet_card.dart`:
   - Accept optional `bool showPinAction = false`, `VoidCallback? onTogglePin`, `int unreadMessages = 0`, `int advanceDays = 14`.
   - Show pin button (`Icons.push_pin_rounded` / `Icons.push_pin_outlined`) when `showPinAction` is true.
   - Compute inline alert chips directly inside `PetCard` (observation badge with `pinnedNote`/`pinnedNotes`, overdue vaccine/deworming in red, upcoming in amber, active treatment item count/summary, unread messages pill).
2. Update `lib/screens/dashboard_screen.dart`:
   - Remove `_buildVetBanner` and top `ReminderCard` list + unused `reminder_card.dart` import.
   - Show search field whenever `provider.pets.isNotEmpty` (matching name, breed, `shareCode`, emergency contact name/phone, and prescription diagnoses/medicines).
   - Add filter `ChoiceChip` row (`Todos`, `En observación`, `Con alertas`, `Avisos`).
   - Render `provider.sortedPets` filtered by query & chip inside the `Wrap` of `PetCard`s.
   - Update `onTogglePin`: prompt brief optional observation note dialog when pinning (or direct pin with quick-note option) and call `provider.toggleVetPin(...)`.
3. Remove `lib/widgets/reminder_card.dart` once unreferenced (`git rm` during commit).
4. Update `lib/screens/edit_pet_screen.dart`:
   - Pass `prescriptions: List.of(_currentPet?.prescriptions ?? const [])`, `isPinned: _currentPet?.isPinned ?? false`, `pinnedNote: _currentPet?.pinnedNote ?? ''`, `pinnedByVetCount: _currentPet?.pinnedByVetCount ?? 0`, `pinnedNotes: List.of(_currentPet?.pinnedNotes ?? const [])` in `_savePet()`.
5. Create `lib/widgets/prescriptions_widget.dart` & `lib/widgets/pet_messages_widget.dart`, and wire them into `lib/screens/view_pet_screen.dart`:
   - Observation status chip/action at top of `ViewPetScreen` (vet can toggle pin + edit note; owner sees badge).
   - `PrescriptionsWidget`: displays prescriptions + doses/intervals; if `isVet`, shows **"+ Nuevo Récipe"** dialog/sheet (diagnosis, generalNotes, items with medicine, dose, interval selector `[0, 4, 6, 8, 12, 24, 48]`, days `1..60`, start date/time) and toggle active/inactive per item; button **"PDF"** per prescription.
   - `PetMessagesWidget`: displays chronological thread for `pet.id`, empty/unlinked state prompt if owner has no linked vet, input field (`maxLength: 500`, properly disposed `TextEditingController`), Send button calling `provider.sendPetMessage`, and auto-marks read on interaction.

- [ ] **Step 4: Run full verification across Flutter and Server**

Run:
- `node --test server/test/*.test.js`
- `flutter analyze`
- `flutter test`
Expected: All server tests PASS, `flutter analyze` 0 issues, all Flutter tests PASS.

- [ ] **Step 5: Commit Task 5**

```bash
git rm lib/widgets/reminder_card.dart
git add lib/screens/dashboard_screen.dart lib/widgets/pet_card.dart lib/screens/edit_pet_screen.dart lib/screens/view_pet_screen.dart lib/widgets/prescriptions_widget.dart lib/widgets/pet_messages_widget.dart test/ui_compliance_and_pdf_test.dart test/widget_test.dart
git commit -m "feat(ui): redesign vet database dashboard, pet card alerts, prescriptions, and clinical messages"
```
