const test = require('node:test');
const assert = require('node:assert/strict');

const { openDatabase, DbStore } = require('../db');
const { createRateLimiter } = require('../security');
const { createApp } = require('../app');

const TEST_SECRET = 'test_jwt_secret_for_ficha_pet_integration_suite_2026';

async function startTestServer({
  maxBodyBytes = 15 * 1024 * 1024,
  rateMax = 20,
  trustProxy = false,
} = {}) {
  const db = openDatabase(':memory:');
  const store = new DbStore(db);
  const server = createApp({
    store,
    jwtSecret: TEST_SECRET,
    corsOrigin: 'https://fichapet.com',
    maxBodyBytes,
    trustProxy,
    rateLimiter: createRateLimiter({ windowMs: 15 * 60 * 1000, max: rateMax }),
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}`;

  return {
    baseUrl,
    store,
    close: async () => {
      await new Promise((resolve) => server.close(resolve));
      db.close();
    },
  };
}

async function reqJson(baseUrl, method, route, { token, body, headers: extraHeaders } = {}) {
  const headers = { 'Content-Type': 'application/json', ...(extraHeaders || {}) };
  if (token) headers.Authorization = `Bearer ${token}`;
  const res = await fetch(`${baseUrl}${route}`, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {
    json = { raw: text };
  }
  return { status: res.status, headers: res.headers, json };
}

test('health endpoint hides user/pet counts and unauthenticated routes return 401', async () => {
  const srv = await startTestServer();
  try {
    const health = await reqJson(srv.baseUrl, 'GET', '/api/health');
    assert.equal(health.status, 200);
    assert.deepEqual(health.json, {
      status: 'ok',
      service: 'ficha-pet-api',
      version: '2.1.0',
    });
    assert.equal('usersCount' in health.json, false);
    assert.equal('petsCount' in health.json, false);

    for (const [m, p] of [
      ['GET', '/api/pets'],
      ['PUT', '/api/users/me'],
      ['DELETE', '/api/users/me'],
      ['POST', '/api/vet/link'],
      ['POST', '/api/pets/sync'],
    ]) {
      const r = await reqJson(srv.baseUrl, m, p, m === 'GET' ? {} : { body: {} });
      assert.equal(r.status, 401, `${m} ${p} should require auth`);
    }
  } finally {
    await srv.close();
  }
});

test('auth register/login validates password length, rejects duplicates, and rate-limits', async () => {
  const srv = await startTestServer({ rateMax: 20 });
  try {
    const short = await reqJson(srv.baseUrl, 'POST', '/api/auth/register', {
      body: { name: 'Ana', email: 'ana@test.com', password: '123' },
    });
    assert.equal(short.status, 400);

    const ok = await reqJson(srv.baseUrl, 'POST', '/api/auth/register', {
      body: { name: 'Ana', email: 'ana@test.com', password: 'Password123', role: 'owner' },
    });
    assert.equal(ok.status, 201);
    assert.ok(ok.json.token);
    assert.equal(ok.json.user.email, 'ana@test.com');

    const dup = await reqJson(srv.baseUrl, 'POST', '/api/auth/register', {
      body: { name: 'Ana2', email: 'ana@test.com', password: 'Password123' },
    });
    assert.equal(dup.status, 409);

    for (let i = 0; i < 17; i += 1) {
      const badLogin = await reqJson(srv.baseUrl, 'POST', '/api/auth/login', {
        body: { email: 'ana@test.com', password: 'WrongPassword' },
      });
      assert.equal(badLogin.status, 401);
    }
    const limited = await reqJson(srv.baseUrl, 'POST', '/api/auth/login', {
      body: { email: 'ana@test.com', password: 'WrongPassword' },
    });
    assert.equal(limited.status, 429);
  } finally {
    await srv.close();
  }
});

test('profile update ignores protected fields and delete account cascades', async () => {
  const srv = await startTestServer();
  try {
    const reg = await reqJson(srv.baseUrl, 'POST', '/api/auth/register', {
      body: { name: 'Carlos', email: 'carlos@test.com', password: 'Password123', role: 'owner' },
    });
    const token = reg.json.token;

    const upd = await reqJson(srv.baseUrl, 'PUT', '/api/users/me', {
      token,
      body: {
        id: 'hacked_id',
        role: 'vet',
        email: 'evil@test.com',
        name: 'Carlos Actualizado',
        advanceDays: 30,
      },
    });
    assert.equal(upd.status, 200);
    assert.equal(upd.json.user.id, reg.json.user.id);
    assert.equal(upd.json.user.role, 'owner');
    assert.equal(upd.json.user.email, 'carlos@test.com');
    assert.equal(upd.json.user.name, 'Carlos Actualizado');
    assert.equal(upd.json.user.advanceDays, 30);

    const del = await reqJson(srv.baseUrl, 'DELETE', '/api/users/me', { token });
    assert.equal(del.status, 200);
    assert.equal(del.json.deleted, true);

    const after = await reqJson(srv.baseUrl, 'GET', '/api/pets', { token });
    assert.equal(after.status, 401);
  } finally {
    await srv.close();
  }
});

test('Review Focus #1: linked vet only updates clinical fields, owner delete uses tombstones, and revocation enforces 403', async () => {
  const srv = await startTestServer();
  try {
    const ownerReg = await reqJson(srv.baseUrl, 'POST', '/api/auth/register', {
      body: { name: 'Dueño', email: 'owner@test.com', password: 'Password123', role: 'owner' },
    });
    const vetReg = await reqJson(srv.baseUrl, 'POST', '/api/auth/register', {
      body: {
        name: 'Dra. Vet',
        email: 'vet@test.com',
        password: 'Password123',
        role: 'vet',
        clinicName: 'VetCare',
      },
    });
    const ownerToken = ownerReg.json.token;
    const vetToken = vetReg.json.token;

    const created = await reqJson(srv.baseUrl, 'PUT', '/api/pets/55001', {
      token: ownerToken,
      body: {
        pet: {
          id: 55001,
          shareCode: 'FP-VET12345',
          name: 'Rocky',
          type: 'dog',
          breed: 'Beagle',
          gender: 'male',
          chip: 'yes',
          weight: '12.0',
          vaccineType: 'Rabia',
          emergencyContact: { name: 'Dueño', phone: '+56911112222', address: 'Calle 1' },
          ownerUpdatedAt: '2026-11-30T10:00:00.000Z',
          clinicalUpdatedAt: '2026-11-30T10:00:00.000Z',
        },
      },
    });
    assert.equal(created.status, 200);

    // Owner tries calling vet link -> 403
    const ownerLinkAttempt = await reqJson(srv.baseUrl, 'POST', '/api/vet/link', {
      token: ownerToken,
      body: { shareCode: 'FP-VET12345' },
    });
    assert.equal(ownerLinkAttempt.status, 403);

    // Vet links via shareCode
    const linked = await reqJson(srv.baseUrl, 'POST', '/api/vet/link', {
      token: vetToken,
      body: { shareCode: 'FP-VET12345' },
    });
    assert.equal(linked.status, 200);
    assert.equal(linked.json.pet.name, 'Rocky');

    // Vet sends clinical update + attempts to tamper owner-only fields -> stripped silently
    const vetUpdate = await reqJson(srv.baseUrl, 'PUT', '/api/pets/55001', {
      token: vetToken,
      body: {
        pet: {
          id: 55001,
          ownerId: vetReg.json.user.id,
          shareCode: 'FP-HIJACK99',
          name: 'NombreHackeado',
          emergencyContact: { name: 'Hacker', phone: '000', address: 'X' },
          vaccineType: 'Séxtuple + Rabia',
          weight: '12.4',
          ownerUpdatedAt: '2026-11-30T12:00:00.000Z',
          clinicalUpdatedAt: '2026-11-30T12:00:00.000Z',
        },
      },
    });
    assert.equal(vetUpdate.status, 200);
    assert.equal(vetUpdate.json.pet.vaccineType, 'Séxtuple + Rabia');
    assert.equal(vetUpdate.json.pet.weight, '12.4');
    assert.equal(vetUpdate.json.pet.ownerId, ownerReg.json.user.id);
    assert.equal(vetUpdate.json.pet.shareCode, 'FP-VET12345');
    assert.equal(vetUpdate.json.pet.name, 'Rocky');
    assert.equal(vetUpdate.json.pet.emergencyContact.name, 'Dueño');

    // Owner revokes vet -> vet receives 403 on next edit
    const revoked = await reqJson(
      srv.baseUrl,
      'DELETE',
      `/api/pets/55001/vets/${vetReg.json.user.id}`,
      { token: ownerToken }
    );
    assert.equal(revoked.status, 200);

    const vetAfterRevoke = await reqJson(srv.baseUrl, 'PUT', '/api/pets/55001', {
      token: vetToken,
      body: {
        pet: { id: 55001, vaccineType: 'Otro', clinicalUpdatedAt: '2026-11-30T13:00:00.000Z' },
      },
    });
    assert.equal(vetAfterRevoke.status, 403);

    // Owner deletes pet -> tombstone returned in sync and pet not resurrected
    const del = await reqJson(srv.baseUrl, 'DELETE', '/api/pets/55001', {
      token: ownerToken,
    });
    assert.equal(del.status, 200);

    const syncRes = await reqJson(srv.baseUrl, 'POST', '/api/pets/sync', {
      token: ownerToken,
      body: { deletedIds: [] },
    });
    assert.equal(syncRes.status, 200);
    assert.ok(syncRes.json.deletedIds.includes(55001));
    assert.deepEqual(syncRes.json.activePetIds, []);
    assert.deepEqual(syncRes.json.pets, []);
  } finally {
    await srv.close();
  }
});

test('payload > maxBodyBytes returns 413 and malformed JSON returns 400', async () => {
  const srv = await startTestServer({ maxBodyBytes: 256 });
  try {
    const big = await reqJson(srv.baseUrl, 'POST', '/api/auth/login', {
      body: { email: 'a@b.com', password: 'x'.repeat(500) },
    });
    assert.equal(big.status, 413);

    const badRes = await fetch(`${srv.baseUrl}/api/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: '{bad json',
    });
    assert.equal(badRes.status, 400);
  } finally {
    await srv.close();
  }
});

