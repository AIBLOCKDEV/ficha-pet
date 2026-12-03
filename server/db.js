const { DatabaseSync } = require('node:sqlite');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const SHARE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

function generateShareCode() {
  let code = 'FP-';
  const bytes = crypto.randomBytes(8);
  for (let i = 0; i < 8; i += 1) {
    code += SHARE_ALPHABET[bytes[i] % SHARE_ALPHABET.length];
  }
  return code;
}

function openDatabase(dbPath) {
  if (dbPath !== ':memory:') {
    const dir = path.dirname(dbPath);
    if (!fs.existsSync(dir)) {
      fs.mkdirSync(dir, { recursive: true });
    }
  }
  const db = new DatabaseSync(dbPath);
  if (dbPath !== ':memory:') {
    db.exec('PRAGMA journal_mode = WAL;');
  }
  db.exec('PRAGMA foreign_keys = ON;');
  db.exec('PRAGMA busy_timeout = 5000;');
  const schemaPath = path.join(__dirname, 'schema.sql');
  const ddl = fs.readFileSync(schemaPath, 'utf8');
  db.exec(ddl);
  ensureColumn(db, 'users', 'is_suspended', 'INTEGER NOT NULL DEFAULT 0');
  ensureColumn(db, 'users', 'token_version', 'INTEGER NOT NULL DEFAULT 1');
  ensureColumn(db, 'pets', 'prescriptions_json', "TEXT NOT NULL DEFAULT '[]'");
  ensureColumn(db, 'pets', 'clinical_locks_json', "TEXT NOT NULL DEFAULT '{}'");
  ensureColumn(db, 'vet_patients', 'is_pinned', 'INTEGER NOT NULL DEFAULT 0');
  ensureColumn(db, 'vet_patients', 'pinned_note', "TEXT NOT NULL DEFAULT ''");
  ensureColumn(db, 'vet_patients', 'pinned_updated_at', "TEXT NOT NULL DEFAULT ''");
  return db;
}

function ensureColumn(db, table, column, definition) {
  const cols = db.prepare(`PRAGMA table_info(${table})`).all();
  if (!cols.some((c) => c.name === column)) {
    db.exec(`ALTER TABLE ${table} ADD COLUMN ${column} ${definition};`);
  }
}

function isVetHistoryEntry(entry) {
  if (!entry || typeof entry !== 'object') return false;
  if (entry.authorRole === 'vet') return true;
  return String(entry.text || '').startsWith('[Vet:');
}

function isVetExamFile(exam) {
  return Boolean(exam && typeof exam === 'object' && exam.authorRole === 'vet');
}

function normalizeClinicalLocks(raw) {
  const obj = raw && typeof raw === 'object' ? raw : {};
  return {
    vaccineByVet: obj.vaccineByVet === true,
    vaccineVetName: String(obj.vaccineVetName || ''),
    dewormingByVet: obj.dewormingByVet === true,
    dewormingVetName: String(obj.dewormingVetName || ''),
  };
}

function sanitizePrescriptions(list) {
  if (!Array.isArray(list)) return [];
  return list
    .filter((rx) => rx && typeof rx === 'object')
    .map((rx) => ({
      id: String(rx.id || `rx_${crypto.randomUUID()}`),
      vetId: String(rx.vetId || ''),
      vetName: String(rx.vetName || ''),
      clinicName: String(rx.clinicName || ''),
      diagnosis: String(rx.diagnosis || ''),
      generalNotes: String(rx.generalNotes || ''),
      createdAt: String(rx.createdAt || new Date().toISOString()),
      updatedAt: String(rx.updatedAt || new Date().toISOString()),
      items: Array.isArray(rx.items)
        ? rx.items
            .filter((it) => it && typeof it === 'object')
            .map((it) => ({
              id: String(it.id || `rxi_${crypto.randomUUID()}`),
              medicine: String(it.medicine || ''),
              dose: String(it.dose || ''),
              intervalHours: Math.max(0, Number(it.intervalHours) || 0),
              durationDays: Math.max(0, Number(it.durationDays) || 0),
              startAt: String(it.startAt || ''),
              notes: String(it.notes || ''),
              isActive: it.isActive !== false,
            }))
        : [],
    }));
}

function mergeHistoryPreservingVet(existingList, incomingList) {
  const existingVet = (Array.isArray(existingList) ? existingList : []).filter(isVetHistoryEntry);
  const vetIds = new Set(existingVet.map((e) => e.id).filter(Boolean));
  const incomingOwner = (Array.isArray(incomingList) ? incomingList : []).filter(
    (e) => e && typeof e === 'object' && !isVetHistoryEntry(e) && !vetIds.has(e.id)
  );
  return [...existingVet, ...incomingOwner];
}

function mergeExamsPreservingVet(existingExams, incomingExams) {
  const existingVet = (Array.isArray(existingExams) ? existingExams : []).filter(isVetExamFile);
  const vetIds = new Set(existingVet.map((e) => e.id).filter(Boolean));
  const incomingOwner = (Array.isArray(incomingExams) ? incomingExams : []).filter(
    (e) => e && typeof e === 'object' && !isVetExamFile(e) && !vetIds.has(e.id)
  );
  return [...existingVet, ...incomingOwner];
}

function parseJsonSafe(raw, fallback) {
  if (typeof raw !== 'string' || !raw) return fallback;
  try {
    return JSON.parse(raw);
  } catch {
    return fallback;
  }
}

function mapUserRow(row) {
  if (!row) return null;
  return {
    id: row.id,
    name: row.name,
    email: row.email,
    phone: row.phone,
    role: row.role === 'vet' ? 'vet' : 'owner',
    clinicName: row.clinic_name,
    avatarBase64: row.avatar_base64,
    themeSeedIndex: Number(row.theme_seed_index) || 0,
    themeMode: row.theme_mode || 'light',
    pushEnabled: Number(row.push_enabled) === 1,
    advanceDays: Number(row.advance_days) || 14,
    isSuspended: Number(row.is_suspended) === 1,
    tokenVersion: Number(row.token_version) || 1,
    createdAt: row.created_at,
  };
}

