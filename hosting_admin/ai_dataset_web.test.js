const test = require('node:test');
const assert = require('node:assert/strict');

const {
  scrubFreeText,
  buildClinicalDataset,
  buildFeedbackDataset,
  serializeJsonl,
  serializeCsv,
} = require('./ai_dataset_web');

test('scrubFreeText removes vet tags, share codes, emails and phones while keeping ISO dates', () => {
  const input =
    '[Vet: Dra. Sofía · Clínica Sur] Control 2026-03-14 para código FP-AB12CD3499 correo ana@ejemplo.com fono +56 9 8765 4321 rut 12.345.678-9';
  const scrubbed = scrubFreeText(input, ['Ana María']);
  assert.equal(scrubbed.includes('Dra. Sofía'), false);
  assert.equal(scrubbed.includes('FP-AB12CD3499'), false);
  assert.equal(scrubbed.includes('ana@ejemplo.com'), false);
  assert.equal(scrubbed.includes('8765'), false);
  assert.equal(scrubbed.includes('12.345.678-9'), false);
  assert.equal(scrubbed.includes('2026-03-14'), true);
});

test('buildClinicalDataset handles split Firestore histories, anonymizes IDs, and excludes PII', async () => {
  const pets = [
    {
      id: 777,
      name: 'Firulais',
      type: 'dog',
      breed: 'Beagle',
      gender: 'male',
      birthday: '2022-01-01',
      weight: '12.4',
      shareCode: 'FP-SECRET99',
      vaccineType: 'Óctuple',
      dewormingProduct: 'Milbemax',
      emergencyContact: { name: 'Ana', phone: '9112233', address: 'Calle 123' },
      files: { petImage: 'data:image/jpeg;base64,ABC', vaccineCard: 'data:image/jpeg;base64,XYZ' },
      ownerMedicalHistory: [{ date: '2026-01-01', text: 'Firulais tiene tos y vive en Calle 123' }],
      vetMedicalHistory: [{ date: '2026-01-05', text: '[Vet: Dr. Pérez] Dr. Pérez diagnosticó laringitis' }],
      prescriptions: [
        {
          vetName: 'Dr. Pérez',
          clinicName: 'VetNorte',
          diagnosis: 'Laringitis aguda',
          generalNotes: 'Llamar a 9112233 o VetNorte si persiste',
          items: [
            { medicine: 'Jarabe', dose: '2 ml', intervalHours: 12, durationDays: 5, isActive: true },
          ],
        },
      ],
    },
  ];

  const rows = await buildClinicalDataset(pets, { salt: 'test-salt-1' });
  assert.equal(rows.length, 1);
  const row = rows[0];
  assert.match(row.patient_anon_id, /^pat_[0-9a-f]{16}$/);
  assert.equal(row.species, 'dog');
  assert.equal(row.history_snippets.length, 2);
  assert.equal(JSON.stringify(row).includes('Firulais'), false);
  assert.equal(JSON.stringify(row).includes('FP-SECRET99'), false);
  assert.equal(JSON.stringify(row).includes('Calle 123'), false);
  assert.equal(JSON.stringify(row).includes('Dr. Pérez'), false);
  assert.equal(JSON.stringify(row).includes('VetNorte'), false);
  assert.equal(JSON.stringify(row).includes('9112233'), false);
});

test('buildFeedbackDataset excludes private PII/adminNotes and neutralizes spaced/newline CSV formulas', async () => {
  const tickets = [
    {
      id: 'tkt_1',
      userId: 'uid_abc',
      userName: 'Renny',
      clinicName: 'Clínica Central',
      userRole: 'vet',
      category: 'feature_request',
      priority: 'high',
      status: 'resolved',
      title: ' =HYPERLINK("http://evil") Calcular dosis para Renny',
      description: 'Contactar a renny@test.com desde Clínica Central\n=cmd|calc',
      adminReply: 'Gracias Renny, lo agregaremos en v2.5',
      adminNotes: 'NOTA INTERNA PRIVADA NO EXPORTAR',
      tags: ['rx', 'dosis'],
      appVersion: '2.4.0',
      platform: 'ios',
      createdAt: '2026-12-03T04:12:59.123Z',
      resolvedAt: '2026-12-03T05:10:00.000Z',
    },
  ];

  const rows = await buildFeedbackDataset(tickets, { salt: 'test-salt-2' });
  assert.equal(rows.length, 1);
  const row = rows[0];
  assert.match(row.ticket_anon_id, /^tkt_[0-9a-f]{16}$/);
  assert.match(row.author_anon_id, /^usr_[0-9a-f]{16}$/);
  assert.equal(row.created_at, '2026-12-03');
  assert.equal(row.resolved_at, '2026-12-03');
  assert.equal(JSON.stringify(row).includes('NOTA INTERNA PRIVADA'), false);
  assert.equal(JSON.stringify(row).includes('renny@test.com'), false);
  assert.equal(JSON.stringify(row).includes('Renny'), false);
  assert.equal(JSON.stringify(row).includes('Clínica Central'), false);

  const jsonl = serializeJsonl(rows);
  assert.equal(jsonl.split('\n').length, 1);
  assert.equal(JSON.parse(jsonl).author_role, 'vet');

  const csv = serializeCsv(rows);
  assert.equal(csv.includes("'=HYPERLINK") || csv.includes("' =HYPERLINK"), true);
  assert.equal(serializeCsv([{ dangerous: '\n=1+1' }]).includes("'\n=1+1"), true);
});
