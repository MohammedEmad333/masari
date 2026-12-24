import { snapshot } from './unified_fixture.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { Readable } from 'node:stream';
import { createOracleAccountHandler } from '../oracle_account_api.mjs';
import { ACCOUNT_DATA_SCHEMA, createOracleAccountStore } from '../oracle_account_store.mjs';

const a = 'b60cfadd-a659-48d3-a238-8b8ccf796632';
const b = 'a7251b22-dced-4227-b3b7-cd39924de0ce';
const tokenA = 'msr_' + 'a'.repeat(64);
const tokenB = 'msr_' + 'b'.repeat(64);
const personal = { schema: 1, manualTasks: [], plans: [] };
const calendar = {
  version: 1, salt: 'YWJj', nonce: 'YWJj', ciphertext: 'YWJj', mac: 'YWJj',
};

function fixture({ reserveRefresh, refreshSession, revokeRefreshSession } = {}) {
  const documents = new Map();
  const revisions = new Map();
  const profiles = new Map();
  const privacy = new Set();
  const revoked = new Set();
  let accountDeleted = false;
  const clientIdentities = [];
  const verifiedIdentities = [];
  const conversations = new Map();
  let enrolled = false;
  const handler = createOracleAccountHandler({
    unified: {get: async (id,base)=>documents.has(id)?{...documents.get(id),...(base!==undefined&&{baseKnown:base===documents.get(id).writeId})}:null,
      write:async (id,data,n)=>{const saved={revision:n+1,writeId:`${n+1}-${'a'.repeat(16)}`};documents.set(id,{data,...saved});return saved;}},
    authenticate: async token => revoked.has(token) ? null :
      token === tokenA ? { uid: a } : token === tokenB ? { uid: b } : null,
    verifyGoogle: async token => {
      if (token !== 'valid-google-id-token') throw new Error('bad google identity');
      return { sub: '1234567890' };
    },
    exchangeGoogle: async (sub, { allowEnrollment = false } = {}) => {
      assert.equal(sub, '1234567890');
      if (!enrolled && !allowEnrollment) throw new Error('account_not_enrolled');
      if (allowEnrollment) enrolled = true;
      return { token: tokenA, expiresAt: '2026-11-10T00:00:00Z' };
    },
    reserveClient: async identity => { clientIdentities.push(identity); },
    reserveIdentity: async sub => { assert.equal(sub, '1234567890'); verifiedIdentities.push(sub); },
    revokeSession: async token => { revoked.add(token); },
    reserveRefresh: reserveRefresh ?? (async () => {}),
    refreshSession: refreshSession ?? (async () => null),
    revokeRefreshSession: revokeRefreshSession ?? (async () => {}),
    conversations: {
      listConversations: async id => ({items:[...conversations.values()].filter(x=>x.accountId===id).map(({accountId,...x})=>x),nextCursor:null}),
      createConversation: async (id,value) => {const key=id+':'+value.id;if(conversations.has(key))throw Object.assign(new Error('conflict'),{code:'conversation_conflict'});const item={...value,accountId:id,revision:1,deletedAt:null,messages:[]};conversations.set(key,item);return item;},
      getConversation: async (id,cid) => {const item=conversations.get(id+':'+cid);if(!item)return null;const {accountId,...value}=item;return value;},
      appendMessages: async (id,cid,messages) => {const item=conversations.get(id+':'+cid);if(!item)throw Object.assign(new Error('missing'),{code:'conversation_not_found'});if(item.deletedAt)throw Object.assign(new Error('deleted'),{code:'conversation_deleted'});const known=new Set(item.messages.map(x=>x.id));let inserted=0;for(const m of messages)if(!known.has(m.id)){item.messages.push(m);known.add(m.id);inserted++;}item.revision++;return {inserted,revision:item.revision};},
      renameConversation: async (id,cid,value) => {const item=conversations.get(id+':'+cid);if(!item)throw Object.assign(new Error('missing'),{code:'conversation_not_found'});if(item.deletedAt)throw Object.assign(new Error('deleted'),{code:'conversation_deleted'});Object.assign(item,value);item.revision++;const {accountId,...out}=item;return out;},
      deleteConversation: async (id,cid) => {const item=conversations.get(id+':'+cid);if(!item||item.deletedAt)return false;item.deletedAt='2026-12-10T00:00:00.000Z';item.messages=[];item.revision++;return true;},
    },
    store: {
      hasAssistantPrivacyAck: async id => privacy.has(id),
      acceptAssistantPrivacy: async id => { privacy.add(id); return true; },
      getProfile: async id => ({ accountId: id, displayName: profiles.get(id) ?? null }),
      updateProfile: async (id, name) => {
        profiles.set(id, name.trim());
        return { accountId: id, displayName: name.trim() };
      },
      getDocument: async (id, kind) => documents.get(id + ':' + kind) ?? null,
      getDocumentWithRevision: async (id, kind) => {
        const key = id + ':' + kind;
        return documents.has(key) ? { data: documents.get(key), revision: revisions.get(key) } : null;
      },
      putDocument: async (id, kind, value, expected = null) => {
        const key = id + ':' + kind;
        const current = revisions.get(key) ?? 0;
        if (expected !== null && expected !== current) {
          const error = new Error('conflict');
          error.code = 'backup_conflict';
          throw error;
        }
        documents.set(key, value);
        revisions.set(key, current + 1);
        return current + 1;
      },
      deleteDocument: async (id, kind) => {
        documents.delete(id + ':' + kind);
        revisions.delete(id + ':' + kind);
      },
      deleteAccount: async id => {
        assert.equal(id, a);
        accountDeleted = true;
        privacy.delete(id);
        documents.delete(id + ':personal');
        documents.delete(id + ':calendar');
        revoked.add(tokenA);
      },
    },
  });
  async function request(method, path, token = tokenA, body, headers = {}) {
    const value = body === undefined ? '' : JSON.stringify(body);
    const input = Readable.from(value ? [Buffer.from(value)] : []);
    input.method = method;
    input.url = path;
    input.socket = { remoteAddress: headers['x-test-peer'] || '192.0.2.10' };
    input.headers = {
      ...(body === undefined ? {} : { 'content-type': 'application/json' }),
      ...(token ? { authorization: 'Bearer ' + token } : {}),
      ...headers,
    };
    const output = {
      statusCode: null,
      writeHead(code) { this.statusCode = code; },
      end(value) { this.data = JSON.parse(value); },
    };
    await handler(input, output);
    return { status: output.statusCode, body: output.data };
  }
  return { request, revoked, documents, profiles, conversations, clientIdentities, verifiedIdentities, get deleted() { return accountDeleted; } };
}