function isNewerIso(incomingIso, existingIso) {
  if (!existingIso) return true;
  if (!incomingIso) return false;
  const incomingMs = Date.parse(incomingIso);
  const existingMs = Date.parse(existingIso);
  if (Number.isNaN(incomingMs)) return false;
  if (Number.isNaN(existingMs)) return true;
  return incomingMs >= existingMs;
}

class DbStore {
  constructor(db) {
    this.db = db;
  }

  createUser({
    id,
    name,
    email,
    passwordHash,
    phone = '',
    role = 'owner',
    clinicName = '',
    avatarBase64 = '',
    themeSeedIndex = 0,
    themeMode = 'light',
    pushEnabled = true,
    advanceDays = 14,
    createdAt = new Date().toISOString(),
  }) {
    const cleanEmail = String(email).trim().toLowerCase();
    const cleanRole = role === 'vet' ? 'vet' : 'owner';
    this.db
      .prepare(
        `INSERT INTO users (
          id, name, email, password_hash, phone, role, clinic_name,
          avatar_base64, theme_seed_index, theme_mode, push_enabled,
          advance_days, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
      )
      .run(
        String(id),
        String(name).trim(),
        cleanEmail,
        String(passwordHash),
        String(phone || ''),
        cleanRole,
        String(clinicName || ''),
        String(avatarBase64 || ''),
        Number(themeSeedIndex) || 0,
        String(themeMode || 'light'),
        pushEnabled ? 1 : 0,
        Number(advanceDays) || 14,
        String(createdAt)
      );
    return this.findUserById(id);
  }

  findUserByEmail(email) {
    const clean = String(email || '').trim().toLowerCase();
    const row = this.db
      .prepare('SELECT * FROM users WHERE email = ?')
      .get(clean);
    if (!row) return null;
    return {
      user: mapUserRow(row),
      passwordHash: row.password_hash,
    };
  }

  findUserById(id) {
    const row = this.db
      .prepare('SELECT * FROM users WHERE id = ?')
      .get(String(id || ''));
    return mapUserRow(row);
  }

  updateUserProfile(userId, updates) {
    const current = this.findUserById(userId);
    if (!current) return null;

    const next = {
      name:
        typeof updates.name === 'string' && updates.name.trim()
          ? updates.name.trim()
          : current.name,
      phone: typeof updates.phone === 'string' ? updates.phone.trim() : current.phone,
      clinicName:
        typeof updates.clinicName === 'string'
          ? updates.clinicName.trim()
          : current.clinicName,
      avatarBase64:
        typeof updates.avatarBase64 === 'string'
          ? updates.avatarBase64
          : current.avatarBase64,
      themeSeedIndex:
        typeof updates.themeSeedIndex === 'number'
          ? updates.themeSeedIndex
          : current.themeSeedIndex,
      themeMode: ['light', 'dark', 'system'].includes(updates.themeMode)
        ? updates.themeMode
        : current.themeMode,
      pushEnabled:
        typeof updates.pushEnabled === 'boolean'
          ? updates.pushEnabled
          : current.pushEnabled,
      advanceDays:
        typeof updates.advanceDays === 'number' &&
        updates.advanceDays >= 1 &&
        updates.advanceDays <= 90
          ? Math.trunc(updates.advanceDays)
          : current.advanceDays,
    };

    this.db
      .prepare(
        `UPDATE users SET
          name = ?, phone = ?, clinic_name = ?, avatar_base64 = ?,
          theme_seed_index = ?, theme_mode = ?, push_enabled = ?, advance_days = ?
         WHERE id = ?`
      )
      .run(
        next.name,
        next.phone,
        next.clinicName,
        next.avatarBase64,
        next.themeSeedIndex,
        next.themeMode,
        next.pushEnabled ? 1 : 0,
        next.advanceDays,
        String(userId)
      );

    return this.findUserById(userId);
  }

  deleteUserCascade(userId) {
    const uid = String(userId);
    this.db.exec('BEGIN IMMEDIATE;');
    try {
      // Anonimiza los tickets creados por el usuario antes de eliminar su cuenta
      this.db
        .prepare(
          `UPDATE support_tickets
           SET user_id = NULL, user_name = '', user_email = '', clinic_name = ''
           WHERE user_id = ?`
        )
        .run(uid);
      const res = this.db
        .prepare('DELETE FROM users WHERE id = ?')
        .run(uid);
      this.db.exec('COMMIT;');
      return res.changes > 0;
    } catch (err) {
      this.db.exec('ROLLBACK;');
      throw err;
    }
  }

  _hydratePetRow(row, viewerUserId = '') {
    if (!row) return null;
    const vetRows = this.db
      .prepare('SELECT vet_id, is_pinned, pinned_note FROM vet_patients WHERE pet_id = ? ORDER BY linked_at ASC')
      .all(row.id);
    const linkedVetIds = vetRows.map((r) => r.vet_id);
    const pinnedRows = vetRows.filter((r) => Number(r.is_pinned) === 1);
    const viewerPin = viewerUserId
      ? vetRows.find((r) => r.vet_id === String(viewerUserId))
      : null;

    return {
      id: Number(row.id),
      ownerId: row.owner_id,
      linkedVetIds,
      shareCode: row.share_code,
      name: row.name,
      type: row.type,
      birthday: row.birthday,
      weight: row.weight,
      gender: row.gender,
      breed: row.breed,
      chip: row.chip,
      lastVaccineDate: row.last_vaccine_date,
      nextVaccineDate: row.next_vaccine_date,
      vaccineType: row.vaccine_type,
      lastDewormingDate: row.last_deworming_date,
      nextDewormingDate: row.next_deworming_date,
      dewormingProduct: row.deworming_product,
      medicalHistory: parseJsonSafe(row.medical_history_json, []),
      weightHistory: parseJsonSafe(row.weight_history_json, []),
      files: parseJsonSafe(row.files_json, {
        petImage: '',
        vaccineCard: '',
        exams: [],
      }),
      emergencyContact: parseJsonSafe(row.emergency_contact_json, {
        name: '',
        phone: '',
        address: '',
      }),
      prescriptions: sanitizePrescriptions(parseJsonSafe(row.prescriptions_json, [])),
      clinicalLocks: normalizeClinicalLocks(parseJsonSafe(row.clinical_locks_json, {})),
      isPinned: viewerPin ? Number(viewerPin.is_pinned) === 1 : false,
      pinnedNote: viewerPin ? String(viewerPin.pinned_note || '') : '',
      pinnedByVetCount: pinnedRows.length,
      pinnedNotes: pinnedRows
        .map((r) => String(r.pinned_note || '').trim())
        .filter(Boolean),
      ownerUpdatedAt: row.owner_updated_at,
      clinicalUpdatedAt: row.clinical_updated_at,
      updatedAt: row.updated_at,
    };
  }

  findPetById(petId, viewerUserId = '') {
    const row = this.db
      .prepare('SELECT * FROM pets WHERE id = ?')
      .get(Number(petId));
    return this._hydratePetRow(row, viewerUserId);
  }

  findPetByShareCode(shareCode) {
    const clean = String(shareCode || '').trim().toUpperCase();
    if (!clean) return null;
    const row = this.db
      .prepare('SELECT * FROM pets WHERE share_code = ?')
      .get(clean);
    return this._hydratePetRow(row);
  }

  isVetLinked(vetId, petId) {
    const row = this.db
      .prepare('SELECT 1 FROM vet_patients WHERE vet_id = ? AND pet_id = ?')
      .get(String(vetId), Number(petId));
    return Boolean(row);
  }

  listPetsForUser(userId) {
    const rows = this.db
      .prepare(
        `SELECT DISTINCT p.* FROM pets p
         LEFT JOIN vet_patients vp ON vp.pet_id = p.id
         WHERE p.owner_id = ? OR vp.vet_id = ?
         ORDER BY p.id ASC`
      )
      .all(String(userId), String(userId));
    return rows.map((r) => this._hydratePetRow(r, userId));
  }

  _isTombstoned(ownerId, petId) {
    const row = this.db
      .prepare('SELECT 1 FROM deleted_pets WHERE pet_id = ? AND owner_id = ?')
      .get(Number(petId), String(ownerId));
    return Boolean(row);
  }

  upsertPetForOwner(ownerId, incoming) {
    const petId = Number(incoming.id);
    if (!Number.isSafeInteger(petId) || petId <= 0) {
      throw new Error('Invalid pet id');
    }

    if (this._isTombstoned(ownerId, petId)) {
      return null;
    }

    const existing = this.findPetById(petId);
    if (existing && existing.ownerId !== ownerId) {
      return null;
    }

    const nowIso = new Date().toISOString();
    const inOwnerTs = incoming.ownerUpdatedAt || incoming.updatedAt || nowIso;
    const inClinicalTs = incoming.clinicalUpdatedAt || incoming.updatedAt || nowIso;

    if (!existing) {
      const shareCode =
        typeof incoming.shareCode === 'string' && incoming.shareCode.trim()
          ? incoming.shareCode.trim().toUpperCase()
          : generateShareCode();
      const files = incoming.files && typeof incoming.files === 'object'
        ? {
            petImage: String(incoming.files.petImage || ''),
            vaccineCard: String(incoming.files.vaccineCard || ''),
            exams: Array.isArray(incoming.files.exams) ? incoming.files.exams : [],
          }
        : { petImage: '', vaccineCard: '', exams: [] };
      const emergency =
        incoming.emergencyContact && typeof incoming.emergencyContact === 'object'
          ? {
              name: String(incoming.emergencyContact.name || ''),
              phone: String(incoming.emergencyContact.phone || ''),
              address: String(incoming.emergencyContact.address || ''),
            }
          : { name: '', phone: '', address: '' };

      const prescriptions = ownerUserIsVet(this, ownerId)
        ? sanitizePrescriptions(incoming.prescriptions)
        : [];
      const clinicalLocks = normalizeClinicalLocks(
        ownerUserIsVet(this, ownerId) ? incoming.clinicalLocks : {}
      );

      this.db
        .prepare(
          `INSERT INTO pets (
            id, owner_id, share_code, name, type, birthday, weight, gender, breed, chip,
            last_vaccine_date, next_vaccine_date, vaccine_type,
            last_deworming_date, next_deworming_date, deworming_product,
            medical_history_json, weight_history_json, files_json, emergency_contact_json,
            prescriptions_json, clinical_locks_json,
            owner_updated_at, clinical_updated_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
        )
        .run(
          petId,
          String(ownerId),
          shareCode,
          String(incoming.name || ''),
          String(incoming.type || ''),
          String(incoming.birthday || ''),
          String(incoming.weight || ''),
          String(incoming.gender || ''),
          String(incoming.breed || ''),
          String(incoming.chip || 'no'),
          String(incoming.lastVaccineDate || ''),
          String(incoming.nextVaccineDate || ''),
          String(incoming.vaccineType || ''),
          String(incoming.lastDewormingDate || ''),
          String(incoming.nextDewormingDate || ''),
          String(incoming.dewormingProduct || ''),
          JSON.stringify(Array.isArray(incoming.medicalHistory) ? incoming.medicalHistory : []),
          JSON.stringify(Array.isArray(incoming.weightHistory) ? incoming.weightHistory : []),
          JSON.stringify(files),
          JSON.stringify(emergency),
          JSON.stringify(prescriptions),
          JSON.stringify(clinicalLocks),
          String(inOwnerTs),
          String(inClinicalTs),
          nowIso
        );
      return this.findPetById(petId, ownerId);
    }

    const ownerIsVet = ownerUserIsVet(this, ownerId);
    const locks = normalizeClinicalLocks(existing.clinicalLocks);
    const allowOwnerVaccine = ownerIsVet || !locks.vaccineByVet;
    const allowOwnerDeworming = ownerIsVet || !locks.dewormingByVet;

    const updateOwnerFields = isNewerIso(inOwnerTs, existing.ownerUpdatedAt);
    const updateClinicalFields = isNewerIso(inClinicalTs, existing.clinicalUpdatedAt);

    const incomingFiles = incoming.files && typeof incoming.files === 'object' ? incoming.files : {};
    const mergedExams = updateClinicalFields
      ? (ownerIsVet
          ? (Array.isArray(incomingFiles.exams) ? incomingFiles.exams : existing.files.exams)
          : mergeExamsPreservingVet(existing.files.exams, incomingFiles.exams))
      : existing.files.exams;
    const mergedFiles = {
      petImage: updateOwnerFields
        ? String(incomingFiles.petImage ?? existing.files.petImage ?? '')
        : String(existing.files.petImage ?? ''),
      vaccineCard: updateClinicalFields && allowOwnerVaccine
        ? String(incomingFiles.vaccineCard ?? existing.files.vaccineCard ?? '')
        : String(existing.files.vaccineCard ?? ''),
      exams: mergedExams,
    };

    const mergedHistory = updateClinicalFields
      ? (ownerIsVet && Array.isArray(incoming.medicalHistory)
          ? incoming.medicalHistory
          : mergeHistoryPreservingVet(existing.medicalHistory, incoming.medicalHistory))
      : existing.medicalHistory;

    const nextPrescriptions =
      updateClinicalFields && ownerIsVet && Array.isArray(incoming.prescriptions)
        ? sanitizePrescriptions(incoming.prescriptions)
        : existing.prescriptions;

    const nextShareCode =
      updateOwnerFields &&
      typeof incoming.shareCode === 'string' &&
      incoming.shareCode.trim()
        ? incoming.shareCode.trim().toUpperCase()
        : existing.shareCode;

    this.db
      .prepare(
        `UPDATE pets SET
          share_code = ?, name = ?, type = ?, birthday = ?, gender = ?, breed = ?, chip = ?,
          emergency_contact_json = ?, owner_updated_at = ?,
          weight = ?, last_vaccine_date = ?, next_vaccine_date = ?, vaccine_type = ?,
          last_deworming_date = ?, next_deworming_date = ?, deworming_product = ?,
          medical_history_json = ?, weight_history_json = ?, prescriptions_json = ?,
          clinical_locks_json = ?, clinical_updated_at = ?,
          files_json = ?, updated_at = ?
         WHERE id = ? AND owner_id = ?`
      )
      .run(
        nextShareCode,
        updateOwnerFields ? String(incoming.name ?? existing.name) : existing.name,
        updateOwnerFields ? String(incoming.type ?? existing.type) : existing.type,
        updateOwnerFields ? String(incoming.birthday ?? existing.birthday) : existing.birthday,
        updateOwnerFields ? String(incoming.gender ?? existing.gender) : existing.gender,
        updateOwnerFields ? String(incoming.breed ?? existing.breed) : existing.breed,
        updateOwnerFields ? String(incoming.chip ?? existing.chip) : existing.chip,
        JSON.stringify(
          updateOwnerFields && incoming.emergencyContact
            ? incoming.emergencyContact
            : existing.emergencyContact
        ),
        updateOwnerFields ? String(inOwnerTs) : existing.ownerUpdatedAt,
        updateClinicalFields ? String(incoming.weight ?? existing.weight) : existing.weight,
        updateClinicalFields && allowOwnerVaccine
          ? String(incoming.lastVaccineDate ?? existing.lastVaccineDate)
          : existing.lastVaccineDate,
        updateClinicalFields && allowOwnerVaccine
          ? String(incoming.nextVaccineDate ?? existing.nextVaccineDate)
          : existing.nextVaccineDate,
        updateClinicalFields && allowOwnerVaccine
          ? String(incoming.vaccineType ?? existing.vaccineType)
          : existing.vaccineType,
        updateClinicalFields && allowOwnerDeworming
          ? String(incoming.lastDewormingDate ?? existing.lastDewormingDate)
          : existing.lastDewormingDate,
        updateClinicalFields && allowOwnerDeworming
          ? String(incoming.nextDewormingDate ?? existing.nextDewormingDate)
          : existing.nextDewormingDate,
        updateClinicalFields && allowOwnerDeworming
          ? String(incoming.dewormingProduct ?? existing.dewormingProduct)
          : existing.dewormingProduct,
        JSON.stringify(mergedHistory),
        JSON.stringify(
          updateClinicalFields && Array.isArray(incoming.weightHistory)
            ? incoming.weightHistory
            : existing.weightHistory
        ),
        JSON.stringify(nextPrescriptions),
        JSON.stringify(locks),
        updateClinicalFields ? String(inClinicalTs) : existing.clinicalUpdatedAt,
        JSON.stringify(mergedFiles),
        nowIso,
        petId,
        String(ownerId)
      );

    return this.findPetById(petId, ownerId);
  }

