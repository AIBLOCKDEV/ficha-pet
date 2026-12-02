# Ficha Pet v2.2 — Especificación de Diseño: Base Clínica Veterinaria, Récipes, Pautas Horarias y Avisos Bidireccionales

**Fecha:** 2026-12-02  
**Estado:** Aprobado  
**Identificador de aplicación:** `com.fichapet.app`  
**Alcance:** App Flutter (Android, iOS, `flutter test`) + Backend Node.js 22+ (`server/`, SQLite WAL), sin Firebase  

---

## 1. Intención y Propósito (Intent & Why)

Rediseñar la experiencia del rol **Veterinario** y la colaboración con el **Dueño** para que el panel funcione como una verdadera **base clínica de pacientes**, eliminando ruido visual y centralizando alertas, observación post-operatoria, récipes médicos y avisos directos dentro de la ficha y tarjeta de cada mascota:

1. Quitar la card superior redundante de escaneo QR en el panel veterinario (ya existe el botón flotante `Escanear QR` y el estado vacío cuando no hay pacientes).
2. Proveer un **buscador permanente** desde la primera mascota y chips de filtro rápido para localizar pacientes al instante.
3. Integrar las alertas (vacunas/desparasitaciones próximas o vencidas, pautas activas y avisos nuevos) **dentro de cada `PetCard`**, ordenando automáticamente arriba los pacientes **Anclados ("En observación")** y luego los que tienen **alertas o avisos sin leer**.
4. Permitir al veterinario **escribir Récipes e Indicaciones clínicas** (ej. medicamento cada 8 horas o limpieza de herida por X días) que quedan guardados offline en la ficha, se exportan en PDF y programan alarmas locales en el teléfono del dueño.
5. Habilitar **avisos bidireccionales Dueño ↔ Veterinario** sobre cada mascota sin depender de Firebase (sincronización delta + sondeo ligero en primer plano).

---

## 2. Objetivos, No-Objetivos y Anti-Objetivos

### Objetivos (Goals)
- **Panel limpio y buscador permanente:** eliminar `_buildVetBanner` de `DashboardScreen`; mostrar barra de búsqueda siempre visible cuando exista `>= 1` mascota (por nombre, raza, código clínico `FP-XXXXXXXX`, nombre/teléfono del contacto de emergencia y diagnósticos/medicamentos en récipes) y chips de filtro (`Todos`, `En observación`, `Con alertas`, `Avisos`).
- **Pacientes anclados ("En observación"):** el veterinario puede anclar/desanclar cualquier paciente vinculado desde `PetCard` o `ViewPetScreen`, opcionalmente con nota breve (ej. *"Post-operatorio día 1"*). El estado se guarda por vínculo en `vet_patients` (`is_pinned`, `pinned_note`, `pinned_updated_at`). El dueño visualiza un badge informativo cuando un veterinario tiene a su mascota en observación.
- **Alertas dentro de `PetCard` y ordenamiento por prioridad:** reemplazar la lista superior de `ReminderCard` sueltas por insignias/resúmenes de alertas integrados en cada `PetCard`, ordenando la lista de mascotas así:
  1. **Anclados ("En observación")** *(priorizando además vencidas/avisos no leídos entre anclados)*.
  2. **Con alertas activas o avisos sin leer** *(ordenados por severidad: vencidas → hoy/próximas → pautas/avisos)*.
  3. **Al día** *(orden alfabético por nombre)*.
- **Récipes e Indicaciones Veterinarias (`Prescription` / `PrescriptionItem`):**
  - El veterinario vinculado (o dueño si es su propia mascota y también es vet) puede crear/editar/desactivar récipes en `ViewPetScreen` (sección **"Récipes e Indicaciones"**).
  - Cada ítem de récipe admite título/medicamento (ej. *"Amoxicilina 250 mg"* o *"Limpiar herida quirúrgica"*), dosis/instrucción, frecuencia en horas (`0` = sin alarma periódica, `4`, `6`, `8`, `12`, `24`, `48`), duración en días (`1..60`), fecha/hora de inicio (`startAt`) y estado activo (`isActive`).
  - Los dueños ven todos los récipes e indicaciones en `ViewPetScreen` (solo lectura) y pueden exportarlos tanto en la **Ficha PDF completa** como en un **PDF individual de Récipe**.