test('privacy acknowledgement is explicit, versioned, and attached to the authenticated account', async () => {
  const f = fixture();
  const path = '/v1/account/assistant-privacy';
  const revision = 'assistant-privacy-v1';
  assert.equal((await f.request('GET', path, null)).status, 401);
  assert.deepEqual((await f.request('GET', path)).body, { revision, accepted: false });
  assert.equal((await f.request('PUT', path, tokenA, { revision: 'old' })).status, 400);
  assert.equal((await f.request('PUT', path, tokenA, { revision, accountId: b })).status, 400);
  assert.deepEqual((await f.request('GET', path)).body, { revision, accepted: false });
  for (let i = 0; i < 2; i++) {
    assert.deepEqual((await f.request('PUT', path, tokenA, { revision })).body, { revision, accepted: true });
  }
  assert.deepEqual((await f.request('GET', path, tokenA)).body, { revision, accepted: true });
  assert.deepEqual((await f.request('GET', path, tokenB)).body, { revision, accepted: false });
});

test('Google OIDC requires explicit enrollment before silent renewal', async () => {
  const f = fixture();
  assert.equal((await f.request('POST', '/v1/auth/google-oidc', 'valid-google-id-token', {})).status, 403);
  assert.equal((await f.request('POST', '/v1/auth/google-oidc', 'valid-google-id-token', { enroll: true })).status, 200);
  assert.equal((await f.request('POST', '/v1/auth/google-oidc', 'valid-google-id-token', {})).status, 200);
  assert.equal((await f.request('POST', '/v1/auth/google-oidc', 'invalid', {})).status, 401);
  assert.equal((await f.request('POST', '/v1/auth/google-oidc', 'valid-google-id-token', { uid: b })).status, 400);
  assert.equal((await f.request('POST', '/v1/auth/google-oidc', 'valid-google-id-token', { x: 1 })).status, 400);
  assert.equal((await f.request('POST', '/v1/auth/google-oidc', 'valid-google-id-token', { enroll: false })).status, 400);
  assert.equal(f.clientIdentities.length, 7);
  assert.equal(f.verifiedIdentities.length, 3);
});

