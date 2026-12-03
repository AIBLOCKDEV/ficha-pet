const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const {
  resolveJwtSecret,
  hashPassword,
  verifyPassword,
  signJwt,
  verifyJwt,
  createRateLimiter,
} = require('../security');
const { openDatabase, DbStore } = require('../db');

test('resolveJwtSecret throws in production when missing or short and persists dev secret', () => {
  assert.throws(
    () => resolveJwtSecret({ envSecret: '', nodeEnv: 'production' }),
    /JWT_SECRET/
  );
  assert.throws(
    () => resolveJwtSecret({ envSecret: 'short_secret', nodeEnv: 'production' }),
    /32/
  );

  const prod = resolveJwtSecret({
    envSecret: 'a_very_secure_production_secret_with_more_than_32_chars',
    nodeEnv: 'production',
  });
  assert.equal(prod, 'a_very_secure_production_secret_with_more_than_32_chars');

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'fp-sec-'));
  const secretFile = path.join(tmpDir, '.dev_jwt_secret');
  try {
    const s1 = resolveJwtSecret({
      envSecret: '',
      nodeEnv: 'development',
      devSecretFile: secretFile,
    });
    const s2 = resolveJwtSecret({
      envSecret: '',
      nodeEnv: 'development',
      devSecretFile: secretFile,
    });
    assert.ok(s1.length >= 64);
    assert.equal(s1, s2);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('hashPassword and verifyPassword use scrypt with random salt and reject invalid passwords', () => {
  const h1 = hashPassword('ClaveSegura123!');
  const h2 = hashPassword('ClaveSegura123!');
  assert.ok(h1.startsWith('scrypt$'));
  assert.notEqual(h1, h2);
  assert.equal(verifyPassword('ClaveSegura123!', h1), true);
  assert.equal(verifyPassword('Incorrecta999', h1), false);
  assert.equal(verifyPassword('ClaveSegura123!', 'malformed'), false);
});

test('signJwt and verifyJwt validate signatures and expiration', () => {
  const secret = '0123456789abcdef0123456789abcdef';
  const token = signJwt({ sub: 'usr_1', role: 'owner' }, secret, 3600);
  const claims = verifyJwt(token, secret);
  assert.equal(claims.sub, 'usr_1');
  assert.equal(claims.role, 'owner');
  assert.ok(claims.exp > claims.iat);

  const parts = token.split('.');
  const tampered = `${parts[0]}.${parts[1]}.tampered_sig`;
  assert.equal(verifyJwt(tampered, secret), null);
  assert.equal(verifyJwt(token, 'wrong_secret_0123456789abcdef012345'), null);

  const expired = signJwt({ sub: 'usr_1', role: 'owner' }, secret, -10);
  assert.equal(verifyJwt(expired, secret), null);
});

test('createRateLimiter allows max requests and blocks excess', () => {
  let now = 1000;
  const allow = createRateLimiter({ windowMs: 60000, max: 3, nowFn: () => now });
  assert.equal(allow('1.2.3.4'), true);
  assert.equal(allow('1.2.3.4'), true);
  assert.equal(allow('1.2.3.4'), true);
  assert.equal(allow('1.2.3.4'), false);
  assert.equal(allow('5.6.7.8'), true);
  now += 61000;
  assert.equal(allow('1.2.3.4'), true);
});

test('DbStore isolates pets, links vets by shareCode, prevents resurrection, and cascades delete', () => {
  const db = openDatabase(':memory:');
  const store = new DbStore(db);

  const owner = store.createUser({
    id: 'usr_owner',
    name: 'Ana',
    email: 'ana@fichapet.com',
    passwordHash: hashPassword('Password123'),
    role: 'owner',
  });
  const vet = store.createUser({
    id: 'usr_vet',
    name: 'Dr. Vet',
    email: 'vet@fichapet.com',
    passwordHash: hashPassword('Password123'),
    role: 'vet',
    clinicName: 'Clinica Norte',
  });
  assert.equal(owner.email, 'ana@fichapet.com');
  assert.equal(vet.role, 'vet');

  const pet = store.upsertPetForOwner('usr_owner', {
    id: 10001,
    shareCode: 'FP-AB12CD34',
    name: 'Luna',
    type: 'dog',
    breed: 'Mestizo',
    gender: 'female',
    chip: 'yes',
    weight: '11.5',
    ownerUpdatedAt: '2026-11-30T10:00:00.000Z',
    clinicalUpdatedAt: '2026-11-30T10:00:00.000Z',
  });
  assert.equal(pet.shareCode, 'FP-AB12CD34');
  assert.deepEqual(store.listPetsForUser('usr_vet'), []);

  assert.equal(store.findPetByShareCode('FP-UNKNOWN'), null);
  const linked = store.linkVetToPet('usr_vet', 'FP-AB12CD34');
  assert.equal(linked.id, 10001);
  assert.deepEqual(linked.linkedVetIds, ['usr_vet']);
  assert.equal(store.listPetsForUser('usr_vet').length, 1);

  // Tombstone prevents resurrection
  const deleted = store.deletePetForOwner('usr_owner', 10001);
  assert.equal(deleted, true);
  assert.deepEqual(store.listPetsForUser('usr_owner'), []);
  assert.deepEqual(store.listPetsForUser('usr_vet'), []);
  const syncResult = store.syncTombstonesAndFetchSince('usr_owner', [], null);
  assert.ok(syncResult.deletedIds.includes(10001));

  // Recreate another pet then cascade delete user
  store.upsertPetForOwner('usr_owner', {
    id: 10002,
    shareCode: 'FP-XY98ZW76',
    name: 'Max',
    type: 'cat',
    ownerUpdatedAt: '2026-11-30T11:00:00.000Z',
    clinicalUpdatedAt: '2026-11-30T11:00:00.000Z',
  });
  store.deleteUserCascade('usr_owner');
  assert.equal(store.findUserById('usr_owner'), null);
  assert.deepEqual(store.listPetsForUser('usr_owner'), []);
  db.close();
});

test('openDatabase migrates legacy v2.1 sqlite tables idempotently', () => {
  const { DatabaseSync } = require('node:sqlite');
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'fp-mig-'));
  const dbFile = path.join(tmpDir, 'legacy.sqlite');
  try {
    const legacy = new DatabaseSync(dbFile);
    legacy.exec(`
      CREATE TABLE users (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        email TEXT NOT NULL UNIQUE,
        password_hash TEXT NOT NULL,
        phone TEXT NOT NULL DEFAULT '',
        role TEXT NOT NULL DEFAULT 'owner',
        clinic_name TEXT NOT NULL DEFAULT '',
        avatar_base64 TEXT NOT NULL DEFAULT '',
        theme_seed_index INTEGER NOT NULL DEFAULT 0,
        theme_mode TEXT NOT NULL DEFAULT 'light',
        push_enabled INTEGER NOT NULL DEFAULT 1,
        advance_days INTEGER NOT NULL DEFAULT 14,
        created_at TEXT NOT NULL
      );
      CREATE TABLE pets (
        id INTEGER PRIMARY KEY,
        owner_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        share_code TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL DEFAULT '',
        type TEXT NOT NULL DEFAULT '',
        birthday TEXT NOT NULL DEFAULT '',
        weight TEXT NOT NULL DEFAULT '',
        gender TEXT NOT NULL DEFAULT '',
        breed TEXT NOT NULL DEFAULT '',
        chip TEXT NOT NULL DEFAULT 'no',
        last_vaccine_date TEXT NOT NULL DEFAULT '',
        next_vaccine_date TEXT NOT NULL DEFAULT '',
        vaccine_type TEXT NOT NULL DEFAULT '',
        last_deworming_date TEXT NOT NULL DEFAULT '',
        next_deworming_date TEXT NOT NULL DEFAULT '',
        deworming_product TEXT NOT NULL DEFAULT '',
        medical_history_json TEXT NOT NULL DEFAULT '[]',
        weight_history_json TEXT NOT NULL DEFAULT '[]',
        files_json TEXT NOT NULL DEFAULT '{}',
        emergency_contact_json TEXT NOT NULL DEFAULT '{}',
        owner_updated_at TEXT NOT NULL,
        clinical_updated_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
      CREATE TABLE vet_patients (
        vet_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        pet_id INTEGER NOT NULL REFERENCES pets(id) ON DELETE CASCADE,
        linked_at TEXT NOT NULL,
        PRIMARY KEY (vet_id, pet_id)
      );
      CREATE TABLE deleted_pets (
        pet_id INTEGER NOT NULL,
        owner_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        deleted_at TEXT NOT NULL,
        PRIMARY KEY (pet_id, owner_id)
      );
    `);
    legacy
      .prepare(
        `INSERT INTO users (id, name, email, password_hash, created_at)
         VALUES ('u1', 'Ana', 'ana@test.com', 'h', '2026-11-30T00:00:00Z')`
      )
      .run();
    legacy
      .prepare(
        `INSERT INTO pets (id, owner_id, share_code, name, owner_updated_at, clinical_updated_at, updated_at)
         VALUES (777, 'u1', 'FP-LEG12345', 'Toby', '2026-11-30T00:00:00Z', '2026-11-30T00:00:00Z', '2026-11-30T00:00:00Z')`
      )
      .run();
    legacy.close();

    const migrated = openDatabase(dbFile);
    const petCols = migrated.prepare('PRAGMA table_info(pets)').all().map((c) => c.name);
    const vpCols = migrated.prepare('PRAGMA table_info(vet_patients)').all().map((c) => c.name);
    const msgTable = migrated
      .prepare("SELECT name FROM sqlite_master WHERE type='table' AND name='pet_messages'")
      .get();

    assert.ok(petCols.includes('prescriptions_json'));
    assert.ok(petCols.includes('clinical_locks_json'));
    assert.ok(vpCols.includes('is_pinned'));
    assert.ok(vpCols.includes('pinned_note'));
    assert.ok(vpCols.includes('pinned_updated_at'));
    assert.equal(msgTable.name, 'pet_messages');

    const store = new DbStore(migrated);
    const pet = store.findPetById(777);
    assert.equal(pet.name, 'Toby');
    assert.deepEqual(pet.prescriptions, []);
    migrated.close();
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('DbStore protects vet-authored records from owner edits, manages per-vet pin, and stores pet_messages', () => {
  const db = openDatabase(':memory:');
  const store = new DbStore(db);

  store.createUser({
    id: 'usr_owner',
    name: 'Carlos',
    email: 'carlos@fichapet.com',
    passwordHash: hashPassword('Password123'),
    role: 'owner',
  });
  store.createUser({
    id: 'usr_vet',
    name: 'Dra. Sofía',
    email: 'sofia@fichapet.com',
    passwordHash: hashPassword('Password123'),
    role: 'vet',
    clinicName: 'Vet Centro',
  });

  store.upsertPetForOwner('usr_owner', {
    id: 20001,
    shareCode: 'FP-VETLOCK1',
    name: 'Kira',
    type: 'dog',
    dewormingProduct: 'OwnerInicial',
    medicalHistory: [
      { id: 'mh_owner', date: '2026-12-01T10:00:00Z', text: 'Nota dueño', authorRole: 'owner' },
    ],
    files: {
      petImage: '',
      vaccineCard: '',
      exams: [{ id: 'ex_owner', name: 'Recibo', type: 'image/jpeg', data: '', authorRole: 'owner' }],
    },
    ownerUpdatedAt: '2026-12-01T10:00:00Z',
    clinicalUpdatedAt: '2026-12-01T10:00:00Z',
  });
  store.linkVetToPet('usr_vet', 'FP-VETLOCK1');

  // Vet adds vaccine, vet history, vet exam, and prescription (deworming left untouched)
  const vetRes = store.updatePetClinicalForVet('usr_vet', 20001, {
    vaccineType: 'Séxtuple Vet',
    nextVaccineDate: '2027-12-01',
    medicalHistory: [
      { id: 'mh_owner', date: '2026-12-01T10:00:00Z', text: 'Nota dueño', authorRole: 'owner' },
      { id: 'mh_vet', date: '2026-12-02T09:00:00Z', text: 'Control post-op', authorRole: 'vet', authorId: 'usr_vet', authorName: 'Dra. Sofía' },
    ],
    files: {
      vaccineCard: '',
      exams: [
        { id: 'ex_owner', name: 'Recibo', type: 'image/jpeg', data: '', authorRole: 'owner' },
        { id: 'ex_vet', name: 'Rx Torax', type: 'image/jpeg', data: '', authorRole: 'vet', authorId: 'usr_vet', authorName: 'Dra. Sofía' },
      ],
    },
    prescriptions: [
      {
        id: 'rx_1',
        vetId: 'usr_vet',
        vetName: 'Dra. Sofía',
        clinicName: 'Vet Centro',
        diagnosis: 'Otitis',
        generalNotes: 'Limpiar oído',
        createdAt: '2026-12-02T09:00:00Z',
        updatedAt: '2026-12-02T09:00:00Z',
        items: [
          { id: 'rxi_1', medicine: 'Amoxicilina', dose: '250mg', intervalHours: 8, durationDays: 7, startAt: '2026-12-02T09:00:00Z', notes: '', isActive: true },
        ],
      },
    ],
    clinicalUpdatedAt: '2026-12-02T09:00:00Z',
  });
  assert.equal(vetRes.pet.clinicalLocks.vaccineByVet, true);
  assert.equal(vetRes.pet.clinicalLocks.dewormingByVet, false);

  // Owner updates pet name + unlocked deworming, while trying to erase vet vaccine, vet history, vet exam, and prescriptions
  const ownerAfter = store.upsertPetForOwner('usr_owner', {
    id: 20001,
    name: 'Kira Editada',
    vaccineType: 'VacunaHackeada',
    dewormingProduct: 'DrontalOwner',
    medicalHistory: [{ id: 'mh_owner', date: '2026-12-01T10:00:00Z', text: 'Nota dueño editada', authorRole: 'owner' }],
    files: {
      exams: [{ id: 'ex_owner', name: 'Recibo', type: 'image/jpeg', data: '', authorRole: 'owner' }],
    },
    prescriptions: [],
    ownerUpdatedAt: '2026-12-02T10:00:00Z',
    clinicalUpdatedAt: '2026-12-02T10:00:00Z',
  });
  assert.equal(ownerAfter.name, 'Kira Editada');
  assert.equal(ownerAfter.dewormingProduct, 'DrontalOwner');
  assert.equal(ownerAfter.vaccineType, 'Séxtuple Vet');
  assert.equal(ownerAfter.prescriptions.length, 1);
  assert.ok(ownerAfter.medicalHistory.some((e) => e.id === 'mh_vet'));
  assert.ok(ownerAfter.files.exams.some((e) => e.id === 'ex_vet'));

  // Pinning & messages
  const pinned = store.setVetPin('usr_vet', 20001, { isPinned: true, note: 'Post-operatorio' });
  assert.equal(pinned.isPinned, true);
  assert.equal(pinned.pinnedNote, 'Post-operatorio');
  const ownerPets = store.listPetsForUser('usr_owner');
  assert.equal(ownerPets[0].pinnedByVetCount, 1);
  assert.deepEqual(ownerPets[0].pinnedNotes, ['Post-operatorio']);

  const msg = store.createPetMessage({
    petId: 20001,
    senderId: 'usr_owner',
    senderName: 'Carlos',
    senderRole: 'owner',
    body: 'Kira tomó su medicina',
  });
  assert.equal(msg.body, 'Kira tomó su medicina');
  assert.deepEqual(msg.readBy, ['usr_owner']);
  store.markPetMessagesRead(20001, 'usr_vet');
  const msgs = store.listPetMessages(20001);
  assert.deepEqual(msgs[0].readBy, ['usr_owner', 'usr_vet']);
  db.close();
});

test('linkVetToPet and unlinkVetFromPet bump pets.updated_at so delta sync delivers linkedVetIds changes', async () => {
  const db = openDatabase(':memory:');
  const store = new DbStore(db);
  store.createUser({ id: 'usr_o2', name: 'Ana', email: 'ana2@fichapet.com', passwordHash: hashPassword('Password123'), role: 'owner' });
  store.createUser({ id: 'usr_v2', name: 'Dr. Leo', email: 'leo2@fichapet.com', passwordHash: hashPassword('Password123'), role: 'vet' });
  store.upsertPetForOwner('usr_o2', { id: 30001, shareCode: 'FP-DELTA001', name: 'Nala', type: 'cat' });

  const before = store.findPetById(30001, 'usr_o2').updatedAt;
  await new Promise((r) => setTimeout(r, 5));
  store.linkVetToPet('usr_v2', 'FP-DELTA001');
  const afterLink = store.findPetById(30001, 'usr_o2');
  assert.ok(afterLink.updatedAt > before, 'link must bump updated_at');
  assert.ok(afterLink.linkedVetIds.includes('usr_v2'));

  await new Promise((r) => setTimeout(r, 5));
  store.unlinkVetFromPet('usr_v2', 30001);
  const afterUnlink = store.findPetById(30001, 'usr_o2');
  assert.ok(afterUnlink.updatedAt > afterLink.updatedAt, 'unlink must bump updated_at');
  db.close();
});
