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
  return db;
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
    const res = this.db
      .prepare('DELETE FROM users WHERE id = ?')
      .run(String(userId));
    return res.changes > 0;
  }

  _hydratePetRow(row) {
    if (!row) return null;
    const vetRows = this.db
      .prepare('SELECT vet_id FROM vet_patients WHERE pet_id = ? ORDER BY linked_at ASC')
      .all(row.id);
    const linkedVetIds = vetRows.map((r) => r.vet_id);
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
      ownerUpdatedAt: row.owner_updated_at,
      clinicalUpdatedAt: row.clinical_updated_at,
      updatedAt: row.updated_at,
    };
  }

  findPetById(petId) {
    const row = this.db
      .prepare('SELECT * FROM pets WHERE id = ?')
      .get(Number(petId));
    return this._hydratePetRow(row);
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
    return rows.map((r) => this._hydratePetRow(r));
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

      this.db
        .prepare(
          `INSERT INTO pets (
            id, owner_id, share_code, name, type, birthday, weight, gender, breed, chip,
            last_vaccine_date, next_vaccine_date, vaccine_type,
            last_deworming_date, next_deworming_date, deworming_product,
            medical_history_json, weight_history_json, files_json, emergency_contact_json,
            owner_updated_at, clinical_updated_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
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
          String(inOwnerTs),
          String(inClinicalTs),
          nowIso
        );
      return this.findPetById(petId);
    }

    const updateOwnerFields = isNewerIso(inOwnerTs, existing.ownerUpdatedAt);
    const updateClinicalFields = isNewerIso(inClinicalTs, existing.clinicalUpdatedAt);

    const incomingFiles = incoming.files && typeof incoming.files === 'object' ? incoming.files : {};
    const mergedFiles = {
      petImage: updateOwnerFields
        ? String(incomingFiles.petImage ?? existing.files.petImage ?? '')
        : String(existing.files.petImage ?? ''),
      vaccineCard: updateClinicalFields
        ? String(incomingFiles.vaccineCard ?? existing.files.vaccineCard ?? '')
        : String(existing.files.vaccineCard ?? ''),
      exams: updateClinicalFields
        ? (Array.isArray(incomingFiles.exams) ? incomingFiles.exams : existing.files.exams)
        : existing.files.exams,
    };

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
          medical_history_json = ?, weight_history_json = ?, clinical_updated_at = ?,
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
        updateClinicalFields
          ? String(incoming.lastVaccineDate ?? existing.lastVaccineDate)
          : existing.lastVaccineDate,
        updateClinicalFields
          ? String(incoming.nextVaccineDate ?? existing.nextVaccineDate)
          : existing.nextVaccineDate,
        updateClinicalFields
          ? String(incoming.vaccineType ?? existing.vaccineType)
          : existing.vaccineType,
        updateClinicalFields
          ? String(incoming.lastDewormingDate ?? existing.lastDewormingDate)
          : existing.lastDewormingDate,
        updateClinicalFields
          ? String(incoming.nextDewormingDate ?? existing.nextDewormingDate)
          : existing.nextDewormingDate,
        updateClinicalFields
          ? String(incoming.dewormingProduct ?? existing.dewormingProduct)
          : existing.dewormingProduct,
        JSON.stringify(
          updateClinicalFields && Array.isArray(incoming.medicalHistory)
            ? incoming.medicalHistory
            : existing.medicalHistory
        ),
        JSON.stringify(
          updateClinicalFields && Array.isArray(incoming.weightHistory)
            ? incoming.weightHistory
            : existing.weightHistory
        ),
        updateClinicalFields ? String(inClinicalTs) : existing.clinicalUpdatedAt,
        JSON.stringify(mergedFiles),
        nowIso,
        petId,
        String(ownerId)
      );

    return this.findPetById(petId);
  }

  updatePetClinicalForVet(vetId, petId, incoming) {
    if (!this.isVetLinked(vetId, petId)) {
      return { forbidden: true, pet: null };
    }
    const existing = this.findPetById(petId);
    if (!existing) {
      return { forbidden: false, pet: null };
    }

    const nowIso = new Date().toISOString();
    const inClinicalTs = incoming.clinicalUpdatedAt || incoming.updatedAt || nowIso;
    if (!isNewerIso(inClinicalTs, existing.clinicalUpdatedAt)) {
      return { forbidden: false, pet: existing };
    }

    const incomingFiles = incoming.files && typeof incoming.files === 'object' ? incoming.files : {};
    const mergedFiles = {
      petImage: String(existing.files.petImage || ''),
      vaccineCard: String(incomingFiles.vaccineCard ?? existing.files.vaccineCard ?? ''),
      exams: Array.isArray(incomingFiles.exams)
        ? incomingFiles.exams
        : existing.files.exams,
    };

    this.db
      .prepare(
        `UPDATE pets SET
          weight = ?, last_vaccine_date = ?, next_vaccine_date = ?, vaccine_type = ?,
          last_deworming_date = ?, next_deworming_date = ?, deworming_product = ?,
          medical_history_json = ?, weight_history_json = ?, files_json = ?,
          clinical_updated_at = ?, updated_at = ?
         WHERE id = ?`
      )
      .run(
        String(incoming.weight ?? existing.weight),
        String(incoming.lastVaccineDate ?? existing.lastVaccineDate),
        String(incoming.nextVaccineDate ?? existing.nextVaccineDate),
        String(incoming.vaccineType ?? existing.vaccineType),
        String(incoming.lastDewormingDate ?? existing.lastDewormingDate),
        String(incoming.nextDewormingDate ?? existing.nextDewormingDate),
        String(incoming.dewormingProduct ?? existing.dewormingProduct),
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
        String(inClinicalTs),
        nowIso,
        Number(petId)
      );

    return { forbidden: false, pet: this.findPetById(petId) };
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
    if (pet.ownerId === vetId) return pet;
    this.db
      .prepare(
        `INSERT OR IGNORE INTO vet_patients (vet_id, pet_id, linked_at)
         VALUES (?, ?, ?)`
      )
      .run(String(vetId), Number(pet.id), new Date().toISOString());
    return this.findPetById(pet.id);
  }

  unlinkVetFromPet(vetId, petId) {
    const res = this.db
      .prepare('DELETE FROM vet_patients WHERE vet_id = ? AND pet_id = ?')
      .run(String(vetId), Number(petId));
    return res.changes > 0;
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
      serverTime,
    };
  }
}

module.exports = {
  openDatabase,
  DbStore,
  generateShareCode,
};
