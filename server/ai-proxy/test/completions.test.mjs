import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createCompletion, loadGroqConfig } from '../completions.mjs';

const prompt = { message: 'Synthetic question', language: 'en' };
const groq = { apiKey: 'test-groq-key', model: 'openai/gpt-oss-120b' };
const freeModel = 'deepseek/deepseek-v4.1-flash-1214-free';
const answer = content => Response.json({ choices: [{ message: { content } }] });
const upstreamError = status => new Response('private upstream body', { status });

function fixture(results, options = {}) {
  const calls = [], logs = [];
  const complete = createCompletion({
    tokenRouterKey: 'test-primary-key', groq,
    fetchImpl: async (url, request) => {
      calls.push({ url, ...request, body: JSON.parse(request.body) });
      const result = results.shift();
      if (typeof result === 'function') return result(request);
      if (!result) throw new Error('unexpected fetch');
      return result;
    },
    log: entry => logs.push(entry),
    ...options,
  });
  return { calls, logs, complete: (request, context) => complete(request, { allowGroq: true, ...context }) };
}

const scopes = calls => calls.map(call => new URL(call.url).hostname);
const both = ['api.groq.com', 'api.tokenrouter.com'];

test('a usable Groq response never touches TokenRouter or changes the public answer', async () => {
  const fx = fixture([answer('Ready.')]);
  assert.equal(await fx.complete(prompt), 'Ready.');
  assert.deepEqual(scopes(fx.calls), both.slice(0, 1));
  assert.equal(fx.calls[0].body.model, 'openai/gpt-oss-120b');
  assert.equal(fx.logs[0].outcome, 'ok');
});

test('forwards bounded text only with the original Arabic system instructions and provider-specific keys', async () => {
  const letters = 'د'.repeat(1000);
  const history = Array.from({ length: 12 }, (_, i) => ({
    role: i % 2 ? 'assistant' : 'user', content: letters,
  }));
  const fx = fixture([upstreamError(502), answer('إجابة تجريبية')]);
  const request = { message: 'سؤال تجريبي', language: 'ar', history, uid: 'private-oracle-id' };
  assert.equal(await fx.complete(request), 'إجابة تجريبية');
  assert.deepEqual(scopes(fx.calls), both);
  assert.deepEqual(fx.calls[1].body.messages, fx.calls[0].body.messages);
  assert.match(fx.calls[1].body.messages[0].content, /العربية/);
  assert.deepEqual(fx.calls[1].body.messages.slice(1, -1), history);
  assert.equal(fx.calls[0].headers.Authorization, 'Bearer test-groq-key');
  assert.equal(fx.calls[1].headers.Authorization, 'Bearer test-primary-key');
  assert.equal(fx.calls[1].redirect, 'manual');
  assert.equal(fx.calls[0].body.model, 'openai/gpt-oss-120b');
  assert.equal(fx.calls[1].body.model, freeModel);
  assert.equal(fx.calls[0].body.max_completion_tokens, fx.calls[1].body.max_tokens);
  assert.equal(fx.calls[1].body.stream, false);
  assert.doesNotMatch(JSON.stringify(fx.calls[1].body), /private-oracle-id|test-primary-key/);
  assert.doesNotMatch(JSON.stringify(fx.logs), /private-|test-primary-key|test-groq-key|سؤال|إجابة/);
  assert.deepEqual(fx.logs.map(x => [x.provider, x.outcome, x.status]), [
    ['groq', 'upstream_retryable', 502], ['tokenrouter', 'ok', undefined],
  ]);
});

for (const [kind, primary] of [
  ['network', () => { throw new Error('socket error'); }],
  ['Groq 429', upstreamError(429)],
  ['provider 408', upstreamError(408)],
  ['provider 503', upstreamError(503)],
  ['whitespace', answer(' \n ')],
  ['invalid JSON', new Response('{invalid')],
  ['missing choice', Response.json({ choices: [] })],
]) {
  test(`fails over once on ${kind}`, async () => {
    const fx = fixture([primary, answer('TokenRouter ready.')]);
    assert.equal(await fx.complete(prompt), 'TokenRouter ready.');
    assert.deepEqual(scopes(fx.calls), both);
    assert.equal(fx.calls[1].body.model, freeModel);
    assert.match(fx.calls[1].body.messages[0].content, /English/);
  });
}

for (const status of [301, 400, 401, 402, 403, 404, 422]) {
  test(`does not fail over on provider ${status}`, async () => {
    const fx = fixture([upstreamError(status)]);
    await assert.rejects(fx.complete(prompt), { message: 'model_unavailable' });
    assert.deepEqual(scopes(fx.calls), both.slice(0, 1));
    assert.equal(fx.logs[0].status, status);
  });
}

test('does not retry explicit safety refusal even if content is absent', async () => {
  for (const choice of [
    { message: { content: null, refusal: 'refused' } },
    { finish_reason: 'content_filter', message: { content: '' } },
  ]) {
    const fx = fixture([Response.json({ choices: [choice] })]);
    assert.equal(await fx.complete(prompt), 'I can’t help with that request.');
    assert.deepEqual(scopes(fx.calls), both.slice(0, 1));
    assert.equal(fx.logs[0].outcome, 'refused');
  }
});

