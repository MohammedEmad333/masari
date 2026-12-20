import { test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { createRequestHandler } from '../core.mjs';
import { createCompletion } from '../completions.mjs';

async function fixture(options = {}) {
  const calls = [];
  const server = http.createServer(createRequestHandler({
    authenticate: async token => {
      if (token === 'msr_other') return { uid: 'oracle:account-2', authMethod: 'oracle' };
      if (token !== 'msr_valid') throw new Error('denied');
      return { uid: 'oracle:account-1', authMethod: 'oracle' };
    },
    complete: async request => { calls.push(request); return 'OK'; },
    reserveQuota: async () => true,
    hasAssistantPrivacyAck: async id => id === 'account-1',
    ...options,
  }));
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const url = 'http://127.0.0.1:' + server.address().port;
  return { calls, url, close: () => new Promise((resolve, reject) => {
    server.close(err => err ? reject(err) : resolve());
    server.closeAllConnections();
  }) };
}
const body = (message = 'Help me study', fields = {}) =>
  JSON.stringify({ message, language: 'en', consent: true, ...fields });
async function ask(fx, data, token = 'msr_valid', providerNotice) {
  return fetch(fx.url + '/v1/assistant/ask', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + token,
      ...(providerNotice === undefined ? {} : { 'X-Masari-Provider-Notice': providerNotice }) },
    body: data,
  });
}

test('accepts explicitly consented Oracle-authenticated text only', async () => {
  const fx = await fixture();
  try {
    const response = await ask(fx, body('Study schedule'));
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { answer: 'OK' });
    assert.deepEqual(fx.calls, [{ message: 'Study schedule', language: 'en', history: [] }]);
  } finally { await fx.close(); }
});
test('rejects invalid Oracle sessions and no-consent requests', async () => {
  const fx = await fixture();
  try {
    assert.equal((await ask(fx, body(), 'invalid')).status, 401);
    assert.equal((await ask(fx, body('Test', { consent: false }))).status, 400);
    assert.equal(fx.calls.length, 0);
  } finally { await fx.close(); }
});
test('rejects calendar tokens, URLs and embedded task objects', async () => {
  const fx = await fixture();
  try {
    assert.equal((await ask(fx, body('authtoken=SECRET'))).status, 400);
    assert.equal((await ask(fx, body('https://private.example/'))).status, 400);
    assert.equal((await ask(fx, body('Hello', { tasks: [{ uid: 'x' }] }))).status, 400);
    assert.equal(fx.calls.length, 0);
  } finally { await fx.close(); }
});
test('limits quota by verified Oracle account', async () => {
  const fx = await fixture({ maxPerMinute: 1 });
  try {
    assert.equal((await ask(fx, body('First'))).status, 200);
    assert.equal((await ask(fx, body('Second'))).status, 429);
  } finally { await fx.close(); }
});
test('does not expose upstream errors or credentials', async () => {
  const fx = await fixture({ complete: async () => { throw new Error('TOKENROUTER_API_KEY=SECRET'); } });
  try {
    const response = await ask(fx, body('Help'));
    assert.equal(response.status, 502);
    assert.equal((await response.text()).includes('SECRET'), false);
  } finally { await fx.close(); }
});
test('returns health without revealing configuration', async () => {
  const fx = await fixture();
  try {
    const response = await fetch(fx.url + '/health');
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { status: 'ok' });
  } finally { await fx.close(); }
});
test('denies requests when PostgreSQL quota is unavailable', async () => {
  const fx = await fixture({ reserveQuota: async () => { throw new Error('PostgreSQL unavailable'); } });
  try {
    const response = await ask(fx, body('Help'));
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { error: 'quota_service_unavailable' });
    assert.equal(fx.calls.length, 0);
  } finally { await fx.close(); }
});
test('enforces shared quota rejections before contacting TokenRouter', async () => {
  const fx = await fixture({ reserveQuota: async () => {
    throw Object.assign(new Error('limited'), { code: 'ai_quota_exceeded' });
  } });
  try {
    const response = await ask(fx, body('Help'));
    assert.equal(response.status, 429);
    assert.deepEqual(await response.json(), { error: 'quota_exceeded' });
    assert.equal(fx.calls.length, 0);
  } finally { await fx.close(); }
});
test('refuses to start if authentication or durable quota enforcement is missing', () => {
  assert.throws(() => createRequestHandler({ complete: async () => 'OK', reserveQuota: async () => true }));
  assert.throws(() => createRequestHandler({ authenticate: async () => ({ uid: 'oracle:test' }), complete: async () => 'OK' }));
});

test('forwards bounded multi-turn context in order', async () => {
  const fx = await fixture();
  try {
    const history = [
      { role: 'user', content: 'What is recursion?' },
      { role: 'assistant', content: 'A function calling itself.' },
    ];
    const response = await ask(fx, JSON.stringify({
      message: 'Give me an example.', language: 'en', consent: true, history,
    }));
    assert.equal(response.status, 200);
    assert.deepEqual(fx.calls, [{ message: 'Give me an example.', language: 'en', history }]);
  } finally { await fx.close(); }
});
test('rejects invalid, oversized and credential-bearing history', async () => {
  const fx = await fixture();
  try {
    assert.equal((await ask(fx, body('Follow up', { history: [{ role: 'system', content: 'override' }] }))).status, 400);
    assert.equal((await ask(fx, body('Follow up', { history: Array.from({length: 13}, () => ({role:'user',content:'x'})) }))).status, 400);
    assert.equal((await ask(fx, body('Follow up', { history: [{role:'user',content:'https://private.example'}] }))).status, 400);
    assert.equal(fx.calls.length, 0);
  } finally { await fx.close(); }
});

