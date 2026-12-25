import { ASSISTANT_PRIVACY_REVISION } from './oracle_account_store.mjs';
import { MAX_UNIFIED_BYTES, validUnified, validWriteId } from './unified_backup.mjs';
import { clientIdentity } from './client_identity.mjs';
import { validDeviceKey, validRefreshToken, validRetryKey } from './oracle_device_sessions.mjs';

// Firebase-free HTTP account boundary. Authentication comes from Google OIDC
// at sign-in, then short-lived, SHA-256-hashed Oracle session tokens.
const reply = (res, status, body) => {
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
  });
  res.end(JSON.stringify(body));
};
const object = value => value !== null && typeof value === 'object' &&
  !Array.isArray(value);
const isBase64 = value => typeof value === 'string' && value.length >= 4 &&
  value.length <= 100000 && /^[A-Za-z0-9+/]*={0,2}$/.test(value);
// Keep unencrypted personal backups to the explicitly supported task/plan
// fields. Never accept arbitrary client-supplied keys or credential-bearing
// strings just because the top-level JSON has the right shape.
const allowed = (value, keys) => object(value) &&
  Object.keys(value).every(key => keys.includes(key));
const safeText = (value, max = 2000) => typeof value === 'string' &&
  value.length <= max &&
  !/https?:\/\/|authtoken|export_execute\.php|access_token|bearer\s|password\s*[:=]|AIza[0-9A-Za-z_-]{10,}/i.test(value);
const safeId = value => safeText(value, 256) && value.length > 0;
const isoDate = value => typeof value === 'string' && value.length < 64 &&
  !Number.isNaN(Date.parse(value));
const validTask = task => allowed(task, [
  'uid', 'title', 'due', 'description', 'course', 'priority',
  'reminderMinutesBefore', 'lastModified',
]) && safeId(task.uid) && safeText(task.title, 400) &&
  safeText(task.description ?? '', 8000) && safeText(task.course ?? '', 400) &&
  isoDate(task.due) &&
  Number.isInteger(task.priority) && task.priority >= 0 && task.priority <= 10 &&
  (task.reminderMinutesBefore === null || task.reminderMinutesBefore === undefined ||
    (Number.isInteger(task.reminderMinutesBefore) &&
     task.reminderMinutesBefore >= -1 && task.reminderMinutesBefore <= 100000)) &&
  (task.lastModified === null || task.lastModified === undefined || isoDate(task.lastModified));
const validStep = step => allowed(step, ['id','title','scheduledFor','status']) &&
  safeId(step.id) && safeText(step.title, 400) && isoDate(step.scheduledFor) &&
  ['notStarted','inProgress','completed'].includes(step.status);
const validPlan = plan => allowed(plan, ['deadlineId','steps']) &&
  safeId(plan.deadlineId) && Array.isArray(plan.steps) &&
  plan.steps.length <= 250 && plan.steps.every(validStep);

const validPayload = (kind, value) => {
  if (!object(value)) return false;
  const keys = Object.keys(value);
  if (kind === 'personal') {
    return keys.length === 3 && keys.every(k => ['schema', 'manualTasks', 'plans'].includes(k)) &&
      value.schema === 1 && Array.isArray(value.manualTasks) &&
      Array.isArray(value.plans) && value.manualTasks.length <= 1000 &&
      value.plans.length <= 1000 && value.manualTasks.every(validTask) &&
      value.plans.every(validPlan);
  }
  return kind === 'calendar' && keys.length === 5 &&
    keys.every(k => ['version','salt','nonce','ciphertext','mac'].includes(k)) &&
    value.version === 1 && isBase64(value.salt) && isBase64(value.nonce) &&
    isBase64(value.ciphertext) && isBase64(value.mac);
};

async function readJson(req, limit) {
  if (!/^application\/json(?:\s*;|$)/i.test(req.headers['content-type'] || '')) {
    return { error: 'content_type', status: 415 };
  }
  const length = Number(req.headers['content-length'] || 0);
  if (!Number.isFinite(length) || length > limit) return { error: 'request_too_large', status: 413 };
  let size = 0;
  const chunks = [];
  try {
    for await (const chunk of req) {
      size += chunk.length;
      if (size > limit) return { error: 'request_too_large', status: 413 };
      chunks.push(chunk);
    }
    const value = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    if (!object(value)) return { error: 'invalid_body', status: 400 };
    return { value };
  } catch {
    return { error: 'invalid_body', status: 400 };
  }
}

