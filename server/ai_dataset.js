const crypto = require('node:crypto');

function anonId(prefix, rawId, salt) {
  const hash = crypto
    .createHmac('sha256', String(salt || 'fichapet-export-salt'))
    .update(`${prefix}:${String(rawId || 'unknown')}`)
    .digest('hex')
    .slice(0, 16);
  return `${prefix}_${hash}`;
}

function scrubFreeText(raw) {
  let text = String(raw || '').trim();
  if (!text) return '';
  // Quita prefijo [Vet: Nombre · Clínica] y códigos de ficha FP-XXXXXXXX
  text = text.replace(/\[Vet:[^\]]*\]\s*/gi, '');
  text = text.replace(/\bFP-[A-Z0-9]{6,10}\b/gi, '[CODE]');
  // Sustituye correos y números largos tipo teléfono/documento sin romper fechas YYYY-MM-DD
  text = text.replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, '[EMAIL]');
  text = text.replace(/(\+?\d[\d\s\-()]{6,}\d)/g, (match) =>
    /^\d{4}-\d{2}-\d{2}$/.test(match.trim()) ? match : '[PHONE]'
  );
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

function buildClinicalDataset(pets, { salt = crypto.randomBytes(16).toString('hex') } = {}) {
  const rows = [];
  for (const pet of Array.isArray(pets) ? pets : []) {
    const diagnoses = [];
    const prescriptions = [];
    for (const rx of Array.isArray(pet.prescriptions) ? pet.prescriptions : []) {
      const diag = scrubFreeText(rx.diagnosis);
      if (diag) diagnoses.push(diag);
      prescriptions.push({
        diagnosis: diag,
        general_notes: scrubFreeText(rx.generalNotes),
        items: (Array.isArray(rx.items) ? rx.items : []).map((it) => ({
          medicine: scrubFreeText(it.medicine),
          dose: scrubFreeText(it.dose),
          interval_hours: Number(it.intervalHours) || 0,
          duration_days: Number(it.durationDays) || 0,
          is_active: it.isActive !== false,
        })),
      });
    }

    const historySnippets = (Array.isArray(pet.medicalHistory) ? pet.medicalHistory : [])
      .map((h) => scrubFreeText(h.text))
      .filter(Boolean)
      .slice(-20);

    rows.push({
      dataset: 'clinical_anonymized_v1',
      patient_anon_id: anonId('pat', pet.id, salt),
      species: scrubFreeText(pet.type).toLowerCase() || 'unknown',
      breed: scrubFreeText(pet.breed) || 'unknown',
      gender: scrubFreeText(pet.gender).toLowerCase() || 'unknown',
      age_bucket: ageBucketFromBirthday(pet.birthday),
      weight_bucket: weightBucket(pet.weight),
      vaccine_type: scrubFreeText(pet.vaccineType),
      deworming_product: scrubFreeText(pet.dewormingProduct),
      diagnoses,
      prescriptions,
      history_snippets: historySnippets,
    });
  }
  return rows;
}

function buildFeedbackDataset(tickets, { salt = crypto.randomBytes(16).toString('hex') } = {}) {
  const rows = [];
  for (const t of Array.isArray(tickets) ? tickets : []) {
    rows.push({
      dataset: 'feedback_anonymized_v1',
      ticket_anon_id: anonId('tkt', t.id, salt),
      author_anon_id: t.userId ? anonId('usr', t.userId, salt) : 'anon_deleted',
      author_role: t.userRole === 'vet' ? 'vet' : 'owner',
      category: String(t.category || 'other'),
      priority: String(t.priority || 'normal'),
      status: String(t.status || 'open'),
      title: scrubFreeText(t.title),
      description: scrubFreeText(t.description),
      resolution_reply: scrubFreeText(t.adminReply),
      tags: Array.isArray(t.tags) ? t.tags.map((x) => scrubFreeText(x)).filter(Boolean) : [],
      app_version: String(t.appVersion || ''),
      platform: String(t.platform || ''),
      created_at: String(t.createdAt || ''),
      resolved_at: String(t.resolvedAt || ''),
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
  const str = String(val ?? '');
  if (/^[=+\-@\t\r]/.test(str)) {
    return `'${str}`;
  }
  return str;
}

function escapeCsvCell(val) {
  const flat = typeof val === 'object' && val !== null ? JSON.stringify(val) : String(val ?? '');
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
  const lines = list.map((row) => keys.map((k) => escapeCsvCell(row?.[k] ?? '')).join(','));
  return [header, ...lines].join('\n');
}

module.exports = {
  scrubFreeText,
  buildClinicalDataset,
  buildFeedbackDataset,
  serializeJsonl,
  serializeCsv,
};