  updatePetClinicalForVet(vetId, petId, incoming) {
    if (!this.isVetLinked(vetId, petId)) {
      return { forbidden: true, pet: null };
    }
    const existing = this.findPetById(petId, vetId);
    if (!existing) {
      return { forbidden: false, pet: null };
    }

    const nowIso = new Date().toISOString();
    const inClinicalTs = incoming.clinicalUpdatedAt || incoming.updatedAt || nowIso;
    if (!isNewerIso(inClinicalTs, existing.clinicalUpdatedAt)) {
      return { forbidden: false, pet: existing };
    }

    const vetUser = this.findUserById(vetId);
    const vetName = vetUser?.name || '';
    const locks = normalizeClinicalLocks(existing.clinicalLocks);

    const nextLastVac = String(incoming.lastVaccineDate ?? existing.lastVaccineDate);
    const nextNextVac = String(incoming.nextVaccineDate ?? existing.nextVaccineDate);
    const nextVacType = String(incoming.vaccineType ?? existing.vaccineType);
    const incomingFiles = incoming.files && typeof incoming.files === 'object' ? incoming.files : {};
    const nextVacCard = String(incomingFiles.vaccineCard ?? existing.files.vaccineCard ?? '');

    if (
      (nextLastVac && nextLastVac !== existing.lastVaccineDate) ||
      (nextNextVac && nextNextVac !== existing.nextVaccineDate) ||
      (nextVacType && nextVacType !== existing.vaccineType) ||
      (nextVacCard && nextVacCard !== existing.files.vaccineCard)
    ) {
      locks.vaccineByVet = true;
      if (vetName) locks.vaccineVetName = vetName;
    }

    const nextLastDew = String(incoming.lastDewormingDate ?? existing.lastDewormingDate);
    const nextNextDew = String(incoming.nextDewormingDate ?? existing.nextDewormingDate);
    const nextDewProd = String(incoming.dewormingProduct ?? existing.dewormingProduct);

    if (
      (nextLastDew && nextLastDew !== existing.lastDewormingDate) ||
      (nextNextDew && nextNextDew !== existing.nextDewormingDate) ||
      (nextDewProd && nextDewProd !== existing.dewormingProduct)
    ) {
      locks.dewormingByVet = true;
      if (vetName) locks.dewormingVetName = vetName;
    }

    const mergedFiles = {
      petImage: String(existing.files.petImage || ''),
      vaccineCard: nextVacCard,
      exams: Array.isArray(incomingFiles.exams)
        ? incomingFiles.exams
        : existing.files.exams,
    };

    const nextPrescriptions = Array.isArray(incoming.prescriptions)
      ? sanitizePrescriptions(incoming.prescriptions)
      : existing.prescriptions;

    this.db
      .prepare(
        `UPDATE pets SET
          weight = ?, last_vaccine_date = ?, next_vaccine_date = ?, vaccine_type = ?,
          last_deworming_date = ?, next_deworming_date = ?, deworming_product = ?,
          medical_history_json = ?, weight_history_json = ?, files_json = ?,
          prescriptions_json = ?, clinical_locks_json = ?,
          clinical_updated_at = ?, updated_at = ?
         WHERE id = ?`
      )
      .run(
        String(incoming.weight ?? existing.weight),
        nextLastVac,
        nextNextVac,
        nextVacType,
        nextLastDew,
        nextNextDew,
        nextDewProd,
        JSON.stringify(
          Array.isArray(incoming.medicalHistory)
            ? incoming.medicalHistory
            : existing.medicalHistory
        ),
        JSON.stringify(
          Array.isArray(incoming.weightHistory)
            ? incoming.weightHistory
            : existing.weightHistory
        ),
        JSON.stringify(mergedFiles),
        JSON.stringify(nextPrescriptions),
        JSON.stringify(locks),
        String(inClinicalTs),
        nowIso,
        Number(petId)
      );

    return { forbidden: false, pet: this.findPetById(petId, vetId) };
  }