test('rate limiter ignores spoofed X-Forwarded-For unless trustProxy is enabled', async () => {
  const srvDirect = await startTestServer({ rateMax: 2 });
  try {
    const r1 = await reqJson(srvDirect.baseUrl, 'POST', '/api/auth/login', {
      headers: { 'X-Forwarded-For': '1.1.1.1' },
      body: { email: 'nobody@test.com', password: 'wrongpass' },
    });
    const r2 = await reqJson(srvDirect.baseUrl, 'POST', '/api/auth/login', {
      headers: { 'X-Forwarded-For': '2.2.2.2' },
      body: { email: 'nobody@test.com', password: 'wrongpass' },
    });
    const r3 = await reqJson(srvDirect.baseUrl, 'POST', '/api/auth/login', {
      headers: { 'X-Forwarded-For': '3.3.3.3' },
      body: { email: 'nobody@test.com', password: 'wrongpass' },
    });
    assert.equal(r1.status, 401);
    assert.equal(r2.status, 401);
    assert.equal(r3.status, 429);
  } finally {
    await srvDirect.close();
  }

  const srvProxy = await startTestServer({ rateMax: 2, trustProxy: true });
  try {
    for (const ip of ['10.0.0.1', '10.0.0.2', '10.0.0.3']) {
      const r = await reqJson(srvProxy.baseUrl, 'POST', '/api/auth/login', {
        headers: { 'X-Forwarded-For': ip },
        body: { email: 'nobody@test.com', password: 'wrongpass' },
      });
      assert.equal(r.status, 401);
    }
  } finally {
    await srvProxy.close();
  }
});