test('profile and backup access use only the authenticated account', async () => {
  const f = fixture();
  assert.equal((await f.request('GET', '/v1/account/me', tokenA)).body.accountId, a);
  assert.equal((await f.request('PATCH', '/v1/account/me', tokenA, { displayName: 'Alice' })).status, 200);
  assert.equal((await f.request('GET', '/v1/account/me', tokenB)).body.displayName, null);
  assert.equal((await f.request('PUT', '/v1/backups/personal', tokenA, { data: personal, accountId: b })).status, 400);
  assert.equal((await f.request('PUT', '/v1/backups/personal', tokenA, { data: personal })).status, 200);
  assert.deepEqual((await f.request('GET', '/v1/backups/personal', tokenA)).body.data, personal);
  assert.equal((await f.request('GET', '/v1/backups/personal', tokenB)).status, 404);
  assert.equal((await f.request('DELETE', '/v1/backups/personal', tokenB)).status, 200);
  assert.deepEqual((await f.request('GET', '/v1/backups/personal', tokenA)).body.data, personal);
});

test('concurrent device revisions prevent lost task/plan updates', async () => {
  const f = fixture();
  const initial = await f.request('GET', '/v1/backups/personal', tokenA);
  assert.equal(initial.status, 404);
  const first = await f.request('PUT', '/v1/backups/personal', tokenA,
    { data: personal }, { 'x-backup-revision': '0' });
  assert.equal(first.status, 200);
  assert.equal(first.body.revision, 1);
  const staleNew = await f.request('PUT', '/v1/backups/personal', tokenA,
    { data: personal }, { 'x-backup-revision': '0' });
  assert.equal(staleNew.status, 409);
  const snapshot = await f.request('GET', '/v1/backups/personal', tokenA);
  assert.equal(snapshot.body.revision, 1);
  const second = await f.request('PUT', '/v1/backups/personal', tokenA,
    { data: { ...personal, manualTasks: [{ uid: 'one', title: 'Read', due: '2026-11-12T00:00:00Z', priority: 1 }] } },
    { 'x-backup-revision': '1' });
  assert.equal(second.status, 200);
  assert.equal(second.body.revision, 2);
  const stale = await f.request('PUT', '/v1/backups/personal', tokenA,
    { data: personal }, { 'x-backup-revision': '1' });
  assert.equal(stale.status, 409);
  assert.equal((await f.request('GET', '/v1/backups/personal', tokenA)).body.data.manualTasks.length, 1);
  assert.equal((await f.request('PUT', '/v1/backups/personal', tokenA,
    { data: personal }, { 'x-backup-revision': 'wat' })).status, 400);
  assert.equal((await f.request('GET', '/v1/backups/personal', tokenB)).status, 404);
});

test('calendar backups only accept encrypted envelope; unsafe bodies rejected', async () => {
  const f = fixture();
  assert.equal((await f.request('PUT', '/v1/backups/calendar', tokenA, { data: calendar })).status, 200);
  assert.deepEqual((await f.request('GET', '/v1/backups/calendar', tokenA)).body.data, calendar);
  assert.equal((await f.request('PUT', '/v1/backups/calendar', tokenA,
    { data: { ...calendar, plainUrl: 'https://secret.example/' } })).status, 400);
  assert.equal((await f.request('PUT', '/v1/backups/personal', tokenA,
    { data: { schema: 1, manualTasks: {}, plans: [] } })).status, 400);
  assert.equal((await f.request('POST', '/v1/backups/calendar', tokenA)).status, 405);
});

test('personal backups reject unexpected credential fields and suspicious values', async () => {
  const f = fixture();
  for (const unsafe of [
    { ...personal, manualTasks: [{ uid: 't-1', title: 'Read', due: '2026-11-12T00:00:00Z', priority: 1, password: 'private' }] },
    { ...personal, manualTasks: [{ uid: 't-1', title: 'https://example.test/?authtoken=secret', due: '2026-11-12T00:00:00Z', priority: 1 }] },
    { ...personal, plans: [{ deadlineId: 'p-1', steps: [{ id: 's-1', title: 'Read', scheduledFor: '2026-11-12T00:00:00Z', status: 'notStarted', oauthToken: 'private' }] }] },
    { ...personal, plans: [{ deadlineId: 'p-1', steps: 'not-an-array' }] },
  ]) {
    assert.equal((await f.request('PUT', '/v1/backups/personal', tokenA,
      { data: unsafe })).status, 400);
  }
  const good = {
    ...personal,
    manualTasks: [{ uid: 't-1', title: 'Read', due: '2026-11-12T00:00:00Z', priority: 1, description: 'Lecture 4', course: 'Math' }],
    plans: [{ deadlineId: 't-1', steps: [{ id: 'step-1', title: 'Exercise', scheduledFor: '2026-11-12T00:00:00Z', status: 'notStarted' }] }],
  };
  assert.equal((await f.request('PUT', '/v1/backups/personal', tokenA,
    { data: good })).status, 200);
});

