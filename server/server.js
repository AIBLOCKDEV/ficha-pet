const path = require('node:path');
const { openDatabase, DbStore } = require('./db');
const { resolveJwtSecret, resolveAdminCredentials } = require('./security');
const { createApp } = require('./app');

const PORT = Number(process.env.PORT || 3000);
const HOST = process.env.HOST || '0.0.0.0';
const DATA_DIR = path.join(__dirname, 'data');
const DB_FILE = path.join(DATA_DIR, 'ficha_pet.sqlite');

const jwtSecret = resolveJwtSecret({
  envSecret: process.env.JWT_SECRET || '',
  nodeEnv: process.env.NODE_ENV || 'development',
  devSecretFile: path.join(DATA_DIR, '.dev_jwt_secret'),
});

const adminCredentials = resolveAdminCredentials({
  envEmail: process.env.ADMIN_EMAIL || '',
  envPassword: process.env.ADMIN_PASSWORD || '',
  nodeEnv: process.env.NODE_ENV || 'development',
  devCredentialsFile: path.join(DATA_DIR, '.dev_admin_credentials'),
});

const db = openDatabase(DB_FILE);

if (process.argv.includes('--init-only')) {
  console.log('Base de datos SQLite inicializada en:', DB_FILE);
  db.close();
  process.exit(0);
}

const store = new DbStore(db);
const server = createApp({
  store,
  jwtSecret,
  corsOrigin: process.env.CORS_ORIGIN || '',
  adminCredentials,
});

server.on('request', (req, res) => {
  res.on('finish', () => {
    console.log(`[API] ${req.method} ${req.url} -> ${res.statusCode} (${req.socket?.remoteAddress || 'unknown'})`);
  });
});

server.listen(PORT, HOST, () => {
  console.log(
    `[Ficha Pet Server] API v2.3 (SQLite WAL) escuchando en http://${HOST}:${PORT}/api`
  );
  if (adminCredentials.enabled) {
    const devHint = adminCredentials.credentialsFile
      ? ` (credenciales dev guardadas en ${adminCredentials.credentialsFile})`
      : '';
    console.log(
      `[Ficha Pet Admin] Consola web activa en http://${HOST}:${PORT}/admin · usuario: ${adminCredentials.email}${devHint}`
    );
  }
});