test('Review Focus #3: PATCH /api/pets/:id/pin and /messages enforce RBAC, validate bounds, and include messages in sync', async () => {
  const srv = await startTestServer();
  try {
    const ownerReg = await reqJson(srv.baseUrl, 'POST', '/api/auth/register', {
      body: { name: 'Ana', email: 'ana2@fichapet.com', password: 'Password123', role: 'owner' },
    });
    const vetReg = await reqJson(srv.baseUrl, 'POST', '/api/auth/register', {
      body: { name: 'Dr. Leo', email: 'leo@fichapet.com', password: 'Password123', role: 'vet' },
    });
    const otherVetReg = await reqJson(srv.baseUrl, 'POST', '/api/auth/register', {
      body: { name: 'Dr. X', email: 'drx@fichapet.com', password: 'Password123', role: 'vet' },
    });
    const ownerToken = ownerReg.json.token;
    const vetToken = vetReg.json.token;
    const otherVetToken = otherVetReg.json.token;

    await reqJson(srv.baseUrl, 'PUT', '/api/pets/66001', {
      token: ownerToken,
      body: {
        pet: {
          id: 66001,
          shareCode: 'FP-MSG66001',
          name: 'Coco',
          type: 'dog',
          ownerUpdatedAt: '2026-12-02T10:00:00Z',
          clinicalUpdatedAt: '2026-12-02T10:00:00Z',
        },
      },
    });
    await reqJson(srv.baseUrl, 'POST', '/api/vet/link', {
      token: vetToken,
      body: { shareCode: 'FP-MSG66001' },
    });

    // Owner and unlinked vet cannot pin
    const ownerPin = await reqJson(srv.baseUrl, 'PATCH', '/api/pets/66001/pin', {
      token: ownerToken,
      body: { isPinned: true, note: 'No permitido' },
    });
    assert.equal(ownerPin.status, 403);
    const otherVetPin = await reqJson(srv.baseUrl, 'PATCH', '/api/pets/66001/pin', {
      token: otherVetToken,
      body: { isPinned: true },
    });
    assert.equal(otherVetPin.status, 403);

    // Linked vet pins
    const vetPin = await reqJson(srv.baseUrl, 'PATCH', '/api/pets/66001/pin', {
      token: vetToken,
      body: { isPinned: true, note: 'Observación 24h' },
    });
    assert.equal(vetPin.status, 200);
    assert.equal(vetPin.json.pet.isPinned, true);
    assert.equal(vetPin.json.pet.pinnedNote, 'Observación 24h');

    // Empty or oversized message returns 400
    const badMsg = await reqJson(srv.baseUrl, 'POST', '/api/pets/66001/messages', {
      token: ownerToken,
      body: { body: '   ' },
    });
    assert.equal(badMsg.status, 400);
    const longMsg = await reqJson(srv.baseUrl, 'POST', '/api/pets/66001/messages', {
      token: ownerToken,
      body: { body: 'a'.repeat(501) },
    });
    assert.equal(longMsg.status, 400);

    // Owner sends message -> vet fetches in sync and marks read
    const sent = await reqJson(srv.baseUrl, 'POST', '/api/pets/66001/messages', {
      token: ownerToken,
      body: { body: 'Ya recibió la primera dosis' },
    });
    assert.equal(sent.status, 201);
    assert.equal(sent.json.message.body, 'Ya recibió la primera dosis');

    const vetSync = await reqJson(srv.baseUrl, 'POST', '/api/pets/sync', {
      token: vetToken,
      body: { deletedIds: [] },
    });
    assert.equal(vetSync.status, 200);
    assert.equal(vetSync.json.messages.length, 1);
    assert.equal(vetSync.json.pets[0].isPinned, true);

    const markRead = await reqJson(srv.baseUrl, 'POST', '/api/pets/66001/messages/read', {
      token: vetToken,
      body: {},
    });
    assert.equal(markRead.status, 200);

    const fetched = await reqJson(srv.baseUrl, 'GET', '/api/pets/66001/messages', {
      token: vetToken,
    });
    assert.equal(fetched.status, 200);
    assert.ok(fetched.json.messages[0].readBy.includes(vetReg.json.user.id));

    // Owner revokes vet -> 403 on pin and messages
    await reqJson(srv.baseUrl, 'DELETE', `/api/pets/66001/vets/${vetReg.json.user.id}`, {
      token: ownerToken,
    });
    assert.equal(
      (await reqJson(srv.baseUrl, 'PATCH', '/api/pets/66001/pin', {
        token: vetToken,
        body: { isPinned: false },
      })).status,
      403
    );
    assert.equal(
      (await reqJson(srv.baseUrl, 'GET', '/api/pets/66001/messages', { token: vetToken })).status,
      403
    );

    // Owner cannot receive 500 on null JSON body for messages
    assert.equal(
      (await reqJson(srv.baseUrl, 'POST', '/api/pets/66001/messages', {
        token: ownerToken,
        body: null,
      })).status,
      400
    );
    assert.equal(
      (await reqJson(srv.baseUrl, 'POST', '/api/pets/66001/messages', {
        token: vetToken,
        body: { body: 'Hola' },
      })).status,
      403
    );
  } finally {
    await srv.close();
  }
});
