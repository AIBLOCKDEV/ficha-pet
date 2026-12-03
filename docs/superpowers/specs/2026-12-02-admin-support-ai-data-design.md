# FichaPet v2.3 — Feedback Veterinario/Dueño, Consola Web `/admin`, Telemetría y Data Anonimizada para IA

## Objetivo
Permitir que veterinarios (con opción destacada en su perfil) y dueños reporten inconvenientes o soliciten nuevas funciones directamente desde la app con seguimiento de respuestas, ofrecer un panel web integrado en `/admin` para atender tickets, gestionar perfiles/vínculos/contraseñas y monitorear fallos técnicos, y exportar datasets estrictamente anonimizados (JSONL/CSV) para entrenar o alimentar futuros modelos de IA.

## Arquitectura (Enfoque A — Monolito Node.js + SQLite WAL + UI Web estática)
1. **App Flutter:**
   - [profile_screen.dart](file:///Users/renly/Desktop/ficha-pet/lib/screens/profile_screen.dart): tarjeta destacada para veterinarios (`¿Falta alguna función clínica?` → `Sugerir mejora o reportar problema`) y acceso `Soporte y Sugerencias` para ambos roles.
   - `FeedbackSupportScreen` + `SupportTicket`: envío de tickets (`feature_request`, `bug`, `clinical_workflow`, `ux`, `other`) e historial **"Mis solicitudes"** con estado (`open`, `in_review`, `resolved`, `closed`) y `adminReply`.
   - `TelemetryService`: captura global opcional de errores (`FlutterError.onError` y `PlatformDispatcher.instance.onError`), limpiando correos/tokens/contraseñas antes de enviar, con tope de frecuencia y silencio offline. Guardado bajo `!FLUTTER_TEST`.
   - [legal_privacy_screen.dart](file:///Users/renly/Desktop/ficha-pet/lib/screens/legal_privacy_screen.dart): cláusula clara sobre uso de sugerencias, telemetría técnica y resúmenes clínicos estrictamente anonimizados.

2. **Backend Node.js 22+ (`SQLite WAL`):**
   - **Migración idempotente:** columna `users.is_suspended` (`INTEGER DEFAULT 0`), tabla `support_tickets`, tabla `telemetry_events` (con poda automática a 5.000 filas).
   - **Seguridad Admin:** credenciales independientes (`ADMIN_EMAIL` / `ADMIN_PASSWORD`, obligatorio `>= 12` chars en producción; autogeneradas en `server/data/.dev_admin_credentials` en desarrollo), JWT HS256 con `scope: 'admin'` (`8h`) y rate limiter dedicado. Cuentas `owner`/`vet` reciben `403` en `/api/admin/*`. Usuarios suspendidos reciben `403` tanto al iniciar sesión como en rutas protegidas.
   - **Borrado de cuenta:** al eliminar un usuario, sus tickets conservan contenido anonimizado (`user_id=NULL`, `user_name=''`, `user_email=''`, `clinic_name=''`).
   - **Dataset IA (`server/ai_dataset.js`):** exportación anonimizada (sin nombres de dueño, correos, teléfonos, direcciones, `shareCode`, fotos ni prefijos `[Vet: Nombre]`, más limpieza de correos/teléfonos en texto libre) en formatos **JSONL** y **CSV** (protegido contra *formula injection*).

3. **Consola Web `/admin`:**
   - Servida por `app.js` desde `server/admin/` (`index.html`, `styles.css`, `app.js`) sin CDNs externos ni scripts/handlers inline (CSP estricta + `X-Frame-Options: DENY`).
   - Pestañas: **Resumen**, **Sugerencias y Soporte**, **Clientes y Veterinarios** (perfiles, pacientes/mascotas, editar rol/clínica/suspensión, restablecer contraseña temporal, desvincular vet-paciente) y **Errores y Datos IA** (visor de telemetría + descarga JSONL/CSV).
