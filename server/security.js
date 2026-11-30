const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const SCRYPT_PARAMS = { N: 16384, r: 8, p: 1 };
const SCRYPT_KEYLEN = 64;
const DEFAULT_JWT_TTL_SECONDS = 30 * 24 * 60 * 60;

/**
 * Resolves the HMAC secret for JWT signing/verification.
 * In production, JWT_SECRET >= 32 characters is mandatory.
 */
function resolveJwtSecret({
  envSecret = process.env.JWT_SECRET || '',
  nodeEnv = process.env.NODE_ENV || 'development',
  devSecretFile = path.join(__dirname, 'data', '.dev_jwt_secret'),
} = {}) {
  const trimmed = String(envSecret).trim();
  if (nodeEnv === 'production') {
    if (!trimmed || trimmed.length < 32) {
      throw new Error(
        'JWT_SECRET environment variable (>= 32 characters) is required in production'
      );
    }
    return trimmed;
  }

  if (trimmed.length >= 32) {
    return trimmed;
  }

  const dir = path.dirname(devSecretFile);
  if (!fs.existsSync(dir)) {
    fs.mkdirSync(dir, { recursive: true });
  }
  if (fs.existsSync(devSecretFile)) {
    const existing = fs.readFileSync(devSecretFile, 'utf8').trim();
    if (existing.length >= 32) {
      return existing;
    }
  }
  const generated = crypto.randomBytes(32).toString('hex');
  fs.writeFileSync(devSecretFile, `${generated}\n`, { mode: 0o600, encoding: 'utf8' });
  return generated;
}

function hashPassword(password) {
  const salt = crypto.randomBytes(16).toString('hex');
  const hash = crypto
    .scryptSync(String(password), salt, SCRYPT_KEYLEN, SCRYPT_PARAMS)
    .toString('hex');
  return `scrypt$${salt}$${hash}`;
}

function verifyPassword(password, stored) {
  if (typeof stored !== 'string' || !stored.startsWith('scrypt$')) {
    return false;
  }
  const parts = stored.split('$');
  if (parts.length !== 3) return false;
  const [, salt, expectedHex] = parts;
  if (!salt || !expectedHex) return false;

  try {
    const actual = crypto.scryptSync(
      String(password),
      salt,
      SCRYPT_KEYLEN,
      SCRYPT_PARAMS
    );
    const expected = Buffer.from(expectedHex, 'hex');
    if (actual.length !== expected.length) return false;
    return crypto.timingSafeEqual(actual, expected);
  } catch {
    return false;
  }
}

function signJwt(payload, secret, ttlSeconds = DEFAULT_JWT_TTL_SECONDS) {
  const now = Math.floor(Date.now() / 1000);
  const header = Buffer.from(
    JSON.stringify({ alg: 'HS256', typ: 'JWT' })
  ).toString('base64url');
  const body = Buffer.from(
    JSON.stringify({
      ...payload,
      iat: now,
      exp: now + ttlSeconds,
    })
  ).toString('base64url');
  const signingInput = `${header}.${body}`;
  const signature = crypto
    .createHmac('sha256', secret)
    .update(signingInput)
    .digest('base64url');
  return `${signingInput}.${signature}`;
}

function verifyJwt(token, secret) {
  if (typeof token !== 'string' || !secret) return null;
  const parts = token.split('.');
  if (parts.length !== 3) return null;
  const [headerB64, payloadB64, sigB64] = parts;
  if (!headerB64 || !payloadB64 || !sigB64) return null;

  try {
    const expectedSig = crypto
      .createHmac('sha256', secret)
      .update(`${headerB64}.${payloadB64}`)
      .digest();
    const actualSig = Buffer.from(sigB64, 'base64url');
    if (actualSig.length !== expectedSig.length) return null;
    if (!crypto.timingSafeEqual(actualSig, expectedSig)) return null;

    const header = JSON.parse(Buffer.from(headerB64, 'base64url').toString('utf8'));
    if (header.alg !== 'HS256' || header.typ !== 'JWT') return null;

    const claims = JSON.parse(Buffer.from(payloadB64, 'base64url').toString('utf8'));
    const now = Math.floor(Date.now() / 1000);
    if (typeof claims.exp !== 'number' || claims.exp <= now) {
      return null;
    }
    return claims;
  } catch {
    return null;
  }
}

function createRateLimiter({ windowMs = 15 * 60 * 1000, max = 20, nowFn = Date.now } = {}) {
  const buckets = new Map();

  return function allowRequest(key) {
    const now = nowFn();
    if (buckets.size > 5000) {
      for (const [k, entry] of buckets.entries()) {
        if (now - entry.start >= windowMs) {
          buckets.delete(k);
        }
      }
    }
    const existing = buckets.get(key);
    if (!existing || now - existing.start >= windowMs) {
      buckets.set(key, { start: now, count: 1 });
      return true;
    }
    if (existing.count >= max) {
      return false;
    }
    existing.count += 1;
    return true;
  };
}

module.exports = {
  resolveJwtSecret,
  hashPassword,
  verifyPassword,
  signJwt,
  verifyJwt,
  createRateLimiter,
};
