(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory();
  } else {
    root.FichaPetAiDataset = factory();
  }
})(typeof window !== 'undefined' ? window : globalThis, function () {
  function generateSaltHex() {
    if (typeof globalThis !== 'undefined' && globalThis.crypto && globalThis.crypto.getRandomValues) {
      const buf = new Uint8Array(16);
      globalThis.crypto.getRandomValues(buf);
      return Array.from(buf, (b) => b.toString(16).padStart(2, '0')).join('');
    }
    const nodeCrypto = require('node:crypto');
    return nodeCrypto.randomBytes(16).toString('hex');
  }

  async function hmacSha256Hex(salt, input) {
    if (typeof globalThis !== 'undefined' && globalThis.crypto && globalThis.crypto.subtle) {
      const enc = new TextEncoder();
      const key = await globalThis.crypto.subtle.importKey(
        'raw',
        enc.encode(String(salt || 'fichapet-export-salt')),
        { name: 'HMAC', hash: 'SHA-256' },
        false,
        ['sign']
      );
      const sig = await globalThis.crypto.subtle.sign('HMAC', key, enc.encode(String(input)));
      return Array.from(new Uint8Array(sig), (b) => b.toString(16).padStart(2, '0')).join('');
    }
    const nodeCrypto = require('node:crypto');
    return nodeCrypto
      .createHmac('sha256', String(salt || 'fichapet-export-salt'))
      .update(String(input))
      .digest('hex');
  }

  async function anonId(prefix, rawId, salt) {
    const hex = await hmacSha256Hex(salt, `${prefix}:${String(rawId || 'unknown')}`);
    return `${prefix}_${hex.slice(0, 16)}`;
  }

  function escapeRegExp(str) {
    return String(str).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  }

  function scrubFreeText(raw, extraPiiTerms) {
    let text = String(raw || '').trim();
    if (!text) return '';
    text = text.replace(/\[Vet:[^\]]*\]\s*/gi, '');
    text = text.replace(/\bFP-[A-Z0-9]{6,14}\b/gi, '[CODE]');
    text = text.replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, '[EMAIL]');
    text = text.replace(/\b\d{1,3}(?:\.\d{3}){2}-[\dkK]\b/g, '[ID]');
    text = text.replace(/(\+?\d[\d\s\-()]{5,}\d)/g, (match) =>
      /^\d{4}-\d{2}-\d{2}$/.test(match.trim()) ? match : '[PHONE]'
    );
    if (Array.isArray(extraPiiTerms)) {
      const sorted = extraPiiTerms
        .map((t) => String(t || '').trim())
        .filter((t) => t.length >= 3)
        .sort((a, b) => b.length - a.length);
      for (const term of sorted) {
        text = text.replace(new RegExp(escapeRegExp(term), 'gi'), '[REDACTED]');
      }
    }
    return text.replace(/\s{2,}/g, ' ').trim();
  }

  function ageBucketFromBirthday(birthdayStr) {
    if (!birthdayStr) return 'unknown';
    const parsed = new Date(birthdayStr);
    if (Number.isNaN(parsed.getTime())) return 'unknown';
    const ageYears = (Date.now() - parsed.getTime()) / (365.25 * 24 * 60 * 60 * 1000);
    if (ageYears < 0) return 'unknown';
    if (ageYears < 1) return '<1y';
    if (ageYears < 3) return '1-3y';
    if (ageYears < 7) return '3-7y';
    if (ageYears < 11) return '7-11y';
    return '11y+';
  }

  function weightBucket(rawWeight) {
    const w = Number(String(rawWeight || '').replace(',', '.'));
    if (!Number.isFinite(w) || w <= 0) return 'unknown';
    if (w < 5) return '<5kg';
    if (w < 15) return '5-15kg';
    if (w < 30) return '15-30kg';
    return '30kg+';
  }

  function dateDayBucket(isoStr) {
    const clean = String(isoStr || '').trim();
    if (!clean) return '';
    return clean.slice(0, 10);
  }

  async function buildClinicalDataset(pets, options) {
    const salt = (options && options.salt) || generateSaltHex();
    const rows = [];
    for (const pet of Array.isArray(pets) ? pets : []) {
      const piiTerms = [
        pet.name,
        pet.emergencyContact && pet.emergencyContact.name,
        pet.emergencyContact && pet.emergencyContact.phone,
        pet.emergencyContact && pet.emergencyContact.address,
      ];
      const combinedHistory = [
        ...(Array.isArray(pet.ownerMedicalHistory) ? pet.ownerMedicalHistory : []),
        ...(Array.isArray(pet.vetMedicalHistory) ? pet.vetMedicalHistory : []),
        ...(Array.isArray(pet.medicalHistory) ? pet.medicalHistory : []),
      ];
      for (const h of combinedHistory) {
        if (h && h.authorName) piiTerms.push(h.authorName);
      }
      for (const rx of Array.isArray(pet.prescriptions) ? pet.prescriptions : []) {
        if (rx && rx.vetName) piiTerms.push(rx.vetName);
        if (rx && rx.clinicName) piiTerms.push(rx.clinicName);
      }

      const diagnoses = [];
      const prescriptions = [];
      for (const rx of Array.isArray(pet.prescriptions) ? pet.prescriptions : []) {
        const diag = scrubFreeText(rx.diagnosis, piiTerms);
        if (diag) diagnoses.push(diag);
        prescriptions.push({
          diagnosis: diag,
          general_notes: scrubFreeText(rx.generalNotes, piiTerms),
          items: (Array.isArray(rx.items) ? rx.items : []).map((it) => ({
            medicine: scrubFreeText(it.medicine, piiTerms),
            dose: scrubFreeText(it.dose, piiTerms),
            interval_hours: Number(it.intervalHours) || 0,
            duration_days: Number(it.durationDays) || 0,
            is_active: it.isActive !== false,
          })),
        });
      }

      const historySnippets = combinedHistory
        .map((h) => scrubFreeText(h && h.text, piiTerms))
        .filter(Boolean)
        .slice(-20);

      rows.push({
        dataset: 'clinical_anonymized_v1',
        patient_anon_id: await anonId('pat', pet.id, salt),
        species: scrubFreeText(pet.type, piiTerms).toLowerCase() || 'unknown',
        breed: scrubFreeText(pet.breed, piiTerms) || 'unknown',
        gender: scrubFreeText(pet.gender, piiTerms).toLowerCase() || 'unknown',
        age_bucket: ageBucketFromBirthday(pet.birthday),
        weight_bucket: weightBucket(pet.weight),
        vaccine_type: scrubFreeText(pet.vaccineType, piiTerms),
        deworming_product: scrubFreeText(pet.dewormingProduct, piiTerms),
        diagnoses,
        prescriptions,
        history_snippets: historySnippets,
      });
    }
    return rows;
  }

  async function buildFeedbackDataset(tickets, options) {
    const salt = (options && options.salt) || generateSaltHex();
    const rows = [];
    for (const t of Array.isArray(tickets) ? tickets : []) {
      const piiTerms = [t.userName, t.clinicName];
      rows.push({
        dataset: 'feedback_anonymized_v1',
        ticket_anon_id: await anonId('tkt', t.id, salt),
        author_anon_id: t.userId ? await anonId('usr', t.userId, salt) : 'anon_deleted',
        author_role: t.userRole === 'vet' ? 'vet' : 'owner',
        category: String(t.category || 'other'),
        priority: String(t.priority || 'normal'),
        status: String(t.status || 'open'),
        title: scrubFreeText(t.title, piiTerms),
        description: scrubFreeText(t.description, piiTerms),
        resolution_reply: scrubFreeText(t.adminReply, piiTerms),
        tags: Array.isArray(t.tags) ? t.tags.map((x) => scrubFreeText(x, piiTerms)).filter(Boolean) : [],
        app_version: String(t.appVersion || ''),
        platform: String(t.platform || ''),
        created_at: dateDayBucket(t.createdAt),
        resolved_at: dateDayBucket(t.resolvedAt),
      });
    }
    return rows;
  }

  function serializeJsonl(records) {
    return (Array.isArray(records) ? records : [])
      .map((rec) => JSON.stringify(rec))
      .join('\n');
  }

  function neutralizeCsvFormula(val) {
    const str = String(val === null || val === undefined ? '' : val);
    if (/^[\s\u0000-\u0020]*[=+\-@]|^[\t\r\n]/.test(str)) {
      return `'${str}`;
    }
    return str;
  }

  function escapeCsvCell(val) {
    const flat =
      typeof val === 'object' && val !== null
        ? JSON.stringify(val)
        : String(val === null || val === undefined ? '' : val);
    const safe = neutralizeCsvFormula(flat);
    if (/[",\n\r]/.test(safe)) {
      return `"${safe.replace(/"/g, '""')}"`;
    }
    return safe;
  }

  function serializeCsv(records) {
    const list = Array.isArray(records) ? records : [];
    if (list.length === 0) return '';
    const keys = Array.from(
      list.reduce((set, item) => {
        for (const k of Object.keys(item || {})) set.add(k);
        return set;
      }, new Set())
    );
    const header = keys.map(escapeCsvCell).join(',');
    const lines = list.map((row) =>
      keys.map((k) => escapeCsvCell(row && row[k] !== undefined ? row[k] : '')).join(',')
    );
    return [header, ...lines].join('\n');
  }

  return {
    scrubFreeText,
    buildClinicalDataset,
    buildFeedbackDataset,
    serializeJsonl,
    serializeCsv,
  };
});
