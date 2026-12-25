import { snapshot } from './unified_fixture.mjs';
import { createUnifiedStore, UNIFIED_SCHEMA } from '../unified_backup.mjs';
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
// Database driver is intentionally loaded only in the dedicated PG CI job.
import { createOracleSessions, SESSION_SCHEMA } from '../oracle_sessions.mjs';
import { createOracleDeviceSessions, DEVICE_SESSION_MIGRATION } from '../oracle_device_sessions.mjs';
import { createPairingRateLimiter, PAIRING_RATE_SCHEMA } from '../oracle_pairing_rate.mjs';
import { PAIRING_SCHEMA } from '../oracle_pairing.mjs';
import { createGoogleOidcAccounts, GOOGLE_OIDC_ACCOUNT_SCHEMA } from '../oracle_google_oidc_accounts.mjs';
import { createOracleConversationStore, CONVERSATION_SCHEMA } from '../oracle_conversation_store.mjs';
import { handlePoolErrors } from '../postgres_pool_errors.mjs';
import { randomUUID } from 'node:crypto';
import {
  ACCOUNT_DATA_SCHEMA, BackupConflictError, createOracleAccountStore,
} from '../oracle_account_store.mjs';

const databaseUrl = process.env.MASARI_TEST_PG_URL;
if (!databaseUrl) {
  test('PostgreSQL integration suite requires MASARI_TEST_PG_URL', { skip: true }, () => {});
} else {
  const { default: pg } = await import('pg');
  let pool;
  let sessions;
  let store;
  let conversations;
  let alice;
  let bob;

  before(async () => {
    pool = new pg.Pool({ connectionString: databaseUrl, max: 3 });
    await pool.query(SESSION_SCHEMA);
    await pool.query(PAIRING_SCHEMA);
    await pool.query(GOOGLE_OIDC_ACCOUNT_SCHEMA);
    await pool.query(ACCOUNT_DATA_SCHEMA);
    await pool.query(CONVERSATION_SCHEMA);
    await pool.query(UNIFIED_SCHEMA);
    await pool.query(DEVICE_SESSION_MIGRATION);
    await pool.query(PAIRING_RATE_SCHEMA);
    sessions = createOracleSessions({ pool });
    store = createOracleAccountStore({ pool });
    conversations = createOracleConversationStore({ pool, encryptionKey: Buffer.alloc(32, 0x5a) });
    alice = await sessions.createAccount();
    bob = await sessions.createAccount();
  });

  test('unified ciphertext, owner isolation, CAS, tombstone and erasure', async () => {
    const owner = await sessions.createAccount();
    const backups = createUnifiedStore(pool, Buffer.alloc(32, 2));
    const first = await backups.write(owner, snapshot, 0);
    assert.equal(first.revision, 1);
    assert.deepEqual(await backups.get(owner), {revision:1,data:snapshot,writeId:first.writeId});
    assert.equal(await backups.get(bob), null);
    const {rows:[row]} = await pool.query('SELECT * FROM masari_account_unified_backups WHERE account_id=$1',[owner]);
    assert.equal(row.nonce.length, 12);
    assert.equal(row.auth_tag.length, 16);
    for (const secret of ['synthetic','example-only-secret','example.org']) {
      assert.equal(row.ciphertext.includes(secret), false);
    }
    await assert.rejects(createUnifiedStore(pool, Buffer.alloc(32, 3)).get(owner));
    const race = await Promise.allSettled([1,2].map(()=>backups.write(owner,snapshot,1)));
    assert.equal(race.filter(x=>x.status==='fulfilled').length,1);
    const marker = await backups.write(owner,null,2);
    assert.equal(marker.revision,3);
    assert.deepEqual(await backups.get(owner),{revision:3,data:null,writeId:marker.writeId});
    await assert.rejects(backups.write(owner,snapshot,0),BackupConflictError);
    await store.deleteAccount(owner);
    assert.equal(await backups.get(owner),null);
    await assert.rejects(backups.write(owner,snapshot,0),BackupConflictError);
  });

  test('write history reveals a restore from an older copy, even after new writes', async () => {
    const owner = await sessions.createAccount();
    const backups = createUnifiedStore(pool, Buffer.alloc(32, 2));
    const first = await backups.write(owner, snapshot, 0);
    const { rows: [saved] } = await pool.query(
      'SELECT * FROM masari_account_unified_backups WHERE account_id=$1', [owner],
    );
    const second = await backups.write(owner, snapshot, 1);
    assert.equal((await backups.get(owner, first.writeId)).baseKnown, true);
    assert.equal((await backups.get(owner, second.writeId)).baseKnown, true);
    await pool.query(
      `UPDATE masari_account_unified_backups
       SET revision=$2,nonce=$3,ciphertext=$4,auth_tag=$5,write_ids=$6 WHERE account_id=$1`,
      [owner, saved.revision, saved.nonce, saved.ciphertext, saved.auth_tag, saved.write_ids],
    );
    await backups.write(owner, snapshot, 1);
    const latest = await backups.write(owner, snapshot, 2);
    assert.equal((await backups.get(owner, first.writeId)).baseKnown, true);
    assert.equal((await backups.get(owner, second.writeId)).baseKnown, false);
    // A server without write IDs may write in between.
    await pool.query("UPDATE masari_account_unified_backups SET write_ids='{}' WHERE account_id=$1", [owner]);
    assert.equal((await backups.get(owner)).writeId, undefined);
    // History stays bounded and keeps the newest entries.
    await pool.query(`UPDATE masari_account_unified_backups SET write_ids=
      ARRAY(SELECT '1-' || lpad(to_hex(n),16,'0') FROM generate_series(1,500) n) WHERE account_id=$1`, [owner]);
    const next = await backups.write(owner, snapshot, latest.revision);
    const { rows: [{ write_ids: ids }] } = await pool.query(
      'SELECT write_ids FROM masari_account_unified_backups WHERE account_id=$1', [owner],
    );
    assert.equal(ids.length, 500);
    assert.equal(ids[0], '1-0000000000000002');
    assert.equal(ids.at(-1), next.writeId);
  });

  test('data left by an older server is purged for deleted accounts only', async () => {
    const [deleted, active] = [await sessions.createAccount(), await sessions.createAccount()];
    const backups = createUnifiedStore(pool, Buffer.alloc(32, 2));
    const createdAt = new Date('2026-12-10T10:00:00.000Z');
    for (const owner of [deleted, active]) {
      const id = randomUUID();
      await backups.write(owner, snapshot, 0);
      await conversations.createConversation(owner, { id, title: 'Chat', createdAt });
      await conversations.appendMessages(owner, id, [
        { id: randomUUID(), role: 'user', content: 'Message', createdAt },
      ]);
      await store.acceptAssistantPrivacy(owner);
    }
    const counts = async owner => Promise.all([
      'masari_account_unified_backups', 'masari_ai_conversations',
      'masari_ai_conversation_messages', 'masari_assistant_privacy_ack',
    ].map(async table => (await pool.query(
      `SELECT 1 FROM ${table} WHERE account_id=$1`, [owner],
    )).rowCount));
    // The older server disables the account but does not know these tables.
    await pool.query('UPDATE ai_accounts SET disabled_at=now() WHERE account_id=$1', [deleted]);
    assert.deepEqual(await counts(deleted), [1, 1, 1, 1]);
    await store.purgeDeletedAccounts();
    await store.purgeDeletedAccounts();
    assert.deepEqual(await counts(deleted), [0, 0, 0, 0]);
    assert.deepEqual(await counts(active), [1, 1, 1, 1]);
    assert.deepEqual((await backups.get(active)).data, snapshot);
  });

  after(async () => {
    if (pool) await pool.end();
  });

  test('real PostgreSQL isolates account documents and profiles', async () => {
    await store.updateProfile(alice, 'Alice');
    await store.updateProfile(bob, 'Bob');
    assert.equal((await store.getProfile(alice)).displayName, 'Alice');
    assert.equal((await store.getProfile(bob)).displayName, 'Bob');
    assert.equal(await store.getDocument(bob, 'personal'), null);
  });

  test('real PostgreSQL shares one version acknowledgment across sessions and isolates accounts', async () => {
    assert.equal(await store.hasAssistantPrivacyAck(alice), false);
    assert.equal(await store.hasAssistantPrivacyAck(bob), false);
    assert.deepEqual(await Promise.all([store.acceptAssistantPrivacy(alice), store.acceptAssistantPrivacy(alice)]), [true, true]);
    assert.equal(await createOracleAccountStore({ pool }).hasAssistantPrivacyAck(alice), true);
    assert.equal(await store.hasAssistantPrivacyAck(bob), false);
    const rows = await pool.query('SELECT notice_revision FROM masari_assistant_privacy_ack WHERE account_id=$1', [alice]);
    assert.deepEqual(rows.rows, [{ notice_revision: 'assistant-privacy-v1' }]);
  });

  test('first writer and optimistic compare-and-swap prevent lost updates', async () => {
    const initial = { schema: 1, manualTasks: [], plans: [] };
    const revision = await store.putDocument(alice, 'personal', initial, 0);
    assert.equal(revision, 1);
    await assert.rejects(
      store.putDocument(alice, 'personal', initial, 0), BackupConflictError,
    );
    const race = await Promise.allSettled([
      store.putDocument(alice, 'personal', { ...initial, manualTasks: [{ uid: 'a' }] }, 1),
      store.putDocument(alice, 'personal', { ...initial, manualTasks: [{ uid: 'b' }] }, 1),
    ]);
    assert.equal(race.filter(item => item.status === 'fulfilled').length, 1);
    assert.equal(race.filter(item => item.status === 'rejected').length, 1);
    assert.equal(race.find(item => item.status === 'fulfilled').value, 2);
    assert.equal((await store.getDocumentWithRevision(alice, 'personal')).revision, 2);
    assert.equal(await store.getDocument(bob, 'personal'), null);
  });


  test('encrypted conversations are isolated, idempotent and tombstoned', async () => {
    const id = randomUUID();
    const messageId = randomUUID();
    const createdAt = new Date('2026-12-10T10:00:00.000Z');
    await conversations.createConversation(alice, { id, title: 'Private study title', createdAt });
    const message = {
      id: messageId, role: 'user', content: 'Private study message',
      createdAt: new Date(createdAt.getTime() + 1000),
    };
    const first = await conversations.appendMessages(alice, id, [message]);
    assert.equal(first.inserted, 1);
    const retry = await conversations.appendMessages(alice, id, [message]);
    assert.equal(retry.inserted, 0);
    assert.equal(retry.revision, first.revision);
    assert.equal(await conversations.getConversation(bob, id), null);
    const title = await pool.query('SELECT title_ciphertext FROM masari_ai_conversations WHERE account_id=$1 AND conversation_id=$2',[alice,id]);
    const body = await pool.query('SELECT ciphertext,nonce,auth_tag FROM masari_ai_conversation_messages WHERE account_id=$1 AND conversation_id=$2',[alice,id]);
    assert.equal(title.rows[0].title_ciphertext.toString('utf8').includes('Private study title'),false);
    assert.equal(body.rows[0].ciphertext.toString('utf8').includes('Private study message'),false);
    assert.equal(body.rows[0].nonce.length,12);
    assert.equal(body.rows[0].auth_tag.length,16);
    const restored = await conversations.getConversation(alice,id);
    assert.equal(restored.title,'Private study title');
    assert.equal(restored.messages[0].content,'Private study message');
    await conversations.renameConversation(alice,id,{title:'Renamed study',titleUpdatedAt:new Date(createdAt.getTime()+2000)});
    const stale = await conversations.renameConversation(alice,id,{title:'Stale title',titleUpdatedAt:new Date(createdAt.getTime()+1500)});
    assert.equal(stale.title,'Renamed study');
    assert.equal(await conversations.deleteConversation(bob,id),false);
    assert.equal(await conversations.deleteConversation(alice,id),true);
    const tombstone = await conversations.getConversation(alice,id);
    assert.ok(tombstone.deletedAt);
    assert.equal(tombstone.messages.length,0);
    await assert.rejects(conversations.appendMessages(alice,id,[message]),{code:'conversation_deleted'});
  });

  test('real sessions revoke and account deletion removes linked records', async () => {
    const issued = await sessions.issueSession(alice);
    assert.deepEqual(await sessions.authenticate(issued.token), { uid: alice });
    const conversationId = randomUUID();
    await conversations.createConversation(alice,{id:conversationId,title:'Delete with account',createdAt:new Date('2026-12-10T10:00:00.000Z')});
    await store.putDocument(alice, 'calendar', {
      version: 1, salt: 'YWJj', nonce: 'YWJj', ciphertext: 'YWJj', mac: 'YWJj',
    });
    await store.putDocument(bob, 'calendar', {
      version: 1, salt: 'YWJj', nonce: 'YWJj', ciphertext: 'YWJj', mac: 'YWJj',
    });
    await store.deleteAccount(alice);
    assert.equal(await store.hasAssistantPrivacyAck(alice), false);
    assert.equal(await store.acceptAssistantPrivacy(alice), false);
    assert.equal((await pool.query('SELECT 1 FROM masari_assistant_privacy_ack WHERE account_id=$1',[alice])).rowCount,0);
    assert.equal(await sessions.authenticate(issued.token), null);
    assert.equal(await store.getDocument(alice, 'calendar'), null);
    assert.equal((await pool.query('SELECT 1 FROM masari_ai_conversations WHERE account_id=$1',[alice])).rowCount,0);
    assert.notEqual(await store.getDocument(bob, 'calendar'), null);
    await assert.rejects(sessions.issueSession(alice), /Account unavailable/);
    const session = await sessions.issueSession(bob);
    assert.deepEqual(await sessions.authenticate(session.token), { uid: bob });
  });

  test('deleted Google identities never silently re-create their accounts', async () => {
    const exchange = createGoogleOidcAccounts({ pool, issueSession: sessions.issueSession });
    const subject = '98765432100123456789';
    await assert.rejects(
      exchange(subject, { createIfMissing: false }),
      /account_not_enrolled/,
    );
    const created = await exchange(subject, { createIfMissing: true });
    const original = await sessions.authenticate(created.token);
    assert.ok(original?.uid);
    await store.deleteAccount(original.uid);
    assert.equal(await sessions.authenticate(created.token), null);
    await assert.rejects(
      exchange(subject, { createIfMissing: false }),
      /account_not_enrolled/,
    );
    const enrolledAgain = await exchange(subject, { createIfMissing: true });
    const replacement = await sessions.authenticate(enrolledAgain.token);
    assert.notEqual(replacement?.uid, original.uid);
  });

  test('revoking a session prevents reuse while preserving the account', async () => {
    const session = await sessions.issueSession(bob);
    assert.deepEqual(await sessions.authenticate(session.token), { uid: bob });
    assert.equal(await sessions.revoke(session.token), true);
    assert.equal(await sessions.authenticate(session.token), null);
  });

  const day = 86_400_000;
  const deviceKey = 'a'.repeat(64);
  const otherDevice = 'b'.repeat(64);
  const proof = (letter, device = deviceKey) => ({ deviceKey: device, retryKey: letter.repeat(64) });
  async function deviceFixture() {
    let instant = new Date('2026-12-06T12:00:00Z');
    const now = () => instant;
    const account = await sessions.createAccount();
    const current = createOracleDeviceSessions({ pool, now });
    const access = createOracleSessions({ pool, now });
    const first = await current.issueSession(account, { deviceKey });
    return { account, current, access, first, now, advance: ms => { instant = new Date(+instant + ms); } };
  }

  test('repeatable migration preserves legacy credentials and both backup types', async () => {
    const legacy = await sessions.issueSession(bob);
    const personal = { schema: 1, manualTasks: [], plans: [] };
    await store.putDocument(bob, 'personal', personal);
    const calendar = await store.getDocument(bob, 'calendar');
    assert.ok(calendar);
    await pool.query(DEVICE_SESSION_MIGRATION);
    await pool.query(DEVICE_SESSION_MIGRATION);
    assert.deepEqual(await sessions.authenticate(legacy.token), { uid: bob });
    assert.deepEqual(await store.getDocument(bob, 'personal'), personal);
    assert.deepEqual(await store.getDocument(bob, 'calendar'), calendar);
  });

  test('OIDC enrolls a device in the same account and PostgreSQL stores hashes only', async () => {
    const deviceSessions = createOracleDeviceSessions({ pool });
    const exchange = createGoogleOidcAccounts({
      pool, issueSession: sessions.issueSession, issueDeviceSession: deviceSessions.issueSession,
    });
    const legacy = await exchange('98765432100999991');
    const device = await exchange('98765432100999991', { deviceKey });
    assert.equal(device.accountId, (await sessions.authenticate(legacy.token)).uid);
    assert.deepEqual(await sessions.authenticate(device.token), { uid: device.accountId });
    assert.match(device.refreshToken, /^msrr_[0-9a-f]{64}$/);
    const result = await pool.query(`
      SELECT r.token_hash, f.device_hash, s.token_hash AS access_hash
      FROM masari_refresh_tokens r JOIN masari_session_families f USING (family_id)
      JOIN ai_sessions s USING (family_id) WHERE f.account_id=$1
    `, [device.accountId]);
    for (const hash of Object.values(result.rows[0])) assert.match(hash, /^[0-9a-f]{64}$/);
    assert.notEqual(result.rows[0].device_hash, deviceKey);
  });

  test('access lasts 15 minutes and refresh expires at 30 days without use', async () => {
    const f = await deviceFixture();
    assert.equal(Date.parse(f.first.expiresAt) - +f.now(), 900_000);
    assert.equal(Date.parse(f.first.refreshExpiresAt) - +f.now(), 30 * day);
    assert.equal(Date.parse(f.first.absoluteExpiresAt) - +f.now(), 90 * day);
    assert.deepEqual(await f.access.authenticate(f.first.token), { uid: f.account });
    f.advance(900_000);
    assert.equal(await f.access.authenticate(f.first.token), null);
    f.advance(30 * day - 900_000);
    assert.equal(await f.current.refresh(f.first.refreshToken, proof('c')), null);
  });

  test('refresh extends inactivity and caps both tokens at absolute day 90', async () => {
    const f = await deviceFixture();
    let next = f.first;
    for (const letter of ['c', 'd', 'e']) {
      const burned = next.refreshToken;
      f.advance(29 * day);
      next = await f.current.refresh(burned, proof(letter));
      assert.notEqual(next.refreshToken, burned);
      assert.equal(next.absoluteExpiresAt, f.first.absoluteExpiresAt);
      assert.equal(Date.parse(next.refreshExpiresAt), Math.min(+f.now() + 30 * day, Date.parse(next.absoluteExpiresAt)));
    }
    f.advance(3 * day - 1000);
    next = await f.current.refresh(next.refreshToken, proof('f'));
    assert.equal(next.expiresAt, next.absoluteExpiresAt);
    f.advance(1000);
    assert.equal(await f.current.refresh(next.refreshToken, proof('1')), null);
    assert.equal(await f.access.authenticate(next.token), null);
  });

  test('concurrent identical refresh and lost-response retry recover the same successor', async () => {
    const f = await deviceFixture();
    const [left, right] = await Promise.all([
      f.current.refresh(f.first.refreshToken, proof('c')),
      f.current.refresh(f.first.refreshToken, proof('c')),
    ]);
    assert.notEqual(left.refreshToken, f.first.refreshToken);
    assert.equal(left.refreshToken, right.refreshToken);
    f.advance(day);
    const recovered = await f.current.refresh(f.first.refreshToken, proof('c'));
    assert.equal(recovered.refreshToken, left.refreshToken);
    assert.equal(recovered.refreshExpiresAt, left.refreshExpiresAt);
    assert.deepEqual(await f.access.authenticate(recovered.token), { uid: f.account });
    const rotated = await f.current.refresh(recovered.refreshToken, proof('d'));
    assert.equal(await f.current.refresh(f.first.refreshToken, proof('c')), null);
    assert.deepEqual(await f.access.authenticate(rotated.token), { uid: f.account });
  });

  test('reuse revokes one family while another device and account remain authorized', async () => {
    const f = await deviceFixture();
    const second = await f.current.issueSession(f.account, { deviceKey: otherDevice });
    const otherAccount = await f.current.issueSession(bob, { deviceKey });
    assert.equal(await f.current.refresh(f.first.refreshToken, proof('c', otherDevice)), null);
    const winning = await f.current.refresh(f.first.refreshToken, proof('c'));
    assert.equal(await f.current.refresh(f.first.refreshToken, proof('d')), null);
    assert.equal(await f.access.authenticate(winning.token), null);
    assert.equal(await f.current.refresh(winning.refreshToken, proof('e')), null);
    assert.deepEqual(await f.access.authenticate(second.token), { uid: f.account });
    assert.deepEqual(await f.access.authenticate(otherAccount.token), { uid: bob });
  });

  test('logout accepts the spent proof after an uncertain refresh and prevents later refresh', async () => {
    const f = await deviceFixture();
    const rotated = await f.current.refresh(f.first.refreshToken, proof('c'));
    await f.current.revokeRefresh(f.first.refreshToken, otherDevice);
    assert.deepEqual(await f.access.authenticate(rotated.token), { uid: f.account });
    await f.current.revokeRefresh(f.first.refreshToken, deviceKey);
    assert.equal(await f.current.refresh(f.first.refreshToken, proof('c')), null);
    assert.equal(await f.current.refresh(rotated.refreshToken, proof('d')), null);
    assert.equal(await f.access.authenticate(rotated.token), null);
  });

  test('concurrent logout and refresh leave no live token in the family', async () => {
    const f = await deviceFixture();
    const [rotated] = await Promise.all([
      f.current.refresh(f.first.refreshToken, proof('c')),
      f.current.revokeRefresh(f.first.refreshToken, deviceKey),
    ]);
    if (rotated) assert.equal(await f.access.authenticate(rotated.token), null);
    assert.equal(await f.access.authenticate(f.first.token), null);
    assert.equal(await f.current.refresh(f.first.refreshToken, proof('c')), null);
  });

  test('sign-in on the same device replaces its family and deletion revokes all devices', async () => {
    const f = await deviceFixture();
    const replacement = await f.current.issueSession(f.account, { deviceKey });
    const second = await f.current.issueSession(f.account, { deviceKey: otherDevice });
    assert.equal(await f.access.authenticate(f.first.token), null);
    assert.equal(await f.current.refresh(f.first.refreshToken, proof('c')), null);
    await store.deleteAccount(f.account);
    assert.equal(await f.access.authenticate(replacement.token), null);
    assert.equal(await f.current.refresh(second.refreshToken, proof('c', otherDevice)), null);
    assert.equal((await pool.query('SELECT 1 FROM masari_session_families WHERE account_id=$1', [f.account])).rowCount, 0);
  });

  test('PostgreSQL refresh limit is shared and isolated by client identity', async () => {
    const available = createPairingRateLimiter({ pool, maxAttempts: 2 });
    const anotherWorker = createPairingRateLimiter({ pool, maxAttempts: 2 });
    const key = 'masari-accounts-refresh-ip:test-' + await sessions.createAccount();
    await available(key);
    await anotherWorker(key);
    await assert.rejects(anotherWorker(key), { code: 'pairing_rate_exceeded' });
    await available(key + '-other');
  });

  test('dropped PostgreSQL connections are survived while idle and mid-transaction', async () => {
    const lines = [];
    const fragile = handlePoolErrors(
      new pg.Pool({ connectionString: databaseUrl, max: 1 }), { log: line => lines.push(line) });
    const drop = async (client, pid) => {
      const closed = new Promise(resolve => client.once('end', resolve));
      await pool.query('SELECT pg_terminate_backend($1)', [pid]);
      await closed;
    };
    try {
      const idle = await fragile.connect();
      const idlePid = (await idle.query('SELECT pg_backend_pid() AS pid')).rows[0].pid;
      idle.release();
      await drop(idle, idlePid);

      const busy = await fragile.connect();
      await busy.query('BEGIN');
      const busyPid = (await busy.query('SELECT pg_backend_pid() AS pid')).rows[0].pid;
      assert.notEqual(busyPid, idlePid);
      await drop(busy, busyPid);
      await assert.rejects(busy.query('COMMIT'));
      busy.release();

      assert.equal((await fragile.query('SELECT 1 AS ok')).rows[0].ok, 1);
      assert.deepEqual(lines.map(line => JSON.parse(line)), [
        { event: 'postgres_connection_lost', code: '57P01' },
        { event: 'postgres_connection_lost', code: '57P01' },
      ]);
    } finally {
      await fragile.end();
    }
  });
}