test('a second 429 is terminal; terminal blanks stay blank for the HTTP boundary', async () => {
  const fx = fixture([upstreamError(429), upstreamError(429)]);
  await assert.rejects(fx.complete(prompt), { message: 'model_unavailable' });
  assert.deepEqual(scopes(fx.calls), both);
  assert.deepEqual(fx.logs.map(entry => entry.outcome), ['upstream_rate_limited', 'upstream_rate_limited']);
  const blank = fixture([upstreamError(500), answer('  ')]);
  assert.equal(await blank.complete(prompt), '');
  assert.deepEqual(scopes(blank.calls), both);
});

test('free-model billing rejection, retirement, or exhaustion never retries a paid model', async () => {
  for (const status of [402, 404, 429]) {
    for (const allowGroq of [true, false]) {
      const fx = fixture(allowGroq ? [upstreamError(429), upstreamError(status)] : [upstreamError(status)]);
      await assert.rejects(fx.complete(prompt, { allowGroq }), { message: 'model_unavailable' });
      assert.deepEqual(scopes(fx.calls), allowGroq ? both : ['api.tokenrouter.com']);
      assert.deepEqual(fx.calls.map(call => call.body.model), allowGroq ? [groq.model, freeModel] : [freeModel]);
    }
  }
});

test('returns only the free model’s final text, never a separate reasoning field', async () => {
  const fx = fixture([Response.json({ choices: [{ message: {
    reasoning_content: 'Private reasoning', content: 'Final answer',
  } }] })]);
  assert.equal(await fx.complete(prompt, { allowGroq: false }), 'Final answer');
  assert.equal(fx.calls[0].body.model, freeModel);
});

test('shares the admission-time deadline and gives the fallback only the remaining time', async () => {
  let time = 6_000;
  const timeouts = [];
  const first = new AbortController();
  const fx = fixture([({ signal }) => {
    time += 8_000;
    first.abort();
    signal.throwIfAborted();
  }, answer('Recovered')], {
    now: () => time,
    timeout: ms => {
      timeouts.push(ms);
      return timeouts.length === 1 ? first.signal : new AbortController().signal;
    },
  });
  assert.equal(await fx.complete(prompt, { startedAt: 0 }), 'Recovered');
  assert.deepEqual(timeouts, [8_000, 9_000]);
  assert.equal(fx.logs[0].outcome, 'timeout');
  const expired = fixture([], { now: () => 23_000 });
  await assert.rejects(expired.complete(prompt, { startedAt: 0 }), { message: 'model_unavailable' });
  assert.equal(expired.calls.length, 0);
});

test('cannot start fallback if the deadline expired or the client disconnected during the primary attempt', async () => {
  const client = new AbortController();
  let time = 0;
  const cancelled = fixture([() => { client.abort(); return upstreamError(502); }]);
  await assert.rejects(cancelled.complete(prompt, { signal: client.signal }));
  assert.equal(cancelled.logs[0].outcome, 'cancelled');
  assert.deepEqual(scopes(cancelled.calls), both.slice(0, 1));
  const expired = fixture([() => { time = 23_000; return upstreamError(502); }], { now: () => time });
  await assert.rejects(expired.complete(prompt, { startedAt: 0 }));
  assert.deepEqual(scopes(expired.calls), both.slice(0, 1));
});

test('disabled Groq makes one TokenRouter free-model attempt with the original 25-second budget', async () => {
  const cfg = loadGroqConfig({ GROQ_API_KEY_FILE: '/never-read' }, () => assert.fail('unexpected secret read'));
  assert.deepEqual(cfg, { outcome: 'disabled' });
  const timers = [];
  const fx = fixture([upstreamError(503)], {
    groq: cfg.config, now: () => 0,
    timeout: ms => { timers.push(ms); return new AbortController().signal; },
  });
  await assert.rejects(fx.complete(prompt));
  assert.deepEqual(timers, [25_000]);
  assert.equal(fx.calls[0].body.model, freeModel);
  assert.deepEqual(scopes(fx.calls), ['api.tokenrouter.com']);
});

test('an enabled Groq never sees a request without strict notice approval', async () => {
  for (const allowGroq of [false, 'true', 1, undefined]) {
    const fx = fixture([answer('Legacy answer')]);
    assert.equal(await fx.complete(prompt, { allowGroq }), 'Legacy answer');
    assert.equal(fx.calls[0].body.model, freeModel);
    assert.deepEqual(scopes(fx.calls), ['api.tokenrouter.com']);
  }
});

test('opt-in Groq setup works only with a readable mounted key and allowed model', () => {
  const enabled = { MASARI_GROQ_PRIMARY_ENABLED: 'true' };
  const withKey = { ...enabled, GROQ_API_KEY_FILE: '/run/secrets/groq_api_key' };
  assert.deepEqual(loadGroqConfig(enabled), { outcome: 'missing_key_file' });
  assert.deepEqual(loadGroqConfig(withKey, () => { throw new Error('private path'); }), { outcome: 'unreadable_key_file' });
  assert.deepEqual(loadGroqConfig(withKey, () => 'bad key 000'), { outcome: 'invalid_key' });
  assert.deepEqual(loadGroqConfig({ ...withKey, GROQ_MODEL: 'invalid' }), { outcome: 'invalid_model' });
  const result = loadGroqConfig(withKey, (path, encoding) => {
    assert.equal(path, withKey.GROQ_API_KEY_FILE);
    assert.equal(encoding, 'utf8');
    return 'test-groq-key\n';
  });
  assert.deepEqual(result, { outcome: 'enabled', config: groq });
});