test('Oracle session required; logout invalidates token', async () => {
  const f = fixture();
  assert.equal((await f.request('GET', '/v1/account/me', null)).status, 401);
  assert.equal((await f.request('GET', '/v1/account/me', 'forged')).status, 401);
  assert.equal((await f.request('POST', '/v1/auth/logout', tokenA)).status, 200);
  assert.equal((await f.request('GET', '/v1/account/me', tokenA)).status, 401);
});

test('account deletion requires explicit header and uses authenticated identity', async () => {
  const f = fixture();
  assert.equal((await f.request('DELETE', '/v1/account/me', tokenA)).status, 400);
  assert.equal(f.deleted, false);
  assert.equal((await f.request('DELETE', '/v1/account/me', tokenA, undefined,
    { 'x-confirm-account-deletion': 'delete-my-account' })).status, 200);
  assert.equal(f.deleted, true);
  assert.equal((await f.request('GET', '/v1/account/me', tokenA)).status, 401);
});

test('account store always scopes reads and writes by authenticated UUID', async () => {
  const calls = [];
  const pool = {
    async query(sql, params) {
      calls.push({ sql, params });
      if (sql.startsWith('SELECT display_name')) return { rows: [] };
      if (sql.startsWith('SELECT document_json')) return { rows: [] };
      return { rowCount: 1, rows: [{ display_name: 'Alice', revision: 1 }] };
    },
    async connect() {
      return { query: pool.query, release() {} };
    },
  };
  const store = createOracleAccountStore({ pool });
  await store.getProfile(a);
  await store.updateProfile(a, ' Alice ');
  await store.putDocument(a, 'personal', personal);
  await store.getDocument(b, 'personal');
  await store.deleteDocument(b, 'calendar');
  assert.deepEqual(calls.map(c => c.params[0]), [a, a, a, b, b]);
  assert.match(ACCOUNT_DATA_SCHEMA, /PRIMARY KEY \(account_id, document_kind\)/);
  assert.match(ACCOUNT_DATA_SCHEMA, /REFERENCES ai_accounts/);
  assert.match(ACCOUNT_DATA_SCHEMA, /ADD COLUMN IF NOT EXISTS revision/);
  assert.match(calls.find(c => c.sql.includes('ON CONFLICT (account_id,document_kind)')).sql,
    /revision=masari_account_documents.revision\+1/);
  await assert.rejects(store.putDocument('bad-account', 'personal', personal), /Invalid account/);
  await assert.rejects(store.getDocument(a, 'random'), /Invalid document/);
});


test('invalid OIDC traffic from one client does not block a different client', async () => {
  const f = fixture();
  for (let i = 0; i < 12; i++) {
    const denied = await f.request(
      'POST',
      '/v1/auth/google-oidc',
      'invalid',
      {},
      { 'x-test-peer': '198.51.100.20' },
    );
    assert.equal(denied.status, 401);
  }
  const enrolled = await f.request(
    'POST',
    '/v1/auth/google-oidc',
    'valid-google-id-token',
    { enroll: true },
    { 'x-test-peer': '198.51.100.21' },
  );
  assert.equal(enrolled.status, 200);
  assert.equal(f.clientIdentities.at(-1), 'peer-ip:198.51.100.21');
});

test('refresh and device logout rate-limit malformed requests and hide failure details', async () => {
  const refresh = '/v1/auth/refresh';
  const logout = '/v1/auth/logout';
  const token = 'msrr_' + 'f'.repeat(64);
  const deviceKey = 'b'.repeat(64);
  const retryKey = 'c'.repeat(64);
  const peers = [];
  const revoked = [];
  const f = fixture({
    reserveRefresh: async peer => {
      peers.push(peer);
      if (peers.length > 6) throw Object.assign(new Error('private'), { code: 'pairing_rate_exceeded' });
    },
    refreshSession: async (raw, proof) => {
      assert.equal(raw, token);
      assert.deepEqual(proof, { deviceKey, retryKey });
      return { token: tokenA };
    },
    revokeRefreshSession: async (...args) => { revoked.push(args); },
  });
  assert.equal((await f.request('GET', refresh, token)).status, 405);
  assert.equal((await f.request('POST', refresh, '', { deviceKey, retryKey })).status, 401);
  assert.equal((await f.request('POST', refresh, token, { deviceKey })).status, 400);
  assert.equal((await f.request('POST', refresh, token, { deviceKey, retryKey, accountId: b })).status, 400);
  assert.deepEqual(await f.request('POST', refresh, token, { deviceKey, retryKey }), {
    status: 200, body: { token: tokenA },
  });
  assert.equal((await f.request('POST', logout, token, { deviceKey, retryKey })).status, 400);
  assert.equal((await f.request('POST', logout, token, { deviceKey })).status, 200);
  assert.deepEqual(revoked, [[token, deviceKey]]);
  assert.deepEqual(await f.request('POST', refresh, token, { deviceKey, retryKey }), {
    status: 429, body: { error: 'rate_limited' },
  });
  assert.ok(peers.every(peer => peer === peers[0]));
});

