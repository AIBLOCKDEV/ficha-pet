# Plan — Social Auth Google & Apple v2.5

1. **Firebase Auth & Configs:** Habilitar `googleSignIn` en `firebase.json`, desplegar `deploy --only auth`, registrar SHA-1 de debug de Android (`keytool`), y re-descargar `GoogleService-Info.plist` y `google-services.json` con los nuevos `oauth_client` / `REVERSED_CLIENT_ID`.
2. **Nativo iOS:** Configurar `CFBundleURLTypes` (`REVERSED_CLIENT_ID`) y `GIDClientID` en `ios/Runner/Info.plist`, crear `ios/Runner/Runner.entitlements` (`com.apple.developer.applesignin`), y enlazarlo junto con `GoogleService-Info.plist` usando Swift + `XcodeProj`.
3. **Flutter TDD:** Añadir `google_sign_in` y `sign_in_with_apple`, escribir pruebas Red en `test/social_auth_test.dart`, implementar contrato en `ApiService`, `FirestoreMapper` (nonce + sha256), `FirebaseApiService`, `AuthProvider`, y `AuthScreen` (botones por plataforma + diálogo `_SocialOnboardingDialog`), y verificar Green + suite completa.
4. **Build iOS, Auditoría y Cierre:** Compilar `flutter build ios --release`, auditar con `pro`, fusionar `--ff-only` a `main`, y ejecutar verificación fresca final.
