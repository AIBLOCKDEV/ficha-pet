# Ficha Pet v2.1 — Especificación de Diseño: Seguridad, Offline-First + SQLite Sync, Capacidades Nativas Android/iOS y Preparación para Tiendas

**Fecha:** 2026-11-30  
**Estado:** Pendiente de aprobación del usuario  
**Identificador de aplicación:** `com.fichapet.app`  
**Alcance:** App móvil Flutter (Android e iOS) + Backend Node.js (`server/`)

---

## 1. Intención y Propósito

Dejar **Ficha Pet** segura, estable, funcional y sin brechas de privacidad para:
1. Instalar y probar en teléfonos físicos reales (**Android** y **iPhone**) conectados por **Wi-Fi local** al servidor corriendo en Mac (`http://<IP_LAN_MAC>:3000/api`).
2. Desplegar el backend posteriormente en un **VPS** con HTTPS mediante un único contenedor (`docker compose up -d`).
3. Publicar en **Google Play Store** y **Apple App Store** sin retrabajo arquitectónico ni rechazos por seguridad, funcionalidad incompleta o políticas de privacidad.

---

## 2. Objetivos, No-Objetivos y Anti-Objetivos

### Objetivos (Goals)
- **Endurecimiento integral de seguridad (cliente y servidor):** autenticación JWT con expiración y verificación obligatoria en todos los endpoints protegidos, hashing fuerte de contraseñas con sal aleatoria por usuario, RBAC estricto dueño/veterinario, almacenamiento cifrado de tokens en dispositivo y aislamiento estricto de datos por cuenta.
- **Arquitectura Offline-First con sincronización real:** almacenamiento local aislado por usuario fuera de `SharedPreferences`, manejo de imágenes en archivos locales comprimidos, y reconciliación bidireccional que soporte altas, ediciones, eliminaciones reales (sin mascotas "zombis") y desvinculación/revocación de veterinarios.
- **Capacidades nativas reales en Android e iOS:**
  - Generación y configuración completa del proyecto **`ios/`** (`com.fichapet.app`, `Info.plist`, `PrivacyInfo.xcprivacy`, pods).
  - **Notificaciones locales nativas** (`flutter_local_notifications` + `timezone` + `flutter_timezone`) con solicitud de permisos en Android 13+ e iOS, hitos anticipados (`30, 21, 14, 7, 3, 2, 1, 0` días dentro de `advanceDays`) y repetición cada 48 h en eventos vencidos.
  - **Escáner QR real con cámara** (`mobile_scanner`) + entrada manual de código aleatorio `FP-XXXXXXXX`.
- **Cumplimiento de políticas de Google Play y App Store:** flujo in-app de **Eliminar cuenta y datos**, pantalla/modal de **Política de Privacidad y Aviso Veterinario**, íconos definitivos (`1024x1024` RGB sin canal alfa para iOS + Adaptive Icons para Android) y separación estricta entre modo desarrollo (`DEV_MODE`) y build limpio de tienda (`Release`).

### No-Objetivos (Non-Goals)
- Notificaciones Push remotas vía Firebase (FCM / APNs).
- Almacenamiento de archivos en object storage externo (S3 / Cloudflare R2).
- Subida efectiva a Google Play Console o App Store Connect en esta etapa (primero se instala y valida en dispositivos físicos locales).
- Soporte o compilación para plataformas **Web** o **Windows** en v2.1 (el alcance de esta versión es **Android, iOS y `flutter test` en host**).

### Anti-Objetivos (Anti-Goals)
- Bloquear la lectura o edición de fichas médicas cuando el teléfono no tiene internet o el servidor local está apagado.
- Mantener endpoints sin token verificado, contraseñas con sal fija, fugas de mascotas de otros usuarios del dispositivo o códigos QR secuenciales predecibles.
- Requerir una infraestructura compleja multi-contenedor en el VPS.

---

## 3. Restricciones (Constraints)