  deletePetForOwner(ownerId, petId) {
    const existing = this.findPetById(petId);
    if (!existing) return false;
    if (existing.ownerId !== ownerId) return false;
    const nowIso = new Date().toISOString();
    this.db.exec('BEGIN;');
    try {
      this.db
        .prepare('DELETE FROM pets WHERE id = ? AND owner_id = ?')
        .run(Number(petId), String(ownerId));
      this.db
        .prepare(
          `INSERT INTO deleted_pets (pet_id, owner_id, deleted_at)
           VALUES (?, ?, ?)
           ON CONFLICT(pet_id, owner_id) DO UPDATE SET deleted_at = excluded.deleted_at`
        )
        .run(Number(petId), String(ownerId), nowIso);
      this.db.exec('COMMIT;');
      return true;
    } catch (err) {
      this.db.exec('ROLLBACK;');
      throw err;
    }
  }

  linkVetToPet(vetId, shareCode) {
    const pet = this.findPetByShareCode(shareCode);
    if (!pet) return null;
    if (pet.ownerId === vetId) return this.findPetById(pet.id, vetId);
    const nowIso = new Date().toISOString();
    const res = this.db
      .prepare(
        `INSERT OR IGNORE INTO vet_patients (vet_id, pet_id, linked_at)
         VALUES (?, ?, ?)`
      )
      .run(String(vetId), Number(pet.id), nowIso);
    if (res.changes > 0) {
      // Avanza updated_at para que el sync delta del dueño reciba linkedVetIds
      this.db
        .prepare('UPDATE pets SET updated_at = ? WHERE id = ?')
        .run(nowIso, Number(pet.id));
    }
    return this.findPetById(pet.id, vetId);
  }