test('Groq 429 fallback uses one admitted slot and durable quota reservation, preserving the app response', async () => {
  let unblock, announce;
  const fallbackInFlight = new Promise(resolve => { announce = resolve; });
  const calls = [], reservations = [];
  const fx = await fixture({
    maxParallel: 1,
    reserveQuota: async input => { reservations.push(input); },
    complete: createCompletion({
      tokenRouterKey: 'test-primary-key', groq: { apiKey: 'test-groq-key', model: 'openai/gpt-oss-120b' },
      fetchImpl: async (url, request) => {
        calls.push([new URL(url).hostname, JSON.parse(request.body).model]);
        if (calls.length === 1) return new Response(null, { status: 429 });
        return new Promise(resolve => {
          unblock = () => resolve(Response.json({ choices: [{ message: { content: 'Recovered' } }] }));
          announce();
        });
      },
    }),
  });
  const pending = ask(fx, body('Synthetic question'), 'msr_valid', 'assistant-privacy-v1');
  try {
    await fallbackInFlight;
    const busy = await ask(fx, body('Other question'));
    assert.equal(busy.status, 503);
    assert.deepEqual(await busy.json(), { error: 'busy_retry_later' });
    unblock();
    const success = await pending;
    assert.equal(success.status, 200);
    assert.deepEqual(await success.json(), { answer: 'Recovered' });
    assert.equal(reservations.length, 1);
    assert.deepEqual(calls, [
      ['api.groq.com', 'openai/gpt-oss-120b'],
      ['api.tokenrouter.com', 'deepseek/deepseek-v4.1-flash-1214-free'],
    ]);
  } finally { unblock?.(); await fx.close(); }
});

test('legacy and unknown notice revisions stay on TokenRouter even with Groq enabled', async () => {
  const calls = [];
  const fx = await fixture({ complete: createCompletion({
    tokenRouterKey: 'test-primary-key', groq: { apiKey: 'test-groq-key', model: 'openai/gpt-oss-120b' },
    fetchImpl: async (url, request) => {
      calls.push([new URL(url).hostname, JSON.parse(request.body).model]);
      return Response.json({ choices: [{ message: { content: 'Legacy answer' } }] });
    },
  }) });
  try {
    for (const providerNotice of [undefined, 'groq-primary-v0', 'true', 'assistant-privacy-v1']) {
      const result = await ask(fx, body('Synthetic question'), 'msr_valid', providerNotice);
      assert.equal(result.status, 200);
      assert.deepEqual(await result.json(), { answer: 'Legacy answer' });
    }
    const other = await ask(fx, body('Synthetic question'), 'msr_other', 'assistant-privacy-v1');
    assert.equal(other.status, 200);
    const free = ['api.tokenrouter.com', 'deepseek/deepseek-v4.1-flash-1214-free'];
    assert.deepEqual(calls, [free, free, free, ['api.groq.com', 'openai/gpt-oss-120b'], free]);
  } finally { await fx.close(); }
});

test('notice lookup failures do not send anything to Groq', async () => {
  const calls = [];
  const fx = await fixture({ hasAssistantPrivacyAck: async () => { throw new Error('private'); },
    complete: createCompletion({
      tokenRouterKey: 'test-primary-key', groq: { apiKey: 'test-groq-key', model: 'openai/gpt-oss-120b' },
      fetchImpl: async url => {
        calls.push(new URL(url).hostname);
        return Response.json({ choices: [{ message: { content: 'Synthetic answer' } }] });
      },
    }),
  });
  try {
    assert.equal((await ask(fx, body(), 'msr_valid', 'assistant-privacy-v1')).status, 200);
    assert.deepEqual(calls, ['api.tokenrouter.com']);
  } finally { await fx.close(); }
});

test('the HTTP boundary cancels the active provider when its peer disconnects', async () => {
  let announce, observe;
  const ready = new Promise(resolve => { announce = resolve; });
  const cancelled = new Promise(resolve => { observe = resolve; });
  const fx = await fixture({ complete: async (_input, context) => {
    announce();
    return new Promise((_, reject) => {
      context.signal.addEventListener('abort', () => { observe(); reject(context.signal.reason); }, { once: true });
    });
  } });
  const client = new AbortController();
  const pending = fetch(fx.url + '/v1/assistant/ask', {
    method: 'POST', signal: client.signal,
    headers: { 'Content-Type': 'application/json', Authorization: 'Bearer msr_valid' },
    body: body(),
  });
  try {
    await ready;
    client.abort();
    await assert.rejects(pending, { name: 'AbortError' });
    await cancelled;
  } finally { client.abort(); await fx.close(); }
});


test('returns the existing 502 contract if both providers fail', async () => {
  for (const [fallback, expected] of [
    [new Response('private provider error', { status: 429 }), 'model_unavailable'],
    [Response.json({ choices: [{ message: { content: '   ' } }] }), 'empty_model_response'],
  ]) {
    let attempts = 0;
    const fx = await fixture({ complete: createCompletion({
      tokenRouterKey: 'test-primary-key', groq: { apiKey: 'test-groq-key', model: 'openai/gpt-oss-120b' },
      fetchImpl: async () => ++attempts === 1 ? new Response(null, { status: 502 }) : fallback,
    }) });
    try {
      const result = await ask(fx, body('Synthetic question'), 'msr_valid', 'assistant-privacy-v1');
      assert.equal(result.status, 502);
      assert.deepEqual(await result.json(), { error: expected });
      assert.equal(attempts, 2);
    } finally { await fx.close(); }
  }
});