- **Flutter / Dart:** `sdk: '>=3.3.0 <4.0.0'`, versiones de dependencias fijadas (sin `any` en `pubspec.yaml`).
- **Identificadores nativos:** `applicationId` (Android) y `CFBundleIdentifier` / `PRODUCT_BUNDLE_IDENTIFIER` (iOS) = `com.fichapet.app`.
- **Backend:** Node.js `>=22` (`node:22-alpine` en Docker, ejecutando como usuario no-root `node`), utilizando **`node:sqlite` (`DatabaseSync`)** nativo sin dependencias de compilación C++.
- **Conectividad LAN vs Producción:**
  - En pruebas físicas con `DEV_MODE=true` (`kDebugMode || bool.fromEnvironment('DEV_MODE')`), los teléfonos deben poder conectarse a `http://<IP_LAN_MAC>:3000/api` por Wi-Fi local.
  - En builds de producción (`DEV_MODE=false`), la app exige `https://`, bloquea HTTP en texto plano, y oculta botones Demo, carga de mascota de ejemplo y editor de URL del servidor.
- **Límite de notificaciones locales en iOS (64 pendientes máximo):** programar únicamente los hitos futuros dentro de `advanceDays` y una ventana rodante de las próximas **10 ocurrencias** cada 48 h por evento vencido, refrescada al abrir la app o modificar fechas.

---

## 4. Enfoques Evaluados (Approaches)

### Enfoque A — Offline-First en el teléfono + Sincronización con Servidor Node/SQLite *(Elegido)*
- El teléfono persiste sus datos aislados por usuario y almacena imágenes comprimidas como archivos en su almacenamiento interno, permitiendo uso completo sin señal.
- Cuando hay conectividad (Mac por Wi-Fi hoy, VPS mañana), sincroniza altas, ediciones, borrados y desvinculaciones contra el backend Node.js + SQLite.
- **Trade-off:** Las imágenes viajan codificadas en Base64 dentro de las sincronizaciones JSON (mitigado con compresión estricta, tope por imagen de `600 KB`, máximo `10` exámenes por mascota, sincronización individual por mascota y límite máximo del servidor de `15 MB`).

### Enfoque B — Online-First dependiente del servidor + subida `multipart` *(Descartado)*
- El servidor SQLite sería la única fuente de verdad y las imágenes se subirían por endpoints binarios separados.
- **Por qué no encaja:** Impide registrar o editar fichas en veterinarias sin señal o cuando el servidor local del Mac no está encendido, y añade complejidad innecesaria antes de lanzar al VPS.

---

## 5. Decisiones Confirmadas por el Usuario

1. Arquitectura **Enfoque A** (Offline-First en el teléfono + sincronización contra servidor propio).
2. Comenzar con **servidor local en Mac** e instalación directa en **teléfonos físicos Android e iOS**, dejando el backend listo para migrar después a un **VPS** con Docker.
3. Alertas implementadas mediante **notificaciones locales programadas** en el dispositivo (sin Firebase).
4. Cumplimiento completo de requisitos de **Google Play y App Store** preparado desde esta fase, dejando la publicación en tiendas para después de las pruebas en dispositivos físicos.

---

## 6. Arquitectura y Decisiones Técnicas (Design & Engineering Calls)

### 6.1 Backend (`server/`)

#### Persistencia SQLite (`node:sqlite`)
- Reemplaza la lectura/escritura síncrona de `data/ficha_pet_db.json` por `data/ficha_pet.sqlite` usando `DatabaseSync` de `node:sqlite`.
- Configuración al iniciar: `PRAGMA journal_mode = WAL;`, `PRAGMA foreign_keys = ON;`, `PRAGMA busy_timeout = 5000;`.
- Esquema basado en `schema.sql` adaptado a SQLite (`users`, `pets`, `vet_patients`) más tabla `deleted_pets` (o tombstone ligero `{ pet_id, owner_id, deleted_at }`) para evitar resurrección de mascotas eliminadas en sincronizaciones offline de otro dispositivo.
- **Llamada de ingeniería (migración/columna nueva):** `pets` añade columna `share_code TEXT NOT NULL UNIQUE` y `updated_at TEXT NOT NULL`. Si existe un `ficha_pet_db.json` heredado en desarrollo, no se rompe el arranque; se ignora o migra opcionalmente de forma segura si la DB SQLite está vacía.

#### Secretos y Contraseñas
- **Eliminación de secretos hardcodeados:** se elimina `'ficha_pet_production_secret_2026'` de `server.js` y `docker-compose.yml`.
  - Si `NODE_ENV=production`: `JWT_SECRET` es **obligatorio** (`>= 32` caracteres); si falta o es corto, el servidor aborta el arranque con error explícito.
  - En desarrollo local (`NODE_ENV !== 'production'`): si `JWT_SECRET` no está definido, se genera una clave aleatoria de 32 bytes persistida en `server/data/.dev_jwt_secret` (excluida de git).
