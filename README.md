# Ficha Pet (`com.fichapet.app`)

Aplicación **offline-first** para la gestión clínica integral de mascotas, carnet de vacunas, control de peso, exportación PDF y colaboración dueño–veterinario mediante códigos QR, respaldada por una API REST segura en **Node.js 22+ + SQLite WAL**.

---

## Características principales

### Para dueños de mascotas y clínicas veterinarias
- **Fichas médicas completas:** especie, raza, microchip, contacto de emergencia, carnet de vacunación, desparasitación, historial de consultas, evolución de peso (`fl_chart`) y hasta 10 exámenes adjuntos por mascota.
- **Colaboración Dueño ↔ Veterinario por QR:**
  - Generación de código clínico aleatorio (`FP-XXXXXXXX`) con regeneración y revocación inmediata de acceso por veterinario.
  - Escáner nativo con cámara (`mobile_scanner`) + ingreso manual.
  - **RBAC por campos:** el veterinario vinculado edita los registros clínicos (`clinicalUpdatedAt`), mientras los datos de identidad, fotos de perfil y eliminación pertenecen exclusivamente al dueño (`ownerUpdatedAt`).
- **Recordatorios locales nativos OS:** programación automática con `flutter_local_notifications` + `timezone` dentro del límite de 64 notificaciones de iOS, hitos anticipados a las `09:00` y alertas cada 48 h en fechas vencidas.
- **Exportación PDF offline Unicode:** reportes médicos generados en dispositivo con fuentes Roboto embebidas (`assets/fonts/`).
- **Arquitectura Offline-First y medios optimizados:** aislamiento estricto de archivos locales por usuario, compresión automática de imágenes en disco (`<= 600 KB`) y sincronización delta con *tombstones* anti-resurrección.

### Seguridad y cumplimiento para tiendas (Google Play & App Store)
- **Autenticación y cifrado:** JWT HS256 con expiración (30 d), hashing `scrypt` con sal aleatoria por usuario, tokens en Keychain/Keystore (`flutter_secure_storage`), verificador offline `PBKDF2-HMAC-SHA256` (10 000 rondas), rate limiting protegido ante `X-Forwarded-For` y cierre de sesión no destructivo ante `401`.
- **Privacidad y cuentas:** pantalla in-app de **Política de Privacidad y Aviso Veterinario** y flujo real de **Eliminar mi cuenta** con borrado en cascada en SQLite y dispositivo.
- **Separación `DEV_MODE` vs. `Release`:** controles demo y URLs LAN `http://` solo activos con `--dart-define=DEV_MODE=true` (o modo debug); en `Release` se exige `https://`, TLS estricto y ofuscación R8/ProGuard.

---

## Estado por plataforma

| Plataforma | Estado actual | Notas |
| :--- | :--- | :--- |
| **Android** | Listo para pruebas y Play Store | `applicationId: com.fichapet.app`, `minSdk 24`, `compileSdk 37`, R8/ProGuard, Adaptive Icons, `allowBackup="false"`, `networkSecurityConfig`. |
| **iOS** | Listo para pruebas en dispositivo y App Store | Bundle `com.fichapet.app`, Swift Package Manager, `Info.plist` completo (`NSLocalNetworkUsageDescription`, cámara, galería), `PrivacyInfo.xcprivacy`, ícono RGB opaco `1024x1024`. |
| **Web / Windows** | En preparación (próxima iteración) | Directorios base incluidos; pendiente adaptar almacenamiento y notificaciones a navegador/escritorio. |

---

## Estructura del repositorio

```text
ficha-pet/
├── lib/
│   ├── main.dart                     # Inicialización y Provider tree
│   ├── models/                       # Pet, AppUser y modelos clínicos
│   ├── providers/                    # AuthProvider y PetProvider (sync delta + RBAC)
│   ├── screens/                      # Auth, Dashboard, Edit/View Pet, Scanner QR, Perfil, Privacidad
│   ├── services/                     # ApiService, StorageService, MediaStorage, LocalNotifications, PDF, QR, SecureSessionStorage
│   ├── utils/                        # AppConfig (DEV_MODE / HTTPS), AppTheme, DateUtils, PetLabels
│   └── widgets/                      # Tarjetas, gráficos de peso, imágenes cacheadas, diálogo de servidor DEV
├── server/
│   ├── server.js                     # Entrada HTTP del servidor API v2.1
│   ├── app.js                        # Rutas REST, auth Bearer, RBAC y sincronización delta
│   ├── db.js                         # Capa node:sqlite en modo WAL + tombstones
│   ├── security.js                   # scrypt, JWT HS256, timingSafeEqual y rate limiter
│   ├── schema.sql                    # Esquema relacional SQLite
│   ├── Dockerfile / docker-compose.yml # Contenedor único no-root listo para VPS
│   └── test/                         # Suite de tests de seguridad y API (node --test)
├── android/                          # Configuración Gradle 9.3.1 / AGP 9.1.0, ProGuard y manifiesto
├── ios/                              # Proyecto Xcode / SPM, Info.plist, PrivacyInfo.xcprivacy e íconos
├── assets/                           # Fuentes Roboto (+ licencia) y logotipos
├── tool/                             # Generador de íconos iOS/Android sin alfa (generate_icons.dart)
├── test/                             # Suite Flutter (modelos, auth, sync, notificaciones, PDF, UI y plataformas)
├── DEPLOYMENT.md                     # Guía paso a paso: LAN local, VPS Docker + HTTPS, .aab e .ipa
└── docs/superpowers/                 # Especificación y plan de arquitectura v2.1
```

---

## Requisitos

- **Flutter SDK** `>= 3.47` (`Dart >= 3.3`)
- **Node.js** `>= 22.0.0` *(usa `node:sqlite` nativo, sin `npm install` ni compilación nativa)*
- **Android:** Android Studio / Android SDK (`compileSdk 37`, JDK 17–21)
- **iOS:** macOS con Xcode y dispositivo/equipo Apple Developer configurado

---

## Puesta en marcha rápida (Pruebas locales en teléfono)

### 1. Inicia el servidor backend en tu equipo
```bash
cd server
node server.js
```
Escucha en `http://0.0.0.0:3000/api` y guarda la base SQLite WAL en `server/data/ficha_pet.sqlite`.

### 2. Instala y ejecuta la app móvil apuntando a tu IP local
```bash
flutter pub get
flutter devices

flutter run -d <DEVICE_ID> \
  --dart-define=DEV_MODE=true \
  --dart-define=API_BASE_URL=http://<IP_LOCAL_DE_TU_EQUIPO>:3000/api
```
*(En iOS para probar sin depender del cable USB puedes compilar con `flutter build ios --release --dart-define=DEV_MODE=true --dart-define=API_BASE_URL=http://<IP>:3000/api` e instalar con Xcode / `xcrun devicectl`.)*

---

## Verificación y pruebas

```bash
# Tests del servidor Node.js + SQLite + seguridad
node --test server/test/*.test.js

# Análisis estático y tests unitarios / de widgets en Flutter
flutter analyze
flutter test
```

---

## Despliegue en VPS y publicación en tiendas

Consulta [DEPLOYMENT.md](DEPLOYMENT.md) para:
- Levantar el backend en un VPS con `docker compose up -d --build` detrás de Nginx/Caddy/Cloudflare con HTTPS.
- Configurar `android/key.properties` y generar `app-release.aab` para Google Play Store.
- Compilar `flutter build ipa --release` para TestFlight / App Store Connect.