  unlinkVetFromPet(vetId, petId) {
    const res = this.db
      .prepare('DELETE FROM vet_patients WHERE vet_id = ? AND pet_id = ?')
      .run(String(vetId), Number(petId));
    if (res.changes > 0) {
      this.db
        .prepare('UPDATE pets SET updated_at = ? WHERE id = ?')
        .run(new Date().toISOString(), Number(petId));
    }
    return res.changes > 0;
  }

  setVetPin(vetId, petId, { isPinned, note = '' }) {
    if (!this.isVetLinked(vetId, petId)) return null;
    const cleanNote = isPinned ? String(note || '').trim().slice(0, 120) : '';
    const nowIso = new Date().toISOString();
    this.db
      .prepare(
        `UPDATE vet_patients SET is_pinned = ?, pinned_note = ?, pinned_updated_at = ?
         WHERE vet_id = ? AND pet_id = ?`
      )
      .run(isPinned ? 1 : 0, cleanNote, nowIso, String(vetId), Number(petId));
    this.db
      .prepare('UPDATE pets SET updated_at = ? WHERE id = ?')
      .run(nowIso, Number(petId));
    return this.findPetById(petId, vetId);
  }

  _mapMessageRow(row) {
    return {
      id: row.id,
      petId: Number(row.pet_id),
      senderId: row.sender_id,
      senderName: row.sender_name,
      senderRole: row.sender_role === 'vet' ? 'vet' : 'owner',
      body: row.body,
      readBy: parseJsonSafe(row.read_by_json, []),
      createdAt: row.created_at,
    };
  }