- **Hashing de contraseñas:** el cliente envía la contraseña en texto plano sobre TLS (o LAN en dev) con longitud mínima de **8 caracteres** (llamada de ingeniería para producción/tiendas; se mantiene compatibilidad de pruebas ajustando los tests a `>= 8` caracteres). El servidor hashea con `crypto.scryptSync(password, salt, 64, { N: 16384, r: 8, p: 1 })` con sal aleatoria de 16 bytes (`scrypt$<saltHex>$<hashHex>`) y compara con `crypto.timingSafeEqual`.

#### Autenticación JWT y Control de Acceso (RBAC)
- Tokens JWT estándar HMAC-SHA256 (`header.payload.signature` con `alg: "HS256"`, `typ: "JWT"`, `sub`, `role`, `iat`, `exp` de **30 días**).
- Middleware `requireAuth(req)`: obligatorio en todos los endpoints excepto `GET /api/health`, `POST /api/auth/register`, `POST /api/auth/login`.
- El servidor obtiene el actor exclusivamente desde `req.auth.userId` y `req.auth.role` (jamás desde `req.body.userId`, `req.body.ownerId`, `req.body.vetId` o `req.query.userId`).

#### Contrato REST
- `GET /api/health`: responde `{ status: "ok", service: "ficha-pet-api", version: "2.1.0" }` (sin exponer conteos globales de usuarios ni mascotas).
- `POST /api/auth/register`: valida nombre, email, contraseña `>= 8` chars, `role` (`'owner' | 'vet'`). Devuelve `201 { token, user }` o `409` si el correo existe.
- `POST /api/auth/login`: valida credenciales, devuelve `200 { token, user }` o `401`.
- `GET /api/users/me`: devuelve perfil del usuario autenticado.
- `PUT /api/users/me`: lista blanca estricta de campos editables (`name`, `phone`, `clinicName`, `avatarBase64`, `themeSeedIndex`, `themeMode`, `pushEnabled`, `advanceDays`). Nunca permite cambiar `id`, `email`, `role` ni `password_hash`.
- `DELETE /api/users/me`: elimina la cuenta del usuario autenticado y en cascada sus mascotas y vínculos veterinarios (devuelve `200 { deleted: true }`).
- `GET /api/pets`: devuelve mascotas donde `owner_id = req.auth.userId` o existe fila en `vet_patients` para `vet_id = req.auth.userId`.
- `PUT /api/pets/:id`:
  - Si `req.auth.userId === pet.owner_id`: puede crear (si no existe) o actualizar todos los campos (incluyendo `shareCode` si lo regeneró), preservando `owner_id`.
  - Si `req.auth.role === 'vet'` y está vinculado en `vet_patients`: solo puede actualizar campos clínicos (`weight`, `lastVaccineDate`, `nextVaccineDate`, `vaccineType`, `lastDewormingDate`, `nextDewormingDate`, `dewormingProduct`, `medicalHistory`, `weightHistory`, `files`), nunca `ownerId`, `shareCode` ni desvincular a otros.
  - Cualquier otro usuario recibe `403`.
- `DELETE /api/pets/:id`:
  - Si es el dueño: elimina la mascota de `pets`, registra tombstone en `deleted_pets` y elimina sus vínculos en `vet_patients`.
  - Si es un veterinario vinculado: elimina únicamente su fila en `vet_patients` (desvinculación).
  - Si no tiene permiso: `403` (o `404` si no existe).
- `POST /api/pets/sync`: recibe `{ deletedIds: int[], since?: string }`. Aplica borrados autorizados del dueño en `pets`/`deleted_pets`/`vet_patients` y devuelve `{ pets: Pet[], deletedIds: int[], serverTime: string }` con los cambios autoritativos del usuario desde `since` (o todos si `since` se omite). Las altas/actualizaciones de mascotas modificadas (`dirtyPetIds`) se envían por `PUT /api/pets/:id` para evitar exceder el límite por petición.
- `POST /api/vet/link`: requiere `req.auth.role === 'vet'`. Busca por `shareCode` (`FP-XXXXXXXX`), inserta en `vet_patients (vet_id, pet_id)` y devuelve `200 { pet }`.
- `DELETE /api/pets/:id/vets/:vetId`: permite que el dueño revoque a cualquier `vetId` vinculado, o que un veterinario se desvincule a sí mismo (`vetId === req.auth.userId`).

