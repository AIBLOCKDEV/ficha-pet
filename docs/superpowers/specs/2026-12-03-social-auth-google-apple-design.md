# Ficha Pet v2.5 — Inicio de Sesión y Registro Social (Google y Apple)

**Fecha:** 2026-12-03
**Objetivo:** Añadir inicio/registro social con **Google** (Android e iOS) y **Apple** (solo iOS), manteniendo la separación obligatoria de roles **Dueño de mascota** vs **Veterinario**.

## Reglas de Plataforma y UX
- **Android:** muestra únicamente **Continuar con Google** tanto en *Iniciar sesión* como en *Registrarse*.
- **iOS:** muestra **Continuar con Apple** y **Continuar con Google** tanto en *Iniciar sesión* como en *Registrarse*.
- **Primer ingreso (Onboarding de rol):** cuando `users/{uid}` aún no existe en Cloud Firestore tras autenticar con Google o Apple, se muestra un diálogo modal que pregunta el rol (**Dueño** o **Veterinario**), nombre y clínica/teléfono opcional antes de escribir `users/{uid}` y activar la sesión.
- **Seguridad:** verificación obligatoria de `account_tombstones/{uid}` y `isSuspended`, nonce criptográfico (`Random.secure()` + SHA-256) para Sign in with Apple, y entitlement nativo `com.apple.developer.applesignin` en `Runner.entitlements`.