- **Programación local cada X horas (`NotificationService`):** en el dispositivo del dueño (cuando `pushEnabled == true`), los ítems activos con `intervalHours > 0` generan notificaciones locales exactas (`startAt + k * intervalHours` hasta `durationDays`) combinadas cronológicamente con las alertas de vacunas/desparasitación dentro del tope de **`<= 60`** notificaciones pendientes en OS (límite de 64 de iOS).
- **Avisos Clínicos Bidireccionales Dueño ↔ Veterinario (`pet_messages`):** dueño y veterinarios vinculados de esa mascota pueden enviarse avisos cortos (máx. 500 caracteres) con historial cronológico por mascota y lectura marcada (`readBy`), sincronizados en `/api/pets/sync`, endpoints REST dedicados y actualización automática cada 20 s en primer plano mientras la app esté abierta.

### No-Objetivos (Non-Goals)
- Integración con Firebase / FCM / APNs para push con app cerrada (queda evaluado y con el plugin listo para una etapa posterior).
- Chat multimedia (fotos, audio o video dentro del hilo de avisos).
- Edición o eliminación de récipes médicos por parte del dueño (solo lectura).

### Anti-Objetivos (Anti-Goals)
- Que editar datos generales de la mascota en `EditPetScreen` por parte del dueño sobrescriba o borre los récipes emitidos por el veterinario.
- Programar docenas de alarmas cada 8 h en el **teléfono del veterinario** por medicaciones domiciliarias que administra el dueño (saturaría las 64 alarmas del veterinario y su clínica; el veterinario recibe alerta local cuando llega un aviso nuevo del dueño).
- Romper bases `ficha_pet.sqlite` existentes al desplegar el cambio.

---

## 3. Restricciones (Constraints)

1. **Sin Firebase:** toda persistencia remota, sincronización y avisos corren sobre `server/` (Node.js 22+ y `node:sqlite` en modo WAL) y notificaciones OS locales (`flutter_local_notifications`).
2. **Compatibilidad de migración SQLite:** `openDatabase()` en `server/db.js` debe inspeccionar `PRAGMA table_info(pets)` y `PRAGMA table_info(vet_patients)` y aplicar `ALTER TABLE ... ADD COLUMN` de forma idempotente antes de preparar consultas, además de `CREATE TABLE IF NOT EXISTS pet_messages`.
3. **RBAC y aislamiento:**
   - `prescriptions` y `clinical_locks_json` pertenecen al dominio clínico (`clinicalUpdatedAt`). En `PUT /api/pets/:id` como veterinario, los campos de dueño (`name`, `breed`, `ownerId`, `shareCode`, etc.) siguen siendo ignorados.
   - **Inmutabilidad de registros del veterinario frente al dueño:** el dueño puede editar su ficha (identidad, foto, peso, contacto de emergencia y sus propios apuntes/exámenes), pero **no puede editar ni eliminar** nada registrado o certificado por un veterinario (`prescriptions`, `MedicalHistoryEntry` con `authorRole == 'vet'` o `[Vet:`, `ExamFile` con `authorRole == 'vet'`, y Vacunación/Desparasitación bloqueadas por `ClinicalLocks` tras registro veterinario). El bloqueo aplica en UI, `PetProvider` y `server/db.js`.
   - Solo el propietario (`pets.owner_id`) o veterinarios presentes en `vet_patients` pueden leer/enviar mensajes, y solo un veterinario vinculado puede modificar su fila de `vet_patients` (`is_pinned`, `pinned_note`). Si el dueño revoca al veterinario, se elimina su vínculo (incluido su pin) y recibe `403`.
4. **Límites iOS/Android:** máximo `60` notificaciones programadas por usuario en `NotificationService`.
5. **Testing en host (`FLUTTER_TEST`):** temporizadores de polling (20 s) deben desactivarse o ser inyectables bajo `FLUTTER_TEST` para no romper widget tests con timers pendientes.

---

## 4. Enfoques Evaluados (Approaches)

### Enfoque A (Seleccionado) — Récipes en ficha clínica + `vet_patients` para anclado + tabla `pet_messages`
- **Diseño:** los récipes viven en `pets.prescriptions_json` (`clinicalUpdatedAt`), el anclado en observación vive por veterinario en `vet_patients`, y los avisos cliente ↔ veterinario viven en su propia tabla `pet_messages`.
- **Ventajas:** récipes 100% disponibles offline y exportables en PDF; cero colisiones de escritura cuando dueño y veterinario envían avisos simultáneamente; RBAC limpio y compatible con revocación y borrado en cascada.
- **Costo:** 1 migración de columnas + 1 tabla SQLite y 3 rutas REST adicionales.

