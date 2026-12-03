# Plan de Implementación — FichaPet v2.3 (Soporte en App + Web `/admin` + Data IA)

- **Rama de trabajo:** `feat/admin-support-ai-v2.3` desde `main` (`f2fbe1e`).
- **Disciplina:** TDD estricto (Rojo → Verde → Refactor) y verificación completa antes de cada commit y antes de fusionar `--ff-only` en local `main`.

## Tareas
1. **Backend v2.3 (`server/`):**
   - `server/security.js`: `resolveAdminCredentials`, `generateTemporaryPassword`.
   - `server/schema.sql` & `server/db.js`: tablas `support_tickets`, `telemetry_events`, columna `users.is_suspended`, migración idempotente, PII scrub al eliminar cuentas, CRUD admin de usuarios/vínculos/tickets/telemetría.
   - `server/ai_dataset.js`: `buildClinicalDataset`, `buildFeedbackDataset`, `serializeJsonl`, `serializeCsv` con limpieza PII e inyección de fórmulas.
   - `server/app.js` & `server/server.js`: rutas de usuario (`/api/feedback`, `/api/feedback/mine`, `/api/telemetry`), rutas admin (`/api/admin/login`, `overview`, `tickets`, `users`, `reset-password`, `pets/:id/vets/:vetId`, `telemetry`, `export/ai-dataset`), captura automática de 500s y servicio seguro de `/admin`.
   - Pruebas: `node --test server/test/*.test.js` (`server/test/admin_and_ai.test.js`).
2. **Consola Web `/admin` (`server/admin/`):**
   - `index.html`, `styles.css`, `app.js` sin scripts inline ni `innerHTML` inseguro, consumo vía `Authorization: Bearer`.
3. **App Flutter (`lib/`):**
   - `lib/models/support_ticket.dart`, `lib/services/api_service.dart`, `lib/services/telemetry_service.dart`, `lib/main.dart`, `lib/screens/feedback_support_screen.dart`, `lib/screens/profile_screen.dart`, `lib/screens/legal_privacy_screen.dart`.
   - Pruebas: `flutter analyze` y `flutter test` (`test/feedback_and_telemetry_test.dart`).
4. **Auditoría independiente `pro`, fusión `--ff-only` a `main`, verificación final y reinicio de servidor local.**
