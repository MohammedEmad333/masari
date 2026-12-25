import { createUnifiedStore, UNIFIED_SCHEMA } from './unified_backup.mjs';
// Standalone Oracle accounts service backed by Masari PostgreSQL.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import pg from 'pg';
import { handlePoolErrors } from './postgres_pool_errors.mjs';
import { createGoogleOidcVerifier } from './google_oidc.mjs';
import { createOracleSessions, SESSION_SCHEMA } from './oracle_sessions.mjs';
import { createOracleDeviceSessions, DEVICE_SESSION_MIGRATION } from './oracle_device_sessions.mjs';
import { PAIRING_SCHEMA } from './oracle_pairing.mjs';
import { createGoogleOidcAccounts, GOOGLE_OIDC_ACCOUNT_SCHEMA } from './oracle_google_oidc_accounts.mjs';
import { createPairingRateLimiter, PAIRING_RATE_SCHEMA } from './oracle_pairing_rate.mjs';
import { createOracleAccountStore, ACCOUNT_DATA_SCHEMA } from './oracle_account_store.mjs';
import { createOracleConversationStore, CONVERSATION_SCHEMA } from './oracle_conversation_store.mjs';
import { createOracleAccountHandler } from './oracle_account_api.mjs';

const passwordFile = process.env.MASARI_POSTGRES_PASSWORD_FILE;
const connectionString = process.env.MASARI_POSTGRES_URL;
if (!passwordFile && !connectionString) throw new Error('PostgreSQL credentials required');
const options = passwordFile ? {
  host: process.env.MASARI_POSTGRES_HOST || 'masari-ai-postgres',
  port: 5432,
  user: 'masari_ai',
  database: 'masari_ai',
  password: readFileSync(passwordFile, 'utf8').trim(),
} : { connectionString };
const pool = handlePoolErrors(new pg.Pool({ ...options, max: 5, connectionTimeoutMillis: 5000 }));
const conversationKeyFile = process.env.MASARI_CONVERSATION_ENCRYPTION_KEY_FILE;
if (!conversationKeyFile) throw new Error('Conversation encryption key file required');
const conversationEncryptionKey = readFileSync(conversationKeyFile);
if (conversationEncryptionKey.length !== 32) throw new Error('Conversation encryption key must contain exactly 32 bytes');
const audience = process.env.MASARI_GOOGLE_OAUTH_CLIENT_ID;
const verifyGoogle = createGoogleOidcVerifier({ audience });
try {
  await pool.query(SESSION_SCHEMA);
  await pool.query(DEVICE_SESSION_MIGRATION);
  await pool.query(PAIRING_SCHEMA);
  await pool.query(GOOGLE_OIDC_ACCOUNT_SCHEMA);
  await pool.query(PAIRING_RATE_SCHEMA);
  await pool.query(ACCOUNT_DATA_SCHEMA);
  await pool.query(CONVERSATION_SCHEMA);
  await pool.query(UNIFIED_SCHEMA);
} catch (error) {
  await pool.end();
  throw error;
}
const sessions = createOracleSessions({ pool });
const deviceSessions = createOracleDeviceSessions({ pool });
const exchangeGoogleOidc = createGoogleOidcAccounts({
  pool,
  issueSession: sessions.issueSession,
  issueDeviceSession: deviceSessions.issueSession,
});
const exchangeGoogle = (sub, { allowEnrollment = false, deviceKey } = {}) =>
  exchangeGoogleOidc(sub, { createIfMissing: allowEnrollment, deviceKey });
const reserveClient = createPairingRateLimiter({
  pool, maxAttempts: 30, windowSeconds: 60,
});
const reserveIdentity = createPairingRateLimiter({
  pool, maxAttempts: 5, windowSeconds: 60,
});
const store = createOracleAccountStore({ pool });
const handler = createOracleAccountHandler({
  authenticate: sessions.authenticate,
  revokeSession: async token => {
    if (!await deviceSessions.revokeAccess(token)) await sessions.revoke(token);
  },
  refreshSession: deviceSessions.refresh,
  revokeRefreshSession: deviceSessions.revokeRefresh,
  reserveRefresh: peer => reserveClient('masari-accounts-refresh-ip:' + peer),
  verifyGoogle,
  exchangeGoogle,
  reserveClient: identity => reserveClient('masari-accounts-google-ip:' + identity),
  reserveIdentity: sub => reserveIdentity('masari-accounts-google:' + sub),
  trustProxy: process.env.MASARI_TRUST_PROXY === 'true',
  store,
  unified: createUnifiedStore(pool, conversationEncryptionKey),
  conversations: createOracleConversationStore({ pool, encryptionKey: conversationEncryptionKey }),
});
const pruneSessions = async () => {
  try {
    await deviceSessions.prune();
    await pool.query('DELETE FROM ai_pairing_rate_limits WHERE expires_at <= now()');
  } catch {
    process.stderr.write('Masari session cleanup failed\n');
  }
};
const purgeDeletedAccounts = async () => {
  try {
    await store.purgeDeletedAccounts();
  } catch {
    process.stderr.write('Masari deleted-account cleanup failed\n');
  }
};
const cleanUp = () => Promise.all([pruneSessions(), purgeDeletedAccounts()]);
void cleanUp();
setInterval(cleanUp, 60 * 60 * 1000).unref();

const host = process.env.HOST || '127.0.0.1';
const port = Number(process.env.PORT || 8098);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid PORT');
http.createServer((req, res) => {
  Promise.resolve(handler(req, res)).catch(() => {
    if (!res.headersSent) {
      res.writeHead(503, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
      res.end(JSON.stringify({ error: 'service_unavailable' }));
    } else {
      res.destroy();
    }
  });
}).listen(port, host, () => {
  process.stdout.write('Masari Oracle accounts listening on ' + host + ':' + port + '\n');
});