### Enfoque B (Descartado) — Embeber anclados, récipes y mensajes en `pets`
- **Descartado porque:** requeriría mezclar permisos de escritura del dueño (enviar aviso) con campos clínicos/solo-vet en el mismo `PUT /api/pets/:id`, provocando sobreescrituras si ambos escriben offline.

---

## 5. Diseño Técnico Detallado

### 5.1 Esquema SQLite (`server/schema.sql` + migración en `server/db.js`)

1. Columna en `pets`:
   - `prescriptions_json TEXT NOT NULL DEFAULT '[]'`
2. Columnas en `vet_patients`:
   - `is_pinned INTEGER NOT NULL DEFAULT 0`
   - `pinned_note TEXT NOT NULL DEFAULT ''`
   - `pinned_updated_at TEXT NOT NULL DEFAULT ''`
3. Nueva tabla `pet_messages`:
   ```sql
   CREATE TABLE IF NOT EXISTS pet_messages (
       id TEXT PRIMARY KEY,
       pet_id INTEGER NOT NULL REFERENCES pets(id) ON DELETE CASCADE,
       sender_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
       sender_name TEXT NOT NULL DEFAULT '',
       sender_role TEXT NOT NULL DEFAULT 'owner',
       body TEXT NOT NULL,
       read_by_json TEXT NOT NULL DEFAULT '[]',
       created_at TEXT NOT NULL
   );
   CREATE INDEX IF NOT EXISTS idx_pet_messages_pet_time ON pet_messages(pet_id, created_at);
   ```

### 5.2 API REST (`server/app.js` y `server/db.js`)

Todas requieren `Bearer JWT` válido y membresía activa (`pet.ownerId === user.id || isVetLinked(user.id, petId)`):

- **Hidratación de mascota (`_hydratePetRow`):**
  - Incluye `prescriptions` (array sanitizado) en cada `Pet`.
  - Incluye campos contextuales según quién consulta (`listPetsForUser(userId)` / `syncTombstonesAndFetchSince`):
    - Para un veterinario: `isPinned` (`Boolean`), `pinnedNote` (`String`) de **su** fila en `vet_patients`, más `pinnedByVetCount` (`>= 0`).
    - Para el dueño: `pinnedByVetCount` y `pinnedNotes` (`List<String>` no vacías) si algún veterinario lo tiene en observación.
- **`PATCH /api/pets/:id/pin`:**
  - Solo rol `vet` con vínculo activo en `vet_patients` (si no está vinculado → `403`; dueño no vinculado → `403`).
  - Body: `{ isPinned: boolean, note?: string }` (nota truncada a máx. 120 chars).
  - Devuelve `{ pet }` actualizado.
- **`GET /api/pets/:id/messages`:**
  - Lista cronológica (`ASC`) de mensajes de esa mascota (máx. últimos 100).
- **`POST /api/pets/:id/messages`:**
  - Rate limit dedicado (`20 / 5 min` o reutiliza limiter por usuario+IP).
  - Body: `{ body: string }` (`trim()`, 1..500 chars; si vacío o > 500 → `400`).
  - Inicializa `read_by_json = [user.id]` y devuelve `201 { message }`.
- **`POST /api/pets/:id/messages/read`:**
  - Marca todos los mensajes actuales de `pet_id` como leídos por `user.id` agregando `user.id` a `read_by_json`.
- **Sincronización en `POST /api/pets/sync`:**
  - Además de `pets`, `deletedIds`, `activePetIds`, `serverTime`, devuelve:
    - `messages`: array de mensajes pertenecientes a las mascotas activas del usuario (ordenados cronológicamente; últimos 50 por mascota o todos desde `since`).
  - Así un único ciclo `syncNow()` (o el poll de 20 s) trae mascotas actualizadas, cambios de observación, récipes nuevos y avisos nuevos en un solo roundtrip.

### 5.3 Modelos en Flutter (`lib/models/pet.dart`)