  listPetMessages(petId, limit = 100) {
    const rows = this.db
      .prepare(
        `SELECT * FROM (
           SELECT * FROM pet_messages WHERE pet_id = ? ORDER BY created_at DESC LIMIT ?
         ) sub ORDER BY created_at ASC`
      )
      .all(Number(petId), Number(limit));
    return rows.map((r) => this._mapMessageRow(r));
  }

  listMessagesForUser(userId) {
    const rows = this.db
      .prepare(
        `SELECT DISTINCT m.* FROM pet_messages m
         JOIN pets p ON p.id = m.pet_id
         LEFT JOIN vet_patients vp ON vp.pet_id = p.id
         WHERE p.owner_id = ? OR vp.vet_id = ?
         ORDER BY m.created_at ASC`
      )
      .all(String(userId), String(userId));
    return rows.map((r) => this._mapMessageRow(r));
  }

  createPetMessage({ petId, senderId, senderName, senderRole, body }) {
    const id = `msg_${crypto.randomUUID()}`;
    const nowIso = new Date().toISOString();
    const readBy = [String(senderId)];
    this.db
      .prepare(
        `INSERT INTO pet_messages (id, pet_id, sender_id, sender_name, sender_role, body, read_by_json, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`
      )
      .run(
        id,
        Number(petId),
        String(senderId),
        String(senderName || ''),
        senderRole === 'vet' ? 'vet' : 'owner',
        String(body).trim(),
        JSON.stringify(readBy),
        nowIso
      );
    const row = this.db.prepare('SELECT * FROM pet_messages WHERE id = ?').get(id);
    return this._mapMessageRow(row);
  }

  markPetMessagesRead(petId, userId) {
    const rows = this.db
      .prepare('SELECT id, read_by_json FROM pet_messages WHERE pet_id = ?')
      .all(Number(petId));
    const uid = String(userId);
    let updated = 0;
    const stmt = this.db.prepare('UPDATE pet_messages SET read_by_json = ? WHERE id = ?');
    for (const r of rows) {
      const list = parseJsonSafe(r.read_by_json, []);
      if (!list.includes(uid)) {
        list.push(uid);
        stmt.run(JSON.stringify(list), r.id);
        updated += 1;
      }
    }
    return updated;
  }

  syncTombstonesAndFetchSince(userId, deletedIds = [], sinceIso = null) {
    for (const rawId of deletedIds) {
      const petId = Number(rawId);
      if (!Number.isSafeInteger(petId) || petId <= 0) continue;
      const pet = this.findPetById(petId);
      if (pet && pet.ownerId === userId) {
        this.deletePetForOwner(userId, petId);
      } else if (pet && this.isVetLinked(userId, petId)) {
        this.unlinkVetFromPet(userId, petId);
      }
    }

    const serverTime = new Date().toISOString();
    const allUserPets = this.listPetsForUser(userId);
    const activePetIds = allUserPets.map((pet) => Number(pet.id));
    const pets = allUserPets.filter((pet) => {
      if (!sinceIso) return true;
      return isNewerIso(pet.updatedAt, sinceIso);
    });
    const messages = this.listMessagesForUser(userId);

    const tombstoneRows = sinceIso
      ? this.db
          .prepare(
            'SELECT pet_id FROM deleted_pets WHERE owner_id = ? AND deleted_at >= ?'
          )
          .all(String(userId), String(sinceIso))
      : this.db
          .prepare('SELECT pet_id FROM deleted_pets WHERE owner_id = ?')
          .all(String(userId));

    return {
      pets,
      deletedIds: tombstoneRows.map((r) => Number(r.pet_id)),
      activePetIds,
      messages,
      serverTime,
    };
  }

  _mapTicketRow(row, { includeAdminFields = false } = {}) {
    if (!row) return null;
    const base = {
      id: row.id,
      userId: row.user_id ?? null,
      userName: row.user_name || '',
      userRole: row.user_role === 'vet' ? 'vet' : 'owner',
      clinicName: row.clinic_name || '',
      category: row.category || 'other',
      title: row.title || '',
      description: row.description || '',
      appVersion: row.app_version || '',
      platform: row.platform || '',
      status: row.status || 'open',
      priority: row.priority || 'normal',
      adminReply: row.admin_reply || '',
      tags: parseJsonSafe(row.tags_json, []),
      createdAt: row.created_at,
      updatedAt: row.updated_at,
      resolvedAt: row.resolved_at || '',
    };
    if (includeAdminFields) {
      base.userEmail = row.user_email || '';
      base.adminNotes = row.admin_notes || '';
    }
    return base;
  }

  createSupportTicket({
    user,
    category,
    title,
    description,
    appVersion = '',
    platform = '',
  }) {
    const allowedCats = new Set(['feature_request', 'bug', 'clinical_workflow', 'ux', 'other']);
    const cleanCat = allowedCats.has(category) ? category : 'other';
    const id = `tkt_${crypto.randomUUID()}`;
    const nowIso = new Date().toISOString();
    this.db
      .prepare(
        `INSERT INTO support_tickets (
          id, user_id, user_name, user_email, user_role, clinic_name,
          category, title, description, app_version, platform,
          status, priority, admin_reply, admin_notes, tags_json,
          created_at, updated_at, resolved_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'open', 'normal', '', '', '[]', ?, ?, '')`
      )
      .run(
        id,
        user.id,
        user.name || '',
        user.email || '',
        user.role === 'vet' ? 'vet' : 'owner',
        user.clinicName || '',
        cleanCat,
        String(title).trim().slice(0, 140),
        String(description).trim().slice(0, 2000),
        String(appVersion || '').slice(0, 40),
        String(platform || '').slice(0, 40),
        nowIso,
        nowIso
      );
    const row = this.db.prepare('SELECT * FROM support_tickets WHERE id = ?').get(id);
    return this._mapTicketRow(row, { includeAdminFields: false });
  }

