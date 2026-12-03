# Ficha Pet v2.4 — Migración a Firebase (Enfoque A · Plan Spark)

**Fecha:** 2026-12-03
**Objetivo:** Conectar la app Flutter y el panel web de administración a un proyecto nuevo de Firebase llamado **"Ficha Pet"** en la región **`us-central1`**, usando únicamente servicios gratuitos del plan Spark (sin tarjeta ni Blaze):
- **Firebase Authentication** (Email/Password)
- **Cloud Firestore** edición Standard `(default)` en `us-central1`
- **Firebase Hosting** para la consola web `/admin` (`https://<PROJECT_ID>.web.app`)

## Arquitectura de Colecciones en Firestore
1. `admins/{uid}`: lectura propia (`uid == auth.uid`), escritura cliente bloqueada (`false`). Controla acceso de administración.
2. `users/{uid}`: perfil de usuario (`id`, `name`, `email`, `phone`, `role` owner/vet, `clinicName`, `avatarBase64 <= 300KB`, `themeSeedIndex`, `themeMode`, `pushEnabled`, `advanceDays`, `isSuspended`, `createdAt`, `updatedAt`).
3. `pets/{petId}`: ficha de mascota sin blobs pesados de exámenes (almacenados en subcolección para no exceder 1 MiB por documento). Separa `ownerMedicalHistory` / `vetMedicalHistory` y `vetExamsMeta` / `clinicalLocks` / `prescriptions` para garantizar inmutabilidad matemática de registros veterinarios desde `firestore.rules`.
4. `pets/{petId}/exams/{examId}`: exámenes adjuntos comprimidos (`<= 700KB`), con `authorRole` (`owner` vs `vet`).
5. `pets/{petId}/vet_pins/{vetId}`: anclaje/observación clínica privada por veterinario.
6. `pets/{petId}/messages/{msgId}`: mensajería bidireccional clínica dueño–veterinario.
7. `share_codes/{shareCode}`: índice de vinculación por QR (`petId`, `ownerId`, `updatedAt`) sin exponer listado global de mascotas.
8. `support_tickets/{ticketId}` + `support_tickets/{ticketId}/internal/notes`: sugerencias y soporte de veterinarios/dueños; las notas internas del equipo viven en la subcolección `internal` protegida solo para `admins`.
9. `telemetry_events/{eventId}`: telemetría sanitizada (solo escritura cliente autenticado, lectura solo `admins`).

## Estrategia Offline y Tests
- `FirebaseApiService extends ApiService` implementa todo el contrato remoto contra Firebase Auth + Cloud Firestore con mapeo puro testeado en `FirestoreMapper`.
- `AppConfig.useFirebase` (activo por defecto; desactivable con `--dart-define=USE_LOCAL_SERVER=true`) permite mantener los tests unitarios/widget HTTP existentes 100% funcionales sin conexión.
- En Firebase Spark sin Cloud Functions, el restablecimiento de contraseña desde `/admin` utiliza `firebase.auth().sendPasswordResetEmail(email)` de Firebase Auth.
