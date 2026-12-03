const http = require('node:http');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const { URL } = require('node:url');

const {
  hashPassword,
  verifyPassword,
  signJwt,
  verifyJwt,
  createRateLimiter,
  generateTemporaryPassword,
} = require('./security');
const {
  buildClinicalDataset,
  buildFeedbackDataset,
  serializeJsonl,
  serializeCsv,
} = require('./ai_dataset');

class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

function parseJsonBody(req, maxBodyBytes) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let totalBytes = 0;
    let aborted = false;

    req.on('data', (chunk) => {
      if (aborted) return;
      totalBytes += chunk.length;
      if (totalBytes > maxBodyBytes) {
        aborted = true;
        req.resume();
        reject(new HttpError(413, 'Carga útil demasiado grande'));
        return;
      }
      chunks.push(chunk);
    });

    req.on('end', () => {
      if (aborted) return;
      if (chunks.length === 0) return resolve({});
      try {
        const text = Buffer.concat(chunks).toString('utf8');
        resolve(text.trim() ? JSON.parse(text) : {});
      } catch {
        reject(new HttpError(400, 'JSON mal formado'));
      }
    });

    req.on('error', () => {
      if (!aborted) reject(new HttpError(400, 'Error al leer el cuerpo'));
    });
  });
}

function getClientIp(req, { trustProxy = false } = {}) {
  if (trustProxy) {
    const fwd = req.headers['x-forwarded-for'];
    if (typeof fwd === 'string' && fwd.trim()) {
      return fwd.split(',')[0].trim();
    }
  }
  return req.socket?.remoteAddress || 'unknown';
}