test('conversation API is account-scoped and supports create, append, rename and tombstone deletion', async () => {
 const f=fixture(), id='c5f37a91-42b1-4ed5-8b50-123456789abc';
 const createdAt='2026-12-10T10:00:00.000Z';
 assert.equal((await f.request('GET','/v1/assistant/conversations',null)).status,401);
 assert.equal((await f.request('POST','/v1/assistant/conversations',tokenA,{id,title:'Study notes',createdAt})).status,201);
 assert.equal((await f.request('POST','/v1/assistant/conversations',tokenA,{id,title:'Duplicate',createdAt})).status,409);
 assert.equal((await f.request('GET','/v1/assistant/conversations',tokenB)).body.items.length,0);
 const message={id:'a5f37a91-42b1-4ed5-8b50-123456789abc',role:'user',content:'Explain recursion',createdAt:'2026-12-10T10:01:00.000Z'};
 assert.equal((await f.request('POST','/v1/assistant/conversations/'+id+'/messages',tokenA,{messages:[message]})).status,200);
 assert.equal((await f.request('GET','/v1/assistant/conversations/'+id,tokenA)).body.messages.length,1);
 assert.equal((await f.request('PATCH','/v1/assistant/conversations/'+id,tokenA,{title:'Recursion',titleUpdatedAt:'2026-12-10T10:02:00.000Z'})).body.title,'Recursion');
 assert.equal((await f.request('DELETE','/v1/assistant/conversations/'+id,tokenA)).status,200);
 assert.ok((await f.request('GET','/v1/assistant/conversations',tokenA)).body.items[0].deletedAt);
 assert.equal((await f.request('POST','/v1/assistant/conversations/'+id+'/messages',tokenA,{messages:[message]})).status,410);
});
test('conversation API rejects invalid IDs, unsafe titles and invalid message roles', async () => {
 const f=fixture(),id='c5f37a91-42b1-4ed5-8b50-123456789abc';
 assert.equal((await f.request('POST','/v1/assistant/conversations',tokenA,{id:'bad',title:'x',createdAt:'2026-12-10T10:00:00Z'})).status,400);
 assert.equal((await f.request('POST','/v1/assistant/conversations',tokenA,{id,title:'https://secret.example',createdAt:'2026-12-10T10:00:00Z'})).status,400);
 assert.equal((await f.request('POST','/v1/assistant/conversations/'+id+'/messages',tokenA,{messages:[{id:'bad',role:'system',content:'unsafe',createdAt:'bad'}]})).status,400);
});

test('unified API binds owner and rejects malformed, unversioned and oversized input',async()=>{
 const {request}=fixture();
 const path='/v1/backups/unified';
 const headers={'x-backup-revision':'0'};
 const put=data=>request('PUT',path,tokenA,{data},headers);
 assert.equal((await request('PUT',path,tokenA,{data:snapshot})).status,400);
 for(const extra of [{account_id:b},{cookies:[]},{schema:2},{plans:[{}]},{theme:1},
   {calendars:[{url:'https://example.org/?sesskey=x',label:''}]},
   {courses:[{id:'1',name:'a',chapters:[{id:'2',name:'b',materials:[
     {id:'3',title:'doc',isLink:false,value:'/private/doc.pdf'}]}]}]}]){
   assert.equal((await put({...snapshot,...extra})).status,400);
 }
 assert.equal((await put({big:'a'.repeat(4194304)})).status,413);
 const saved=await put(snapshot);
 assert.equal(saved.status,200);
 assert.deepEqual(saved.body,{revision:1,writeId:'1-'+'a'.repeat(16),status:'saved'});
 const known=base=>request('GET',path,tokenA,undefined,{'x-backup-base':base});
 assert.equal((await known(saved.body.writeId)).body.baseKnown,true);
 assert.equal((await known('1-'+'b'.repeat(16))).body.baseKnown,false);
 assert.equal((await known('bad')).status,400);
 assert.equal((await request('GET',path,tokenB)).status,404);
 assert.deepEqual((await request('GET',path,tokenA)).body.data,snapshot);
 assert.equal((await request('DELETE',path,tokenA,undefined,{'x-backup-revision':'1'})).status,200);
});
