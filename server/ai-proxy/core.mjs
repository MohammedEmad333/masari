import { ASSISTANT_PRIVACY_REVISION } from './oracle_account_store.mjs';

// Pure HTTP boundary; Oracle authentication and model transport are injected.
// No prompts, auth tokens or upstream responses are logged or persisted.
export function createRequestHandler({
  authenticate,
  complete,
  reserveQuota,
  hasAssistantPrivacyAck,
  now = () => Date.now(),
  maxParallel = 4,
  maxPerMinute = 5,
  maxPerDay = 30,
} = {}) {
  if (typeof authenticate !== 'function' ||
      typeof complete !== 'function' || typeof reserveQuota !== 'function') {
    throw new TypeError('authentication, completion and durable quota are required');
  }

  const limits = new Map();
  let active = 0;

  function reply(res, status, body) {
    res.writeHead(status, {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
    });
    res.end(JSON.stringify(body));
  }

  return async function handle(req, res) {
    if (req.method === 'GET' && req.url === '/health') {
      return reply(res, 200, { status: 'ok' });
    }
    if (req.url !== '/v1/assistant/ask') {
      return reply(res, 404, { error: 'not_found' });
    }
    if (req.method !== 'POST') {
      return reply(res, 405, { error: 'method_not_allowed' });
    }
    if (!/^application\/json(?:\s*;|$)/i.test(req.headers['content-type'] || '')) {
      return reply(res, 415, { error: 'content_type' });
    }
    const startedAt = performance.now();
    const authorization = req.headers.authorization || '';
    if (!authorization.startsWith('Bearer ') || authorization.length > 4103) {
      return reply(res, 401, { error: 'sign_in_required' });
    }

    let user;
    try {
      user = await authenticate(authorization.slice(7));
    } catch {
      return reply(res, 401, { error: 'invalid_authentication' });
    }
    if (typeof user?.uid !== 'string' || !user.uid) {
      return reply(res, 401, { error: 'invalid_authentication' });
    }

    const declaredLength = Number(req.headers['content-length'] || 0);
    if (declaredLength > 20 * 1024) {
      return reply(res, 413, { error: 'request_too_large' });
    }
    let bytes = 0;
    const parts = [];
    try {
      for await (const chunk of req) {
        bytes += chunk.length;
        if (bytes > 20 * 1024) {
          return reply(res, 413, { error: 'request_too_large' });
        }
        parts.push(chunk);
      }
    } catch {
      if (!res.writableEnded) reply(res, 400, { error: 'invalid_body' });
      return;
    }

    let payload;
    try {
      payload = JSON.parse(Buffer.concat(parts).toString('utf8'));
    } catch {
      return reply(res, 400, { error: 'invalid_json' });
    }
    if (
      payload === null || typeof payload !== 'object' ||
      Array.isArray(payload) ||
      Object.keys(payload).some(key => !['message', 'language', 'consent', 'history'].includes(key)) ||
      payload.consent !== true ||
      !['ar', 'en'].includes(payload.language) ||
      typeof payload.message !== 'string'
    ) {
      return reply(res, 400, { error: 'invalid_request' });
    }
    const message = payload.message.trim();
    if (!message || [...message].length > 500) {
      return reply(res, 400, { error: 'invalid_message_length' });
    }

    const history = payload.history === undefined ? [] : payload.history;
    if (!Array.isArray(history) || history.length > 12) {
      return reply(res, 400, { error: 'invalid_history' });
    }
    let historyCharacters = 0;
    for (const item of history) {
      if (item === null || typeof item !== 'object' || Array.isArray(item) ||
          Object.keys(item).length !== 2 ||
          !['user', 'assistant'].includes(item.role) ||
          typeof item.content !== 'string' || !item.content.trim() ||
          [...item.content].length > 4000) {
        return reply(res, 400, { error: 'invalid_history' });
      }
      historyCharacters += [...item.content].length;
      if (historyCharacters > 12000) {
        return reply(res, 400, { error: 'invalid_history' });
      }
    }

    // Reject obvious credential-bearing strings. This is defense in depth,
    // not a guarantee that arbitrary prose contains no private information.
    if (/authtoken|export_execute\.php|https?:\/\/|bearer\s|password\s*[:=]|AIza[0-9A-Za-z_-]{10,}/i.test(message)) {
      return reply(res, 400, { error: 'sensitive_content' });
    }
    if (history.some(item => item.role === 'user' &&
        /authtoken|export_execute\.php|https?:\/\/|bearer\s|password\s*[:=]|AIza[0-9A-Za-z_-]{10,}/i.test(item.content))) {
      return reply(res, 400, { error: 'sensitive_content' });
    }
    if (active >= maxParallel) {
      return reply(res, 503, { error: 'busy_retry_later' });
    }
    active++;
    try {
      // A current revision and a saved acknowledgment for this authenticated
      // account are required before reserving quota or sending any text.
      let allowGroq = false;
      if (hasAssistantPrivacyAck && user.uid.startsWith('oracle:') &&
          req.headers['x-masari-provider-notice'] === ASSISTANT_PRIVACY_REVISION) {
        try { allowGroq = await hasAssistantPrivacyAck(user.uid.slice('oracle:'.length)) === true; } catch {}
      }
      if (res.destroyed) return;
      if (!allowGroq) return reply(res, 502, { error: 'model_unavailable' });
      const timestamp = now();
      const minute = Math.floor(timestamp / 60000);
      const day = Math.floor(timestamp / 86400000);
      const stats = limits.get(user.uid) || { minute, minuteCount: 0, day, dayCount: 0 };
      if (stats.minute !== minute) {
        stats.minute = minute;
        stats.minuteCount = 0;
      }
      if (stats.day !== day) {
        stats.day = day;
        stats.dayCount = 0;
      }
      if (stats.minuteCount >= maxPerMinute || stats.dayCount >= maxPerDay) {
        return reply(res, 429, { error: 'quota_exceeded' });
      }
      stats.minuteCount++;
      stats.dayCount++;
      limits.set(user.uid, stats);
      try {
        await reserveQuota({ uid: user.uid, at: timestamp });
      } catch (error) {
        if (error?.code === 'ai_quota_exceeded') {
          return reply(res, 429, { error: 'quota_exceeded' });
        }
        // Deny by default if PostgreSQL or the budget limiter is unavailable.
        return reply(res, 503, { error: 'quota_service_unavailable' });
      }
      if (res.destroyed) return;
      const request = new AbortController();
      const onClose = () => request.abort();
      res.once('close', onClose);
      let answer;
      try {
        answer = await complete({ message, language: payload.language, history }, {
          signal: request.signal, startedAt, allowGroq,
        });
      } finally {
        res.off('close', onClose);
      }
      if (res.destroyed) return;
      if (typeof answer !== 'string' || !answer.trim()) {
        return reply(res, 502, { error: 'empty_model_response' });
      }
      return reply(res, 200, { answer: answer.slice(0, 4000) });
    } catch {
      if (!res.destroyed) return reply(res, 502, { error: 'model_unavailable' });
    } finally {
      active--;
    }
  };
}