#### Hardening y Docker
- Rate limiting en memoria por IP: máximo **20 peticiones / 15 minutos** en `/api/auth/*` y `/api/vet/link`.
- `CORS_ORIGIN` configurable por variable de entorno (en producción no `*` abierto si se usa web; en apps móviles nativas no aplica CORS de navegador, pero se restringe en servidor).
- Límite de cuerpo JSON: `15 MB`; respuesta `413` controlada y cierre limpio de stream.
- Manejo de errores: las excepciones internas se registran en consola del servidor y responden `500 { error: "Error interno del servidor" }` sin filtrar stack traces ni mensajes de SQLite.
- `Dockerfile`: basado en `node:22-alpine`, ejecuta como usuario `node` (no root) con permisos sobre `/usr/src/app/data`.

---

### 6.2 Modelo de Datos y Código QR Clínico

- **Identificadores `Pet.id`:** generados con `Random.secure()` dentro del rango positivo de 53 bits seguro para JavaScript/JSON (`1..9007199254740991`), evitando colisiones entre dispositivos creados offline al mismo milisegundo.
- **Código clínico `shareCode`:** campo persistido en `Pet` y en SQLite con formato `FP-XXXXXXXX` (8 caracteres aleatorios de alfabeto sin ambigüedad `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` generados con `Random.secure()`), eliminando la derivación predecible desde el ID.
  - El dueño puede ver el QR/código, copiarlo, **regenerar el código clínico** (invalidando capturas viejas para nuevas vinculaciones) y **revocar individualmente a veterinarios vinculados** desde `ViewPetScreen`.
- **Registro inicial y primer login en dispositivo:** requieren conectividad con el servidor (`POST /api/auth/register` / `POST /api/auth/login`) para garantizar unicidad de correo, roles válidos y emisión de JWT. Una vez autenticado en el dispositivo, la app funciona **100% offline** (login local posterior con verificador PBKDF2, ver/crear/editar/eliminar mascotas, PDF y notificaciones locales). Al no existir datos de producción v2.0, v2.1 inicia con esquema limpio de autenticación (sin compatibilidad legacy con hashes SHA-256 de sal fija ni contraseñas `< 8` caracteres).
- **Expiración de JWT (30 días / `401` al sincronizar):** si el token expira mientras hay cambios locales pendientes, **no** se cierra la sesión destructivamente ni se borran los datos locales; `AuthProvider` marca `needsReauth = true` y muestra un aviso no destructivo para volver a ingresar la contraseña y reanudar la sincronización.
- **Vinculación QR de veterinarios (`POST /api/vet/link`):** es estrictamente **online** (requiere conexión al servidor y que la mascota del dueño ya esté sincronizada con su `shareCode` actual). Si el veterinario no tiene conexión, la UI muestra un aviso claro sin buscar en cuentas locales del mismo teléfono.
- **Partición de campos Dueño vs. Veterinario y resolución de conflictos:**
  - `Pet` mantiene dos marcas temporales UTC: `ownerUpdatedAt` (para `name`, `type`, `birthday`, `gender`, `breed`, `chip`, `emergencyContact`, `files.petImage`, `shareCode`) y `clinicalUpdatedAt` (para `weight`, `lastVaccineDate`, `nextVaccineDate`, `vaccineType`, `lastDewormingDate`, `nextDewormingDate`, `dewormingProduct`, `files.vaccineCard`, `medicalHistory`, `weightHistory`, `files.exams`).
  - En `EditPetScreen`, si `isLinkedPatient == true` (veterinario editando paciente vinculado), los campos del dueño se muestran en **solo lectura**.
  - En backend (`PUT /api/pets/:id`), si el actor es un veterinario vinculado, el servidor **descarta silenciosamente** cambios en campos del dueño y aplica actualización solo a campos clínicos bajo `clinicalUpdatedAt` (Last-Write-Wins por grupo de campos). Si el dueño revocó al veterinario, el servidor responde `403` y el cliente elimina esa ficha de la caché local del veterinario informando la revocación.