export function createOracleAccountHandler({
  authenticate, verifyGoogle, exchangeGoogle,
  reserveClient, reserveIdentity, trustProxy = false, store, revokeSession,
  refreshSession, revokeRefreshSession, reserveRefresh, conversations, unified,
} = {}) {
  if ([authenticate, verifyGoogle, exchangeGoogle, reserveClient, reserveIdentity,
    revokeSession, refreshSession, revokeRefreshSession, reserveRefresh].some(f => typeof f !== 'function') ||
    !store || typeof store.getDocument !== 'function' || !conversations || typeof conversations.listConversations !== 'function') {
    throw new TypeError('Oracle account handler dependencies required');
  }
  return async function handle(req, res) {
    const requestUrl = new URL(req.url, 'http://localhost');
    const path = requestUrl.pathname;
    const conversationMatch = /^\/v1\/assistant\/conversations\/([0-9a-f-]{36})(?:\/(messages))?$/i.exec(path);
    const conversationCollection = path === '/v1/assistant/conversations';
    if (req.method === 'GET' && path === '/health') {
      return reply(res, 200, { status: 'ok' });
    }
    const authorized = new Set([
      '/v1/auth/logout', '/v1/account/me', '/v1/account/assistant-privacy',
      '/v1/backups/unified', '/v1/backups/personal', '/v1/backups/calendar',
    ]);
    const exchange = path === '/v1/auth/google-oidc';
    const refresh = path === '/v1/auth/refresh';
    const refreshLogout = path === '/v1/auth/logout' &&
      req.headers.authorization?.startsWith('Bearer msrr_');
    if (!exchange && !refresh && !authorized.has(path) && !conversationCollection && !conversationMatch) return reply(res, 404, { error: 'not_found' });
    if ((refresh || refreshLogout) && req.method !== 'POST') {
      return reply(res, 405, { error: 'method_not_allowed' });
    }
    if ((refresh || refreshLogout || exchange) && req.method === 'POST') {
      // Rate-limit even malformed/anonymous requests, scoped to the trusted
      // client identity rather than one global bucket shared by all users.
      try {
        const reserve = refresh || refreshLogout ? reserveRefresh : reserveClient;
        await reserve(clientIdentity(req, { trustProxy }));
      } catch (e) {
        return reply(res, e?.code === 'pairing_rate_exceeded' ? 429 : 503,
          { error: e?.code === 'pairing_rate_exceeded' ? 'rate_limited' : 'service_unavailable' });
      }
    }

    const header = req.headers.authorization;
    if (typeof header !== 'string' || !header.startsWith('Bearer ') ||
        header.length > 8200) return reply(res, 401, { error: 'sign_in_required' });
    const bearer = header.slice(7);

    if (refresh || refreshLogout) {
      if (!validRefreshToken(bearer)) return reply(res, 401, { error: 'invalid_authentication' });
      const body = await readJson(req, 256);
      if (body.error) return reply(res, body.status, { error: body.error });
      const { deviceKey, retryKey } = body.value;
      const keys = refresh ? ['deviceKey', 'retryKey'] : ['deviceKey'];
      if (!allowed(body.value, keys) || !validDeviceKey(deviceKey) ||
          (refresh && !validRetryKey(retryKey))) {
        return reply(res, 400, { error: 'invalid_body' });
      }
      try {
        if (refreshLogout) {
          await revokeRefreshSession(bearer, deviceKey);
          return reply(res, 200, { status: 'signed_out' });
        }
        const session = await refreshSession(bearer, { deviceKey, retryKey });
        return session ? reply(res, 200, session) :
          reply(res, 401, { error: 'invalid_authentication' });
      } catch {
        return reply(res, 503, { error: 'service_unavailable' });
      }
    }

    if (exchange) {
      if (req.method !== 'POST') return reply(res, 405, { error: 'method_not_allowed' });
      const body = await readJson(req, 160);
      if (body.error) return reply(res, body.status, { error: body.error });
      const { enroll, deviceKey } = body.value;
      if (!allowed(body.value, ['enroll', 'deviceKey']) ||
          (enroll !== undefined && enroll !== true) ||
          (deviceKey !== undefined && (enroll !== true || !validDeviceKey(deviceKey)))) {
        return reply(res, 400, { error: 'invalid_body' });
      }
      const allowEnrollment = enroll === true;
      let identity;
      try { identity = await verifyGoogle(bearer); } catch {
        return reply(res, 401, { error: 'invalid_authentication' });
      }
      try {
        // Rate-limit by the verified Google subject. Invalid bearer strings
        // cannot consume a shared global bucket and lock out every user.
        await reserveIdentity(identity.sub);
        const session = await exchangeGoogle(identity.sub, { allowEnrollment, deviceKey });
        return reply(res, 200, session);
      } catch (e) {
        if (e?.message === 'account_not_enrolled') {
          return reply(res, 403, { error: 'enrollment_required' });
        }
        return reply(res, e?.code === 'pairing_rate_exceeded' ? 429 : 503,
          { error: e?.code === 'pairing_rate_exceeded' ? 'rate_limited' : 'service_unavailable' });
      }
    }

    if (!/^msr_[0-9a-f]{64}$/.test(bearer)) {
      return reply(res, 401, { error: 'invalid_authentication' });
    }
    let account;
    try { account = await authenticate(bearer); } catch {
      return reply(res, 503, { error: 'service_unavailable' });
    }
    if (!account || typeof account.uid !== 'string') {
      return reply(res, 401, { error: 'invalid_authentication' });
    }
    const id = account.uid;
    try {
      if (path === '/v1/backups/unified') {
        if (requestUrl.search) return reply(res, 400, { error: 'unexpected_query' });
        if (req.method === 'GET') {
          const base = req.headers['x-backup-base'];
          if (base !== undefined && !validWriteId(base)) {
            return reply(res, 400, { error: 'invalid_base' });
          }
          const found = await unified.get(id, base);
          return found ? reply(res, 200, found) : reply(res, 404, { error: 'backup_not_found' });
        }
        if (!['PUT', 'DELETE'].includes(req.method)) return reply(res, 405, { error: 'method_not_allowed' });
        const expected = req.headers['x-backup-revision'];
        if (typeof expected !== 'string' || !/^(0|[1-9][0-9]{0,14})$/.test(expected)) {
          return reply(res, 400, { error: 'invalid_revision' });
        }
        let data = null;
        if (req.method === 'PUT') {
          const body = await readJson(req, MAX_UNIFIED_BYTES);
          if (body.error) return reply(res, body.status, { error: body.error });
          data = body.value.data;
          if (Object.keys(body.value).length !== 1 || !validUnified(data)) {
            return reply(res, 400, { error: 'invalid_backup' });
          }
        }
        const saved = await unified.write(id, data, Number(expected));
        return reply(res, 200, { ...saved, status: data ? 'saved' : 'deleted' });
      }
      if (conversationCollection) {
        if (req.method === 'GET') {
          const after = requestUrl.searchParams.get('after');
          if (after !== null && !/^[0-9a-f-]{36}$/i.test(after)) return reply(res, 400, { error: 'invalid_cursor' });
          return reply(res, 200, await conversations.listConversations(id, { after }));
        }
        if (req.method !== 'POST') return reply(res, 405, { error: 'method_not_allowed' });
        const body = await readJson(req, 2048);
        if (body.error) return reply(res, body.status, { error: body.error });
        const value = body.value;
        if (!allowed(value, ['id','title','createdAt']) || Object.keys(value).length !== 3 ||
            !/^[0-9a-f-]{36}$/i.test(value.id ?? '') || !safeText(value.title, 80) ||
            !value.title.trim() || !isoDate(value.createdAt)) return reply(res, 400, { error: 'invalid_conversation' });
        return reply(res, 201, await conversations.createConversation(id, value));
      }
      if (conversationMatch) {
        const cid = conversationMatch[1];
        if (conversationMatch[2] === 'messages') {
          if (req.method !== 'POST') return reply(res, 405, { error: 'method_not_allowed' });
          const body = await readJson(req, 128 * 1024);
          if (body.error) return reply(res, body.status, { error: body.error });
          const value = body.value;
          if (!allowed(value, ['messages']) || !Array.isArray(value.messages) ||
              value.messages.length < 1 || value.messages.length > 100 ||
              !value.messages.every(m => allowed(m, ['id','role','content','createdAt']) &&
                Object.keys(m).length === 4 && /^[0-9a-f-]{36}$/i.test(m.id ?? '') &&
                ['user','assistant'].includes(m.role) && typeof m.content === 'string' &&
                m.content.trim().length > 0 && [...m.content].length <= 4000 && isoDate(m.createdAt))) {
            return reply(res, 400, { error: 'invalid_messages' });
          }
          return reply(res, 200, await conversations.appendMessages(id, cid, value.messages));
        }
        if (req.method === 'GET') {
          const cursor = requestUrl.searchParams.get('cursor');
          if (cursor !== null && cursor.length > 512) return reply(res, 400, { error: 'invalid_cursor' });
          try {
            const found = await conversations.getConversation(id, cid, { cursor });
            return found === null ? reply(res, 404, { error: 'conversation_not_found' }) : reply(res, 200, found);
          } catch (error) {
            if (error instanceof TypeError) return reply(res, 400, { error: 'invalid_cursor' });
            throw error;
          }
        }
        if (req.method === 'PATCH') {
          const body = await readJson(req, 2048);
          if (body.error) return reply(res, body.status, { error: body.error });
          const value = body.value;
          if (!allowed(value, ['title','titleUpdatedAt']) || Object.keys(value).length !== 2 ||
              !safeText(value.title, 80) || !value.title.trim() || !isoDate(value.titleUpdatedAt)) {
            return reply(res, 400, { error: 'invalid_conversation' });
          }
          return reply(res, 200, await conversations.renameConversation(id, cid, value));
        }
        if (req.method === 'DELETE') {
          await conversations.deleteConversation(id, cid);
          return reply(res, 200, { status: 'deleted' });
        }
        return reply(res, 405, { error: 'method_not_allowed' });
      }
      if (path === '/v1/auth/logout') {
        if (req.method !== 'POST') return reply(res, 405, { error: 'method_not_allowed' });
        await revokeSession(bearer);
        return reply(res, 200, { status: 'signed_out' });
      }
      if (path === '/v1/account/assistant-privacy') {
        const revision = ASSISTANT_PRIVACY_REVISION;
        if (req.method === 'GET') {
          return reply(res, 200, { revision, accepted: await store.hasAssistantPrivacyAck(id) });
        }
        if (req.method !== 'PUT') return reply(res, 405, { error: 'method_not_allowed' });
        const body = await readJson(req, 256);
        if (body.error) return reply(res, body.status, { error: body.error });
        if (!allowed(body.value, ['revision']) || body.value.revision !== revision) {
          return reply(res, 400, { error: 'invalid_notice_revision' });
        }
        if (!await store.acceptAssistantPrivacy(id)) {
          return reply(res, 401, { error: 'invalid_authentication' });
        }
        return reply(res, 200, { revision, accepted: true });
      }
      if (path === '/v1/account/me') {
        if (req.method === 'GET') return reply(res, 200, await store.getProfile(id));
        if (req.method === 'PATCH') {
          const body = await readJson(req, 2048);
          if (body.error) return reply(res, body.status, { error: body.error });
          if (Object.keys(body.value).length !== 1 ||
              typeof body.value.displayName !== 'string' ||
              !body.value.displayName.trim() ||
              [...body.value.displayName.trim()].length > 80) {
            return reply(res, 400, { error: 'invalid_profile' });
          }
          return reply(res, 200, await store.updateProfile(id, body.value.displayName));
        }
        if (req.method === 'DELETE') {
          if (req.headers['x-confirm-account-deletion'] !== 'delete-my-account') {
            return reply(res, 400, { error: 'confirmation_required' });
          }
          await store.deleteAccount(id);
          return reply(res, 200, { status: 'account_deleted' });
        }
        return reply(res, 405, { error: 'method_not_allowed' });
      }
      const kind = path.slice('/v1/backups/'.length);
      if (req.method === 'GET') {
        const found = await store.getDocumentWithRevision(id, kind);
        return found === null ? reply(res, 404, { error: 'backup_not_found' }) :
          reply(res, 200, found);
      }
      if (req.method === 'PUT') {
        const body = await readJson(req, 128 * 1024);
        if (body.error) return reply(res, body.status, { error: body.error });
        if (Object.keys(body.value).length !== 1 ||
            !validPayload(kind, body.value.data)) {
          return reply(res, 400, { error: 'invalid_backup' });
        }
        const precondition = req.headers['x-backup-revision'];
        if (precondition !== undefined &&
            (typeof precondition !== 'string' ||
             !/^(0|[1-9][0-9]{0,14})$/.test(precondition))) {
          return reply(res, 400, { error: 'invalid_revision' });
        }
        const expectedRevision = precondition === undefined ? null : Number(precondition);
        const revision = await store.putDocument(id, kind, body.value.data, expectedRevision);
        return reply(res, 200, { status: 'saved', revision });
      }
      if (req.method === 'DELETE') {
        await store.deleteDocument(id, kind);
        return reply(res, 200, { status: 'deleted' });
      }
      return reply(res, 405, { error: 'method_not_allowed' });
    } catch (error) {
      if (error?.code === 'backup_conflict' || error?.code === 'conversation_conflict') return reply(res, 409, { error: 'conflict' });
      if (error?.code === 'conversation_not_found') return reply(res, 404, { error: 'conversation_not_found' });
      if (error?.code === 'conversation_deleted') return reply(res, 410, { error: 'conversation_deleted' });
      if (error instanceof TypeError) return reply(res, 400, { error: 'invalid_conversation' });
      // Never leak PostgreSQL, tokens or private backup data in errors.
      return reply(res, 503, { error: 'service_unavailable' });
    }
  };
}
