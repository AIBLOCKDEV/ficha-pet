const path = require('node:path');
const { openDatabase, DbStore } = require('./db');
const { resolveJwtSecret } = require('./security');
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
});

server.on('request', (req, res) => {
  res.on('finish', () => {
    console.log(`[API] ${req.method} ${req.url} -> ${res.statusCode} (${req.socket?.remoteAddress || 'unknown'})`);
  });
});

server.listen(PORT, HOST, () => {
  console.log(
    `[Ficha Pet Server] API v2.1 (SQLite WAL) escuchando en http://${HOST}:${PORT}/api`
  );
});