  listSupportTicketsForUser(userId) {
    const rows = this.db
      .prepare(
        `SELECT * FROM support_tickets
         WHERE user_id = ?
         ORDER BY created_at DESC LIMIT 100`
      )
      .all(String(userId));
    return rows.map((r) => this._mapTicketRow(r, { includeAdminFields: false }));
  }

  adminListTickets({ status = '', category = '', role = '', q = '', limit = 200 } = {}) {
    const clauses = [];
    const params = [];
    if (status) {
      clauses.push('status = ?');
      params.push(String(status));
    }
    if (category) {
      clauses.push('category = ?');
      params.push(String(category));
    }
    if (role) {
      clauses.push('user_role = ?');
      params.push(String(role));
    }
    if (q && String(q).trim()) {
      const like = `%${String(q).trim()}%`;
      clauses.push('(title LIKE ? OR description LIKE ? OR user_name LIKE ? OR user_email LIKE ?)');
      params.push(like, like, like, like);
    }
    const where = clauses.length ? `WHERE ${clauses.join(' AND ')}` : '';
    const safeLimit = Math.min(Math.max(Number(limit) || 200, 1), 5000);
    const rows = this.db
      .prepare(`SELECT * FROM support_tickets ${where} ORDER BY created_at DESC LIMIT ?`)
      .all(...params, safeLimit);
    return rows.map((r) => this._mapTicketRow(r, { includeAdminFields: true }));
  }

  adminUpdateTicket(ticketId, updates = {}) {
    const existing = this.db
      .prepare('SELECT * FROM support_tickets WHERE id = ?')
      .get(String(ticketId));
    if (!existing) return null;

    const allowedStatuses = new Set(['open', 'in_review', 'resolved', 'closed']);
    const allowedPriorities = new Set(['low', 'normal', 'high', 'urgent']);
    const nextStatus = allowedStatuses.has(updates.status) ? updates.status : existing.status;
    const nextPriority = allowedPriorities.has(updates.priority) ? updates.priority : existing.priority;
    const nextReply = typeof updates.adminReply === 'string'
      ? updates.adminReply.trim().slice(0, 2000)
      : existing.admin_reply;
    const nextNotes = typeof updates.adminNotes === 'string'
      ? updates.adminNotes.trim().slice(0, 2000)
      : existing.admin_notes;
    const nextTags = Array.isArray(updates.tags)
      ? updates.tags.map((t) => String(t).trim().slice(0, 40)).filter(Boolean).slice(0, 12)
      : parseJsonSafe(existing.tags_json, []);

    const nowIso = new Date().toISOString();
    const resolvedAt =
      (nextStatus === 'resolved' || nextStatus === 'closed') && !existing.resolved_at
        ? nowIso
        : (nextStatus === 'open' || nextStatus === 'in_review' ? '' : existing.resolved_at);

    this.db
      .prepare(
        `UPDATE support_tickets
         SET status = ?, priority = ?, admin_reply = ?, admin_notes = ?, tags_json = ?,
             updated_at = ?, resolved_at = ?
         WHERE id = ?`
      )
      .run(
        nextStatus,
        nextPriority,
        nextReply,
        nextNotes,
        JSON.stringify(nextTags),
        nowIso,
        resolvedAt,
        String(ticketId)
      );
    const updated = this.db.prepare('SELECT * FROM support_tickets WHERE id = ?').get(String(ticketId));
    return this._mapTicketRow(updated, { includeAdminFields: true });
  }

