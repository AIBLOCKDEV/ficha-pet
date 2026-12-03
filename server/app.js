const http = require('node:http');
const crypto = require('node:crypto');
const { URL } = require('node:url');

const {
  hashPassword,
  verifyPassword,
  signJwt,
  verifyJwt,
  createRateLimiter,
} = require('./security');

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
} = {}) {
  if (!store || !jwtSecret) {
    throw new Error('store and jwtSecret are required');
  }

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

  function requireAuth(req) {
    const authHeader = req.headers.authorization || '';
    if (!authHeader.startsWith('Bearer ')) {
      throw new HttpError(401, 'Autenticación requerida');
    }
    const token = authHeader.slice(7).trim();
    const claims = verifyJwt(token, jwtSecret);
    if (!claims || !claims.sub) {
      throw new HttpError(401, 'Token inválido o expirado');
    }
    const user = store.findUserById(claims.sub);
    if (!user) {
      throw new HttpError(401, 'Usuario no válido');
    }
    return user;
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
        const token = signJwt({ sub: user.id, role: user.role }, jwtSecret);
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

        const token = signJwt(
          { sub: found.user.id, role: found.user.role },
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

      return sendJson(res, 404, { error: 'Endpoint no encontrado' });
    } catch (err) {
      if (err instanceof HttpError) {
        return sendJson(res, err.status, { error: err.message });
      }
      console.error('[Ficha Pet Server Error]', err);
      return sendJson(res, 500, { error: 'Error interno del servidor' });
    }
  });
}

module.exports = { createApp, HttpError };
