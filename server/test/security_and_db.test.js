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