- **`PrescriptionItem`:** `id` (`String`), `medicine` (`String`), `dose` (`String`), `intervalHours` (`int`: `0, 4, 6, 8, 12, 24, 48`), `durationDays` (`int`), `startAt` (`String` ISO-8601), `notes` (`String`), `isActive` (`bool`).
- **`Prescription`:** `id` (`String`), `vetId` (`String`), `vetName` (`String`), `clinicName` (`String`), `diagnosis` (`String`), `generalNotes` (`String`), `createdAt` (`String`), `updatedAt` (`String`), `items` (`List<PrescriptionItem>`).
- **`PetMessage`:** `id` (`String`), `petId` (`int`), `senderId` (`String`), `senderName` (`String`), `senderRole` (`String`), `body` (`String`), `readBy` (`List<String>`), `createdAt` (`String`).
- **`Pet` (campos nuevos con defaults seguros para JSON legado):**
  - `List<Prescription> prescriptions` (default `const []`)
  - `bool isPinned` (default `false`, estado de anclado del usuario vet activo o persistido localmente)
  - `String pinnedNote` (default `''`)
  - `int pinnedByVetCount` (default `0`)
  - `List<String> pinnedNotes` (default `const []`)
- **`StorageService`:** guarda/carga `messages_<userId>.json` junto a `pets_<userId>.json` para conservar la bandeja de avisos offline.

### 5.4 Ordenamiento y Alertas dentro de `PetCard`

- **Nuevo `PetCard` (`lib/widgets/pet_card.dart`):**
  - Muestra la foto/especie, nombre, raza, pills básicas (`especie`, `edad`, `peso`), **botón de anclar** (`Icons.push_pin_rounded` / outlined) cuando `showPinAction == true` (rol vet).
  - Muestra badge destacado **"En observación"** (con `pinnedNote` si existe) cuando `pet.isPinned || pet.pinnedByVetCount > 0`.
  - **Bloque integrado de alertas en la card** (reemplazando `ReminderCard` suelto en `DashboardScreen`):
    - Pill(s) con color semántico:
      - Rojo (`errorContainer`): vacunas/desparasitación vencidas.
      - Ámbar/secundario (`tertiaryContainer`/`secondaryContainer`): vacunas/desparasitación próximas dentro de `advanceDays`, o pautas de récipe activas (ej. *"Amoxicilina c/8h"*).
      - Primario destacado: *"N aviso(s) nuevo(s)"* cuando hay mensajes sin leer de la otra parte.
  - Mantiene botón de edición rápida (`Edit`).
- **`DashboardScreen` (`lib/screens/dashboard_screen.dart`):**
  - Elimina `_buildVetBanner`.
  - Elimina la sección superior de `...reminders.map((r) => ReminderCard(...))` (los recordatorios siguen visibles en `NotificationsScreen` y dentro de cada `PetCard`).
  - **Buscador siempre visible** cuando `provider.pets.isNotEmpty` con hint `"Buscar por nombre, raza, código FP- o indicación..."` y botón limpiar (`X`).
  - **Chips de filtro** (`Todos`, `En observación`, `Con alertas`, `Avisos`) con contadores.
  - **Función pura `PetProvider.sortPetsByPriority(...)`:** ordena por:
    1. Anclado por vet (`isPinned`, o para dueño también `pinnedByVetCount > 0` si se desea; ver *Calls made by the builder*: para ambos roles si está en observación médica va arriba).
    2. Mayor prioridad de alerta: vencida (peso 3) > aviso sin leer (peso 2) > próxima o récipe activo (peso 1) > al día (peso 0).
    3. Alfabético por `name` (case-insensitive).

### 5.5 Récipes, Avisos en `ViewPetScreen` y PDF (`PDFService`)

- En `ViewPetScreen`:
  1. **Indicador/botón "En observación":** el veterinario vinculado puede activar/desactivar el anclado y editar la nota de observación desde la barra o chip superior.
  2. **Sección "Récipes e Indicaciones":**
     - Lista los récipes (más reciente primero) con diagnóstico, nombre del veterinario/clínica, fecha y cada ítem (medicamento/cuidado, dosis, cadencia ej. *"Cada 8 h · 7 días"*, notas).
     - Si es veterinario vinculado (o dueño vet): botón **"+ Nuevo Récipe"** (hoja/diálogo para agregar 1 o varios ítems con presets de intervalo `Cada 4h / 6h / 8h / 12h / 24h / 48h / Solo indicación`, duración en días y hora de primera toma) y botón para activar/finalizar o editar un récipe.
     - Botón **"PDF Récipe"** por cada récipe para generar y compartir solo la receta médica (además de incluir la sección completa de Récipes activos dentro del PDF general de `PDFService.buildPetPdfBytes`).
  3. **Sección "Avisos Clínicos (Dueño ↔ Veterinario)":**
     - Muestra si tiene destinatario vinculado (`pet.linkedVetIds.isNotEmpty` para dueño, o dueño vinculado para vet). Si un dueño aún no vincula ningún veterinario, muestra un aviso claro (*"Comparte tu código QR con un veterinario para enviarle avisos directos"*).
     - Lista de mensajes con autor, rol, hora y marca de leído; caja de texto + botón enviar; al abrir la sección se marcan como leídos (`markPetMessagesRead`).