- **Límite de tamaño en imágenes y sincronización sin error `413`:**
  - `MediaStorageService` comprime al capturar a máximo `900px` (avatar) y `1200px` (carnet/exámenes) en JPEG calidad `70`, con tope de **`600 KB` binarios (~`800 KB` Base64)** por archivo y un máximo de **10 exámenes** por mascota en `ExamsWidget`.
  - Para evitar payloads gigantes en un solo request, las mascotas modificadas (`dirtyPetIds`) se envían individualmente vía `PUT /api/pets/:id` (límite del servidor **`15 MB`**), y `POST /api/pets/sync` se usa para enviar `deletedIds` y solicitar únicamente mascotas con `updated_at > since` (delta sync).

---

### 6.3 Cliente Flutter: Seguridad, Almacenamiento y Estabilidad (`lib/`)

#### Configuración de Entorno (`AppConfig`)
- `DEV_MODE`: `kDebugMode || const bool.fromEnvironment('DEV_MODE', defaultValue: false)`.
- `API_BASE_URL`: `const String.fromEnvironment('API_BASE_URL', defaultValue: '')`.
- **Comportamiento:**
  - En `DEV_MODE == true`: permite configurar la URL del servidor LAN (`http://192.168.x.x:3000/api`) desde Perfil, muestra indicador de entorno de desarrollo y mantiene los botones de acceso rápido Demo (con contraseñas de prueba `>= 8` chars) y la opción de cargar mascota de ejemplo.
  - En `DEV_MODE == false` (build de tienda): exige URL `https://` configurada por `--dart-define=API_BASE_URL=https://...`, oculta completamente los botones Demo, la mascota de ejemplo y el diálogo de edición de URL del servidor.

#### Almacenamiento Seguro y Autenticación (`AuthProvider` + `SecureSessionStorage`)
- `flutter_secure_storage` (Keychain en iOS / EncryptedSharedPreferences-Keystore en Android) almacena:
  - JWT de sesión (`auth_token`).
  - ID del usuario activo (`active_user_id`).
  - Verificador offline por usuario: `{ saltBase64, hashBase64 }` calculado con PBKDF2-HMAC-SHA256 (o 10,000 rondas SHA-256 con sal aleatoria de 16 bytes si no hay librería PBKDF2 dedicada, usando `crypto` existente; **llamada de ingeniería:** usar PBKDF2-HMAC-SHA256 implementado sobre `Hmac(sha256, ...)` de `package:crypto` con 10,000 iteraciones y sal aleatoria de 16 bytes).
- **Corrección del bypass de login:** si el verificador offline no existe o no coincide, el login offline **siempre falla** con error de credenciales.
- **Distinción HTTP vs Offline (`ApiService`):**
  - `ApiResult<T>` distingue claramente `ok`, `unauthorized (401)`, `conflict (409)`, `forbidden (403)`, `validationError (400/422)` y `networkUnavailable` (timeout / `SocketException`).
  - Errores `4xx` del servidor se propagan al usuario y **nunca** crean cuentas fantasma locales ni permiten saltar contraseña.
- **Sincronización de perfil:** `AuthProvider.updateProfile()` guarda localmente y sincroniza cambios permitidos vía `PUT /api/users/me` cuando hay conectividad.
- **Eliminación de cuenta:** `AuthProvider.deleteAccount()` requiere token válido y conectividad con el servidor para ejecutar `DELETE /api/users/me` (si el servidor no responde o la sesión expiró, informa que debe conectarse/reautenticarse para asegurar la eliminación completa de sus datos remotos, cumpliendo Apple Guideline 5.1.1(v) y Google Play). Una vez confirmada la baja en el servidor, elimina todos los datos locales de ese `userId` (mascotas, estado de sync, medios, inbox de notificaciones y credenciales seguras) y cancela sus notificaciones locales.

#### Aislamiento de Mascotas y Gestión de Imágenes (`StorageService` + `MediaStorageService`)
- **Cero fugas entre cuentas:** se elimina `unlinkedPetsInDevice` y su lista en el diálogo QR. Cada usuario tiene su archivo aislado `<appSupportDir>/ficha_pet/pets_<userId>.json` y su estado de sincronización `<appSupportDir>/ficha_pet/sync_<userId>.json` (`dirtyPetIds`, `deletedPetIds`).
  - Al iniciar sesión por primera vez tras actualizar desde v2.0, un migrador único mueve las mascotas de `SharedPreferences` (`allPetsData`) correspondientes a cada `ownerId` a su archivo aislado, extrae sus imágenes Base64 a archivos en disco y limpia la clave legacy.
