const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const { openDatabase, DbStore } = require('../db');
const {
  createRateLimiter,
  hashPassword,
  verifyPassword,
  resolveAdminCredentials,
} = require('../security');
const { createApp } = require('../app');
const {
  buildClinicalDataset,
  buildFeedbackDataset,
  serializeJsonl,
  serializeCsv,
} = require('../ai_dataset');

const TEST_SECRET = 'test_jwt_secret_for_ficha_pet_admin_suite_2026';

async function startAdminTestServer({ adminEmail = 'admin@fichapet.local', adminPass = 'SuperAdmin2026!' } = {}) {
  const db = openDatabase(':memory:');
  const store = new DbStore(db);
  const server = createApp({
    store,
    jwtSecret: TEST_SECRET,
    corsOrigin: 'https://fichapet.com',
    rateLimiter: createRateLimiter({ windowMs: 15 * 60 * 1000, max: 50 }),
    adminCredentials: {
      email: adminEmail,
      passwordHash: hashPassword(adminPass),
      enabled: true,
    },
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}`;

  return {
    baseUrl,
    store,
    db,
    close: async () => {
      await new Promise((resolve) => server.close(resolve));
      db.close();
    },
  };
}

async function reqJson(baseUrl, method, route, { token, body } = {}) {
  const headers = { 'Content-Type': 'application/json' };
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
  return { status: res.status, headers: res.headers, json, text };
}

test('resolveAdminCredentials enforces >=12 chars in production and auto-generates dev credentials', () => {
  assert.throws(
    () =>
      resolveAdminCredentials({
        envEmail: 'admin@prod.com',
        envPassword: 'short',
        nodeEnv: 'production',
      }),
    /ADMIN_PASSWORD/
  );

  const disabledProd = resolveAdminCredentials({
    envEmail: '',
    envPassword: '',
    nodeEnv: 'production',
  });
  assert.equal(disabledProd.enabled, false);

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'fp-admin-'));
  try {
    const devFile = path.join(dir, '.dev_admin_credentials');
    const created = resolveAdminCredentials({
      nodeEnv: 'development',
      devCredentialsFile: devFile,
    });
    assert.equal(created.enabled, true);
    assert.ok(created.email.includes('@'));
    assert.ok(created.plainPassword && created.plainPassword.length >= 12);
    assert.ok(verifyPassword(created.plainPassword, created.passwordHash));

    const reloaded = resolveAdminCredentials({
      nodeEnv: 'development',
      devCredentialsFile: devFile,
    });
    assert.equal(reloaded.email, created.email);
    assert.equal(reloaded.passwordHash, created.passwordHash);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('AI dataset builders strip all PII and serializeJsonl/serializeCsv prevent formula injection', () => {
  const pets = [
    {
      id: 101,
      ownerId: 'usr_owner_pii',
      shareCode: 'FP-SECRET99',
      name: 'Firulais Privado',
      type: 'dog',
      breed: 'Labrador',
      gender: 'male',
      birthday: '2023-05-10',
      weight: '22.5',
      vaccineType: 'Polivalente',
      dewormingProduct: 'Milbemax',
      prescriptions: [
        {
          id: 'rx_1',
          vetId: 'usr_vet_pii',
          vetName: 'Dra. Laura Gómez',
          clinicName: 'Clínica Sol',
          diagnosis: 'Otitis externa · contactar laura@clinica.com o +56912345678',
          generalNotes: 'Llamar al 5551234567 si empeora',
          createdAt: '2026-12-01T10:00:00Z',
          items: [
            { medicine: 'Gotas óticas', dose: '3 gotas', intervalHours: 8, durationDays: 7, isActive: true },
          ],
        },
      ],
      medicalHistory: [
        { date: '2026-12-01', text: '[Vet: Dra. Laura Gómez] Inflamación leve en oído derecho', authorRole: 'vet' },
      ],
    },
  ];
  const tickets = [
    {
      id: 'tkt_1',
      userId: 'usr_vet_pii',
      userName: 'Dra. Laura',
      userEmail: 'laura@clinica.com',
      userRole: 'vet',
      clinicName: 'Clínica Sol',
      category: 'feature_request',
      title: '=HYPERLINK("http://evil") Agregar calculadora de dosis',
      description: 'Mi correo es laura@clinica.com y mi teléfono +58 412-9998877.',
      status: 'resolved',
      adminReply: 'Se agregará en la próxima versión.',
      adminNotes: 'Nota interna confidencial del admin',
      tags: ['dosis', 'recetas'],
      createdAt: '2026-12-01T12:00:00Z',
      resolvedAt: '2026-12-02T09:00:00Z',
    },
    {
      id: 'tkt_iso',
      userId: 'usr_owner_1',
      userRole: 'owner',
      category: 'bug',
      title: 'Fallo desde 2026-12-01',
      description: 'Ocurrió el 2026-12-01 con código FP-AB12CD34',
      status: 'open',
      adminReply: '',
      tags: [],
    },
  ];

  const clinicalRows = buildClinicalDataset(pets, { salt: 'salt_test' });
  assert.equal(clinicalRows.length, 1);
  const clinicalJson = JSON.stringify(clinicalRows);
  assert.equal(clinicalJson.includes('Firulais'), false);
  assert.equal(clinicalJson.includes('FP-SECRET99'), false);
  assert.equal(clinicalJson.includes('Laura'), false);
  assert.equal(clinicalJson.includes('laura@clinica.com'), false);
  assert.equal(clinicalJson.includes('56912345678'), false);
  assert.equal(clinicalJson.includes('Clínica Sol'), false);
  assert.equal(clinicalRows[0].species, 'dog');
  assert.ok(clinicalRows[0].diagnoses[0].includes('Otitis externa'));
  assert.ok(clinicalRows[0].history_snippets[0].includes('Inflamación leve'));

  const feedbackRows = buildFeedbackDataset(tickets, { salt: 'salt_test' });
  const feedbackJson = JSON.stringify(feedbackRows);
  assert.equal(feedbackJson.includes('laura@clinica.com'), false);
  assert.equal(feedbackJson.includes('9998877'), false);
  assert.equal(feedbackJson.includes('Nota interna confidencial'), false);
  assert.ok(feedbackRows[1].description.includes('2026-12-01'), 'ISO date must stay intact');
  assert.equal(feedbackRows[1].description.includes('FP-AB12CD34'), false, 'Share codes must be scrubbed');

  const jsonl = serializeJsonl(clinicalRows);
  assert.equal(JSON.parse(jsonl.trim()).species, 'dog');

  const csv = serializeCsv(feedbackRows);
  assert.ok(csv.includes("'=HYPERLINK"), 'CSV formula characters must be neutralized');
});

test('Full support tickets, telemetry, user management, suspension, account scrub, and /admin web endpoints work securely', async () => {
  const srv = await startAdminTestServer();
  try {
    // Register owner and vet
    const ownerReg = await reqJson(srv.baseUrl, 'POST', '/api/auth/register', {
      body: { name: 'Ana Pérez', email: 'ana@test.com', password: 'Password123', role: 'owner' },
    });
    const vetReg = await reqJson(srv.baseUrl, 'POST', '/api/auth/register', {
      body: { name: 'Dr. Leo', email: 'leo@vet.com', password: 'Password123', role: 'vet', clinicName: 'Vet Centro' },
    });
    const ownerToken = ownerReg.json.token;
    const vetToken = vetReg.json.token;

    // Owner creates pet & vet links it
    await reqJson(srv.baseUrl, 'PUT', '/api/pets/70001', {
      token: ownerToken,
      body: { pet: { id: 70001, shareCode: 'FP-ADM70001', name: 'Milo', type: 'cat' } },
    });
    await reqJson(srv.baseUrl, 'POST', '/api/vet/link', {
      token: vetToken,
      body: { shareCode: 'FP-ADM70001' },
    });

    // Unauthenticated & owner/vet RBAC guard on /api/admin/*
    assert.equal((await reqJson(srv.baseUrl, 'GET', '/api/admin/overview')).status, 401);
    assert.equal((await reqJson(srv.baseUrl, 'GET', '/api/admin/overview', { token: vetToken })).status, 403);
    assert.equal((await reqJson(srv.baseUrl, 'GET', '/api/admin/users', { token: ownerToken })).status, 403);

    // Vet sends feature suggestion & owner reports bug
    const vetTicketRes = await reqJson(srv.baseUrl, 'POST', '/api/feedback', {
      token: vetToken,
      body: {
        category: 'feature_request',
        title: 'Calculadora dosis mg/kg',
        description: 'Ayudaría mucho en consultas rápidas.',
        appVersion: '2.2.0',
        platform: 'ios',
      },
    });
    assert.equal(vetTicketRes.status, 201);
    const ticketId = vetTicketRes.json.ticket.id;
    assert.equal(vetTicketRes.json.ticket.adminNotes, undefined);

    const ownerTicketRes = await reqJson(srv.baseUrl, 'POST', '/api/feedback', {
      token: ownerToken,
      body: {
        category: 'bug',
        title: 'No carga foto',
        description: 'Al abrir galería tarda mucho.',
      },
    });
    assert.equal(ownerTicketRes.status, 201);

    // Telemetry ingestion
    const telRes = await reqJson(srv.baseUrl, 'POST', '/api/telemetry', {
      token: vetToken,
      body: {
        level: 'error',
        errorType: 'SocketException',
        message: 'Connection reset by peer',
        route: 'DashboardScreen',
        appVersion: '2.2.0',
        platform: 'ios',
      },
    });
    assert.equal(telRes.status, 201);

    // Wrong admin credentials fail with 401
    assert.equal(
      (await reqJson(srv.baseUrl, 'POST', '/api/admin/login', {
        body: { email: 'admin@fichapet.local', password: 'WrongPassword!' },
      })).status,
      401
    );

    // Valid admin login
    const adminLogin = await reqJson(srv.baseUrl, 'POST', '/api/admin/login', {
      body: { email: 'admin@fichapet.local', password: 'SuperAdmin2026!' },
    });
    assert.equal(adminLogin.status, 200);
    const adminToken = adminLogin.json.token;
    assert.ok(adminToken);

    // Overview stats
    const ov = await reqJson(srv.baseUrl, 'GET', '/api/admin/overview', { token: adminToken });
    assert.equal(ov.status, 200);
    assert.equal(ov.json.stats.totalUsers, 2);
    assert.equal(ov.json.stats.openTickets, 2);
    assert.equal(ov.json.stats.telemetryErrors, 1);

    // Admin replies & resolves ticket; vet sees adminReply in /api/feedback/mine WITHOUT adminNotes
    const patchedTicket = await reqJson(srv.baseUrl, 'PATCH', `/api/admin/tickets/${ticketId}`, {
      token: adminToken,
      body: {
        status: 'resolved',
        priority: 'high',
        adminReply: 'Excelente idea, la incluimos en v2.4.',
        adminNotes: 'Solo interno soporte',
        tags: ['dosis', 'clinica'],
      },
    });
    assert.equal(patchedTicket.status, 200);
    assert.equal(patchedTicket.json.ticket.status, 'resolved');

    const vetMine = await reqJson(srv.baseUrl, 'GET', '/api/feedback/mine', { token: vetToken });
    assert.equal(vetMine.status, 200);
    assert.equal(vetMine.json.tickets[0].adminReply, 'Excelente idea, la incluimos en v2.4.');
    assert.equal(vetMine.json.tickets[0].adminNotes, undefined);

    // Admin inspects user, unlinks pet, resets password, suspends & unsuspends
    const usersRes = await reqJson(srv.baseUrl, 'GET', '/api/admin/users?q=Leo', { token: adminToken });
    assert.equal(usersRes.json.users.length, 1);

    const vetDetail = await reqJson(srv.baseUrl, 'GET', `/api/admin/users/${vetReg.json.user.id}`, { token: adminToken });
    assert.equal(vetDetail.json.pets.length, 1);

    const unlinkRes = await reqJson(
      srv.baseUrl,
      'DELETE',
      `/api/admin/pets/70001/vets/${vetReg.json.user.id}`,
      { token: adminToken }
    );
    assert.equal(unlinkRes.status, 200);

    const resetRes = await reqJson(
      srv.baseUrl,
      'POST',
      `/api/admin/users/${vetReg.json.user.id}/reset-password`,
      { token: adminToken, body: {} }
    );
    assert.equal(resetRes.status, 200);
    const tempPass = resetRes.json.temporaryPassword;
    assert.ok(tempPass && tempPass.length >= 10);

    // Old password & old JWT rejected after password reset
    assert.equal((await reqJson(srv.baseUrl, 'GET', '/api/users/me', { token: vetToken })).status, 401);
    assert.equal(
      (await reqJson(srv.baseUrl, 'POST', '/api/auth/login', {
        body: { email: 'leo@vet.com', password: 'Password123' },
      })).status,
      401
    );
    const vetLoginAfterReset = await reqJson(srv.baseUrl, 'POST', '/api/auth/login', {
      body: { email: 'leo@vet.com', password: tempPass },
    });
    assert.equal(vetLoginAfterReset.status, 200);
    const freshVetToken = vetLoginAfterReset.json.token;

    // Suspending user blocks both Bearer routes and login with 403
    const suspRes = await reqJson(srv.baseUrl, 'PATCH', `/api/admin/users/${vetReg.json.user.id}`, {
      token: adminToken,
      body: { isSuspended: true, clinicName: 'Vet Centro II' },
    });
    assert.equal(suspRes.json.user.isSuspended, true);
    assert.equal((await reqJson(srv.baseUrl, 'GET', '/api/users/me', { token: freshVetToken })).status, 403);
    assert.equal(
      (await reqJson(srv.baseUrl, 'POST', '/api/auth/login', {
        body: { email: 'leo@vet.com', password: tempPass },
      })).status,
      403
    );

    // Owner deletes own account -> ticket PII scrubbed
    assert.equal((await reqJson(srv.baseUrl, 'DELETE', '/api/users/me', { token: ownerToken })).status, 200);
    const allTickets = await reqJson(srv.baseUrl, 'GET', '/api/admin/tickets', { token: adminToken });
    const scrubbedOwnerTicket = allTickets.json.tickets.find((t) => t.id === ownerTicketRes.json.ticket.id);
    assert.equal(scrubbedOwnerTicket.userId, null);
    assert.equal(scrubbedOwnerTicket.userEmail, '');
    assert.equal(scrubbedOwnerTicket.userName, '');

    // Admin telemetry & AI dataset exports
    const telAdmin = await reqJson(srv.baseUrl, 'GET', '/api/admin/telemetry', { token: adminToken });
    assert.equal(telAdmin.json.events.length, 1);

    const exportJsonl = await fetch(`${srv.baseUrl}/api/admin/export/ai-dataset?type=all&format=jsonl`, {
      headers: { Authorization: `Bearer ${adminToken}` },
    });
    assert.equal(exportJsonl.status, 200);
    const jsonlBody = await exportJsonl.text();
    assert.ok(jsonlBody.includes('Calculadora dosis mg/kg'));
    assert.equal(jsonlBody.includes('leo@vet.com'), false);

    // Static /admin console routes return 200 + strict CSP
    const htmlRes = await fetch(`${srv.baseUrl}/admin`);
    assert.equal(htmlRes.status, 200);
    assert.ok((htmlRes.headers.get('content-security-policy') || '').includes("script-src 'self'"));
    assert.equal((await fetch(`${srv.baseUrl}/admin/app.js`)).status, 200);
    assert.equal((await fetch(`${srv.baseUrl}/admin/styles.css`)).status, 200);

    // Ensure admin JS contains no inline style setters that violate style-src 'self'
    const adminJs = await (await fetch(`${srv.baseUrl}/admin/app.js`)).text();
    assert.equal(/\bstyle\s*:/.test(adminJs), false);

    // Admin token must be rejected on regular user routes (401)
    assert.equal((await reqJson(srv.baseUrl, 'GET', '/api/users/me', { token: adminToken })).status, 401);
  } finally {
    await srv.close();
  }
});