### 5.6 Notificaciones Horarias y Avisos Locales (`NotificationService`)

- `buildPlannedSchedule({ required List<Pet> pets, required int advanceDays, required bool isVet, DateTime? nowOverride })`:
  - Mantiene todos los hitos de vacunas y desparasitaciones existentes (`09:00` local y vencidas cada 48 h).
  - Cuando `!isVet` (teléfono del dueño): para cada `PrescriptionItem` activo con `intervalHours > 0` y `durationDays > 0`:
    - Calcula `end = startAt + durationDays * 24h`.
    - Itera `t = startAt + k * intervalHours` mientras `t <= end`; toma los próximos ocurrencias con `t > now` (limitando por seguridad a un horizonte razonable por ítem antes del orden global, p. ej. próximas 24 tomas por ítem).
    - Título: `'Tratamiento · ${pet.name}'`, cuerpo: `'${item.medicine}${item.dose.isNotEmpty ? " (${item.dose})" : ""} — cada ${item.intervalHours} h'`.
  - Ordena cronológicamente y recorta a `<= 60` (`maxScheduledNotifications`).
- Cuando entra un **nuevo aviso sin leer** de otro usuario (`senderId != activeUserId`) durante una sincronización o polling en primer plano:
  - Se inserta en `pushInbox` y se dispara `showInstant()` local (deduplicado por `message.id`) si `pushEnabled == true`, incrementando el badge y priorizando la tarjeta de esa mascota arriba.

---

## 6. Decisiones tomadas por ingeniería ("Calls made by the builder")

1. **Alertas integradas en `PetCard` para ambos roles (Dueño y Veterinario):** en lugar de dejar las `ReminderCard` sueltas en el dueño y meterlas en `PetCard` solo para el veterinario, unificamos las tarjetas con alertas internas y reordenamiento automático para ambos roles (manteniendo `NotificationsScreen` como centro detallado de alertas programadas e historial).
2. **Anclado visible para el dueño como badge informativo:** el veterinario controla el anclado *"En observación"* (`is_pinned` en `vet_patients`); el dueño no puede desanclar la vista privada del veterinario, pero sí ve el badge *"En observación veterinaria"* arriba en su lista.
3. **Solo el teléfono del dueño programa las tomas cada X horas:** para no saturar el tope de 64 alarmas de iOS ni sonar en el móvil del veterinario por medicinas de todos sus clientes, las pautas horarias programan alarmas locales en la cuenta del dueño; en el veterinario figuran dentro del récipe y en los badges de la card.
4. **Récipes de solo lectura para el dueño:** únicamente un usuario con rol veterinario vinculado (o dueño con rol vet) puede emitir/editar récipes; el dueño los consulta, recibe recordatorios y los exporta en PDF.
5. **Sondeo ligero en primer plano (cada 20 s) en lugar de WebSockets:** sobre el servidor `node:http` existente, `PetProvider` refresca `/api/pets/sync` periódicamente en primer plano cuando hay sesión online (deshabilitado bajo `FLUTTER_TEST` y pausable en `dispose`), evitando complejidad de reconexión de sockets en móviles.

---

## 7. Criterios de Verificación

- `node --test server/test/*.test.js`: migración idempotente de columnas en SQLite existente, RBAC de `PATCH /api/pets/:id/pin` (`403` si no es vet vinculado), `POST/GET/read` de `pet_messages`, preservación de `prescriptions` ante ediciones del dueño, y payload extendido en `POST /api/pets/sync`.
- `flutter analyze`: 0 advertencias/errores.
- `flutter test`: tests unitarios de `Prescription`, ordenamiento prioritario (`Anclados → Alertas/Avisos → Al día`), programación cada X h dentro de `<= 60`, generación de PDF con récipes y widget tests de `DashboardScreen`, `PetCard` y `ViewPetScreen` (sin `_buildVetBanner`, buscador fijo desde 1 mascota, anclado, emisión de récipe y envío de aviso).