- **Imágenes en disco y caché:**
  - Al seleccionar foto de mascota, carnet de vacunación o examen con `image_picker`, se comprime (máx. `900px` para avatar, `1200px` para carnets/exámenes, calidad JPEG `70`, límite `600 KB` binarios) y se guarda en `<appSupportDir>/ficha_pet/media/<userId>/<uuid>.jpg`.
  - El modelo `PetFiles` soporta tanto rutas locales (`localPath`) como `data:` Base64 al serializar para sync/backup JSON; al recibir una mascota sincronizada con Base64 desde el servidor, se decodifica a archivo local una sola vez.
  - El widget de renderizado (`PetMediaImage` / actualización de `Base64Image`) cachea bytes decodificados o usa `Image.file` directamente, eliminando `base64Decode` en `build()`.

#### Estabilidad de UI y PDF
- **Provider seguro:** en `main.dart`, evitar `await` con `notifyListeners()` ejecutándose síncronamente dentro de `ChangeNotifierProxyProvider.update`; usar cambio de usuario diferido vía `scheduleMicrotask` o comparación idempotente que notifique solo tras el frame cuando cambie el `userId`.
- **Limpieza de memoria:** extraer los formularios de diálogo que usan `TextEditingController` a `StatefulWidget` locales (o hacer `.dispose()` seguro tras cerrar la ruta) en `DashboardScreen`, `ProfileScreen`, `ViewPetScreen`, `ExamsWidget` y `CareAssistantWidget`.
- **PDF con soporte Unicode completo:** en `PDFService`, cargar fuentes Google (`PdfGoogleFonts.nunitoRegular()` / `PdfGoogleFonts.nunitoBold()` desde `printing` con fallback seguro) para soportar tildes, `ñ`, símbolos clínicos y evitar excepciones de Latin-1 al exportar notas con caracteres especiales.

---

### 6.4 Capacidades Nativas, Plataformas y Cumplimiento de Tiendas

#### Notificaciones Locales Nativas (`NotificationService` + `LocalNotificationAdapter`)
- Paquetes: `flutter_local_notifications` + `timezone` + `flutter_timezone`.
- Canal Android: `ficha_pet_reminders` (importancia alta, vibración y sonido).
- Permisos: solicitud explícita en tiempo de ejecución en Android 13+ (`requestNotificationsPermission()`) e iOS (`requestPermissions(alert: true, badge: true, sound: true)`) al activar alertas o pulsar probar.
- **Reglas de programación (hora local 09:00 AM):**
  - Si `pushEnabled == false`, cancela todas las notificaciones programadas del usuario.
  - Para cada fecha (`nextVaccineDate`, `nextDewormingDate`):
    - **Eventos futuros dentro de `advanceDays`:** programa notificaciones en los hitos `{30, 21, 14, 7, 3, 2, 1, 0}` días antes cuya fecha aún no haya pasado.
    - **Eventos vencidos (`daysLeft < 0`):** programa una ventana rodante de las próximas **10 notificaciones** cada **48 horas** (`+2, +4, ..., +20` días), manteniendo siempre el total bajo el límite de 64 notificaciones pendientes de iOS y reprogramando al abrir/editar.
  - **Botón "Enviar / Probar Push ahora":** dispara inmediatamente una notificación local real del sistema operativo además de actualizar la bandeja in-app.
- `AndroidManifest.xml`: incluye `ScheduledNotificationBootReceiver` y `ScheduledNotificationReceiver` de `flutter_local_notifications` (sin `android.permission.SCHEDULE_EXACT_ALARM` restringido; usando programación inexacta amigable con Play Store, salvo que sea estrictamente necesario).

#### Escáner QR Real con Cámara
- Paquete: `mobile_scanner`.
- Nueva pantalla `QrScannerScreen`: vista de cámara en vivo con marco guía, botón de linterna, manejo amigable de permiso denegado (botón para abrir ajustes de la app) y campo inferior/pestaña para ingreso manual de código `FP-XXXXXXXX`.
- En `Info.plist` (iOS) y `AndroidManifest.xml` (Android), el permiso de cámara justifica tanto fotografías de la mascota/carnet como escaneo del código QR clínico.