  recordTelemetryEvent({
    source = 'client',
    level = 'error',
    errorType = '',
    message = '',
    stackExcerpt = '',
    route = '',
    appVersion = '',
    platform = '',
    userRole = '',
  }) {
    const id = `tel_${crypto.randomUUID()}`;
    const nowIso = new Date().toISOString();
    const cleanSource = source === 'server' ? 'server' : 'client';
    const allowedLevels = new Set(['info', 'warning', 'error', 'fatal']);
    const cleanLevel = allowedLevels.has(level) ? level : 'error';

    this.db
      .prepare(
        `INSERT INTO telemetry_events (
          id, source, level, error_type, message, stack_excerpt,
          route, app_version, platform, user_role, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
      )
      .run(
        id,
        cleanSource,
        cleanLevel,
        String(errorType || '').slice(0, 120),
        String(message || '').slice(0, 600),
        String(stackExcerpt || '').slice(0, 1200),
        String(route || '').slice(0, 120),
        String(appVersion || '').slice(0, 40),
        String(platform || '').slice(0, 40),
        String(userRole || '').slice(0, 20),
        nowIso
      );

    // Poda eventos antiguos para mantener máximo 5000 registros
    this.db
      .prepare(
        `DELETE FROM telemetry_events
         WHERE id NOT IN (
           SELECT id FROM telemetry_events ORDER BY created_at DESC LIMIT 5000
         )`
      )
      .run();

    return {
      id,
      source: cleanSource,
      level: cleanLevel,
      errorType: String(errorType || '').slice(0, 120),
      message: String(message || '').slice(0, 600),
      stackExcerpt: String(stackExcerpt || '').slice(0, 1200),
      route: String(route || '').slice(0, 120),
      appVersion: String(appVersion || '').slice(0, 40),
      platform: String(platform || '').slice(0, 40),
      userRole: String(userRole || '').slice(0, 20),
      createdAt: nowIso,
    };
  }

  adminListTelemetry({ level = '', source = '', limit = 150 } = {}) {
    const clauses = [];
    const params = [];
    if (level) {
      clauses.push('level = ?');
      params.push(String(level));
    }
    if (source) {
      clauses.push('source = ?');
      params.push(String(source));
    }
    const where = clauses.length ? `WHERE ${clauses.join(' AND ')}` : '';
    const safeLimit = Math.min(Math.max(Number(limit) || 150, 1), 1000);
    const rows = this.db
      .prepare(`SELECT * FROM telemetry_events ${where} ORDER BY created_at DESC LIMIT ?`)
      .all(...params, safeLimit);
    return rows.map((r) => ({
      id: r.id,
      source: r.source,
      level: r.level,
      errorType: r.error_type,
      message: r.message,
      stackExcerpt: r.stack_excerpt,
      route: r.route,
      appVersion: r.app_version,
      platform: r.platform,
      userRole: r.user_role,
      createdAt: r.created_at,
    }));
  }

  adminListUsers({ role = '', q = '', limit = 200 } = {}) {
    const clauses = [];
    const params = [];
    if (role === 'vet' || role === 'owner') {
      clauses.push('u.role = ?');
      params.push(role);
    }
    if (q && String(q).trim()) {
      const like = `%${String(q).trim()}%`;
      clauses.push('(u.name LIKE ? OR u.email LIKE ? OR u.clinic_name LIKE ? OR u.phone LIKE ?)');
      params.push(like, like, like, like);
    }
    const where = clauses.length ? `WHERE ${clauses.join(' AND ')}` : '';
    const safeLimit = Math.min(Math.max(Number(limit) || 200, 1), 5000);
    const rows = this.db
      .prepare(
        `SELECT u.*,
                (SELECT COUNT(*) FROM pets p WHERE p.owner_id = u.id) AS owned_pets_count,
                (SELECT COUNT(*) FROM vet_patients vp WHERE vp.vet_id = u.id) AS linked_pets_count
         FROM users u
         ${where}
         ORDER BY u.created_at DESC LIMIT ?`
      )
      .all(...params, safeLimit);

    return rows.map((r) => ({
      ...mapUserRow(r),
      ownedPetsCount: Number(r.owned_pets_count) || 0,
      linkedPetsCount: Number(r.linked_pets_count) || 0,
    }));
  }

  adminGetUserDetail(userId) {
    const user = this.findUserById(userId);
    if (!user) return null;
    const pets = this.listPetsForUser(userId);
    const tickets = this.listSupportTicketsForUser(userId);
    return { user, pets, tickets };
  }

  adminUpdateUser(userId, updates = {}) {
    const current = this.findUserById(userId);
    if (!current) return null;

    const nextName =
      typeof updates.name === 'string' && updates.name.trim()
        ? updates.name.trim()
        : current.name;
    const nextPhone =
      typeof updates.phone === 'string' ? updates.phone.trim() : current.phone;
    const nextRole =
      updates.role === 'vet' || updates.role === 'owner' ? updates.role : current.role;
    const nextClinic =
      typeof updates.clinicName === 'string'
        ? updates.clinicName.trim()
        : current.clinicName;
    const nextSuspended =
      typeof updates.isSuspended === 'boolean' ? updates.isSuspended : current.isSuspended;

    this.db
      .prepare(
        `UPDATE users
         SET name = ?, phone = ?, role = ?, clinic_name = ?, is_suspended = ?
         WHERE id = ?`
      )
      .run(
        nextName,
        nextPhone,
        nextRole,
        nextClinic,
        nextSuspended ? 1 : 0,
        String(userId)
      );
    // Si deja de ser veterinario, limpia sus vínculos vet_patients
    if (current.role === 'vet' && nextRole === 'owner') {
      this.db
        .prepare('DELETE FROM vet_patients WHERE vet_id = ?')
        .run(String(userId));
    }
    return this.findUserById(userId);
  }

  adminUpdateUserPasswordHash(userId, passwordHash) {
    const res = this.db
      .prepare(
        'UPDATE users SET password_hash = ?, token_version = COALESCE(token_version, 1) + 1 WHERE id = ?'
      )
      .run(String(passwordHash), String(userId));
    return res.changes > 0;
  }

  adminGetOverviewStats() {
    const usersTotal = Number(this.db.prepare('SELECT COUNT(*) AS c FROM users').get().c) || 0;
    const vetsTotal = Number(this.db.prepare("SELECT COUNT(*) AS c FROM users WHERE role = 'vet'").get().c) || 0;
    const ownersTotal = Number(this.db.prepare("SELECT COUNT(*) AS c FROM users WHERE role = 'owner'").get().c) || 0;
    const petsTotal = Number(this.db.prepare('SELECT COUNT(*) AS c FROM pets').get().c) || 0;
    const openTickets = Number(this.db.prepare("SELECT COUNT(*) AS c FROM support_tickets WHERE status IN ('open', 'in_review')").get().c) || 0;
    const telemetryErrors = Number(this.db.prepare("SELECT COUNT(*) AS c FROM telemetry_events WHERE level IN ('error', 'fatal')").get().c) || 0;

    const petRows = this.db.prepare('SELECT prescriptions_json FROM pets').all();
    let activePrescriptions = 0;
    for (const r of petRows) {
      const list = parseJsonSafe(r.prescriptions_json, []);
      for (const rx of list) {
        if (Array.isArray(rx.items) && rx.items.some((it) => it.isActive !== false)) {
          activePrescriptions += 1;
        }
      }
    }

    return {
      totalUsers: usersTotal,
      totalVets: vetsTotal,
      totalOwners: ownersTotal,
      totalPets: petsTotal,
      activePrescriptions,
      openTickets,
      telemetryErrors,
    };
  }

  listAllPetsForDataset(limit = 5000) {
    const rows = this.db
      .prepare('SELECT * FROM pets ORDER BY updated_at DESC LIMIT ?')
      .all(Math.min(Math.max(Number(limit) || 5000, 1), 10000));
    return rows.map((r) => this._hydratePetRow(r, ''));
  }
}

function ownerUserIsVet(store, userId) {
  const user = store.findUserById(userId);
  return user?.role === 'vet';
}

module.exports = {
  openDatabase,
  DbStore,
  generateShareCode,
};
