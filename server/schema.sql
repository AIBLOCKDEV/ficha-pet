-- ============================================================================
-- FICHA PET v2.1 — Esquema Relacional (SQLite WAL / PostgreSQL compatible)
-- ============================================================================

CREATE TABLE IF NOT EXISTS users (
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
    is_suspended INTEGER NOT NULL DEFAULT 0,
    token_version INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS pets (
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
    prescriptions_json TEXT NOT NULL DEFAULT '[]',
    clinical_locks_json TEXT NOT NULL DEFAULT '{}',
    owner_updated_at TEXT NOT NULL,
    clinical_updated_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_pets_owner_id ON pets(owner_id);
CREATE INDEX IF NOT EXISTS idx_pets_share_code ON pets(share_code);
CREATE INDEX IF NOT EXISTS idx_pets_updated_at ON pets(updated_at);

CREATE TABLE IF NOT EXISTS vet_patients (
    vet_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    pet_id INTEGER NOT NULL REFERENCES pets(id) ON DELETE CASCADE,
    linked_at TEXT NOT NULL,
    is_pinned INTEGER NOT NULL DEFAULT 0,
    pinned_note TEXT NOT NULL DEFAULT '',
    pinned_updated_at TEXT NOT NULL DEFAULT '',
    PRIMARY KEY (vet_id, pet_id)
);

CREATE TABLE IF NOT EXISTS pet_messages (
    id TEXT PRIMARY KEY,
    pet_id INTEGER NOT NULL REFERENCES pets(id) ON DELETE CASCADE,
    sender_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    sender_name TEXT NOT NULL DEFAULT '',
    sender_role TEXT NOT NULL DEFAULT 'owner',
    body TEXT NOT NULL,
    read_by_json TEXT NOT NULL DEFAULT '[]',
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_pet_messages_pet_time ON pet_messages(pet_id, created_at);

CREATE TABLE IF NOT EXISTS deleted_pets (
    pet_id INTEGER NOT NULL,
    owner_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    deleted_at TEXT NOT NULL,
    PRIMARY KEY (pet_id, owner_id)
);

CREATE INDEX IF NOT EXISTS idx_deleted_pets_owner_time ON deleted_pets(owner_id, deleted_at);

CREATE TABLE IF NOT EXISTS support_tickets (
    id TEXT PRIMARY KEY,
    user_id TEXT REFERENCES users(id) ON DELETE SET NULL,
    user_name TEXT NOT NULL DEFAULT '',
    user_email TEXT NOT NULL DEFAULT '',
    user_role TEXT NOT NULL DEFAULT 'owner',
    clinic_name TEXT NOT NULL DEFAULT '',
    category TEXT NOT NULL DEFAULT 'other',
    title TEXT NOT NULL,
    description TEXT NOT NULL,
    app_version TEXT NOT NULL DEFAULT '',
    platform TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'open',
    priority TEXT NOT NULL DEFAULT 'normal',
    admin_reply TEXT NOT NULL DEFAULT '',
    admin_notes TEXT NOT NULL DEFAULT '',
    tags_json TEXT NOT NULL DEFAULT '[]',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    resolved_at TEXT NOT NULL DEFAULT ''
);

CREATE INDEX IF NOT EXISTS idx_support_tickets_user_time ON support_tickets(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_support_tickets_status_time ON support_tickets(status, updated_at DESC);

CREATE TABLE IF NOT EXISTS telemetry_events (
    id TEXT PRIMARY KEY,
    source TEXT NOT NULL DEFAULT 'client',
    level TEXT NOT NULL DEFAULT 'error',
    error_type TEXT NOT NULL DEFAULT '',
    message TEXT NOT NULL,
    stack_excerpt TEXT NOT NULL DEFAULT '',
    route TEXT NOT NULL DEFAULT '',
    app_version TEXT NOT NULL DEFAULT '',
    platform TEXT NOT NULL DEFAULT '',
    user_role TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_telemetry_events_time ON telemetry_events(created_at DESC);
