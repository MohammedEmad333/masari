import { createHash, createHmac, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto';

// Additive migration. Legacy access and AI pairing continue to use ai_sessions
// with a null family_id. Running accounts startup again preserves all rows.
export const DEVICE_SESSION_MIGRATION = `
SELECT pg_advisory_xact_lock(712041, 18403);
CREATE TABLE IF NOT EXISTS masari_session_families (
  family_id uuid PRIMARY KEY,
  account_id uuid NOT NULL REFERENCES ai_accounts(account_id),
  device_hash char(64) NOT NULL,
  created_at timestamptz NOT NULL,
  idle_expires_at timestamptz NOT NULL,
  absolute_expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  CHECK (created_at < idle_expires_at AND idle_expires_at <= absolute_expires_at)
);
CREATE UNIQUE INDEX IF NOT EXISTS masari_session_active_device_idx
  ON masari_session_families (account_id, device_hash) WHERE revoked_at IS NULL;
CREATE INDEX IF NOT EXISTS masari_session_families_account_idx
  ON masari_session_families (account_id);
CREATE INDEX IF NOT EXISTS masari_session_families_expiry_idx
  ON masari_session_families (idle_expires_at);
CREATE TABLE IF NOT EXISTS masari_refresh_tokens (
  token_hash char(64) PRIMARY KEY,
  family_id uuid NOT NULL REFERENCES masari_session_families(family_id) ON DELETE CASCADE,
  retry_hash char(64)
);
CREATE INDEX IF NOT EXISTS masari_refresh_family_idx ON masari_refresh_tokens (family_id);
CREATE UNIQUE INDEX IF NOT EXISTS masari_refresh_current_idx
  ON masari_refresh_tokens (family_id) WHERE retry_hash IS NULL;
ALTER TABLE ai_sessions ADD COLUMN IF NOT EXISTS family_id uuid
  REFERENCES masari_session_families(family_id) ON DELETE CASCADE;
CREATE INDEX IF NOT EXISTS ai_sessions_family_idx
  ON ai_sessions (family_id) WHERE family_id IS NOT NULL;
`;

const day = 24 * 60 * 60 * 1000;
const accessLifetime = 15 * 60 * 1000;
const idleLifetime = 30 * day;
const absoluteLifetime = 90 * day;

export const validDeviceKey = value => typeof value === 'string' && /^[0-9a-f]{64}$/.test(value);
export const validRetryKey = validDeviceKey;
export const validRefreshToken = value => typeof value === 'string' && /^msrr_[0-9a-f]{64}$/.test(value);

const hash = value => createHash('sha256').update(value).digest('hex');
const matches = (expected, actual) =>
  timingSafeEqual(Buffer.from(expected, 'hex'), Buffer.from(actual, 'hex'));
const newRefreshToken = () => 'msrr_' + randomBytes(32).toString('hex');

// Both inputs are independent 256-bit secrets. An exact retry can recover the
// successor without a plaintext/reversible token in PostgreSQL. The device
// secret binds the derivation to this installation as well.
const successorOf = (token, deviceKey, retryKey) => 'msrr_' +
  createHmac('sha256', Buffer.from(token.slice(5), 'hex'))
    .update('masari-refresh-successor-v1\0')
    .update(Buffer.from(deviceKey + retryKey, 'hex'))
    .digest('hex');

export function createOracleDeviceSessions({ pool, now = () => new Date() }) {
  async function inTransaction(operation) {
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      const result = await operation(client);
      await client.query('COMMIT');
      return result;
    } catch (error) {
      try { await client.query('ROLLBACK'); } catch {}
      throw error;
    } finally {
      client.release();
    }
  }

  async function issueAccess(client, family, refreshToken, time) {
    const token = 'msr_' + randomBytes(32).toString('hex');
    const expiresAt = new Date(Math.min(+time + accessLifetime, +family.idle_expires_at));
    await client.query(
      'INSERT INTO ai_sessions (token_hash, account_id, expires_at, family_id) VALUES ($1,$2,$3,$4)',
      [hash(token), family.account_id, expiresAt, family.family_id],
    );
    return {
      token,
      expiresAt: expiresAt.toISOString(),
      refreshToken,
      refreshExpiresAt: family.idle_expires_at.toISOString(),
      absoluteExpiresAt: family.absolute_expires_at.toISOString(),
      accountId: family.account_id,
    };
  }

  async function revokeFamily(client, familyId, time) {
    await client.query(
      'UPDATE masari_session_families SET revoked_at=$2 WHERE family_id=$1 AND revoked_at IS NULL',
      [familyId, time],
    );
    // Old AI proxy binaries validate this same table and honor revocation.
    await client.query(
      'UPDATE ai_sessions SET revoked_at=$2 WHERE family_id=$1 AND revoked_at IS NULL',
      [familyId, time],
    );
  }

  async function issueSession(accountId, { deviceKey }) {
    if (!validDeviceKey(deviceKey)) throw new TypeError('Invalid device key');
    return inTransaction(async client => {
      // Lock the account before its families, including in account deletion.
      const account = await client.query(
        'SELECT account_id FROM ai_accounts WHERE account_id=$1 AND disabled_at IS NULL FOR UPDATE',
        [accountId],
      );
      if (account.rowCount !== 1) throw new Error('Account unavailable');
      const time = now();
      const deviceHash = hash(deviceKey);
      const existing = await client.query(
        'SELECT family_id FROM masari_session_families WHERE account_id=$1 AND device_hash=$2 AND revoked_at IS NULL',
        [accountId, deviceHash],
      );
      if (existing.rowCount === 1) await revokeFamily(client, existing.rows[0].family_id, time);
      const result = await client.query(
        `INSERT INTO masari_session_families
           (family_id, account_id, device_hash, created_at, idle_expires_at, absolute_expires_at)
         VALUES ($1,$2,$3,$4,$5,$6) RETURNING *`,
        [randomUUID(), accountId, deviceHash, time,
          new Date(+time + idleLifetime), new Date(+time + absoluteLifetime)],
      );
      const family = result.rows[0];
      const refreshToken = newRefreshToken();
      await client.query(
        'INSERT INTO masari_refresh_tokens (token_hash, family_id) VALUES ($1,$2)',
        [hash(refreshToken), family.family_id],
      );
      return issueAccess(client, family, refreshToken, time);
    });
  }

  async function lockFamily(client, lookup) {
    if (!lookup) return null;
    const account = await client.query(
      'SELECT account_id FROM ai_accounts WHERE account_id=$1 AND disabled_at IS NULL FOR SHARE',
      [lookup.account_id],
    );
    if (!account.rowCount) return null;
    const result = await client.query(
      'SELECT * FROM masari_session_families WHERE family_id=$1 FOR UPDATE',
      [lookup.family_id],
    );
    return result.rows[0] ?? null;
  }

  async function byRefresh(client, tokenHash) {
    const lookup = await client.query(
      `SELECT f.family_id, f.account_id FROM masari_refresh_tokens t
       JOIN masari_session_families f USING (family_id) WHERE t.token_hash=$1`,
      [tokenHash],
    );
    return lockFamily(client, lookup.rows[0]);
  }

  async function refresh(token, { deviceKey, retryKey }) {
    if (!validRefreshToken(token) || !validDeviceKey(deviceKey) || !validRetryKey(retryKey)) return null;
    return inTransaction(async client => {
      const tokenHash = hash(token);
      const family = await byRefresh(client, tokenHash);
      const time = now();
      if (!family || family.revoked_at || +family.idle_expires_at <= +time) return null;

      // Read token state after acquiring the family lock. The lookup above can
      // predate a concurrent commit that rotated this exact token.
      const result = await client.query(
        'SELECT retry_hash FROM masari_refresh_tokens WHERE token_hash=$1', [tokenHash],
      );
      const used = result.rows[0].retry_hash;
      if (!matches(family.device_hash, hash(deviceKey))) {
        if (used !== null) await revokeFamily(client, family.family_id, time);
        return null;
      }
      const retryHash = hash(retryKey);
      const refreshToken = successorOf(token, deviceKey, retryKey);
      if (used !== null) {
        if (!matches(used, retryHash)) {
          await revokeFamily(client, family.family_id, time);
          return null;
        }
        const successor = await client.query(
          'SELECT 1 FROM masari_refresh_tokens WHERE token_hash=$1 AND family_id=$2 AND retry_hash IS NULL',
          [hash(refreshToken), family.family_id],
        );
        // A delayed exact retry after another rotation is stale, not theft.
        if (!successor.rowCount) return null;
        return issueAccess(client, family, refreshToken, time);
      }

      const idleExpiry = new Date(Math.min(+time + idleLifetime, +family.absolute_expires_at));
      await client.query(
        'UPDATE masari_refresh_tokens SET retry_hash=$2 WHERE token_hash=$1', [tokenHash, retryHash],
      );
      await client.query(
        'INSERT INTO masari_refresh_tokens (token_hash, family_id) VALUES ($1,$2)',
        [hash(refreshToken), family.family_id],
      );
      await client.query(
        'UPDATE masari_session_families SET idle_expires_at=$2 WHERE family_id=$1',
        [family.family_id, idleExpiry],
      );
      family.idle_expires_at = idleExpiry;
      return issueAccess(client, family, refreshToken, time);
    });
  }

  async function revokeRefresh(token, deviceKey) {
    if (!validRefreshToken(token) || !validDeviceKey(deviceKey)) return;
    await inTransaction(async client => {
      const family = await byRefresh(client, hash(token));
      if (family && !family.revoked_at && matches(family.device_hash, hash(deviceKey))) {
        await revokeFamily(client, family.family_id, now());
      }
    });
  }

  async function revokeAccess(token) {
    return inTransaction(async client => {
      const result = await client.query(
        'SELECT family_id, account_id FROM ai_sessions WHERE token_hash=$1', [hash(token)],
      );
      const lookup = result.rows[0];
      if (!lookup?.family_id) return false;
      const family = await lockFamily(client, lookup);
      if (family && !family.revoked_at) await revokeFamily(client, family.family_id, now());
      return true;
    });
  }

  async function prune() {
    const time = now();
    await pool.query('DELETE FROM ai_sessions WHERE expires_at <= $1', [time]);
    await pool.query('DELETE FROM masari_session_families WHERE idle_expires_at <= $1', [time]);
  }

  return { issueSession, refresh, revokeRefresh, revokeAccess, prune };
}
