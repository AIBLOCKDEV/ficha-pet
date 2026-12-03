# Plan de Implementación — Ficha Pet v2.4 Firebase (Enfoque A)

1. **MCP & Documentación base:** Configurar `firebase` MCP en `/Users/renly/.gemini/antigravity/mcp_config.json`, registrar especificación/plan en `main` y crear rama `feat/firebase-integration-v2.4`.
2. **Aprovisionamiento Firebase CLI (`npx -y firebase-tools@latest`):**
   - Crear proyecto `"Ficha Pet"`, crear Firestore `(default)` Standard en `us-central1`, habilitar Email/Password Auth, registrar apps iOS (`com.fichapet.app`), Android (`com.fichapet.app`) y Web, descargar `GoogleService-Info.plist` y `google-services.json`, generar `.firebaserc`, `firebase.json` y `firestore.indexes.json`.
3. **Reglas de Seguridad (`firestore-rules-author`):**
   - Delegar `firestore.rules` al subagente `firestore-rules-author` garantizando inmutabilidad de datos veterinarios, aislamiento de `admins` y `internal/notes`, bloqueo a cuentas suspendidas y validación estricta de payloads; desplegar con `deploy --only firestore`.
4. **Integración Flutter (TDD):**
   - Añadir `firebase_core`, `firebase_auth`, `cloud_firestore` y configurar Android Google Services plugin + `lib/firebase_options.dart`.
   - Escribir tests en `test/firestore_mapper_test.dart` (Red -> Green) para `lib/services/firestore_mapper.dart`.
   - Implementar `lib/services/firebase_api_service.dart` y conectar `AppConfig`, `AuthProvider`, `AuthScreen`, `ProfileScreen`, `LegalPrivacyScreen` y `lib/main.dart`.
5. **Admin Console en Firebase Hosting (TDD):**
   - Portar exportador AI anonimizado a `hosting_admin/ai_dataset_web.js` con tests en `hosting_admin/ai_dataset_web.test.js`.
   - Construir UI estática CSP-estricta en `hosting_admin/` con SDKs same-origin de Hosting, desplegar con `deploy --only hosting` y verificar HTTP 200.
6. **Auditoría, Merge y Verificación Final:**
   - Auditoría de seguridad con `pro`, merge `--ff-only` a `main`, y ejecución fresca de tests Node, `flutter analyze`, `flutter test` y `flutter build ios`.