function createApp({
  store,
  jwtSecret,
  corsOrigin = process.env.CORS_ORIGIN || '',
  maxBodyBytes = 15 * 1024 * 1024,
  trustProxy = process.env.TRUST_PROXY === 'true',
  rateLimiter = createRateLimiter({ windowMs: 15 * 60 * 1000, max: 20 }),
  adminCredentials = { enabled: false, email: '', passwordHash: '' },
} = {}) {
  if (!store || !jwtSecret) {
    throw new Error('store and jwtSecret are required');
  }
  const adminLimiter = createRateLimiter({ windowMs: 15 * 60 * 1000, max: 15 });
  const adminDir = path.join(__dirname, 'admin');

  function sendJson(res, status, payload) {
    const headers = {
      'Content-Type': 'application/json; charset=utf-8',
      'X-Content-Type-Options': 'nosniff',
      'Cache-Control': 'no-store',
    };
    if (corsOrigin) {
      headers['Access-Control-Allow-Origin'] = corsOrigin;
      headers['Access-Control-Allow-Methods'] = 'GET, POST, PUT, PATCH, DELETE, OPTIONS';
      headers['Access-Control-Allow-Headers'] = 'Content-Type, Authorization';
    }
    res.writeHead(status, headers);
    res.end(JSON.stringify(payload));
  }

  function safeDecodeParam(raw) {
    try {
      return decodeURIComponent(raw);
    } catch {
      throw new HttpError(400, 'Parámetro URL inválido');
    }
  }

  function requireAuth(req) {
    const authHeader = req.headers.authorization || '';
    if (!authHeader.startsWith('Bearer ')) {
      throw new HttpError(401, 'Autenticación requerida');
    }
    const token = authHeader.slice(7).trim();
    const claims = verifyJwt(token, jwtSecret);
    if (!claims || !claims.sub || claims.scope === 'admin') {
      throw new HttpError(401, 'Token inválido o expirado');
    }
    const user = store.findUserById(claims.sub);
    if (!user) {
      throw new HttpError(401, 'Usuario no válido');
    }
    if ((typeof claims.tv === 'number' ? claims.tv : 1) !== user.tokenVersion) {
      throw new HttpError(401, 'Sesión expirada. Inicia sesión nuevamente.');
    }
    if (user.isSuspended) {
      throw new HttpError(403, 'Tu cuenta se encuentra suspendida. Contacta a soporte.');
    }
    return user;
  }

  function requireAdmin(req) {
    if (!adminCredentials || !adminCredentials.enabled) {
      throw new HttpError(503, 'Consola de administración deshabilitada');
    }
    const authHeader = req.headers.authorization || '';
    if (!authHeader.startsWith('Bearer ')) {
      throw new HttpError(401, 'Autenticación de administrador requerida');
    }
    const token = authHeader.slice(7).trim();
    const claims = verifyJwt(token, jwtSecret);
    if (!claims) {
      throw new HttpError(401, 'Sesión de administrador inválida o expirada');
    }
    if (claims.scope !== 'admin' || claims.role !== 'admin') {
      throw new HttpError(403, 'Acceso exclusivo para administradores');
    }
    return claims;
  }

  function sendAdminAsset(res, filename, contentType) {
    if (!adminCredentials || !adminCredentials.enabled) {
      throw new HttpError(503, 'Consola de administración deshabilitada');
    }
    const filePath = path.join(adminDir, filename);
    if (!fs.existsSync(filePath)) {
      return sendJson(res, 404, { error: 'Consola /admin no disponible' });
    }
    const content = fs.readFileSync(filePath);
    res.writeHead(200, {
      'Content-Type': contentType,
      'X-Content-Type-Options': 'nosniff',
      'X-Frame-Options': 'DENY',
      'Referrer-Policy': 'no-referrer',
      'Content-Security-Policy':
        "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'",
      'Cache-Control': 'no-store',
    });
    res.end(content);
  }

  return http.createServer(async (req, res) => {
    if (req.method === 'OPTIONS') {
      return sendJson(res, 200, { ok: true });
    }

    const reqUrl = new URL(req.url || '/', 'http://localhost');
    const pathname = reqUrl.pathname;

    try {
      if (req.method === 'GET' && pathname === '/api/health') {
        return sendJson(res, 200, {
          status: 'ok',
          service: 'ficha-pet-api',
          version: '2.1.0',
        });
      }

      if (req.method === 'POST' && pathname === '/api/auth/register') {
        if (!rateLimiter(`auth:${getClientIp(req, { trustProxy })}`)) {
          throw new HttpError(429, 'Demasiados intentos; espera unos minutos');
        }
        const body = await parseJsonBody(req, maxBodyBytes);
        const name = String(body.name || '').trim();
        const email = String(body.email || '').trim().toLowerCase();
        const password = String(body.password || '');

        if (!name || name.length < 2 || !email.includes('@') || !email.includes('.')) {
          throw new HttpError(400, 'Nombre o correo inválido');
        }
        if (password.length < 8) {
          throw new HttpError(400, 'La contraseña debe tener al menos 8 caracteres');
        }
        if (store.findUserByEmail(email)) {
          throw new HttpError(409, 'El correo ya está registrado');
        }

        const user = store.createUser({
          id: `usr_${crypto.randomUUID()}`,
          name,
          email,
          passwordHash: hashPassword(password),
          phone: String(body.phone || '').trim(),
          role: body.role === 'vet' ? 'vet' : 'owner',
          clinicName: body.role === 'vet' ? String(body.clinicName || '').trim() : '',
        });
        const token = signJwt(
          { sub: user.id, role: user.role, tv: user.tokenVersion },
          jwtSecret
        );
        return sendJson(res, 201, { token, user });
      }

      if (req.method === 'POST' && pathname === '/api/auth/login') {
        if (!rateLimiter(`auth:${getClientIp(req, { trustProxy })}`)) {
          throw new HttpError(429, 'Demasiados intentos; espera unos minutos');
        }
        const body = await parseJsonBody(req, maxBodyBytes);
        const email = String(body.email || '').trim().toLowerCase();
        const password = String(body.password || '');
        const found = store.findUserByEmail(email);

        if (!found || !verifyPassword(password, found.passwordHash)) {
          throw new HttpError(401, 'Credenciales inválidas');
        }
        if (found.user.isSuspended) {
          throw new HttpError(403, 'Cuenta suspendida. Contacta al equipo de soporte.');
        }

        const token = signJwt(
          { sub: found.user.id, role: found.user.role, tv: found.user.tokenVersion },
          jwtSecret
        );
        return sendJson(res, 200, { token, user: found.user });
      }

      if (req.method === 'GET' && pathname === '/api/users/me') {
        const user = requireAuth(req);
        return sendJson(res, 200, { user });
      }

      if (req.method === 'PUT' && pathname === '/api/users/me') {
        const user = requireAuth(req);
        const body = await parseJsonBody(req, maxBodyBytes);
        const updated = store.updateUserProfile(user.id, body);
        return sendJson(res, 200, { user: updated });
      }

      if (req.method === 'DELETE' && pathname === '/api/users/me') {
        const user = requireAuth(req);
        store.deleteUserCascade(user.id);
        return sendJson(res, 200, { deleted: true });
      }

      if (req.method === 'GET' && pathname === '/api/pets') {
        const user = requireAuth(req);
        const pets = store.listPetsForUser(user.id);
        return sendJson(res, 200, { pets });
      }

      if (req.method === 'POST' && pathname === '/api/pets/sync') {
        const user = requireAuth(req);
        const body = await parseJsonBody(req, maxBodyBytes);
        const deletedIds = Array.isArray(body.deletedIds) ? body.deletedIds : [];
        const since = typeof body.since === 'string' ? body.since : null;
        const result = store.syncTombstonesAndFetchSince(user.id, deletedIds, since);
        return sendJson(res, 200, result);
      }

      if (req.method === 'POST' && pathname === '/api/vet/link') {
        const user = requireAuth(req);
        if (user.role !== 'vet') {
          throw new HttpError(403, 'Solo cuentas de veterinario pueden vincular pacientes');
        }
        if (!rateLimiter(`vetlink:${user.id}:${getClientIp(req, { trustProxy })}`)) {
          throw new HttpError(429, 'Demasiados intentos de vinculación');
        }
        const body = await parseJsonBody(req, maxBodyBytes);
        const shareCode = String(body.shareCode || '').trim().toUpperCase();
        if (!shareCode) {
          throw new HttpError(400, 'Código clínico requerido');
        }
        const linked = store.linkVetToPet(user.id, shareCode);
        if (!linked) {
          throw new HttpError(404, 'No se encontró ninguna mascota con ese código QR');
        }
        return sendJson(res, 200, { pet: linked });
      }

      const vetUnlinkMatch = pathname.match(/^\/api\/pets\/(\d+)\/vets\/([^/]+)$/);
      if (req.method === 'DELETE' && vetUnlinkMatch) {
        const user = requireAuth(req);
        const petId = Number(vetUnlinkMatch[1]);
        const targetVetId = decodeURIComponent(vetUnlinkMatch[2]);
        const pet = store.findPetById(petId);
        if (!pet) {
          throw new HttpError(404, 'Mascota no encontrada');
        }
        const isOwner = pet.ownerId === user.id;
        const isSelfVet = user.role === 'vet' && targetVetId === user.id;
        if (!isOwner && !isSelfVet) {
          throw new HttpError(403, 'No autorizado para revocar este vínculo');
        }
        store.unlinkVetFromPet(targetVetId, petId);
        return sendJson(res, 200, { unlinked: true, petId, vetId: targetVetId });
      }

      const pinMatch = pathname.match(/^\/api\/pets\/(\d+)\/pin$/);
      if (req.method === 'PATCH' && pinMatch) {
        const user = requireAuth(req);
        const petId = Number(pinMatch[1]);
        if (user.role !== 'vet' || !store.isVetLinked(user.id, petId)) {
          throw new HttpError(403, 'Solo veterinarios vinculados pueden anclar este paciente');
        }
        const body = await parseJsonBody(req, maxBodyBytes);
        if (!body || typeof body !== 'object' || Array.isArray(body)) {
          throw new HttpError(400, 'Cuerpo JSON inválido');
        }
        const updated = store.setVetPin(user.id, petId, {
          isPinned: body.isPinned === true,
          note: typeof body.note === 'string' ? body.note : '',
        });
        if (!updated) {
          throw new HttpError(404, 'Mascota no encontrada');
        }
        return sendJson(res, 200, { pet: updated });
      }

      const messagesReadMatch = pathname.match(/^\/api\/pets\/(\d+)\/messages\/read$/);
      if (req.method === 'POST' && messagesReadMatch) {
        const user = requireAuth(req);
        const petId = Number(messagesReadMatch[1]);
        const pet = store.findPetById(petId);
        if (!pet || (pet.ownerId !== user.id && !store.isVetLinked(user.id, petId))) {
          throw new HttpError(403, 'Sin acceso a los avisos de esta mascota');
        }
        const updated = store.markPetMessagesRead(petId, user.id);
        return sendJson(res, 200, { updated });
      }

      const messagesMatch = pathname.match(/^\/api\/pets\/(\d+)\/messages$/);
      if (messagesMatch) {
        const user = requireAuth(req);
        const petId = Number(messagesMatch[1]);
        const pet = store.findPetById(petId);
        if (!pet || (pet.ownerId !== user.id && !store.isVetLinked(user.id, petId))) {
          throw new HttpError(403, 'Sin acceso a los avisos de esta mascota');
        }
        if (req.method === 'GET') {
          return sendJson(res, 200, { messages: store.listPetMessages(petId) });
        }
        if (req.method === 'POST') {
          if (!rateLimiter(`msg:${user.id}:${getClientIp(req, { trustProxy })}`)) {
            throw new HttpError(429, 'Demasiados mensajes enviados; espera unos minutos');
          }
          const body = await parseJsonBody(req, maxBodyBytes);
          if (!body || typeof body !== 'object' || Array.isArray(body)) {
            throw new HttpError(400, 'Cuerpo JSON inválido');
          }
          const text = typeof body.body === 'string' ? body.body.trim() : '';
          if (!text || text.length > 500) {
            throw new HttpError(400, 'El mensaje debe tener entre 1 y 500 caracteres');
          }
          const msg = store.createPetMessage({
            petId,
            senderId: user.id,
            senderName: user.name,
            senderRole: user.role,
            body: text,
          });
          return sendJson(res, 201, { message: msg });
        }
      }

      const petMatch = pathname.match(/^\/api\/pets\/(\d+)$/);
      if (petMatch) {
        const user = requireAuth(req);
        const petId = Number(petMatch[1]);

        if (req.method === 'PUT') {
          const body = await parseJsonBody(req, maxBodyBytes);
          const incoming = body.pet && typeof body.pet === 'object' ? body.pet : body;
          const payload = { ...incoming, id: petId };
          const existing = store.findPetById(petId);

          if (!existing) {
            if (user.role === 'vet' && incoming.ownerId && incoming.ownerId !== user.id) {
              throw new HttpError(403, 'No autorizado para crear ficha de otro dueño');
            }
            const created = store.upsertPetForOwner(user.id, payload);
            if (!created) {
              throw new HttpError(409, 'Esta mascota fue eliminada previamente');
            }
            return sendJson(res, 200, { pet: created });
          }

          if (existing.ownerId === user.id) {
            const updated = store.upsertPetForOwner(user.id, payload);
            return sendJson(res, 200, { pet: updated });
          }

          if (user.role === 'vet') {
            const resVet = store.updatePetClinicalForVet(user.id, petId, payload);
            if (resVet.forbidden) {
              throw new HttpError(403, 'Acceso veterinario no autorizado o revocado');
            }
            return sendJson(res, 200, { pet: resVet.pet });
          }

          throw new HttpError(403, 'No autorizado para modificar esta mascota');
        }

        if (req.method === 'DELETE') {
          const existing = store.findPetById(petId);
          if (!existing) {
            throw new HttpError(404, 'Mascota no encontrada');
          }
          if (existing.ownerId === user.id) {
            store.deletePetForOwner(user.id, petId);
            return sendJson(res, 200, { deleted: true, petId });
          }
          if (user.role === 'vet' && store.isVetLinked(user.id, petId)) {
            store.unlinkVetFromPet(user.id, petId);
            return sendJson(res, 200, { unlinked: true, petId });
          }
          throw new HttpError(403, 'No autorizado para eliminar esta mascota');
        }
      }

      if (req.method === 'POST' && pathname === '/api/feedback') {
        const user = requireAuth(req);
        if (!rateLimiter(`feedback:${user.id}:${getClientIp(req, { trustProxy })}`)) {
          throw new HttpError(429, 'Demasiadas solicitudes enviadas; espera unos minutos');
        }
        const body = await parseJsonBody(req, maxBodyBytes);
        if (!body || typeof body !== 'object' || Array.isArray(body)) {
          throw new HttpError(400, 'Cuerpo JSON inválido');
        }
        const title = String(body.title || '').trim();
        const description = String(body.description || '').trim();
        if (title.length < 3 || title.length > 140) {
          throw new HttpError(400, 'El título debe tener entre 3 y 140 caracteres');
        }
        if (description.length < 5 || description.length > 2000) {
          throw new HttpError(400, 'La descripción debe tener entre 5 y 2000 caracteres');
        }
        const ticket = store.createSupportTicket({
          user,
          category: String(body.category || 'other'),
          title,
          description,
          appVersion: String(body.appVersion || ''),
          platform: String(body.platform || ''),
        });
        return sendJson(res, 201, { ticket });
      }

      if (req.method === 'GET' && pathname === '/api/feedback/mine') {
        const user = requireAuth(req);
        return sendJson(res, 200, {
          tickets: store.listSupportTicketsForUser(user.id),
        });
      }

      if (req.method === 'POST' && pathname === '/api/telemetry') {
        const user = requireAuth(req);
        if (!rateLimiter(`telemetry:${user.id}:${getClientIp(req, { trustProxy })}`)) {
          throw new HttpError(429, 'Límite de telemetría alcanzado');
        }
        const body = await parseJsonBody(req, maxBodyBytes);
        if (!body || typeof body !== 'object' || Array.isArray(body)) {
          throw new HttpError(400, 'Cuerpo JSON inválido');
        }
        const message = String(body.message || '').trim();
        if (!message) {
          throw new HttpError(400, 'Mensaje técnico requerido');
        }
        const event = store.recordTelemetryEvent({
          source: 'client',
          level: String(body.level || 'error'),
          errorType: String(body.errorType || ''),
          message,
          stackExcerpt: String(body.stackExcerpt || ''),
          route: String(body.route || ''),
          appVersion: String(body.appVersion || ''),
          platform: String(body.platform || ''),
          userRole: user.role,
        });
        return sendJson(res, 201, { event });
      }

      if (req.method === 'GET' && (pathname === '/admin' || pathname === '/admin/')) {
        return sendAdminAsset(res, 'index.html', 'text/html; charset=utf-8');
      }
      if (req.method === 'GET' && pathname === '/admin/styles.css') {
        return sendAdminAsset(res, 'styles.css', 'text/css; charset=utf-8');
      }
      if (req.method === 'GET' && pathname === '/admin/app.js') {
        return sendAdminAsset(res, 'app.js', 'application/javascript; charset=utf-8');
      }

      if (req.method === 'POST' && pathname === '/api/admin/login') {
        if (!adminCredentials || !adminCredentials.enabled) {
          throw new HttpError(503, 'Consola de administración deshabilitada');
        }
        if (!adminLimiter(`admin-login:${getClientIp(req, { trustProxy })}`)) {
          throw new HttpError(429, 'Demasiados intentos; espera unos minutos');
        }
        const body = await parseJsonBody(req, maxBodyBytes);
        if (!body || typeof body !== 'object' || Array.isArray(body)) {
          throw new HttpError(400, 'Cuerpo JSON inválido');
        }
        const email = String(body.email || '').trim().toLowerCase();
        const password = String(body.password || '');
        if (
          email !== adminCredentials.email ||
          !verifyPassword(password, adminCredentials.passwordHash)
        ) {
          throw new HttpError(401, 'Credenciales de administrador inválidas');
        }
        const token = signJwt(
          { sub: 'admin', role: 'admin', scope: 'admin', email },
          jwtSecret,
          8 * 60 * 60
        );
        return sendJson(res, 200, { token, admin: { email } });
      }

      if (req.method === 'GET' && pathname === '/api/admin/overview') {
        requireAdmin(req);
        return sendJson(res, 200, {
          stats: store.adminGetOverviewStats(),
          recentTickets: store.adminListTickets({ limit: 8 }),
        });
      }

      if (req.method === 'GET' && pathname === '/api/admin/tickets') {
        requireAdmin(req);
        const tickets = store.adminListTickets({
          status: reqUrl.searchParams.get('status') || '',
          category: reqUrl.searchParams.get('category') || '',
          role: reqUrl.searchParams.get('role') || '',
          q: reqUrl.searchParams.get('q') || '',
        });
        return sendJson(res, 200, { tickets });
      }

      const adminTicketMatch = pathname.match(/^\/api\/admin\/tickets\/([^/]+)$/);
      if (req.method === 'PATCH' && adminTicketMatch) {
        requireAdmin(req);
        const body = await parseJsonBody(req, maxBodyBytes);
        if (!body || typeof body !== 'object' || Array.isArray(body)) {
          throw new HttpError(400, 'Cuerpo JSON inválido');
        }
        const updated = store.adminUpdateTicket(safeDecodeParam(adminTicketMatch[1]), body);
        if (!updated) {
          throw new HttpError(404, 'Ticket no encontrado');
        }
        return sendJson(res, 200, { ticket: updated });
      }

      if (req.method === 'GET' && pathname === '/api/admin/users') {
        requireAdmin(req);
        const users = store.adminListUsers({
          role: reqUrl.searchParams.get('role') || '',
          q: reqUrl.searchParams.get('q') || '',
        });
        return sendJson(res, 200, { users });
      }

      const adminUserResetMatch = pathname.match(/^\/api\/admin\/users\/([^/]+)\/reset-password$/);
      if (req.method === 'POST' && adminUserResetMatch) {
        requireAdmin(req);
        const userId = safeDecodeParam(adminUserResetMatch[1]);
        const found = store.findUserById(userId);
        if (!found) {
          throw new HttpError(404, 'Usuario no encontrado');
        }
        const temporaryPassword = generateTemporaryPassword(12);
        store.adminUpdateUserPasswordHash(userId, hashPassword(temporaryPassword));
        return sendJson(res, 200, {
          userId,
          email: found.email,
          temporaryPassword,
        });
      }

      const adminUserMatch = pathname.match(/^\/api\/admin\/users\/([^/]+)$/);
      if (adminUserMatch) {
        requireAdmin(req);
        const userId = safeDecodeParam(adminUserMatch[1]);
        if (req.method === 'GET') {
          const detail = store.adminGetUserDetail(userId);
          if (!detail) throw new HttpError(404, 'Usuario no encontrado');
          return sendJson(res, 200, detail);
        }
        if (req.method === 'PATCH') {
          const body = await parseJsonBody(req, maxBodyBytes);
          if (!body || typeof body !== 'object' || Array.isArray(body)) {
            throw new HttpError(400, 'Cuerpo JSON inválido');
          }
          const updated = store.adminUpdateUser(userId, body);
          if (!updated) throw new HttpError(404, 'Usuario no encontrado');
          return sendJson(res, 200, { user: updated });
        }
      }

      const adminUnlinkMatch = pathname.match(/^\/api\/admin\/pets\/(\d+)\/vets\/([^/]+)$/);
      if (req.method === 'DELETE' && adminUnlinkMatch) {
        requireAdmin(req);
        const petId = Number(adminUnlinkMatch[1]);
        const vetId = safeDecodeParam(adminUnlinkMatch[2]);
        const removed = store.unlinkVetFromPet(vetId, petId);
        return sendJson(res, 200, { unlinked: removed, petId, vetId });
      }

      if (req.method === 'GET' && pathname === '/api/admin/telemetry') {
        requireAdmin(req);
        const events = store.adminListTelemetry({
          level: reqUrl.searchParams.get('level') || '',
          source: reqUrl.searchParams.get('source') || '',
        });
        return sendJson(res, 200, { events });
      }

      if (req.method === 'GET' && pathname === '/api/admin/export/ai-dataset') {
        requireAdmin(req);
        const rawType = reqUrl.searchParams.get('type') || 'all';
        const rawFormat = reqUrl.searchParams.get('format') || 'jsonl';
        if (!['all', 'clinical', 'feedback'].includes(rawType)) {
          throw new HttpError(400, 'Tipo de dataset no válido (all, clinical, feedback)');
        }
        if (!['jsonl', 'csv'].includes(rawFormat)) {
          throw new HttpError(400, 'Formato no válido (jsonl, csv)');
        }
        const type = rawType;
        const format = rawFormat;
        const salt = crypto.randomBytes(16).toString('hex');

        const records = [];
        if (type === 'clinical' || type === 'all') {
          records.push(...buildClinicalDataset(store.listAllPetsForDataset(), { salt }));
        }
        if (type === 'feedback' || type === 'all') {
          records.push(...buildFeedbackDataset(store.adminListTickets({ limit: 5000 }), { salt }));
        }

        const isCsv = format === 'csv';
        const body = isCsv ? serializeCsv(records) : serializeJsonl(records);
        const ext = isCsv ? 'csv' : 'jsonl';
        res.writeHead(200, {
          'Content-Type': isCsv ? 'text/csv; charset=utf-8' : 'application/x-ndjson; charset=utf-8',
          'Content-Disposition': `attachment; filename="fichapet_ai_${type}.${ext}"`,
          'X-Content-Type-Options': 'nosniff',
          'Cache-Control': 'no-store',
        });
        res.end(body);
        return;
      }

      return sendJson(res, 404, { error: 'Endpoint no encontrado' });
    } catch (err) {
      if (err instanceof HttpError) {
        return sendJson(res, err.status, { error: err.message });
      }
      try {
        store.recordTelemetryEvent({
          source: 'server',
          level: 'fatal',
          errorType: err?.name || 'Error',
          message: String(err?.message || err || 'Error interno'),
          route: pathname,
        });
      } catch {
        // Evita fallar si SQLite está cerrado en teardown de prueba
      }
      console.error('[Ficha Pet Server Error]', err);
      return sendJson(res, 500, { error: 'Error interno del servidor' });
    }
  });
}

module.exports = { createApp, HttpError };
