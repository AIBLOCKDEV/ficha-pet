# Guía de Pruebas Locales en Teléfonos, Despliegue en VPS y Tiendas (Google Play & App Store)

## 1. Servidor Backend (`server/`, Node.js >= 22 + SQLite WAL)

El backend en [`server/`](server/) usa **SQLite (`node:sqlite`, modo WAL)** sin dependencias externas de compilación, autenticación **JWT HS256 (expiración 30 días)**, hashing **`scrypt` con sal aleatoria por usuario** y rate-limiting.

### A. Probar localmente en Wi-Fi con tus teléfonos físicos (Mac)
1. Inicia el servidor en tu Mac:
   ```bash
   cd server
   node server.js
   ```
2. Obtén la IP local de tu Mac en el Wi-Fi (`ipconfig getifaddr en0`).
3. Compila e instala en tu **Android** o **iPhone** conectado por USB con `DEV_MODE=true`:
   ```bash
   flutter run -d <DEVICE_ID> --dart-define=DEV_MODE=true --dart-define=API_BASE_URL=http://<IP_MAC>:3000/api
   ```
   (En `DEV_MODE=true` también puedes ajustar la IP desde **Mi Perfil → Configurar servidor y base de datos**.)

### B. Despliegue en Producción (VPS con Docker + HTTPS)
1. Configura `JWT_SECRET` (mínimo 32 caracteres aleatorios) en un archivo `.env` dentro de `server/`:
   ```bash
   JWT_SECRET=$(openssl rand -hex 32)
   ```
2. Levanta el contenedor (ejecuta como usuario no-root `node`):
   ```bash
   cd server
   docker compose up -d --build
   ```
3. Coloca un proxy inverso con TLS (Nginx, Caddy o Cloudflare Tunnel) apuntando a `http://127.0.0.1:3000` bajo `https://api.tudominio.com`.

---

## 2. Publicación en Google Play Store (Android)

- `applicationId`: `com.fichapet.app` ([`android/app/build.gradle.kts`](android/app/build.gradle.kts)).
- Seguridad: `android:allowBackup="false"`, cleartext HTTP bloqueado en `release`, R8/ProGuard habilitado (`isMinifyEnabled = true`, `isShrinkResources = true`).

1. Genera tu Keystore y `android/key.properties` (copia [`android/key.properties.example`](android/key.properties.example)).
2. Compila el Android App Bundle (`.aab`) apuntando a tu servidor HTTPS:
   ```bash
   flutter build appbundle --release --dart-define=API_BASE_URL=https://api.tudominio.com/api
   ```
   El archivo quedará en `build/app/outputs/bundle/release/app-release.aab`.

*(Para generar un APK release de prueba local sin keystore de tienda puedes ejecutar `ALLOW_DEBUG_SIGNING=true flutter build apk --release --dart-define=API_BASE_URL=https://api.tudominio.com/api`, o usar `-PallowDebugSigning=true` si invocas `./gradlew` directamente.)*

---

## 3. Publicación en Apple App Store (iOS)

- Bundle ID: `com.fichapet.app`, `Info.plist` con permisos de cámara/galería, `PrivacyInfo.xcprivacy` incluido en recursos e íconos `1024x1024` RGB opacos.
- Compilar IPA para TestFlight / App Store Connect:
  ```bash
  flutter build ipa --release --dart-define=API_BASE_URL=https://api.tudominio.com/api
  ```
- **Nota para macOS con iCloud Drive en Escritorio/Documentos:** si clonas el repo dentro de `~/Desktop` o `~/Documents` con iCloud Drive activo, macOS adjunta atributos `com.apple.fileprovider.fpfs#P` / `FinderInfo` que hacen fallar `codesign` (`resource fork, Finder information, or similar detritus not allowed`). En ese caso mueve el repo a una ruta local sin iCloud (p. ej. `~/Projects/ficha-pet`) o enlaza `build/ios` a una caché local fuera de iCloud (recuerda recrear el enlace si ejecutas `flutter clean`):
  ```bash
  mkdir -p ~/.cache/ficha-pet-ios-build && rm -rf build/ios && ln -sfn ~/.cache/ficha-pet-ios-build build/ios
  ```
