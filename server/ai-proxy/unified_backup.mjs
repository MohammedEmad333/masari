import {
  createCipheriv,
  createDecipheriv,
  hkdfSync,
  randomBytes,
} from 'node:crypto';
import { BackupConflictError } from './oracle_account_store.mjs';

export const MAX_UNIFIED_BYTES = 4 * 1024 * 1024;
export const UNIFIED_SCHEMA = `
CREATE TABLE IF NOT EXISTS masari_account_unified_backups (
 account_id uuid PRIMARY KEY REFERENCES ai_accounts(account_id) ON DELETE CASCADE,
 revision bigint NOT NULL CHECK (revision > 0),
 key_version integer NOT NULL CHECK (key_version = 1),
 nonce bytea NOT NULL CHECK (octet_length(nonce)=12),
 ciphertext bytea NOT NULL,
 auth_tag bytea NOT NULL CHECK (octet_length(auth_tag)=16),
 updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE masari_account_unified_backups
 ADD COLUMN IF NOT EXISTS write_ids text[] NOT NULL DEFAULT '{}';`;
// Each write gets a random ID. The history is restored with the row, so a device
// whose last ID is missing knows the server went back to an older copy.
export const validWriteId = (x) =>
  typeof x === 'string' && /^[1-9][0-9]{0,14}-[0-9a-f]{16}$/.test(x);

const text = (x) =>
  typeof x === 'string' &&
  x.length <= 65536 &&
  !/\b(?:sesskey|MoodleSession|access_token|refresh_token|id_token)\s*=|\bmsrr?_[a-f0-9]{64}|(?:file|content):\/\//i.test(
    x,
  );
const id = (x) => text(x) && !!x.trim() && x.length <= 4096;
const date = (x) =>
  text(x) && /^\d{4}-\d\d-\d\dT/.test(x) && Number.isFinite(Date.parse(x));
const optional = (check) => (x) => x === null || check(x);
const one =
  (...values) =>
  (x) =>
    values.includes(x);
const shape = (fields) => (x) =>
  !!x &&
  typeof x === 'object' &&
  !Array.isArray(x) &&
  Object.keys(x).length === Object.keys(fields).length &&
  Object.entries(fields).every(
    ([k, check]) => Object.hasOwn(x, k) && check(x[k]),
  );
const list =
  (check, key = (x) => x.id) =>
  (x) =>
    Array.isArray(x) &&
    x.length <= 20000 &&
    x.every(check) &&
    new Set(x.map(key)).size === x.length;
const web = (x, https = true) => {
  if (!id(x) || !URL.canParse(x)) return false;
  const u = new URL(x);
  return (
    (u.protocol === 'https:' || (!https && u.protocol === 'http:')) &&
    !!u.hostname &&
    !u.username &&
    !u.password &&
    ![...u.searchParams.keys()].some((k) =>
      /^(sesskey|MoodleSession|access_token|refresh_token|id_token)$/i.test(k),
    )
  );
};
const offsets = list(
  (x) => Number.isSafeInteger(x) && x > 0 && x <= 525600,
  (x) => x,
);
const status = one('notStarted', 'inProgress', 'completed');
const events = list(
  shape({
    uid: text,
    title: text,
    due: date,
    description: text,
    course: text,
    url: (x) => x === '' || web(x, false),
    location: text,
    status: text,
    sequence: Number.isSafeInteger,
    priority: Number.isSafeInteger,
    reminderMinutesBefore: optional(Number.isSafeInteger),
    lastModified: optional(date),
  }),
  (x) => x.uid || JSON.stringify([x.title, x.course, x.due]),
);
const material = (x) =>
  shape({
    id,
    title: text,
    isLink: one(true, false),
    value: (v) => (x.isLink ? web(v, false) : v === ''),
  })(x);