#### Configuración iOS (`ios/`)
- Generada con `flutter create --platforms=ios --org com.fichapet .` y revisada en `ios/Runner/`:
  - `CFBundleIdentifier`: `com.fichapet.app`, `CFBundleDisplayName`: `Ficha Pet`.
  - `IPHONEOS_DEPLOYMENT_TARGET`: `14.0` (compatible con `mobile_scanner` y `flutter_local_notifications` modernos).
  - `Info.plist`:
    - `NSCameraUsageDescription`: *"Ficha Pet necesita acceso a la cámara para fotografiar a tu mascota, su carnet de vacunación y escanear códigos QR clínicos."*
    - `NSPhotoLibraryUsageDescription`: *"Ficha Pet necesita acceso a tu galería para adjuntar fotos de tu mascota, carnet de vacunas y exámenes médicos."*
    - `NSPhotoLibraryAddUsageDescription`: *"Ficha Pet necesita permiso para guardar imágenes o documentos generados de tu mascota."*
    - `LSApplicationQueriesSchemes`: `['tel']`.
    - `NSAppTransportSecurity`: `NSAllowsLocalNetworking = true` (permite probar contra el Mac en LAN local sin debilitar conexiones externas HTTPS en App Store).
  - `ios/Runner/PrivacyInfo.xcprivacy`: declara acceso a `NSPrivacyAccessedAPICategoryUserDefaults` (motivo `CA92.1`), `NSPrivacyAccessedAPICategoryFileTimestamp` (motivo `C617.1`) y `NSPrivacyAccessedAPICategorySystemBootTime` / `DiskSpace` si es requerido por los plugins.

#### Configuración Android (`android/`)
- `android/app/src/main/AndroidManifest.xml`:
  - `android:allowBackup="false"`, `android:fullBackupContent="false"`.
  - `networkSecurityConfig` en variante `debug` (o controlado por build flag Gradle) permitiendo tráfico HTTP solo a IPs locales / desarrollo; el build `release` bloquea cleartext (`usesCleartextTraffic="false"`).
- `android/app/build.gradle.kts`:
  - `minSdk = 23` (requerido por `flutter_secure_storage` / `mobile_scanner`).
  - En `release`: habilita `isMinifyEnabled = true`, `isShrinkResources = true` + `proguard-rules.pro` con reglas keep seguras para Flutter/plugins.
  - Firma `release`: si falta `key.properties` en un build de publicación, falla explícitamente salvo que se pase `-PallowDebugSigning=true` para pruebas locales de APK en teléfono físico.
- Remover `android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java` del tracking de Git y añadirlo a `.gitignore` si Flutter lo regenera en `java/` o `kotlin/`.

#### Arte Visual, Íconos y Pantallas Legales para Tiendas
- **Íconos definitivos:** a partir de `assets/images/logo.png` / `logo_mark.png`, generar mediante script reproducible:
  - Ícono maestro `1024x1024` RGB opaco (fondo blanco/marca sólido, sin canal alfa) para iOS (`AppIcon.appiconset`) y Play Store.
  - Adaptive Icon para Android (`mipmap-anydpi-v26/ic_launcher.xml` con `background` + `foreground` y densidades `mdpi..xxxhdpi`).
- **Legal y Cumplimiento:**
  - Nueva pantalla `LegalPrivacyScreen` (accesible desde `AuthScreen` y `ProfileScreen`) con:
    - Política de Privacidad clara (qué datos se guardan, uso de cámara/galería/notificaciones, eliminación de cuenta, contacto) + enlace web opcional configurable cuando subas tu dominio.
    - Aviso médico/veterinario explícito indicando que el asistente de cuidado es orientativo y no sustituye consulta veterinaria profesional.

---

## 7. Decisiones Delegadas al Implementador (What's Left to the Builder)

- Nombres exactos de archivos/clases internas de soporte (p. ej. `app_config.dart`, `media_storage_service.dart`, `local_notification_adapter.dart`, `qr_scanner_screen.dart`, `legal_privacy_screen.dart`).
- Diseño visual detallado de `QrScannerScreen` y `LegalPrivacyScreen` respetando `AppTheme` (Material 3).
- Estructura interna de limpieza del Map de rate-limiting en memoria y partición de archivos de test en `test/` y `server/test/`.
- Detalles de migración automática de mascotas legacy desde `SharedPreferences` al nuevo almacenamiento aislado.