export const validUnified = shape({
  schema: one(1),
  calendars: list(shape({ url: web, label: text }), (x) => x.url),
  manualTasks: events,
  calendarEvents: events,
  apiEvents: events,
  sessionEvents: events,
  plans: list(
    shape({
      deadlineId: id,
      steps: list(shape({ id, title: text, scheduledFor: date, status })),
    }),
    (x) => x.deadlineId,
  ),
  groups: list(
    shape({
      id,
      deadlineId: id,
      name: text,
      members: list(shape({ id, name: text })),
      parts: list(shape({ id, title: text, assigneeId: text, status })),
    }),
  ),
  courses: list(
    shape({
      id,
      name: text,
      chapters: list(shape({ id, name: text, materials: list(material) })),
    }),
  ),
  completed: list(id, (x) => x),
  reminders: list(shape({ id, hours: offsets })),
  offsets,
  theme: one('system', 'light', 'dark'),
  locale: one('en', 'ar'),
  offline: (x) => typeof x === 'boolean',
  moodle: optional(
    shape({ server: (x) => web(x) && !/[?#]/.test(x), token: id }),
  ),
});

export function createUnifiedStore(pool, master) {
  if (!Buffer.isBuffer(master) || master.length !== 32)
    throw new Error('Invalid master key');
  const key = hkdfSync(
    'sha256',
    master,
    Buffer.alloc(32),
    'masari/unified-backup/v1',
    32,
  );
  const aad = (id, rev) =>
    Buffer.from(JSON.stringify(['masari/unified', 1, id, rev]));
  async function get(id, base = null) {
    const {
      rows: [row],
    } = await pool.query(
      `SELECT *, $2::text = ANY(write_ids) AS base_known
       FROM masari_account_unified_backups WHERE account_id=$1`,
      [id, base],
    );
    if (!row) return null;
    if (row.key_version !== 1) throw new Error('Unknown key version');
    const revision = Number(row.revision);
    const cipher = createDecipheriv('aes-256-gcm', key, row.nonce);
    cipher.setAAD(aad(id, revision));
    cipher.setAuthTag(row.auth_tag);
    const data = JSON.parse(
      Buffer.concat([cipher.update(row.ciphertext), cipher.final()]).toString(),
    );
    if (data !== null && !validUnified(data))
      throw new Error('Invalid archived data');
    // A server without write IDs may have made the latest write.
    const last = row.write_ids.at(-1);
    return {
      revision,
      data,
      ...(last?.startsWith(`${revision}-`) && { writeId: last }),
      ...(base !== null && { baseKnown: row.base_known }),
    };
  }
  // Encrypted null is a deletion marker. Never reset a revision to zero.
  async function write(id, data, expected) {
    if (
      !Number.isSafeInteger(expected) ||
      expected < 0 ||
      (data !== null && !validUnified(data))
    )
      throw new TypeError('Invalid backup');
    const bytes = Buffer.from(JSON.stringify(data));
    if (bytes.length > MAX_UNIFIED_BYTES)
      throw new RangeError('Oversized backup');
    const revision = expected + 1;
    const nonce = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', key, nonce);
    cipher.setAAD(aad(id, revision));
    const encrypted = Buffer.concat([cipher.update(bytes), cipher.final()]);
    const writeId = `${revision}-${randomBytes(8).toString('hex')}`;
    const args = [id, revision, nonce, encrypted, cipher.getAuthTag(), writeId];
    // Lock the live account in the same statement as the CAS to serialize with deletion.
    const result = await pool.query(
      `WITH owner AS (
    SELECT account_id FROM ai_accounts WHERE account_id=$1 AND disabled_at IS NULL FOR SHARE
  ) ` +
        (expected === 0
          ? `
   INSERT INTO masari_account_unified_backups(account_id,revision,key_version,nonce,ciphertext,auth_tag,write_ids)
   SELECT account_id,$2,1,$3,$4,$5,ARRAY[$6::text] FROM owner ON CONFLICT DO NOTHING`
          : `
   UPDATE masari_account_unified_backups SET revision=$2,nonce=$3,ciphertext=$4,auth_tag=$5,updated_at=now(),
    write_ids=(array_append(write_ids,$6::text))[greatest(1,cardinality(write_ids)-498):]
   WHERE account_id IN (SELECT account_id FROM owner) AND revision=$2::bigint-1`),
      args,
    );
    if (result.rowCount !== 1) throw new BackupConflictError();
    return { revision, writeId };
  }
  return { get, write };
}
